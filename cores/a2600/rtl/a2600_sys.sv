// The Atari 2600 without the board: Retromaster's A2601 as A2600Nano has it,
// ported from VHDL (rtl/port), its cartridge in the SDRAM and from the SD card,
// picture and sound for the HDMI output, controllers.
//
// Two clocks, clk_tia a fifth of clk: the machine's is that of its dots, the CPU's
// cycle is three of those. The cartridge's byte has to be there within one, 15 of clk.
`default_nettype none

module a2600_sys (
    input  wire         clk,            // 18 MHz
    input  wire         clk_tia,        // 3.6 MHz
    input  wire         rst,
    input  wire         reset_btn,
    input  wire         px,             // 25.2 MHz
    input  wire         px_rst,

    inout  wire  [31:0] sdram_dq,
    output wire  [10:0] sdram_a,
    output wire   [1:0] sdram_ba,
    output wire   [3:0] sdram_dqm,
    output wire         sdram_cs_n, sdram_we_n, sdram_ras_n, sdram_cas_n, sdram_cke,

    output wire         sd_clk,
    output wire         sd_cs_n,
    output wire         sd_mosi,
    input  wire         sd_miso,

    input  wire         rpt_valid,
    input  wire         rpt_port,
    input  wire  [55:0] rpt,
    input  wire   [3:0] typ,
    input  wire         uart_rx,

    output wire  [23:0] rgb,
    output wire         blank, hs, vs,
    output wire         aud_valid,
    output wire  [15:0] aud_l, aud_r,

    output logic        running,
    output logic        fault,          // no game, or a file that is too large
    output logic        no_type         // a cartridge that isn't here
);
    // ---------------------------------------------------------------------
    // The game

    wire         loading, rom_valid, eof, mem_ready, b_done, type_ok, sc;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    wire   [4:0] bss;
    logic [16:0] n;                     // bytes seen
    logic [15:0] mask;
    logic        loaded, ld_req;
    logic [15:0] ld_a;
    logic  [7:0] ld_d;
    logic  [1:0] settle;
    wire         too_big = sectors > 28'd128;

    rom_reader #(.CLK_HZ(18_000_000)) reader (
        .clk(clk), .rst(rst || !mem_ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(), .s_req(1'b0), .s_write(1'b0), .s_sec(4'd0), .s_done(),
        .s_err(), .s_idle(), .s_addr(9'd0), .s_we(1'b0), .s_wdata(8'd0), .rdata()
    );
    cart_type kind (
        .clk(clk), .rst(rst || (!loading && !eof)), .valid(rom_valid), .data(rom_data), .n(n), .sectors(sectors[7:0]),
        .bss(bss), .sc(sc), .ok(type_ok)
    );

    always_ff @(posedge clk) begin
        if (b_done)
            ld_req <= 0;
        settle <= {settle[0], eof && !ld_req};
        if (!loading && !eof) begin
            n <= 0;                     // (also when it starts again)
            mask <= 0;
        end else if (rom_valid) begin
            n <= n + 1'b1;
            ld_req <= 1;
            ld_a <= n[15:0];
            ld_d <= rom_data;
        end
        // Mirrored above its size, rounded up to a power of two
        if (ld_req)
            mask <= mask | ld_a;
        if (settle == 2'b11 && !loaded && !fault && !no_type) begin
            loaded <= n > 17'd512 && type_ok;
            fault <= n <= 17'd512;
            no_type <= n > 17'd512 && !type_ok;
        end
        if (loading && too_big)
            fault <= 1;
        running <= loaded && !reset_btn;
        if (rst) begin
            loaded <= 0;
            fault <= 0;
            no_type <= 0;
            ld_req <= 0;
            settle <= 0;
            running <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The machine

    logic        reset = 1;
    always_ff @(posedge clk_tia)
        reset <= !running;

    wire  [15:0] rom_a;
    wire   [7:0] rom_do;
    wire         rom_ok;
    wire   [3:0] aud0, aud1;
    wire   [6:0] colu;
    wire         hblank, hsync, vsync;
    wire   [7:0] pad1, pad2;            // {right, left, down, up, start, select, 2, 1}
    logic        paddles, expert;
    logic  [7:0] pos1, pos2;

    A2601top machine (
        .reset(reset), .clk(clk_tia), .aud0(aud0), .aud1(aud1),
        .O_VSYNC(vsync), .O_HSYNC(hsync), .O_HBLANK(hblank), .O_VBLANK(), .O_COLU(colu),
        .p1_r(!pad1[7]), .p1_l(!pad1[6]), .p1_d(!pad1[5]), .p1_u(!pad1[4]), .p1_f(!pad1[0]), .p1_f2(!pad1[1]),
        .p2_r(!pad2[7]), .p2_l(!pad2[6]), .p2_d(!pad2[5]), .p2_u(!pad2[4]), .p2_f(!pad2[0]), .p2_f2(!pad2[1]),
        .f_paddle_ena12(paddles), .f_paddle_ena34(1'b0),
        .p_1(!(paddles && pad1[1:0] != 0)), .paddle_1(pos1 ^ 8'h80),
        .p_2(!(paddles && pad2[1:0] != 0)), .paddle_2(pos2 ^ 8'h80),
        .p_3(1'b1), .paddle_3(8'd0), .p_4(1'b1), .paddle_4(8'd0), .p_type(2'd0),
        .p_start(!(pad1[3] || pad2[3])), .p_select(!(pad1[2] || pad2[2])), .p_color(1'b1),
        .sc(sc), .force_bs(bss), .rom_a(rom_a), .rom_do(rom_do), .rom_size(17'({sectors[7:0], 9'd0})),
        .pause(1'b0), .pal(1'b0), .p_dif({2{expert}}), .decomb(1'b0)
    );

    sdram_ctl #(.CLK_HZ(18_000_000)) mem (
        .clk(clk), .rst(rst), .ready(mem_ready),
        .en(running), .a({7'd0, rom_a & mask}), .wr(1'b0), .d(8'd0), .q(rom_do), .ok(rom_ok),
        .b_req(ld_req), .b_wr(1'b1), .b_a({7'd0, ld_a[15:2]}), .b_be(4'b0001 << ld_a[1:0]),
        .b_d({4{ld_d}}), .b_q(), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    // ---------------------------------------------------------------------
    // Controllers. L is both difficulty switches, R (E on a keyboard) turns the
    // joysticks into paddles: left and right turn them, a stick that is only
    // leant slowly.

    wire         rin_valid;
    wire  [47:0] rin_rpt;
    wire   [1:0] lr;
    wire   [7:0] x1, x2;
    remote_kbd #(.CLK_HZ(18_000_000)) kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    pads pads (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .pad1(pad1), .pad2(pad2), .lr(lr), .x1(x1), .x2(x2)
    );

    logic  [1:0] lr_r;
    logic  [2:0] vs_s;
    always_ff @(posedge clk) begin
        lr_r <= lr;
        vs_s <= {vs_s[1:0], vsync};     // (once a frame)
        paddles <= paddles ^ (lr[1] && !lr_r[1]);
        expert <= expert ^ (lr[0] && !lr_r[0]);
        if (rst) begin
            paddles <= 0;
            expert <= 0;
        end
    end
    paddle_knob knob1 (.clk(clk), .rst(rst), .tick(vs_s[1] && !vs_s[2]), .right(pad1[7]), .left(pad1[6]), .x(x1), .pos(pos1));
    paddle_knob knob2 (.clk(clk), .rst(rst), .tick(vs_s[1] && !vs_s[2]), .right(pad2[7]), .left(pad2[6]), .x(x2), .pos(pos2));

    // ---------------------------------------------------------------------
    // Picture and sound

    logic  [1:0] fault_s, type_s;
    always_ff @(posedge px) begin
        fault_s <= {fault_s[0], fault};
        type_s <= {type_s[0], no_type};
    end
    a2600_video video (
        .clk(clk_tia), .colu(colu), .hblank(hblank), .hsync(hsync), .vsync(vsync),
        .px(px), .px_rst(px_rst), .show(running),
        .backdrop(fault_s[1] ? 24'h601010 : type_s[1] ? 24'h101060 : 24'h000000),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs)
    );
    logic [15:0] mix;
    always_ff @(posedge clk)
        mix <= {1'b0, 5'(aud0) + 5'(aud1), 10'd0};
    audio48 audio (
        .clk(clk), .rst(rst || !running), .l(mix), .r(mix),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );
endmodule

// A paddle's knob: the longer it is turned, the faster, up to eight steps of its 256 a frame
module paddle_knob (
    input  wire         clk,
    input  wire         rst,
    input  wire         tick,
    input  wire         right,
    input  wire         left,
    input  wire   [7:0] x,              // a stick's, 80 in the middle
    output logic  [7:0] pos
);
    logic        [3:0] speed;
    wire               r = right || x >= 8'h90, l = left || x < 8'h70;
    wire         [7:0] lean = x[7] ? {1'b0, x[6:0]} : 8'h80 - x;
    wire         [3:0] most = right || left ? 4'd8 : lean[7:4];
    wire         [3:0] step = speed < most ? speed : most;
    always_ff @(posedge clk) begin
        if (tick) begin
            speed <= !r && !l ? 4'd1 : speed != 4'd8 ? speed + 1'b1 : speed;
            if (r && !l)
                pos <= pos > 8'hff - 8'(step) ? 8'hff : pos + 8'(step);
            if (l && !r)
                pos <= pos < 8'(step) ? 8'h00 : pos - 8'(step);
        end
        if (rst) begin
            pos <= 8'h80;
            speed <= 1;
        end
    end
endmodule

`default_nettype wire
