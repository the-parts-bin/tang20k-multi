#!/usr/bin/env python3
"""xf_create of exfat.c on this PC: the files it makes, as Linux and fsck.exfat
see them, a full card and full directories, the power going off after every
single write, damaged filesystems. Needs exfatprogs and udisksctl; no root.
Under half a minute."""
import os
import random
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "../../src")
rnd = random.Random(5)
bad = 0


def expect(ok, what):
    global bad
    if not ok:
        bad += 1
        print("FAILED:", what)


def sh(*a, ok=True):
    r = subprocess.run(a, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if ok and r.returncode:
        sys.exit(f"{a[0]}: {r.stderr or r.stdout}")
    return r.stdout


class Mounted:
    def __init__(self, img):
        self.img = img

    def __enter__(self):
        self.dev = sh("udisksctl", "loop-setup", "-f", self.img).split()[-1].rstrip(".")
        for _ in range(50):  # (a desktop mounts it by itself)
            m = sh("findmnt", "-no", "TARGET", self.dev, ok=False).strip()
            if m:
                return m
            time.sleep(0.1)
        sh("udisksctl", "mount", "-b", self.dev)
        return sh("findmnt", "-no", "TARGET", self.dev).strip()

    def __exit__(self, *_):
        sh("udisksctl", "unmount", "-b", self.dev)
        # Gone already if the desktop mounted it; not if it was locked and we did
        subprocess.run(["udisksctl", "loop-delete", "--no-user-interaction", "-b", self.dev], capture_output=True)


def build(out, main):
    sh("gcc", "-O1", "-g", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined", "-fno-sanitize-recover",
       "-I", SRC, f"{HERE}/{main}", SRC + "/exfat.c", "-o", out)


with tempfile.TemporaryDirectory() as d:
    make, find = d + "/make", d + "/find"
    build(make, "exfat_make.c")
    build(find, "exfat_find.c")

    def create(img, *paths, size=8192, cut=1 << 30):
        r = subprocess.run([make, img, str(cut), str(size), *paths], capture_output=True, text=True)
        expect(r.returncode == 0, f"{paths[:3]}: {r.stderr[:600]}")
        said = r.stdout.split()
        return [int(x) for x in said[:-1]], int(said[-1]) if said else 0

    def read(img, path, tag=""):
        out = f"{d}/o{tag}"
        r = subprocess.run([find, img, path, out], capture_output=True, text=True)
        expect(r.returncode == 0, f"{path}: {r.stderr[:600]}")
        said = [int(x) for x in r.stdout.split()[:4]]
        return said, open(out, "rb").read() if said and said[0] == 0 else None

    def fsck(img):
        r = subprocess.run(["fsck.exfat", "-n", img], capture_output=True, text=True)
        return r.returncode == 0 and "clean" in r.stdout, r.stdout + r.stderr

    def fresh(name, cluster, mb):
        img = f"{d}/{name}.img"
        with open(img, "wb") as f:
            f.write(rnd.randbytes(1 << 20) * mb)  # so that nothing is zero by chance
        sh("mkfs.exfat", "-c", cluster, img)
        return img

    imgs = {c: fresh(c, c, mb) for c, mb in (("4K", 24), ("32K", 48), ("128K", 96))}
    old = {}
    for c, img in imgs.items():
        with Mounted(img) as m:
            os.makedirs(m + "/images/nes")
            for i in range(130):
                open(f"{m}/images/nes/filler {i:03d}.nes", "wb").write(rnd.randbytes(700))
            for i in range(0, 130, 3):
                os.remove(f"{m}/images/nes/filler {i:03d}.nes")
            for p in "a.nes", "b", "c":
                old[c, p] = rnd.randbytes(150000)
                open(f"{m}/{p}", "wb").write(old[c, p])
        expect(fsck(img)[0], f"{c}: to begin with")
    clean = {c: open(i, "rb").read() for c, i in imgs.items()}

    # what it makes, and that everything else is as before
    names = ["saves/nes/Zelda (USA).sav", "saves/nes/Größe ÉÀ ñ ж.sav", "saves/nes/𝄞 clef.sav", "saves/nes/" + "n" * 251 + ".sav",
             "saves/nes/x", "SAVES/NES/fifteen letters", "top", "saves/snes/deep/er/one.sav", "images/nes/in a hole.sav",
             "saves/nes/" + "é" * 30]
    for c, img in imgs.items():
        r, _ = create(img, *names)
        expect(r == [0] * len(names), f"{c}: {r}")
        big, _ = create(img, "saves/big", size=1000000)
        expect(big == [0], f"{c}: a big one {big}")
        again, _ = create(img, names[0], "SAVES/nes/zelda (usa).SAV", "saves", "a.nes/x", "", "saves/")
        expect(again == [-36] * 6, f"{c}: what exists, and no names: {again}")
        ok, said = fsck(img)
        expect(ok, f"{c}: fsck: {said}")
        for p in names:
            (r, e, lba, n), got = read(img, p)
            expect((r, e, n) == (0, 0, 16) and got == bytes(8192), f"{c}: {p} read back: {r} {e} {n}")
        with Mounted(img) as m:
            for p in names:
                expect(open(f"{m}/{p}", "rb").read() == bytes(8192), f"{c}: {p}")
                expect(os.path.exists(f"{m}/{p.upper() if p.isascii() else p}"), f"{c}: {p} in upper case")
            expect(os.path.exists(m + "/saves/nes/GRÖSSE ÉÀ Ñ Ж.sav") is False, "ß has no upper case")
            expect(os.path.exists(m + "/saves/nes/GRÖßE éà Ñ Ж.sav"), f"{c}: the name's hash")
            expect(open(m + "/saves/big", "rb").read() == bytes(1000000), f"{c}: big")
            expect(set(os.listdir(m + "/saves")) == {"nes", "snes", "big"}, f"{c}: {os.listdir(m + '/saves')}")
            expect(len(os.listdir(m + "/images/nes")) == 87, f"{c}: the images")
            for p in "a.nes", "b", "c":
                expect(open(f"{m}/{p}", "rb").read() == old[c, p], f"{c}: {p} changed")
            # and Linux can go on from there
            open(m + "/saves/nes/x", "wb").write(b"other")
            os.remove(f"{m}/{names[0]}")
            open(m + "/saves/nes/linux.sav", "wb").write(rnd.randbytes(300000))
        expect(fsck(img)[0], f"{c}: fsck after Linux")
        r, _ = create(img, names[0])
        expect(r == [0] and fsck(img)[0], f"{c}: once more: {r}")

    # full directories and a full card: refused, and nothing changed
    img = imgs["4K"]
    r, _ = create(img, *(f"saves/full/{i}" for i in range(60)), size=512)
    k = r.count(0)
    expect(k == 42 and set(r[k:]) == {-38}, f"a full directory: {r}")  # 128 entries, 3 each
    expect(fsck(img)[0], "fsck of a full directory")
    for c in "4K", "128K":
        img = imgs[c]
        r, _ = create(img, *(f"f{i}" for i in range(40)), size=4 << 20)
        expect(r[0] == 0 and r[-1] == -38, f"{c}: a full card: {r}")
        while create(img, f"g{rnd.random()}", size=512 << 10)[0] == [0]:
            pass
        was = open(img, "rb").read()
        r, w = create(img, "not/this", "nor this", size=1 << 20)
        ok, said = fsck(img)
        expect(r[1] == -38 and ok, f"{c}: a full card: {r} {said}")
    del was

    # a volume that wasn't unmounted, or has a flag that isn't for us
    for flag, want in (2, -37), (4, -33), (1, -33):
        p = d + "/flag.img"
        b = bytearray(clean["4K"])
        b[106] = flag
        open(p, "wb").write(b)
        r, w = create(p, "saves/nes/a.sav")
        expect(r == [want] and w == 0 and open(p, "rb").read() == b, f"flag {flag}: {r}")

    # the power goes off after every single write
    _, total = create(imgs["32K"], "saves/cut/abcdefghijklmnopqrstuvwxyz0123456789.sav")

    def cut(job):
        c, path, k = job
        p = f"{d}/cut{c}{k}{len(path)}"
        open(p, "wb").write(clean[c])
        r, w = create(p, path, cut=k)
        t = f"{c}{k}{len(path)}"
        (there, *_), got = read(p, path, t)
        expect(there in (0, -32) and got in (None, bytes(8192)), f"{c}, cut after {k}: {there}")
        for q in "a.nes", "b", "c":
            expect(read(p, q, t)[1] == old[c, q], f"{c}, cut after {k}: {q}")
        ok, said = fsck(p)
        if r != [0]:
            expect(w == k + 1 and (k == 0 or p and open(p, "rb").read()[106] & 2 or ok), f"{c}, cut after {k}: not marked")
            fix = subprocess.run(["fsck.exfat", "-y", p], capture_output=True, text=True)
            expect(fix.returncode in (0, 1) and fsck(p)[0], f"{c}, cut after {k}: beyond repair: {fix.stdout}")
            expect(all(read(p, q, t)[1] == old[c, q] for q in ("a.nes", "b", "c")), f"{c}, cut after {k}, repaired")
        else:
            expect(ok and there == 0, f"{c}: whole after {k}: {said}")
        os.remove(p)
        return r == [0]
    jobs = [(c, p, k) for c in ("4K", "32K") for k in range(40)
            for p in ("saves/nes/abcdefghijklmnopqrstuvwxyz0123456789.sav", "images/nes/" + "w" * 200)]
    with ThreadPoolExecutor(8) as ex:
        done = list(ex.map(cut, jobs))
    expect(any(done) and not all(done), "cuts")

    # damaged: whatever it does, it must end, and stay inside the partition
    def damaged(i):
        r = random.Random(i)
        b = bytearray(clean["4K"])
        for _ in range(r.choice((1, 5, 200))):
            b[r.randrange(120) if i % 4 == 1 else r.randrange(3 << 20)] = r.randrange(256)
        p = f"{d}/bad{i}"
        open(p, "wb").write(b)
        res, _ = create(p, "saves/nes/a.sav", "images/nes/b.sav", "new")
        os.remove(p)
        return any(res)
    with ThreadPoolExecutor(8) as ex:
        n = sum(ex.map(damaged, range(300)))
    print(f"{len(jobs)} power cuts ({done.count(False)} too early), 300 damaged filesystems ({n} refused)")
print("FAILED" if bad else "pass")
sys.exit(bad != 0)
