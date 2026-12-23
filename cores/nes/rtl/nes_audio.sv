// The NES's sound for the HDMI output: a low pass (about 13 kHz) so that
// little folds back at 48 kHz, a high pass (about 26 Hz) for the offset, then a
// sample whenever the output's clock asks.
`default_nettype none

module nes_audio (
    input  wire         clk,            // 21.6 MHz
    input  wire         rst,
    input  wire  [15:0] sample,         // unsigned

    input  wire         px,             // 25.2 MHz
    output logic        valid,          // 48 kHz
    output logic [15:0] out             // signed
);
    logic [23:0] lp;                    // 16.8
    logic [32:0] dc;                    // 16.17
    logic signed [16:0] ac;
    logic [15:0] hold;
    logic        tog = 0;
    logic  [2:0] tog_s;
    always_ff @(posedge clk) begin
        lp <= lp - {8'd0, lp[23:8]} + {8'd0, sample};
        dc <= dc - {17'd0, dc[32:17]} + {17'd0, lp[23:8]};
        ac <= $signed({1'b0, lp[23:8]}) - $signed({1'b0, dc[32:17]});
        tog_s <= {tog_s[1:0], tog};
        if (tog_s[2] != tog_s[1])
            hold <= ac[16:1];
        if (rst) begin
            lp <= 0;
            dc <= 0;
            hold <= 0;
        end
    end

    logic  [9:0] t = 0;
    always_ff @(posedge px) begin
        t <= t == 10'd524 ? 10'd0 : t + 1'b1;
        valid <= t == 10'd524;
        if (t == 10'd524) begin
            out <= hold;                // (asked for a sample ago)
            tog <= !tog;
        end
    end
endmodule

`default_nettype wire
