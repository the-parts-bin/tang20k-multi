// The ST's picture as 640 x 480 at 60 Hz, whatever its own rate is: 240 lines (the 200 and
// 20 above and below them), each shown twice, of 640 dots, each with its colour, 12 bits,
// so that programs may change the palette as often as they like. A dot of the 320 is two of
// ours. Three frames are in the SDRAM: the shifter writes one, the output shows the last that
// is complete.
//
// st_mem moves eight words of 32 bits at a time, two dots each: 40 times that for a line, 10
// KB apart, 512 KB apart by frame.
`default_nettype none

module st_frame #(
    parameter int X50 = 527, X60 = 511, // the first dot, in clocks after hs_n falls
    parameter int Y50 = 45, Y60 = 16    // so many lines after vs_n falls the first begins
) (
    input  wire         clk,            // the chipset's, 32 MHz: two for a dot
    input  wire         clk2,           // the SDRAM's
    input  wire         rst,            // (on clk2)
    input  wire         hs_n, vs_n,
    input  wire  [11:0] dot,

    output logic        f_req,
    output logic        f_wr,
    output logic [20:5] f_a,
    input  wire         f_take,
    input  wire   [2:0] f_n,
    output logic [31:0] f_d,
    input  wire         f_valid,
    input  wire  [31:0] f_q,

    input  wire         px,             // 25.2 MHz
    input  wire         px_rst,
    output logic [11:0] q,
    output logic        blank,
    output logic        hs, vs          // positive pulses
);
    // ---------------------------------------------------------------------
    // The shifter's side: a line's words go round in a buffer of 512

    logic [31:0] wbuf [0:511];
    logic        hs_r, vs_r, pal;
    logic [11:0] x;
    logic  [8:0] y;
    logic        in_x, in_y;
    logic [10:0] left;                  // clocks to come in this line
    logic  [8:0] w_at;                  // the next word's place
    logic [11:0] half;
    logic  [7:0] row;
    logic        burst_t = 0, frame_t = 0;  // eight more words; a frame is over
    logic [13:0] burst_a;               // where they go: 40 bursts a line
    logic [13:0] base;
    logic  [5:0] burst_n;
    always_ff @(posedge clk) begin
        hs_r <= hs_n;
        vs_r <= vs_n;
        x <= x + 1'b1;
        if (!hs_n && hs_r) begin
            x <= 0;
            pal <= x >= 12'd2040;
            y <= y + (y != '1);
            burst_n <= 0;
            if (y == 9'(pal ? Y50 : Y60)) begin
                in_y <= 1;
                row <= 0;
                base <= 0;
            end else if (in_y) begin
                row <= row + 1'b1;
                if (row == 8'd239)
                    in_y <= 0;
                base <= base + 14'd40;
            end
        end
        if (x == 12'(pal ? X50 : X60) && in_y)
            left <= 11'd1280;
        else if (left != 0)
            left <= left - 1'b1;
        if (left != 0 && !left[0]) begin
            half <= dot;
            if (left[1]) begin
                w_at <= w_at + 1'b1;
                if (w_at[2:0] == 3'd7) begin
                    burst_t <= !burst_t;
                    burst_a <= base + 14'(burst_n);
                    burst_n <= burst_n + 1'b1;
                end
            end
        end
        if (!vs_n && vs_r) begin
            y <= 0;
            in_y <= 0;
            left <= 0;
            w_at <= 0;
            frame_t <= !frame_t;
        end
    end
    // (the first dot of a pair at left = 4n, the second two clocks later)
    always_ff @(posedge clk)
        if (left != 0 && left[1:0] == 2'd2)
            wbuf[w_at] <= {4'd0, dot, 4'd0, half};

    // ---------------------------------------------------------------------
    // On the SDRAM's clock

    logic  [2:0] burst_s, frame_s, top_s, get_s;
    logic        top_t = 0, get_t = 0;  // from the output: a frame begins, a line is wanted
    logic  [1:0] writing, done, showing;
    logic  [5:0] w_burst;               // of the buffer's 64, the next to go
    logic [13:0] w_a [0:3];
    logic  [1:0] w_i, w_o;
    logic        r_on, r_half;
    logic  [5:0] r_n;                   // bursts asked for
    logic  [8:0] r_put;                 // words that came
    logic [13:0] r_at;
    logic  [7:0] want;
    wire         burst = burst_s[2] != burst_s[1], top = top_s[2] != top_s[1];

    function automatic logic [1:0] other(input logic [1:0] a, input logic [1:0] b);
        other = a != 2'd0 && b != 2'd0 ? 2'd0 : a != 2'd1 && b != 2'd1 ? 2'd1 : 2'd2;
    endfunction
    always_ff @(posedge clk2)
        f_d <= wbuf[{w_burst, f_n}];

    logic  [3:0] w_hold;                // until its words are gone
    always_ff @(posedge clk2) begin
        burst_s <= {burst_s[1:0], burst_t};
        frame_s <= {frame_s[1:0], frame_t};
        top_s <= {top_s[1:0], top_t};
        get_s <= {get_s[1:0], get_t};
        if (burst) begin
            w_a[w_i] <= burst_a;
            w_i <= w_i + 1'b1;
        end
        if (frame_s[2] != frame_s[1]) begin
            done <= writing;
            writing <= other(writing, top ? done : showing);
        end
        if (top)
            showing <= done;
        if (get_s[2] != get_s[1]) begin
            r_on <= 1;
            r_n <= 0;
            r_at <= 14'(want) * 14'd40;
            r_half <= want[0];
            r_put <= 0;
        end

        if (w_hold != 0) begin
            w_hold <= w_hold - 1'b1;
            if (w_hold == 4'd1) begin
                w_burst <= w_burst + 1'b1;
                w_o <= w_o + 1'b1;
            end
        end
        if (f_req) begin
            if (f_take) begin
                f_req <= 0;
                if (f_wr)
                    w_hold <= 4'd12;    // f_n is 7 for the last time ten clocks after it
                else begin
                    r_n <= r_n + 1'b1;
                    r_at <= r_at + 1'b1;
                    if (r_n == 6'd39)
                        r_on <= 0;
                end
            end
        end else if (w_i != w_o && w_hold == 0) begin
            f_req <= 1;
            f_wr <= 1;
            f_a <= {writing, w_a[w_o]};
        end else if (r_on && w_hold == 0) begin
            f_req <= 1;
            f_wr <= 0;
            f_a <= {showing, r_at};
        end
        if (f_valid)
            r_put <= r_put + 1'b1;
        if (frame_s[2] != frame_s[1]) begin     // (long after its last word)
            w_burst <= 0;
            w_i <= 0;
            w_o <= 0;
        end
        if (rst) begin
            f_req <= 0;
            r_on <= 0;
            w_i <= 0;
            w_o <= 0;
            w_hold <= 0;
            w_burst <= 0;
            writing <= 0;
            done <= 1;
            showing <= 1;
        end
    end

    // Two lines for the output
    logic [31:0] lines [0:1023];
    always_ff @(posedge clk2)
        if (f_valid)
            lines[{r_half, r_put}] <= f_q;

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
    logic        sel;
    logic  [1:0] de_d, hs_d, vs_d;
    always_ff @(posedge px) begin
        word <= lines[{v[1], h[9:1]}];
        sel <= h[0];
        q <= sel ? word[27:16] : word[11:0];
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
