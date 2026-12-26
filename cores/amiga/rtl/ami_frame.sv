// The Amiga's picture as 640 x 480 at 60 Hz, whatever its own rate is: 256 lines of 640 dots
// (two for each of the 320), each dot with its colour, 12 bits. Either all 256 lines are shown,
// seven of eight twice and one once, or the middle 240 of them, each twice. Three frames are in
// the SDRAM: the machine writes one, the output shows the last that is complete.
//
// Eight dots are three words of 32 bits, the unit that ami_mem moves; a line is 80 of those, in
// a row of the SDRAM: {frame, 0, line}.
`default_nettype none

module ami_frame #(
    parameter int X = 412,              // the first dot, in clocks after hs_n falls
    parameter int Y = 40                // so many lines after vs_n falls the first begins
) (
    input  wire         clk,            // the chipset's, 28 MHz: two for a dot
    input  wire         clk2,           // the SDRAM's
    input  wire         rst,            // (on clk2)
    input  wire         hs_n, vs_n,
    input  wire  [11:0] dot,
    input  wire         crop,           // 240 lines

    output wire         w_req,
    output wire  [18:0] w_at,
    output wire  [95:0] w_d,
    input  wire         w_take,
    output wire         r_req,
    output wire  [18:0] r_at,
    input  wire         r_take,
    input  wire         r_valid,
    input  wire  [31:0] r_q,

    input  wire         px,             // 25.2 MHz
    input  wire         px_rst,
    output logic [11:0] q,
    output logic        blank,
    output logic        hs, vs          // positive pulses
);
    // ---------------------------------------------------------------------
    // The machine's side

    logic        hs_r, vs_r;
    logic [11:0] x;
    logic  [8:0] y;
    logic        in_y;
    logic [10:0] left;                  // clocks to come in this line
    logic  [7:0] row;
    logic [83:0] sh;                    // seven dots
    logic [95:0] eight;
    logic  [7:0] col, eight_col;
    logic  [7:0] eight_row;
    logic        eight_t = 0, frame_t = 0;      // eight more dots; a frame is over
    always_ff @(posedge clk) begin
        hs_r <= hs_n;
        vs_r <= vs_n;
        x <= x + (x != '1);
        if (!hs_n && hs_r) begin
            x <= 0;
            y <= y + (y != '1);
            if (y == 9'(Y)) begin
                in_y <= 1;
                row <= 0;
            end else if (in_y) begin
                row <= row + 1'b1;
                if (row == 8'd255)
                    in_y <= 0;
            end
        end
        if (x == 12'(X) && in_y) begin
            left <= 11'd1280;
            col <= 0;
        end else if (left != 0)
            left <= left - 1'b1;
        if (left != 0 && !left[0]) begin
            sh <= {sh[71:0], dot};
            if (left[3:1] == 3'd1) begin
                eight <= {sh, dot};
                eight_col <= col;
                eight_row <= row;
                eight_t <= !eight_t;
                col <= col + 8'd3;
            end
        end
        if (!vs_n && vs_r) begin
            y <= 0;
            in_y <= 0;
            left <= 0;
            frame_t <= !frame_t;
        end
    end

    // ---------------------------------------------------------------------
    // On the SDRAM's clock

    logic        tog = 0, tog_r = 0, both = 0;  // an edge of clk's, too
    always_ff @(posedge clk)
        tog <= !tog;
    logic        eight_s, eight_done, frame_s, frame_r;
    logic  [2:0] top_s, get_s;
    logic        top_t = 0, get_t = 0;  // from the output: a frame begins, a line is wanted
    logic  [1:0] writing, done, showing;
    logic  [7:0] want;
    logic        r_on, r_half;
    logic  [6:0] r_n;                   // of the 80, asked for
    logic  [7:0] r_col, r_row, r_put;
    wire         top = top_s[2] != top_s[1];

    function automatic logic [1:0] other(input logic [1:0] a, input logic [1:0] b);
        other = a != 2'd0 && b != 2'd0 ? 2'd0 : a != 2'd1 && b != 2'd1 ? 2'd1 : 2'd2;
    endfunction
    assign w_req = eight_s != eight_done;
    assign w_at = {writing, 1'b0, eight_row, eight_col};
    assign w_d = eight;
    assign r_req = r_on;
    assign r_at = {showing, 1'b0, r_row, r_col};
    always_ff @(posedge clk2) begin
        tog_r <= tog;
        both <= tog != tog_r;
        if (both) begin
            eight_s <= eight_t;
            frame_s <= frame_t;
        end
        frame_r <= frame_s;
        top_s <= {top_s[1:0], top_t};
        get_s <= {get_s[1:0], get_t};
        if (w_take)
            eight_done <= eight_s;
        if (frame_r != frame_s) begin   // (long after its last dot)
            done <= writing;
            writing <= other(writing, top ? done : showing);
        end
        if (top)
            showing <= done;
        if (get_s[2] != get_s[1]) begin
            r_on <= 1;
            r_n <= 0;
            r_col <= 0;
            r_put <= 0;
            r_row <= want;
            r_half <= want[0];
        end else if (r_take) begin
            r_n <= r_n + 1'b1;
            r_col <= r_col + 8'd3;
            if (r_n == 7'd79)
                r_on <= 0;
        end
        if (r_valid)
            r_put <= r_put + 1'b1;
        if (rst) begin
            eight_done <= eight_s;
            r_on <= 0;
            writing <= 0;
            done <= 1;
            showing <= 1;
        end
    end

    // Two lines for the output
    logic [31:0] lines [0:511];
    always_ff @(posedge clk2)
        if (r_valid)
            lines[{r_half, r_put}] <= r_q;

    // ---------------------------------------------------------------------
    // The output: 800 x 525. While a line is shown the next one's row is fetched, if it is
    // another; of the first one before the frame begins.

    logic  [9:0] h, v;
    logic  [7:0] now, next;             // rows
    logic  [3:0] part;                  // fifteenths of a row
    logic        crop_s, crop_f, turn;
    always_ff @(posedge px) begin
        crop_s <= crop;
        h <= h + 1'b1;
        if (h == 10'd799) begin
            h <= 0;
            v <= v == 10'd524 ? 10'd0 : v + 1'b1;
            now <= next;
        end
        if (h == 10'd10 && v == 10'd520) begin
            top_t <= !top_t;
            crop_f <= crop_s;
        end
        turn <= 0;
        if (h == 10'd20) begin
            if (v == 10'd523) begin
                next <= crop_f ? 8'd8 : 8'd0;
                part <= 0;
                turn <= 1;
            end else if (v < 10'd479) begin
                if (part >= (crop_f ? 4'd1 : 4'd7)) begin
                    part <= part - (crop_f ? 4'd1 : 4'd7);
                    next <= now + 1'b1;
                    turn <= 1;
                end else
                    part <= part + (crop_f ? 4'd1 : 4'd8);
            end
        end
        if (turn) begin
            want <= next;
            get_t <= !get_t;
        end
        if (px_rst) begin
            h <= 0;
            v <= 10'd480;
        end
    end

    // Eight dots at a time: their three words at h = 8n, + 1, + 2, the first dot at 8n + 6
    logic  [8:0] at;
    logic  [7:0] at_n;
    logic [31:0] word, w0, w1;
    logic [95:0] out;
    always_ff @(posedge px) begin
        if (h == 10'd799)
            at_n <= 0;
        else if (h[2:0] < 3'd3)
            at_n <= at_n + 1'b1;
        at <= {now[0], at_n};
        word <= lines[at];
        if (h[2:0] == 3'd2) w0 <= word;
        if (h[2:0] == 3'd3) w1 <= word;
        out <= h[2:0] == 3'd4 ? {w0, w1, word} : {out[83:0], 12'd0};
        q <= out[95:84];
        blank <= !(h >= 10'd5 && h < 10'd645 && v < 10'd480);
        hs <= h >= 10'd661 && h < 10'd757;
        vs <= v == 10'd490 || v == 10'd491;
        if (px_rst) begin
            blank <= 1;
            hs <= 0;
            vs <= 0;
        end
    end
endmodule

`default_nettype wire
