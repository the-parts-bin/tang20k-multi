// The picture as 640 x 480 for the HDMI output: the machine's 160 dots as four
// pixels each and 240 of its lines twice. A frame waits in block RAM (as colour
// numbers, 7 bits), since the games make their frames themselves and few agree on
// how many lines those have.
//
// The machine takes 63.33 us for a line, two lines of 800 pixels take 63.49 us. When
// a frame of the machine's has 259 to 267 lines, the output's follow it, 517 to 533 lines
// long, and read each line shortly after it was written: nothing tears. Otherwise
// (50 Hz games: 312 lines) the output has its own 525.
//
// A frame of 290 lines or more is a 50 Hz one, with those consoles' colours.
`default_nettype none

module a2600_video (
    input  wire         clk,            // the machine's dots, 3.6 MHz
    input  wire   [6:0] colu,
    input  wire         hblank,         // a dot behind colu
    input  wire         hsync,
    input  wire         vsync,

    input  wire         px,             // 25.2 MHz
    input  wire         px_rst,
    input  wire         show,           // else the backdrop
    input  wire  [23:0] backdrop,
    output logic [23:0] rgb,
    output wire         blank,
    output wire         hs,             // positive pulses
    output wire         vs
);
    // ---------------------------------------------------------------------
    // The machine's side: lines are counted from the vertical sync's start

    logic  [6:0] dots [0:38399];
    logic  [6:0] c;
    logic        hs_r, vs_r;
    logic  [8:0] line;
    logic  [7:0] row, rows;             // rows: how many the last frame had
    logic        on;                    // in one of the 240
    logic [15:0] base, wa;
    logic  [7:0] x;
    logic        pal = 0, was_pal = 0, lock = 0, tog = 0;
    wire   [8:0] first = pal ? 9'd42 : 9'd18;
    always_ff @(posedge clk) begin
        c <= colu;
        hs_r <= hsync;
        vs_r <= vsync;
        if (on && !hblank && x < 8'd160) begin
            dots[wa] <= c;
            wa <= wa + 1'b1;
            x <= x + 1'b1;
        end
        if (hsync && !hs_r) begin
            x <= 0;
            if (line != 9'd511)
                line <= line + 1'b1;
            if (line + 1'b1 == first) begin
                on <= 1;
                row <= 0;
                base <= 0;
                wa <= 0;
            end else if (on) begin
                on <= row != 8'd239;
                row <= row + 1'b1;
                base <= base + 16'd160;
                wa <= base + 16'd160;
            end
            if (line + 1'b1 == first - 9'd15 && lock)
                tog <= !tog;
        end
        if (vsync && !vs_r) begin
            line <= 0;
            on <= 0;
            rows <= row;
            row <= 0;
            lock <= line >= 9'd259 && line <= 9'd267;
            was_pal <= line >= 9'd290;
            if (was_pal == (line >= 9'd290))
                pal <= was_pal;
        end
    end

    // ---------------------------------------------------------------------
    // The output's timing. v counts from the picture's first line; after the
    // picture the front porch lasts until the machine is ready.

    localparam int FRONT = 480, SYNC = 512;
    localparam int LAST = SYNC + 34;    // sync 2, back porch 33

    logic  [9:0] h;
    logic  [9:0] v;
    logic  [2:0] tog_s;
    logic  [1:0] lock_s, pal_s, show_s;
    logic        due;
    always_ff @(posedge px) begin
        tog_s <= {tog_s[1:0], tog};
        lock_s <= {lock_s[0], lock};
        pal_s <= {pal_s[0], pal};
        show_s <= {show_s[0], show};
        h <= h + 1'b1;
        if (h == 10'd799) begin
            h <= 0;
            v <= v + 1'b1;
            if (v == 10'(LAST))
                v <= 0;
            else if (v >= 10'(FRONT) && v < 10'(SYNC) && (due || v == (lock_s[1] ? 10'(FRONT + 19) : 10'(FRONT + 9))))
                v <= 10'(SYNC);
        end
        // (one that comes while there is still picture to show is late: next time)
        if (tog_s[2] != tog_s[1])
            due <= v >= 10'(FRONT) && v < 10'(SYNC);
        else if (v >= 10'(SYNC))
            due <= 0;
        if (px_rst) begin
            h <= 0;
            v <= 0;
            due <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The dots, on their way for four clocks

    logic [15:0] start, ra;
    logic  [7:0] rows_s;
    logic  [6:0] q;
    logic        there;
    wire  [23:0] full;
    logic  [3:0] de_d, hs_d, vs_d;
    always_ff @(posedge px) begin
        if (h == 10'd799) begin
            if (v == 10'(LAST)) begin
                start <= 0;
                rows_s <= rows;         // (it changes once a frame)
            end else if (v[0])
                start <= start + 16'd160;
        end
        ra <= start + 16'(h[9:2]);
        q <= dots[ra];
        there <= v[9:1] < 9'(rows_s);
    end
    VGAColorTable colours (.clk(px), .lum({1'b0, q[2:0]}), .hue(q[6:3]), .mode({1'b0, pal_s[1]}), .outColor(full));

    assign blank = !de_d[3];
    assign hs = hs_d[3];
    assign vs = vs_d[3];
    always_ff @(posedge px) begin
        de_d <= {de_d[2:0], h < 10'd640 && v < 10'd480};
        hs_d <= {hs_d[2:0], h >= 10'd656 && h < 10'd752};
        vs_d <= {vs_d[2:0], v == 10'(SYNC) || v == 10'(SYNC + 1)};
        rgb <= !show_s[1] ? backdrop : there ? full : 24'd0;
        if (px_rst) begin
            de_d <= 0;
            hs_d <= 0;
            vs_d <= 0;
        end
    end
endmodule

`default_nettype wire
