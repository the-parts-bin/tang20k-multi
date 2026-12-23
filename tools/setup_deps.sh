#!/usr/bin/env bash
# Fetch the build dependencies into third_party/ and create the Python venv:
#   - Bouffalo SDK, pinned to the revision this firmware was developed with
#   - Bouffalo's riscv64-unknown-elf GCC 14.3 (Picolibc) toolchain, which the SDK requires
#   - .venv with bflb-mcu-tool (flashing) and pyusb (host tools)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SDK_REV=c789267800a3bf9dd4a5d1514791a9a9562c002b
TC_URL=https://github.com/bouffalolab/toolchain/releases/download/default/gcc-riscv-14.3.0-linux-x86_64.tar.xz

mkdir -p "$ROOT/third_party"
cd "$ROOT/third_party"

if [ ! -d bouffalo_sdk/.git ]; then
    git init -q bouffalo_sdk
    git -C bouffalo_sdk remote add origin https://github.com/bouffalolab/bouffalo_sdk.git
fi
git -C bouffalo_sdk fetch -q --depth 1 origin "$SDK_REV"
git -C bouffalo_sdk checkout -q FETCH_HEAD
echo "bouffalo_sdk at $(git -C bouffalo_sdk rev-parse --short HEAD)"

if [ ! -x toolchain/riscv64-unknown-elf/bin/riscv64-unknown-elf-gcc ]; then
    mkdir -p toolchain
    curl -sL "$TC_URL" | tar -xJ -C toolchain
fi
toolchain/riscv64-unknown-elf/bin/riscv64-unknown-elf-gcc --version | head -1

cd "$ROOT"
if [ ! -x .venv/bin/python ]; then
    python3 -m venv .venv
fi
# standard-telnetlib: bflb-mcu-tool still imports telnetlib, removed in Python 3.13
.venv/bin/pip install -q bflb-mcu-tool standard-telnetlib pyusb pyserial
echo "done"
