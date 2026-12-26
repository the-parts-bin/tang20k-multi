#!/usr/bin/env python3
"""files.py OUT_DIR: test programs and images for the C64.
files.py check FILE: FILE.ppm is what FILE should have drawn"""
import struct
import sys

PALETTE = [0x000000, 0xFFFFFF, 0x68372B, 0x70A4B2, 0x6F3D86, 0x588D43, 0x352879, 0xB8C76F,
           0x6F4F25, 0x433900, 0x9A6759, 0x444444, 0x6C6C6C, 0x9AD284, 0x6C5EB5, 0x959595]


class Asm:
    """Just enough of a 6502 assembler: bytes, labels, and set() for registers"""
    def __init__(self, org):
        self.org, self.b, self.lab, self.fix = org, bytearray(), {}, []

    def here(self):
        return self.org + len(self.b)

    def label(self, name):
        self.lab[name] = self.here()

    def __call__(self, h, to=None, rel=False):
        self.b += bytes.fromhex(h)
        if to is not None:
            self.fix.append((len(self.b), to, rel))
            self.b += bytes(1 if rel else 2)

    def set(self, at, v):
        self(f"a9{v:02x}8d{at & 255:02x}{at >> 8:02x}")

    def done(self):
        for at, to, rel in self.fix:
            t = self.lab[to] if isinstance(to, str) else to
            if rel:
                d = t - (self.org + at + 1)
                assert -128 <= d < 128
                self.b[at] = d & 255
            else:
                self.b[at:at + 2] = struct.pack("<H", t)
        return bytes(self.b)


def text_code(org):
    """256 characters in 16 colours, three sprites (multicolour, wide, high), a note"""
    p = Asm(org)
    p("78")                                             # SEI
    p("a200")                                           # the screen: 0 to 255, over and over
    p.label("l")
    for i in range(4):
        p(f"8a9d00{4 + i:02x}9d00{0xd8 + i:02x}")
    p("e8d0", "l", True)
    for at, v in ((0xD011, 0x1B), (0xDD02, 0x3F), (0xD020, 2), (0xD021, 6), (0xD018, 0x15), (0xD016, 0xC8), (0xDD00, 3)):
        p.set(at, v)
    p("a23fa9aa")                                       # sprite 13: stripes
    p.label("s")
    p("9d4003ca10", "s", True)
    for i in range(3):
        p.set(0x07F8 + i, 13)
        p.set(0xD000 + 2 * i, 60 + 60 * i)
        p.set(0xD001 + 2 * i, 100)
        p.set(0xD027 + i, (1, 7, 13)[i])
    for at, v in ((0xD010, 0), (0xD01C, 1), (0xD01D, 2), (0xD017, 4), (0xD025, 0), (0xD026, 1), (0xD01B, 0), (0xD015, 7),
                  (0xD418, 15), (0xD405, 0), (0xD406, 0xF0), (0xD400, 0x50), (0xD401, 0x1D), (0xD404, 0x21)):
        p.set(at, v)
    p.label("e")
    p("4c", "e")
    return p.done()


