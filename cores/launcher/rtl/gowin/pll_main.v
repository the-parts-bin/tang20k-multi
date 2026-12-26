// The menu's main clocks, by hand from Gowin's rPLL template (UG286):
//   clkout  = 27 * 32 / 9 = 96 MHz (VCO 768 MHz): the SDRAM
//   clkoutd = clkout / 2 = 48 MHz: the CPU and the USB host
module pll_main (
    output wire clkout,
    output wire clkoutd,
    output wire lock,
    input  wire reset,
    input  wire clkin
);

wire clkoutp_o;
wire clkoutd3_o;
wire gw_gnd = 1'b0;

rPLL rpll_inst (
    .CLKOUT   (clkout),
    .LOCK     (lock),
    .CLKOUTP  (clkoutp_o),
    .CLKOUTD  (clkoutd),
    .CLKOUTD3 (clkoutd3_o),
    .RESET    (reset),
    .RESET_P  (gw_gnd),
    .CLKIN    (clkin),
    .CLKFB    (gw_gnd),
    .FBDSEL   (6'b0),
    .IDSEL    (6'b0),
    .ODSEL    (6'b0),
    .PSDA     (4'b0),
    .DUTYDA   (4'b0),
    .FDLY     (4'b0)
);

defparam rpll_inst.FCLKIN         = "27";
defparam rpll_inst.IDIV_SEL       = 8;      // div 9  -> 3.000 MHz
defparam rpll_inst.FBDIV_SEL      = 31;     // mul 32 -> 96.000 MHz
defparam rpll_inst.ODIV_SEL       = 8;      // VCO = 768 MHz (400..1200 MHz)
defparam rpll_inst.DYN_IDIV_SEL   = "false";
defparam rpll_inst.DYN_FBDIV_SEL  = "false";
defparam rpll_inst.DYN_ODIV_SEL   = "false";
defparam rpll_inst.PSDA_SEL       = "0000";
defparam rpll_inst.DYN_DA_EN      = "false";
defparam rpll_inst.DUTYDA_SEL     = "1000";
defparam rpll_inst.CLKOUT_FT_DIR  = 1'b1;
defparam rpll_inst.CLKOUTP_FT_DIR = 1'b1;
defparam rpll_inst.CLKOUT_DLY_STEP  = 0;
defparam rpll_inst.CLKOUTP_DLY_STEP = 0;
defparam rpll_inst.CLKFB_SEL      = "internal";
defparam rpll_inst.CLKOUT_BYPASS  = "false";
defparam rpll_inst.CLKOUTP_BYPASS = "false";
defparam rpll_inst.CLKOUTD_BYPASS = "false";
defparam rpll_inst.DYN_SDIV_SEL   = 2;
defparam rpll_inst.CLKOUTD_SRC    = "CLKOUT";
defparam rpll_inst.CLKOUTD3_SRC   = "CLKOUT";
defparam rpll_inst.DEVICE         = "GW2AR-18C";

endmodule
