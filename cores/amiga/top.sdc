create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {ext_clk}]

// pll_video (rtl/home/board/top.sv): clk_tmds = 27 * 14 / 3 = 126 MHz, the TMDS
// serialisers' fast clock; clk = clk_tmds / 5 = 25.2 MHz through a CLKDIV, the
// picture's.
create_generated_clock -name clk_tmds -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 14 -divide_by 3 [get_pins {pll_video_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk -source [get_pins {pll_video_inst/rpll_inst/CLKOUT}] -master_clock clk_tmds -divide_by 5 [get_pins {clk_div/CLKOUT}]
// The USB host's 48 MHz, from the MS5351
create_clock -name clk_usb -period 20.833 [get_ports {clk_usb}]

// The machine's 28.375 MHz, likewise, through pll_sys2: clk_sys2, twice that, for the SDRAM, and
// clk_sys, in step with it
create_clock -name clk_in -period 35.242 [get_ports {clk_in}]
create_generated_clock -name clk_sys2 -source [get_ports {clk_in}] -master_clock clk_in -multiply_by 2 [get_pins {pll_sys_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk_sys -source [get_pins {pll_sys_inst/rpll_inst/CLKOUT}] -master_clock clk_sys2 -divide_by 2 [get_pins {pll_sys_inst/rpll_inst/CLKOUTD}]

// What the chipset gives to ami_mem and ami_frame is taken at those edges of clk_sys2 that are
// clk_sys's, too, two after it changes. (The way back is one of clk_sys2's clocks long.)
set_multicycle_path 2 -end -setup -rise_from [get_clocks {clk_sys}] -to [get_clocks {clk_sys2}]
set_multicycle_path 1 -end -hold -rise_from [get_clocks {clk_sys}] -to [get_clocks {clk_sys2}]

// They meet through synchronisers; the serialisers take clk's data on their own
set_clock_groups -asynchronous -group [get_clocks {clk_osc}] -group [get_clocks {clk_tmds clk}] -group [get_clocks {clk_in clk_sys2 clk_sys}] -group [get_clocks {clk_usb}]

// The serialisers' reset: released once, before there is a picture
set_false_path -from [get_regs {rst_s0}] -to [get_clocks {clk_tmds}]

report_timing -setup -max_paths 40 -max_common_paths 1
