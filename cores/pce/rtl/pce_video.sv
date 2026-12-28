// The picture as 640 x 480 for the HDMI output, without a frame buffer: the output's frames
// follow the machine's, as in the Mega Drive's core (cores/md/rtl/md_video.sv).
//
// 240 lines, each twice. The machine's dots are 2, 3 or 4 of its clocks long, and a line can
// have any number of them; 640 pixels are 1024 clocks, 256 or 512 dots exactly, and a pixel
// with a border between two dots in it gets a part of each. Lines of another width are in
// the middle, or lose as much on both sides.
//
// Four lines wait in block RAM. The machine takes 63.56 us for a line, two lines of 800
// pixels at 25.2 MHz take 63.49 us, so the output gains a quarter of a line in a frame. Its
// vertical sync starts at the end of the output line in which the machine reaches a certain
// line: 526 or 527 lines for the machine's 263, 524 or 525 for 262.
`default_nettype none

module pce_video #(
    parameter logic [8:0] TOP = 9'd20   // the first line that is seen, from the machine's sync
) (
    input  wire         clk,            // the machine's
    input  wire         hs,
    input  wire         vs,
    input  wire         de,             // a dot
    input  wire   [8:0] color,          // {green, red, blue}

    input  wire         px,             // 25.2 MHz
    input  wire         px_rst,
    input  wire         show,           // else the backdrop
    input  wire  [23:0] backdrop,
    output logic [23:0] rgb,
    output wire         blank,
    output wire         hsync,          // positive pulses
    output wire         vsync
);
    // ---------------------------------------------------------------------
    // The machine's side

    logic  [8:0] dots [0:2047] /* synthesis syn_ramstyle="block_ram" */;
    logic  [9:0] count [0:3];           // each line's dots,
    logic [10:0] width [0:3];           // how long they are together, and one of them
    logic  [2:0] size [0:3];
    logic  [8:0] line = 0;              // from the sync
    logic  [1:0] at = 0;                // of the four
    logic  [9:0] x = 0;
    logic [10:0] w = 0;
    logic  [2:0] since = 0, len = 4;
    logic        tog = 0;
    always_ff @(posedge clk) begin
        since <= since == 3'd7 ? 3'd7 : since + 1'b1;
        if (de) begin
            if (!x[9]) begin
                x <= x + 1'b1;
                w <= x == 0 ? 11'd0 : w + {8'd0, since};
            end
            if (x == 10'd1)
                len <= since;
            since <= 3'd1;
        end
        if (hs) begin
            count[at] <= x;
            width[at] <= x == 0 ? 11'd0 : w + {8'd0, len};
            size[at] <= len;
            x <= 0;
            line <= vs ? 9'd0 : line + 1'b1;
            at <= !vs && line == TOP - 9'd1 ? 2'd0 : at + 1'b1;
            if (line == TOP - 9'd17)
                tog <= !tog;
        end
    end
    always_ff @(posedge clk)
        if (de && !x[9])
            dots[{at, x[8:0]}] <= color;

    // ---------------------------------------------------------------------
    // The output's timing, as in md_video.sv

    localparam int FRONT = 480, SYNC = 512, FRONT_MAX = 14;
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
    // The dots. Lengths are in fifths of the machine's clock: a pixel has eight. left is what
    // is left of the dot in a, the one after it is in q.

    logic  [1:0] row;
    logic  [9:0] n;
    logic [10:0] wd;
    logic  [2:0] sz;
    logic  [9:0] ptr;                   // the dot in q
    logic  [8:0] a, q;
    logic signed [13:0] left;
    logic  [4:0] one;                   // a whole dot
    wire signed [12:0] side = 13'sd1024 - $signed({2'b00, wd});   // twice the border
    wire         run = h < 10'd640;     // (what comes out is two clocks later)
    wire         fit = h >= 10'd670 && h < 10'd796;     // skips what is to the left of the picture
    wire         adv = run ? left <= 14'sd8 : fit && left <= 0;
    wire   [9:0] ptr_n = h == 10'd660 ? 10'd0 : adv ? ptr + 1'b1 : ptr;
    logic  [8:0] c1, c2;
    logic  [3:0] part;                  // eighths of c2
    always_ff @(posedge px) begin
        q <= dots[{row, ptr_n[8:0]}];
        ptr <= ptr_n;
        if (h == 10'd650)               // (v is the line before)
            row <= v == 10'(LAST) ? 2'd0 : 2'((v + 1'b1) >> 1);
        if (h == 10'd652) begin
            n <= count[row];
            wd <= width[row];
            sz <= size[row];
        end
        one <= {sz, 2'b00} + {2'b00, sz};
        if (h == 10'd662) begin
            left <= 14'((side * 5) >>> 1);
            a <= 0;
        end else if (adv) begin
            a <= ptr < n ? q : 9'd0;
            left <= left + 14'(one) - (run ? 14'sd8 : 14'sd0);
        end else if (run)
            left <= left - 14'sd8;
        c1 <= a;
        c2 <= ptr < n ? q : 9'd0;
        part <= adv ? 4'(14'sd8 - left) : 4'd0;
        if (ptr >= n && adv)
            left <= 14'sd4000;          // nothing more
    end

    function automatic logic [7:0] mix(input logic [2:0] f, input logic [2:0] g, input logic [3:0] k);
        logic [5:0] s;                  // 0 to 56
        s = 6'(f * (4'd8 - k)) + 6'(g * k);
        mix = 8'((13'(s) * 13'd73) >> 4);
    endfunction
    logic  [2:0] de_d, hs_d, vs_d;
    logic  [1:0] show_s;
    assign blank = !de_d[1];
    assign hsync = hs_d[1];
    assign vsync = vs_d[1];
    always_ff @(posedge px) begin
        show_s <= {show_s[0], show};
        de_d <= {de_d[1:0], h < 10'd640 && v < 10'd480};
        hs_d <= {hs_d[1:0], h >= 10'd656 && h < 10'd752};
        vs_d <= {vs_d[1:0], v == 10'(SYNC) || v == 10'(SYNC + 1)};
        rgb <= !show_s[1] ? backdrop
             : {mix(c1[5:3], c2[5:3], part), mix(c1[8:6], c2[8:6], part), mix(c1[2:0], c2[2:0], part)};
        if (px_rst) begin
            de_d <= 0;
            hs_d <= 0;
            vs_d <= 0;
        end
    end
endmodule

`default_nettype wire
