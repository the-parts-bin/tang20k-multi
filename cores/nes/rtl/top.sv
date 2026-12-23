// The NES on the Tang Nano 20K (GW2AR-LV18QN88C8/I7): the board's clocks and
// pins around rtl/nes_sys.sv.
//
// Clocks: pll_nes (NESTang's) makes the SDRAM's 64.8 MHz, a third of it for
// the NES (21.6 MHz, 0.6% above the real one's), and the SDRAM pin's, shifted.
// pll_video makes 126 MHz, the TMDS serialisers' fast clock; clk, 25.2 MHz, is
// that through a CLKDIV / 5; its divide by 3 through a CLKDIV / 3.5 is the USB
// host core's 12 MHz.
//
// Buttons: S1 is the console's reset, S2 leads back to the menu.
//
// LEDs (on = true): 0 the game runs, 1 there is none (or not a good one),
// 2 the SD card is being read, 4 a USB device is there.
`default_nettype none

module top (
    input  wire        ext_clk,     // 27 MHz oscillator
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

    // USB, low speed: D- and D+ of two ports, with the host's pull-downs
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

    wire clk_tmds, clk_v42, clk, clk_usb, clk_nes, clk_mem, lock_video;

    pll_video pll_video_inst (.clkout(clk_tmds), .clkoutd3(clk_v42), .lock(lock_video),
                              .clkin(ext_clk));
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) clk_div (
        .HCLKIN(clk_tmds), .RESETN(1'b1), .CALIB(1'b0), .CLKOUT(clk)
    );
    CLKDIV #(.DIV_MODE("3.5"), .GSREN("false")) usb_div (
        .HCLKIN(clk_v42), .RESETN(1'b1), .CALIB(1'b0), .CLKOUT(clk_usb)
    );
    gowin_pll_nes pll_nes_inst (.clkin(ext_clk), .clkoutd3(clk_nes), .clkout(clk_mem),
                                .clkoutp(O_sdram_clk));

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
    logic       rst_nes = 1;
    always_ff @(posedge clk_nes) begin
        rst_n_s <= {rst_n_s[1:0], rst};
        rst_nes <= rst_n_s[2];
    end

    // The console's reset, for 12 ms or more
    logic  [1:0] s1_s;
    logic [17:0] s1_t = 0;
    always_ff @(posedge clk_nes) begin
        s1_s <= {s1_s[0], reset};
        if (s1_s[1])
            s1_t <= '1;
        else if (s1_t != 0)
            s1_t <= s1_t - 1'b1;
    end

    // ---------------------------------------------------------------------
    // USB host: two ports, a gamepad or a keyboard on each. The core runs on
    // its 12 MHz; a report crosses to the NES's clock as a toggle, its bytes holding
    // still until the next transaction (11 us or more).

    logic [13:0] usb_frame = 0;         // the core's 1 ms frame timer
    wire         usb_sof = usb_frame == 14'd12001;
    always_ff @(posedge clk_usb)
        usb_frame <= usb_sof ? 14'd0 : usb_frame + 1'b1;

    wire         usb_rst_src = rst || !lock_video;
    logic  [1:0] usb_rst_s = 0;
    always_ff @(posedge clk_usb or posedge usb_rst_src)
        if (usb_rst_src)
            usb_rst_s <= 0;
        else
            usb_rst_s <= {usb_rst_s[0], 1'b1};
    wire         usb_rst_n = usb_rst_s[1];

    wire  [9:0] usb_rom_adr;
    wire  [3:0] usb_rom_data, usb_typ;
    wire        usb_report, usb_report_port;
    wire [55:0] usb_rpt;
    usb_hid_host_rom usb_rom (.clk(clk_usb), .adr(usb_rom_adr), .data(usb_rom_data));
    usb_hid_host #(.RPT_BYTES(7)) usb (
        .usbclk(clk_usb), .usbrst_n({usb_rst_n, usb_rst_n}), .sof(usb_sof),
        .usb_dm0(usb_dm), .usb_dp0(usb_dp), .usb_dm1(usb2_dm), .usb_dp1(usb2_dp),
        .typ(usb_typ), .report(usb_report), .report_port(usb_report_port), .conerr(),
        .rpt(usb_rpt), .dbg_ukp(),
        .rom_adr(usb_rom_adr), .rom_data(usb_rom_data)
    );

    logic usb_toggle, usb_port_r;
    always_ff @(posedge clk_usb or negedge usb_rst_n)
        if (!usb_rst_n)
            usb_toggle <= 0;
        else if (usb_report) begin
            usb_toggle <= !usb_toggle;
            usb_port_r <= usb_report_port;
        end

    logic  [2:0] tog_s;
    logic  [3:0] typ_s1, typ_s2;
    logic        rpt_valid, rpt_port;
    logic [55:0] rpt;
    always_ff @(posedge clk_nes) begin
        tog_s <= {tog_s[1:0], usb_toggle};
        typ_s1 <= usb_typ;
        typ_s2 <= typ_s1;
        rpt_valid <= tog_s[2] != tog_s[1];
        if (tog_s[2] != tog_s[1]) begin
            rpt <= usb_rpt;
            rpt_port <= usb_port_r;
        end
        if (rst_nes)
            rpt_valid <= 0;
    end

    // ---------------------------------------------------------------------
    // The system

    wire [23:0] rgb;
    wire        blank, hs, vs, aud_valid, running, fault;
    wire [15:0] aud;
    nes_sys sys (
        .clk(clk_nes), .fclk(clk_mem), .rst(rst_nes), .reset_btn(s1_t != 0), .px(clk), .px_rst(rst),
        .sdram_dq(IO_sdram_dq), .sdram_a(O_sdram_addr), .sdram_ba(O_sdram_ba), .sdram_dqm(O_sdram_dqm),
        .sdram_cs_n(O_sdram_cs_n), .sdram_we_n(O_sdram_wen_n), .sdram_ras_n(O_sdram_ras_n),
        .sdram_cas_n(O_sdram_cas_n), .sdram_cke(O_sdram_cke),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ_s2), .uart_rx(rxd),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud(aud),
        .running(running), .fault(fault)
    );

    wire [9:0] tmds [2:0];
    hdmi_out hdmi (
        .clk(clk), .rst(rst), .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .pol(2'b11),
        .aud_valid(aud_valid), .aud_l(aud), .aud_r(aud), .tmds(tmds)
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

    assign led = ~{1'b0, typ_s2 != 0, 1'b0, !sd_cs_n, fault, running};
endmodule

`default_nettype wire
