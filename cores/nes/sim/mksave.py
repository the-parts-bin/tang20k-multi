#!/usr/bin/env python3
"""A cartridge (MMC1, 32 KB, battery) for the simulation of the saves: mksave.py OUT.nes [scratch]
It counts its starts at $6000 and writes the RAM in several ways, then rests, or
with scratch goes on writing at $7000 for good. tb.cpp knows what must come out."""
import sys

code = bytes([
    0x78, 0xD8, 0xA2, 0xFF, 0x9A,       # sei cld ldx #$ff txs
    0xEE, 0x00, 0x60,                   # inc $6000    (two writes in a row)
    0xAD, 0x00, 0x60,                   # lda $6000
    0x49, 0xFF, 0x8D, 0xFF, 0x7F,       # eor #$ff, sta $7fff
    0xEE, 0x01, 0x71,                   # inc $7101
    0xA2, 0x00,                         # ldx #0
    0x8A, 0x4D, 0x00, 0x60,             # loop: txa, eor $6000
    0x9D, 0xFF, 0x61,                   # sta $61ff,x  (over the sectors' border)
    0xE8, 0xD0, 0xF6])                  # inx, bne loop
at = 0xC000 + len(code)
code += (bytes([0xEE, 0x00, 0x70]) if "scratch" in sys.argv else b"") + bytes([0x4C, at & 255, at >> 8])
prg = bytearray(b"\xea" * 32768)
prg[0x4000:0x4000 + len(code)] = code
for v in range(0x7FFA, 0x8000, 2):
    prg[v:v + 2] = (0xC000).to_bytes(2, "little")
open(sys.argv[1], "wb").write(b"NES\x1a" + bytes([2, 0, 0x12, 0]) + bytes(8) + prg)
