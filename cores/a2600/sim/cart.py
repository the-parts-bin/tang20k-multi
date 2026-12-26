#!/usr/bin/env python3
"""A test cartridge for the simulation, 8 KB in two banks with a Superchip, and what must come of it.

  cart.py make  ntsc|pal OUT          262 or 312 lines a frame
  cart.py check ntsc|pal PICTURE.ppm SOUND.wav

It shows 72 stripes of all 128 colours, the playfield over the background, and above them
eight bands whose colours are bytes: one of each bank, whether the Superchip's RAM
keeps what is written, which directions, fire button and switches have been on, and
in how many of the stripes' lines paddle 1 was still charging."""
import sys
import wave

OPS = {"sei": 0x78, "cld": 0xD8, "txs": 0x9A, "txa": 0x8A, "dex": 0xCA, "inx": 0xE8, "dey": 0x88, "rts": 0x60, "asl": 0x0A, "clc": 0x18,
       "lda#": 0xA9, "ldx#": 0xA2, "ldy#": 0xA0, "eor#": 0x49, "and#": 0x29, "adc#": 0x69, "cpx#": 0xE0,
       "lda": 0xA5, "sta": 0x85, "ora": 0x05, "inc": 0xE6, "bit": 0x24, "stx": 0x86, "ldazx": 0xB5, "stazx": 0x95,
       "ldaa": 0xAD, "staax": 0x9D, "cmpax": 0xDD, "jmp": 0x4C, "jsr": 0x20,
       "bne": 0xD0, "beq": 0xF0, "bpl": 0x10, "bmi": 0x30}
VSYNC, VBLANK, WSYNC, COLUPF, COLUBK, CTRLPF, PF0, PF1, PF2 = 0, 1, 2, 8, 9, 10, 13, 14, 15
AUDC0, AUDF0, AUDV0, INPT0, INPT4 = 0x15, 0x17, 0x19, 0x38, 0x3C
SWCHA, SWCHB = 0x280, 0x282


def assemble(at, text):
    lines = [l.split() for l in text.splitlines() if l.strip()]
    where = {}
    for final in (False, True):
        out = bytearray()
        for l in lines:
            if l[0].endswith(":"):
                where[l[0][:-1]] = at + len(out)
                continue
            op, arg = l[0], l[1] if len(l) > 1 else None
            out.append(OPS[op])
            if arg is None:
                continue
            v = where.get(arg, at) if arg[0].isalpha() and arg not in globals() else eval(arg, globals())
            if op in ("bne", "beq", "bpl", "bmi"):
                v -= at + len(out) + 1
                assert not final or -128 <= v < 128
                out.append(v & 0xFF)
            elif op in ("jmp", "jsr") or op in ("ldaa", "staax", "cmpax"):
                out += v.to_bytes(2, "little")
            else:
                out.append(v & 0xFF)
    return bytes(out)


def lines(n):
    return f"ldy# {n}\nw{lines.n}:\nsta WSYNC\ndey\nbne w{lines.n}\n" if not setattr(lines, "n", lines.n + 1) else ""


lines.n = 0
FETCH = "ldaa 0x1FF8\nldaa 0x1300\nsta 0x90\nldaa 0x1FF9\nldaa 0x1300\nsta 0x91\nrts"
START = "sei\ncld\nldx# 0xFF\ntxs\nldaa 0x1FF9\njmp 0x1400"


