create_clock -name clk_osc -period 37.037 [get_ports {ext_clk}]
create_generated_clock -name clk_usb -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 4 -divide_by 9 [get_pins {pll/rpll_inst/CLKOUTD}]
