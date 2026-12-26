#!/bin/bash
# netlist.sh TOP FILE.vhd...: what GHDL makes of the original, ghdl/TOP.v in the current
# directory, for lockstep.py. $GHDL is the program (made with version 5.0.1), $GEN its -g options.
# (Instances get u_ in front: GHDL's names for nets collide with them otherwise.)
set -eu
top=$1; shift
w=ghdl/w-$top; mkdir -p "$w"; rm -f "$w"/*.vhd "$w"/*.cf
std="--std=08 -frelaxed -fsynopsys --workdir=$w"
i=0
for f; do
    i=$((i + 1)); g=$w/$i-$(basename "$f")
    sed -E 's/\r//; s/^([ \t]*)([A-Za-z]\w*)([ \t]*:[ \t]*)(entity|component|T80_ALU|T80_MCode|T80_Reg|T80|apu_dac)\b/\1u_\2\3\4/I' "$f" > "$g"
    ${GHDL:-ghdl} -a $std "$g" 2>&1 | grep -i error | head -5 || true
done
${GHDL:-ghdl} synth $std ${GEN-} --latches --out=verilog "$top" > "ghdl/$top.v" 2> "ghdl/$top.err" \
    || { echo "$top: GHDL failed"; grep -v warning "ghdl/$top.err" | head -5; exit 1; }
