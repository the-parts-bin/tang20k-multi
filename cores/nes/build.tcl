# Gowin synthesis, place and route and bitstream for the Tang Nano 20K
# (build.sh runs this with ../../tools/gw_sh.sh): impl/pnr/nes.fs.
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

set n cache/nestang/src
foreach f [concat rtl/config.sv \
    $n/apu.v $n/cart.sv $n/compat.v $n/dpram.v $n/EEPROM_24C0x.sv $n/game_loader.v $n/nes.v $n/ppu.v \
    $n/sdram_nes.v $n/pllr/gowin_pll_nes.v [glob $n/t65/*.v] \
    $n/mappers/generic.sv $n/mappers/iir_filter.v $n/mappers/JYCompany.sv $n/mappers/misc.sv \
    $n/mappers/MMC1.sv $n/mappers/MMC2.sv $n/mappers/MMC3.sv $n/mappers/MMC5.sv \
    $n/mappers/Namco.sv $n/mappers/Sachen.sv $n/mappers/Sunsoft.sv \
    [lsearch -all -inline -not [glob rtl/*.sv] rtl/config.sv] rtl/gowin/pll_video.v \
    [glob ../../rtl/hdmi/*.sv ../../rtl/usb8/*.sv ../../rtl/launch/*.sv ../../rtl/storage/*.sv]] {
    add_file $f
}
add_file top.cst
add_file top.sdc

set_option -top_module top
set_option -output_base_name nes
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
