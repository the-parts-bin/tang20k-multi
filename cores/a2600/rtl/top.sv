// The Atari 2600 on the Tang Nano 20K (GW2AR-LV18QN88C8/I7): the board's clocks
// and pins around rtl/a2600_sys.sv.
//
// Clocks: pll_a2600 makes the 18 MHz that the SDRAM works with (its own is half a period
// later); clk_tia, 3.6 MHz, is that through a CLKDIV / 5 and the machine's (0.6%
// above the real one's 3.58). pll_video makes 126 MHz, the TMDS serialisers' fast
// clock; clk, 25.2 MHz, is that / 5. The USB host's 48 MHz comes from the
// board's MS5351 clock generator, which the BL616 sets before it loads the core
// (mkcore.py --clock). Without it, there is only no USB.
//
// Buttons: S1 switches the console off and on, S2 leads back to the menu.
//
// LEDs (on = true): 0 the game runs, 1 there is none (or not a good one),
// 2 the SD card is in use, 3 its cartridge is of a kind that isn't here, 4 a USB
// device is there.
`default_nettype none

module top (
    input  wire        ext_clk,     // 27 MHz oscillator
    input  wire        clk_usb,     // 48 MHz, the MS5351's output 1 (see above)
    input  wire        reset,       // button S1, active high
    input  wire        s2,          // button S2, active high
    input  wire        rxd,         // serial port (the BL616's USB): keys from the computer
    output wire        txd,
    output wire        attn_n,      // to the BL616: low while S2 is held (docs/launch.md)
    output wire  [5:0] led,         // active low

    // SD card (SPI mode; DAT1 and DAT2 held high)
    output wire        sd_clk,
    output wire        sd_cs_n,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        sd_dat1,
    output wire        sd_dat2,

    // USB: D- and D+ of two ports, with the host's pull-downs
    inout  wire        usb_dm,
    inout  wire        usb_dp,
    inout  wire        usb2_dm,
    inout  wire        usb2_dp,

    // HDMI
    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire  [2:0] tmds_data_p,
    output wire  [2:0] tmds_data_n,

    // The embedded SDRAM (the GW2AR's internal connections: no pins)
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire  [3:0] O_sdram_dqm,
    output wire [10:0] O_sdram_addr,
    output wire  [1:0] O_sdram_ba,
    inout  wire [31:0] IO_sdram_dq
);
    // No clock, no state: it works whatever state the core is in
    assign attn_n = s2 ? 1'b0 : 1'bz;
    assign txd = 1'b1;
    assign sd_dat1 = 1'b1;
    assign sd_dat2 = 1'b1;

    // ---------------------------------------------------------------------
    // Clocks and resets

    wire clk_tmds, clk, clk_sys, clk_tia, lock_video;

    pll_video pll_video_inst (.clkout(clk_tmds), .clkoutd3(), .lock(lock_video),
                              .clkin(ext_clk));
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) clk_div (
        .HCLKIN(clk_tmds), .RESETN(1'b1), .CALIB(1'b0), .CLKOUT(clk)
    );
    pll_a2600 pll_a2600_inst (.clkin(ext_clk), .clkout(clk_sys), .clkoutp(O_sdram_clk), .lock());
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) tia_div (
        .HCLKIN(clk_sys), .RESETN(1'b1), .CALIB(1'b0), .CLKOUT(clk_tia)
    );

    // For a few milliseconds after power-up
    logic [16:0] rst_cnt = 0;
    logic        rst = 1;
    always_ff @(posedge clk or negedge lock_video)
        if (!lock_video) begin
            rst_cnt <= 0;
            rst <= 1;
        end else if (!rst_cnt[16])
            rst_cnt <= rst_cnt + 1'b1;
        else
            rst <= 0;
    logic [2:0] rst_n_s = 3'b111;
    logic       rst_sys = 1;
    always_ff @(posedge clk_sys) begin
        rst_n_s <= {rst_n_s[1:0], rst};
        rst_sys <= rst_n_s[2];
    end

    // Off for 15 ms or more
    logic  [1:0] s1_s;
    logic [17:0] s1_t = 0;
    always_ff @(posedge clk_sys) begin
        s1_s <= {s1_s[0], reset};
        if (s1_s[1])
            s1_t <= '1;
        else if (s1_t != 0)
            s1_t <= s1_t - 1'b1;
    end

    // ---------------------------------------------------------------------
    // USB host: two ports, a gamepad or a keyboard on each

    wire  [3:0] typ;
    wire        rpt_valid, rpt_port;
    wire [55:0] rpt;
    usb8_host usb (
        .clk48(clk_usb), .rst(rst),
        .usb_dm(usb_dm), .usb_dp(usb_dp), .usb2_dm(usb2_dm), .usb2_dp(usb2_dp),
        .clk(clk_sys), .typ(typ), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt)
    );

    // ---------------------------------------------------------------------
    // The system

    wire [23:0] rgb;
    wire        blank, hs, vs, aud_valid, no_type, running, fault;
    wire [15:0] aud_l, aud_r;
    a2600_sys sys (
        .clk(clk_sys), .clk_tia(clk_tia), .rst(rst_sys), .reset_btn(s1_t != 0), .px(clk), .px_rst(rst),
        .sdram_dq(IO_sdram_dq), .sdram_a(O_sdram_addr), .sdram_ba(O_sdram_ba), .sdram_dqm(O_sdram_dqm),
        .sdram_cs_n(O_sdram_cs_n), .sdram_we_n(O_sdram_wen_n), .sdram_ras_n(O_sdram_ras_n),
        .sdram_cas_n(O_sdram_cas_n), .sdram_cke(O_sdram_cke),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ), .uart_rx(rxd),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .running(running), .fault(fault), .no_type(no_type)
    );

    wire [9:0] tmds [2:0];
    hdmi_out hdmi (
        .clk(clk), .rst(rst), .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .pol(2'b11),
        .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r), .tmds(tmds)
    );

    // ---------------------------------------------------------------------
    // HDMI: the serialisers and the differential outputs

    wire [2:0] tmds_ser;
    wire       tmds_clk_ser;
    serializer ser (
        .clk_pixel(clk), .clk_pixel_x5(clk_tmds), .reset(rst),
        .tmds_internal(tmds), .tmds(tmds_ser), .tmds_clock(tmds_clk_ser)
    );
    ELVDS_OBUF tmds_b (.I(tmds_ser[0]), .O(tmds_data_p[0]), .OB(tmds_data_n[0]));
    ELVDS_OBUF tmds_g (.I(tmds_ser[1]), .O(tmds_data_p[1]), .OB(tmds_data_n[1]));
    ELVDS_OBUF tmds_r (.I(tmds_ser[2]), .O(tmds_data_p[2]), .OB(tmds_data_n[2]));
    ELVDS_OBUF tmds_c (.I(tmds_clk_ser), .O(tmds_clk_p), .OB(tmds_clk_n));

    assign led = ~{1'b0, typ != 0, no_type, !sd_cs_n, fault, running};
endmodule

`default_nettype wire
