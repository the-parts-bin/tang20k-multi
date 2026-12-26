// The SNES without the board: SNESTang's machine (main, sdram_snes, smc_parser:
// cache/snestang), its game from the SD card, picture and sound for the HDMI
// output, controllers. The requests to the SDRAM are as snestang_top.v makes
// them; its menu and saves aren't here.
//
// The SDRAM: the game from 0, WRAM and the cartridge's RAM in the last 256 KB of
// the first 4 MB, ARAM in bank 2, VRAM in bank 3. A game that needs all of the
// 4 MB has WRAM and the cartridge's RAM in bank 2 instead, and the sound chip waits
// when they are in its way (scripts/patches).
`default_nettype none

module snes_sys (
    input  wire         clk,            // 21.6 MHz
    input  wire         fclk,           // four times that, in phase
    input  wire         rst,
    input  wire         reset_btn,      // the console's reset button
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
    output wire         fault
);
    // ---------------------------------------------------------------------
    // The game

    wire         sdram_busy, loaded, no_game, no_chip, big;
    wire   [7:0] ld_data;
    wire         hdr_start, hdr_valid, ld_we;
    wire  [21:1] ld_wa;
    wire  [15:0] ld_wd;
    wire  [21:0] rom_mask;
    wire   [7:0] rom_type;
    wire  [23:0] ram_mask;
    assign fault = no_game || no_chip;

    snes_loader loader (
        .clk(clk), .rst(rst || sdram_busy),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .data(ld_data), .hdr_start(hdr_start), .hdr_valid(hdr_valid), .rom_type(rom_type),
        .we(ld_we), .wa(ld_wa), .wd(ld_wd), .rom_mask(rom_mask), .big(big),
        .loaded(loaded), .no_game(no_game), .no_chip(no_chip)
    );
    // (the size comes from the file, not from the header)
    smc_parser parser (
        .clk(clk), .resetn(!(rst || hdr_start)), .rom_d(ld_data), .rom_strb(hdr_valid),
        .rom_type(rom_type), .rom_mask(), .ram_mask(ram_mask), .rom_size(), .ram_size(),
        .header_finished()
    );

    // The last word is still being written when loaded comes. The machine leaves
    // its reset with go, and is enabled exactly two clocks later: its dots count
    // from there, its CPU's clocks from go, and the SDRAM's cycles, which follow
    // the dots, have to begin on the right one of the CPU's.
    logic [3:0] settle;
    logic       go, go_r;
    always_ff @(posedge clk) begin
        settle <= loaded ? settle + 4'(settle != 4'd15) : 4'd0;
        go <= settle == 4'd15 && !reset_btn;
        go_r <= go;
        running <= go && go_r;
        if (rst) begin
            settle <= 0;
            go <= 0;
            go_r <= 0;
            running <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The machine

    wire [23:0] rom_a;
    wire [19:0] bsram_a;
    wire [16:0] wram_a;
    wire [15:0] vram1_a, vram2_a, aram_a, aram_q;
    wire  [7:0] wram_d, bsram_d, bsram_q, vram1_d, vram1_q, vram2_d, vram2_q, aram_d;
    wire [15:0] port0, port1;
    wire        rom_ce_n, rom_word, wram_ce_n, wram_rd_n, wram_we_n, bsram_ce_n, bsram_rd_n, bsram_we_n;
    wire        vram_oe_n, vram1_we_n, vram2_we_n, aram_ce_n, aram_oe_n, aram_we_n;
    wire        dot_ce, dotclk, hde, vde, joy_strb, joy1_clk, joy2_clk, joy1_di, joy2_di, snd_ready;
    wire [14:0] rgb5;
    wire  [8:0] x_out;
    wire [15:0] snd_l, snd_r;
    logic       aram_ok;

    main #(.USE_DSPn(1), .USE_GSU(0)) main (
        .MCLK(clk), .RESET_N(go), .ENABLE(running),
        .SYSCLKF_CE(), .SYSCLKR_CE(), .REFRESH(),
        .ROM_TYPE(rom_type), .ROM_MASK({2'd0, rom_mask}), .RAM_MASK(ram_mask),
        .ROM_ADDR(rom_a), .ROM_D(), .ROM_Q(rom_word || !rom_a[0] ? port0 : {port0[7:0], port0[15:8]}),
        .ROM_CE_N(rom_ce_n), .ROM_OE_N(), .ROM_WE_N(), .ROM_WORD(rom_word),
        .BSRAM_ADDR(bsram_a), .BSRAM_D(bsram_d), .BSRAM_Q(bsram_q),
        .BSRAM_CE_N(bsram_ce_n), .BSRAM_OE_N(), .BSRAM_WE_N(bsram_we_n), .BSRAM_RD_N(bsram_rd_n),
        .WRAM_ADDR(wram_a), .WRAM_D(wram_d), .WRAM_Q(wram_a[0] ? port1[15:8] : port1[7:0]),
        .WRAM_CE_N(wram_ce_n), .WRAM_OE_N(), .WRAM_WE_N(wram_we_n), .WRAM_RD_N(wram_rd_n),
        .VRAM1_ADDR(vram1_a), .VRAM1_DI(vram1_q), .VRAM1_DO(vram1_d), .VRAM1_WE_N(vram1_we_n),
        .VRAM2_ADDR(vram2_a), .VRAM2_DI(vram2_q), .VRAM2_DO(vram2_d), .VRAM2_WE_N(vram2_we_n),
        .VRAM_OE_N(vram_oe_n),
        .ARAM_ADDR(aram_a), .ARAM_Q(aram_a[0] ? aram_q[15:8] : aram_q[7:0]), .ARAM_D(aram_d),
        .ARAM_CE_N(aram_ce_n), .ARAM_OE_N(aram_oe_n), .ARAM_WE_N(aram_we_n),
        .BLEND(1'b0), .PAL(1'b0), .HIGH_RES(), .FIELD(), .INTERLACE(), .DIS_SHORTLINE(1'b0),
        .DOTCLK(dotclk), .RGB_OUT(rgb5), .HBLANKn(hde), .VBLANKn(vde), .X_OUT(x_out), .Y_OUT(),
        .JOY1_DI({1'b0, joy1_di}), .JOY2_DI({1'b0, joy2_di}), .JOY_STRB(joy_strb),
        .JOY1_CLK(joy1_clk), .JOY2_CLK(joy2_clk),
        .AUDIO_L(snd_l), .AUDIO_R(snd_r), .AUDIO_READY(snd_ready), .AUDIO_EN(aram_ok),
        .JOY1_P6(), .JOY2_P6(), .JOY2_P6_in(), .DOT_CLK_CE(dot_ce), .EXT_RTC(),
        .SPC_MODE(), .IO_ADDR(), .IO_DAT(), .IO_WR(),
        .DBG_SEL(8'd0), .DBG_REG(8'd0), .DBG_REG_WR(1'b0), .DBG_DAT_IN(8'd0), .DBG_DAT_OUT(), .DBG_BREAK()
    );

    // ---------------------------------------------------------------------
    // Its memories: a request is a change of the _req line. Reads begin with the
    // address, writes with the strobe.

    logic        cpu_req = 0, cpu_we, cpu_port;
    logic  [1:0] cpu_ds;
    logic [15:0] cpu_d;
    logic [22:0] cpu_a;
    logic [22:0] rom_a_r;
    logic [16:0] wram_a_r;
    logic        wram_rd_r, wram_wr_r, bsram_rd_r, bsram_wr_r, aram_rd_r, aram_wr_r;
    logic        bsram_req = 0, aram_req = 0, vram1_req = 0, vram2_req = 0;
    logic [19:0] bsram_a_r;
    logic  [7:0] bsram_d_r, vram1_d_r, vram2_d_r;
    logic [15:0] aram_a_r;
    logic [14:0] vram1_a_r, vram2_a_r;
    logic        vram1_we_n_r, vram2_we_n_r;
    wire         aram_done;

    wire         wram_rd = !wram_ce_n && !wram_rd_n;
    wire         wram_wr = !wram_ce_n && !wram_we_n;
    wire         bsram_rd = !bsram_ce_n && (!bsram_rd_n || rom_type[7:4] == 4'hc);
    wire         bsram_wr = !bsram_ce_n && !bsram_we_n;
    wire         aram_rd = !aram_ce_n && !aram_oe_n;
    wire         aram_wr = !aram_ce_n && !aram_we_n;
    wire         aram_new = ((aram_rd || aram_wr) && aram_a_r != aram_a) || (aram_rd && !aram_rd_r) || (aram_wr && !aram_wr_r);

    // While the game is being loaded, the SDRAM's cycles begin with every other clock
    logic        tick = 0;
    always_ff @(posedge clk) tick <= !tick;

    always_comb aram_ok = !big || (!aram_new && aram_req == aram_done);

    always_ff @(posedge clk) begin
        if (go ? !rom_ce_n && rom_a_r != rom_a[22:0] : ld_we) begin
            rom_a_r <= go ? rom_a[22:0] : '1;       // (never an address of the machine's)
            cpu_a <= go ? rom_a[22:0] : {1'b0, ld_wa, 1'b0};
            cpu_req <= !cpu_req;
            cpu_we <= !go;
            cpu_d <= ld_wd;
            cpu_ds <= 2'b11;
            cpu_port <= 0;
        end

        wram_rd_r <= wram_rd;
        wram_wr_r <= wram_wr;
        if ((wram_rd && wram_a[16:1] != wram_a_r[16:1]) || (wram_rd && !wram_rd_r) || (wram_wr && !wram_wr_r)) begin
            wram_a_r <= wram_a;
            cpu_a <= {6'b111_111, wram_a};
            cpu_req <= !cpu_req;
            cpu_we <= wram_wr;
            cpu_d <= {wram_d, wram_d};
            cpu_ds <= {wram_a[0], !wram_a[0]};
            cpu_port <= 1;
        end

        bsram_rd_r <= bsram_rd;
        bsram_wr_r <= bsram_wr;
        if ((bsram_rd && bsram_a != bsram_a_r) || (bsram_wr && !bsram_wr_r) || (bsram_rd && !bsram_rd_r)) begin
            bsram_a_r <= bsram_a;
            bsram_d_r <= bsram_d;
            bsram_req <= !bsram_req;
        end

        aram_rd_r <= aram_rd;
        aram_wr_r <= aram_wr;
        if (aram_new) begin
            aram_a_r <= aram_a;
            aram_req <= !aram_req;
        end

        vram1_we_n_r <= vram1_we_n;
        if ((!vram1_we_n && vram1_we_n_r) || (vram1_a[14:0] != vram1_a_r && !vram_oe_n)) begin
            vram1_a_r <= vram1_a[14:0];
            vram1_d_r <= vram1_d;
            vram1_req <= !vram1_req;
        end
        vram2_we_n_r <= vram2_we_n;
        if ((!vram2_we_n && vram2_we_n_r) || (vram2_a[14:0] != vram2_a_r && !vram_oe_n)) begin
            vram2_a_r <= vram2_a[14:0];
            vram2_d_r <= vram2_d;
            vram2_req <= !vram2_req;
        end
        if (rst) begin                  // (the controller's answers start at 0)
            cpu_req <= 0;
            bsram_req <= 0;
            aram_req <= 0;
            vram1_req <= 0;
            vram2_req <= 0;
        end
    end

    sdram_snes sdram (
        .clk(fclk), .mclk(clk), .clkref(go ? dot_ce : tick), .resetn(!rst), .busy(sdram_busy), .big(big),
        .SDRAM_DQ(sdram_dq), .SDRAM_A(sdram_a), .SDRAM_BA(sdram_ba), .SDRAM_nCS(sdram_cs_n),
        .SDRAM_nWE(sdram_we_n), .SDRAM_nRAS(sdram_ras_n), .SDRAM_nCAS(sdram_cas_n),
        .SDRAM_CKE(sdram_cke), .SDRAM_DQM(sdram_dqm),
        .cpu_addr(cpu_a[22:1]), .cpu_din(cpu_d), .cpu_port(cpu_port), .cpu_port0(port0), .cpu_port1(port1),
        .cpu_req(cpu_req), .cpu_req_ack(), .cpu_we(cpu_we), .cpu_ds(cpu_ds),
        .bsram_addr(bsram_a_r), .bsram_din(bsram_d_r), .bsram_dout(bsram_q), .bsram_req(bsram_req),
        .bsram_req_ack(), .bsram_we(bsram_wr),
        .aram_16(1'b0), .aram_addr(aram_a), .aram_din({aram_d, aram_d}), .aram_dout(aram_q),
        .aram_req(aram_req), .aram_req_ack(), .aram_done(aram_done), .aram_we(aram_wr),
        .vram1_addr(vram1_a_r), .vram1_req(vram1_req), .vram1_ack(), .vram1_we(!vram1_we_n_r),
        .vram1_din(vram1_d_r), .vram1_dout(vram1_q),
        .vram2_addr(vram2_a_r), .vram2_req(vram2_req), .vram2_ack(), .vram2_we(!vram2_we_n_r),
        .vram2_din(vram2_d_r), .vram2_dout(vram2_q),
        .rv_addr(22'd0), .rv_din(16'd0), .rv_ds(2'd0), .rv_dout(), .rv_req(1'b0), .rv_req_ack(), .rv_we(1'b0),
        .refreshing(), .total_refresh()
    );

    // ---------------------------------------------------------------------
    // The controllers

    wire        rin_valid;
    wire [47:0] rin_rpt;
    wire [11:0] pad1, pad2;
    remote_kbd kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    pads pads (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .pad1(pad1), .pad2(pad2)
    );
    controller_adapter joy1 (
        .clk(clk), .snes_buttons({4'd0, pad1}), .snes_joy_strb(joy_strb), .snes_joy_clk(joy1_clk), .snes_joy_di(joy1_di)
    );
    controller_adapter joy2 (
        .clk(clk), .snes_buttons({4'd0, pad2}), .snes_joy_strb(joy_strb), .snes_joy_clk(joy2_clk), .snes_joy_di(joy2_di)
    );

    // ---------------------------------------------------------------------
    // Picture and sound. Dark red: no game; dark blue: a chip that we don't have

    logic [1:0] game_s, chip_s;
    always_ff @(posedge px) begin
        game_s <= {game_s[0], no_game};
        chip_s <= {chip_s[0], no_chip};
    end
    snes_video video (
        .clk(clk), .dotclk(dotclk), .hde(hde), .vde(vde), .x(x_out[8:1]), .rgb5(rgb5),
        .px(px), .px_rst(px_rst), .show(running),
        .backdrop(game_s[1] ? 24'h601010 : chip_s[1] ? 24'h101060 : 24'h000000),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs)
    );
    snes_audio audio (
        .clk(clk), .rst(!running), .ready(snd_ready), .l(snd_l), .r(snd_r),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );
endmodule

`default_nettype wire
