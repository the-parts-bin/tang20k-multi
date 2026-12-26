#!/usr/bin/env python3
"""mkimage.py IN.bin OUT.img: the program with the header the boot ROM looks
for (hw.h's fw_header_t)."""
import struct
import sys
code = open(sys.argv[1], "rb").read()
code += bytes(-len(code) % 4)
if len(code) > 0x80000 - 32:
    sys.exit(f"{len(code)} bytes: too big")
total = sum(struct.unpack(f"<{len(code) // 4}I", code)) & 0xFFFFFFFF
open(sys.argv[2], "wb").write(struct.pack("<8I", 0x464C3254, len(code), 0xF00000, 0xF00000, total, 0, 0, 0) + code)
print(f"{sys.argv[2]}: {len(code)} bytes")
