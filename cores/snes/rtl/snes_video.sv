// The SNES's picture as 640 x 480 for the HDMI output, without a frame buffer:
// the output's frames follow the SNES's, as with the NES (cores/nes/rtl/
// nes_video.sv, which has the arithmetic: the line takes 1364 clocks of
// 21.6 MHz here, too). Its 256 dots become 640, each two of them five pixels,
// and each line two; 224 lines leave 16 above and below, 239 none.
//
// Lines count as the SNES does: 1 is the picture's first. The eight-line ring
// takes two block RAMs.
`default_nettype none

module snes_video #(
    parameter logic [8:0] SYNC_LINE = 9'd240
) (
    input  wire         clk,            // the SNES's
    input  wire         dotclk,         // rises in the middle of a dot
    input  wire         hde,
    input  wire         vde,
    input  wire   [7:0] x,
    input  wire  [14:0] rgb5,           // B, G, R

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
    // The SNES's side

    logic [14:0] lines [0:2047];
    logic  [8:0] line;
    logic        dot_r, hde_r, vde_r;
    logic        we;
    logic [10:0] wa;
    logic [14:0] wd;
    logic        tog = 0;
    logic        tall;                  // 239 lines
    always_ff @(posedge clk) begin
        dot_r <= dotclk;
        hde_r <= hde;
        vde_r <= vde;
        we <= dotclk && !dot_r && hde && vde;
        wa <= {line[2:0], x};
        wd <= rgb5;
        if (we)
            lines[wa] <= wd;
        if (!hde && hde_r) begin
            line <= line + 1'b1;
            if (line == SYNC_LINE - 1'b1)
                tog <= !tog;
        end
        if (vde && !vde_r)
            line <= 9'd1;
        if (!vde && vde_r)
            tall <= line >= 9'd230;
    end

    // ---------------------------------------------------------------------
    // The output's timing. y counts from the picture's first line; after the
    // picture the front porch lasts until the SNES is ready.

    localparam int FRONT = 480, SYNC = 512, FRONT_MAX = 10;
    localparam int LAST = SYNC + 34;    // sync 2, back porch 33

    logic  [9:0] h;
    logic  [9:0] y;
    logic  [2:0] tog_s;
    logic        due;
    always_ff @(posedge px) begin
        tog_s <= {tog_s[1:0], tog};
        h <= h + 1'b1;
        if (h == 10'd799) begin
            h <= 0;
            y <= y + 1'b1;
            if (due) begin
                due <= 0;
                y <= 10'(SYNC);
            end else if (y == 10'(FRONT + FRONT_MAX - 1))
                y <= 10'(SYNC);
            else if (y == 10'(LAST))
                y <= 0;
        end
        if (tog_s[2] != tog_s[1])
            due <= 1;
        if (px_rst) begin
            h <= 0;
            y <= 0;
            due <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The dots: two for five pixels, looked up one after the other. The
    // output's line 16 is the SNES's 1.

    logic  [6:0] pair;
    logic  [2:0] ph;
    always_ff @(posedge px)
        if (h >= 10'd799 || px_rst) begin
            pair <= 0;
            ph <= 0;
        end else if (ph == 3'd4) begin
            pair <= pair + 1'b1;
            ph <= 0;
        end else
            ph <= ph + 1'b1;

    wire   [2:0] row = y[3:1] + 3'd1;
    logic [14:0] q;
    logic [23:0] full, a0, a, b;
    always_ff @(posedge px) begin
        q <= lines[{row, pair, ph != 3'd0}];
        full <= {q[4:0], q[4:2], q[9:5], q[9:7], q[14:10], q[14:12]};
        if (ph == 3'd2)
            a0 <= full;
        if (ph == 3'd4) begin
            a <= a0;
            b <= full;
        end
    end

    function automatic logic [7:0] mean(input logic [7:0] u, input logic [7:0] v);
        logic [8:0] s;
        s = {1'b0, u} + {1'b0, v};
        mean = s[8:1];
    endfunction

    logic  [5:0] de_d, hs_d, vs_d;
    assign blank = !de_d[5];
    assign hs = hs_d[5];
    assign vs = vs_d[5];
    logic  [1:0] show_s, tall_s;
    logic        border;
    always_ff @(posedge px) begin
        show_s <= {show_s[0], show};
        tall_s <= {tall_s[0], tall};
        if (h == 10'd0)                 // (the first pixel comes at h = 5)
            border <= y < 10'd16 || (y >= 10'd464 && !tall_s[1]);
        de_d <= {de_d[4:0], h < 10'd640 && y < 10'd480};
        hs_d <= {hs_d[4:0], h >= 10'd656 && h < 10'd752};
        vs_d <= {vs_d[4:0], y == 10'(SYNC) || y == 10'(SYNC + 1)};
        if (!show_s[1])
            rgb <= backdrop;
        else if (border)
            rgb <= 0;
        else if (ph < 3'd2)
            rgb <= a;
        else if (ph > 3'd2)
            rgb <= b;
        else
            rgb <= {mean(a[23:16], b[23:16]), mean(a[15:8], b[15:8]), mean(a[7:0], b[7:0])};
        if (px_rst) begin
            de_d <= 0;
            hs_d <= 0;
            vs_d <= 0;
        end
    end
endmodule

`default_nettype wire
