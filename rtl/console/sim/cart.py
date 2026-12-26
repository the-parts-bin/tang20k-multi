#!/usr/bin/env python3
"""Test cartridges for the consoles' simulations, and what must come of them.

  cart.py make  sms|gg|gb|gbc OUT
  cart.py save  sms|gg|gb|gbc FILE STARTS [BUTTONS]    the file that tb.cpp wrote back
  cart.py image sms|gg|gb|gbc PICTURE.ppm

Each takes its tiles from another bank of its ROM, shows every colour that the
machine has at once as a pattern of tiles, plays a tone, and writes to its RAM: the number
of its starts, a pattern over a sector's border, the last byte of a bank, a byte of
another bank, and which buttons have been down (BUTTONS, hex, as the machine
has them). gb has a clock too: the first start sets it, the later ones write what it says."""
import sys


class Code:
    """Bytes with labels: a str is a label, ("jr", name) a relative distance to one."""
    def __init__(self, at, *parts):
        self.at, self.parts = at, parts

    def bytes(self):
        where, n = {}, 0
        for p in self.parts:
            if isinstance(p, str):
                where[p] = n
            else:
                n += 1 if isinstance(p, tuple) else len(p)
        out = bytearray()
        for p in self.parts:
            if isinstance(p, tuple):
                out.append((where[p[1]] - len(out) - 1) & 0xFF)
            elif not isinstance(p, str):
                out += p
        return bytes(out)


def h(s):
    return bytes.fromhex(s)


def sms(gg):
    """Z80; the mapper's page 1 shows bank 3, page 2 the cartridge's RAM"""
    regs = h("0680 A081 FF82 FF83 FF84 FF85 FB86 0087 0088 0089 FF8A")
    tiles = b"".join(bytes([0xFF if n >> p & 1 else 0 for p in range(4)]) * 8 for n in range(16))
    names = b"".join(bytes([(c + r) & 15, (r & 1) << 3]) for r in range(32) for c in range(32))[:1536]
    cram = b"".join((i * 0x83 & 0xFFF).to_bytes(2, "little") if gg else bytes([2 * i + 1]) for i in range(32))
    bank = tiles + names + regs + cram
    t, m, r, p = 0x4000, 0x4000 + 512, 0x4000 + 2048, 0x4000 + 2048 + len(regs)

    def ld(a):
        return b"\x21" + a.to_bytes(2, "little")            # ld hl,a

    def ctl(lo, hi):
        return bytes([0x3E, lo, 0xD3, 0xBF, 0x3E, hi, 0xD3, 0xBF])

    code = Code(
        0, h("F3 ED56 31F0DF"),                             # di, im 1, ld sp
        h("3E03 32FEFF 3E08 32FCFF"),                       # page 1: bank 3; page 2: RAM
        h("210080 34 7E 47 2F 32FFBF"),                     # inc (8000), b = it, (bfff) = ~b
        h("21FF81 0E00"), "fill", h("79 A8 77 23 0C 20"), ("jr", "fill"),   # (81ff + c) = c ^ b
        h("3E0C 32FCFF 78 C640 320080"),                    # RAM's bank 1: (8000) = b + 40
        ld(r), bytes([0x06, len(regs), 0x0E, 0xBF]), h("EDB3"),
        ctl(0, 0x40), ld(t), h("01BE00 EDB3 EDB3"),
        ctl(0, 0x78), ld(m), h("01BE00") + h("EDB3") * 6,
        ctl(0, 0xC0), ld(p), bytes([0x06, len(cram), 0x0E, 0xBE]), h("EDB3"),
        ctl(0, 0x7F), h("3ED0 D3BE"),                       # no sprites
        b"".join(bytes([0x3E, v, 0xD3, 0x7F]) for v in h("8410 90BFDFFF")),     # a tone
        ctl(0xC0, 0x81),                                    # picture on
        h("11FFFF"), "loop",                                # d: buttons now, e: ever (low = down)
        h("DBDC BA 28"), ("jr", "loop"),
        h("57 A3 5F 320180 18"), ("jr", "loop")).bytes()    # (8001) = e
    rom = bytearray(b"\xff" * 65536)
    rom[0:len(code)] = code
    rom[0xC000:0xC000 + len(bank)] = bank
    return bytes(rom)


