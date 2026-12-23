// The NES's picture as 640 x 480 for the HDMI output, without a frame buffer:
// the output's frames follow the NES's. Its 256 x 240 dots become 640 x 480,
// each line twice and each two dots five pixels (A A AB B B, AB their mean).
//
// Eight lines wait in one block RAM. The NES (21.6 MHz here) takes 63.15 us
// for a line, two lines of 800 pixels at 25.2 MHz take 63.49 us, so the output
// falls back 1.3 lines in a frame, starting about 2.5 behind. Each frame's
// vertical sync starts at the end of the output line in which the NES reaches
// line SYNC_LINE: 521 or 522 lines a frame, all of 800 pixels, 60.4 frames a
// second. While the NES stands still: 525.
`default_nettype none

module nes_video #(
    parameter logic [8:0] SYNC_LINE = 9'd247
) (
    input  wire         clk,            // the NES's
    input  wire   [5:0] color,
    input  wire   [8:0] cycle,
    input  wire   [8:0] scanline,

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
    // The NES's side

    logic  [5:0] lines [0:2047];
    logic  [8:0] cycle_r, line_r;
    logic        we;
    logic [10:0] wa;
    logic  [5:0] wd;
    logic        tog = 0;
    always_ff @(posedge clk) begin
        cycle_r <= cycle;
        line_r <= scanline;
        we <= (cycle_r != cycle || line_r != scanline) && scanline < 9'd240 && !cycle[8];
        wa <= {scanline[2:0], cycle[7:0]};
        wd <= color;
        if (we)
            lines[wa] <= wd;
        if (scanline == SYNC_LINE && line_r != SYNC_LINE)
            tog <= !tog;
    end

    // ---------------------------------------------------------------------
    // The output's timing. y counts from the picture's first line; after the
    // picture the front porch lasts until the NES is ready.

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
    // The dots: two for five pixels, looked up one after the other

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

    logic  [5:0] q;
    logic [23:0] pal_q, a0, a, b;
    always_ff @(posedge px) begin
        q <= lines[{y[3:1], pair, ph != 3'd0}];
        pal_q <= palette(q);
        if (ph == 3'd2)
            a0 <= pal_q;
        if (ph == 3'd4) begin
            a <= a0;
            b <= pal_q;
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
    logic  [1:0] show_s;
    always_ff @(posedge px) begin
        show_s <= {show_s[0], show};
        de_d <= {de_d[4:0], h < 10'd640 && y < 10'd480};
        hs_d <= {hs_d[4:0], h >= 10'd656 && h < 10'd752};
        vs_d <= {vs_d[4:0], y == 10'(SYNC) || y == 10'(SYNC + 1)};
        if (!show_s[1])
            rgb <= backdrop;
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

    // The 2C02's colours, from NESTang (https://www.nesdev.org/wiki/PPU_palettes)
    function automatic logic [23:0] palette(input logic [5:0] c);
        case (c)
        6'h00: palette = 24'h545454; 6'h01: palette = 24'h001e74; 6'h02: palette = 24'h081090; 6'h03: palette = 24'h300088;
        6'h04: palette = 24'h440064; 6'h05: palette = 24'h5c0030; 6'h06: palette = 24'h540400; 6'h07: palette = 24'h3c1800;
        6'h08: palette = 24'h202a00; 6'h09: palette = 24'h083a00; 6'h0a: palette = 24'h004000; 6'h0b: palette = 24'h003c00;
        6'h0c: palette = 24'h00323c; 6'h0d: palette = 24'h000000; 6'h0e: palette = 24'h000000; 6'h0f: palette = 24'h000000;
        6'h10: palette = 24'h989698; 6'h11: palette = 24'h084cc4; 6'h12: palette = 24'h3032ec; 6'h13: palette = 24'h5c1ee4;
        6'h14: palette = 24'h8814b0; 6'h15: palette = 24'ha01464; 6'h16: palette = 24'h982220; 6'h17: palette = 24'h783c00;
        6'h18: palette = 24'h545a00; 6'h19: palette = 24'h287200; 6'h1a: palette = 24'h087c00; 6'h1b: palette = 24'h007628;
        6'h1c: palette = 24'h006678; 6'h1d: palette = 24'h000000; 6'h1e: palette = 24'h000000; 6'h1f: palette = 24'h000000;
        6'h20: palette = 24'heceeec; 6'h21: palette = 24'h4c9aec; 6'h22: palette = 24'h787cec; 6'h23: palette = 24'hb062ec;
        6'h24: palette = 24'he454ec; 6'h25: palette = 24'hec58b4; 6'h26: palette = 24'hec6a64; 6'h27: palette = 24'hd48820;
        6'h28: palette = 24'ha0aa00; 6'h29: palette = 24'h74c400; 6'h2a: palette = 24'h4cd020; 6'h2b: palette = 24'h38cc6c;
        6'h2c: palette = 24'h38b4cc; 6'h2d: palette = 24'h3c3c3c; 6'h2e: palette = 24'h000000; 6'h2f: palette = 24'h000000;
        6'h30: palette = 24'heceeec; 6'h31: palette = 24'ha8ccec; 6'h32: palette = 24'hbcbcec; 6'h33: palette = 24'hd4b2ec;
        6'h34: palette = 24'hecaeec; 6'h35: palette = 24'hecaed4; 6'h36: palette = 24'hecb4b0; 6'h37: palette = 24'he4c490;
        6'h38: palette = 24'hccd278; 6'h39: palette = 24'hb4de78; 6'h3a: palette = 24'ha8e290; 6'h3b: palette = 24'h98e2b4;
        6'h3c: palette = 24'ha0d6e4; 6'h3d: palette = 24'ha0a2a0; 6'h3e: palette = 24'h000000; default: palette = 24'h000000;
        endcase
    endfunction
endmodule

`default_nettype wire
