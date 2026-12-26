#!/usr/bin/env python3
"""roms.py OPEN_DIR OUT_DIR [KERNAL BASIC CHARS DOS]: kernal.hex, basic.hex, chars.hex and
dos.hex for $readmemh, from the Open ROMs or from the files given (an empty name: not that
one; KERNAL and BASIC only together). Without a DOS the drive gets ours, dos/dos.hex. A KERNAL
file of 16 KB has the BASIC in its first half."""
import sys

out, files = sys.argv[2], (sys.argv[3:] + [""] * 4)[:4]
rom = lambda f: open(f, "rb").read()
kernal, basic = files[:2]
if kernal:
    kernal = rom(kernal)
    if len(kernal) == 16384:
        basic, kernal = kernal[:8192], kernal[8192:]
    else:
        assert basic, "a KERNAL needs its BASIC too"
        basic = rom(basic)
else:
    assert not basic, "a BASIC needs its KERNAL too"
    kernal, basic = rom(sys.argv[1] + "/kernal.rom"), rom(sys.argv[1] + "/basic.rom")
chars = rom(files[2] or sys.argv[1] + "/chars.rom")
dos = rom(files[3]) if files[3] else bytes(int(x, 16) for x in open("dos/dos.hex"))
for name, d, size in (("kernal", kernal, 8192), ("basic", basic, 8192), ("chars", chars, 4096), ("dos", dos, 16384)):
    assert len(d) == size, f"{name}: {len(d)} bytes, not {size}"
    open(f"{out}/{name}.hex", "w").write("".join(f"{b:02x}\n" for b in d))
