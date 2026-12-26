// The cassette recorder: plays a .tap from the SDRAM while the motor runs. A pulse is a
// byte's worth of eight of the CPU's cycles, or, for a zero, what the next three bytes say.
`default_nettype none

module tape (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,             // the CPU's cycle
    input  wire         go,             // the key and the motor
    input  wire         old,            // version 0: a zero is just a long one
    input  wire  [22:0] size,           // the file's

    output logic        req,
    output logic [22:0] a,              // from the file's start
    input  wire   [7:0] q,
    input  wire         done,

    output logic        out,
    output wire         over
);
    logic [23:0] t, len;
    logic  [1:0] n;                     // bytes of a long one still to come
    logic        have;                  // len is the next one
    logic  [5:0] low;                   // the line, from each pulse's start on
    assign over = a >= size;
    always_ff @(posedge clk) begin
        if (req && done) begin
            req <= 0;
            a <= a + 1'b1;
            if (n != 0) begin
                len <= {q, len[23:8]};
                n <= n - 1'b1;
                have <= n == 2'd1;
            end else if (q == 0 && !old)
                n <= 2'd3;
            else begin
                len <= q == 0 ? 24'd20000 : {13'd0, q, 3'd0};
                have <= 1;
            end
        end else if (!have && !req && !over)
            req <= 1;
        if (ce && go) begin
            if (t != 0)
                t <= t - 1'b1;
            else if (have) begin
                t <= len < 24'd2 ? 24'd1 : len - 1'b1;
                have <= 0;
            end
            if (t == 0 && have)
                low <= '1;
            else if (low != 0)
                low <= low - 1'b1;
        end
        out <= low == 0;
        if (rst) begin
            t <= 0;
            have <= 0;
            n <= 0;
            req <= 0;
            a <= 23'h14;
            low <= 0;
        end
    end
endmodule

`default_nettype wire
