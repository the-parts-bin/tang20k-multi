#!/usr/bin/env python3
"""roms.py EMUTOS.zip OUT_DIR [TOS]: tos.img, 256 KB for the SPI flash, and tos.hex for the
simulation, from EmuTOS (its English one with 50 Hz) or from the TOS given."""
import sys
import zipfile

if sys.argv[3:] and sys.argv[3]:
    d = open(sys.argv[3], "rb").read()
else:
    d = zipfile.ZipFile(sys.argv[1]).read("emutos-256k-1.4/etos256uk.img")
assert len(d) in (192 << 10, 256 << 10), f"{len(d)} bytes, not 192 or 256 KB"
assert d[0] == 0x60, "it doesn't begin like a TOS"
d = d.ljust(256 << 10, b"\xff")
open(sys.argv[2] + "/tos.img", "wb").write(d)
open(sys.argv[2] + "/tos.hex", "w").write("".join(f"{d[i]:02x}{d[i + 1]:02x}\n" for i in range(0, len(d), 2)))
