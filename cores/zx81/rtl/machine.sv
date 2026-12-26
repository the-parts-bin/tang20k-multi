// The ZX81 with a 16 KB RAM pack, or a ZX80 with the same, without the board: CPU, memory,
// keys, a sound chip as the ZON X-81 has it, and tape files.
//
// All on one clock of 26 MHz, eight for one of the CPU's. The memory is block RAM; the
// SDRAM only has the pictures for the output (frame_store.sv).
//
// A file (.p, .p81, .o) waits in block RAM until the ROM's LOAD wants to listen to the tape;
// then it is copied while the CPU waits in a loop. LOAD itself gets typed here.
`default_nettype none

module machine (
    input  wire         clk,            // 26 MHz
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
    // ---------------------------------------------------------------------
    // The file. Its first byte tells what it is: a .p's is 0, a .o's ff, a .p81's a
    // character of its name, whose last one has bit 7 set. More than 16 KB are none (but
    // the whole card)

    wire         loading, rom_valid, eof, mem_ready;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    logic  [7:0] tape [0:16383];
    logic  [7:0] tape_q;
    logic [14:0] n;                     // bytes of it
    logic [13:0] t_at;
    logic        some, name, none, zx80, f5_r;
    wire         f5;
    wire         too_big = sectors > 28'd33;
    rom_reader #(.CLK_HZ(26_000_000)) reader (
        .clk(clk), .rst(rst || !mem_ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(), .s_req(1'b0), .s_write(1'b0), .s_sec(4'd0), .s_done(),
        .s_err(), .s_idle(), .s_addr(9'd0), .s_we(1'b0), .s_wdata(8'd0), .rdata()
    );
    wire         is_name = !some ? rom_data != 8'h00 && rom_data < 8'hc0 : name;
    always_ff @(posedge clk) begin
        if (rom_valid && !is_name && !n[14])
            tape[n[13:0]] <= rom_data;
        tape_q <= tape[t_at];
    end

    logic [19:0] res_t;                 // 40 ms of reset
    always_ff @(posedge clk) begin
        if (!loading && !eof) begin
            n <= 0;
            some <= 0;
            name <= 0;
        end else if (rom_valid) begin
            some <= 1;
            if (!some)
                zx80 <= rom_data >= 8'hc0;
            name <= is_name && !rom_data[7];
            if (!is_name && !n[14])
                n <= n + 1'b1;
        end
        if (loading && too_big)
            none <= 1;
        if (none || eof)
            running <= 1;
        f5_r <= f5;
        if (res_t != 0)
            res_t <= res_t - 1'b1;
        if (!running || reset_btn || (f5 && !f5_r))
            res_t <= '1;
        if (none)
            zx80 <= 0;
        if (rst) begin
            running <= 0;
            none <= 0;
            zx80 <= 0;
        end
    end
    wire         have = !none && n != 0;
`ifdef VERILATOR
    wire         cpu_rst = res_t[19:4] == '1;       // (no time for that)
