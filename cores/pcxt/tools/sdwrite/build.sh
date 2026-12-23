#!/usr/bin/env bash
# Builds the SD card writer's bitstream: tools/sdwrite/impl/pnr/sdwrite.fs
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p impl
../../../../tools/gw_sh.sh build.tcl > impl/build.log 2>&1 || true
if grep -qE "^ERROR " impl/build.log || [ ! -e impl/pnr/sdwrite.fs ]; then
    grep -E "^ERROR " impl/build.log >&2 || true
    echo "no bitstream, see tools/sdwrite/impl/build.log" >&2
    exit 1
fi
grep -E "Logic  |BSRAM  " impl/pnr/sdwrite.rpt.txt || true
echo "bitstream: tools/sdwrite/impl/pnr/sdwrite.fs"
