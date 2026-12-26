#!/usr/bin/env python3
"""Builds usb8.c with SDCC (4.5) for its pdk15 target: usb8.hex, 16 bits a word.

  mkfw.py [-o usb8.hex] [--sdcc PATH] [--words 2048] [-D...]

SDCC's own __gptrget (pointers to RAM or ROM) goes through the return stack in
RAM, which usb8_cpu doesn't have: ours reads RAM only. The program is checked
for instructions that usb8_cpu doesn't have."""
import argparse, os, re, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument("-o", default=os.path.join(here, "../usb8.hex"))
ap.add_argument("--sdcc", default="sdcc")
ap.add_argument("--share")
ap.add_argument("--words", type=int, default=2048)
ap.add_argument("--keep")
ap.add_argument("-D", action="append", default=[])
o = ap.parse_args()


def ok(w):
    op, k = w >> 8, w & 255
    if w >> 15: return False
    if op == 0: return k in (0, 0x72, 0x73, 0x7a) or 0x60 <= k <= 0x6e and k != 0x66
    if op == 1: return k == 2 or 0x10 <= (k & 0x7f) < 0x20      # (sp: written once, at the start)
    if op in (2, 7, 0x0a) or 0x10 <= op < 0x30 or 0x40 <= op < 0x48 or 0x50 <= op < 0x58: return True
    if 0x30 <= op < 0x38: return (k & 0x7f) < 0x20 and ((k & 0x7f) >= 0x10 or (w >> 7 & 7) < 2 and k & 0x7f == 0)
    return op >= 0x60


with tempfile.TemporaryDirectory() as t:
    t = o.keep or t
    os.makedirs(t, exist_ok=True)
    open(t + "/gptr.asm", "w").write("\t.module gptr\n\t.globl __gptrget\n\t.area CODE\n__gptrget::\n\tidxm a, p\n\tret\n.area PREG (ABS)\n\t.org 0\np::\n\t.ds 2\n".replace("\n.area", "\n\t.area"))
    env = dict(os.environ)
    d = os.path.dirname(o.sdcc)
    if d: env["PATH"] = d + ":" + env["PATH"]
    inc = [f"-I{o.share}/include", f"-L{o.share}/lib/pdk15"] if o.share else []
    run = lambda *a: subprocess.run(a, cwd=t, env=env, check=True)
    run("sdaspdk15", "-plosgff", "gptr.rel", "gptr.asm")
    run("sdcc", "-mpdk15", "--opt-code-size", *inc, *["-D" + x for x in o.D], "-c", "-o", "usb8.rel", os.path.join(here, "usb8.c"))
    run("sdcc", "-mpdk15", *inc, "--out-fmt-ihx", "-o", "usb8.ihx", "usb8.rel", "gptr.rel")
    b = {}
    for l in open(t + "/usb8.ihx"):
        n, a, y = int(l[1:3], 16), int(l[3:7], 16), int(l[7:9], 16)
        if y == 0:
            for i in range(n): b[a + i] = int(l[9 + 2 * i:11 + 2 * i], 16)
    m = open(t + "/usb8.map", errors="ignore").read()
used = max(b) // 2 + 1
w = [b.get(2 * i, 0) | b.get(2 * i + 1, 0) << 8 for i in range(used)]
w[0x10] = 0 if w[0x10] == 0x7b else w[0x10]                     # the interrupt vector's reti
bad = [f"{i:03x}: {x:04x}" for i, x in enumerate(w) if not ok(x)]
if bad: sys.exit("instructions usb8_cpu doesn't have: " + ", ".join(bad))
ram = sum(int(s, 16) for n, s in re.findall(r"^(DATA|OSEG)\s+[0-9A-F]+\s+([0-9A-F]+) =", m, re.M))
print(f"{used} words of {o.words}, {ram} bytes of variables (168 at most)")
if ram + 2 > 0xa8: sys.exit("too many variables")
if used > o.words: sys.exit("too big")
open(o.o, "w").write("".join(f"{x:04x}\n" for x in w + [0] * (o.words - used)))
