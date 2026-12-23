// The SD card writer's bitstream (tools/sdwrite): sd_writer on the 27 MHz
// oscillator, with the board's USB serial port and SD card slot. Loaded
// into the FPGA only (sdwrite.py does it), so the PC comes back from the
// flash at the next power-on.
//
// LEDs (active low), from the first: a heartbeat; the card is initialised;
// a command is being carried out; a write failed. Button S1 resets.
`default_nettype none

module sdwrite_top (
    input  wire        ext_clk,
    input  wire        reset,
    input  wire        rxd,
    output wire        txd,
    output wire  [5:0] led,
    output wire        sd_clk,
    output wire        sd_cs_n,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        sd_dat1,
    output wire        sd_dat2
);
    logic [15:0] rst_cnt = 0;
    logic        rst = 1;
    always_ff @(posedge ext_clk or posedge reset)
        if (reset) begin
            rst_cnt <= 0;
            rst <= 1;
        end else if (!rst_cnt[15])
            rst_cnt <= rst_cnt + 1'b1;
        else
            rst <= 0;

    wire card_ok, busy, failed;
    sd_writer #(.CLK_HZ(27_000_000)) w (
        .clk(ext_clk), .rst(rst),
        .rx(rxd), .tx(txd), .rate(),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .card_ok(card_ok), .busy(busy), .failed(failed)
    );
    assign sd_dat1 = 1'b1;
    assign sd_dat2 = 1'b1;

    logic [24:0] beat = 0;
    always_ff @(posedge ext_clk)
        beat <= beat + 1'b1;
    assign led = ~{2'b00, failed, busy, card_ok, beat[24]};
endmodule

`default_nettype wire
