create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {ext_clk}]

// pll_video, clk_div (rtl/top.sv): 126 MHz for the serialisers, 25.2 MHz for the
// picture. pll_main: 96 MHz for the SDRAM and 48 MHz for the rest, in step:
// what crosses between those two is timed.
create_generated_clock -name clk_tmds -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 14 -divide_by 3 [get_pins {pll_video_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk_pix -source [get_pins {pll_video_inst/rpll_inst/CLKOUT}] -master_clock clk_tmds -divide_by 5 [get_pins {clk_div/CLKOUT}]
create_generated_clock -name clk_sys -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 32 -divide_by 9 [get_pins {pll_main_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk -source [get_pins {pll_main_inst/rpll_inst/CLKOUT}] -master_clock clk_sys -divide_by 2 [get_pins {pll_main_inst/rpll_inst/CLKOUTD}]

// The picture meets the rest through synchronisers and two-clock RAMs (rtl/scan.sv)
set_clock_groups -asynchronous -group [get_clocks {clk_osc}] -group [get_clocks {clk_tmds clk_pix}] -group [get_clocks {clk_sys clk}]
