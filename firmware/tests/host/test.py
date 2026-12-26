#!/usr/bin/env python3
"""The firmware's unpacking and patching, on this PC, against launchpatch.py and
fs2slot.py: test.py CORE.fs..."""
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "../../../tools"))
import launchpatch as lp  # noqa: E402
import mkcore  # noqa: E402

SRC = os.path.join(HERE, "../../src")
bad = 0


def expect(ok, what):
    global bad
    if not ok:
        bad += 1
        print("FAILED:", what)


with tempfile.TemporaryDirectory() as d:
    exe = os.path.join(d, "unpack")
    subprocess.run(["gcc", "-O1", "-g", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined",
                    "-fno-sanitize-recover", "-I", SRC, os.path.join(HERE, "unpack.c"),
                    os.path.join(SRC, "core_image.c"), "-o", exe], check=True)

    def run(t20, base, sectors, save, tag):
        out = f"{d}/out{tag}"
        r = subprocess.run([exe, t20, out, str(base), str(sectors), str(save)], capture_output=True, text=True)
        return r.returncode, r.stdout.split(), open(out, "rb").read() if os.path.exists(out) else b"", r.stderr

    rnd = random.Random(1)
    for k, fs in enumerate(sys.argv[1:]):
        has = lp.Bitstream(fs)
        lp.check(has, fs)
        has = has.bits > 64
        image = mkcore.pack(fs, "test", False, save=8192 * has)
        t20 = f"{d}/{k}.t20"
        open(t20, "wb").write(image)
        cases = [(0, 0), (5003, 65520), (0xFFFFFFFF, 0x0FFFFFFF), (0, 1)] + \
                [(rnd.getrandbits(32), rnd.randrange(1, 1 << 28)) for _ in range(4)]

        def one(i):
            base, sectors = cases[i]
            save = [0, 0xFFFFFFFF, 1 << 31, 9000, *(rnd.getrandbits(32) for _ in range(4))][i] if has else 0
            bs = lp.Bitstream(fs)
            lp.check(bs, fs)
            bs.put((lp.pack(base, sectors) if sectors else 0) | save << 64)
            _, want, checksum = mkcore.raw(bs)
            code, said, got, err = run(t20, base, sectors, save, f"{k}_{i}")
            expect(code == 0 and got == want, f"{fs} {cases[i]}: bytes {err[:300]}")
            expect(said[1:] == [f"{checksum:08x}"], f"{fs} {cases[i]}: checksum {said} {checksum:08x}")

        def damaged(i):
            b = bytearray(image)
            size = 1536 if has else 1024
            r = random.Random(i)
            if i % 4 == 0:
                b = b[:r.randrange(len(b))]                     # cut short
            else:
                b[r.randrange(size, len(b))] ^= 1 << r.randrange(8)
                if i % 4 > 1:                                   # with a CRC that fits
                    import struct, zlib
                    struct.pack_into("<I", b, 24, zlib.crc32(b[size:]))
            p = f"{d}/bad{k}_{i}"
            open(p, "wb").write(b)
            code, _, _, err = run(p, 1, 1, 5 * has, f"bad{k}_{i}")
            expect(code == 1 and "ERROR" not in err, f"{fs}: damage {i} not refused: {code} {err[:300]}")

        with ThreadPoolExecutor(8) as ex:
            list(ex.map(one, range(len(cases))))
            list(ex.map(damaged, range(40)))
        print(f"{fs}: {len(image)} bytes packed, {len(cases)} launches{' with saves' if has else ''}, 40 damaged files")
print("FAILED" if bad else "pass")
sys.exit(bad != 0)
