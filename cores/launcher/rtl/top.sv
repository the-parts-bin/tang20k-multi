// The graphical menu on the Tang Nano 20K (GW2AR-LV18QN88C8/I7): a small
// computer (soc.sv) whose program, fw/, is in the SPI flash behind the
// bitstream. The SD card is the BL616's until the program takes it.
//
// Clocks: 126 and 25.2 MHz for the picture as in cores/pcxt/rtl/top.sv;
// pll_main's 96 MHz for the SDRAM and 48 MHz, its half, for the CPU and USB.
// All come from the oscillator: the board's clock generator isn't set yet when
// this starts.
`default_nettype none

module top (
    input  wire        ext_clk,     // 27 MHz oscillator
    input  wire  [1:0] btn,         // {S2, S1}, active high
    input  wire        rxd,         // to and from the BL616
    output wire        txd,
    output wire  [5:0] led,         // active low

    // The BL616's half-duplex SPI for the SD card (cores/sdbridge/sdbridge.v)
    input  wire        spi_csn,
    input  wire        spi_sclk,
    input  wire        spi_dir,     // never to be driven: the BL616's BOOT strap
    inout  wire        spi_dat,

    // SD card (SPI mode; DAT1 and DAT2 held high)
    output wire        sd_clk,
    output wire        sd_cs_n,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        sd_dat1,
    output wire        sd_dat2,

    // The SPI flash
    inout  wire        flash_clk,
    inout  wire        flash_cs_n,
    inout  wire        flash_mosi,
    input  wire        flash_miso,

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
    // ---------------------------------------------------------------------
    // Clocks and reset

    wire clk_tmds, clk_pix, clk_sys, clk, lock_video, lock_main;

    pll_video pll_video_inst (.clkout(clk_tmds), .lock(lock_video), .clkin(ext_clk));
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) clk_div (
        .HCLKIN(clk_tmds), .RESETN(1'b1), .CALIB(1'b0), .CLKOUT(clk_pix)
    );
    pll_main pll_main_inst (.clkout(clk_sys), .clkoutd(clk), .lock(lock_main), .reset(1'b0), .clkin(ext_clk));

    // Reset for 1.4 ms after power-up, and by the UART (uart.v)
    logic [15:0] rst_cnt = 0;
    wire         rst_n = &rst_cnt;
    wire         uart_reset;
    wire         hard_reset = !lock_main || !lock_video;
    always_ff @(posedge clk or posedge hard_reset)
        if (hard_reset)
            rst_cnt <= 0;
        else if (uart_reset)
            rst_cnt <= 0;
        else if (!rst_n)
            rst_cnt <= rst_cnt + 1'b1;

    logic rst_px_s = 1, rst_px = 1;
    always_ff @(posedge clk_pix)
        {rst_px, rst_px_s} <= {rst_px_s, !rst_n};

    // ---------------------------------------------------------------------
    // The SDRAM's pins: each through an IODELAY into an IDDR in its I/O cell

    wire [31:0] dq_out, dq_raw, dq_dly, dq_q0, dq_q1;
    wire        dq_oe;
    wire  [2:0] dly;
    assign O_sdram_clk = clk_sys;
    genvar i;
    generate
        for (i = 0; i < 32; i = i + 1) begin : g_dq
            IOBUF buf_i (.O(dq_raw[i]), .IO(IO_sdram_dq[i]), .I(dq_out[i]), .OEN(!dq_oe));
            IODELAY #(.C_STATIC_DLY(0)) dly_i (.DO(dq_dly[i]), .DF(), .DI(dq_raw[i]),
                                               .SDTAP(dly[0]), .SETN(dly[1]), .VALUE(dly[2]));
            IDDR ddr_i (.Q0(dq_q0[i]), .Q1(dq_q1[i]), .D(dq_dly[i]), .CLK(clk_sys));
        end
    endgenerate

    // ---------------------------------------------------------------------
    // USB host: two ports, a keyboard, a mouse or a gamepad on each

    wire  [3:0] typ;
    wire        rpt_valid, rpt_port;
    wire [55:0] rpt;
    usb8_host usb (
        .clk48(clk), .rst(!rst_n),
        .usb_dm(usb_dm), .usb_dp(usb_dp), .usb2_dm(usb2_dm), .usb2_dp(usb2_dp),
        .clk(clk), .typ(typ), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt)
    );

    // ---------------------------------------------------------------------
    // The computer

    wire        blank, hs, vs, aud_valid, spi_clk, mosi, flash_cs, flash_oe, sd_cs, sd_ours;
    wire [23:0] rgb;
    wire [15:0] aud_l, aud_r;
    wire  [5:0] leds;
    soc soc (
        .clk(clk), .sys_clk(clk_sys), .rst_n(rst_n), .pix_clk(clk_pix), .pix_rst(rst_px),
        .rxd(rxd), .txd(txd), .uart_reset(uart_reset),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .spi_clk(spi_clk), .spi_mosi(mosi), .flash_cs(flash_cs), .flash_oe(flash_oe),
        .flash_miso(flash_miso), .sd_cs(sd_cs), .sd_ours(sd_ours), .sd_miso(sd_miso), .bl_cs_n(spi_csn),
        .btn(btn), .led(leds),
        .usb_typ(typ), .usb_valid(rpt_valid), .usb_port(rpt_port), .usb_rpt(rpt),
        .sdram_cke(O_sdram_cke), .sdram_cs_n(O_sdram_cs_n), .sdram_ras_n(O_sdram_ras_n),
        .sdram_cas_n(O_sdram_cas_n), .sdram_wen_n(O_sdram_wen_n), .sdram_dqm(O_sdram_dqm),
        .sdram_addr(O_sdram_addr), .sdram_ba(O_sdram_ba),
        .dq_out(dq_out), .dq_oe(dq_oe), .dq_q0(dq_q0), .dq_q1(dq_q1), .dq_dly(dly)
    );
    assign led = ~leds;

    assign flash_clk  = flash_oe ? spi_clk && flash_cs : 1'bz;
    assign flash_cs_n = flash_oe ? !flash_cs : 1'bz;
    assign flash_mosi = flash_oe ? mosi : 1'bz;

    // The card: the CPU's or, through here as with cores/sdbridge, the BL616's
    assign sd_clk  = sd_ours ? spi_clk && !flash_cs : spi_sclk;
    assign sd_cs_n = sd_ours ? !sd_cs : spi_csn;
    assign sd_mosi = sd_ours ? mosi : spi_dir ? 1'b1 : spi_dat;
    assign spi_dat = spi_dir ? sd_miso || sd_ours : 1'bz;
    assign sd_dat1 = 1'b1;
    assign sd_dat2 = 1'b1;

    wire [9:0] tmds [2:0];
    hdmi_out hdmi (
        .clk(clk_pix), .rst(rst_px), .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .pol(2'b11),
        .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r), .tmds(tmds)
    );

    // ---------------------------------------------------------------------
    // HDMI: the serialisers and the differential outputs

    wire [2:0] tmds_ser;
    wire       tmds_clk_ser;
    serializer ser (
        .clk_pixel(clk_pix), .clk_pixel_x5(clk_tmds), .reset(rst_px),
        .tmds_internal(tmds), .tmds(tmds_ser), .tmds_clock(tmds_clk_ser)
    );
    ELVDS_OBUF tmds_b (.I(tmds_ser[0]), .O(tmds_data_p[0]), .OB(tmds_data_n[0]));
    ELVDS_OBUF tmds_g (.I(tmds_ser[1]), .O(tmds_data_p[1]), .OB(tmds_data_n[1]));
    ELVDS_OBUF tmds_r (.I(tmds_ser[2]), .O(tmds_data_p[2]), .OB(tmds_data_n[2]));
    ELVDS_OBUF tmds_c (.I(tmds_clk_ser), .O(tmds_clk_p), .OB(tmds_clk_n));

endmodule

`default_nettype wire
