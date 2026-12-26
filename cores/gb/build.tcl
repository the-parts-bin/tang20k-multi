# Gowin synthesis, place and route and bitstream for the Tang Nano 20K: build.sh
# runs this with ../../tools/gw_sh.sh (impl/pnr/gb.fs).
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

set n cache/pocketgbc/rtl
foreach f [concat \
    $n/gb_port/gb_stubs.v \
    $n/gb/gb.v $n/gb/video.v $n/gb/cgb_palette.sv $n/gb/sprites.v $n/gb/sprites_extra.v $n/gb/sprites_extra_store.v \
    $n/gb/timer.v $n/gb/hdma.v $n/gb/link.v $n/gb/cart.v [glob $n/gb/mappers/*.v] \
    rtl/port/bus_savestates.sv rtl/port/reg_savestates.sv rtl/port/t80_pack.sv \
    rtl/port/t80_alu.sv rtl/port/t80_mcode.sv rtl/port/t80_reg.sv rtl/port/t80.sv rtl/port/gbse.sv rtl/port/gbc_snd.sv \
    $n/sys/ce_gen.sv $n/sys/fb_writer.sv $n/video/gb_color.sv \
    [glob rtl/*.sv] rtl/gowin/pll_gb.v \
    ../nes/rtl/rom_reader.sv ../nes/rtl/remote_kbd.sv ../nes/rtl/pads.sv ../nes/rtl/gowin/pll_video.v \
    [glob ../../rtl/console/*.sv ../../rtl/hdmi/*.sv ../../rtl/usb8/*.sv ../../rtl/launch/*.sv ../../rtl/storage/*.sv]] {
    add_file $f
}
add_file top.cst
add_file top.sdc

set_option -top_module top
set_option -output_base_name gb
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
