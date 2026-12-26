#!/bin/sh
# make.sh: dos.c to dos.hex, 16 KB. Wants sdcc 4.5 or later ($SDCC: its programs' directory/).
set -eu
cd "$(dirname "$0")"; w=../build/dos; mkdir -p $w; cp dos.c start.s $w/; cd $w
"${SDCC-}sdas6500" -l -o start.rel start.s
"${SDCC-}sdcc" -mmos6502 --std-c11 --opt-code-speed --no-std-crt0 -c dos.c
lib=$("${SDCC-}sdcc" -mmos6502 --print-search-dirs | sed -n '/^libdir/,/^libpath/p' | grep mos6502 | while read -r d; do [ -e "$d/mos6502.lib" ] && echo "$d" && break; done)
printf '%s\n' -mjwx "-i dos.ihx" "-b ZP = 0x0040" "-b BSS = 0x0200" "-b CODE = 0xc000" "-k $lib" "-l mos6502" start.rel dos.rel "" -e > dos.lk
"${SDCC-}sdld" -nf dos.lk
python3 - <<'P'
m = bytearray(b"\xff" * 16384); n = 0
for l in open("dos.ihx"):
    b = bytes.fromhex(l.strip()[1:])
    if b[3] == 0:
        a = (b[1] << 8 | b[2]) - 0xC000
        assert a >= 0 and a + len(b) - 5 <= 16384, l
        m[a:a + len(b) - 5] = b[4:-1]; n += len(b) - 5
open("../../dos/dos.hex", "w").write("".join(f"{x:02x}\n" for x in m))
print(f"dos.hex: {n} bytes")
P
