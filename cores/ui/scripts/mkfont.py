#!/usr/bin/env python3
"""rtl/font.hex and rtl/screen.hex: mkfont.py [Uni2-VGA16.psf.gz]

The font is Dmitry Bolkhovityanov's u_vga16 (rtl/FONT-LICENSE) as Debian's
console-setup has it: characters 0x20-0x7e, and at 0x80 those in EXTRA, which
firmware/src/menu_ui.h names. The screen is what is there before the BL616
writes to it."""
import gzip
import os
import struct
import sys

EXTRA = "│─┌┐└┘├┤█░▲▼→←·"
here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../rtl")
d = gzip.open(sys.argv[1] if len(sys.argv) > 1 else "/usr/share/consolefonts/Uni2-VGA16.psf.gz").read()
magic, mode, h = struct.unpack_from("<HBB", d)
assert magic == 0x0436 and h == 16
n = 512 if mode & 1 else 256
where, g, seq = {}, 0, False
for (u,) in struct.iter_unpack("<H", d[4 + n * h:]):
    if u == 0xFFFF:
        g, seq = g + 1, False
    elif u == 0xFFFE:
        seq = True
    elif not seq:
        where.setdefault(u, g)
font = [bytes(16)] * 256
for code, ch in [(c, chr(c)) for c in range(0x20, 0x7F)] + [(0x80 + i, c) for i, c in enumerate(EXTRA)]:
    k = where[ord(ch)]
    font[code] = d[4 + k * h:4 + k * h + h]
with open(here + "/font.hex", "w") as f:
    f.writelines(f"{b:02x}\n" for c in font for b in c)

text = "Waiting for the BL616 (it needs the firmware from tang20k-multi)"
cells = [0x0720] * 4096
at = 14 * 80 + (80 - len(text)) // 2
for i, c in enumerate(text):
    cells[at + i] = 0x0700 | ord(c)
with open(here + "/screen.hex", "w") as f:
    f.writelines(f"{c:04x}\n" for c in cells)
