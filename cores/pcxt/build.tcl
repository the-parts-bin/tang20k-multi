# Gowin synthesis, place and route and bitstream for the Tang Nano 20K
# (build.sh runs this with ../../tools/gw_sh.sh): impl/pnr/pcxt.fs.
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

set cache [expr {[info exists ::env(PC_CACHE)] ? $::env(PC_CACHE) : "cache"}]
set pcxt $cache/pcxt/rtl
set kf $pcxt/KFPC-XT/HDL
foreach f [concat \
    [lsearch -all -inline -not [glob $kf/KF8259/HDL/*.sv $kf/KF8253/HDL/*.sv \
                                     $kf/KF8255/HDL/*.sv $kf/KF8237/HDL/*.sv] *_inst.sv] \
    [glob $cache/jtopl/hdl/*.v] \
    [glob rtl/*.sv rtl/*/*.sv rtl/*/*.v] \
    [glob ../../rtl/{hdmi,launch,pc,storage,usb8}/*.{sv,v}]] {
    add_file $f
}
add_file top.cst
add_file top.sdc

set_option -top_module top
set_option -output_base_name pcxt
set_option -verilog_std sysv2017
set_option -include_path "$kf/KF8259/HDL;$kf/KF8253/HDL;$kf/KF8255/HDL;$kf/KF8237/HDL;../../rtl/launch"
# Place and route effort (PC_PLACE, PC_ROUTE override them)
set_option -place_option [expr {[info exists ::env(PC_PLACE)] ? $::env(PC_PLACE) : 0}]
set_option -route_option [expr {[info exists ::env(PC_ROUTE)] ? $::env(PC_ROUTE) : 2}]
# The SPI flash sits on the MSPI configuration pins (59-62): ordinary I/O
# once the FPGA has loaded its bitstream. USB port 1 is on SSPI
# configuration pins (54, 56).
set_option -use_mspi_as_gpio 1
set_option -use_sspi_as_gpio 1
if {[info exists ::env(PC_SYN_ONLY)]} {
    run syn
} else {
    run all
}
