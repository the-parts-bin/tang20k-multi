open_project sdbridge.gprj
set_option -top_module sdbridge
set_option -verilog_std sysv2017
set_option -use_mspi_as_gpio 1
set_option -use_sspi_as_gpio 1
set_option -bit_compress 1
run all
