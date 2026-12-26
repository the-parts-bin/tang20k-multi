#!/usr/bin/env python3
"""roms.py cbios.zip OUT_DIR [BIOS]: bios.hex and logo.hex for $readmemh, from C-BIOS or from
the 32 KB of a real MSX1's ROM"""
import sys
import zipfile

z = zipfile.ZipFile(sys.argv[1])
rom = lambda name: z.read(f"cbios-0.36/roms/{name}.rom")
bios, logo = rom("cbios_main_msx1"), rom("cbios_logo_msx1").rstrip(b"\xff")
if len(sys.argv) > 3 and sys.argv[3]:
    bios, logo = open(sys.argv[3], "rb").read(), b""
assert len(bios) == 32768 and len(logo) <= 4096
for name, d, size in (("bios", bios, 32768), ("logo", logo, 4096)):
    open(f"{sys.argv[2]}/{name}.hex", "w").write("".join(f"{b:02x}\n" for b in d.ljust(size, b"\xff")))
