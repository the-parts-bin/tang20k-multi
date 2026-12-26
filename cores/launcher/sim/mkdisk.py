#!/usr/bin/env python3
"""mkdisk.py OUT.img [GAMES]: an exFAT partition as the menu wants it, with
made-up cores, games and covers. Needs exfatprogs, udisksctl (no root), PIL."""
import colorsys
import os
import random
import struct
import subprocess
import sys
import time

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../..")


def sh(*a):
    r = subprocess.run(a, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode:
        sys.exit(f"{a[0]}: {r.stderr or r.stdout}")
    return r.stdout


def cover(path, name, size, rnd):
    from PIL import Image, ImageDraw, ImageFont
    w, h = size
    im = Image.new("RGB", size)
    d = ImageDraw.Draw(im)
    hue = rnd.random()

    def colour(k, s, v):
        return tuple(int(255 * c) for c in colorsys.hsv_to_rgb(hue + k, s, v))
    for y in range(h):
        d.line((0, y, w, y), colour(0.15 * y / h, 0.75, 0.9 - 0.6 * y / h))
    for _ in range(9):
        x, y, r = rnd.randrange(w), rnd.randrange(h), rnd.randrange(w // 12, w // 3)
        d.ellipse((x - r, y - r, x + r, y + r), colour(rnd.random() / 3, 0.6, 0.8))
    f = ImageFont.load_default(w // 9)
    for i, word in enumerate(name.split()[:5]):
        d.text((w // 14, h // 12 + i * w // 8), word, "white", f)
    im.save(path, quality=88)


def fill(m, games):
    rnd = random.Random(5)
    for d in "cores", "images/nes", "images/pc", "menu":
        os.makedirs(f"{m}/{d}")
    for i in range(6):  # every other one goes again: holes, for a covers' file in pieces
        with open(f"{m}/cores/hole{i}", "wb") as f:
            f.write(bytes(20000))
            f.flush()
            os.fsync(f.fileno())
    for name, flags, folder in (("pcxt", 1, b"pc"), ("nes", 5, b"nes"), ("pcat", 1, b"pc"), ("sokoban", 0, b""),
                                ("gb", 5, b"gb"), ("sms", 5, b"sms"), ("gg", 5, b"gg"), ("snes", 5, b"snes")):
        h = bytearray(5000)
        struct.pack_into("<4sHH", h, 0, b"T20C", 1, 1024)
        struct.pack_into("<II24s", h, 36, flags, 0, name.encode())
        struct.pack_into("<24s", h, 836, folder)
        with open(f"{m}/cores/{name}.t20", "wb") as f:
            f.write(h)
    with open(f"{m}/cores/broken.t20", "wb") as f:
        f.write(b"no" * 3000)
    names = ["Legend of the Lost Key, The (U) (PRG1)", "Alter Garden (U) [!]", "Brick & Mortar", "moon patrol",
             "Zebra Racing 2 (E)", "1944 - The Loop", "Castle_of_Glass", "Größenwahn",
             "A Very Long Name That Just Goes On And On Without Any End (Japan)"]
    a = "Super Mega Tiny Dark Happy Lost Final Turbo".split()
    b = "Dragon Racer Castle Quest Robot Garden Ninja Tennis".split()
    while len(names) < games:
        n = f"{rnd.choice(a)} {rnd.choice(b)} {rnd.randrange(1, 999)} (U)"
        if n not in names:
            names.append(n)
    for i, n in enumerate(names):
        with open(f"{m}/images/nes/{n}.{'NES' if i % 7 == 3 else 'nes'}", "wb") as f:
            f.write(bytes(16 + (24 << 10) * (1 + i % 3)))
        if i % 9 != 2:
            cover(f"{m}/images/nes/{n}.cover.jpg", n, ((300, 209), (400, 550), (559, 768))[min(i % 9, 2)], rnd)
    for n, size in (("FreeDOS 1.3", 1474560), ("Windows 3.1", 3 << 20), ("empty", 0)):
        with open(f"{m}/images/pc/{n}.img", "wb") as f:
            f.truncate(size)


def mount(dev):
    for _ in range(50):  # (a desktop mounts it by itself)
        m = subprocess.run(["findmnt", "-no", "TARGET", dev], capture_output=True, text=True).stdout.strip()
        if m:
            return m
        time.sleep(0.1)
    sh("udisksctl", "mount", "-b", dev)
    return sh("findmnt", "-no", "TARGET", dev).strip()


def attach(out):
    return sh("udisksctl", "loop-setup", "-f", out).split()[-1].rstrip(".")


def main():
    out, games = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 9
    with open(out, "wb") as f:
        f.truncate((24 << 20) + games * 300_000)
    sh("mkfs.exfat", "-c", "4K", out)
    dev = attach(out)
    try:
        m = mount(dev)
        fill(m, games)
        for i in 0, 2, 4:
            os.remove(f"{m}/cores/hole{i}")
    finally:
        sh("udisksctl", "unmount", "-b", dev)
        # Gone already if the desktop mounted it; not if it was locked and we did
        subprocess.run(["udisksctl", "loop-delete", "--no-user-interaction", "-b", dev], capture_output=True)
    dev = attach(out)  # anew: only then does Linux look for room from the start
    try:
        print(sh(sys.executable, ROOT + "/tools/covers.py", mount(dev)), end="")
    finally:
        sh("udisksctl", "unmount", "-b", dev)
        # Gone already if the desktop mounted it; not if it was locked and we did
        subprocess.run(["udisksctl", "loop-delete", "--no-user-interaction", "-b", dev], capture_output=True)
    sh("fsck.exfat", "-n", out)


main()
