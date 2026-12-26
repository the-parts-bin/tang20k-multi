#!/usr/bin/env python3
"""exfat.c and menu_ui.c on this PC, against a filesystem that Linux writes and against
damaged ones. Needs exfatprogs and udisksctl; no root. About half a minute."""
import os
import random
import struct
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
    r = subprocess.run(a, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode:
        sys.exit(f"{a[0]}: {r.stderr or r.stdout}")
    return r.stdout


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
    # for the menu
    hdr = bytearray(4096)
    struct.pack_into("<4sHH", hdr, 0, b"T20C", 1, 1024)
    struct.pack_into("<II24s", hdr, 36, 1, 0, b"zx")
    put("cores/Alpha.t20", hdr)
    struct.pack_into("<4s", hdr, 836, b"pc")
    put("cores/beta.T20", hdr)
    struct.pack_into("<I", hdr, 36, 2)
    put("cores/gamma.t20", hdr)
    put("cores/.hidden.t20", hdr)
    struct.pack_into("<I", hdr, 36, 5)
    struct.pack_into("<4s", hdr, 836, b"nes")
    put("cores/ness.t20", hdr)
    struct.pack_into("<4s", hdr, 836, b"none")
    put("cores/nothing.t20", hdr)
    os.makedirs(m + "/images/nes")
    for x in "ab":
        put(f"images/nes/{x}.nes", bytes(40976))
    os.makedirs(m + "/images/pc/more")
    for i in range(45):
        put(f"images/pc/disk {i:02d}.img", bytes(1024 * i))
    put("images/pc/" + "L" * 90 + ".img", b"")
    put("images/pc/Größe 𝄞 €.img", b"")
    put("images/pc/" + "M" * 120 + ".img", b"")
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
        sh("udisksctl", "unmount", "-b", dev)
        # Gone already if the desktop mounted it; not if it was locked and we did
        subprocess.run(["udisksctl", "loop-delete", "--no-user-interaction", "-b", dev], capture_output=True)
    sh("fsck.exfat", "-n", part)
    image = open(part, "rb").read()
    menu = d + "/menu"
    sh("gcc", "-O1", "-g", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined", "-fno-sanitize-recover",
       "-I", SRC, HERE + "/menu.c", SRC + "/menu_ui.c", SRC + "/exfat.c", "-o", menu)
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
                at, whole = said[2] * 512, (len(b) + 511) // 512
                want = -33 if not b else -35 if p == "cores/frag" else 0
                expect(said[1] == want and (want or (said[3] == whole and raw[at:at + len(b)] == b)), f"{q}: extent {said}")
                expect(said[4] == -33 if not b else said[5] == 1 and (said[4] > 1) == (p == "cores/frag"), f"{q}: pieces {said}")
        for p, want in {"cores/toobig": -34, "nope": -32, "cores": -36, "": -36, "cores/pcxt": -32,
                        "cores/pcxt.t200": -32, "cores/tiny/x": -32, "cores/filler 0007 with a long name.bin": -32,
                        "cores/filler 0299 with a long name.bin": 0}.items():
            code, said, _, err = find(img, p, "x")
            expect(code == 0 and said[0] == want, f"{p}: {said} {err}")

    def screen(img, *keys):
        r = subprocess.run([menu, img, *keys], capture_output=True, text=True)
        expect(r.returncode == 0, f"menu {keys}: {r.stdout[-200:]} {r.stderr[:600]}")
        return r.stdout

    def selected(s):
        return next((l.split(">")[1].split("  ")[0].strip() for l in s.splitlines() if ">" in l), None)

    s = screen(disk)
    if "-v" in sys.argv:
        print(s, screen(disk, "b", "enter", "down", "down"))
    expect(all("..." not in screen(disk, *k).splitlines()[29] for k in ([], ["b", "enter"])), "the hint is too long")
    shown = [l[2:60].strip(" >") for l in s.splitlines()[5:25] if l.strip()]
    want = sorted((p[6:-4] for p in files if p.count("/") == 1 and p.endswith(".t20")), key=str.lower)
    want = sorted([*want, "Alpha", "beta", "gamma", "ness", "nothing"], key=str.lower)
    expect([x.replace("?", "") for x in shown] == ["".join(c for c in w if c < "\x80") for w in want],
           f"cores: {shown} {want}")
    for keys, sel in {("b", "enter"): "The SD card itself", ("b", "enter", "down", "down"): "disk 01.img",
                      ("b", "enter", "end"): "L" * 60 + "...", ("b", "enter", "pgdn", "down", "up"): "disk 19.img",
                      ("b", "enter", "end", "next"): "The SD card itself", ("b", "enter", "esc"): "beta",
                      ("b", "enter", "d", "d", "f5"): "The SD card itself",
                      ("a", "enter", "down"): "The SD card itself", ("up", "up"): "Alpha", ("n", "enter"): "a.nes",
                      ("n", "enter", "end", "next"): "a.nes", ("n", "n", "enter"): None,
                      ("n", "enter", "esc", "b", "enter"): "The SD card itself"}.items():
        s = screen(disk, *keys)
        expect(selected(s) == sel, f"menu {keys}: {selected(s)}")
    for keys, core, img in ((("b", "enter", "down", "down", "enter"), "beta.T20", "images/pc/disk 01.img"),
                            (("b", "enter", "enter"), "beta.T20", ""), (("b", "enter", "g", "enter"), "beta.T20", "images/pc/Größe 𝄞 €.img"), (("g", "enter"), "gamma.t20", ""),
                            (("n", "enter", "enter"), "ness.t20", "images/nes/a.nes"),
                            (("n", "enter", "down", "enter"), "ness.t20", "images/nes/b.nes")):
        s = screen(disk, *keys)
        expect(f"LAUNCH [cores/{core}] [{img}]\n" in s and "file is damaged" in s, f"menu {keys}: {s}")
        expect(not img.isascii() or selected(s) in (core[:-4], img.split("/")[-1] or "The SD card itself"), f"menu {keys}: back at {selected(s)}")
    expect("not a core" in screen(disk, "p", "enter"), "a bad core")
    expect("LAUNCH" not in screen(disk, "n", "n", "enter", "enter"), "a core that needs an image, without")
    expect("images/zx/" in screen(disk, "a", "enter"), "no folder")

    def damaged(i):
        r = random.Random(i)
        b = bytearray(image)
        for _ in range(r.choice((1, 5, 200))):
            b[r.randrange(120) if i % 2 else r.randrange(3 << 20)] = r.randrange(256)
        p = f"{d}/bad{i}"
        open(p, "wb").write(b)
        code, said, _, err = find(p, r.choice(list(files)), f"bad{i}")
        r2 = subprocess.run([menu, p, "enter", "down", "enter", "b", "enter", "end", "enter"], capture_output=True, text=True)
        expect(r2.returncode == 0, f"menu, damage {i}: {r2.stdout[-100:]} {r2.stderr[:500]}")
        os.remove(p)
        expect(code == 0, f"damage {i}: {err}")
        return said[0] if said else None

    with ThreadPoolExecutor(8) as ex:
        res = list(ex.map(damaged, range(400)))
    print(f"{len(files)} files, 400 damaged filesystems ({sum(x != 0 for x in res)} noticed, none crashed)"
          if not bad else "")
print("FAILED" if bad else "pass")
sys.exit(bad != 0)