def text_picture(chars):
    pic = [[2] * 320 for _ in range(240)]
    for y in range(200):
        for x in range(320):
            c = (y // 8 * 40 + x // 8) & 255
            pic[y + 20][x] = c & 15 if chars[c * 8 + y % 8] >> (7 - x % 8) & 1 else 6
    for i in (2, 1, 0):
        colour, wide, high = (1, 7, 13)[i], 1 + (i == 1), 1 + (i == 2)
        for y in range(21 * high):
            for x in range(24 * wide):
                bit = 23 - x // wide
                if i == 0 or bit & 1:                   # (aa: multicolour 10 everywhere, else every other dot)
                    pic[100 - 30 + y][60 + 60 * i - 24 + x] = colour
    return pic


def prg(org, code):
    return struct.pack("<H", org) + code


def basic(code):
    """1 SYS2061 and the code after it"""
    return prg(0x0801, bytes.fromhex("0b0801009e3230363100") + b"\0\0" + code)


def crt(typ, exrom, game, chips):
    """chips: (bank, address, contents)"""
    b = b"C64 CARTRIDGE   " + struct.pack(">IHHBB", 0x40, 0x100, typ, exrom, game) + bytes(6) + b"TEST".ljust(32, b"\0")
    for bank, at, c in chips:
        b += b"CHIP" + struct.pack(">IHHHH", 16 + len(c), 0, bank, at, len(c)) + c
    return b


def cart8(code):
    """8 KB at 8000 that the KERNAL starts"""
    return (struct.pack("<HH", 0x8009, 0x8009) + bytes.fromhex("c3c2cd3830") + code).ljust(8192, b"\xff")


def verdict(p):
    """X is 0: green, else red, on a blue border"""
    p("a905e000f002a902")                               # LDA #5; CPX #0; BEQ +2; LDA #2
    p("8d21d0a9068d20d0")
    p("a91b8d11d0a9c88d16d0a9008d15d0a9158d18d0a93f8d02dda9038d00dda200a920")
    p.label("clear")
    p("9d00049d00059d00069d0007e8d0", "clear", True)     # so a screen of spaces
    p.label("stop")
    p("4c", "stop")


def bank_test(banks, select, where, more=lambda p: None, org=0xC000):
    """At org: X counts the wrong markers, Y the banks (select: code for bank A)"""
    p = Asm(org)
    p("a9378501a92f8500a200a000")
    p.label("bank")
    p("98")
    select(p)
    for at in where:
        p(f"98cd{at & 255:02x}{at >> 8:02x}f001e8")     # TYA; CMP at; BEQ +1; INX
    p(f"c8c0{banks:02x}d0", "bank", True)
    more(p)
    verdict(p)
    return p.done()


def to_c000(org, code, to=0xC000):
    """Copies code (up to 256 bytes) from behind itself to C000 and goes there"""
    p = Asm(org)
    p("78d8a2ff9aa200")
    p.label("l")
    p("bd", "code")
    p(f"9d00{to >> 8:02x}e8d0", "l", True)
    p(f"4c00{to >> 8:02x}")
    p.label("code")
    return p.done() + code


def mapper(name):
    mark = lambda b, body=b"": body.ljust(0x1FF0, b"\xff") + bytes([b]) + b"\xff" * 15
    st = lambda p: p("8d00de")
    if name == "plain16":
        c = to_c000(0x8009, bank_test(1, lambda p: None, [0x9FF0, 0xBFF0]))
        return crt(0, 0, 0, [(0, 0x8000, mark(0, cart8(c)[:0x1FF0]) + mark(0))])
    if name == "ocean":
        c = to_c000(0x8009, bank_test(32, st, [0x9FF0, 0xBFF0]))
        return crt(5, 0, 0, [(b, 0x8000 if b < 16 else 0xA000, mark(b, cart8(c)[:0x1FF0] if b == 0 else b"")) for b in range(32)])
    if name == "funplay":
        sel = lambda p: p("290f0a0a0a29388502984a4a4a290105028d00de")
        c = to_c000(0x8009, bank_test(16, sel, [0x9FF0], off(0x86)))
        return crt(7, 0, 0, [(b, 0x8000, mark(b, cart8(c)[:0x1FF0] if b == 0 else b"")) for b in range(16)])
    if name in ("system3", "dinamic"):
        n, t = (64, 15) if name == "system3" else (16, 17)
        c = to_c000(0x8009, bank_test(n, lambda p: p("9900de" if t == 15 else "b900de"), [0x9FF0]))
        return crt(t, 0, 0, [(b, 0x8000, mark(b, cart8(c)[:0x1FF0] if b == 0 else b"")) for b in range(n)])
    if name == "magic":
        c = to_c000(0x8009, bank_test(64, st, [0x9FF0], off(0x80)))
        return crt(19, 0, 1, [(b, 0x8000, mark(b, cart8(c)[:0x1FF0] if b == 0 else b"")) for b in range(64)])
    if name == "simons":
        c = to_c000(0x8009, bank_test(1, st, [0x9FF0, 0xBFF0]))
        return crt(4, 0, 0, [(0, 0x8000, mark(0, cart8(c)[:0x1FF0]) + mark(0))])
    # EasyFlash: starts at FFFC of bank 0's upper half; its RAM; both halves of 64 banks
    def ram(p):
        p("a000")
        p.label("w")
        p("989900dfc8d0", "w", True)
        p.label("r")
        p("98d900dff001e8c8d0", "r", True)
    c = to_c000(0xE000, bytes.fromhex("a9078d02de") + bank_test(64, st, [0x9FF0, 0xBFF0], ram, 0x0805), 0x0800)   # (C000 isn't there yet)
    boot = c.ljust(0x1FF0, b"\xff") + bytes(1) + b"\xff" * 11 + b"\x00\xe0\xff\xff"
    return crt(32, 1, 0, [x for b in range(64) for x in ((b, 0x8000, mark(b)), (b, 0xA000, boot if b == 0 else mark(b)))])


def off(v):
    """With the cartridge switched off, RAM is where it was"""
    def more(p):
        p(f"a9{v:02x}8d00dea95a8df09fcdf09ff001e8")
    return more


def green(org, size=0):
    """Checks that size bytes after it are what they should be, for programs of several sectors"""
    p = Asm(org)
    p("78a200a000")
    if size:
        p("a9", None)
        p.b += bytes(1)
        lo = len(p.b) - 1
        p("85fba9")
        p.b += bytes(1)
        hi = len(p.b) - 1
        p("85fc")
        p.label("p")
        p("98d1fbf001e8c8d0", "p", True)                # every page is 0 to 255
        p(f"e6fca5fcc9")
        p.b += bytes(1)
        end = len(p.b) - 1
        p("d0", "p", True)
    verdict(p)
    code = p.done()
    if not size:
        return code
    pad = -(org + len(code)) & 255
    first = org + len(code) + pad
    code = bytearray(code + bytes(pad))
    code[lo], code[hi], code[end] = first & 255, first >> 8, (first >> 8) + size
    return bytes(code) + bytes(range(256)) * size


def t64(files):
    b = b"C64S tape image file".ljust(32, b"\0") + struct.pack("<HHHH", 0x100, 30, len(files), 0) + b"TEST".ljust(24)
    at, body = 64 + 30 * 32, b""
    for name, p in files:
        start = p[0] | p[1] << 8
        b += struct.pack("<BBHHHII", 1, 0x82, start, start + len(p) - 2, 0, at + len(body), 0) + name.ljust(16)
        body += p[2:]
    return b.ljust(at, b"\0") + body


SPT = lambda t: 21 if t < 18 else 19 if t < 25 else 18 if t < 31 else 17


def d64(p, fill=None):
    """A disk with one program, its sectors ten apart from track 17 downwards"""
    d = {(t, s): bytes(256) for t in range(1, 36) for s in range(SPT(t))}
    if fill:
        d = {k: fill(*k) for k in d}
    chunks = [p[i:i + 254] for i in range(0, len(p), 254)]
    places = [(t, s * 10 % SPT(t)) for t in range(17, 0, -1) for s in range(SPT(t))][:len(chunks)]
    for i, c in enumerate(chunks):
        link = bytes(places[i + 1]) if i + 1 < len(chunks) else bytes([0, len(c) + 1])
        d[places[i]] = link + c.ljust(254, b"\0")
    d[18, 0] = (bytes([18, 1, 0x41, 0]) + bytes(140) + b"TEST".ljust(16, b"\xa0") + b"\xa0\xa0ID\xa02A").ljust(256, b"\0")
    entry = bytes([0x82, *places[0]]) + b"TEST".ljust(16, b"\xa0") + bytes(9) + struct.pack("<H", len(chunks)) + bytes(2)
    other = bytes([0x81, 1, 0]) + b"NOTES".ljust(16, b"\xa0") + bytes(13)      # a SEQ before it
    d[18, 1] = (bytes([0, 255]) + other[:30] + bytes(2) + entry).ljust(256, b"\0")
    return b"".join(d[t, s] for t in range(1, 36) for s in range(SPT(t)))


def tap(p, name=b"TEST"):
    """What the KERNAL's SAVE makes of a program"""
    S, M, L = 0x30, 0x42, 0x56
    out = bytearray()
    def byte(v):
        out.extend((L, M))
        bits = [v >> i & 1 for i in range(8)]
        for b in bits + [1 ^ sum(bits) & 1]:
            out.extend((M, S) if b else (S, M))
    def block(data, leader):
        out.extend([S] * leader)
        for copy in (0x80, 0):
            x = 0
            for c in range(9, 0, -1):
                byte(copy | c)
            for v in data:
                byte(v)
                x ^= v
            byte(x)
            out.extend((L, S))
            out.extend([S] * 79)
    start = p[0] | p[1] << 8
    block((struct.pack("<BHH", 1, start, start + len(p) - 2) + name.ljust(16)).ljust(192), 0x2200)    # (a real one has 0x6a00; the Open ROMs want 0x2000)
    out.extend(b"\0\x80\x84\x1e")                     # two seconds
    block(p[2:], 0x1000)
    return b"C64-TAPE-RAW\x01\0\0\0" + struct.pack("<I", len(out)) + bytes(out)


MAPPERS = ["plain16", "ocean", "funplay", "system3", "dinamic", "magic", "simons", "easy"]

if sys.argv[1] == "drive":
    # what drive_tb.sv got: the program, twice, the directory, the status
    d = sys.argv[2]
    got = lambda n: open(f"{d}/drive.{n}", "rb").read()
    want = basic(green(0x080D, 4))
    lines = b'\1\4\1\1\0\0\x12"TEST"             ID 2A\0', b'"NOTES"            SEQ', b'"TEST"             PRG', b"BLOCKS FREE.\0\0\0"
    ok = {"load": got("load") == want, "pieces": got("pieces") == want, "none": got("none") == b"", "status": got("status") == b"00, OK,00,00\r",
          "directory": all(x in got("directory") for x in lines)}
    print("drive:", ", ".join(f"{k} {'right' if v else 'WRONG'}" for k, v in ok.items()))
    raise SystemExit(not all(ok.values()))

if sys.argv[1] == "check":
    name = sys.argv[2]
    raw = open(name + ".ppm", "rb").read()[-640 * 480 * 3:]
    got = [[int.from_bytes(raw[(y * 1280 + x * 2) * 3:][:3], "big") for x in range(320)] for y in range(240)]
    chars = [int(x, 16) for x in open("cache/chars.hex")]
    want = [[PALETTE[c] for c in row] for row in (text_picture(chars) if "/text" in name else [[6] * 320] * 20 + [[5] * 320] * 200 + [[6] * 320] * 20)]
    bad = [(x, y) for y in range(240) for x in range(320) if got[y][x] != want[y][x]]
    print(f"{name}: {len(bad)} wrong dots", bad[:4])
    raise SystemExit(bool(bad))

out = sys.argv[1]
def save(name, data):
    open(f"{out}/{name}", "wb").write(data)

save("text.prg", basic(text_code(0x080D)))
save("text.crt", crt(0, 0, 1, [(0, 0x8000, cart8(text_code(0x8009)))]))
for m in MAPPERS:
    save(m + ".crt", mapper(m))
save("high.prg", prg(0xC000, green(0xC000, 2)))
save("tape.t64", t64([(b"TEST", basic(green(0x080D, 3)))]))
save("disk.d64", d64(basic(green(0x080D, 4))))
save("tape.tap", tap(basic(green(0x080D))))
