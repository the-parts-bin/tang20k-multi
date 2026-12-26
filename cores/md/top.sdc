create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {ext_clk}]

// pll_video (rtl/top.sv): clk_tmds = 27 * 14 / 3 = 126 MHz, the TMDS
// serialisers' fast clock; clk = clk_tmds / 5 = 25.2 MHz through a CLKDIV, the
// picture's.
create_generated_clock -name clk_tmds -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 14 -divide_by 3 [get_pins {pll_video_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk -source [get_pins {pll_video_inst/rpll_inst/CLKOUT}] -master_clock clk_tmds -divide_by 5 [get_pins {clk_div/CLKOUT}]
// The USB host's 48 MHz, from the MS5351
create_clock -name clk_usb -period 20.833 [get_ports {clk_usb}]

// pll_md: 27 * 2 = 54 MHz for the machine and the SDRAM, and half of it
create_generated_clock -name clk_md -source [get_ports {ext_clk}] -master_clock clk_osc -multiply_by 2 [get_pins {pll_md_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk_sys -source [get_pins {pll_md_inst/rpll_inst/CLKOUT}] -master_clock clk_md -divide_by 2 [get_pins {pll_md_inst/rpll_inst/CLKOUTD}]

// What the Z80 and the rest at 27 MHz give to the machine is there long before it is
// taken (the Z80 has a step in 15 of clk_md; the others: rtl/md_sys.sv)
set_multicycle_path 4 -end -setup -from [get_clocks {clk_sys}] -to [get_clocks {clk_md}]
set_multicycle_path 3 -end -hold -from [get_clocks {clk_sys}] -to [get_clocks {clk_md}]
// jt12's phase increment is taken by FM_CLKEN, a clock in seven
set_multicycle_path 7 -setup -to [get_regs {sys/machine/fm/u_jt12/u_pg/phinc_II*}]
set_multicycle_path 6 -hold -to [get_regs {sys/machine/fm/u_jt12/u_pg/phinc_II*}]

// They meet through synchronisers; the serialisers take clk's data on their own
set_clock_groups -asynchronous -group [get_clocks {clk_osc}] -group [get_clocks {clk_tmds clk}] -group [get_clocks {clk_md clk_sys}] -group [get_clocks {clk_usb}]

// The serialisers' reset: released once, before there is a picture
set_false_path -from [get_regs {rst_s0}] -to [get_clocks {clk_tmds}]

report_timing -setup -max_paths 40 -max_common_paths 1
