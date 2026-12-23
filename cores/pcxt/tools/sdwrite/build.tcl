# The SD card writer's bitstream (run from tools/sdwrite by build.sh):
# impl/pnr/sdwrite.fs
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C
add_file sdwrite_top.sv
add_file sd_writer.sv
add_file ../../rtl/serial/serial_link.sv
add_file ../../../../rtl/storage/sd_card.sv
add_file ../../../../rtl/launch/launch_rom.sv
add_file sdwrite.cst
add_file sdwrite.sdc
set_option -top_module sdwrite_top
set_option -output_base_name sdwrite
set_option -verilog_std sysv2017
run all
