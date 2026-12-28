#!/usr/bin/env python3
"""files.py OUT_DIR: test cartridges, test8k.bin (four banks) and rally.bin (eight, with a
latch). Every bank has the same program and its number; the program shows the numbers of all
as digits, a grid, and makes a sound.
files.py check PICTURE: test8k's or rally's picture, dot by dot"""
import os
import sys

FONT = "cache/odyssey2/rtl/roms/data5.mem"
GRID, BACK, INK = 1, 4, 7               # as the 8245 numbers them: blue 1, green 2, red 4
RGB = lambda c: (255,) * 3 if c == 7 else tuple(0xBF if c & b else 0 for b in (4, 2, 1))
Y = 40                                  # of the digits
X = lambda n: 16 + 16 * n


def program(banks):
    """A bank's 2 KB: the CPU sees the first half from 400 on. Bank n has n at each page's end"""
    pages = [bytearray()]

    def emit(*b):                       # what may not be split over two pages
        if len(pages[-1]) + len(b) > 0xFD:
            here = 0x400 + 0x100 * len(pages)
            pages[-1] += bytes([0x04 | (here >> 8) << 5, 0])        # jmp
            pages.append(bytearray())
        pages[-1] += bytes(b)

    def out(reg, val):
        emit(0xB8, reg, 0x23, val, 0x90)                # mov r0, #reg; mov a, #val; movx @r0, a
    vdc = lambda: (emit(0x89, 0xBC), emit(0x99, 0xB7))   # orl p1, #bc; anl p1, #b7
    vdc()
    out(0xA0, 0)
    for r in range(0x80):
        if r < 0x10 and r % 4 == 0 or 0x10 <= r and r % 4 == 0:
            out(r, 0xF8)                                # nothing to be seen
    for r in list(range(0xC0, 0xC9)) + list(range(0xD0, 0xD9)):
        out(r, 0xFF if r < 0xD0 else 0x01)
    for r in range(0xE0, 0xEA):
        out(r, 0xFF)
    out(0xA3, GRID | BACK << 3)
    for n in range(banks):
        at = 0x10 + 4 * n
        if banks == 4:
            emit(0x99, 0xFC)                            # anl p1, #fc; orl p1, #n
            emit(0x89, n)
        else:
            emit(0x89, 0xBC)                            # the latch: P14 and P10 low
            emit(0x99, 0xAE)
            emit(0xB8, 0x80, 0x23, n, 0x90)
            vdc()
        emit(0x23, 0xFF, 0xA3, 0xE7, 0xE7, 0xE7,        # mov a, #ff; movp a, @a; rl a three times
             0x03, -(Y // 2) & 0xFF, 0xB8, at + 2, 0x90)        # add a, #; mov r0, #; movx @r0, a
        out(at, Y)
        out(at + 1, X(n))
        # (the pointer's bit 8 is set when n * 8 is less than Y / 2)
        out(at + 3, INK_BITS << 1 | (n * 8 < Y // 2))
    for r, v in ((0xA7, 0x55), (0xA8, 0x33), (0xA9, 0x0F), (0xAA, 0xAF), (0xA0, 0x28)):
        out(r, v)
    at = 0x400 + 0x100 * (len(pages) - 1) + len(pages[-1])
    emit(0x04 | (at >> 8 & 7) << 5, at & 0xFF)          # jmp here
    assert len(pages) <= 4, len(pages)
    return pages


INK_BITS = 7


def image(banks):
    pages, out = program(banks), b""
    for n in range(banks):
        for p in range(8):
            out += bytes(pages[p]).ljust(0xFF, b"\0") + bytes([n]) if p < len(pages) else bytes(256)
    return out


def expected(banks):
    """320 x 240 colours"""
    font = [int(v, 16) for v in open(FONT)]
    pic = [[BACK] * 320 for _ in range(240)]

    def box(x0, y0, w, h, c):
        for v in range(max(y0, 0), min(y0 + h, 240)):
            for u in range(max(x0, 0), min(x0 + w, 320)):
                pic[v][u] = c
    for n in range(9):
        box(GX + 32 * n, GY + 0, 36, 3, GRID)
        for r in range(1, 9):
            box(GX + 32 * n, GY + 24 * r, 36, 3, GRID)
    for n in range(10):
        box(GX + 32 * n, GY, 4, 24 * 8, GRID)
    for n in range(banks):
        for v in range(7):
            for u in range(8):
                if font[n * 8 + v] << u & 0x80:
                    box(DX + 2 * X(n) + 2 * u, DY + Y + 2 * v, 2, 2, INK)
    if banks == 8:                      # the 8245's background ends with the EF9340's picture,
        pic[0] = pic[1] = [0] * 320   # once that has been written to: the latch does
    return pic


GX, GY, DX, DY = 11, 21, -5, -3           # the grid's corner; a character's place less the registers'


def check(name):
    p = open(name, "rb").read()[15:]
    pic = expected(8 if "rally" in name else 4)
    bad = [(x // 2, y // 2) for y in range(480) for x in range(640)
           if tuple(p[(y * 640 + x) * 3:(y * 640 + x) * 3 + 3]) != RGB(pic[y // 2][x // 2])]
    print(f"{name}: {f'{len(bad)} dots wrong, from {bad[0]} on' if bad else 'the right picture'}")
    return bool(bad)


if sys.argv[1] == "check":
    sys.exit(check(sys.argv[2]))
else:
    os.makedirs(sys.argv[1], exist_ok=True)
    open(f"{sys.argv[1]}/test8k.bin", "wb").write(image(4))
    open(f"{sys.argv[1]}/rally.bin", "wb").write(image(8))
