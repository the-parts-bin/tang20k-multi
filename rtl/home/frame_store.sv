// The picture of a home computer as 640 x 480 at 60 Hz, whatever its own rate is
// (mostly 50 Hz): 320 x 240 dots of 16 colours, each shown twice in both directions; or,
// with TRIPLE, 216 x 240, each three wide (213 of them can be seen).
// Three frames are in the SDRAM: the machine writes one, the output shows the last
// that is complete, so nothing tears.
//
// The machine gives a dot with ce (de: one of those in a line; line and frame: a
// clock each before a line's or a frame's first). The SDRAM is sdram_ctl's port b, for
// 40 or 27 words of 32 bits a line, 12 KB apart by frame from BASE on.
`default_nettype none

module frame_store #(
    parameter logic [22:0] BASE = 23'h7c0000,   // a multiple of 64 KB
    parameter bit TRIPLE = 0
) (
    input  wire         clk,            // the machine's and the SDRAM's
    input  wire         rst,
    input  wire         frame,
    input  wire         line,
    input  wire         ce,
    input  wire         de,
    input  wire   [3:0] dot,

    output logic        b_req,
    output logic        b_wr,
    output logic [22:2] b_a,
    output wire  [31:0] b_d,
    input  wire  [31:0] b_q,
    input  wire         b_done,

    input  wire         px,             // 25.2 MHz
    input  wire         px_rst,
    output logic  [3:0] q,              // the dot, with these:
    output logic        blank,
    output logic        hs,             // positive pulses
    output logic        vs
);
    localparam int W = TRIPLE ? 27 : 40;
    // A frame's words: line * W + word, below 9600. {frame 0-2, 14 bits}
    // ---------------------------------------------------------------------
    // The machine's side

    logic [31:0] sh, full;
    logic  [2:0] n;
    logic  [5:0] col;
    logic  [7:0] row;                   // 255: before the first
    logic [13:0] base, w_at;
    logic        w_due;                 // full has to go to w_at
    logic  [1:0] writing, done, showing;
    logic        w_take;
    assign b_d = full;

    // Which one of three is neither
    function automatic logic [1:0] other(input logic [1:0] a, input logic [1:0] b);
        other = a != 2'd0 && b != 2'd0 ? 2'd0 : a != 2'd1 && b != 2'd1 ? 2'd1 : 2'd2;
    endfunction

    logic  [2:0] top_s, get_s;          // from the output: a frame begins, a line is wanted
    logic        top_t = 0, get_t = 0;
    wire         top = top_s[2] != top_s[1];

    always_ff @(posedge clk) begin
        top_s <= {top_s[1:0], top_t};
        if (w_take)
            w_due <= 0;
        if (line) begin
            n <= 0;
            col <= 0;
            row <= row == 8'd240 ? row : row + 1'b1;
            base <= row == 8'hff ? 14'd0 : base + 14'(W);
        end
        if (ce && de && row < 8'd240 && col < 6'(W)) begin
            sh <= {dot, sh[31:4]};
            n <= n + 1'b1;
            if (n == 3'd7) begin
                full <= {dot, sh[31:4]};
                w_at <= base + 14'(col);
                w_due <= 1;
                col <= col + 1'b1;
            end
        end
        if (frame) begin
            row <= 8'hff;
            done <= writing;
            writing <= other(writing, top ? done : showing);
        end
        if (top)
            showing <= done;
        if (rst) begin
            row <= 8'd240;
            n <= 0;
            w_due <= 0;
            writing <= 0;
            done <= 1;
            showing <= 1;
        end
    end

    // ---------------------------------------------------------------------
    // Port b: the machine's words first, then the line that the output wants next

    logic [31:0] lines [0:127];         // two lines of 40 words
    logic        r_on, r_half, r_cap;
    logic  [5:0] r_n;
    logic [13:0] r_at;
    logic  [7:0] want;                  // the line (steady when get_t changes)
    always_ff @(posedge clk) begin
        get_s <= {get_s[1:0], get_t};
        w_take <= 0;
        r_cap <= 0;
        if (get_s[2] != get_s[1]) begin
            r_on <= 1;
            r_n <= 0;
            r_half <= want[0];
            r_at <= 14'(want) * 14'(W);
        end
        if (b_req && b_done) begin
            b_req <= 0;
            if (b_wr)
                ;
            else begin
                r_n <= r_n + 1'b1;
                r_at <= r_at + 1'b1;
                if (r_n == 6'(W - 1))
                    r_on <= 0;
            end
        end else if (!b_req && !w_take) begin
            if (w_due) begin
                b_req <= 1;
                b_wr <= 1;
                b_a <= BASE[22:2] + {5'd0, writing, w_at};
                w_take <= 1;
            end else if (r_on) begin
                b_req <= 1;
                b_wr <= 0;
                b_a <= BASE[22:2] + {5'd0, showing, r_at};
            end
        end
        if (b_req && b_done && !b_wr)
            lines[{r_half, r_n}] <= b_q;
        if (rst) begin
            b_req <= 0;
            r_on <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The output: 800 x 525. A line is asked for while the one before it is
    // shown for the first time.

    logic  [9:0] h, v;
    always_ff @(posedge px) begin
        h <= h + 1'b1;
        if (h == 10'd799) begin
            h <= 0;
            v <= v == 10'd524 ? 10'd0 : v + 1'b1;
        end
        if (h == 10'd790 && v == 10'd519)
            top_t <= !top_t;
        if (h == 10'd90 && !v[0] && (v == 10'd522 || v < 10'd477))
            want <= v == 10'd522 ? 8'd0 : 8'(v[9:1] + 1'b1);
        if (h == 10'd100 && !v[0] && (v == 10'd522 || v < 10'd477))
            get_t <= !get_t;
        if (px_rst) begin
            h <= 0;
            v <= 10'd480;
        end
    end

    // Two clocks from h to the dot
    logic [31:0] word;
    logic  [2:0] sel;
    logic  [1:0] de_d, hs_d, vs_d;
    logic  [1:0] third;
    logic  [8:0] triple;                // h / 3
    wire   [8:0] at = TRIPLE ? triple : h[9:1];
    always_ff @(posedge px) begin
        third <= third == 2'd2 ? 2'd0 : third + 1'b1;
        if (third == 2'd2)
            triple <= triple + 1'b1;
        if (h == 10'd799) begin
            third <= 0;
            triple <= 0;
        end
        word <= lines[{v[1], at[8:3]}];
        sel <= at[2:0];
        q <= word[{sel, 2'b00} +: 4];
        de_d <= {de_d[0], h < 10'd640 && v < 10'd480};
        hs_d <= {hs_d[0], h >= 10'd656 && h < 10'd752};
        vs_d <= {vs_d[0], v == 10'd490 || v == 10'd491};
        if (px_rst) begin
            de_d <= 0;
            hs_d <= 0;
            vs_d <= 0;
        end
    end
    assign blank = !de_d[1];
    assign hs = hs_d[1];
    assign vs = vs_d[1];
endmodule

`default_nettype wire
