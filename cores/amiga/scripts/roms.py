#!/usr/bin/env python3
"""roms.py aros.rom.cpp OUT_DIR [KICKSTART]: kick.img, 1 MB for the SPI flash, and kick.hex for
the simulation: 512 KB for F80000 and 512 KB for E00000. From AROS, or from a Kickstart of 256 or
512 KB, or one of 1 MB as AROS' and the CD32's are: E00000 first."""
import re
import sys
import zlib

if sys.argv[3:] and sys.argv[3]:
    d = open(sys.argv[3], "rb").read()
else:
    s = open(sys.argv[1]).read()
    s = s[s.index("arosrom[569200] = {") + 19:]
    d = zlib.decompress(bytes(int(x, 16) for x in re.findall(r"0x([0-9a-f]{2})\b", s[:s.index("}")])), 47)
assert len(d) in (256 << 10, 512 << 10, 1024 << 10), f"{len(d)} bytes, not 256 KB, 512 KB or 1 MB"
if len(d) == 1024 << 10:
    d = d[512 << 10:] + d[:512 << 10]
elif len(d) == 256 << 10:
    d += d
assert d[:2] in (b"\x11\x11", b"\x11\x14"), "it doesn't begin like a Kickstart (an encrypted one?)"
d = d.ljust(1024 << 10, b"\xff")
open(sys.argv[2] + "/kick.img", "wb").write(d)
open(sys.argv[2] + "/kick.hex", "w").write("".join(f"{d[i]:02x}{d[i + 1]:02x}\n" for i in range(0, len(d), 2)))