def make(pal):
    vblank, over = (45, 72) if pal else (37, 30)
    main = f"""
ldx# 0
txa
clear:
stazx 0
inx
bne clear
ldx# 127
fill:
txa
eor# 0x5A
staax 0x1000
dex
bpl fill
ldx# 127
test:
txa
eor# 0x5A
cmpax 0x1080
bne differs
dex
bpl test
lda# 0x1C
sta 0x92
differs:
lda# 1
sta CTRLPF
lda# 4
sta AUDC0
lda# 7
sta AUDF0
lda# 15
sta AUDV0
frame:
{lines(over - 2)}
lda# 2
sta WSYNC
sta VSYNC
{lines(2)}
lda# 0
sta WSYNC
sta VSYNC
lda# 2
sta VBLANK
jsr 0x1200
ldaa SWCHA
eor# 0xFF
ora 0x93
sta 0x93
sta WSYNC
lda INPT4
eor# 0xFF
and# 0x80
ora 0x94
sta 0x94
sta WSYNC
ldaa SWCHB
eor# 0xFF
asl
ora 0x95
sta 0x95
ldaa SWCHB
ora 0x96
sta 0x96
{lines(vblank - 3)}
lda# 0
sta WSYNC
sta VBLANK
ldx# 0
band:
ldazx 0x90
sta COLUBK
{lines(6)}
inx
cpx# 8
bne band
lda# 0
sta 0x80
sta 0x82
lda# 112
sta 0x81
ldx# 72
sta WSYNC
stripe:
lda 0x80
sta COLUBK
lda 0x81
sta COLUPF
lda# 0x50
sta PF0
lda# 0xAA
sta PF1
lda# 0x55
sta PF2
bit INPT0
bmi full
inc 0x82
full:
sta WSYNC
lda 0x80
clc
adc# 2
sta 0x80
clc
adc# 112
sta 0x81
bit INPT0
bmi full2
inc 0x82
full2:
sta WSYNC
dex
bne stripe
lda# 0x82
sta VBLANK
stx PF0
stx PF1
stx PF2
lda 0x82
sta 0x97
jmp frame"""
    rom = bytearray(b"\xff" * 8192)
    for bank, byte in ((0, 0x46), (1, 0x9A)):
        def put(at, code):
            i = bank * 4096 + (at & 0xFFF)
            rom[i:i + len(code)] = code
        put(0x1200, assemble(0x1200, FETCH))
        put(0x1300, bytes([byte]))
        put(0x1380, assemble(0x1380, START))
        if bank:
            put(0x1400, assemble(0x1400, main))
        put(0x1FFC, bytes([0x80, 0x13, 0x80, 0x13]))
    return bytes(rom)


def check(pal, picture, sound):
    head, _, data = open(picture, "rb").read().partition(b"255\n")
    y0 = 14 if pal else 46

    def dot(x, y):
        i = (y * 640 + x) * 3
        return data[i:i + 3]
    colour, bad = {}, []
    for s in range(72):
        for line in range(4):
            y = y0 + 98 + s * 4 + line
            for b in range(40):
                want = s + 56 if (b % 2 == 0) == (b < 20) else s
                for dx in (0, 15):
                    if colour.setdefault(want, dot(b * 16 + dx, y)) != dot(b * 16 + dx, y):
                        bad.append((b * 16 + dx, y))
    print(f"{len(bad)} dots wrong {bad[:3]}, {len(set(colour.values()))} colours for {len(colour)}")
    # (the two palettes have some of their colours more than once)
    ok = not bad and len(colour) == 128 and len(set(colour.values())) > 90
    want = {0: {0x46}, 1: {0x9A}, 2: {0x1C}, 3: {0x80 if pal else 0x90}, 4: {0 if pal else 0x80}, 5: {0x80 if pal else 0x86},
            6: {0x3F if pal else 0xFF}, 7: set(range(98, 110)) if pal else {0}}
    for band, values in want.items():
        for y in (y0 + band * 12, y0 + band * 12 + 11):
            is_ = {dot(x, y) for x in range(640)}
            if len(is_) != 1 or not is_ <= {colour[v >> 1] for v in values}:
                print(f"band {band}, line {y}: {len(is_)} colours, {[k * 2 for k, c in colour.items() if c in is_][:9]}, not {values}")
                ok = False
    if any(data[:y0 * 640 * 3]):
        print("something above the picture")
        ok = False
    w = wave.open(sound)
    pcm = memoryview(w.readframes(w.getnframes())).cast("h")[-9600:]
    print("sound", min(pcm), max(pcm))
    return ok and max(pcm) - min(pcm) > 8000


what, system = sys.argv[1:3]
if what == "make":
    open(sys.argv[3], "wb").write(make(system == "pal"))
else:
    ok = check(system == "pal", *sys.argv[3:5])
    print(f"a2600 {system}:", "pass" if ok else "FAILED")
    sys.exit(not ok)
