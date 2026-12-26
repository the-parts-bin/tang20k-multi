#!/usr/bin/env python3
"""Test cartridges for the Mega Drive's simulation, and what must come of them.

  cart.py make  md|md256 OUT
  cart.py save  md|md256 FILE STARTS [BUTTONS]    the file that tb.cpp wrote back
  cart.py image md|md256 PICTURE.ppm

The 68000 fills VRAM and CRAM by DMA with tiles in 61 colours and one sprite (md: 320
dots a line, md256: 256), and the Z80 gets a program that adds up 256 bytes of the
ROM through its window, plays a tone on the PSG through the 68000's bus and one on the
YM2612. Into the cartridge's RAM go the number of its starts, a pattern over a
sector's border, its last byte, the Z80's sum, a mark from the arithmetic
(multiplication, division, MOVEM, EXG, byte moves) and which buttons
have been down (BUTTONS, hex, as the controller answers: {Start, A, Mode, X, Y, Z}
in the high byte, {C, B, right, left, down, up} in the low one)."""
import struct
import sys

RAM, END = 0x200001, 0x203FFF


class Asm:
    """As much of the 68000 as this takes. An operand is (mode, register, extension words)"""
    SIZE = {"b": 1, "w": 3, "l": 2}

    def __init__(self, at):
        self.at, self.out, self.labels, self.fix = at, bytearray(), {}, []

    def w(self, *words):
        for x in words:
            self.out += struct.pack(">H", x & 0xFFFF)

    def label(self, name):
        self.labels[name] = self.at + len(self.out)

    @staticmethod
    def abs(a):
        return 7, 1, (a >> 16 & 0xFFFF, a & 0xFFFF)

    @staticmethod
    def imm(v, size):
        return 7, 4, (v >> 16 & 0xFFFF, v & 0xFFFF) if size == "l" else (v & (0xFF if size == "b" else 0xFFFF),)

    def move(self, size, src, dst):
        if isinstance(src, int):
            src = self.imm(src, size)
        self.w(self.SIZE[size] << 12 | dst[1] << 9 | dst[0] << 6 | src[0] << 3 | src[1], *src[2], *dst[2])

    def op(self, word, ea=None):
        self.w(word if ea is None else word | ea[0] << 3 | ea[1], *(ea[2] if ea else ()))

    def lea(self, a, an):
        self.w(0x41F9 | an << 9)
        self.long(a)

    def long(self, a):
        if isinstance(a, str):
            self.fix.append((len(self.out), a, 4))
            a = 0
        self.w(a >> 16, a)

    def branch(self, word, to):                             # bcc.w, bsr.w and dbra
        self.w(word)
        self.fix.append((len(self.out), to, 2))
        self.w(0)

    def bytes(self):
        for at, name, n in self.fix:
            a = self.labels[name]
            self.out[at:at + n] = struct.pack(">I", a) if n == 4 else struct.pack(">h", a - self.at - at)
        return bytes(self.out)


def d(n): return 0, n, ()
def an(n): return 1, n, ()
def ind(n): return 2, n, ()
def inc(n): return 3, n, ()
def dec(n): return 4, n, ()


BRA, BSR, BNE, BEQ = 0x6000, 0x6100, 0x6600, 0x6700


def z80():
    code = bytearray()
    code += bytes.fromhex("F3 31001F")                      # di; ld sp,1f00
    code += bytes.fromhex("210060 0609 AF 77 10FD")         # the window at 68000's 0: nine zero bits
    code += bytes.fromhex("210082 AF 47 86 23 10FC 32001E")   # sum of 200-2ff into 1e00
    code += bytes.fromhex("3EA5 32011E")                    # and it's there
    for v in (0x8E, 0x0F, 0x92):                            # PSG: tone 0, 440 Hz
        code += bytes([0x3E, v]) + bytes.fromhex("32117F")
    for r, v in ((0x22, 0), (0x27, 0), (0x28, 0), (0x2B, 0), (0x30, 0x01), (0x34, 1), (0x38, 1), (0x3C, 1),
                 (0x40, 0x7F), (0x44, 0x7F), (0x48, 0x7F), (0x4C, 0x04), (0x50, 0x1F), (0x54, 0x1F), (0x58, 0x1F),
                 (0x5C, 0x1F), (0x60, 0), (0x64, 0), (0x68, 0), (0x6C, 0), (0x70, 0), (0x74, 0), (0x78, 0), (0x7C, 0),
                 (0x80, 0x0F), (0x84, 0x0F), (0x88, 0x0F), (0x8C, 0x0F), (0xB0, 0x07), (0xB4, 0xC0),
                 (0xA4, 0x2A), (0xA0, 0x69), (0x28, 0xF0)):
        # ld a,r; ld (4000),a; ld a,v; ld (4001),a; ld b,20; djnz
        code += bytes([0x3E, r]) + bytes.fromhex("320040") + bytes([0x3E, v]) + bytes.fromhex("320140 0620 10FE")
    code += bytes.fromhex("18FE")
    return bytes(code) + b"\0" * (len(code) & 1)


