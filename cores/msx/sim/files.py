#!/usr/bin/env python3
"""files.py OUT_DIR: test cartridges. For each of the VDP's modes one that fills its memory and
registers from the ROM, with random contents (the border turns red if the status isn't
what it should be); for each mapper one that switches its banks (green: all were right).
files.py check CARTRIDGE: compares CARTRIDGE.ppm with the picture made here, dot by dot"""
import os
import random
import struct
import sys

PALETTE = [0, 0, 0x21C842, 0x5EDC78, 0x5455ED, 0x7D76FC, 0xD4524D, 0x42EBF5,
           0xFC5554, 0xFF7978, 0xD4C154, 0xE6CE80, 0x21B03B, 0xC95BBA, 0xCCCCCC, 0xFFFFFF]
PAGE2 = bytes.fromhex("dba8 e6cf f610 d3a8")           # page 2 is the cartridge's


def head(code, size=0x4000):
    return (b"AB" + struct.pack("<H", 0x4010) + bytes(12) + code).ljust(size, b"\xff")


# ---- The VDP: registers and memory by name (the same whenever it is made)

def vdp(name):
    rnd = random.Random(name)
    v = bytearray(rnd.randrange(256) for _ in range(16384))
    r = {"g1": [0, 0x40, 5, 0x9F, 2, 0x20, 3, 0x04], "g2": [2, 0x40, 0x0E, 0xFF, 3, 0x76, 3, 0x0D],
         "g2mask": [2, 0x40, 0x0E, 0x9F, 1, 0x76, 3, 0x00], "text": [0, 0x50, 6, 0, 1, 0, 0, 0xF5],
         "multi": [0, 0x48, 5, 0, 3, 0x76, 3, 0x07], "sprites": [2, 0x40, 0x0E, 0xFF, 3, 0x76, 3, 0x0B],
         "sprites16": [0, 0x42, 5, 0x9F, 2, 0x20, 3, 0x01], "spritesmag": [0, 0x43, 5, 0x9F, 2, 0x20, 3, 0x0A],
         "spritesend": [0, 0x41, 5, 0x9F, 2, 0x20, 3, 0x0E], "dark": [0, 0x02, 5, 0x9F, 2, 0x20, 3, 0x06]}[name]
    at = r[5] << 7
    for i in range(32):
        spread = name.startswith("sprites") and i % 3
        v[at + i * 4] = rnd.choice([rnd.randrange(191), 255, 250]) if spread else 0xE0
    if name == "spritesend":
        v[at + 20 * 4] = 0xD0
    return bytes(r), bytes(v)


