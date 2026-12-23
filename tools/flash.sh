#!/usr/bin/env bash
# Flash the Tang Nano 20K BL616. The board must be in BOOT mode: hold BOOT
# while plugging in; it enumerates as 349b:6160 "Bouffalo CDC DEMO".
#
#   tools/flash.sh new           full image from the build: SDK boot2 (0x0),
#                                partition table (0xE000, 0xF000), app (0x10000)
#   tools/flash.sh app           app only (0x10000), for quick updates
#   tools/flash.sh slot [FILE]   FPGA bitstream slot (0x210000), default
#                                cores/sdbridge/sdbridge.slot
#   tools/flash.sh backup        read the whole 4 MB flash to dump/backup-<date>.bin
#   tools/flash.sh stock FILE    restore boot2, partition table and app
#                                (0x0-0x30000) from a full flash backup
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
PORT=${PORT:-/dev/ttyACM0}
OUT=$ROOT/firmware/build/build_out
PY="$ROOT/.venv/bin/python -I"
BFLB=("$ROOT/tools/bflb.py" --chipname bl616 --port "$PORT" --interface uart --config "$ROOT/tools/bl616_eflash_cfg.ini")

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; }

case "${1:-}" in
  new|app|slot|backup|stock) ;;
  *) usage; exit 2 ;;
esac
lsusb | grep -q 349b:6160 || { echo "BL616 boot ROM (349b:6160) not found: hold BOOT while plugging in" >&2; exit 1; }

case "$1" in
  new)
    BOOT2=$(ls "$OUT"/boot2_*.bin)
    $PY "${BFLB[@]}" --write --flash \
        --file "$BOOT2,$OUT/partition.bin,$OUT/partition.bin,$OUT/tang20k_bl616_bl616.bin" \
        --addr 0x0,0xe000,0xf000,0x10000
    ;;
  app)
    $PY "${BFLB[@]}" --write --flash --file "$OUT/tang20k_bl616_bl616.bin" --addr 0x10000
    ;;
  slot)
    SLOT=${2:-$ROOT/cores/sdbridge/sdbridge.slot}
    $PY "${BFLB[@]}" --write --flash --file "$SLOT" --addr 0x210000
    ;;
  backup)
    mkdir -p "$ROOT/dump"
    DST="$ROOT/dump/backup-$(date +%Y%m%d-%H%M%S).bin"
    $PY "${BFLB[@]}" --read --flash --start 0x0 --end 0x3fffff --file "$DST"
    echo "saved $DST"
    ;;
  stock)
    SRC=${2:?"usage: tools/flash.sh stock BACKUP.bin"}
    TMP=$(mktemp)
    python3 -c "import sys; d=open(sys.argv[2],'rb').read(); open(sys.argv[1],'wb').write(d[:0x30000])" "$TMP" "$SRC"
    $PY "${BFLB[@]}" --write --flash --file "$TMP" --addr 0x0
    rm -f "$TMP"
    ;;
esac
