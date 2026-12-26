create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {ext_clk}]

// pll_video (rtl/top.sv): clk_tmds = 27 * 14 / 3 = 126 MHz, the TMDS
// serialisers' fast clock; clk = clk_tmds / 5 = 25.2 MHz through a CLKDIV, the
// picture's.
create_generated_clock -name clk_tmds -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 14 -divide_by 3 [get_pins {pll_video_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk -source [get_pins {pll_video_inst/rpll_inst/CLKOUT}] -master_clock clk_tmds -divide_by 5 [get_pins {clk_div/CLKOUT}]
// The USB host's 48 MHz, from the MS5351
create_clock -name clk_usb -period 20.833 [get_ports {clk_usb}]

// pll_a2600: 27 * 2 / 3 = 18 MHz, and clk_tia = clk_sys / 5 = 3.6 MHz through a CLKDIV
create_generated_clock -name clk_sys -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 2 -divide_by 3 [get_pins {pll_a2600_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk_tia -source [get_pins {pll_a2600_inst/rpll_inst/CLKOUT}] -master_clock clk_sys -divide_by 5 [get_pins {tia_div/CLKOUT}]

// They meet through synchronisers; the serialisers take clk's data on their own
set_clock_groups -asynchronous -group [get_clocks {clk_osc}] -group [get_clocks {clk_tmds clk}] -group [get_clocks {clk_sys clk_tia}] -group [get_clocks {clk_usb}]

// The serialisers' reset: released once, before there is a picture
set_false_path -from [get_regs {rst_s0}] -to [get_clocks {clk_tmds}]

report_timing -setup -max_paths 40 -max_common_paths 1
