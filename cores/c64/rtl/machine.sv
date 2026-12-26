// A Commodore 64 (PAL), without the board: CPU, VIC-II, SID, two CIAs, 64 KB of RAM, a
// file from the SD card as a program, a disk in a drive, a tape or a cartridge.
//
// All on one clock of 31.528 MHz, 32 for a cycle of the machine: the VIC-II has the memory
// in the first 16, the CPU in the others, as in FPGA64, whose timing this is. The SDRAM:
// the RAM from 0 on, the file at 100000, EasyFlash's RAM at 700000, the pictures
// for the output at 7c0000 (frame_store.sv). The ROMs are block RAM.
`default_nettype none

module machine (
    input  wire         clk,            // 31.528 MHz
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

    output logic [23:0] rgb,
    output logic        blank, hs, vs,
    output wire         aud_valid,
    output wire  [15:0] aud_l, aud_r,

    output logic        running
);
    localparam int HZ = 31_527_936;
    localparam logic [22:0] FILE = 23'h100000, EF_RAM = 23'h700000;

    // ---------------------------------------------------------------------
    // The file, up to 4 MB: more means that there is none, but the whole card.
    // What it is, its first bytes say, or, for a .d64, its size.

    localparam int MOST = 8192;         // sectors
    wire         loading, rom_valid, eof, mem_ready, b_done;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    logic [22:0] n;                     // bytes seen
    logic        ld_req, none;
    logic [22:0] ld_a;
    logic  [7:0] ld_d;
    wire         too_big = sectors > 28'(MOST);
    rom_reader #(.CLK_HZ(HZ), .GAP(24)) reader (
        .clk(clk), .rst(rst || !mem_ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(), .s_req(1'b0), .s_write(1'b0), .s_sec(4'd0), .s_done(),
        .s_err(), .s_idle(), .s_addr(9'd0), .s_we(1'b0), .s_wdata(8'd0), .rdata()
    );

    logic        c64, is_crt, is_tap, is_t64, old_tap;
    logic  [7:0] id1, id2;
    logic [23:0] tap_len;
    logic [22:0] t64_at;
    logic [15:0] t64_from, t64_to;
    wire         is_d64 = !none && !c64 && (sectors == 28'd342 || sectors == 28'd343 || sectors == 28'd384 || sectors == 28'd386);
    wire         is_prg = !none && !c64 && !is_d64;
    wire         new_file = !loading && !eof;
    wire         c_put;
    wire  [21:0] c_at;
    logic  [7:0] d_r;
    logic [19:0] res_t;                 // 33 ms of reset
    logic        f12_r;
    wire         f12, restore;
    always_ff @(posedge clk) begin
        if (b_done && !running)
            ld_req <= 0;
        d_r <= rom_data;
        if (new_file) begin
            n <= 0;                     // (also when it starts again)
            c64 <= 1;
            is_crt <= 0;
            is_tap <= 0;
            is_t64 <= 0;
        end else if (rom_valid && !too_big) begin
            n <= n + 1'b1;
            if (!is_crt) begin
                ld_req <= 1;
                ld_a <= FILE + n;
                ld_d <= rom_data;
            end
            case (n)
            23'h0: if (rom_data != "C") c64 <= 0;
            23'h1: if (rom_data != "6") c64 <= 0;
            23'h2: if (rom_data != "4") c64 <= 0;
            23'h3: is_tap <= c64 && rom_data == "-";
            23'h4: begin
                is_crt <= c64 && !is_tap && rom_data == "C";
                is_t64 <= c64 && !is_tap && rom_data != "C";
            end
            23'h0c: old_tap <= rom_data == 0;
            23'h10: tap_len[7:0] <= rom_data;
            23'h11: tap_len[15:8] <= rom_data;
            23'h12: tap_len[23:16] <= rom_data;
            23'h42: t64_from[7:0] <= rom_data;
            23'h43: t64_from[15:8] <= rom_data;
            23'h44: t64_to[7:0] <= rom_data;
            23'h45: t64_to[15:8] <= rom_data;
            23'h48: t64_at[7:0] <= rom_data;
            23'h49: t64_at[15:8] <= rom_data;
            23'h4a: t64_at[22:16] <= rom_data[6:0];
            23'h165a2: id1 <= rom_data;
            23'h165a3: id2 <= rom_data;
            default: ;
            endcase
        end
        if (c_put) begin
            ld_req <= 1;
            ld_a <= FILE + {1'b0, c_at};
            ld_d <= d_r;
        end
        if (loading && too_big)
            none <= 1;
        if ((none || eof) && !ld_req)
            running <= 1;
        f12_r <= f12;
        if (res_t != 0)
            res_t <= res_t - 1'b1;
        if (!running || reset_btn || (f12 && !f12_r))
            res_t <= '1;
        if (rst) begin
            running <= 0;
            none <= 0;
            ld_req <= 0;
        end
    end
    wire         pal_rst;
`ifdef VERILATOR
    assign       pal_rst = res_t[19:5] == '1;       // (no time for that)
