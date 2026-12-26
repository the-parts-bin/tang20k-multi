#!/usr/bin/env python3
"""roms.py OUT_DIR KERNAL BASIC CHARS [DOS]: kernal.hex, basic.hex, chars.hex and dos.hex
for $readmemh, from the files of a VIC-20's ROMs (PAL). Without a DOS the drive gets ours, the
C64 core's dos/dos.hex."""
import sys

out, *files = sys.argv[1:]
files = (files + [""] * 4)[:4]
if not all(files[:3]):
    raise SystemExit("There are no free ROMs for a VIC-20: make roms KERNAL=FILE BASIC=FILE CHARS=FILE [DOS=FILE]\n"
                     "(901486-07, the PAL machine's, 901486-01 and 901460-03)")
rom = lambda f: open(f, "rb").read()
dos = rom(files[3]) if files[3] else bytes(int(x, 16) for x in open("../c64/dos/dos.hex"))
for name, d, size in (("kernal", rom(files[0]), 8192), ("basic", rom(files[1]), 8192), ("chars", rom(files[2]), 4096), ("dos", dos, 16384)):
    assert len(d) == size, f"{name}: {len(d)} bytes, not {size}"
    open(f"{out}/{name}.hex", "w").write("".join(f"{b:02x}\n" for b in d))
