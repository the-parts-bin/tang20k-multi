#!/usr/bin/env python3
"""Test disks for the Amiga's simulation, and what must come of them.

  files.py DIR                     makes them: test.adf, a floppy; set.adf, two in one file;
                                   hard.hdf, a hard disk
  files.py check PICTURE.ppm DISK DISK_AFTER [COLOUR]    after the simulation; - for a picture

The boot block loads a program and nine more sectors, checks their sum and writes two others,
then throws the system out: 16 bars, the middle of which the blitter inverts, a tone, and the
border in the colour of each key's code: green before any if the disk was right, else red.
The set has the program on its first disk, and the sectors on the second one, in DF1.
The hard disk's startup sequence writes a file."""
import os
import random
import struct
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../md/sim"))
from cart import Asm, BEQ, BNE, BRA, an, d, dec, inc  # noqa: E402

ADF = 1760 * 512
CODE, WAVE, COPPER, PLANES = 0x40000, 0x4E000, 0x4F000, 0x50000
PALETTE = [0x020, 0x700, 0x070, 0x007, 0x770, 0x077, 0x707, 0x777, 0x333, 0x100, 0x010, 0x001, 0x888, 0xF00, 0x0F0, 0xFFF]
PROGRAM, READ, WRITTEN = (2, 8), (900, 9), (1750, 2)      # sector, how many
CUSTOM = 0xDFF000


def total(data):
    return sum(struct.unpack(f">{len(data) // 2}H", data)) & 0xFFFF


def io(a, cmd, n=0, at=0, offset=0):                    # a4: the request, a5: a buffer
    a.w(0x397C, cmd, 28)                                # move.w #cmd,28(a4)
    a.w(0x297C, n >> 16, n, 36)
    a.w(0x41ED, at)                                     # lea at(a5),a0
    a.w(0x2948, 40)                                     # move.l a0,40(a4)
    a.w(0x297C, offset >> 16, offset, 44)
    a.w(0x224C, 0x4EAE, -456)                           # move.l a4,a1; jsr DoIO(a6)
    a.w(0x8E00)                                         # or.b d0,d7


def boot(total, second):
    """With the request in a1 and exec in a6, anywhere in the memory."""
    a = Asm(12)
    a.w(0x2849, 0x7E00)                                 # move.l a1,a4; moveq #0,d7
    a.w(0x203C, 0, 0x4000, 0x7202, 0x4EAE, -198)        # AllocMem(16 KB, chip)
    a.w(0x2A40)                                         # move.l d0,a5
    io(a, 2, PROGRAM[1] * 512, 0, PROGRAM[0] * 512)
    if second:
        a.w(0x41FA)                                     # OpenDevice(name, 1, request, 0): DF1
        a.fix.append((len(a.out), "name", 2))
        a.w(0)
        a.w(0x224C, 0x7001, 0x7200, 0x4EAE, -444, 0x8E00)
    io(a, 2, READ[1] * 512, 0x1000, READ[0] * 512)
    a.w(0x41ED, 0x1000, 0x7000)                         # lea 1000(a5),a0; moveq #0,d0
    a.move("w", READ[1] * 256 - 1, d(1))
    a.label("sum")
    a.w(0xD058)                                         # add.w (a0)+,d0
    a.branch(0x51C9, "sum")
    a.w(0x0440, total)                                  # subi.w #total,d0
    a.branch(BEQ, "good")
    a.w(0x7E01)
    a.label("good")
    io(a, 3, WRITTEN[1] * 512, 0x1400, WRITTEN[0] * 512)
    io(a, 4)                                            # CMD_UPDATE
    io(a, 9)                                            # the motor off
    a.move("w", 0x7FFF, a.abs(CUSTOM + 0x9A))
    a.move("w", 0x7FFF, a.abs(CUSTOM + 0x96))
    a.w(0x204D)                                         # move.l a5,a0
    a.lea(CODE, 1)
    a.move("w", PROGRAM[1] * 256 - 1, d(0))
    a.label("copy")
    a.move("w", inc(0), inc(1))
    a.branch(0x51C8, "copy")
    a.w(0x4EF9, CODE >> 16, CODE & 0xFFFF)              # jmp
    a.label("name")
    a.out += b"trackdisk.device\0\0"
    code = a.bytes()
    # what a branch is relative to is the word itself, as in lea x(pc)
    b = bytearray((b"DOS\0" + bytes(4) + struct.pack(">I", 880) + code).ljust(1024, b"\0"))
    s = 0
    for v in struct.unpack(">256I", b):
        s += v
        s = (s & 0xFFFFFFFF) + (s >> 32)
    b[4:8] = struct.pack(">I", s ^ 0xFFFFFFFF)
    return bytes(b)


