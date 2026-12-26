#!/usr/bin/env python3
"""files.py OUT_DIR: test programs, test.p and test.p81 (all characters, all of the screen,
and a chord), test.o (prints a word when run).
files.py check PICTURE ROM.hex: test.p's picture, dot by dot"""
import os
import struct
import sys

CODE = bytes.fromhex("2a0c40 23 0618 0e00"             # hl = D_FILE + 1, 24 rows, c = 0
                     "1620 79 e63f cb71 2802 f680"     # r: 32 of c, inverse from 64 on
                     "77 23 0c 15 20f1 23 10ec"
                     "219c40 0608 7e d3cf 23 7e d30f 23 10f6 18fe"     # eight registers of the sound chip
                     "0880 0100 0708 0a08 090c 0280 0400")


def program():
    # the table's place comes from the code's length
    code = bytearray(CODE[:-14] + bytes([7, 0x38, 0, 0x80, 1, 0, 2, 0xC0, 3, 0, 8, 12, 9, 10, 10, 0]))
    i = code.index(b"\x21\x9c\x40")
    code[i + 1:i + 3] = struct.pack("<H", 0x4082 + len(code) - 16)
    line = lambda n, t: struct.pack(">H", n) + struct.pack("<H", len(t) + 1) + t + b"\x76"
    first = line(1, b"\xea" + bytes(code))
    # RAND USR 16514, with its number behind it
    second = line(2, b"\xf9\xd4" + bytes([0x1D, 0x22, 0x21, 0x1D, 0x20, 0x7E, 0x8F, 0x01, 0x04, 0, 0]))
    prog = first + second
    d_file = 0x407D + len(prog)
    screen = b"\x76" + (bytes(32) + b"\x76") * 24
    vars_ = d_file + len(screen)
    e_line = vars_ + 1
    s = bytearray(0x407D - 0x4009)
    def put(at, *w):
        s[at - 0x4009:at - 0x4009 + 2 * len(w)] = struct.pack(f"<{len(w)}H", *w)
    put(0x400A, 2, d_file, d_file + 1, vars_, 0, e_line, e_line + 1, 0, e_line + 1, e_line + 1)
    put(0x401F, 0x405D)
    s[0x4022 - 0x4009] = 2
    put(0x4025, 0xFFFF)
    s[0x4027 - 0x4009] = 0xFF
    s[0x4028 - 0x4009] = 55
    put(0x4029, 0x407D + len(first))
    put(0x4030, 0x0C8D)
    put(0x4034, 0xFFFF)
    s[0x4038 - 0x4009] = 0xBC
    put(0x4039, 0x1821)
    s[0x403B - 0x4009] = 0x40
    s[0x405C - 0x4009] = 0x76
    return bytes(s) + prog + screen + b"\x80"


def old():
    prog = struct.pack(">H", 10) + bytes([0xF4, 1, 0x2D, 0x2A, 0x31, 0x31, 0x34, 1, 0x76])
    e = 0x4028 + len(prog) + 1
    s = bytearray(0x28)
    s[0] = 0xFF
    s[8:0x12] = struct.pack("<5H", e - 1, e, e + 1, e + 1, e + 1)
    s[0x12] = 2
    return bytes(s) + prog + b"\x80"


def check(name, rom):
    p = open(name, "rb").read()[15:]
    rom = [int(x, 16) for x in open(rom)]
    lit = lambda x, y: p[(y * 640 + x) * 3] > 128
    bad = 0
    for y in range(240):
        for x in range(320):
            cx, cy = x - 32, y - 24
            want = True
            if 0 <= cx < 256 and 0 <= cy < 192:
                c = (cy // 8 * 32 + cx // 8) & 127
                want = not ((rom[0x1E00 + (c & 63) * 8 + cy % 8] >> (7 - cx % 8) & 1) ^ (c >> 6))
            bad += lit(x * 2, y * 2) != want or lit(x * 2 + 1, y * 2 + 1) != want
    print(f"{name}: {'the right picture' if not bad else f'{bad} dots wrong'}")
    return bad != 0


if sys.argv[1] == "check":
    sys.exit(check(*sys.argv[2:4]))
os.makedirs(sys.argv[1], exist_ok=True)
for n, d in (("test.p", program()), ("test.p81", bytes([0x39, 0x2A, 0x38, 0xB9]) + program()), ("test.o", old())):
    open(f"{sys.argv[1]}/{n}", "wb").write(d)
