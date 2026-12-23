#!/usr/bin/env python3
"""LTEMM.EXE, the EMS driver, for the PC's 4 MB: Lo-tech's source (for their
2 MB board) with its page limit raised, assembled with JWasm.

    ltemm.py LTEMM-r01.zip JWASM OUT.EXE [--pages N]

The driver keeps page numbers and a handle's page count in bytes, so 255
pages (4080 KB) is the most it can do; its own comments allow for pages
0-254. --pages 128 gives Lo-tech's driver: its code is then the same as the
LTEMM.EXE in the zip, but for TASM's NOPs, encodings of the same length and
some lines of the help text.

The source is TASM's: what JWasm does not take is rewritten on the way
(PUSH and POP of several registers; REPZ before MOVS and STOS, which is REP).
"""
import argparse
import os
import re
import subprocess
import tempfile
import zipfile


def for_jwasm(src):
    out = []
    for line in src.split(b"\n"):
        m = re.match(rb"^(\s*(?:\w+:)?\s*)(push|pop)\s+([a-z]{2}(?:[\s,]+[a-z]{2})+)\s*(;.*)?$", line, re.I)
        if m:
            regs = re.split(rb"[\s,]+", m.group(3))
            out.append(m.group(1) + m.group(2) + b" " + regs[0])
            out += [b"\t\t" + m.group(2) + b" " + r for r in regs[1:]]
        else:
            out.append(re.sub(rb"\brepz(\s+(?:movs|stos)[bw])", rb"rep\1", line, flags=re.I))
    return b"\n".join(out)


def change(src, old, new):
    """src with the one place that matches old changed"""
    src, n = re.subn(old, new, src)
    if n != 1:
        raise SystemExit(f"ltemm: {old!r} found {n} times, not once")
    return src


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("zip")
    ap.add_argument("jwasm")
    ap.add_argument("out")
    ap.add_argument("--pages", type=int, default=255)
    a = ap.parse_args()
    if not 1 <= a.pages <= 255:
        raise SystemExit("ltemm: 1 to 255 pages")
    with zipfile.ZipFile(a.zip) as z:
        src = {n: z.read("LTEMM." + n).replace(b"\r", b"") for n in ("ASM", "INC", "MAC")}
    if a.pages != 128:
        src["INC"] = change(src["INC"], rb"(PAGE_MAX\s+EQU\s+)128\b", rb"\g<1>%d" % a.pages)
        # The memory test's page number on the screen, past 127
        src["ASM"] = change(src["ASM"], rb"(imgchk2:\s+MOV\s+AL,AH\s+)CBW\b", rb"\1XOR AH,AH")
        src["ASM"] = change(src["ASM"], rb"for the Lo-tech 2MB EMS board\.",
                            b"for the Lo-tech 2MB EMS board, changed for %d pages." % a.pages)
    src["ASM"] = for_jwasm(src["ASM"])
    with tempfile.TemporaryDirectory() as d:
        for n, s in src.items():
            with open(os.path.join(d, "LTEMM." + n), "wb") as f:
                f.write(s)
        r = subprocess.run([os.path.abspath(a.jwasm), "-q", "-mz", "-Zm", "-Fo=LTEMM.EXE", "LTEMM.ASM"],
                           cwd=d, capture_output=True, text=True)
        if r.returncode:
            raise SystemExit(r.stdout + r.stderr)
        with open(os.path.join(d, "LTEMM.EXE"), "rb") as f:
            exe = f.read()
    with open(a.out, "wb") as f:
        f.write(exe)


if __name__ == "__main__":
    main()