def program():
    a = Asm(CODE)
    c = lambda r: a.abs(CUSTOM + r)
    a.lea(CODE - 0x100, 7)
    a.move("w", 0x7FFF, c(0x9E))
    a.w(0x4A07)                                         # tst.b d7
    a.branch(BEQ, "fine")
    a.move("w", 0x700, a.abs(0x3F000))
    a.branch(BRA, "draw")
    a.label("fine")
    a.move("w", PALETTE[0], a.abs(0x3F000))
    a.label("draw")
    a.lea(PLANES, 1)
    a.lea("line", 2)
    a.move("w", 3, d(3))
    a.label("plane")
    a.move("w", 255, d(2))
    a.label("lines")
    a.w(0x204A)                                         # move.l a2,a0
    a.move("w", 19, d(1))
    a.label("words")
    a.move("w", inc(0), inc(1))
    a.branch(0x51C9, "words")
    a.branch(0x51CA, "lines")
    a.w(0x45EA, 40)                                     # lea 40(a2),a2
    a.branch(0x51CB, "plane")
    # The blitter: 64 x 40 dots at 128, 80 become the opposite
    a.move("w", 0x8240, c(0x96))
    for p in range(4):
        at = PLANES + p * 40 * 256 + 80 * 40 + 128 // 8
        for r, v in ((0x40, 0x090F), (0x42, 0), (0x44, 0xFFFF), (0x46, 0xFFFF), (0x64, 32), (0x66, 32)):
            a.move("w", v, c(r))
        a.move("l", at, c(0x50))
        a.move("l", at, c(0x54))
        a.move("w", 40 << 6 | 4, c(0x58))
        a.label(f"blit{p}")
        a.move("w", c(0x02), d(0))
        a.w(0x0800, 14)                                 # btst #14,d0
        a.branch(BNE, f"blit{p}")
    # Copper, screen, 1 kHz
    a.lea("copper", 0)
    a.lea(COPPER, 1)
    a.move("w", 99, d(1))
    a.label("list")
    a.move("w", inc(0), inc(1))
    a.branch(0x51C9, "list")
    a.move("w", a.abs(0x3F000), a.abs(COPPER + 2))
    a.move("l", COPPER, c(0x80))
    a.move("w", 0, c(0x88))
    a.move("l", 0x7F7F7F7F, a.abs(WAVE))
    a.move("l", 0x81818181, a.abs(WAVE + 4))
    a.move("l", WAVE, c(0xA0))
    for r, v in ((0xA4, 4), (0xA6, 443), (0xA8, 64), (0x1DC, 0x20), (0x96, 0x83C1)):
        a.move("w", v, c(r))
    # Keys, from the CIA
    a.label("keys")
    a.move("b", a.abs(0xBFED01), d(0))
    a.w(0x0800, 3)
    a.branch(BEQ, "keys")
    a.move("b", a.abs(0xBFEC01), d(0))
    a.w(0x08F9, 6, 0xBF, 0xEE01)                        # bset #6: we take it
    a.w(0x4600, 0xE218)                                 # not.b d0; ror.b #1,d0
    a.move("w", 200, d(1))
    a.label("wait")
    a.branch(0x51C9, "wait")
    a.w(0x08B9, 6, 0xBF, 0xEE01)
    a.w(0x4A00)
    a.branch(0x6B00, "keys")                            # up
    a.w(0x0240, 0xFF)
    a.move("w", d(0), a.abs(COPPER + 2))
    a.branch(BRA, "keys")
    a.label("copper")
    a.w(0x180, 0)
    for r, v in ((0x8E, 0x2C81), (0x90, 0x2CC1), (0x92, 0x38), (0x94, 0xD0), (0x100, 0x4200), (0x102, 0), (0x104, 0), (0x108, 0), (0x10A, 0), (0x1FC, 0)):
        a.w(r, v)
    for p in range(4):
        at = PLANES + p * 40 * 256
        a.w(0xE0 + 4 * p, at >> 16, 0xE2 + 4 * p, at)
    for i in range(1, 16):
        a.w(0x180 + 2 * i, PALETTE[i])
    a.w(0xFFFF, 0xFFFE)
    a.label("line")
    for p in range(4):
        a.w(*(0xFFFF if x >> p & 1 else 0 for x in range(20)))
    code = a.bytes()
    assert len(code) <= PROGRAM[1] * 512, len(code)
    return code


def disk(second=False):
    data = random.Random(5).randbytes(READ[1] * 512)
    one, two = bytearray(ADF), bytearray(ADF)
    one[:1024] = boot(total(data), second)
    code = program()
    one[PROGRAM[0] * 512:PROGRAM[0] * 512 + len(code)] = code
    at = READ[0] * 512
    (two if second else one)[at:at + len(data)] = data
    return bytes(one + two if second else one)


CYLINDERS, HEADS, SECTORS = 32, 4, 32                   # the first cylinder is the partition table's
FILE = b"written by the Amiga\n"


def block(longs, name=None, at=5):                      # its sum, in the long at `at`, makes it zero
    b = bytearray(512)
    for i, v in longs.items():
        struct.pack_into(">I", b, 4 * i, v & 0xFFFFFFFF)
    if name:
        i, text = name
        b[4 * i:4 * i + 1 + len(text)] = bytes([len(text)]) + text
    struct.pack_into(">I", b, 4 * at, -sum(struct.unpack(">128I", b)) & 0xFFFFFFFF)
    return bytes(b)


