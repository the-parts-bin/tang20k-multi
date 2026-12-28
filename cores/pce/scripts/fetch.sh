#!/bin/sh
# Klaus Dormann's functional test of the 6502 (GPL-3; only the simulation uses it)
set -e
cd "$(dirname "$0")/.."
mkdir -p cache
f=cache/6502_functional_test.bin
curl -fsSL -o $f.new https://raw.githubusercontent.com/Klaus2m5/6502_65C02_functional_tests/7954e2dbb49c469ea286070bf46cdd71aeb29e4b/bin_files/6502_functional_test.bin
echo "fa12bfc761e6f9057e4cc01a665a7b800ff01ae91f598af1e39a1201d01953fd  $f.new" | sha256sum -c -
mv $f.new $f
