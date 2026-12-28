# Gowin synthesis, place and route and bitstream of a home computer for the Tang Nano
# 20K. The core's build.tcl sets sys (its directory's name) and files (its own), then
# sources this; incs, if set, are more include directories, cst more constraints, and launch 0 says that they place the launch
# parameters. Output: impl/pnr/$sys.fs
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

foreach f [concat \
    [glob ../../rtl/z80/*pack.sv] [lsearch -all -inline -not -glob [glob ../../rtl/z80/*.sv] *pack*] $files \
    ../../rtl/home/frame_store.sv ../../rtl/home/hid_scan.sv ../../rtl/home/ay8910.sv \
    ../../rtl/home/board/top.sv ../../rtl/home/board/pll_sys.v ../../rtl/home/board/pll_sys2.v \
    ../nes/rtl/rom_reader.sv ../nes/rtl/remote_kbd.sv ../nes/rtl/gowin/pll_video.v \
    ../../rtl/console/sdram_ctl.sv ../../rtl/console/audio48.sv \
    [glob ../../rtl/hdmi/*.sv ../../rtl/usb8/*.sv ../../rtl/launch/*.sv ../../rtl/storage/*.sv]] {
    add_file $f
}
set all [open ../../rtl/home/board/top.cst]
set text [read $all]
close $all
if {[info exists cst]} {        ;# (one file is all that the tool takes)
    file mkdir build
    set more [open $cst]
    if {[info exists launch] && !$launch} { regsub -all -line {^INS_LOC .*$} $text {} text }
    append text "\n" [read $more]
    close $more
    set all [open build/top.cst w]
    puts $all $text
    close $all
    add_file build/top.cst
} else {
    add_file ../../rtl/home/board/top.cst
}
add_file top.sdc

set_option -top_module top
set_option -output_base_name $sys
set_option -verilog_std sysv2017
set_option -include_path [join [concat ../../rtl/launch rtl [expr {[info exists incs] ? $incs : {}}]] {;}]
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
