create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {ext_clk}]

// pll_video (rtl/top.sv): clk_tmds = 27 * 14 / 3 = 126 MHz, the TMDS
// serialisers' fast clock; clk = clk_tmds / 5 = 25.2 MHz through a CLKDIV, the
// picture's.
create_generated_clock -name clk_tmds -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 14 -divide_by 3 [get_pins {pll_video_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk -source [get_pins {pll_video_inst/rpll_inst/CLKOUT}] -master_clock clk_tmds -divide_by 5 [get_pins {clk_div/CLKOUT}]
// The USB host's 48 MHz, from the MS5351
create_clock -name clk_usb -period 20.833 [get_ports {clk_usb}]

// pll_gb: 27 * 5 / 4 = 33.75 MHz
create_generated_clock -name clk_sys -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 5 -divide_by 4 [get_pins {pll_gb_inst/rpll_inst/CLKOUT}]

// They meet through synchronisers; the serialisers take clk's data on their own
set_clock_groups -asynchronous -group [get_clocks {clk_osc}] -group [get_clocks {clk_tmds clk}] -group [get_clocks {clk_sys}] -group [get_clocks {clk_usb}]

// The serialisers' reset: released once, before there is a picture
set_false_path -from [get_regs {rst_s0}] -to [get_clocks {clk_tmds}]

report_timing -setup -max_paths 40 -max_common_paths 1

# The LCD's control register changes on a falling edge while the CPU's clock enable is
# up; the CPU looks at what follows from it with the next enable, 3.5 clocks later at the
# least (at double speed). The other way it is half a clock, as it says.
set_multicycle_path -setup -end 2 -from [get_regs {sys/machine/video/lcdc_*}] -to [get_regs {sys/machine/cpu/u0/TmpAddr_*}]
set_multicycle_path -hold -end 1 -from [get_regs {sys/machine/video/lcdc_*}] -to [get_regs {sys/machine/cpu/u0/TmpAddr_*}]
