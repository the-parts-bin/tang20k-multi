// The SNES's sound, about 32000 samples a second, as 48 kHz for the HDMI
// output: on the straight line between two samples, one channel after the other
// on one multiplier.
`default_nettype none

module snes_audio (
    input  wire                clk,     // 21.6 MHz
    input  wire                rst,
    input  wire                ready,   // new samples
    input  wire signed  [15:0] l,
    input  wire signed  [15:0] r,

    input  wire                px,      // 25.2 MHz
    output logic               valid,   // 48 kHz
    output logic        [15:0] out_l,
    output logic        [15:0] out_r
);
    logic signed [15:0] l0, l1, r0, r1;
    logic         [9:0] age;            // clocks since the last pair, 675 on average
    logic         [9:0] at;
    logic               tog = 0;
    logic         [2:0] tog_s;
    logic         [2:0] step;
    logic               fresh;
    logic signed [15:0] from, to;
    logic signed [16:0] diff;
    logic signed [27:0] prod;
    // (675 clocks are 1: 97 / 65536)
    wire  signed [34:0] part = 35'(prod) * 35'sd97;
    wire  signed [18:0] sum = 19'(from) + 19'(part >>> 16);
    wire         [15:0] clip = sum > 19'sd32767 ? 16'h7fff : sum < -19'sd32768 ? 16'h8000 : sum[15:0];
    logic        [15:0] hold_l, hold_r;

    always_ff @(posedge clk) begin
        // (not in the middle of a step: both channels are to come from the same pair)
        fresh <= ready || (fresh && step != 0);
        if (fresh && step == 0) begin
            l0 <= l1;
            l1 <= l;
            r0 <= r1;
            r1 <= r;
            age <= 0;
        end else if (age != 10'd675)
            age <= age + 1'b1;

        tog_s <= {tog_s[1:0], tog};
        if (step != 0)
            step <= step + 1'b1;
        if (tog_s[2] != tog_s[1])
            step <= 3'd1;
        case (step)
        3'd1: begin at <= age; from <= l0; to <= l1; end
        3'd2: diff <= 17'(to) - 17'(from);
        3'd3: prod <= diff * $signed({1'b0, at});
        3'd4: begin hold_l <= clip; from <= r0; to <= r1; end
        3'd5: diff <= 17'(to) - 17'(from);
        3'd6: prod <= diff * $signed({1'b0, at});
        3'd7: hold_r <= clip;
        default: ;
        endcase
        if (rst) begin
            {l0, l1, r0, r1} <= 0;
            {hold_l, hold_r} <= 0;
            age <= 0;
            step <= 0;
            fresh <= 0;
        end
    end

    logic  [9:0] t = 0;
    always_ff @(posedge px) begin
        t <= t == 10'd524 ? 10'd0 : t + 1'b1;
        valid <= t == 10'd524;
        if (t == 10'd524) begin
            out_l <= hold_l;            // (asked for a sample ago)
            out_r <= hold_r;
            tog <= !tog;
        end
    end
endmodule

`default_nettype wire
