create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {ext_clk}]

// pll_video (rtl/top.sv): clk_tmds = 27 * 14 / 3 = 126 MHz, the TMDS
// serialisers' fast clock; clk = clk_tmds / 5 = 25.2 MHz through a CLKDIV, the
// picture's; clk_usb = clk_tmds / 10.5 = 12 MHz.
create_generated_clock -name clk_tmds -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 14 -divide_by 3 [get_pins {pll_video_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk -source [get_pins {pll_video_inst/rpll_inst/CLKOUT}] -master_clock clk_tmds -divide_by 5 [get_pins {clk_div/CLKOUT}]
create_generated_clock -name clk_usb -source [get_pins {pll_video_inst/rpll_inst/CLKOUT}] -master_clock clk_tmds -multiply_by 2 -divide_by 21 [get_pins {usb_div/CLKOUT}]

// pll_nes: clk_mem = 27 * 12 / 5 = 64.8 MHz, clk_nes a third of it
create_generated_clock -name clk_mem -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 12 -divide_by 5 [get_pins {pll_nes_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk_nes -source [get_pins {pll_nes_inst/rpll_inst/CLKOUT}] -master_clock clk_mem -divide_by 3 [get_pins {pll_nes_inst/rpll_inst/CLKOUTD3}]

// They meet through synchronisers; the serialisers take clk's data on their own
set_clock_groups -asynchronous -group [get_clocks {clk_osc}] -group [get_clocks {clk_tmds clk}] -group [get_clocks {clk_mem clk_nes}] -group [get_clocks {clk_usb}]

// The NES to the SDRAM controller, three of its clocks, and back, two: from
// NESTang (src/boards/nano20k.sdc)
set_multicycle_path 3 -end -setup -from [get_clocks {clk_nes}] -to [get_clocks {clk_mem}]
set_multicycle_path 2 -end -hold -from [get_clocks {clk_nes}] -to [get_clocks {clk_mem}]
set_multicycle_path 2 -start -setup -from [get_clocks {clk_mem}] -to [get_clocks {clk_nes}]
set_multicycle_path 1 -start -hold -from [get_clocks {clk_mem}] -to [get_clocks {clk_nes}]

// The serialisers' reset: released once, before there is a picture
set_false_path -from [get_regs {rst_s0}] -to [get_clocks {clk_tmds}]

report_timing -setup -max_paths 40 -max_common_paths 1
