#!/usr/bin/env python3
"""fw/font_data.c: DejaVu Sans, anti-aliased, Latin-1, in the menu's sizes
(gfx.h's font_t). Needs PIL; the result is kept in the repository."""
import os
from PIL import Image, ImageDraw, ImageFont

D = "/usr/share/fonts/truetype/dejavu/"
W = 512
out = ["// Made by tools/mkfont.py from DejaVu Sans (fw/FONT-LICENSE)", '#include "gfx.h"', ""]
for name, file, size in (("small", "DejaVuSans.ttf", 13), ("medium", "DejaVuSans.ttf", 17), ("large", "DejaVuSans-Bold.ttf", 25)):
    f = ImageFont.truetype(D + file, size)
    ascent, descent = f.getmetrics()
    sheet = Image.new("L", (W, 1024))
    draw = ImageDraw.Draw(sheet)
    x = y = 0
    row = ascent + descent + 2
    g = []
    for c in range(256):
        if c < 32 or 127 <= c < 160:
            g.append("{0,0,0,0,0,0,0}")
            continue
        ch = chr(c)
        l, t, r, b = f.getbbox(ch)
        adv = round(f.getlength(ch))
        w, h = r - l, b - t
        if w <= 0 or h <= 0:
            g.append(f"{{0,0,0,0,{adv},0,0}}")
            continue
        if x + w + 1 > W:
            x, y = 0, y + row
        draw.text((x - l, y - t), ch, font=f, fill=255)
        g.append(f"{{{x},{y},{w},{h},{adv},{l},{t}}}")
        x += w + 1
    data = sheet.crop((0, 0, W, y + row)).tobytes()
    out.append(f"static const uint8_t {name}[{len(data)}] __attribute__((aligned(64))) = {{")
    out += ["    " + ",".join(map(str, data[i:i + 32])) + "," for i in range(0, len(data), 32)]
    out.append("};")
    out.append(f"const font_t font_{name} = {{ {name}, {W}, {ascent + descent}, {ascent}, {{")
    out += ["    " + ", ".join(g[i:i + 8]) + "," for i in range(0, 256, 8)]
    out.append("} };\n")
    print(name, size, "pixels:", len(data), "bytes, line", ascent + descent)
open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../fw/font_data.c"), "w").write("\n".join(out))
