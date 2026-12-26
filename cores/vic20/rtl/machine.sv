// A VIC-20 (PAL), without the board: CPU, VIC, two 6522s, 5 KB of RAM and what is in the
// expansion port; a file from the SD card as a program, a disk in a drive, a tape or a cartridge.
//
// All on one clock of 31.035 MHz, 28 for a cycle of the machine: the VIC has the memory in
// the first 11, then the starter, the CPU from 16 on. What the VIC can see is block RAM, as
// are the ROMs; the SDRAM has the expansion port's 64 KB from 0 on, the file at 100000, the
// pictures for the output at 7c0000 (frame_store.sv).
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
    localparam int HZ = 31_035_326;
    localparam logic [22:0] FILE = 23'h100000;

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

    logic        c64, is_tap, is_t64, old_tap;
    logic  [7:0] id1, id2;
    logic [23:0] tap_len;
    logic [22:0] t64_at;
    logic [15:0] t64_from, t64_to;
    wire         is_cart;
    wire         is_d64 = !none && !c64 && (sectors == 28'd342 || sectors == 28'd343 || sectors == 28'd384 || sectors == 28'd386);
    wire         is_prg = !none && !c64 && !is_d64 && !is_cart;
    wire         new_file = !loading && !eof;
    wire         i_ready, i_req, i_wr;
    wire  [22:0] i_a;
    wire   [7:0] i_d;
    logic [19:0] res_t;                 // 34 ms of reset
    logic        f10_r, f12_r;
    logic  [1:0] ram;                   // the expansion: none, 3 KB, all
    wire   [1:0] ram_want;
    wire         f10, f12, restore;
    always_ff @(posedge clk) begin
        if (b_done && !running)
            ld_req <= 0;
        if (new_file) begin
            n <= 0;                     // (also when it starts again)
            c64 <= 1;
            is_tap <= 0;
            is_t64 <= 0;
        end else if (rom_valid && !too_big) begin
            n <= n + 1'b1;
            ld_req <= 1;
            ld_a <= FILE + n;
            ld_d <= rom_data;
            case (n)
            23'h0: if (rom_data != "C") c64 <= 0;
            23'h1: if (rom_data != "6") c64 <= 0;
            23'h2: if (rom_data != "4") c64 <= 0;
            23'h3: is_tap <= c64 && rom_data == "-";
            23'h4: is_t64 <= c64 && !is_tap;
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
        if (loading && too_big)
            none <= 1;
        if (none || i_ready)
            running <= 1;
        f10_r <= f10;
        f12_r <= f12;
        if (res_t != 0)
            res_t <= res_t - 1'b1;
        if (!running || reset_btn || (f12 && !f12_r) || (f10 && !f10_r))
            res_t <= '1;
        if (!running)
            ram <= none ? 2'd0 : ram_want;
        else if (f10 && !f10_r)
            ram <= ram == 2'd2 ? 2'd0 : ram + 1'b1;
        if (rst) begin
            running <= 0;
            none <= 0;
            ld_req <= 0;
        end
    end
    wire   [4:0] blocks;
    wire         cart_on = is_cart && !none;
    insert #(.FILE(FILE)) inserted (
        .clk(clk), .rst(rst), .clear(new_file), .load(rom_valid && !too_big), .n(n), .b(rom_data), .other(c64), .d64(is_d64),
        .sectors(sectors[13:0]), .go(eof && !ld_req && !none), .ready(i_ready), .cart(is_cart), .blocks(blocks), .ram(ram_want),
        .req(i_req), .wr(i_wr), .a(i_a), .d(i_d), .q(byte_q), .done(b_done && !running)
    );
    wire         pal_rst;
`ifdef VERILATOR
    assign       pal_rst = res_t[19:5] == '1;       // (no time for that)
`else
    assign       pal_rst = res_t != 0;
