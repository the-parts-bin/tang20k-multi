#!/usr/bin/env python3
"""tools/cardcopy.py on a scratch card full of gaps. Needs exfatprogs and udisksctl; no root."""
import os
import random
import re
import subprocess
import sys
import tempfile
import time

TOOL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../tools/cardcopy.py")
rnd = random.Random(5)
bad = 0


def expect(ok, what):
    global bad
    if not ok:
        bad += 1
        print("FAILED:", what)


def sh(*a):
    r = subprocess.run(a, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode:
        sys.exit(f"{a[0]}: {r.stderr or r.stdout}")
    return r.stdout


def tool(*a):
    r = subprocess.run([sys.executable, TOOL, *a], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


class Mounted:
    def __init__(self, img):
        self.img = img

    def __enter__(self):
        self.dev = sh("udisksctl", "loop-setup", "--no-user-interaction", "-f", self.img).split()[-1].rstrip(".")
        for i in range(60):  # (a desktop mounts it by itself)
            m = subprocess.run(["findmnt", "-no", "TARGET", self.dev], capture_output=True, text=True).stdout.strip()
            if m:
                return m
            time.sleep(0.1)
            if i == 30:
                subprocess.run(["udisksctl", "mount", "--no-user-interaction", "-b", self.dev], capture_output=True)
        sys.exit("not mounted")

    def __exit__(self, *_):
        sh("udisksctl", "unmount", "--no-user-interaction", "-b", self.dev)
        subprocess.run(["udisksctl", "loop-delete", "--no-user-interaction", "-b", self.dev], capture_output=True)
        time.sleep(0.5)


with tempfile.TemporaryDirectory() as d:
    img, src = d + "/card.img", d + "/src"
    os.truncate(os.open(img, os.O_CREAT | os.O_RDWR), 200 << 20)
    sh("mkfs.exfat", "-c", "4K", img)
    os.makedirs(src + "/sub")
    games = {f"game {i} é.md": rnd.randbytes(rnd.randrange(1, 3 << 20)) for i in range(12)}
    games["sub/deep.md"] = rnd.randbytes(500000)
    games["empty.md"] = b""
    for n, b in games.items():
        open(f"{src}/{n}", "wb").write(b)
    with Mounted(img) as m:
        for i in range(400):
            open(f"{m}/f{i}", "wb").write(bytes(20000))
        for i in range(0, 400, 2):
            os.remove(f"{m}/f{i}")
    with Mounted(img) as m:  # Linux starts at the first gap again
        open(m + "/plain.bin", "wb").write(games["sub/deep.md"])
    code, said = tool("check", img)
    expect(code == 1 and "plain.bin" in said and "1 in several pieces" in said, f"check of a split file: {said}")
    with Mounted(img) as m:
        code, said = tool("copy", "--compare", "images/md", src, "--card", m, "--device", img)
        expect(code == 0 and "14 to copy" in said, f"copy: {said}")
        expect("each of them is in one piece" in said and "still" not in said, f"copy checks: {said}")
        code, said = tool("copy", "images/md", src, "--card", m, "--device", img)
        expect(code == 0 and "14 files are on the card already, 0 to copy" in said, f"copy again: {said}")
        for n, b in games.items():
            expect(open(f"{m}/images/md/{n}", "rb").read() == b, f"contents of {n}")
        expect(not [n for n in os.listdir(m) if n.startswith(".cardcopy")], "something left behind")
    code, said = tool("check", img)
    expect(code == 1 and "1 in several pieces" in said, f"check after copying: {said}")
    # What it says of the pieces, against exfatprogs
    for n in ["plain.bin", *("images/md/" + n for n in games if games[n])]:
        out = subprocess.run(["dump.exfat", "-c", "-d", "/" + n, img], capture_output=True, text=True).stdout
        chain = re.findall(r"\b\d+:\d+\b", out[out.find("Cluster chain"):])
        expect(chain and (len(chain) > 1) == (n == "plain.bin"), f"dump.exfat, {n}: {chain}")
    with Mounted(img) as m:
        code, said = tool("mend", "plain.bin", "--card", m, "--device", img)
        expect(code == 0, f"mend: {said}")
        expect(open(m + "/plain.bin", "rb").read() == games["sub/deep.md"], "contents after mending")
        big = src + "/big"
        os.truncate(os.open(big, os.O_CREAT | os.O_RDWR), 300 << 20)
        code, said = tool("copy", "images/md", big, "--card", m, "--device", img)
        expect(code and "MB free" in said and not os.path.exists(m + "/images/md/big"), f"too big: {said}")
    # New gaps every time, and little room in the end
    for k in range(6):
        with Mounted(img) as m:
            names = sorted(os.listdir(m + "/images/md")) if k else []
            for n in names[k::3]:
                if n.endswith(".md"):
                    os.remove(f"{m}/images/md/{n}")
            os.makedirs(src + f"{k}")
            for i in range(10):
                open(f"{src}{k}/{k} {i}.md", "wb").write(rnd.randbytes(rnd.randrange(1, 4 << 20)))
            code, said = tool("copy", "images/md", src + f"{k}", "--card", m, "--device", img)
            expect(code == 0 and "each of them is in one piece" in said and "still" not in said, f"round {k}: {said}")
    code, said = tool("check", img)
    expect(code == 0 and " 0 in several pieces" in said, f"check after mending: {said}")
    sh("fsck.exfat", "-n", img)
print("FAILED" if bad else "pass")
sys.exit(bad != 0)
