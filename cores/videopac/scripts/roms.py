#!/usr/bin/env python3
"""roms.py BIOS OUT.hex: the Videopac+'s BIOS, a file of 1024 bytes, for $readmemh"""
import sys
import zlib

KNOWN = {0xE20A9F41: "Philips Videopac+ G7400", 0x11647CA5: "Brandt Jopac"}
d = open(sys.argv[1], "rb").read()
if len(d) != 1024:
    sys.exit(f"{sys.argv[1]}: {len(d)} bytes, not a Videopac's BIOS (1024)")
print("BIOS:", KNOWN.get(zlib.crc32(d), "not one that is known here"))
open(sys.argv[2], "w").write("".join(f"{b:02x}\n" for b in d))
