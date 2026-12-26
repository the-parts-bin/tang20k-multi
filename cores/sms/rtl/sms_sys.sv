// The Master System (GG = 0) or the Game Gear without the board: MiSTer's machine as
// SMSTang has it for the Tang Nano 20K (cache/smstang), its cartridge in the SDRAM and
// from the SD card, picture and sound for the HDMI output, controllers.
//
// The machine's clock enables, of a clock four times the dots': CPU and sound
// clk / 6, VDP / 2, dots / 4, as in the console (there of 21.477 MHz).
//
// The SDRAM: 000000 the cartridge's ROM, 600000 its RAM (32 KB), 608000 what the
// card has of that.
`default_nettype none

module sms_sys #(
    parameter bit GG = 0,
    parameter int SAVE_QUIET = 21_600_000,
    parameter int SAVE_LATEST = 216_000_000
) (
    input  wire         clk,            // 21.6 MHz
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

    input  wire         flush,          // write what there is to save now
    output wire         saving,
    output logic        running,
    output logic        fault           // no game, or a file that is too large
);
    // ---------------------------------------------------------------------
    // The game: the whole file, less the 512 bytes that some copiers put in
    // front (then its sectors are odd in number)

    wire         loading, rom_valid, eof, mem_ready;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    logic [22:0] n;                     // bytes seen
    logic [21:0] mask;
    logic        loaded, ld_req;
    logic [21:0] ld_a;
    logic  [7:0] ld_d;
    wire         skip = sectors[0] && sectors != 1 && n < 23'd512;
    wire  [27:0] size = sectors[0] && sectors != 1 ? sectors - 1'b1 : sectors;
    wire         too_big = size > 28'd8192;

    wire         save_ready, save_fault, b_done;
    wire  [31:0] save_base, b_q;
    wire         c_req, c_write, c_done, c_err, c_idle, c_we;
    wire   [5:0] c_sec;
    wire   [8:0] c_addr;
    wire   [7:0] c_wdata, c_rdata;

    rom_reader #(.SEC_BITS(6), .SAVE_SECTORS(64)) reader (
        .clk(clk), .rst(rst || !mem_ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(save_base), .s_req(c_req), .s_write(c_write), .s_sec(c_sec), .s_done(c_done),
        .s_err(c_err), .s_idle(c_idle), .s_addr(c_addr), .s_we(c_we), .s_wdata(c_wdata), .rdata(c_rdata)
    );

    always_ff @(posedge clk) begin
        if (b_done)
            ld_req <= 0;
        if (!loading && !eof) begin
            n <= 0;                     // (also when it starts again)
            mask <= 0;
        end else if (rom_valid) begin
            n <= n + 1'b1;
            if (!skip) begin
                ld_req <= 1;
                ld_a <= 22'(n - (sectors[0] && sectors != 1 ? 23'd512 : 23'd0));
                ld_d <= rom_data;
            end
        end
        // Mirrored above its size, rounded up to a power of two
        if (ld_req)
            mask <= mask | ld_a;
        if (eof && !loaded && !fault && !ld_req) begin
            loaded <= n > 23'd512;
            fault <= n <= 23'd512;
        end
        if ((loading && too_big) || save_fault)
            fault <= 1;
        if (rst) begin
            loaded <= 0;
            fault <= 0;
            ld_req <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The machine

    logic  [3:0] ph;
    logic        ce_cpu, ce_vdp, ce_pix;
    logic        res_n = 0;
    always_ff @(posedge clk) begin
        ph <= ph == 4'd11 ? 4'd0 : ph + 1'b1;
        ce_vdp <= ph[0];
        ce_pix <= ph[1:0] == 2'd3;
        ce_cpu <= ph == 4'd5 || ph == 4'd11;
        res_n <= save_ready && !reset_btn;
        if (rst) begin
            ph <= 0;
            res_n <= 0;
        end
    end
    assign running = res_n;

    wire         rom_rd, nv_rd, nv_we, ram_we;
    wire  [21:0] rom_a;
    wire  [14:0] nv_a;
    wire  [13:0] ram_a;
    wire   [7:0] nv_d, ram_d, cart_q;
    logic  [7:0] ram [0:8191], ram_q;
    wire         cart_ok;
    wire   [8:0] x, y;
    wire  [11:0] color;
    wire         m1, m3, column, th1, th2;
    wire  [15:0] al, ar;
    wire   [7:0] pad1, pad2;            // {right, left, down, up, start, select, 2, 1}

    always_ff @(posedge clk)
        if (ram_we)
            ram[ram_a[12:0]] <= ram_d;
        else
            ram_q <= ram[ram_a[12:0]];

    sms_nano_raster raster (
        .clk(clk), .resetn(res_n), .ce_pix(ce_pix), .pal(1'b0), .border(1'b0), .ggres(1'b0),
        .mask_column(column), .cut_mask(1'b0), .smode_M1(m1), .smode_M3(m3), .x(x), .y(y),
        .hsync(), .vsync(), .hblank(), .vblank()
    );

    system #(.MAX_SPPL(7), .SMS_ONLY(1)) sms (
        .clk_sys(clk), .ce_cpu(ce_cpu), .ce_vdp(ce_vdp), .ce_pix(ce_pix), .ce_sp(ce_vdp), .turbo(1'b0),
        .gg(GG), .ggres(GG), .systeme(1'b0), .bios_en(1'b0),
        .GG_EN(1'b0), .GG_CODE(129'd0), .GG_RESET(1'b0), .GG_AVAIL(), .RESET_n(res_n),
        .rom_rd(rom_rd), .rom_a(rom_a), .rom_do(cart_q), .cart_wait_n(cart_ok), .nvram_rd(nv_rd),
        .j1_up(!pad1[4]), .j1_down(!pad1[5]), .j1_left(!pad1[6]), .j1_right(!pad1[7]),
        .j1_tl(!pad1[1]), .j1_tr(!pad1[0]), .j1_th(th1), .j1_start(1'b1), .j1_coin(1'b1), .j1_a3(1'b1),
        .j2_up(GG || !pad2[4]), .j2_down(GG || !pad2[5]), .j2_left(GG || !pad2[6]), .j2_right(GG || !pad2[7]),
        .j2_tl(GG || !pad2[1]), .j2_tr(GG || !pad2[0]), .j2_th(th2), .j2_start(1'b1), .j2_coin(1'b1), .j2_a3(1'b1),
        .pause(!(pad1[3] || (pad2[3] && !GG))),
        .j1_tr_out(), .j1_th_out(th1), .j2_tr_out(), .j2_th_out(th2),
        .E0Type(2'd0), .E1Use(1'b0), .E2Use(1'b0), .E0(8'hff), .F2(8'hff), .F3(8'hff),
        .has_paddle(1'b0), .has_pedal(1'b0), .paddle(8'd0), .paddle2(8'd0), .pedal(8'd0),
        .x(x), .y(y), .color(color), .palettemode(1'b0), .mask_column(column), .black_column(1'b0),
        .smode_M1(m1), .smode_M2(), .smode_M3(m3), .ysj_quirk(1'b0),
        .pal(1'b0), .region(1'b0), .mapper_lock(1'b0), .vdp_enables(2'b00), .psg_enables(2'b00),
        .audioL(al), .audioR(ar), .fm_ena(!GG), .dbr(1'b0), .sp64(1'b0),
        .ram_a(ram_a), .ram_d(ram_d), .ram_we(ram_we), .ram_q(ram_q),
        .nvram_a(nv_a), .nvram_d(nv_d), .nvram_we(nv_we), .nvram_q(cart_q),
        .encrypt(2'b00), .key_a(), .key_d(8'd0), .ROMCL(clk), .ROMAD(25'd0), .ROMDT(8'd0), .ROMEN(1'b0),
        .debug_wait_stall(), .debug_wait_t2_sample(), .debug_wait_m1(), .debug_wait_mem(), .debug_wait_io(),
        .debug_MCycle(), .debug_TState(), .debug_M1_n()
    );

    // ---------------------------------------------------------------------
    // The SDRAM: the CPU's next byte is on its way as soon as its address is
    // there. (The CPU could wait for it, but never has to.)

    wire         m_req, m_wr, m_card;
    wire  [14:0] m_a;
    wire   [7:0] m_d;
    wire  [22:0] b_a = !loaded ? {1'b0, ld_a} : {7'b1100000, m_card, m_a};
    sdram_ctl #(.CLK_HZ(21_600_000)) mem (
        .clk(clk), .rst(rst), .ready(mem_ready),
        .en(res_n), .a(nv_rd || nv_we ? {8'b11000000, nv_a} : {1'b0, rom_a & mask}),
        .wr(nv_we), .d(nv_d), .q(cart_q), .ok(cart_ok),
        .b_req(!loaded ? ld_req : m_req), .b_wr(!loaded || m_wr), .b_a(b_a[22:2]), .b_be(4'b0001 << b_a[1:0]),
        .b_d({4{!loaded ? ld_d : m_d}}), .b_q(b_q), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    // What it saves: nothing in the file says whether it does, so there is
    // a file for each
    cart_save #(.QUIET(SAVE_QUIET), .LATEST(SAVE_LATEST), .SEC_BITS(6)) save (
        .clk(clk), .rst(rst), .start(loaded), .battery(1'b1), .last(6'd63),
        .ready(save_ready), .fault(save_fault), .writing(saving), .touched(nv_we), .flush(flush),
        .save_base(save_base), .c_req(c_req), .c_write(c_write), .sec(c_sec), .c_done(c_done), .c_err(c_err),
        .c_idle(c_idle), .c_addr(c_addr), .c_we(c_we), .c_wdata(c_wdata), .c_rdata(c_rdata),
        .m_req(m_req), .m_wr(m_wr), .m_card(m_card), .m_a(m_a), .m_d(m_d),
        .m_q(b_q[{m_a[1:0], 3'b000} +: 8]), .m_done(b_done && loaded)
    );

    // ---------------------------------------------------------------------
    // Controllers, picture and sound

    wire         rin_valid;
    wire  [47:0] rin_rpt;
    remote_kbd kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    pads pads (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .pad1(pad1), .pad2(pad2)
    );

    logic  [1:0] fault_s;
    always_ff @(posedge px)
        fault_s <= {fault_s[0], fault};
    sms_video #(.GG(GG)) video (
        .clk(clk), .ce_pix(ce_pix), .x(x), .y(y), .tall(m1), .color(color),
        .px(px), .px_rst(px_rst), .show(running), .backdrop(fault_s[1] ? 24'h601010 : 24'h000000),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs)
    );
    audio48 audio (
        .clk(clk), .rst(rst || !running), .l(al), .r(ar),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );
endmodule

`default_nettype wire