`else
    wire         cpu_rst = res_t != 0;
`endif

    // ---------------------------------------------------------------------
    // The CPU

    logic  [2:0] ph;
    wire         cen_p = ph == 3'd0, cen_n = ph == 3'd4, dot_ce = ph[1:0] == 2'd0;
    always_ff @(posedge clk)
        ph <= rst ? 3'd0 : ph + 1'b1;
    wire  [15:0] a;
    wire   [7:0] d, mem_q;
    logic  [7:0] di;
    wire         m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, halt_n, nmi_n, wait_n, nop;
    T80pa cpu (
        .RESET_n(!cpu_rst), .CLK(clk), .CEN_p(cen_p), .CEN_n(cen_n), .WAIT_n(wait_n), .INT_n(a[6]), .NMI_n(nmi_n),
        .BUSRQ_n(1'b1), .M1_n(m1_n), .MREQ_n(mreq_n), .IORQ_n(iorq_n), .RD_n(rd_n), .WR_n(wr_n), .RFSH_n(rfsh_n),
        .HALT_n(halt_n), .BUSAK_n(), .OUT0(1'b0), .A(a), .DI(di), .DO(d)
    );
    wire         kbd = !iorq_n && !rd_n && m1_n && !a[0];
    logic        io_wr_r;
    wire         io_wr = !iorq_n && !wr_n;
    wire         wr_now = io_wr && !io_wr_r;
    always_ff @(posedge clk)
        io_wr_r <= io_wr;

    // ---------------------------------------------------------------------
    // Memory: ROM 0-1fff, 8 KB of RAM 2000-3fff (which has character sets for some
    // programs), 16 KB 4000-7fff; the whole again from 8000 on. During a refresh the ROM and
    // the lower RAM have the character's row

    logic  [7:0] rom [0:12287];         // the ZX81's, and from 2000 on the ZX80's
    logic  [7:0] low [0:8191];
    logic  [7:0] ram [0:16383];
    initial $readmemh("cache/zx81_rom.hex", rom);
    logic  [7:0] rom_q, low_q, ram_q, ch;
    logic        copying, copy_wr;
    logic [13:0] copy_a;
    logic  [2:0] row;
    wire  [12:0] ca = rfsh_n ? a[12:0] : {a[12:9] + 4'(a[13] && ch[7] && a[8]), ch[5:0], row};
    wire         wr = !mreq_n && !wr_n;
    wire         ram_we = copying ? copy_wr : wr && a[14];
    wire  [13:0] ram_a = copying ? copy_a : a[13:0];
    wire   [7:0] ram_d = copying ? tape_q : d;
    always_ff @(posedge clk) begin
        rom_q <= rom[zx80 ? {2'b10, ca[11:0]} : {1'b0, ca}];
        if (wr && !a[14] && a[13])
            low[a[12:0]] <= d;
        low_q <= low[ca];
        if (ram_we)
            ram[ram_a] <= ram_d;
        ram_q <= ram[ram_a];
    end
    assign mem_q = a[14] ? ram_q : a[13] ? low_q : zx80 && a[12] ? 8'hff : rom_q;

    // LOAD: from 0347 (ZX80: 0207) on the CPU finds a loop here instead, until all is there:
    // xor a; nop / scf; jr nc, -3; jp 0207 (ZX80: 0203)
    logic        m1_r, copied;
    logic  [1:0] step;
    logic  [7:0] fake;
    wire         m1_first = !m1_n && m1_r;
    wire  [15:0] trap = zx80 ? 16'h0207 : 16'h0347;
    wire   [2:0] fa = 3'(a[2:0] - trap[2:0]);
    always_comb
        case (fa)
        3'd0: fake = 8'haf;
        3'd1: fake = copied ? 8'h37 : 8'h00;
        3'd2: fake = 8'h30;
        3'd3: fake = 8'hfd;
        3'd4: fake = 8'hc3;
        3'd5: fake = zx80 ? 8'h03 : 8'h07;
        default: fake = 8'h02;
        endcase
    always_ff @(posedge clk) begin
        m1_r <= m1_n;
        copy_wr <= 0;
        if (m1_first) begin
            if (have && a == trap && !copying) begin
                copying <= 1;
                copied <= 0;
                t_at <= 0;
                step <= 0;
            end else if (a < trap || a > trap + 16'd6)
                copying <= 0;
        end
        // A byte in four clocks
        if (copying && !copied) begin
            step <= step + 1'b1;
            if (step == 2'd1) begin
                copy_a <= t_at + (zx80 ? 14'd0 : 14'd9);
                copy_wr <= 1;
            end
            if (step == 2'd3) begin
                t_at <= t_at + 1'b1;
                if (15'(t_at) + 15'd1 == n || (!zx80 && t_at == 14'h3ff6))
                    copied <= 1;
            end
        end
        if (cpu_rst) begin
            copying <= 0;
            copied <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Ports

    wire   [4:0] cols;
    wire   [7:0] ay_q;
    wire  [11:0] joy1;
    wire         ay_port = a[3:0] == 4'hf;
    always_comb begin
        if (!mreq_n)
            di = !m1_n && nop ? 8'h00 : copying && !a[15] && !a[14] && rfsh_n ? fake : mem_q;
        else if (!iorq_n && m1_n)
            di = !a[0] ? {3'b010, cols} : ay_port ? ay_q : 8'hff;       // (50 Hz)
        else
            di = 8'hff;
    end

    // ---------------------------------------------------------------------
    // Keys. For a file LOAD "" is typed (ZX80: LOAD), once the machine has shown its cursor

    logic  [3:0] pics;                  // since the last key
    logic  [2:0] keyno;
    logic        typing, ready;
    logic  [7:0] typed;
    always_comb
        case ({zx80, keyno[1:0]})
        3'b000: typed = 8'o063;         // J: LOAD
        3'b001, 3'b010: typed = 8'o250; // SHIFT P: "
        3'b100: typed = 8'o021;         // W: LOAD
        default: typed = 8'o060;        // NEWLINE
        endcase
    wire         frame, ink;
    always_ff @(posedge clk) begin
        if (frame)
            ready <= 0;                 // (is there anything in this picture?)
        if (ink)
            ready <= 1;
        if (frame && !ready && !typing)
            pics <= 0;
        else if (frame) begin
            pics <= pics + 1'b1;
            if (pics == 4'd7 && keyno != 3'd4)
                typing <= 1;
            if (pics == 4'd15 && typing) begin
                typing <= 0;
                keyno <= zx80 && keyno == 3'd1 ? 3'd4 : keyno + 1'b1;
            end
        end
        if (cpu_rst) begin
            pics <= 0;
            ready <= 0;
            typing <= 0;
            keyno <= have ? 3'd0 : 3'd4;
        end
    end

    wire         rin_valid;
    wire  [47:0] rin_rpt;
    wire   [7:0] key;
    wire         k_first, k_last;
    remote_kbd #(.CLK_HZ(26_000_000)) rkbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    hid_scan hid (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .key(key), .first(k_first), .last(k_last), .joy1(joy1), .joy2()
    );
    zx81_keys keys (
        .clk(clk), .rst(rst), .key(key), .first(k_first), .last(k_last), .joy(joy1),
        .typing(typing), .typed(typed), .rows(a[15:8]), .cols(cols), .f5(f5)
    );

    // ---------------------------------------------------------------------
    // Sound: at 1.625 MHz; register numbers go to ports cf and df, data to 0f and 1f

    logic  [6:0] ay_t;
    wire   [7:0] ay_a, ay_b, ay_c;
    always_ff @(posedge clk)
        ay_t <= rst ? 7'd0 : ay_t + 1'b1;
    ay8910 ay (
        .clk(clk), .rst(cpu_rst), .ce(ay_t == 0), .sel(wr_now && ay_port && a[7:6] == 2'b11),
        .wr(wr_now && ay_port && a[7:6] != 2'b11),
        .d(d), .q(ay_q), .pa_in(8'hff), .pb_in(8'hff), .pa_out(), .pb_out(), .a(ay_a), .b(ay_b), .c(ay_c)
    );
    logic [15:0] mix;
    always_ff @(posedge clk)
        mix <= {2'd0, ay_a, 6'd0} + {3'd0, ay_a, 5'd0} + {2'd0, ay_b, 6'd0} + {3'd0, ay_b, 5'd0} + {2'd0, ay_c, 6'd0} + {3'd0, ay_c, 5'd0};
    audio48 audio (
        .clk(clk), .rst(rst || !running), .l(mix), .r(mix),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );

    // ---------------------------------------------------------------------
    // Picture

    wire         line, dot_out, dot_de, white, o_blank, o_hs, o_vs, f_req, f_wr, b_done;
    wire  [22:2] f_a;
    wire  [31:0] f_d, b_q;
    wire   [3:0] o_q;
    logic  [1:0] seen;                  // frames since the start: the first isn't complete
    logic  [1:0] show_s;
    zx81_video video (
        .clk(clk), .rst(cpu_rst), .zx81(!zx80), .cen_p(cen_p), .dot_ce(dot_ce),
        .a(a), .m1_n(m1_n), .mreq_n(mreq_n), .iorq_n(iorq_n), .wr_n(wr_n), .rfsh_n(rfsh_n), .halt_n(halt_n),
        .kbd(kbd), .mem(mem_q), .nop(nop), .ch(ch), .row(row), .nmi_n(nmi_n), .wait_n(wait_n),
        .frame(frame), .line(line), .ce(dot_out), .de(dot_de), .white(white), .ink(ink)
    );
    frame_store store (
        .clk(clk), .rst(rst || !running), .frame(frame), .line(line), .ce(dot_out), .de(dot_de), .dot({4{white}}),
        .b_req(f_req), .b_wr(f_wr), .b_a(f_a), .b_d(f_d), .b_q(b_q), .b_done(b_done),
        .px(px), .px_rst(px_rst), .q(o_q), .blank(o_blank), .hs(o_hs), .vs(o_vs)
    );
    sdram_ctl #(.CLK_HZ(26_000_000)) sdram (
        .clk(clk), .rst(rst), .ready(mem_ready), .en(1'b0), .a(23'd0), .wr(1'b0), .d(8'd0), .q(), .ok(),
        .b_req(f_req), .b_wr(f_wr), .b_a(f_a), .b_be(4'hf), .b_d(f_d), .b_q(b_q), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );
    always_ff @(posedge clk) begin
        if (frame && seen != '1)
            seen <= seen + 1'b1;
        if (!running)
            seen <= 0;
    end
    always_ff @(posedge px) begin
        show_s <= {show_s[0], seen == '1};
        rgb <= !show_s[1] || o_blank || !o_q[0] ? 24'd0 : 24'hffffff;
        blank <= o_blank;
        hs <= o_hs;
        vs <= o_vs;
    end
endmodule

`default_nettype wire
