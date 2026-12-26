#!/usr/bin/env python3
"""The menu on the PC with damaged cards: it may show an error or less than is
there, but not crash (build/preview has the sanitizers on)."""
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

B = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../build")
good = open(B + "/card.img", "rb").read()
# Where it matters: the filesystem's own sectors, the cores' headers, the covers' index
spots = [i for i in range(0, len(good), 512)
         if i < 4 << 20 and any(good[i:i + 512]) or good[i:i + 4] in (b"T20C", b"T2CV")]


def run(d, i):
    r = random.Random(i)
    b = bytearray(good)
    for _ in range(r.choice((1, 5, 100, 1000))):
        b[r.choice(spots) + r.randrange(512)] = r.randrange(256)
    p = f"{d}/{i}.img"
    with open(p, "wb") as f:
        f.write(b)
    x = subprocess.run([B + "/preview", f"{d}/{i % 8}.ppm", "++r.r.ea.12.<>dr.a.d.d.", p], capture_output=True, text=True)
    os.truncate(p, 0)
    if x.returncode or "WRONG" in x.stdout:
        print(f"damage {i}: {x.stdout[-300:]} {x.stderr[:800]}")
        return -1
    return "at [NES]" in x.stdout or "at [PC" in x.stdout or "at [" in x.stdout


with tempfile.TemporaryDirectory() as d, ThreadPoolExecutor(6) as ex:
    res = list(ex.map(lambda i: run(d, i), range(2000)))
print(f"2000 damaged cards: {res.count(True)} with a menu all the same, {res.count(False)} with an error, {res.count(-1)} CRASHED")
sys.exit(-1 in res)
