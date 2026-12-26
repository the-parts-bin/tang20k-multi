#!/usr/bin/env python3
"""Test disks for the Atari's simulation, and what must come of them.

  files.py DIR                     makes them: test.st, a floppy; test60.st, the same at 60 Hz;
                                   hard.st, a hard disk with a partition
  files.py check PICTURE.ppm DISK DISK_AFTER [KEY]    after the simulation; or - for a picture

The boot sector loads a program, which reads nine more sectors, checks their sum and writes two
others, draws 16 bars, the middle of which the blitter inverts, plays a tone and then has the
border in the colour of each key's code: green before any if the disk was right, else red.

On the hard disk the same program is in C:\\AUTO, reads C:\\DATA.BIN and writes C:\\OUT.BIN
(needs mtools)."""
import os
import random
import struct
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../md/sim"))
from cart import Asm, BEQ, BNE, BRA, d, dec, inc, ind  # noqa: E402

CODE, NAMES, DATA, SCREEN = 0x40000, 0x40C00, 0x50000, 0x78000
PALETTE = [0x020, 0x700, 0x070, 0x007, 0x770, 0x077, 0x707, 0x777, 0x333, 0x100, 0x010, 0x001, 0x888, 0xF00, 0x0F0, 0xFFF]
READ, WRITTEN = (40, 1, 1, 9), (79, 1, 3, 2)     # track, side, sector, how many


def at(track, side, sector, n=1):
    return ((track * 2 + side) * 9 + sector - 1) * 512


def xbios(a, op, buf, track, side, sector, n):
    for v in (n, side, track, sector, 0):
        a.move("w", v, dec(7))
    a.move("l", 0, dec(7))
    a.move("l", buf, dec(7))
    a.move("w", op, dec(7))
    a.w(0x4E4E, 0x4FEF, 20)                             # trap #14; lea 20(sp),sp


def gemdos(a, op, *args):                                # args: (size, value), the last first
    for size, v in args:
        a.move(size, v, dec(7))
    a.move("w", op, dec(7))
    a.w(0x4E41, 0x4FEF, 2 + sum(2 if size == "w" else 4 for size, _ in args))


