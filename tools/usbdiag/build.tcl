set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C
foreach f {top.sv ../../cores/pcxt/rtl/gowin/pll_usb.v ../../rtl/usb/usb_hid_host.v ../../rtl/usb/usb_hid_host_rom.v top.cst top.sdc} { add_file $f }
set_option -top_module top
set_option -output_base_name usbdiag
set_option -verilog_std sysv2017
set_option -use_mspi_as_gpio 1
set_option -use_sspi_as_gpio 1
run all
