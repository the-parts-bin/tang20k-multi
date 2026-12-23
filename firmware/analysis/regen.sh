#!/usr/bin/env bash
# Regenerate the stock-firmware analysis files from a full flash dump:
#   analysis/regen.sh [dump/bl616_flash_full.bin]
# Produces fw_a0000000.bin, boot2.bin, fw_s.elf, fw.dis, refs.txt,
# strings_xref.txt and func_targets.json (none of them are committed).
set -euo pipefail
cd "$(dirname "$0")"
DUMP=${1:-../../dump/bl616_flash_full.bin}
TC=../../third_party/toolchain/riscv64-unknown-elf/bin/riscv64-unknown-elf-
ARCH=rv32imafc_zicsr_zifencei_xtheadba_xtheadbb_xtheadbs_xtheadcmo_xtheadcondmov_xtheadmac_xtheadmemidx_xtheadmempair_xtheadsync_xtheadfmemidx_xtheadint
python3 - "$DUMP" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
open('fw_a0000000.bin', 'wb').write(d[0x11000:0x11000 + 0x12d30])
open('boot2.bin', 'wb').write(d[0x2000:0xc000])
PY
${TC}as -march=$ARCH -mabi=ilp32f fw.S -o fw.o
${TC}ld -m elf32lriscv -Ttext=0xa0000000 -e 0xa0000000 fw.o -o fw.elf
${TC}objcopy --strip-all fw.elf fw_s.elf   # drop mapping symbols so objdump decodes all as code
${TC}objdump -d fw_s.elf > fw.dis
python3 xref.py > strings_xref.txt
python3 funcs.py 0 0 > /dev/null
echo "regenerated from $DUMP"
