#!/usr/bin/env bash
# Build the SD bridge bitstream with the Gowin IDE (GOWIN_HOME, default
# ~/gowin/IDE), then convert it for the BL616 bitstream slot.
set -euo pipefail
cd "$(dirname "$0")"
GW_SH=${GW_SH:-../../tools/gw_sh.sh}
"$GW_SH" build.tcl > build.log 2>&1 || true
if grep -qE '^ERROR' build.log || [ ! -e impl/pnr/sdbridge.fs ]; then
    grep -E '^ERROR' build.log | head; echo "build failed, see build.log" >&2; exit 1
fi
python3 ../../tools/fs2slot.py impl/pnr/sdbridge.fs sdbridge.slot
