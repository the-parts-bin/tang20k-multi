// The ZX Spectrum, 48K or 128K, without the board: CPU, ULA, memory, sound chip, keys and
// joystick, and a loader of our own (loader/loader.asm) that knows snapshots and tapes.
//
// All on one clock of 28 MHz, eight for one of the CPU's 3.5. The SDRAM: the file from 0
// on, the machine's eight banks of 16 KB at 700000, the pictures for the output at
// 7c0000 (frame_store.sv). The two screens are in block RAM as well, for the ULA.
//
// A 48 here is one with the 128's memory and sound chip, for programs that find them;
// its ROM and timing are the 48's.
`default_nettype none

module machine (
    input  wire         clk,            // 28 MHz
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
    // The file, all of it (up to 4 MB: more means that there is none, but the whole card)

    localparam int MOST = 8192;         // sectors
    wire         loading, rom_valid, eof, mem_ready, b_done;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    logic [22:0] n;                     // bytes seen
    logic        ld_req, none;
    logic [21:0] ld_a;
    logic  [7:0] ld_d;
    wire         too_big = sectors > 28'(MOST);
    rom_reader #(.CLK_HZ(28_000_000)) reader (
        .clk(clk), .rst(rst || !mem_ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(), .s_req(1'b0), .s_write(1'b0), .s_sec(4'd0), .s_done(),
        .s_err(), .s_idle(), .s_addr(9'd0), .s_we(1'b0), .s_wdata(8'd0), .rdata()
    );

    logic [19:0] res_t;                 // 37 ms of reset
    logic        f5_r, f6_r, want128;
    wire         f5, f6;
    always_ff @(posedge clk) begin
        if (b_done && !running)
            ld_req <= 0;
        if (!loading && !eof)
            n <= 0;                     // (also when it starts again)
        else if (rom_valid) begin
            n <= n + 1'b1;
            ld_req <= 1;
            ld_a <= n[21:0];
            ld_d <= rom_data;
        end
        if (loading && too_big)
            none <= 1;
        if ((none || eof) && !ld_req)
            running <= 1;
        // F5: again; F6: again, as the other machine
        f5_r <= f5;
        f6_r <= f6;
        if (f6 && !f6_r)
            want128 <= !want128;
        if (res_t != 0)
            res_t <= res_t - 1'b1;
        if (!running || reset_btn || (f5 && !f5_r) || (f6 && !f6_r))
            res_t <= '1;
        if (rst) begin
            running <= 0;
            none <= 0;
            ld_req <= 0;
            want128 <= 0;
        end
    end
`ifdef VERILATOR
    wire         cpu_rst = res_t[19:4] != 16'hffff ? 1'b0 : 1'b1;       // (no time for that)
