#!/usr/bin/env python3
"""roms.py zx8x.mif OUT.hex: the ZX81's ROM (8 KB) and the ZX80's (4 KB) for $readmemh"""
import re
import sys

m = [0] * 12288
for at, data in re.findall(r"^([0-9A-F]{4}): ([0-9A-F ]+);", open(sys.argv[1]).read(), re.M):
    for i, b in enumerate(data.split()):
        m[int(at, 16) + i] = int(b, 16)
assert m[:2] == [0xD3, 0xFD] and m[8192] != 0
open(sys.argv[2], "w").write("".join(f"{b:02x}\n" for b in m))
