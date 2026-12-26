create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {ext_clk}]

// pll_video (rtl/top.sv): clk_tmds = 27 * 14 / 3 = 126 MHz, the TMDS
// serialisers' fast clock; clk = clk_tmds / 5 = 25.2 MHz through a CLKDIV, the
// picture's.
create_generated_clock -name clk_tmds -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 14 -divide_by 3 [get_pins {pll_video_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk -source [get_pins {pll_video_inst/rpll_inst/CLKOUT}] -master_clock clk_tmds -divide_by 5 [get_pins {clk_div/CLKOUT}]
// The USB host's 48 MHz, from the MS5351
create_clock -name clk_usb -period 20.833 [get_ports {clk_usb}]

// pll_snes: clk_mem = 27 * 16 / 5 = 86.4 MHz, clk_snes a quarter of it
create_generated_clock -name clk_mem -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 16 -divide_by 5 [get_pins {pll_snes_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk_snes -source [get_pins {pll_snes_inst/rpll_inst/CLKOUT}] -master_clock clk_mem -divide_by 4 [get_pins {pll_snes_inst/rpll_inst/CLKOUTD}]

// They meet through synchronisers; the serialisers take clk's data on their own
set_clock_groups -asynchronous -group [get_clocks {clk_osc}] -group [get_clocks {clk_tmds clk}] -group [get_clocks {clk_mem clk_snes}] -group [get_clocks {clk_usb}]

// The SNES to the SDRAM controller, three of its clocks, and back, three: from
// SNESTang (src/snestang.sdc; the start of src/sdram_nano.v says why). Its
// cycles 2 and 4 look at the VRAM's requests earlier than that.
set_multicycle_path 3 -end -setup -from [get_clocks {clk_snes}] -to [get_clocks {clk_mem}]
set_multicycle_path 2 -end -hold -from [get_clocks {clk_snes}] -to [get_clocks {clk_mem}]
set_multicycle_path 1 -end -setup -from [get_regs {sys/vram?_req*}] -to [get_clocks {clk_mem}]
set_multicycle_path 0 -end -hold -from [get_regs {sys/vram?_req*}] -to [get_clocks {clk_mem}]
set_multicycle_path 3 -start -setup -from [get_clocks {clk_mem}] -to [get_clocks {clk_snes}]
set_multicycle_path 2 -start -hold -from [get_clocks {clk_mem}] -to [get_clocks {clk_snes}]

// The serialisers' reset: released once, before there is a picture
set_false_path -from [get_regs {rst_s0}] -to [get_clocks {clk_tmds}]

report_timing -setup -max_paths 40 -max_common_paths 1
