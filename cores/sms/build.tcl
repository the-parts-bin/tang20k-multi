# Gowin synthesis, place and route and bitstream for the Tang Nano 20K: build.sh
# runs this with ../../tools/gw_sh.sh, here for the Master System
# (impl/pnr/sms.fs), in ../gg for the Game Gear (impl/pnr/gg.fs).
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

set r ../sms
set n $r/cache/smstang/fpga
set e $n/engine
foreach f [concat \
    $e/system.v $e/vdp.v $e/vdp_main.v $e/vdp_background.v $e/vdp_sprites.v $e/vdp_sprite_shifter.v $e/vdp_cram.v \
    $e/dpram.v $e/io.v $e/audiomix.v [lsearch -all -inline -not [glob $e/t80/*.v] */t80pa.v] [glob $e/jt89/*.v] \
    $n/opll.v $n/rtl/sms_nano_raster.v \
    rtl/config.sv $r/rtl/sms_stubs.sv $r/rtl/sms_video.sv $r/rtl/sms_sys.sv $r/rtl/top.sv $r/rtl/gowin/pll_sms.v \
    ../nes/rtl/rom_reader.sv ../nes/rtl/remote_kbd.sv ../nes/rtl/pads.sv ../nes/rtl/gowin/pll_video.v \
    [glob ../../rtl/console/*.sv ../../rtl/hdmi/*.sv ../../rtl/usb8/*.sv ../../rtl/launch/*.sv ../../rtl/storage/*.sv]] {
    add_file $f
}
add_file $r/top.cst
add_file $r/top.sdc

set_option -top_module top
set_option -output_base_name [file tail [pwd]]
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
