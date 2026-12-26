#!/usr/bin/env python3
"""The DSP chips' ROMs without the first DSP-1's, which SNESTang never uses (it gives
its games the later 1B, which does the same without the bugs): dsproms.py
cache/snestang/src/chip/DSP. Three block RAMs less, and the packed core has to fit
the BL616."""
import sys
for kind, skip, words in (("p", 0x4F2, 8096), ("d", 0x400, 7168)):
    w = open(f"{sys.argv[1]}/dsp11b23410_{kind}.hex").read().split()
    assert len(w) == words
    text = "".join(x + "\n" for x in w[skip:])
    out = f"{sys.argv[1]}/dsp1b23410_{kind}.hex"
    try:
        same = open(out).read() == text
    except FileNotFoundError:
        same = False
    if not same:
        open(out, "w").write(text)
