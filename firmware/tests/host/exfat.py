#!/usr/bin/env python3
"""exfat.c on this PC, against a filesystem that Linux writes and against
damaged ones. Needs exfatprogs and udisksctl; no root. About half a minute."""
import os
import random
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "../../src")
START = 8192  # the partition's first sector
SIZE = 16 << 20
rnd = random.Random(3)
bad = 0


def expect(ok, what):
    global bad
    if not ok:
        bad += 1
        print("FAILED:", what)


def sh(*a):
    return subprocess.run(a, check=True, capture_output=True, text=True, stdin=subprocess.DEVNULL).stdout


def fill(m):
    os.makedirs(m + "/cores/deep dir")

    def put(p, b):
        with open(f"{m}/{p}", "wb") as f:
            f.write(b)
    for i in range(300):  # a directory of several clusters
        put(f"cores/filler {i:04d} with a long name.bin", b"x")
    files = {"cores/pcxt.t20": rnd.randbytes(375038), "cores/max": rnd.randbytes(400 << 10), "cores/empty": b"",
             "cores/deep dir/a name of well over fifteen characters.t20": rnd.randbytes(4096),
             "cores/tiny": b"hi", "cores/Größe 𝄞.t20": rnd.randbytes(5000)}
    for p, b in files.items():
        put(p, b)
    put("cores/toobig", rnd.randbytes((400 << 10) + 1))
    parts = [rnd.randbytes(9000) for _ in range(20)]
    with open(m + "/cores/frag", "wb") as a, open(m + "/cores/other", "wb") as b:
        for x in parts:
            for f in a, b:
                f.write(x)
                f.flush()
                os.fsync(f.fileno())
    files["cores/frag"] = b"".join(parts)
    os.remove(m + "/cores/filler 0007 with a long name.bin")
    return files


with tempfile.TemporaryDirectory() as d:
    exe, part, disk = d + "/find", d + "/part.img", d + "/disk.img"
    sh("gcc", "-O1", "-g", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined", "-fno-sanitize-recover",
       "-I", SRC, HERE + "/exfat_find.c", SRC + "/exfat.c", "-o", exe)
    os.truncate(os.open(part, os.O_CREAT | os.O_RDWR), SIZE)
    sh("mkfs.exfat", "-c", "4K", part)
    dev = sh("udisksctl", "loop-setup", "-f", part).split()[-1].rstrip(".")
    try:
        for _ in range(50):  # (a desktop mounts it by itself)
            m = subprocess.run(["findmnt", "-no", "TARGET", dev], capture_output=True, text=True).stdout.strip()
            if m:
                break
            time.sleep(0.1)
        else:
            sh("udisksctl", "mount", "-b", dev)
            m = sh("findmnt", "-no", "TARGET", dev).strip()
        files = fill(m)
    finally:
        sh("udisksctl", "unmount", "-b", dev)  # which also ends the loop device
    sh("fsck.exfat", "-n", part)
    image = open(part, "rb").read()
    mbr = bytearray(512)
    mbr[446 + 4], mbr[462 + 4], mbr[510:] = 6, 7, b"\x55\xaa"
    mbr[462 + 8:462 + 12] = START.to_bytes(4, "little")
    open(disk, "wb").write(bytes(mbr) + bytes(START * 512 - 512) + image)

    def find(img, path, tag):
        out = f"{d}/o{tag}"
        r = subprocess.run([exe, img, path, out], capture_output=True, text=True)
        got = open(out, "rb").read() if os.path.exists(out) else None
        return r.returncode, [int(x) for x in r.stdout.split()], got, r.stderr[:500]

    for img in disk, part:
        raw = open(img, "rb").read()
        for n, (p, b) in enumerate(files.items()):
            for k, q in enumerate((p, "/" + p.replace("cores", "CORES").replace("t20", "T20"))):
                code, said, got, err = find(img, q, f"{img[-8]}{n}{k}")
                expect(code == 0 and said[0] == 0 and got == b, f"{q}: {said} {err}")
                at, whole = said[2] * 512, len(b) // 512 * 512
                want = -33 if len(b) < 512 else -35 if p == "cores/frag" else 0
                expect(said[1] == want and (want or raw[at:at + whole] == b[:whole]), f"{q}: extent {said}")
        for p, want in {"cores/toobig": -34, "nope": -32, "cores": -36, "": -36, "cores/pcxt": -32,
                        "cores/pcxt.t200": -32, "cores/tiny/x": -32, "cores/filler 0007 with a long name.bin": -32,
                        "cores/filler 0299 with a long name.bin": 0}.items():
            code, said, _, err = find(img, p, "x")
            expect(code == 0 and said[0] == want, f"{p}: {said} {err}")

    def damaged(i):
        r = random.Random(i)
        b = bytearray(image)
        for _ in range(r.choice((1, 5, 200))):
            b[r.randrange(120) if i % 2 else r.randrange(3 << 20)] = r.randrange(256)
        p = f"{d}/bad{i}"
        open(p, "wb").write(b)
        code, said, _, err = find(p, r.choice(list(files)), f"bad{i}")
        os.remove(p)
        expect(code == 0, f"damage {i}: {err}")
        return said[0] if said else None

    with ThreadPoolExecutor(8) as ex:
        res = list(ex.map(damaged, range(400)))
    print(f"{len(files)} files, 400 damaged filesystems ({sum(x != 0 for x in res)} noticed, none crashed)"
          if not bad else "")
print("FAILED" if bad else "pass")
sys.exit(bad != 0)
