#!/usr/bin/env bash
# Builds the bitstream with Gowin EDA (found at $GOWIN_HOME, default
# ~/gowin/IDE; built with V1.9.11.03 Education): impl/pnr/CORE.fs. The log
# goes to build/build.log; the utilisation and timing summaries are printed at
# the end.
#
# Usage, in the core's directory: ../../rtl/home/board/build.sh [--syn]
#   --syn   synthesis only (impl/gwsynthesis)
set -euo pipefail

sys=$(basename "$PWD")
mkdir -p build
../../tools/flashmap.py check
if [ "${1-}" = --syn ]; then
    export PC_SYN_ONLY=1
fi
../../tools/gw_sh.sh build.tcl > build/build.log 2>&1 || true
if grep -qE "\(EX3988\)" build/build.log; then
    echo "a ROM's contents are missing (EX3988), see build/build.log" >&2
    exit 1
fi
if grep -qE "^ERROR " build/build.log; then
    grep -E "^ERROR " build/build.log >&2
    echo "Gowin reported errors, see build/build.log" >&2
    exit 1
fi
if [ -n "${PC_SYN_ONLY-}" ]; then
    echo "synthesis done: impl/gwsynthesis/${sys}_syn.rpt.html"
    exit 0
fi
if [ ! -e impl/pnr/$sys.fs ]; then
    echo "no bitstream after the build, see build/build.log" >&2
    exit 1
fi
sed -n '/3. Resource Usage Summary/,/4. I\/O Bank Usage Summary/p' impl/pnr/$sys.rpt.txt | grep -E "Logic  |Register  |CLS|BSRAM  |DSP  "
python3 -I - "$sys" <<'PY'
import html, re, sys
t = html.unescape(re.sub(r"<[^>]*>", " ", open(f"impl/pnr/{sys.argv[1]}_tr_content.html", errors="ignore").read()))
m = re.search(r"Max Frequency Summary:(.*?)No timing paths", t, re.S)
rows = re.findall(r"\d+\s+(\S+)\s+([\d.]+)\(MHz\)\s+([\d.]+)\(MHz\)", m.group(1)) if m else []
bad = False
for name, want, got in rows:
    ok = float(got) >= float(want)
    bad |= not ok
    print(f"  clock {name}: {want} MHz wanted, {got} MHz met" + ("" if ok else "  ** TIMING NOT MET **"))
# Paths between two clocks aren't in that: any with too little time
paths = re.findall(r"\n\s*\d+\s+(-[\d.]+)\s+(\S+)\s+(\S+)\s+(\S+):\[\w\]\s+(\S+):\[\w\]", t)
for slack, a, b, ca, cb in sorted(paths, key=lambda p: float(p[0]))[:5]:
    print(f"  {ca} to {cb}: {slack} ns, {a} to {b}  ** TIMING NOT MET **")
    bad = True
raise SystemExit(1 if bad or not rows else 0)
PY
echo "bitstream: impl/pnr/$sys.fs"
