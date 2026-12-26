#!/bin/sh
# make.sh: loader.asm to loader.hex, 2 KB. Wants sdcc's sdasz80 and sdldz80 (4.x; $SDCC: their directory/).
set -eu
cd "$(dirname "$0")"; w=../build/loader; mkdir -p $w; cp loader.asm $w/; cd $w
"${SDCC-}sdasz80" -l -o loader.rel loader.asm
"${SDCC-}sdldz80" -i loader.ihx loader.rel > /dev/null
python3 - <<'P'
m = bytearray(2048); top = 0; used = set()
for l in open("loader.ihx"):
    b = bytes.fromhex(l.strip()[1:])
    if b[3] == 0:
        a = b[1] << 8 | b[2]
        for i, x in enumerate(b[4:-1]):
            if a + i in used or a + i >= 0x700: raise SystemExit(f"loader.asm: two things at {a + i:04x}")
            used.add(a + i); m[a + i] = x
open("../../loader/loader.hex", "w").write("".join(f"{x:02x}\n" for x in m))
print(f"loader.hex: {len(used)} bytes, the last at {max(used):04x}, before the trap {max(a for a in used if a < 0x556):04x}")
P
