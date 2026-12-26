// The Game Boy's 160 x 144 dots as 480 x 432 in the middle of 640 x 480 for the HDMI
// output. The pictures are in the SDRAM (fb_writer.sv: three, so that none is shown
// half drawn), for the LCD goes off and on again whenever a game likes, and
// a monitor wouldn't follow that. This fetches each line of dots while the one
// above it is shown.
//
// The output's frames have 525 lines, or 524 while they come too late after
// the machine's: at 60.07 of them a second here that keeps them 2 ms behind, and
// each picture is shown once.
`default_nettype none

module gb_video (
    input  wire         clk,            // the machine's
    input  wire         rst,
    input  wire   [1:0] newest,         // the last whole picture
    output logic        vs_event,       // a frame begins: rd_buf is to change
    input  wire   [1:0] rd_buf,
    output logic        f_req,          // two dots, until f_done
    output wire  [15:0] f_a,            // {picture, 160 * line + dot, without its bit 0}
    input  wire  [31:0] f_q,
    input  wire         f_done,

    input  wire         color,          // of a Game Boy Color
    input  wire   [2:0] palette,        // otherwise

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
    // The output's timing

    localparam int TOP = 24, LEFT = 80;
    logic  [9:0] h, v;
    logic        fewer;                 // from clk, long before it matters
    logic  [1:0] fewer_s;
    logic        ftog = 0, ltog = 0;
    logic  [7:0] lno;                   // the line of dots to fetch
    logic  [1:0] third;
    always_ff @(posedge px) begin
        fewer_s <= {fewer_s[0], fewer};
        h <= h + 1'b1;
        if (h == 10'd799) begin
            h <= 0;
            v <= v == (fewer_s[1] ? 10'd523 : 10'd524) ? 10'd0 : v + 1'b1;
            if (v == 10'(TOP - 9))
                ftog <= !ftog;
            // Line 0 three lines before it is shown, then every three
            third <= third == 2'd2 ? 2'd0 : third + 1'b1;
            if (v == 10'(TOP - 4)) begin
                third <= 0;
                lno <= 0;
                ltog <= !ltog;
            end else if (third == 2'd2 && lno < 8'd143 && v >= 10'(TOP - 3) && v < 10'd480) begin
                lno <= lno + 1'b1;
                ltog <= !ltog;
            end
        end
        if (px_rst) begin
            h <= 0;
            v <= 0;
            lno <= 0;
            third <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The machine's side: two lines of 80 x 2 dots

    logic [31:0] dots [0:255];
    logic  [2:0] ftog_s, ltog_s;
    logic  [6:0] n;
    logic [13:0] row;
    logic        bank;
    assign f_a = {rd_buf, row + 14'(n)};
    logic  [1:0] newest_r;
    logic [19:0] age;                   // since the picture came, about 562000 clocks at most
    always_ff @(posedge clk) begin
        ftog_s <= {ftog_s[1:0], ftog};
        ltog_s <= {ltog_s[1:0], ltog};
        vs_event <= ftog_s[2] != ftog_s[1];
        if (ltog_s[2] != ltog_s[1]) begin
            n <= 0;
            row <= {lno, 6'd0} + {2'd0, lno, 4'd0};
            bank <= lno[0];
            f_req <= 1;
        end else if (f_req && f_done) begin
            n <= n + 1'b1;
            f_req <= n != 7'd79;
        end
        if (f_req && f_done)
            dots[{bank, n}] <= f_q;

        newest_r <= newest;
        if (newest != newest_r)
            age <= 0;
        else if (age != '1)
            age <= age + 1'b1;
        if (vs_event)
            fewer <= age > 20'd67_500 && age < 20'd350_000;
        if (rst) begin
            f_req <= 0;
            fewer <= 0;
            age <= '1;
        end
    end

    // ---------------------------------------------------------------------
    // The dots, on their way for five clocks

    wire         visible = h >= 10'(LEFT) && h < 10'(LEFT + 480) && v >= 10'(TOP) && v < 10'(TOP + 432);
    logic  [7:0] dot;
    logic  [1:0] part;
    logic        vbank;
    logic  [7:0] ra;
    logic        half, half_r;
    logic [31:0] q;
    logic [14:0] pix;
    wire  [23:0] full;
    logic [23:0] out;
    logic  [1:0] show_s;
    logic  [4:0] de_d, hs_d, vs_d, in_d;
    logic  [2:0] pal_s;
    logic        color_s;
    gb_color colors (.pix(pix), .gbc(color_s), .pal(pal_s), .custom_palette(60'd0), .raw(1'b0), .rgb(full));
    always_ff @(posedge px) begin
        // The line that is shown has been fetched before the last request
        if (h == 10'd0)
            vbank <= (v < 10'(TOP + 429)) ? !lno[0] : lno[0];
        if (!visible) begin
            dot <= 0;
            part <= 0;
        end else begin
            part <= part == 2'd2 ? 2'd0 : part + 1'b1;
            if (part == 2'd2)
                dot <= dot + 1'b1;
        end
        ra <= {vbank, dot[7:1]};        // 1
        half <= dot[0];
        q <= dots[ra];                  // 2
        half_r <= half;
        pix <= half_r ? q[30:16] : q[14:0]; // 3
        pal_s <= palette;
        color_s <= color;
        out <= in_d[2] ? full : 24'd0;  // 4
        show_s <= {show_s[0], show};
        rgb <= show_s[1] ? out : backdrop;  // 5
        in_d <= {in_d[3:0], visible};
        de_d <= {de_d[3:0], h < 10'd640 && v < 10'd480};
        hs_d <= {hs_d[3:0], h >= 10'd656 && h < 10'd752};
        vs_d <= {vs_d[3:0], v == 10'd490 || v == 10'd491};
        if (px_rst) begin
            de_d <= 0;
            hs_d <= 0;
            vs_d <= 0;
        end
    end
    assign blank = !de_d[4];
    assign hs = hs_d[4];
    assign vs = vs_d[4];
endmodule

`default_nettype wire
