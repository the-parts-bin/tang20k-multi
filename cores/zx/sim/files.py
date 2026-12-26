#!/usr/bin/env python3
"""files.py DIR: the test program (sim/test.hex) as tapes and snapshots of all kinds.
   files.py check PICTURE.ppm: the picture is the one it paints, in a green border."""
import os
import random
import struct
import sys

here = os.path.dirname(os.path.abspath(__file__))
CODE = bytes(int(x, 16) for x in open(here + "/test.hex").read().split())
R = dict(I=0x3F, HL_=0x1122, DE_=0x3344, BC_=0x5566, AF_=0x7788, IY=0x5C3A, IX=0x99AA, HL=0xBBCC, DE=0xDDEE, BC=0x0F1E,
         AF=0x2D3C, SP=0x7FF0, PC=0x8000)


def block(flag, data):
    d = bytes([flag]) + data
    x = 0
    for b in d:
        x ^= b
    return d + bytes([x])


def tape():
    def num(n):                     # as BASIC keeps it
        return str(n).encode() + b"\x0e\0\0" + struct.pack("<H", n) + b"\0"
    line = b"\xfd" + num(32767) + b":\xef\"\"\xaf:\xf9\xc0" + num(32771) + b"\r"    # CLEAR 32767: LOAD ""CODE: RANDOMIZE USR 32771
    prog = struct.pack(">H", 10) + struct.pack("<H", len(line)) + line
    return [block(0, b"\0" + b"test      " + struct.pack("<HHH", len(prog), 10, len(prog))), block(255, prog),
            block(0, b"\3" + b"code      " + struct.pack("<HHH", len(CODE), 32768, 32768)), block(255, CODE)]


def pack(d):
    out, i = bytearray(), 0
    while i < len(d):
        n = 1
        while n < 255 and i + n < len(d) and d[i + n] == d[i]:
            n += 1
        after_ed = i > 0 and d[i - 1] == 0xED and out[-1] == 0xED and out[-2:] != b"\xed\xed"
        if (n > 4 or (n > 1 and d[i] == 0xED)) and not after_ed:
            out += bytes([0xED, 0xED, n, d[i]])
            i += n
        else:
            out.append(d[i])
            i += 1
    return bytes(out)


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    def put(name, data):
        open(f"{out}/{name}", "wb").write(data)
    rnd = random.Random(1)
    bank = [bytes(rnd.choice([0, 0, 0xED, 7]) if k % 97 else k & 255 for k in range(16384)) for _ in range(8)]
    bank[2] = CODE + bank[2][len(CODE):0x3000] + bytes(0x1000)
    b5 = bytearray(bank[5])
    b5[0x1C00:0x1E00] = bytes(512)     # (the system variables: the ROM's interrupt wants them)
    b5[0x1C3B] = 0
    bank[5] = bytes(b5)
    t = tape()
    put("test.tap", b"".join(struct.pack("<H", len(b)) + b for b in t))
    z = b"ZXTape!\x1a\x01\x14" + b"\x32" + struct.pack("<H", 9) + b"\x01\x00\x06Tester" + b"\x30\x04Test" + b"\x21\x02ab" + b"\x22" \
        + b"\x12\0\1\2\3" + b"\x13\x02\1\2\3\4" + b"\x33\x01abc" + b"\x35" + b"x" * 16 + struct.pack("<I", 3) + b"abc" + b"\x5a" + b"x" * 9
    for i, b in enumerate(t):
        z += b"\x10" + struct.pack("<HH", 1000, len(b)) + b if i != 3 else b"\x11" + b"\0" * 15 + struct.pack("<I", len(b))[:3] + b
        z += b"\x14" + b"\0" * 7 + struct.pack("<I", 300)[:3] + bytes(300) if i == 1 else b""
    put("test.tzx", z)
    lo = lambda r: R[r] & 255
    hi = lambda r: R[r] >> 8
    # .sna
    mem = bank[5] + bank[2] + bank[0]
    at = R["SP"] - 2 - 0x4000
    regs = lambda sp: bytes([R["I"]]) + struct.pack("<9H", R["HL_"], R["DE_"], R["BC_"], R["AF_"], R["HL"], R["DE"], R["BC"], R["IY"], R["IX"]) \
        + bytes([4, 0x55]) + struct.pack("<HH", R["AF"], sp) + bytes([1, 5])
    put("test48.sna", regs(R["SP"] - 2) + mem[:at] + struct.pack("<H", R["PC"]) + mem[at + 2:])
    put("test128.sna", regs(R["SP"]) + bank[5] + bank[2] + bank[3] + struct.pack("<HBB", R["PC"], 0x13, 0)
        + b"".join(bank[i] for i in (0, 1, 4, 6, 7)))
    # .z80
    def head(pc, flags):
        return struct.pack("<BBHHHHBBBHHHHBBHHBBB", hi("AF"), lo("AF"), R["BC"], R["HL"], pc, R["SP"], R["I"], 0x55, flags,
                           R["DE"], R["BC_"], R["DE_"], R["HL_"], hi("AF_"), lo("AF_"), R["IY"], R["IX"], 1, 1, 1)
    put("test1.z80", head(R["PC"], 5 << 1) + mem)
    put("test1p.z80", head(R["PC"], 5 << 1 | 0x20) + pack(mem) + b"\0\xed\xed\0")
    page = lambda n, d: struct.pack("<HB", 0xFFFF, n) + d if len(pack(d)) >= 16384 else struct.pack("<HB", len(pack(d)), n) + pack(d)
    put("test2.z80", head(0, 0) + struct.pack("<HHBBBB", 23, R["PC"], 0, 0, 0, 0) + bytes(17) + page(4, bank[2]) + page(5, bank[0]) + page(8, bank[5]))
    put("test3.z80", head(0, 0) + struct.pack("<HHBBBB", 54, R["PC"], 4, 0x13, 0, 0) + bytes(48)
        + struct.pack("<HB", 0xFFFF, 3) + bank[0] + b"".join(page(3 + i, bank[i]) for i in range(1, 8)))
    want = {"48": (bank, (5, 2, 0)), "128": (bank, range(8))}
    for k, (b, which) in want.items():
        put(f"banks{k}.bin", b"".join(b[i] if i in which else b"" for i in range(8)))


def check(name):
    p = open(name, "rb").read()[15:]
    at = lambda x, y: tuple(p[(y * 640 + x) * 3:][:3])
    bad = 0
    def col(c, bright):
        v = 255 if bright else 0xCD
        return (v if c & 2 else 0, v if c & 4 else 0, v if c & 1 else 0)
    for y in range(240):
        for x in range(320):
            cx, cy = x - 32, y - 24
            if 0 <= cx < 256 and 0 <= cy < 192:
                a = (cy & 0xC0) << 5 | (cy & 7) << 8 | (cy & 0x38) << 2 | cx >> 3 | 0x4000
                bits = (a & 255) ^ (a >> 8)
                at_ = ((cy >> 3) * 32 + (cx >> 3)) & 0x7F
                want = col(at_ & 7 if bits >> (7 - (cx & 7)) & 1 else at_ >> 3 & 7, at_ & 0x40)
            else:
                want = col(4, 0)
            for q in ((0, 0), (1, 1)):
                if at(x * 2 + q[0], y * 2 + q[1]) != want:
                    bad += 1
                    if bad < 6:
                        print(f"{x},{y}: {at(x * 2, y * 2)}, not {want}")
    print(f"{name}: {bad} dots wrong" if bad else f"{name}: the right picture")
    sys.exit(bool(bad))


if sys.argv[1] == "check":
    check(sys.argv[2])
main()
