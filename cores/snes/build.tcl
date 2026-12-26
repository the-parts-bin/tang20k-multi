# Gowin synthesis, place and route and bitstream for the Tang Nano 20K
# (build.sh runs this with ../../tools/gw_sh.sh): impl/pnr/snes.fs.
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

set n cache/snestang/src
foreach f [concat \
    $n/65C816/common.sv $n/65C816/mcode.sv [glob $n/65C816/*.v] \
    $n/spc700/_spc700_package.v [lsearch -all -inline -not [glob $n/spc700/*.v] *_spc700_package.v] \
    [glob $n/chip/DSP/*.v] $n/CEGen.v $n/cpu.v $n/dsp.v $n/ppu.v $n/ppucgram.v $n/ppuhoam.v $n/ppuoam.v \
    [glob $n/gowin_dpb_*.v] $n/main.v $n/smc_parser.v $n/smp.v $n/SNES.v $n/swram.v \
    $n/controller_adapter.sv $n/sdram_nano.v $n/pllr/gowin_pll_snes.v \
    [glob rtl/*.sv] ../nes/rtl/remote_kbd.sv ../nes/rtl/gowin/pll_video.v \
    [glob ../../rtl/hdmi/*.sv ../../rtl/usb8/*.sv ../../rtl/launch/*.sv ../../rtl/storage/*.sv]] {
    add_file $f
}
add_file top.cst
add_file top.sdc

set_option -top_module top
set_option -output_base_name snes
set_option -verilog_std sysv2017
set_option -include_path "../../rtl/launch;cache/snestang/src;cache/snestang/src/spc700;cache/snestang/src/chip/DSP"
set_option -rw_check_on_ram 1
set_option -place_option [expr {[info exists ::env(PC_PLACE)] ? $::env(PC_PLACE) : 2}]
set_option -route_option [expr {[info exists ::env(PC_ROUTE)] ? $::env(PC_ROUTE) : 0}]
# USB port 1 is on SSPI configuration pins (54, 56)
set_option -use_mspi_as_gpio 1
set_option -use_sspi_as_gpio 1
if {[info exists ::env(PC_SYN_ONLY)]} {
    run syn
} else {
    run all
}
