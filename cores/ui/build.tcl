# Gowin synthesis, place and route and bitstream for the Tang Nano 20K
# (build.sh runs this with ../../tools/gw_sh.sh): impl/pnr/ui.fs.
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

# (the picture's clock is the XT's)
foreach f [concat [glob rtl/*.sv rtl/gowin/*.v] ../pcxt/rtl/gowin/pll_video.v \
                  [glob ../../rtl/hdmi/*.sv ../../rtl/usb8/*.sv]] {
    add_file $f
}
add_file top.cst
add_file top.sdc

set_option -top_module top
set_option -output_base_name ui
set_option -verilog_std sysv2017
# 0.3 s from the flash instead of 2.9
set_option -loading_rate 25.000
# USB port 1 is on SSPI configuration pins (54, 56), the flash is on MSPI's
set_option -use_mspi_as_gpio 1
set_option -use_sspi_as_gpio 1
if {[info exists ::env(PC_SYN_ONLY)]} {
    run syn
} else {
    run all
}
