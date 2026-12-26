// The menu on the Tang Nano 20K (GW2AR-LV18QN88C8/I7), in the FPGA's SPI flash
// at 0. All it does is show characters and pass on keys: the menu itself is in
// the BL616's firmware (firmware/src/menu.c), which also reads the SD card,
// straight through here as with cores/sdbridge.
//
// Clocks: the picture's as in cores/pcxt/rtl/top.sv; 48 MHz for the USB host.
//
// Buttons: S1 moves down, S2 is Enter, for want of a keyboard.
//
// LEDs (on = true): 0 the SD card is being read, 4 a USB device is there.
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

    // USB: D- and D+ of two ports, with the host's pull-downs
    inout  wire        usb_dm,
    inout  wire        usb_dp,
    inout  wire        usb2_dm,
    inout  wire        usb2_dp,

    // HDMI
    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire  [2:0] tmds_data_p,
    output wire  [2:0] tmds_data_n
);
    assign sd_clk  = spi_sclk;
    assign sd_cs_n = spi_csn;
    assign sd_mosi = spi_dir ? 1'b1 : spi_dat;
    assign spi_dat = spi_dir ? sd_miso : 1'bz;
    assign sd_dat1 = 1'b1;
    assign sd_dat2 = 1'b1;

    // ---------------------------------------------------------------------
    // Clocks and reset

    wire clk_tmds, clk, clk_usb, lock_video, lock_usb;

    pll_video pll_video_inst (.clkout(clk_tmds), .lock(lock_video), .clkin(ext_clk));
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) clk_div (
        .HCLKIN(clk_tmds), .RESETN(1'b1), .CALIB(1'b0), .CLKOUT(clk)
    );
    pll_usb48 pll_usb_inst (.clkout(clk_usb), .lock(lock_usb), .clkin(ext_clk));

    // Reset for a few milliseconds after power-up
    logic [16:0] rst_cnt = 0;
    logic        rst = 1;
    wire         hard_reset = !lock_video;
    always_ff @(posedge clk or posedge hard_reset)
        if (hard_reset) begin
            rst_cnt <= 0;
            rst <= 1;
        end else if (!rst_cnt[16])
            rst_cnt <= rst_cnt + 1'b1;
        else
            rst <= 0;

    // ---------------------------------------------------------------------
    // USB host: two ports, a keyboard or a gamepad on each

    wire  [3:0] typ;
    wire        rpt_valid, rpt_port;
    wire [55:0] rpt;
    usb8_host usb (
        .clk48(clk_usb), .rst(rst || !lock_usb),
        .usb_dm(usb_dm), .usb_dp(usb_dp), .usb2_dm(usb2_dm), .usb2_dp(usb2_dp),
        .clk(clk), .typ(typ), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt)
    );

    // ---------------------------------------------------------------------
    // The link and the screen

    wire        rx_valid, blank, hs, vs;
    wire  [7:0] rx;
    wire [23:0] rgb;
    link link (
        .clk(clk), .rst(rst), .rxd(rxd), .txd(txd), .rx_valid(rx_valid), .rx(rx),
        .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt[47:0]), .typ(typ), .btn(btn)
    );
    term term (
        .clk(clk), .rst(rst), .rx_valid(rx_valid), .rx(rx),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs)
    );

    // Silence, 48 kHz: the same kind of signal as the cores'
    logic [9:0] aud_t = 0;
    wire        aud_valid = aud_t == 10'd524;
    always_ff @(posedge clk)
        aud_t <= aud_valid ? 10'd0 : aud_t + 1'b1;

    wire [9:0] tmds [2:0];
    hdmi_out hdmi (
        .clk(clk), .rst(rst), .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .pol(2'b11),
        .aud_valid(aud_valid), .aud_l(16'd0), .aud_r(16'd0), .tmds(tmds)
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

    assign led = ~{1'b0, typ != 0, 3'b000, !spi_csn};
endmodule

`default_nettype wire