def program(total, hz=50, files=False):
    a = Asm(CODE)
    size = READ[3] * 512
    if files:
        gemdos(a, 0x3D, ("w", 0), ("l", NAMES))         # Fopen
        a.move("w", d(0), d(6))
        gemdos(a, 0x3F, ("l", DATA), ("l", size), ("w", d(6)))     # Fread
        a.w(0x0C80, 0, size)                            # cmp.l #size,d0
    else:
        xbios(a, 8, DATA, *READ)
        a.w(0x4A80)                                     # tst.l d0
    a.branch(BNE, "bad")
    a.lea(DATA, 0)
    a.move("w", READ[3] * 256 - 1, d(1))
    a.move("w", 0, d(0))
    a.label("sum")
    a.w(0xD058)                                         # add.w (a0)+,d0
    a.branch(0x51C9, "sum")
    a.w(0x0C40, total)                                  # cmp.w #total,d0
    a.branch(BNE, "bad")
    if files:
        gemdos(a, 0x3C, ("w", 0), ("l", NAMES + 16))    # Fcreate
        a.move("w", d(0), d(6))
        gemdos(a, 0x40, ("l", DATA + 1024), ("l", 1024), ("w", d(6)))      # Fwrite
        gemdos(a, 0x3E, ("w", d(6)))                    # Fclose
    else:
        xbios(a, 9, DATA + 1024, *WRITTEN)
    a.w(0x4A80)
    a.branch(BNE, "bad")
    a.move("w", PALETTE[0], a.abs(0x30000))
    a.branch(BRA, "draw")
    a.label("bad")
    a.move("w", 0x700, a.abs(0x30000))

    a.label("draw")
    a.move("b", SCREEN >> 16, a.abs(0xFF8201))
    a.move("b", SCREEN >> 8 & 0xFF, a.abs(0xFF8203))
    a.move("b", 0, a.abs(0xFF820D))
    a.move("b", 0, a.abs(0xFF8260))                     # 320 x 200
    a.move("b", 2 if hz == 50 else 0, a.abs(0xFF820A))
    a.lea("palette", 0)
    a.lea(0xFF8240, 1)
    a.move("w", 15, d(1))
    a.label("colours")
    a.move("w", inc(0), inc(1))
    a.branch(0x51C9, "colours")
    a.move("w", a.abs(0x30000), a.abs(0xFF8240))
    a.lea(SCREEN, 1)
    a.move("w", 199, d(2))
    a.label("lines")
    a.lea("line", 0)
    a.move("w", 79, d(1))
    a.label("words")
    a.move("w", inc(0), inc(1))
    a.branch(0x51C9, "words")
    a.branch(0x51CA, "lines")
    # The blitter: 64 x 40 dots at 128, 80 become the opposite
    for r, v in ((0x28, 0xFFFF), (0x2A, 0xFFFF), (0x2C, 0xFFFF), (0x2E, 2), (0x30, 160 - 30), (0x36, 16), (0x38, 40)):
        a.move("w", v, a.abs(0xFF8A00 + r))
    a.move("l", SCREEN + 80 * 160 + 128 // 2, a.abs(0xFF8A32))
    a.move("w", 0x000A, a.abs(0xFF8A3A))
    a.move("w", 0xC000, a.abs(0xFF8A3C))
    # The YM2149: 1 kHz
    for r, v in ((0, 125), (1, 0), (7, 0xFE), (8, 15)):
        a.move("b", r, a.abs(0xFF8800))
        a.move("b", v, a.abs(0xFF8802))
    a.label("keys")
    a.move("w", 2, dec(7))                              # Bconin(2)
    a.move("w", 2, dec(7))
    a.w(0x4E4D, 0x588F)                                 # trap #13; addq.l #4,sp
    a.w(0x0240, 0xFF)                                   # andi.w #ff,d0
    a.move("w", d(0), a.abs(0xFF8240))
    a.branch(BRA, "keys")
    a.label("palette")
    a.w(*PALETTE)
    a.label("line")
    for x in range(20):
        a.w(*(0xFFFF if x >> p & 1 else 0 for p in range(4)))
    return a.bytes()


def total(data):
    return sum(struct.unpack(f">{len(data) // 2}H", data)) & 0xFFFF


def disk(hz=50, tracks=80):
    rnd = random.Random(5)
    img = bytearray(tracks * 18 * 512)
    data = rnd.randbytes(READ[3] * 512)
    code = program(total(data), hz)
    img[at(*READ):at(*READ) + len(data)] = data
    assert len(code) <= 8 * 512 and at(0, 0, 2) == 512
    img[512:512 + len(code)] = code
    a = Asm(0x1E)
    xbios(a, 8, CODE, 0, 0, 2, 8)
    a.w(0x4EF9, CODE >> 16, CODE & 0xFFFF)              # jmp
    boot = bytearray(b"\x60\x1c" + b"TEST  " + b"\1\2\3" + struct.pack("<HBHBHHBHHHH", 512, 2, 1, 2, 112, tracks * 18, 0xF9, 3, 9, 2, 0))
    boot += a.bytes()
    boot = boot.ljust(510, b"\0")
    boot += struct.pack(">H", 0x1234 - sum(struct.unpack(">255H", boot)) & 0xFFFF)
    img[:512] = boot
    return bytes(img)


def hard(path, mb=16):
    """A hard disk: a partition table and a FAT16 partition, as a PC makes it."""
    data = random.Random(6).randbytes(READ[3] * 512)
    code = program(total(data), files=True).ljust(NAMES - CODE, b"\0")
    code += b"C:\\DATA.BIN".ljust(16, b"\0") + b"C:\\OUT.BIN".ljust(16, b"\0")
    a = Asm(0)                                          # anywhere: it copies the program and jumps
    gemdos(a, 0x20, ("l", 0))                           # Super
    a.w(0x41FA, 24)                                     # lea code(pc),a0: 24 on from its second word
    a.w(0x43F9, CODE >> 16, CODE & 0xFFFF)              # lea CODE,a1
    a.w(0x303C, len(code) // 2 - 1)                     # move.w #n,d0
    a.w(0x32D8, 0x51C8, 0xFFFC)                         # move.w (a0)+,(a1)+; dbra d0
    a.w(0x4EF9, CODE >> 16, CODE & 0xFFFF)              # jmp
    text = a.bytes() + code
    prg = struct.pack(">HIIIIIIH", 0x601A, len(text), 0, 0, 0, 0, 0, 1) + text
    sectors, first = mb * 2048, 63
    img = bytearray(sectors * 512)
    img[446:462] = struct.pack("<B3sB3sII", 0, b"\1\1\0", 6, b"\xfe\xff\xff", first, sectors - first)
    img[510:512] = b"\x55\xaa"
    open(path, "wb").write(img)
    at = f"{path}@@{first * 512}"
    subprocess.run(["mformat", "-i", at, "-T", str(sectors - first), "-h", "16", "-s", "63", "-c", "4", "-H", str(first), "::"], check=True)
    subprocess.run(["mmd", "-i", at, "::AUTO"], check=True)
    for name, what in (("AUTO/TEST.PRG", prg), ("DATA.BIN", data)):
        subprocess.run(["mcopy", "-i", at, "-", "::" + name], input=what, check=True)
    return data


def colour(c):                                          # an STE's: the lowest bit of four is bit 3
    return tuple(((c >> s & 7) << 1 | c >> s + 3 & 1) * 17 for s in (8, 4, 0))


if __name__ == "__main__":
    if sys.argv[1] != "check":
        open(sys.argv[1] + "/test.st", "wb").write(disk())
        open(sys.argv[1] + "/test60.st", "wb").write(disk(60))
        hard(sys.argv[1] + "/hard.st")
        raise SystemExit
    before, after = (open(f, "rb").read() for f in sys.argv[3:5])
    pic = b"" if sys.argv[2] == "-" else open(sys.argv[2], "rb").read()[-640 * 480 * 3:]
    border = ord(sys.argv[5]) if sys.argv[5:] else PALETTE[0]
    bad = []
    for y in range(480 if pic else 0):
        for x in range(640):
            c = 0
            if 40 <= y < 440:
                c = x // 32 & 15
                if 128 <= x // 2 < 192 and 80 <= (y - 40) // 2 < 120:
                    c = 15 - c
            right = colour(border if c == 0 else PALETTE[c])
            if y < 4 and "test60" in sys.argv[3]:       # the chipset's vertical blank ends two lines later
                right = 0, 0, 0
            if tuple(pic[(y * 640 + x) * 3:][:3]) != right:
                bad.append((x, y))
    print(f"{len(bad)} wrong dots", bad[:4])
    if len(before) > 5760 * 512:
        read = [subprocess.run(["mtype", "-i", f"{f}@@{63 * 512}", "::" + n], capture_output=True).stdout
                for f, n in ((sys.argv[3], "DATA.BIN"), (sys.argv[4], "OUT.BIN"))]
        good = len(read[0]) == READ[3] * 512 and read[1] == read[0][1024:2048]
        print("the file:", "right" if good else "WRONG")
        raise SystemExit(bool(bad) or not good)
    want = bytearray(before)
    n = WRITTEN[3] * 512
    want[at(*WRITTEN):at(*WRITTEN) + n] = before[at(*READ) + 1024:][:n]
    print("the disk:", "right" if want == after else "WRONG")
    raise SystemExit(bool(bad) or want != after)