def gb(color):
    """SM83; ROM bank 2 has the tiles; MBC3 with a clock, or MBC5 and a Color at double speed"""
    tiles = b"".join(bytes([0xFF * (n & 1), 0xFF * (n >> 1)]) * 8 for n in range(4))
    names = bytes(r & 3 if color else (c + r) & 3 for r in range(32) for c in range(32))
    attrs = bytes(c & 7 for r in range(32) for c in range(32))
    pal = b"".join((k | (31 - k) << 5 | (k * 7 & 31) << 10).to_bytes(2, "little") for k in range(32))
    bank = tiles + names + attrs + pal
    t, m, a, p = 0x4000, 0x4040, 0x4440, 0x4840

    def le(v):
        return v.to_bytes(2, "little")

    def copy(src, dst, n, l):
        return b"\x21" + le(src) + b"\x11" + le(dst) + b"\x01" + le(n), l, h("2A 12 13 0B 78 B1 20"), ("jr", l)

    def ram(b):
        return bytes([0x3E, b, 0xEA, 0x00, 0x40])           # RAM's bank, or the clock's register

    clock = () if color else (
        h("78 FE01 20"), ("jr", "later"),                   # the first start: 5 days 23:59:58
        b"".join(ram(r) + bytes([0x3E, v]) + h("EA00A0") for r, v in ((12, 64), (8, 58), (9, 59), (10, 23), (11, 5), (12, 0))),
        h("18"), ("jr", "clock"), "later", h("AF EA0060 3E01 EA0060"),
        b"".join(ram(8 + i) + h("FA00A0 57") + ram(0) + h("7A EA") + le(0xA400 + i) for i in range(5)), "clock")
    code = Code(
        0x150, h("F3 31FEFF"),
        "vbl", h("F044 FE90 20"), ("jr", "vbl"), h("AF E040"),      # LCD off
        h("3E30 E000 AF E0FF 3E01 E04D 1000") if color else b"",    # double speed
        h("3E0A EA0000"), ram(0),
        h("2100A0 34 7E 47 2F EAFFBF"),
        h("21FFA1 0E00"), "fill", h("79 A8 22 0C 20"), ("jr", "fill"),
        ram(3), h("78 C640 EA00A0"), *clock, ram(0),
        h("3E02 EA0020 50"),                                        # ROM's bank 2, d = b
        *copy(t, 0x8000, 64, "c1"), *copy(m, 0x9800, 1024, "c2"),
        *((h("3E01 E04F"), *copy(a, 0x9800, 1024, "c3"), h("AF E04F 3E80 E068") + b"\x21" + le(p) + h("0640"),
           "pal", h("2A E069 05 20"), ("jr", "pal")) if color else ()),
        h("3EE4 E047 AF E042 E043"),
        b"".join(bytes([0x3E, v, 0xE0, r]) for r, v in zip(h("26242511121314"), h("8077FF80F00087"))),
        h("3E91 E040 1EFF"), "loop",
        h("3E20 E000 F000 F000 F000 E60F CB37 57"),
        h("3E10 E000 F000 F000 F000 E60F B2 A3 BB 28"), ("jr", "loop"),
        h("5F EA01A0 18"), ("jr", "loop")).bytes()
    rom = bytearray(b"\xff" * 65536)
    rom[0x100:0x150] = h("00 C35001") + bytes(0x4C)
    rom[0x134:0x138] = b"TEST"
    rom[0x143] = 0x80 if color else 0
    rom[0x147:0x14A] = bytes([0x1B if color else 0x10, 1, 3])
    rom[0x150:0x150 + len(code)] = code
    rom[0x8000:0x8000 + len(bank)] = bank
    return bytes(rom)


def check_save(system, name, starts, buttons):
    f = open(name, "rb").read()
    bank = 0x2000 if system.startswith("gb") else 0x4000
    last = 3 if system.startswith("gb") else 1
    want = {0: starts, bank - 1: ~starts & 0xFF, last * bank: starts + 0x40}
    want |= {0x1FF + c: c ^ starts for c in range(256)}
    if buttons is not None:
        want[1 if last == 3 else bank + 1] = ~buttons & 0xFF
    if system == "gb" and starts > 1:
        want |= dict(zip(range(0x400, 0x405), (59, 59, 23, 5, 0)))
    bad = {a: (f[a], v) for a, v in want.items() if f[a] != v}
    for a, (is_, v) in list(bad.items())[:8]:
        print(f"{name}: {a:05x} is {is_:02x}, not {v:02x}")
    return not bad


def check_image(system, name):
    head, _, data = open(name, "rb").read().partition(b"255\n")
    # (tiles shown, from which one, a tile's size on the screen, where the first is)
    cols, rows, c0, r0, w, hh, x0, y0 = {
        "sms": (32, 24, 0, 0, 20, 16, 0, 48), "gg": (20, 18, 6, 3, 32, 24, 0, 24)}.get(system, (20, 18, 0, 0, 24, 24, 80, 24))
    seen, bad = {}, 0
    for r in range(rows):
        for c in range(cols):
            cc, rr = c + c0, r + r0
            want = {"gb": (cc + rr) & 3, "gbc": (cc & 7) * 4 + (rr & 3)}.get(system, ((cc + rr) & 15) + 16 * (rr & 1))
            for dx, dy in ((2, 2), (w - 3, 2), (w // 2, hh // 2), (2, hh - 3), (w - 3, hh - 3)):
                i = ((y0 + r * hh + dy) * 640 + x0 + c * w + dx) * 3
                bad += seen.setdefault(want, data[i:i + 3]) != data[i:i + 3]
    kinds = len(set(seen.values()))
    # (gb has 4 colours, the others show 32)
    ok = not bad and len(seen) == kinds == (4 if system == "gb" else 32)
    if not ok:
        print(f"{name}: {bad} dots wrong, {kinds} colours for {len(seen)}")
    return ok


what, system, name = sys.argv[1:4]
if what == "make":
    open(name, "wb").write(gb(system == "gbc") if system.startswith("gb") else sms(system == "gg"))
else:
    ok = check_image(system, name) if what == "image" else check_save(
        system, name, int(sys.argv[4]), int(sys.argv[5], 16) if len(sys.argv) > 5 else None)
    print(f"{system} {what}:", "pass" if ok else "FAILED")
    sys.exit(not ok)