def slot(name):                                         # where a directory has it
    h = len(name)
    for c in name.upper():
        h = h * 13 + c & 0x7FF
    return 6 + h % 72


def hard():
    none, track = -1, HEADS * SECTORS
    size = (CYLINDERS - 1) * track
    root = size // 2
    text = b'echo >DH0:out "' + FILE[:-1] + b'"\n'
    first = {0: 0x5244534B, 1: 64, 3: 7, 4: 512, 5: 7, 6: none, 7: 1, 8: none, 9: none, 16: CYLINDERS, 17: SECTORS, 18: HEADS, 19: 1,
             20: CYLINDERS, 24: CYLINDERS, 25: CYLINDERS, 26: 3, 33: track - 1, 34: 1, 35: CYLINDERS - 1, 36: track, 38: 1}
    part = {0: 0x50415254, 1: 64, 3: 7, 4: none, 5: 1, 32: 16, 33: 128, 35: HEADS, 36: 1, 37: SECTORS, 38: 2, 41: 1, 42: CYLINDERS - 1,
            43: 30, 45: 0xFFFFFF, 46: 0x7FFFFFFE, 48: 0x444F5301}
    used = range(root, root + 5)                        # root, bitmap, directory, file, its text
    bits = {1 + i: 0xFFFFFFFF for i in range((size - 2) // 32)}
    if (size - 2) % 32:
        bits[1 + (size - 2) // 32] = (1 << (size - 2) % 32) - 1
    for u in used:
        bits[1 + (u - 2) // 32] &= ~(1 << (u - 2) % 32)
    d = bytearray(CYLINDERS * track * 512)
    put = lambda n, b: d.__setitem__(slice(n * 512, n * 512 + len(b)), b)
    put(0, block(first, at=2))
    put(1, block(part, (9, b"DH0"), 2))
    put(track, b"DOS\1")
    put(track + root, block({0: 2, 3: 72, slot(b"S"): root + 2, 78: none, 79: root + 1, 127: 1}, (108, b"Test")))
    put(track + root + 1, block(bits, at=0))
    put(track + root + 2, block({0: 2, 1: root + 2, slot(b"Startup-Sequence"): root + 3, 125: root, 127: 2}, (108, b"S")))
    put(track + root + 3, block({0: 2, 1: root + 3, 2: 1, 4: root + 4, 77: root + 4, 81: len(text), 125: root + 2, 127: -3},
                                (108, b"Startup-Sequence")))
    put(track + root + 4, text)
    return bytes(d)


def written(before, after):                             # the file is there, and the sums are right
    text = 0
    for i in range(0, len(before), 512):
        b = after[i:i + 512]
        if b != before[i:i + 512]:
            if b == FILE.ljust(512, b"\0"):
                text += 1
            elif sum(struct.unpack(">128I", b)) & 0xFFFFFFFF:
                return False
    return text == 1 and len(before) == len(after)


def rows():                                             # which of the 256 is on each line
    row = part = 0
    for y in range(480):
        yield row
        if part >= 7:
            part -= 7
            row += 1
        else:
            part += 8


def colour(c):
    return tuple((c >> s & 15) * 17 for s in (8, 4, 0))


if __name__ == "__main__":
    if sys.argv[1] != "check":
        open(sys.argv[1] + "/test.adf", "wb").write(disk())
        open(sys.argv[1] + "/set.adf", "wb").write(disk(True))
        open(sys.argv[1] + "/hard.hdf", "wb").write(hard())
        raise SystemExit
    before, after = (open(f, "rb").read() for f in sys.argv[3:5])
    if before[:4] == b"RDSK":
        good = written(before, after)
        print("the hard disk:", "right" if good else "WRONG")
        raise SystemExit(not good)
    border = int(sys.argv[5], 16) if sys.argv[5:] else PALETTE[0]
    bad = []
    if sys.argv[2] != "-":
        pic = open(sys.argv[2], "rb").read()[-640 * 480 * 3:]
        for y, row in enumerate(rows()):
            for x in range(640):
                c = x // 32 & 15
                if 128 <= x // 2 < 192 and 80 <= row < 120:
                    c = 15 - c
                if tuple(pic[(y * 640 + x) * 3:][:3]) != colour(border if c == 0 else PALETTE[c]):
                    bad.append((x, y))
        print(f"{len(bad)} wrong dots", bad[:4])
    want = bytearray(before)
    base = len(before) - ADF
    n = WRITTEN[1] * 512
    want[base + WRITTEN[0] * 512:base + WRITTEN[0] * 512 + n] = before[base + READ[0] * 512 + 1024:][:n]
    print("the disk:", "right" if want == after else "WRONG")
    raise SystemExit(bool(bad) or want != after)