`else
    wire         cpu_rst = res_t != 0;
`endif

    // ---------------------------------------------------------------------
    // The CPU and its clock, which stands still (high) while the ULA is at the memory

    wire   [1:0] ph;
    wire   [8:0] hc;
    wire         busy, int_n, m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n;
    wire  [15:0] a;
    wire   [7:0] d;
    logic  [7:0] di;
    logic        high, mreq_d, io_d, m128;
    logic  [7:0] page;                  // port 7ffd
    wire         slow = a[15:14] == 2'b01 || (m128 && a[15:14] == 2'b11 && page[0]);
    wire         io_n = iorq_n || a[0];
    wire         wait_ula = busy && io_d && (!io_n || (mreq_d && slow));
    wire         cen_p = ph == 0 && !hc[0] && !high;
    wire         cen_n = ph == 0 && hc[0] && high && !wait_ula;
    always_ff @(posedge clk) begin
        if (cen_p)
            high <= 1;
        if (cen_n)
            high <= 0;
        if (!high) begin
            mreq_d <= mreq_n;
            io_d <= io_n;
        end
        if (rst)
            high <= 0;
    end
    T80pa cpu (
        .RESET_n(!cpu_rst), .CLK(clk), .CEN_p(cen_p), .CEN_n(cen_n), .WAIT_n(1'b1), .INT_n(int_n), .NMI_n(1'b1),
        .BUSRQ_n(1'b1), .M1_n(m1_n), .MREQ_n(mreq_n), .IORQ_n(iorq_n), .RD_n(rd_n), .WR_n(wr_n), .RFSH_n(rfsh_n),
        .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(a), .DI(di), .DO(d)
    );
    wire         mem_rd = !mreq_n && !rd_n, mem_wr = !mreq_n && !wr_n;
    wire         io_rd = !iorq_n && !rd_n && m1_n, io_wr = !iorq_n && !wr_n;

    // ---------------------------------------------------------------------
    // The loader comes and goes with an instruction's first byte

    logic        ours, going, m1_r, tape_on, keys_on, io_wr_r, file_r;
    logic [23:0] place;
    wire         basic = page[4];       // the ROM with the tape's routines
    wire         m1_first = !m1_n && m1_r;
    wire         port7 = ours && a[7:4] == 4'h7 && a[0];
    wire         file_rd = io_rd && port7 && a[3:1] == 3'd0;
    wire         wr_now = io_wr && !io_wr_r;
    always_ff @(posedge clk) begin
        m1_r <= m1_n;
        io_wr_r <= io_wr;
        file_r <= file_rd;
        if (m1_first) begin
            if (going) begin
                ours <= 0;
                going <= 0;
            end else if (ours)
                going <= a[15:14] == 0 && a[10:0] == 11'h7f9;
            else if (basic && ((tape_on && a == 16'h0556) || (keys_on && a == 16'h10a8)))
                ours <= 1;
        end
        if (file_r && !file_rd)
            place <= place + 1'b1;
        if (wr_now && port7)
            case (a[3:1])
            3'd1: place[7:0] <= d;
            3'd2: place[15:8] <= d;
            3'd3: place[23:16] <= d;
            3'd6: {keys_on, tape_on, m128} <= d[2:0];
            default: ;
            endcase
        if (cpu_rst) begin
            ours <= 1;
            going <= 0;
            tape_on <= 0;
            keys_on <= 0;
            m128 <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Memory

    logic  [7:0] rom [0:32767];         // the 128's two
    logic  [7:0] ldr [0:2047];
    initial begin
        $readmemh("cache/zx_rom.hex", rom);
        $readmemh("loader/loader.hex", ldr);
    end
    logic  [7:0] rom_q, ldr_q, fix_d;
    logic        fix;
    always_ff @(posedge clk) begin
        rom_q <= rom[{basic, a[13:0]}];
        ldr_q <= ldr[a[10:0]];
        if (mem_wr && ours && a[15:14] == 0 && a[10:8] == 3'd7)
            ldr[a[10:0]] <= d;
    end
    // The 48's ROM is the 128's second one but for a few bytes
    rom48 patch (.clk(clk), .a(a[13:0]), .hit(fix), .d(fix_d));

    logic  [2:0] bank;
    always_comb
        case (a[15:14])
        2'b01: bank = 3'd5;
        2'b10: bank = 3'd2;
        default: bank = page[2:0];
        endcase
    wire         ram = a[15:14] != 0;
    wire   [7:0] ram_q;
    wire         ram_ok;

    logic  [7:0] scr [0:16383];
    logic  [7:0] vd;
    wire  [13:0] va;
    always_ff @(posedge clk) begin
        if (mem_wr && ram && bank[2] && bank[0] && !a[13])
            scr[{bank[1], a[12:0]}] <= d;
        vd <= scr[va];
    end

    wire         f_req, f_wr;
    wire  [22:2] f_a;
    wire  [31:0] f_d, b_q;
    sdram_ctl #(.CLK_HZ(28_000_000)) mem (
        .clk(clk), .rst(rst), .ready(mem_ready),
        .en(file_rd || (mem_rd && ram)),
        .a(file_rd ? place[22:0] : {6'b111000, bank, a[13:0]}), .wr(mem_wr && ram), .d(d), .q(ram_q), .ok(ram_ok),
        .b_req(running ? f_req : ld_req), .b_wr(running ? f_wr : 1'b1), .b_a(running ? f_a : {1'b0, ld_a[21:2]}),
        .b_be(running ? 4'hf : 4'b0001 << ld_a[1:0]), .b_d(running ? f_d : {4{ld_d}}), .b_q(b_q), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    // ---------------------------------------------------------------------
    // Ports

    wire   [4:0] cols;
    wire   [7:0] ula_bus, ay_q;
    wire  [11:0] joy1, joy2;
    logic  [2:0] border;
    logic        mic, spk;
    wire         ay_port = a[15] && !a[1] && a[0] && !port7;
    always_comb begin
        if (!iorq_n)
            di = !m1_n ? 8'hff : port7 ? (a[3:1] == 3'd0 ? ram_q : a[3:1] == 3'd4 ? (none ? 8'd0 : sectors[7:0])
                                         : a[3:1] == 3'd5 ? (none ? 8'd0 : sectors[15:8]) : {7'd0, want128})
               : !a[0] ? {1'b1, spk, 1'b1, cols}
               : a[7:5] == 0 ? {3'd0, joy1[4] || joy1[5] || joy1[6] || joy1[7], joy1[3:0]}      // Kempston
               : ay_port && a[14] ? ay_q : ula_bus;
        else
            di = ram ? ram_q : ours ? ldr_q : fix && basic && !m128 ? fix_d : rom_q;
    end
    always_ff @(posedge clk) begin
        if (wr_now && !a[0])
            {spk, mic, border} <= d[4:0];
        // (not for a 48K's programs: some write there by accident. The loader may.)
        if (wr_now && a[0] && !a[15] && !a[1] && !page[5] && !port7 && (m128 || ours))
            page <= d;
        if (cpu_rst) begin
            page <= 0;
            {spk, mic, border} <= 0;
        end
    end

    wire         rin_valid;
    wire  [47:0] rin_rpt;
    wire   [7:0] key;
    wire         k_first, k_last;
    remote_kbd #(.CLK_HZ(28_000_000)) kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    hid_scan hid (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .key(key), .first(k_first), .last(k_last), .joy1(joy1), .joy2(joy2)
    );
    zx_keys keys (
        .clk(clk), .rst(rst), .key(key), .first(k_first), .last(k_last), .start(joy1[11]), .sel(joy1[10]),
        .rows(a[15:8]), .cols(cols), .f5(f5), .f6(f6)
    );

    // ---------------------------------------------------------------------
    // Sound: the chip at 1.75 MHz, its channels A left, B in the middle, C right

    logic  [6:0] ay_t;
    wire   [7:0] ay_a, ay_b, ay_c;
    always_ff @(posedge clk)
        ay_t <= rst ? 7'd0 : ay_t + 1'b1;
    ay8910 ay (
        .clk(clk), .rst(cpu_rst), .ce(ay_t == 0), .sel(wr_now && ay_port && a[14]), .wr(wr_now && ay_port && !a[14]),
        .d(d), .q(ay_q), .pa_in(8'hff), .pb_in(8'hff), .pa_out(), .pb_out(), .a(ay_a), .b(ay_b), .c(ay_c)
    );
    logic [15:0] mix_l, mix_r;
    wire  [15:0] beep = (spk ? 16'd9000 : 16'd0) + (mic ? 16'd1500 : 16'd0);
    always_ff @(posedge clk) begin
        mix_l <= beep + {3'd0, ay_a, 5'd0} + {4'd0, ay_b, 4'd0} + {5'd0, ay_c, 3'd0};
        mix_r <= beep + {3'd0, ay_c, 5'd0} + {4'd0, ay_b, 4'd0} + {5'd0, ay_a, 3'd0};
    end
    audio48 audio (
        .clk(clk), .rst(rst || !running), .l(mix_l), .r(mix_r),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );

    // ---------------------------------------------------------------------
    // Picture

    wire         frame, line, dot_ce, dot_de, o_blank, o_hs, o_vs;
    wire   [3:0] dot, o_q;
    logic  [2:0] seen;                  // frames since the start: the first aren't complete
    logic  [1:0] show_s;
    zx_video ula (
        .clk(clk), .rst(rst), .m128(m128), .ph(ph), .hc(hc), .page7(page[3]), .va(va), .vd(vd), .border(border),
        .busy(busy), .bus(ula_bus), .int_n(int_n),
        .frame(frame), .line(line), .ce(dot_ce), .de(dot_de), .dot(dot)
    );
    frame_store store (
        .clk(clk), .rst(rst || !running), .frame(frame), .line(line), .ce(dot_ce), .de(dot_de), .dot(dot),
        .b_req(f_req), .b_wr(f_wr), .b_a(f_a), .b_d(f_d), .b_q(b_q), .b_done(b_done && running),
        .px(px), .px_rst(px_rst), .q(o_q), .blank(o_blank), .hs(o_hs), .vs(o_vs)
    );
    always_ff @(posedge clk) begin
        if (frame && seen != '1)
            seen <= seen + 1'b1;
        if (!running)
            seen <= 0;
    end
    wire   [7:0] level = o_q[3] ? 8'hff : 8'hcd;
    always_ff @(posedge px) begin
        show_s <= {show_s[0], seen == '1};
        rgb <= !show_s[1] || o_blank ? 24'd0 : {o_q[1] ? level : 8'd0, o_q[2] ? level : 8'd0, o_q[0] ? level : 8'd0};
        blank <= o_blank;
        hs <= o_hs;
        vs <= o_vs;
    end
endmodule

`default_nettype wire
