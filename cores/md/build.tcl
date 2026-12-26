# Gowin synthesis, place and route and bitstream for the Tang Nano 20K
# (build.sh runs this with ../../tools/gw_sh.sh): impl/pnr/md.fs.
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

set g cache/genthang/src
foreach f [concat \
    $g/common/dpram.v $g/common/dpram_block.v $g/common/sdpram_block.v $g/common/dpram32_block.v \
    $g/fx68k/fx68k.sv $g/fx68k/fx68kAlu.sv $g/fx68k/uaddrPla.sv [glob $g/t80/*.v] \
    $g/vdp/vdp.v $g/peripherals/gen_io.sv [glob $g/jt89/*.v $g/jt12/*.v] $g/jt12/adpcm/jt10_adpcm_div.v \
    [glob rtl/*.sv] rtl/gowin/pll_md.v \
    ../nes/rtl/rom_reader.sv ../nes/rtl/remote_kbd.sv ../snes/rtl/pads.sv ../nes/rtl/gowin/pll_video.v \
    ../../rtl/console/audio48.sv ../../rtl/console/cart_save.sv \
    [glob ../../rtl/hdmi/*.sv ../../rtl/usb8/*.sv ../../rtl/launch/*.sv ../../rtl/storage/*.sv]] {
    add_file $f
}
add_file top.cst
add_file top.sdc

set_option -top_module top
set_option -output_base_name md
set_option -verilog_std sysv2017
set_option -include_path "../../rtl/launch;cache/genthang/src/vdp;cache/genthang/src"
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
