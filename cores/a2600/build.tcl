# Gowin synthesis, place and route and bitstream for the Tang Nano 20K: build.sh
# runs this with ../../tools/gw_sh.sh. Output: impl/pnr/a2600.fs
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

foreach f [concat \
    rtl/port/t65_pack.sv rtl/port/common.sv \
    [lsearch -all -inline -not -regexp [glob rtl/port/*.sv] {t65_pack|common}] [glob rtl/*.sv] rtl/gowin/pll_a2600.v \
    ../nes/rtl/rom_reader.sv ../nes/rtl/remote_kbd.sv ../nes/rtl/pads.sv ../nes/rtl/gowin/pll_video.v \
    ../../rtl/console/sdram_ctl.sv ../../rtl/console/audio48.sv \
    [glob ../../rtl/hdmi/*.sv ../../rtl/usb8/*.sv ../../rtl/launch/*.sv ../../rtl/storage/*.sv]] {
    add_file $f
}
add_file top.cst
add_file top.sdc

set_option -top_module top
set_option -output_base_name a2600
set_option -verilog_std sysv2017
set_option -include_path "../../rtl/launch"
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
