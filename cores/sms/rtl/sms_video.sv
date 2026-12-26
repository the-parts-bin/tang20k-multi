// The picture as 640 x 480 for the HDMI output, without a frame buffer: the
// output's frames follow the machine's.
//
// Master System: its 256 dots and 240 lines, 24 of them the border above and
// below the usual 192, become 640 x 480, each line twice and each two dots five
// pixels (A A AB B B, AB their mean). Eight lines wait in block RAM. The
// machine (21.6 MHz here) takes 63.33 us for a line, two lines of 800 pixels at
// 25.2 MHz take 63.49 us, so the output falls back 0.6 lines in a frame,
// starting about 2.5 behind.
//
// Game Gear: the 160 x 144 dots of its screen, each 4 x 3 pixels (it wasn't square there
// either), 24 lines of black above and below. The output takes one and a
// half of the machine's line times for a line, so the lines wait in 16K dots of
// block RAM: up to 76 lines at the end.
//
// Each frame's vertical sync starts at the end of the output line in which the
// machine reaches line SYNC_LINE, counted from the picture's first: 522 or 523 lines a
// frame, all of 800 pixels, 60.3 frames a second. While the machine stands
// still: 525.
`default_nettype none

module sms_video #(
    parameter bit GG = 0,
    parameter logic [8:0] SYNC_LINE = GG ? 9'd235 : 9'd247
) (
    input  wire         clk,            // the machine's
    input  wire         ce_pix,         // x is about to change
    input  wire   [8:0] x,              // the dots are 1 to 256
    input  wire   [8:0] y,              // 0 is the first line with 192 of them
    input  wire         tall,           // 224 lines
    input  wire  [11:0] color,          // BGR

    input  wire         px,             // 25.2 MHz
    input  wire         px_rst,
    input  wire         show,           // else the backdrop
    input  wire  [23:0] backdrop,
    output logic [23:0] rgb,
    output wire         blank,
    output wire         hs,             // positive pulses
    output wire         vs
);
    localparam int AW = GG ? 14 : 11;

    // ---------------------------------------------------------------------
    // The machine's side

    logic   [11:0] dots [0:2**AW-1];
    wire     [8:0] first = GG ? (tall ? 9'd40 : 9'd24) : (tall ? 9'd504 : 9'd488);
    logic    [8:0] y_r, line;           // from the picture's first
    logic [AW-1:0] wa;
    logic          tog = 0;
    wire           seen = GG ? line < 9'd144 && x >= 9'd49 && x <= 9'd208
                             : line < 9'd240 && x >= 9'd1 && x <= 9'd256;
    wire     [7:0] dot = 8'(x - 1'b1);
    always_ff @(posedge clk) begin
        if (ce_pix && seen)
            dots[GG ? wa : AW'({line[2:0], dot})] <= color;
        if (ce_pix && seen)
            wa <= wa + 1'b1;
        y_r <= y;
        if (y != y_r) begin
            line <= line + 1'b1;
            if (y == first) begin
                line <= 0;
                wa <= 0;
            end
            if (line + 1'b1 == SYNC_LINE)
                tog <= !tog;
        end
    end

    // ---------------------------------------------------------------------
    // The output's timing. v counts from the picture's first line; after the
    // picture the front porch lasts until the machine is ready.

    localparam int FRONT = 480, SYNC = 512, FRONT_MAX = 10;
    localparam int LAST = SYNC + 34;    // sync 2, back porch 33

    logic  [9:0] h;
    logic  [9:0] v;
    logic  [2:0] tog_s;
    logic        due;
    always_ff @(posedge px) begin
        tog_s <= {tog_s[1:0], tog};
        h <= h + 1'b1;
        if (h == 10'd799) begin
            h <= 0;
            v <= v + 1'b1;
            if (due) begin
                due <= 0;
                v <= 10'(SYNC);
            end else if (v == 10'(FRONT + FRONT_MAX - 1))
                v <= 10'(SYNC);
            else if (v == 10'(LAST))
                v <= 0;
        end
        if (tog_s[2] != tog_s[1])
            due <= 1;
        if (px_rst) begin
            h <= 0;
            v <= 0;
            due <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The dots, on their way for five clocks

    function automatic logic [23:0] full(input logic [11:0] c);
        full = {c[3:0], c[3:0], c[7:4], c[7:4], c[11:8], c[11:8]};
    endfunction
    function automatic logic [7:0] mean(input logic [7:0] m, input logic [7:0] n);
        logic [8:0] s;
        s = {1'b0, m} + {1'b0, n};
        mean = s[8:1];
    endfunction

    logic [AW-1:0] ra;
    logic   [11:0] q;
    logic   [23:0] out;
    logic    [5:0] de_d, hs_d, vs_d, in_d;
    always_ff @(posedge px)
        q <= dots[ra];

    if (GG) begin : lcd
        logic [13:0] row;
        logic  [1:0] third;
        logic [11:0] q2, q3;
        always_ff @(posedge px) begin
            if (h == 10'd799) begin
                if (v == 10'd23 || v == 10'(LAST)) begin
                    row <= 0;
                    third <= 0;
                end else if (third == 2'd2) begin
                    row <= row + 14'd160;
                    third <= 0;
                end else
                    third <= third + 1'b1;
            end
            ra <= row + 14'(h[9:2]);    // 1
            q2 <= q;                    // 3
            q3 <= q2;                   // 4
            out <= in_d[3] ? full(q3) : 24'd0;  // 5
        end
    end else begin : tv
        logic  [6:0] pair;
        logic  [2:0] ph;
        logic [23:0] a0, a, b, c;
        always_ff @(posedge px)
            if (h >= 10'd799 || px_rst) begin
                pair <= 0;
                ph <= 0;
            end else if (ph == 3'd4) begin
                pair <= pair + 1'b1;
                ph <= 0;
            end else
                ph <= ph + 1'b1;
        assign ra = {v[3:1], pair, ph != 3'd0};
        always_ff @(posedge px) begin
            c <= full(q);
            if (ph == 3'd2)
                a0 <= c;
            if (ph == 3'd4) begin
                a <= a0;
                b <= c;
            end
        end
        assign out = ph < 3'd2 ? a : ph > 3'd2 ? b
                   : {mean(a[23:16], b[23:16]), mean(a[15:8], b[15:8]), mean(a[7:0], b[7:0])};
    end

    assign blank = !de_d[5];
    assign hs = hs_d[5];
    assign vs = vs_d[5];
    logic  [1:0] show_s;
    always_ff @(posedge px) begin
        show_s <= {show_s[0], show};
        de_d <= {de_d[4:0], h < 10'd640 && v < 10'd480};
        in_d <= {in_d[4:0], v >= 10'd24 && v < 10'd456};
        hs_d <= {hs_d[4:0], h >= 10'd656 && h < 10'd752};
        vs_d <= {vs_d[4:0], v == 10'(SYNC) || v == 10'(SYNC + 1)};
        rgb <= show_s[1] ? out : backdrop;
        if (px_rst) begin
            de_d <= 0;
            hs_d <= 0;
            vs_d <= 0;
        end
    end
endmodule

`default_nettype wire
