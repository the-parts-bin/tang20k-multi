#!/bin/bash
# port.sh a2600|gb [WORKDIR]: ports that core's VHDL again, compares the result with GHDL's reading
# of the original (4 seeds each, about a minute), and shows how cores/*/rtl/port differs from it:
# the changes made there by hand. WORKDIR: build/vhdl2sv/CORE. Wants ghdl (or $GHDL) and verilator.
set -eu
here=$(cd "$(dirname "$0")" && pwd); root=$here/../..; core=$1
w=${2:-$root/build/vhdl2sv/$core}; mkdir -p "$w"; cd "$w"; mkdir -p refsrc portsrc sv ghdl lock
export SEEDS=${SEEDS:-4}
lock() { python3 "$here/lockstep.py" "$@"; }
case $core in
a2600)
    n=src/A2600Nano; rev=fbc50ec46b75e86e79df7e8846025a616446abd5
    if [ "$(git -C $n rev-parse -q --verify HEAD 2>/dev/null || true)" != $rev ]; then
        git init -q $n
        git -C $n fetch -q --depth 1 https://github.com/MiSTle-Dev/A2600Nano $rev
        git -C $n -c advice.detachedHead=false checkout -q --force FETCH_HEAD
    fi
    python3 "$here/prepare_a2600.py"
    a=$n/src
    t="$a/t65/T65_Pack.vhd $a/t65/T65_ALU.vhd $a/t65/T65_MCode.vhd"
    c="$a/TIA/Common.vhd $a/TIA/NTSCLookups.vhd $a/TIA/VGAColorTable.vhd"
    python3 "$here/vhdl2sv.py" sv $t $a/t65/T65.vhd portsrc/A6507.vhd portsrc/A6532.vhd $c portsrc/audio_argh2600.vhd \
        portsrc/TIA.vhd portsrc/A2601Core.vhd portsrc/A2601top.vhd
    "$here/netlist.sh" T65 $t $a/t65/T65.vhd &
    "$here/netlist.sh" A2601top $t $a/t65/T65.vhd refsrc/A6507.vhd refsrc/A6532.vhd $c refsrc/audio_argh2600.vhd refsrc/TIA.vhd \
        refsrc/A2601Core.vhd refsrc/A2601top.vhd &
    wait
    s="t65_pack.sv t65_alu.sv t65_mcode.sv t65.sv"
    lock T65 lock/t65 sv "$s" ghdl/T65.v Clk tie:Mode=0 low:Res_n=4000 low:Enable=3 low:Rdy=5 low:IRQ_n=300 low:NMI_n=300 \
        low:SO_n=300 low:Abort_n=300 tie:BCD_en=1 n=1500000 &
    lock A2601top lock/top sv "$s a6507.sv a6532.sv common.sv ntsclookups.sv vgacolortable.sv audio_argh2600.sv tia.sv a2601core.sv a2601top.sv" \
        ghdl/A2601top.v clk tie:vid_clk=0 high:reset=300000 hold:force_bs=40000 hold:sc=300000 hold:rom_size=100000 low:pause=1 n=1500000 &
    wait ;;
gb)
    g=$root/cores/gb/cache/pocketgbc/rtl/gb
    [ -d "$g" ] || "$root/cores/gb/scripts/fetch.sh"
    python3 "$here/prepare_gb.py" "$g"
    p="$g/bus_savestates.vhd $g/reg_savestates.vhd"; t="$g/T80/T80_Pack.vhd"
    python3 "$here/vhdl2sv.py" sv $p $t portsrc/T80_ALU.vhd "$g/T80/T80_MCode.vhd" "$g/T80/T80_Reg.vhd" "$g/T80/T80.vhd" "$g/T80/GBse.vhd" portsrc/gbc_snd.vhd
    "$here/netlist.sh" GBse $p $t "$g/T80/T80_ALU.vhd" "$g/T80/T80_MCode.vhd" "$g/T80/T80_Reg.vhd" "$g/T80/T80.vhd" "$g/T80/GBse.vhd" &
    "$here/netlist.sh" gbc_snd $p "$g/gbc_snd.vhd" &
    wait
    lock GBse lock/gbse sv "bus_savestates.sv reg_savestates.sv t80_pack.sv t80_alu.sv t80_mcode.sv t80_reg.sv t80.sv gbse.sv" ghdl/GBse.v CLK_n \
        low:RESET_n=4000 low:WAIT_n=6 low:INT_n=400 tie:NMI_n=1 low:BUSRQ_n=500 low:CLKEN=3 hold:isGBC=20000 tie:SaveStateBus_rst=0 tie:SaveStateBus_wren=0 n=1500000 &
    lock gbc_snd lock/snd sv "bus_savestates.sv reg_savestates.sv gbc_snd.sv" ghdl/gbc_snd.v clk high:reset=200000 low:ce=3 hold:is_gbc=100000 \
        hold:remove_pops=100000 high:s1_write=40 high:SaveStateBus_rst=400000 tie:SaveStateBus_wren=0 n=1500000 &
    wait ;;
*) echo "port.sh a2600|gb"; exit 1 ;;
esac
echo "--- changed by hand since (< the port, > cores/$core/rtl/port):"
for f in sv/*.sv; do
    r=$root/cores/$core/rtl/port/$(basename "$f")
    if [ -e "$r" ]; then diff "$f" <(tail -n +3 "$r") > lock/d || { echo "$(basename "$f")"; cat lock/d; }; else echo "$(basename "$f"): not used"; fi
done
