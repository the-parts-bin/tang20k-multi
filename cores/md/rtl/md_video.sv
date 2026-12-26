// The picture as 640 x 480 for the HDMI output, without a frame buffer: the
// output's frames follow the machine's, as in the Master System's core
// (cores/sms/rtl/sms_video.sv), whose line takes as long.
//
// 224 lines, each twice, with 16 lines of black above and below (or all of 240).
// A line has 320 dots, each two pixels, or 256, each two of them five (A A AB B B, AB their
// mean); every line may be different. Interlaced, the second field is one
// line of the output lower.
//
// Eight lines wait in block RAM. The machine takes 63.33 us for a line, two lines of 800
// pixels at 25.2 MHz take 63.49 us, so the output falls back 0.6 lines in a frame,
// starting about 2.5 behind. Each frame's vertical sync starts at the end of the output
// line in which the machine reaches line SYNC_LINE, counted from the picture's first
// (eight above the usual 224): 522 or 523 lines a frame, 60.3 frames a second.
// While the machine stands still: 525.
`default_nettype none

module md_video #(
    parameter logic [8:0] SYNC_LINE = 9'd247
) (
    input  wire         clk,            // the machine's
    input  wire         ce_pix,         // a dot
    input  wire         hbl,            // beside the picture
    input  wire         vbl,            // changes some dots before a line ends
    input  wire   [1:0] res,            // {240 lines, 320 dots}
    input  wire         field,
    input  wire  [11:0] color,          // RGB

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
    // The machine's side

    logic [11:0] dots [0:4095] /* synthesis syn_ramstyle="block_ram" */;
    logic  [7:0] wide = '1;             // which of the lines have 320
    logic  [8:0] line = 0;              // from the picture's first
    logic  [8:0] x = 0;
    logic        hbl_r = 1, vbl_r = 1, tall = 0, lower = 0, tog = 0;
    logic        we = 0;
    logic [11:0] wa, wd;
    wire         begins = hbl_r && !hbl;
    wire   [8:0] first = res[1] ? 9'd0 : 9'd8;
    wire   [8:0] now = !begins ? line : vbl_r && !vbl ? first : line + 1'b1;
    always_ff @(posedge clk) begin
        we <= 0;
        if (ce_pix) begin
            hbl_r <= hbl;
            x <= hbl ? 9'd0 : x + 1'b1;
            we <= !hbl;
            wa <= {now[2:0], x};
            wd <= color;
            line <= now;
            if (begins) begin
                vbl_r <= vbl;
                wide[now[2:0]] <= res[0];
                if (vbl_r && !vbl) begin
                    tall <= res[1];
                    lower <= field;
                end
                if (now == SYNC_LINE)
                    tog <= !tog;
            end
        end
        if (we)
            dots[wa] <= wd;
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
    // The dots, on their way for six clocks

    function automatic logic [23:0] full(input logic [11:0] c);
        full = {c[11:8], c[11:8], c[7:4], c[7:4], c[3:0], c[3:0]};
    endfunction
    function automatic logic [7:0] mean(input logic [7:0] m, input logic [7:0] n);
        logic [8:0] s;
        s = {1'b0, m} + {1'b0, n};
        mean = s[8:1];
    endfunction

    logic  [2:0] row;                   // of the eight, for this line of the output
    logic        w320, in;
    logic [11:0] ra, q;
    logic [11:0] c1, c2, c3, c4;
    logic [23:0] a, b, a0, narrow;
    logic  [6:0] pair;
    logic  [2:0] ph;
    logic  [5:0] de_d, hs_d, vs_d;
    wire   [9:0] v_line = v - {9'd0, lower};
    always_ff @(posedge px) begin
        q <= dots[ra];
        if (h == 10'd790) begin         // (v is the line before)
            row <= 3'((v == 10'(LAST) ? 10'd0 : v + 1'b1 - {9'd0, lower}) >> 1);
            in <= tall || (v >= 10'd15 && v < 10'd463);
        end
        if (h == 10'd795)
            w320 <= wide[row];
        // 256 dots: five pixels for two
        if (h >= 10'd799) begin
            pair <= 0;
            ph <= 0;
        end else if (ph == 3'd4) begin
            pair <= pair + 1'b1;
            ph <= 0;
        end else
            ph <= ph + 1'b1;
        if (ph == 3'd2)
            a0 <= full(c1);
        if (ph == 3'd4) begin
            a <= a0;
            b <= full(c1);
        end
        // 320: two for each
        c1 <= q;
        c2 <= c1;
        c3 <= c2;
        c4 <= c3;
    end
    assign ra = w320 ? {row, h[9:1]} : {row, 1'b0, pair, ph != 3'd0};
    assign narrow = ph < 3'd2 ? a : ph > 3'd2 ? b
                  : {mean(a[23:16], b[23:16]), mean(a[15:8], b[15:8]), mean(a[7:0], b[7:0])};

    assign blank = !de_d[5];
    assign hs = hs_d[5];
    assign vs = vs_d[5];
    logic  [1:0] show_s;
    always_ff @(posedge px) begin
        show_s <= {show_s[0], show};
        de_d <= {de_d[4:0], h < 10'd640 && v < 10'd480};
        hs_d <= {hs_d[4:0], h >= 10'd656 && h < 10'd752};
        vs_d <= {vs_d[4:0], v == 10'(SYNC) || v == 10'(SYNC + 1)};
        rgb <= !show_s[1] ? backdrop : !in ? 24'd0 : w320 ? full(c4) : narrow;
        if (px_rst) begin
            de_d <= 0;
            hs_d <= 0;
            vs_d <= 0;
        end
    end
endmodule

`default_nettype wire