`else
    assign       pal_rst = res_t != 0;
`endif

    // ---------------------------------------------------------------------
    // The machine's cycle, from 0 to 31

    logic  [4:0] cyc;
    logic        sys_rst, phi, cpu_bus, hold;
    wire         hold_want;
    wire         ba, aec, cpu_we;
    wire         en_cpu = cyc == 5'd31 && !hold;
    wire         cia_n = cyc == 5'd29, cia_p = cyc == 5'd0;
    wire         vic_data = cyc == 5'd15 || cyc == 5'd31, vic_pixel = cyc[1:0] == 2'd3;
    wire         io_wr = cyc == 5'd29 && cpu_we && cpu_bus && !hold;
    always_ff @(posedge clk) begin
        cyc <= cyc + 1'b1;
        if (cyc == 5'd31) begin
            sys_rst <= pal_rst;
            phi <= 0;
            cpu_bus <= 0;
        end
        if (cyc == 5'd15) begin
            phi <= 1;
            cpu_bus <= ba || cpu_we;
        end
        if (cyc == 5'd1)
            hold <= hold_want;
        if (rst) begin
            cyc <= 0;
            phi <= 0;
            sys_rst <= 1;
            cpu_bus <= 0;
            hold <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The CPU and its port at 0 and 1

    wire  [23:0] ca;
    wire  [15:0] a = ca[15:0];
    wire   [7:0] d;
    logic  [7:0] di;
    wire         rw, irq1, irq2, irq_v;
    logic  [7:0] pdir, pdat;
    wire         port = a[15:1] == 15'd0;
    wire         tape_play;
    wire   [7:0] pins = (pdat & pdir) | ({3'b000, !tape_play, 4'b0111} & ~pdir);
    assign cpu_we = !rw;
    T65 cpu (
        .Mode(2'b00), .BCD_en(1'b1), .Res_n(!sys_rst), .Enable(en_cpu), .Clk(clk), .Rdy(ba), .Abort_n(1'b1), .IRQ_n(irq1 && irq_v),
        .NMI_n(irq2 && !restore), .SO_n(1'b1), .R_W_n(rw), .Sync(), .EF(), .MF(), .XF(), .ML_n(), .VP_n(), .VDA(), .VPA(),
        .A(ca), .DI(!rw ? d : port ? (a[0] ? pins : pdir) : di), .DO(d), .Regs(), .DEBUG(), .NMI_ack()
    );
    always_ff @(posedge clk) begin
        if (en_cpu && !rw && port)
            if (a[0]) pdat <= d; else pdir <= d;
        if (sys_rst) begin
            pdir <= 0;
            pdat <= '1;
        end
    end
    wire         motor = !pins[5];

    // ---------------------------------------------------------------------
    // What is where: the PLA's work

    wire   [2:0] map = pins[2:0] | ~pdir[2:0];
    wire  [15:0] va;
    wire         game, exrom, ef_ram, one_chip;
    wire   [7:0] bank;
    wire         ultimax = exrom && !game;
    enum logic [3:0] {RAM, ROML, ROMH, EF, KERNAL, BASIC, CHARS, IO, OPEN} at;
    always_comb begin
        at = RAM;
        if (cpu_bus) begin
            case (a[15:12]) inside
            4'he, 4'hf: at = ultimax ? ROMH : !cpu_we && map[1] ? KERNAL : RAM;
            4'hd: at = ultimax || (map[2] && map[1:0] != 0) ? (ef_ram && a[11:8] == 4'hf ? EF : IO)
                     : map[1:0] != 0 && !cpu_we ? CHARS : RAM;
            4'ha, 4'hb: at = ultimax ? OPEN : !cpu_we && !exrom && !game && map[1] ? ROMH : !cpu_we && map[1:0] == 2'b11 ? BASIC : RAM;
            4'h8, 4'h9: at = ultimax ? ROML : !cpu_we && !exrom && map[1:0] == 2'b11 ? ROML : RAM;
            4'h0: ;
            default: if (ultimax) at = OPEN;
            endcase
        end else if (!ultimax && va[14:12] == 3'b001)
            at = CHARS;
        else if (ultimax && va[13:12] == 2'b11)
            at = ROMH;
    end
    wire  [15:0] sa = cpu_bus || !aec ? a : va;     // the bus's address
    wire         io = at == IO && cpu_bus && !hold;
    wire         s_vic = io && a[11:10] == 2'b00, s_sid = io && a[11:10] == 2'b01, s_col = io && a[11:10] == 2'b10;
    wire         s_cia1 = io && a[11:8] == 4'hc, s_cia2 = io && a[11:8] == 4'hd;
    wire         s_io1 = io && a[11:8] == 4'he, s_io2 = io && a[11:8] == 4'hf;

    logic  [7:0] kernal [0:8191];
    logic  [7:0] basic [0:8191];
    logic  [7:0] chars [0:4095];
    logic  [3:0] colour [0:1023];
    initial begin
        $readmemh("cache/kernal.hex", kernal);
        $readmemh("cache/basic.hex", basic);
        $readmemh("cache/chars.hex", chars);
    end
    logic  [7:0] kernal_q, basic_q, chars_q;
    logic  [3:0] col_q;
    always_ff @(posedge clk) begin
        kernal_q <= kernal[a[12:0]];
        basic_q <= basic[a[12:0]];
        chars_q <= chars[sa[11:0]];
        if (io_wr && s_col)
            colour[sa[9:0]] <= d[3:0];
        else
            col_q <= colour[sa[9:0]];
    end

    // The SDRAM: read in the middle of either half, written once a cycle
    wire         in_ram = at inside {RAM, ROML, ROMH, EF};
    wire  [22:0] ma = at == EF ? EF_RAM + 23'(a[7:0]) : at == ROML || at == ROMH ? FILE + {1'b0, bank, at == ROMH && !one_chip, sa[12:0]} : {7'd0, sa};
    wire         m_en = running && in_ram && !(cpu_bus && cpu_we) && ((cyc >= 5'd1 && cyc < 5'd15) || (cyc >= 5'd17 && cyc < 5'd31));
    wire         m_wr = cyc == 5'd28 && cpu_bus && cpu_we && !hold && (at == RAM || at == EF);
    wire   [7:0] ram_q, vic_q, sid_q, cia1_q, cia2_q;
    wire         ram_ok;
    logic  [7:0] vic_last;              // what the VIC-II read, still on the bus
    always_comb
        case (at)
        RAM, ROML, ROMH, EF: di = ram_q;
        KERNAL: di = kernal_q;
        BASIC: di = basic_q;
        CHARS: di = chars_q;
        IO:
            case (a[11:8]) inside
            [4'h0:4'h3]: di = vic_q;
            [4'h4:4'h7]: di = sid_q;
            [4'h8:4'hb]: di = {vic_last[7:4], col_q};
            4'hc: di = cia1_q;
            4'hd: di = cia2_q;
            default: di = vic_last;
            endcase
        default: di = vic_last;
        endcase
    wire   [7:0] vd = at == CHARS ? chars_q : ram_q;
    always_ff @(posedge clk)
        if (cyc == 5'd15)
            vic_last <= vd;

    // Port b: while loading, the file; then the picture, the starter, the drive and the
    // tape, one at a time
    wire         f_req, f_wr, s_req, s_wr, k_req, t_req;
    wire  [22:2] f_a;
    wire  [31:0] f_d, b_q;
    wire  [22:0] s_a, t_a;
    wire  [17:0] k_a;
    wire   [7:0] s_d;
    logic        b_on;
    logic  [1:0] who;
    logic  [7:0] byte_q;
    logic        b_req, b_wr;
    logic [22:0] b_a;
    always_comb begin
        b_wr = 0;
        case (who)
        2'd0: begin b_req = f_req; b_wr = f_wr; b_a = {f_a, 2'b00}; end
        2'd1: begin b_req = s_req; b_wr = s_wr; b_a = s_a; end
        2'd2: begin b_req = k_req; b_a = FILE + 23'(k_a); end
        default: begin b_req = t_req; b_a = FILE + t_a; end
        endcase
        if (!running) begin
            b_req = ld_req;
            b_wr = 1;
            b_a = ld_a;
        end else if (!b_on)
            b_req = 0;
        byte_q = b_q[{b_a[1:0], 3'b000} +: 8];
    end
    always_ff @(posedge clk) begin
        if (b_done)
            b_on <= 0;
        else if (!b_on && (f_req || s_req || k_req || t_req)) begin
            b_on <= 1;
            who <= f_req ? 2'd0 : s_req ? 2'd1 : k_req ? 2'd2 : 2'd3;
        end
        if (!running)
            b_on <= 0;
    end
    wire         words = running && who == 2'd0;
    sdram_ctl #(.CLK_HZ(HZ)) mem (
        .clk(clk), .rst(rst), .ready(mem_ready),
        .en(m_en), .a(ma), .wr(m_wr), .d(port ? vic_last : d), .q(ram_q), .ok(ram_ok),
        .b_req(b_req), .b_wr(b_wr), .b_a(b_a[22:2]), .b_be(words ? 4'hf : 4'b0001 << b_a[1:0]),
        .b_d(words ? f_d : {4{running ? s_d : ld_d}}), .b_q(b_q), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    cart cartridge (
        .clk(clk), .rst(sys_rst), .clear(new_file), .on(is_crt && !none), .load(rom_valid && !too_big), .n(n), .d_in(rom_data),
        .put(c_put), .at(c_at), .io1(s_io1), .io2(s_io2), .wr(io_wr), .rd(cyc == 5'd29 && !cpu_we), .a(a[7:0]), .d(d),
        .bank(bank), .game(game), .exrom(exrom), .same(one_chip), .ram(ef_ram)
    );

    // ---------------------------------------------------------------------
    // The two 6526s: keyboard, joysticks, the serial bus, the VIC-II's bank

    wire   [7:0] pa1_i, pb1_i, pa1_o, pb1_o, pa2_o, pb2_o, pb2_t;
    logic  [7:0] pa2_i;
    logic        tod;
    logic [18:0] tod_t;
    wire         dr_clk, dr_data, dr_rom, tape_out;
    wire         bus_clk = !pa2_o[4] && dr_clk, bus_data = !pa2_o[5] && dr_data;
    always_ff @(posedge clk) begin
        tod_t <= tod_t == 0 ? 19'(HZ / 100 - 1) : tod_t - 1'b1;      // 50 Hz
        if (tod_t == 0)
            tod <= !tod;
        if (cyc == 5'd9)
            pa2_i[7:6] <= {bus_data, bus_clk};
        if (rst) begin
            tod <= 0;
            tod_t <= 0;
        end
        pa2_i[5:0] <= '1;
    end
    mos6526 cia1 (
        .mode(1'b0), .clk(clk), .phi2_p(cia_p), .phi2_n(cia_n), .res_n(!sys_rst), .cs_n(!s_cia1), .rw(rw), .rs(a[3:0]),
        .db_in(d), .db_out(cia1_q), .pa_in(pa1_i), .pa_out(pa1_o), .pa_oe(), .pb_in(pb1_i), .pb_out(pb1_o), .pb_oe(),
        .flag_n(tape_out), .pc_n(), .tod(tod), .sp_in(1'b1), .sp_out(), .cnt_in(1'b1), .cnt_out(), .irq_n(irq1)
    );
    mos6526 cia2 (
        .mode(1'b0), .clk(clk), .phi2_p(cia_p), .phi2_n(cia_n), .res_n(!sys_rst), .cs_n(!s_cia2), .rw(rw), .rs(a[3:0]),
        .db_in(d), .db_out(cia2_q), .pa_in(pa2_i & pa2_o), .pa_out(pa2_o), .pa_oe(), .pb_in(pb2_o | ~pb2_t), .pb_out(pb2_o), .pb_oe(pb2_t),
        .flag_n(1'b1), .pc_n(), .tod(tod), .sp_in(1'b1), .sp_out(), .cnt_in(1'b1), .cnt_out(), .irq_n(irq2)
    );
    // (switching from bank 1 to 2 or back goes by way of 3 for a cycle)
    logic  [1:0] vb;
    always_ff @(posedge clk)
        if (!phi && vic_data)
            vb <= ~pa2_o[1:0];
    assign va[15:14] = (vb ^ ~pa2_o[1:0]) == 2'b11 && pa2_o[0] != pa2_o[1] ? 2'b11 : ~pa2_o[1:0];

    wire         rin_valid;
    wire  [47:0] rin_rpt;
    wire   [7:0] key;
    wire         k_first, k_last;
    wire  [11:0] joy1, joy2;
    remote_kbd #(.CLK_HZ(HZ)) kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    hid_scan hid (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .key(key), .first(k_first), .last(k_last), .joy1(joy1), .joy2(joy2)
    );
    c64_keys keys (
        .clk(clk), .rst(rst), .key(key), .first(k_first), .last(k_last), .pad1(joy1), .pad2(joy2),
        .pa(pa1_o), .pb(pb1_o), .pa_in(pa1_i), .pb_in(pb1_i), .restore(restore), .f12(f12)
    );

    // ---------------------------------------------------------------------
    // Starting programs, the drive, the tape

    // The KERNAL waits for a key when it writes 0 to 00cc, the cursor's switch, with STA 00cc:
    // the CPU's cycle before that reads the address. (Memory is cleared in other ways.)
    logic        s_idle, s_typing, cc;
    wire         s_done, k_done, t_done, t_over;
    always_ff @(posedge clk) begin
        if (en_cpu)
            cc <= rw && di == 8'hcc && at == KERNAL;
        s_idle <= m_wr && a == 16'h00cc && cc && d == 0;
        s_typing <= m_wr && a == 16'h00cc && cc && d != 0;
    end
    assign s_done = b_done && who == 2'd1 && b_on, k_done = b_done && who == 2'd2 && b_on, t_done = b_done && who == 2'd3 && b_on;
    starter #(.FILE(FILE)) start (
        .clk(clk), .rst(sys_rst || !running), .prg(is_prg), .t64(is_t64), .d64(is_d64), .tap(is_tap), .drive(dr_rom), .size({sectors[13:0], 9'd0}),
        .t64_at(t64_at), .t64_from(t64_from), .t64_to(t64_to), .idle(s_idle), .typing(s_typing),
        .hold(hold_want), .play(tape_play), .req(s_req), .wr(s_wr), .a(s_a), .d(s_d), .q(byte_q), .done(s_done)
    );
    drive #(.CLK_HZ(HZ)) floppy (
        .clk(clk), .rst(sys_rst || !running), .disk(is_d64), .id1(id1), .id2(id2), .atn(!pa2_o[3]), .sclk(bus_clk), .sdata(bus_data),
        .sclk_out(dr_clk), .sdata_out(dr_data), .present(dr_rom), .req(k_req), .a(k_a), .q(byte_q), .done(k_done)
    );
    tape recorder (
        .clk(clk), .rst(sys_rst || !running), .ce(cyc == 5'd0), .go(tape_play && motor), .old(old_tap), .size(tap_len[22:0] + 23'h14),
        .req(t_req), .a(t_a), .q(byte_q), .done(t_done), .out(tape_out), .over(t_over)
    );

    // ---------------------------------------------------------------------
    // Sound

    wire signed [17:0] sid_out;
    sid sound (
        .clk(clk), .rst(sys_rst), .ce(cyc == 5'd0), .wr(io_wr && s_sid), .rd(cyc == 5'd29 && s_sid && !cpu_we), .a(a[4:0]), .d(d), .q(sid_q),
        .out(sid_out)
    );
    audio48 audio (
        .clk(clk), .rst(rst || !running), .l(sid_out[17:2]), .r(sid_out[17:2]),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );

    // ---------------------------------------------------------------------
    // Picture

    logic  [7:0] vic_bus;
    always_ff @(posedge clk)
        if (phi)
            vic_bus <= cpu_we && s_vic ? d : 8'hff;
    wire   [3:0] dot, o_q;
    wire   [9:0] x;
    wire   [8:0] y;
    logic  [8:0] y_r;
    video_vicii_656x #(.registeredAddress(1), .emulateRefresh(1), .emulateLightpen(1), .emulateGraphics(1)) vic (
        .clk(clk), .phi(phi), .enaData(vic_data), .enaPixel(vic_pixel), .baSync(1'b0), .ba(ba), .ba_dma(),
        .mode6569(1'b1), .mode6567old(1'b0), .mode6567R8(1'b0), .mode6572(1'b0), .turbo_en(1'b0), .turbo_state(), .variant(2'b00),
        .reset(sys_rst), .cs(s_vic), .we(cpu_we), .lp_n(pb1_i[4]), .aRegisters(a[5:0]), .diRegisters(d),
        .di(aec ? vd : vic_bus), .diColor(aec ? col_q : di[3:0]), .do_(vic_q), .vicAddr(va[13:0]), .irq_n(irq_v),
        .hSync(), .vSync(), .colorIndex(dot), .debugX(x), .debugY(y), .vicRefresh(), .addrValid(aec)
    );

    // 320 x 240 of it: the text's columns and 20 lines above and below
    localparam int X0 = 27, Y0 = 31;
    wire         frame = y != y_r && y == 9'(Y0 - 1), line = y != y_r;
    wire         o_blank, o_hs, o_vs;
    logic  [1:0] seen;                  // frames since the start: the first isn't complete
    logic  [1:0] show_s;
    always_ff @(posedge clk) begin
        y_r <= y;
        if (frame && seen != '1)
            seen <= seen + 1'b1;
        if (!running)
            seen <= 0;
    end
    frame_store store (
        .clk(clk), .rst(rst || !running), .frame(frame), .line(line), .ce(vic_pixel), .de(x >= 10'(X0) && x < 10'(X0 + 320)), .dot(dot),
        .b_req(f_req), .b_wr(f_wr), .b_a(f_a), .b_d(f_d), .b_q(b_q), .b_done(b_done && words && b_on),
        .px(px), .px_rst(px_rst), .q(o_q), .blank(o_blank), .hs(o_hs), .vs(o_vs)
    );
    // (Philip Timmermann's measurements of a PAL machine)
    function automatic logic [23:0] shade(input logic [3:0] c);
        case (c)
        4'd1: shade = 24'hffffff;  4'd2: shade = 24'h68372b;  4'd3: shade = 24'h70a4b2;  4'd4: shade = 24'h6f3d86;
        4'd5: shade = 24'h588d43;  4'd6: shade = 24'h352879;  4'd7: shade = 24'hb8c76f;  4'd8: shade = 24'h6f4f25;
        4'd9: shade = 24'h433900;  4'd10: shade = 24'h9a6759; 4'd11: shade = 24'h444444; 4'd12: shade = 24'h6c6c6c;
        4'd13: shade = 24'h9ad284; 4'd14: shade = 24'h6c5eb5; 4'd15: shade = 24'h959595; default: shade = 24'h000000;
        endcase
    endfunction
    always_ff @(posedge px) begin
        show_s <= {show_s[0], seen == '1};
        rgb <= !show_s[1] || o_blank ? 24'd0 : shade(o_q);
        blank <= o_blank;
        hs <= o_hs;
        vs <= o_vs;
    end
endmodule

`default_nettype wire