def picture(r, v):
    """240 rows of 320 colours, and the status after a frame (0 to 4: only with 6 set)"""
    back = r[7] & 15
    text, multi, g2, on = r[1] & 0x10, r[1] & 8, r[0] & 2, r[1] & 0x40
    big, mag = r[1] >> 1 & 1, r[1] & 1
    names = (r[2] & 15) << 10
    pats = (r[4] & 7) << 11
    rows, fifth, clash = [], None, False
    for y in range(192):
        line = [back] * 256
        if on:
            for x in range(256):
                if text:
                    if not 8 <= x < 248:
                        continue
                    n = v[names + y // 8 * 40 + (x - 8) // 6]
                    c = r[7] >> 4 if v[pats + n * 8 + y % 8] >> (7 - (x - 8) % 6) & 1 else back
                else:
                    n = v[names + y // 8 * 32 + x // 8]
                    if multi:
                        c = v[pats + n * 8 + y // 8 % 4 * 2 + y % 8 // 4] >> (0 if x & 4 else 4) & 15
                    else:
                        if g2:
                            i = y // 64 * 256 + n
                            p = v[(r[4] & 4) << 11 | (i & ((r[4] & 3) << 8 | 255)) << 3 | y % 8]
                            k = v[(r[3] & 0x80) << 6 | (i & ((r[3] & 0x7F) << 3 | 7)) << 3 | y % 8]
                        else:
                            p, k = v[pats + n * 8 + y % 8], v[r[3] << 6 | n >> 3]
                        c = k >> 4 if p >> (7 - x % 8) & 1 else k & 15
                line[x] = c or back
            seen = []
            for i in range(32 if on and not text else 0):
                a = (r[5] & 0x7F) << 7 | i * 4
                if v[a] == 0xD0:
                    break
                d = (y - v[a] - 1) & 255
                if d < (8 << big << mag):
                    if len(seen) == 4:
                        fifth = i if fifth is None else fifth
                        break
                    seen.append((a, d >> mag))
            here = [0] * 256
            for a, d in reversed(seen):
                n = v[a + 2] & (0xFC if big else 0xFF)
                p = (r[6] & 7) << 11 | n * 8 + d
                bits = v[p] << 8 | (v[p + 16] if big else 0)
                for i in range(16 << mag):
                    x = v[a + 1] - (v[a + 3] >> 7) * 32 + i
                    if 0 <= x < 256 and bits >> (15 - (i >> mag)) & 1:
                        here[x] += 1
                        if v[a + 3] & 15:
                            line[x] = v[a + 3] & 15
            clash |= max(here) > 1
        rows.append([back] * 32 + line + [back] * 32)
    edge = [[back] * 320] * 24
    status = 0x80 | (0x40 | fifth if fifth is not None else 0) | clash << 5
    return edge + rows + edge, status


def vdp_rom(name):
    r, v = vdp(name)
    status = picture(r, v)[1]
    code = PAGE2 + bytes.fromhex("f3 3e00 d399 3e81 d399 af d399 3e40 d399 210080 0e98")
    code += bytes.fromhex("1640 0600 edb3 15 20f9")                             # 64 times 256 bytes
    for i, b in enumerate(r):
        code += bytes([0x3E, b, 0xD3, 0x99, 0x3E, 0x80 | i, 0xD3, 0x99])
    # A frame's end, then a little more than another one
    code += bytes.fromhex("db99 db99 17 30fb 112b08 1b 7a b3 20fb db99") + bytes([0xE6, 0xFF if status & 0x40 else 0xE0, 0xFE, status])
    # (not that: a red border)
    code += bytes.fromhex("2808 3e08 d399 3e87 d399 18fe")
    return head(code) + v


# ---- Mappers. Each bank of 8 KB has its number at 1ff0

def cart_rom(name):
    size = {"plain16": 2, "plain32": 4, "plain48": 6, "plain64": 8}.get(name, 32)
    rom = bytearray(size * 8192)
    for i in range(size):
        rom[i * 8192 + 0x1FF0] = i
    t = b""
    def want(at, value):
        nonlocal t
        t += b"\x3a" + struct.pack("<H", at) + bytes([0xFE, value & 255, 0x20, 0])
        jumps.append(len(t) - 1)
    def put(at, value):
        return b"\x3e" + bytes([value]) + b"\x32" + struct.pack("<H", at)
    jumps = []
    start = 0x4000 if name in ("plain48", "plain64") else 0                     # where 4000 is in the file
    if name.startswith("plain"):
        for w in range(4):
            want(0x5FF0 + w * 0x2000, (w + start // 8192) % size)
        if start:       # page 0
            t += bytes.fromhex("dba8 f5 e6fc f601 d3a8")
            want(0x1FF0, 0)
            want(0x3FF0, 1)
            t += bytes.fromhex("f1 d3a8")
    else:
        regs = {"scc": (0x5000, 0x7000, 0x9000, 0xB000), "konami": (None, 0x6000, 0x8000, 0xA000),
                "ascii8": (0x6000, 0x6800, 0x7000, 0x7800), "ascii16": (0x6000, None, 0x7000, None),
                "eight": (0x5000 - 0x10, 0x6010, 0x8020, 0xA030)}[name]
        for b in (5, 0, size - 1, 17, size // 2 + 3, 1, size + 2):
            for w, reg in enumerate(regs):
                if reg:
                    if name == "ascii16":
                        t += put(reg, b)
                        want(0x5FF0 + w * 0x2000, (b * 2) % size)
                        want(0x7FF0 + w * 0x2000, (b * 2 + 1) % size)
                    else:
                        t += put(reg, b + w)
                        want(0x5FF0 + w * 0x2000, (b + w) % size)
        if name == "scc":
            t += put(0x9000, 0x3F)
            for i in range(32):
                t += put(0x9800 + i, (i * 16 - 128) & 255 if i < 16 else (127 - (i - 16) * 16) & 255)
            for i in (0, 9, 31):
                want(0x9800 + i, (i * 16 - 128) & 255 if i < 16 else (127 - (i - 16) * 16) & 255)
            t += put(0x9880, 0xFD) + put(0x9881, 0) + put(0x988A, 15) + put(0x988F, 1)      # 440 Hz
    t += b"\x3e\x02\x18\x02"
    fail = len(t)
    t += b"\x3e\x08" + bytes.fromhex("d399 3e87 d399 18fe")
    t = bytearray(t)
    # (too far for a relative jump: each goes to the one before the next, so chain them backwards)
    t2, pos = bytearray(), {}
    i = 0
    while i < len(t):
        if i + 1 in jumps:
            t2 += b"\xc2\0\0"
            pos[len(t2) - 2] = 1
            i += 2
        else:
            if i == fail:
                f_at = len(t2)
            t2.append(t[i])
            i += 1
    for p in pos:
        t2[p:p + 2] = struct.pack("<H", 0xC000 + f_at)
    code = b"\xf3" + PAGE2 + bytes.fromhex("3e00 d399 3e81 d399")               # dark: only the border's colour
    code += b"\x21" + struct.pack("<H", 0x4010 + len(code) + 14) + b"\x11\0\xc0\x01" + struct.pack("<H", len(t2)) + bytes.fromhex("edb0 c300c0")
    prog = head(code + bytes(t2), 0x10 + len(code) + len(t2))
    assert len(prog) < 0x1FF0
    rom[start:start + len(prog)] = prog
    if name == "plain64" or name == "plain48":
        assert rom[:2] != b"AB"
    return bytes(rom)


def check(path):
    name = os.path.basename(path)[:-4]
    try:
        want = picture(*vdp(name))[0]
    except KeyError:
        want = [[2] * 320] * 240
    p = open(path + ".ppm", "rb").read()[15:]
    bad = 0
    for y in range(480):
        for x in range(640):
            q = (y * 640 + x) * 3
            bad += int.from_bytes(p[q:q + 3], "big") != PALETTE[want[y // 2][x // 2]]
    print(f"{name}: {'the right picture' if not bad else f'{bad} dots wrong'}")
    return bad != 0


if __name__ == "__main__":
    if sys.argv[1] == "check":
        sys.exit(check(sys.argv[2]))
    os.makedirs(sys.argv[1], exist_ok=True)
    for n in "g1 g2 g2mask text multi sprites sprites16 spritesmag spritesend dark".split():
        open(f"{sys.argv[1]}/{n}.rom", "wb").write(vdp_rom(n))
    for n in "plain16 plain32 plain48 plain64 scc konami ascii8 ascii16 eight".split():
        open(f"{sys.argv[1]}/{n}.rom", "wb").write(cart_rom(n))