`endif

    // ---------------------------------------------------------------------
    // The machine's cycle, from 0 to 27, and the CPU

    logic  [4:0] cyc;
    logic        sys_rst, hold;
    wire         hold_want;
    wire         en_cpu = cyc == 5'd27 && !hold;
    always_ff @(posedge clk) begin
        cyc <= cyc == 5'd27 ? 5'd0 : cyc + 1'b1;
        if (cyc == 5'd27)
            sys_rst <= pal_rst;
        if (cyc == 5'd1)
            hold <= hold_want;
        if (rst) begin
            cyc <= 0;
            sys_rst <= 1;
            hold <= 0;
        end
    end

    wire  [23:0] ca;
    wire  [15:0] a = ca[15:0];
    wire   [7:0] d;
    logic  [7:0] di;
    wire         rw, irq1, irq2;
    wire         cpu_we = !rw;
    T65 cpu (
        .Mode(2'b00), .BCD_en(1'b1), .Res_n(!sys_rst), .Enable(en_cpu), .Clk(clk), .Rdy(1'b1), .Abort_n(1'b1), .IRQ_n(!irq2),
        .NMI_n(!irq1), .SO_n(1'b1), .R_W_n(rw), .Sync(), .EF(), .MF(), .XF(), .ML_n(), .VP_n(), .VDA(), .VPA(),
        .A(ca), .DI(!rw ? d : di), .DO(d), .Regs(), .DEBUG(), .NMI_ack()
    );

    // ---------------------------------------------------------------------
    // What is where

    enum logic [2:0] {RAM, PORT, CHARS, IO, BASIC, KERNAL, OPEN} at;
    wire         big;
    wire         all = ram == 2'd2 || big;
    always_comb
        case (a[15:13])
        3'd0: at = a[12] || a[11:10] == 0 ? RAM : !cart_on && (ram != 0) ? PORT : OPEN;
        3'd1: at = (cart_on ? blocks[1] : all) ? PORT : OPEN;
        3'd2: at = (cart_on ? blocks[2] : all) ? PORT : OPEN;
        3'd3: at = (cart_on ? blocks[3] : all) ? PORT : OPEN;
        3'd4: at = a[12] ? IO : CHARS;
        3'd5: at = (cart_on ? blocks[4] : all) ? PORT : OPEN;
        3'd6: at = BASIC;
        default: at = KERNAL;
        endcase
    wire         io = at == IO && !hold;
    wire         s_vic = io && a[11:8] == 4'h0, s_via = io && a[11:10] == 2'b00 && a[9:8] != 0, s_col = io && a[11:10] == 2'b01;
    wire         s_v1 = s_via && a[4], s_v2 = s_via && a[5];

    // The starter's accesses go to the RAM or the expansion port, as the CPU's would
    wire         s_req, s_wr, s_done;
    wire  [22:0] s_a;
    wire   [7:0] s_d;
    wire         s_in = s_req && s_a[22:13] == 0 && (s_a[12] || s_a[11:10] == 0);
    logic        s_go, s_ok;            // (one that comes while its time is running waits for the next)

    logic  [7:0] kernal [0:8191];
    logic  [7:0] basic [0:8191];
    logic  [7:0] chars [0:4095];
    logic  [7:0] low [0:5119];
    logic  [3:0] colour [0:1023];
    initial begin
        $readmemh("cache/kernal.hex", kernal);
        $readmemh("cache/basic.hex", basic);
        $readmemh("cache/chars.hex", chars);
    end
    wire  [13:0] va;
    wire   [9:0] vca;
    wire         early = cyc < 5'd11, mid = cyc >= 5'd11 && cyc < 5'd16;
    wire  [12:0] la = early ? va[12:0] : mid ? s_a[12:0] : a[12:0];
    wire         ram_we = (cyc == 5'd13 && s_go && s_wr) || (cyc == 5'd26 && at == RAM && cpu_we && !hold);
    wire         col_we = cyc == 5'd26 && s_col && cpu_we;
    wire   [9:0] cola = early ? vca : a[9:0];
    logic  [7:0] kernal_q, basic_q, chars_q, low_q;
    logic  [3:0] col_q;
    always_ff @(posedge clk) begin
        kernal_q <= kernal[a[12:0]];
        basic_q <= basic[a[12:0]];
        chars_q <= chars[la[11:0]];
        if (ram_we)
            low[la[12] ? {1'b0, la[11:0]} : {3'b100, la[9:0]}] <= mid ? s_d : d;
        else
            low_q <= low[la[12] ? {1'b0, la[11:0]} : {3'b100, la[9:0]}];
        if (col_we)
            colour[cola] <= d[3:0];
        else
            col_q <= colour[cola];
    end

    // What the VIC sees: the characters, the RAM; elsewhere what was on its bus last, as the
    // CPU sees it too where nothing answers
    wire         vic_reads;
    logic  [7:0] v_last, c_last;
    logic  [3:0] v_high;
    logic  [7:0] vd;
    always_comb
        if (!va[13])
            vd = !va[12] ? chars_q : va[11:10] == 2'b01 ? {v_last[7:4], col_q} : {v_last[7:4], v_last[3:0] & v_high};
        else
            vd = va[12] || va[11:10] == 0 ? low_q : {v_last[7:4], v_last[3:0] & v_high};
    wire   [7:0] vic_q, via1_q, via2_q, port_q;
    always_comb
        case (at)
        RAM: di = low_q;
        PORT: di = port_q;
        CHARS: di = chars_q;
        BASIC: di = basic_q;
        KERNAL: di = kernal_q;
        IO: di = s_vic ? vic_q : s_col ? {v_last[7:4], col_q} : s_v1 || s_v2 ? (s_v1 ? via1_q : 8'hff) & (s_v2 ? via2_q : 8'hff) : v_last;
        default: di = c_last;
        endcase
    always_ff @(posedge clk) begin
        if (cyc == 5'd10 && vic_reads) begin
            v_last <= vd;
            v_high <= col_q;
        end
        if (en_cpu) begin
            c_last <= rw ? di : d;
            if (io)
                v_last <= rw ? di : d;
        end
        if (cyc == 5'd11)
            s_go <= s_in;
        s_ok <= cyc == 5'd14 && s_go;
    end

    // The SDRAM: the expansion port, and port b: while loading, the file; then the picture,
    // the starter, the drive and the tape, one at a time
    wire         m_en = running && at == PORT && rw && cyc >= 5'd2;
    wire         m_wr = cyc == 5'd17 && at == PORT && cpu_we && !hold && !cart_on;
    wire         ram_ok;
    wire         f_req, f_wr, k_req, t_req;
    wire  [22:2] f_a;
    wire  [31:0] f_d, b_q;
    wire  [22:0] t_a;
    wire  [17:0] k_a;
    logic        b_on;
    logic  [1:0] who;
    logic  [7:0] byte_q;
    logic        b_req, b_wr;
    logic [22:0] b_a;
    wire         sx_req = s_req && !s_in;
    always_comb begin
        b_wr = 0;
        case (who)
        2'd0: begin b_req = f_req; b_wr = f_wr; b_a = {f_a, 2'b00}; end
        2'd1: begin b_req = sx_req; b_wr = s_wr; b_a = s_a; end
        2'd2: begin b_req = k_req; b_a = FILE + 23'(k_a); end
        default: begin b_req = t_req; b_a = FILE + t_a; end
        endcase
        if (!running) begin
            b_req = ld_req || i_req;
            b_wr = ld_req || i_wr;
            b_a = ld_req ? ld_a : i_a;
        end else if (!b_on)
            b_req = 0;
        byte_q = b_q[{b_a[1:0], 3'b000} +: 8];
    end
    always_ff @(posedge clk) begin
        if (b_done)
            b_on <= 0;
        else if (!b_on && (f_req || sx_req || k_req || t_req)) begin
            b_on <= 1;
            who <= f_req ? 2'd0 : sx_req ? 2'd1 : k_req ? 2'd2 : 2'd3;
        end
        if (!running)
            b_on <= 0;
    end
    wire         words = running && who == 2'd0;
    sdram_ctl #(.CLK_HZ(HZ)) mem (
        .clk(clk), .rst(rst), .ready(mem_ready),
        .en(m_en), .a({7'd0, a}), .wr(m_wr), .d(d), .q(port_q), .ok(ram_ok),
        .b_req(b_req), .b_wr(b_wr), .b_a(b_a[22:2]), .b_be(words ? 4'hf : 4'b0001 << b_a[1:0]),
        .b_d(words ? f_d : {4{running ? s_d : ld_req ? ld_d : i_d}}), .b_q(b_q), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    // ---------------------------------------------------------------------
    // The two 6522s: the serial bus, joystick, keyboard, tape

    wire   [7:0] pa1_o, pa1_t, pb1_o, pb1_t, pa2_o, pa2_t, pb2_o, pb2_t, key_a, key_b;
    wire         mot_o, mot_t, clk_o, clk_t, dat_o, dat_t, x1_o, x1_t, y1_o, y1_t, x2_o, x2_t;
    wire   [3:0] stick_n;
    wire         tape_play, tape_out, dr_clk, dr_data;
    // A pin that nobody drives is high; what leads to the bus is inverted on the way
    wire         motor = !(mot_o | !mot_t);
    wire   [7:0] pa1 = pa1_o | ~pa1_t;
    wire         atn = !pa1[7];
    wire         bus_clk = !(clk_o | !clk_t) && dr_clk, bus_data = !(dat_o | !dat_t) && dr_data;
    via6522 v1 (
        .clock(clk), .rising(cyc == 5'd13), .falling(cyc == 5'd27), .reset(sys_rst), .addr(a[3:0]), .wen(cpu_we && s_v1), .ren(rw && s_v1),
        .data_in(d), .data_out(via1_q),
        .port_a_o(pa1_o), .port_a_t(pa1_t), .port_a_i(pa1 & {1'b1, !tape_play, stick_n, bus_data, bus_clk}),
        .port_b_o(pb1_o), .port_b_t(pb1_t), .port_b_i(pb1_o | ~pb1_t),
        .ca1_i(!restore), .ca2_o(mot_o), .ca2_t(mot_t), .ca2_i(mot_o | !mot_t),
        .cb1_o(x1_o), .cb1_t(x1_t), .cb1_i(x1_o | !x1_t), .cb2_o(y1_o), .cb2_t(y1_t), .cb2_i(y1_o | !y1_t), .irq(irq1)
    );
    via6522 v2 (
        .clock(clk), .rising(cyc == 5'd13), .falling(cyc == 5'd27), .reset(sys_rst), .addr(a[3:0]), .wen(cpu_we && s_v2), .ren(rw && s_v2),
        .data_in(d), .data_out(via2_q),
        .port_a_o(pa2_o), .port_a_t(pa2_t), .port_a_i(key_a),
        .port_b_o(pb2_o), .port_b_t(pb2_t), .port_b_i(key_b),
        .ca1_i(tape_out), .ca2_o(clk_o), .ca2_t(clk_t), .ca2_i(clk_o | !clk_t),
        .cb1_o(x2_o), .cb1_t(x2_t), .cb1_i(x2_o | !x2_t), .cb2_o(dat_o), .cb2_t(dat_t), .cb2_i(dat_o | !dat_t), .irq(irq2)
    );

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
    vic_keys keys (
        .clk(clk), .rst(rst), .key(key), .first(k_first), .last(k_last), .pad1(joy1), .pad2(joy2),
        .pa(pa2_o | ~pa2_t), .pb(pb2_o | ~pb2_t), .pa_in(key_a), .pb_in(key_b), .stick_n(stick_n), .restore(restore), .f10(f10), .f12(f12)
    );

    // ---------------------------------------------------------------------
    // Starting programs, the drive, the tape

    // The KERNAL waits for a key when it writes 0 to 00cc, the cursor's switch, with STA cc:
    // the CPU's cycle before that reads the address. (Memory is cleared in other ways.)
    logic        s_idle, s_typing, cc;
    wire         k_done, t_done;
    wire         cc_wr = cyc == 5'd26 && cpu_we && !hold && a == 16'h00cc && cc;
    always_ff @(posedge clk) begin
        if (en_cpu)
            cc <= rw && di == 8'hcc && at == KERNAL;
        s_idle <= cc_wr && d == 0;
        s_typing <= cc_wr && d != 0;
    end
    assign s_done = s_ok || (b_done && who == 2'd1 && b_on);
    assign k_done = b_done && who == 2'd2 && b_on, t_done = b_done && who == 2'd3 && b_on;
    starter #(.FILE(FILE)) start (
        .clk(clk), .rst(sys_rst || !running), .prg(is_prg), .t64(is_t64), .d64(is_d64), .tap(is_tap), .size({sectors[13:0], 9'd0}),
        .t64_at(t64_at), .t64_from(t64_from), .t64_to(t64_to), .idle(s_idle), .typing(s_typing),
        .hold(hold_want), .play(tape_play), .big(big), .req(s_req), .wr(s_wr), .a(s_a), .d(s_d), .q(s_in ? low_q : byte_q), .done(s_done)
    );
    drive #(.CLK_HZ(HZ)) floppy (
        .clk(clk), .rst(sys_rst || !running), .disk(is_d64), .id1(id1), .id2(id2), .atn(atn), .sclk(bus_clk), .sdata(bus_data),
        .sclk_out(dr_clk), .sdata_out(dr_data), .present(), .req(k_req), .a(k_a), .q(byte_q), .done(k_done)
    );
    tape recorder (
        .clk(clk), .rst(sys_rst || !running), .ce(cyc == 5'd0), .go(tape_play && motor), .old(old_tap), .size(tap_len[22:0] + 23'h14),
        .req(t_req), .a(t_a), .q(byte_q), .done(t_done), .out(tape_out), .over()
    );

    // ---------------------------------------------------------------------
    // Picture and sound

    wire         dot_ce, line, american;
    wire   [3:0] dot, o_q;
    wire   [8:0] x, y;
    wire  [14:0] sound;
    vic6561 vic (
        .clk(clk), .rst(sys_rst), .ph(cyc), .va(va), .ca(vca), .fetch(vic_reads), .vd(vd), .cd(col_q),
        .wr(s_vic && cpu_we), .a(a[3:0]), .d(d), .q(vic_q),
        .dot_ce(dot_ce), .dot(dot), .x(x), .y(y), .line(line), .american(american), .sound(sound)
    );
    audio48 #(.LP(11)) audio (
        .clk(clk), .rst(rst || !running), .l({1'b0, sound}), .r({1'b0, sound}),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );

    // 213 x 240 of it, each dot three wide: the text's 176 x 184 in the middle
    logic  [8:0] x0, y0;
    logic        line_r;
    wire         frame = line_r && y == y0 - 9'd1;
    wire         o_blank, o_hs, o_vs;
    logic  [1:0] seen;                  // frames since the start: the first isn't complete
    logic  [1:0] show_s;
    always_ff @(posedge clk) begin
        line_r <= line;                 // (y is there)
        if (frame) begin
            x0 <= american ? 9'd2 : 9'd30;
            if (seen != '1)
                seen <= seen + 1'b1;
        end
        if (line_r && y == 9'd300)
            y0 <= american ? 9'd22 : 9'd48;
        if (!running) begin
            seen <= 0;
            x0 <= 9'd30;
            y0 <= 9'd48;
        end
    end
    frame_store #(.TRIPLE(1)) store (
        .clk(clk), .rst(rst || !running), .frame(frame), .line(line_r), .ce(dot_ce), .de(x >= x0 && x < x0 + 9'd216), .dot(dot),
        .b_req(f_req), .b_wr(f_wr), .b_a(f_a), .b_d(f_d), .b_q(b_q), .b_done(b_done && words && b_on),
        .px(px), .px_rst(px_rst), .q(o_q), .blank(o_blank), .hs(o_hs), .vs(o_vs)
    );
    // (VICE's: the levels and angles of a PAL machine's colours)
    function automatic logic [23:0] shade(input logic [3:0] c);
        case (c)
        default: shade = 24'h000000;  4'd1: shade = 24'hffffff;  4'd2: shade = 24'h722d1a;  4'd3: shade = 24'h8dd2e5;
        4'd4: shade = 24'h923f85;  4'd5: shade = 24'h6dc07a;  4'd6: shade = 24'h382599;  4'd7: shade = 24'hcfe26e;
        4'd8: shade = 24'h96692b;  4'd9: shade = 24'hd4b384;  4'd10: shade = 24'hcd998b;  4'd11: shade = 24'hb9edfb;
        4'd12: shade = 24'hdd9fd3;  4'd13: shade = 24'hb1f0bb;  4'd14: shade = 24'h9789e1;  4'd15: shade = 24'heffda6;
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