def make(wide):
    tiles = b"".join(bytes([n * 0x11]) * 32 for n in range(16))
    names = b"".join(struct.pack(">H", (r & 3) << 13 | (c + r) & 15) for r in range(32) for c in range(64))
    cram = b"".join(struct.pack(">H", (i & 7) << 9 | (i >> 3) << 5 | (i * 3 & 7) << 1) for i in range(64))
    # the sprite: 32 x 32 at 100, 60, tile 1 with palette 3, over the planes
    sprite = struct.pack(">HHHH", 60 + 128, 0x0F00, 0xE000 | 16, 100 + 128)
    tiles += bytes([0x55]) * 32 * 16
    regs = [0x8004, 0x8174, 0x8230, 0x8300, 0x8407, 0x857C, 0x8700, 0x8A00, 0x8B00, 0x8C81 if wide else 0x8C00,
            0x8D3F, 0x8F02, 0x9001, 0x9100, 0x9200]
    a = Asm(0x200)
    a.label("start")
    a.w(0x46FC, 0x2700)                                     # move #2700,sr
    a.move("l", 0x53454741, a.abs(0xA14000))                # SEGA
    a.lea(0xC00004, 4)
    a.lea(0xC00000, 5)
    a.move("w", (2, 4, ()), d(0))                           # (the status: no half command is waiting)
    a.lea("regs", 0)
    a.move("w", len(regs) - 1, d(0))
    a.label("setregs")
    a.move("w", inc(0), ind(4))
    a.branch(0x51C8, "setregs")
    # DMA: tiles to 0, names to c000 and e000, colours, sprite to f800
    for src, n, cmd in (("tiles", len(tiles), 0x40000080), ("names", len(names), 0x40000083),
                        ("cram", 128, 0xC0000080), ("sprite", 8, 0x78000083)):
        a.move("l", 0x93009400 | (n // 2 & 0xFF) << 16 | n // 2 >> 8, ind(4))
        a.lea(src, 0)
        a.w(0x2008)                                         # move.l a0,d0
        a.op(0xE288)                                        # lsr.l #1,d0
        for reg in (0x9500, 0x9600, 0x9700):
            a.move("w", reg, d(1))
            a.w(0x1200)                                     # move.b d0,d1
            a.move("w", d(1), ind(4))
            a.op(0xE088)                                    # lsr.l #8,d0
        a.move("w", cmd >> 16, ind(4))
        a.move("w", cmd & 0xFFFF, a.abs(0xFF0000))
        a.move("w", a.abs(0xFF0000), ind(4))                # (the second half from RAM, as Sega told)
        a.label("dma" + src)
        a.move("w", ind(4), d(0))
        a.w(0x0800, 1)                                      # btst #1,d0
        a.branch(BNE, "dma" + src)
    # The Z80
    a.move("w", 0x100, a.abs(0xA11100))
    a.move("w", 0x100, a.abs(0xA11200))
    a.label("bus")
    a.w(0x0839, 0, 0xA1, 0x1100)                            # btst #0,a11100
    a.branch(BNE, "bus")
    a.lea("z80", 0)
    a.lea(0xA00000, 1)
    a.move("w", len(z80()) - 1, d(0))
    a.label("copy")
    a.move("b", inc(0), inc(1))
    a.branch(0x51C8, "copy")
    a.move("b", 0, a.abs(0xA01E01))
    a.move("w", 0, a.abs(0xA11200))
    a.move("w", 20, d(0))
    a.label("reset")
    a.branch(0x51C8, "reset")
    a.move("w", 0, a.abs(0xA11100))
    a.move("w", 0x100, a.abs(0xA11200))
    # The cartridge's RAM
    a.move("b", 1, a.abs(0xA130F1))
    a.lea(RAM, 2)
    a.w(0x522A, 0)                                          # addq.b #1,(0,a2)
    a.move("b", ind(2), d(2))
    a.lea(RAM + 2 * 0xF8, 0)
    a.move("w", 15, d(0))
    a.label("fill")
    a.move("b", d(0), d(1))
    a.w(0xB501)                                             # eor.b d2,d1
    a.move("b", d(1), ind(0))
    a.w(0x5488)                                             # addq.l #2,a0
    a.branch(0x51C8, "fill")
    a.move("b", d(2), a.abs(END))
    # Arithmetic: registers through memory and back
    a.move("l", 0x12345678, d(3))
    a.move("w", 0x0123, d(4))
    a.w(0xC8C3)                                             # mulu d3,d4 (5678 * 123 = 624e68)
    a.move("l", d(4), d(5))
    a.w(0x8AFC, 0x1000)                                     # divu #1000,d5 (624, remainder e68)
    a.w(0xC943)                                             # exg d4,d3
    a.w(0x4843)                                             # swap d3 (4e680062)
    a.w(0x48E7, 0x1C00)                                     # movem.l d3-d5,-(sp)
    a.w(0x4CDF, 0x01C0)                                     # movem.l (sp)+,d6-d7/a0
    a.move("l", an(0), d(0))
    a.w(0xD086)                                             # add.l d6,d0
    a.w(0x9087)                                             # sub.l d7,d0
    a.w(0xE658)                                             # ror.w #3,d0
    a.w(0x1540, 0x20)                                       # move.b d0,(20,a2)
    a.w(0xE088)                                             # lsr.l #8,d0
    a.w(0x1540, 0x22)
    a.w(0xE088, 0x1540, 0x24, 0xE088, 0x1540, 0x26)
    # The Z80's sum
    a.label("sum")
    a.move("w", 200, d(0))
    a.label("wait")
    a.branch(0x51C8, "wait")
    a.move("w", 0x100, a.abs(0xA11100))
    a.label("bus2")
    a.w(0x0839, 0, 0xA1, 0x1100)
    a.branch(BNE, "bus2")
    a.move("b", a.abs(0xA01E01), d(1))
    a.move("b", a.abs(0xA01E00), d(3))
    a.move("w", 0, a.abs(0xA11100))
    a.w(0x0C01, 0xA5)                                       # cmpi.b #a5,d1
    a.branch(BNE, "sum")
    a.w(0x1543, 0x10)                                       # move.b d3,(10,a2)
    # Now the vertical interrupt reads the controller
    a.move("b", 0x40, a.abs(0xA10009))
    a.move("b", 0x40, a.abs(0xA10003))
    a.w(0x422A, 0x12, 0x422A, 0x14)                         # clr.b (12,a2), (14,a2)
    a.w(0x46FC, 0x2000)
    a.label("idle")
    a.branch(BRA, "idle")

    # d0-d5 are the interrupt's from here on: TH high, low, ... : the third time it is high there are X Y Z Mode
    a.label("vint")
    a.lea(0xA10003, 3)
    a.move("w", 0, d(0))
    a.move("b", ind(3), d(0))                               # CBRLDU, high
    a.move("b", 0, ind(3))
    a.w(0x4E71, 0x4E71)
    a.move("b", ind(3), d(1))                               # SA--DU, low
    for v in (0x40, 0, 0x40, 0, 0x40):
        a.move("b", v, ind(3))
        a.w(0x4E71, 0x4E71)
    a.move("b", ind(3), d(3))                               # ---- MXYZ
    a.move("b", 0, ind(3))
    a.w(0x4E71, 0x4E71)
    a.move("b", 0x40, ind(3))
    a.w(0x4600, 0x4601, 0x4603)                             # not.b d0, d1, d3
    a.w(0x0200, 0x3F, 0x0201, 0x30, 0x0203, 0x0F)           # andi.b
    a.w(0x812A, 0x12)                                       # or.b d0,(12,a2)
    a.w(0x8203)                                             # or.b d3,d1
    a.w(0x832A, 0x14)                                       # or.b d1,(14,a2)
    a.w(0x4E73)                                             # rte
    a.label("other")
    a.w(0x4E73)
    # Data
    for name, data in (("regs", b"".join(struct.pack(">H", r) for r in regs)), ("tiles", tiles), ("names", names),
                       ("cram", cram), ("sprite", sprite), ("z80", z80())):
        a.label(name)
        a.out += data
    code = a.bytes()
    vectors = [0x00FFFE00, a.labels["start"]] + [a.labels["other"]] * 62
    vectors[30] = a.labels["vint"]
    head = struct.pack(">64I", *vectors) + b"SEGA MEGA DRIVE (C)TEST 2026.DEC"
    head += b"TEST CARTRIDGE".ljust(48) * 2 + b"GM 00000000-00" + bytes(2) + b"J6".ljust(16)
    head += struct.pack(">4I", 0, 0x3FFFF, 0xFF0000, 0xFFFFFF) + b"RA\xf8\x20" + struct.pack(">2I", RAM, END)
    head = head.ljust(0x1F0) + b"JUE".ljust(16)
    assert len(head) == 0x200
    rom = head + code
    return rom.ljust(0x40000, b"\xff"), cram


def main():
    what, system, name = sys.argv[1:4]
    rom, cram = make(system == "md")
    if what == "make":
        open(name, "wb").write(rom)
        return
    if what == "save":
        s = open(name, "rb").read()
        n = int(sys.argv[4])
        m = 0x5678 * 0x123
        d3, d4, d5 = (m >> 16 | m << 16) & 0xFFFFFFFF, 0x12345678, (m % 0x1000) << 16 | m // 0x1000
        x = (d5 + d3 - d4) & 0xFFFFFFFF
        x = x & 0xFFFF0000 | ((x & 0xFFFF) >> 3 | x << 13 & 0xE000)
        want = {1: n, END & 0xFFFF: n, 0x11: sum(rom[0x200:0x300]) & 0xFF}
        want.update({1 + 2 * (0xF8 + i): (15 - i) ^ n for i in range(16)})
        want.update({0x21 + 2 * i: x >> 8 * i & 0xFF for i in range(4)})
        if len(sys.argv) > 5:
            b = int(sys.argv[5], 16)
            want[0x13], want[0x15] = b & 0xFF, b >> 8
        bad = [f"{a:04x}: {s[a]:02x}, not {v:02x}" for a, v in want.items() if s[a] != v]
        print("\n".join(bad) or f"{name}: as it should be")
        sys.exit(bool(bad))
    head = b"P6 640 480 255\n"
    pic = open(name, "rb").read()
    assert pic.startswith(head)
    pic = pic[len(head):]
    wide = system == "md"

    def colour(x, y):
        c, r = x // 8, y // 8
        p, i = r & 3, (c + r) & 15
        if 100 <= x < 132 and 60 <= y < 92:
            p, i = 3, 5
        v = int.from_bytes(cram[2 * (16 * p + i if i else 0):][:2], "big")
        return tuple(17 * (v >> s & 14) for s in (0, 4, 8))
    bad = 0
    for y in range(480):
        for x in range(640):
            got = tuple(pic[3 * (640 * y + x):][:3])
            want = (0, 0, 0)
            if 16 <= y < 464:
                l = (y - 16) // 2
                if wide:
                    want = colour(x // 2, l)
                else:
                    p, q = colour(x // 5 * 2, l), colour(x // 5 * 2 + 1, l)
                    want = p if x % 5 < 2 else q if x % 5 > 2 else tuple((i + j) // 2 for i, j in zip(p, q))
            if got != want:
                bad += 1
                if bad < 9:
                    print(f"{x},{y}: {got}, not {want}")
    print(f"{name}: {bad} pixels wrong" if bad else f"{name}: the right picture")
    sys.exit(bad > 0)


if __name__ == "__main__":
    main()
