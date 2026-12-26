#!/usr/bin/env python3
"""files.py OUT_DIR: test programs and images for the VIC-20.
files.py check FILE: FILE.ppm is what FILE should have drawn"""
import re
import struct
import sys

# The assembler, the disk and the tape are the C64's
exec(open("../c64/sim/files.py").read().split("\nMAPPERS =")[0])

shades = {int(k): int(v, 16) for k, v in re.findall(r"4'd(\d+): shade = 24'h(\w+);", open("rtl/machine.sv").read())}
PALETTE = [shades.get(i, 0) for i in range(16)]


def verdict(p):
    """X is 0: a green screen, else red, all of it border, with a blue bar for 32 lines from 160 on"""
    p("a905e000f002a902")                               # LDA #5; CPX #0; BEQ +2; LDA #2
    p("85fda9008d0290")
    p.label("stop")
    for y, c in ((0x50, "a906"), (0x60, "a5fd")):       # LDA 9004; CMP; BNE; LDA the colour; STA 900F
        p(f"ad0490c9{y:02x}d0f9{c}8d0f90")
    p("4c", "stop")


def text_code(org):
    """256 characters in 8 colours, plain and multicolour, a note"""
    p = Asm(org)
    p("78a200")
    p.label("l")
    p("8a9d001e9d001f9d00969d0097e8d0", "l", True)
    for at, v in ((0x9000, 12), (0x9001, 38), (0x9002, 0x96), (0x9003, 0xAE), (0x9005, 0xF0), (0x900E, 0xAF), (0x900F, 0x6A), (0x900C, 0xE1)):
        p.set(at, v)
    p.label("e")
    p("4c", "e")
    return p.done()


def text_picture(chars):
    pic = [[2] * 213 for _ in range(240)]
    for y in range(184):
        for x in range(176):
            c = (y // 8 * 22 + x // 8) & 255
            b = chars[c * 8 + y % 8]
            if c & 8:
                v = (6, 2, c & 7, 10)[b >> (6 - x % 8 // 2 * 2) & 3]
            else:
                v = c & 7 if b >> (7 - x % 8) & 1 else 6
            pic[y + 28][x + 18] = v
    return pic


def basic(org, code):
    """1 SYS and the code after it"""
    return prg(org, struct.pack("<HH", org + 10, 1) + b"\x9e%d" % (org + 12) + bytes(3) + code)


def cart(code, size=8192):
    """At A000, for the KERNAL to start"""
    return (struct.pack("<HH", 0xA009, 0xA009) + b"A0\xc3\xc2\xcd" + code).ljust(size, b"\xff")


def pages(first, last, more=""):
    """Checks that every byte from first to last page is the low half of its address"""
    p = Asm(0xA009)
    p(f"78a200a000a90085fba9{first:02x}85fc")
    p.label("p")
    p("98d1fbf001e8c8d0", "p", True)
    p(f"e6fca5fcc9{last + 1:02x}d0", "p", True)
    p(more)
    verdict(p)
    return p.done()


def vic_crt(chips):
    b = b"VIC20 CARTRIDGE " + struct.pack(">IHH", 0x40, 0x200, 0) + bytes(8) + b"TEST".ljust(32, b"\0")
    for at, c in chips:
        b += b"CHIP" + struct.pack(">IHHHH", 16 + len(c), 0, 0, at, len(c)) + c
    return b


if sys.argv[1] == "check":
    name = sys.argv[2]
    raw = open(name + ".ppm", "rb").read()[-640 * 480 * 3:]
    got = [[int.from_bytes(raw[(y * 1280 + x * 3 + 1) * 3:][:3], "big") for x in range(213)] for y in range(240)]
    chars = [int(x, 16) for x in open("cache/chars.hex")]
    want = [[PALETTE[c] for c in row] for row in (text_picture(chars) if name.split("/")[-1] in ("text.prg", "raw.bin", "text.crt") else [[5] * 213] * 112 + [[6] * 213] * 32 + [[5] * 213] * 96)]
    # (the lines where the bar begins and ends change on their way)
    bad = [(x, y) for y in range(240) for x in range(213) if (y, want[y][0]) not in ((112, PALETTE[6]), (144, PALETTE[5])) and got[y][x] != want[y][x]]
    print(f"{name}: {len(bad)} wrong dots", bad[:4])
    raise SystemExit(bool(bad))

out = sys.argv[1]
def save(name, data):
    open(f"{out}/{name}", "wb").write(data)

ramp = bytes(range(256))
save("text.prg", basic(0x1001, text_code(0x100D)))
save("big.prg", basic(0x1201, green(0x120D, 100)))
save("three.prg", basic(0x0401, green(0x040D, 10)))
save("high.prg", prg(0x2000, green(0x2000, 20)))
save("text.crt", vic_crt([(0xA000, cart(text_code(0xA009))), (0x6000, ramp * 32)]))
save("a000.prg", prg(0xA000, cart(pages(0xA8, 0xAF, "ad05b0c930f001e8")).ljust(8192)[:2048] + ramp * 8))     # LDA B005: "0", the other half
save("both.prg", prg(0x6000, ramp * 32 + cart(pages(0x60, 0x7F))))
save("raw.bin", cart(text_code(0xA009)))
# ROM can't be written; where nothing is, the RAM isn't either
save("half.bin", cart(pages(0xA8, 0xAF, "a9558d00a8ad00a8f001e8a9558d0020a900ad0020c955d001e8"))[:2048] + ramp * 8 + ramp * 16)
save("disk.d64", d64(basic(0x1001, green(0x100D, 8))))
save("tape.tap", tap(basic(0x1001, green(0x100D))))
