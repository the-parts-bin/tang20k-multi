// A console's sound for the HDMI output, 48 kHz: a low pass so that little
// folds back (CLK_HZ / 2^LP / 6.28: 13 kHz at 21.6 MHz with 8), a high pass for
// the offset (a few Hz), then a sample whenever the output's clock asks.
`default_nettype none

module audio48 #(
    parameter int LP = 8
) (
    input  wire                clk,
    input  wire                rst,
    input  wire signed  [15:0] l,
    input  wire signed  [15:0] r,

    input  wire                px,      // 25.2 MHz
    output logic               valid,   // 48 kHz
    output logic        [15:0] out_l,
    output logic        [15:0] out_r
);
    logic               tog = 0;
    logic         [2:0] tog_s;
    logic        [15:0] hold [0:1];
    always_ff @(posedge clk)
        tog_s <= {tog_s[1:0], tog};

    for (genvar c = 0; c < 2; c++) begin : ch
        wire signed      [15:0] in = c == 0 ? l : r;
        logic signed [15+LP:0] lp;      // 16.LP
        logic signed    [33:0] dc;      // 16.18
        wire signed      [15:0] low = lp[15+LP:LP], mean = dc[33:18];
        logic signed     [16:0] ac;
        always_ff @(posedge clk) begin
            lp <= lp - low + in;
            dc <= dc - mean + low;
            ac <= 17'(low) - 17'(mean);
            if (tog_s[2] != tog_s[1])
                hold[c] <= ac[16] != ac[15] ? {ac[16], {15{!ac[16]}}} : ac[15:0];
            if (rst) begin
                lp <= 0;
                dc <= 0;
                hold[c] <= 0;
            end
        end
    end

    logic  [9:0] t = 0;
    always_ff @(posedge px) begin
        t <= t == 10'd524 ? 10'd0 : t + 1'b1;
        valid <= t == 10'd524;
        if (t == 10'd524) begin
            out_l <= hold[0];           // (asked for a sample ago)
            out_r <= hold[1];
            tog <= !tog;
        end
    end
endmodule

`default_nettype wire
