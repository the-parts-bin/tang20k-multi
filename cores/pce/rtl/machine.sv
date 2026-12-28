// A PC Engine, without the board: the HuC6280 with its RAM, sound, timer and pads, the
// HuC6270 and HuC6260, and the launched image as its HuCard.
//
// clk is the machine's 21.477 MHz, clk2 twice that for the SDRAM: 0 the HuCard, 600000 the
// video memory. The processor's cycles end with the SDRAM's slots of three clocks: each of
// them when it is fast, every fourth when it isn't.
`default_nettype none

module machine (
    input  wire         clk,
    input  wire         clk2,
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
    output wire         fault           // the file for what games save can't be read
);
    localparam int HZ = 21_477_270;

    // ---------------------------------------------------------------------
    // Memory

    logic  [2:0] rst2_s = '1;           // for clk2
    always_ff @(posedge clk2)
        rst2_s <= {rst2_s[1:0], rst};
    wire         mem_ready, stall, v_ok, v_rd, v_wr;
    wire   [1:0] p;
    wire         last = p == 2'd2;      // of a slot
    logic        c_rd, c_wr;
    logic [21:0] c_a;
    logic  [7:0] c_d;
    wire   [7:0] c_q;
    wire  [15:0] v_a, v_d;
    wire  [31:0] v_q;
    pce_mem #(.CLK_HZ(HZ)) mem (
        .clk(clk), .clk2(clk2), .rst(rst2_s[2]), .ready(mem_ready), .p(p),
        .c_rd(c_rd), .c_wr(c_wr), .c_a(c_a), .c_d(c_d), .c_q(c_q), .stall(stall),
        .v_ok(v_ok), .v_rd(v_rd), .v_wr(v_wr), .v_a(v_a), .v_d(v_d), .v_q(v_q),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    // ---------------------------------------------------------------------
    // The HuCard from the SD card, and what its size says about it

    wire         loading, f_valid, f_eof;
    wire   [7:0] f_data;
    wire  [27:0] sectors;
    wire  [31:0] save_base;
    wire         s_req, s_write, s_done, s_err, s_idle, s_we;
    wire   [1:0] s_sec;
    wire   [8:0] s_addr;
    wire   [7:0] s_wdata, s_rdata;
    rom_reader #(.CLK_HZ(HZ)) reader (
        .clk(clk), .rst(rst || !mem_ready), .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(f_data), .valid(f_valid), .stop(1'b0), .eof(f_eof), .sectors(sectors),
        .save_base(save_base), .s_req(s_req), .s_write(s_write), .s_sec({2'd0, s_sec}), .s_done(s_done), .s_err(s_err), .s_idle(s_idle),
        .s_addr(s_addr), .s_we(s_we), .s_wdata(s_wdata), .rdata(s_rdata)
    );
    logic [22:0] n /* verilator public_flat_rw */;      // the file's next byte
    logic        l_due, l_act;          // one to be written; now
    logic [21:0] l_a;
    logic  [7:0] l_d;
    logic        header;                // 512 bytes that some files start with
    logic [12:0] banks;                 // of 8 KB, rounded up
    logic        turned;                // the bits of an American card's file are the wrong way round
    logic        look;                  // reads the reset vector's upper byte
    logic        loaded;
    logic  [6:0] lo_mask;               // banks 0-3f,
    logic  [6:0] hi_mask, hi_base;      // 40-7f
    logic        sf2;                   // the one card with 2.5 MB, whose 40-7f are switched
    logic  [1:0] page;
    wire  [22:0] n_a = header ? n - 23'd512 : n;
    always_ff @(posedge clk) begin
        header <= sectors[0];
        banks <= 13'((sectors + 28'd14) >> 4);
        if (!loading && !f_eof)
            n <= 0;
        if (f_valid) begin
            n <= n + 1'b1;
            l_due <= !(header && n < 23'd512) && n_a < 23'h280000;
            l_a <= n_a[21:0];
            l_d <= f_data;
        end
        if (last && !stall) begin
            l_act <= l_due && !l_act;
            if (l_act)
                l_due <= 0;
            if (f_eof && !l_due && !l_act && !look && !loaded)
                look <= 1;
            if (look) begin
                look <= 0;
                loaded <= 1;
                // It points into the card's first bank, mapped at e000
                turned <= c_q[7:5] != 3'b111;
            end
        end
        sf2 <= banks > 13'd128;
        lo_mask <= banks <= 13'd8 ? 7'h07 : banks <= 13'd16 ? 7'h0f : banks <= 13'd64 && banks != 13'd64 ? 7'h1f : 7'h3f;
        hi_base <= banks <= 13'd32 ? 7'h00 : banks <= 13'd64 ? 7'h20 : 7'h40;
        hi_mask <= banks <= 13'd8 ? 7'h07 : banks <= 13'd16 ? 7'h0f : banks <= 13'd32 ? 7'h1f
                 : banks <= 13'd48 ? 7'h0f : banks <= 13'd96 ? 7'h1f : 7'h3f;
        if (rst) begin
            l_due <= 0;
            l_act <= 0;
            look <= 0;
            loaded <= 0;
            turned <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The processor and its cycles

    logic        c_rst;
    wire         save_ready;
    wire         ce, fast, cpu_rd, cpu_wr, irq_v, irq1, irq2, tiq;
    wire  [20:0] a;
    wire   [7:0] q;
    logic  [7:0] d;
    huc6280 cpu (
        .clk(clk), .rst(c_rst), .ce(ce), .fast(fast), .a(a), .rd(cpu_rd), .wr(cpu_wr), .q(q), .d(d), .low(),
        .irq1(irq1), .irq2(irq2), .tiq(tiq), .fetch()
    );
    wire         rom = !a[20];
    wire         ram = a[20:15] == 6'b111110;           // f8-fb
    wire         bram = a[20:13] == 8'hf7;              // a CD-ROM drive's 2 KB for saves
    wire         io = a[20:13] == 8'hff;
    wire         vdc = io && a[12:10] == 3'd0, vce = io && a[12:10] == 3'd1, psg = io && a[12:10] == 3'd2;
    wire         tim = io && a[12:10] == 3'd3, joy = io && a[12:10] == 3'd4, ints = io && a[12:10] == 3'd5;
    logic  [1:0] sc;                    // the cycle's slots
    logic        fast_l, waited;
    wire         vdc_hold;
    wire         now = fast_l || &sc;
    wire         slower = (vdc || vce) && !waited && (cpu_rd || cpu_wr);
    assign ce = last && now && !stall && !vdc_hold && !slower && !c_rst;
    always_ff @(posedge clk) begin
        if (last) begin
            fast_l <= fast;
            if (!stall && !(&sc))
                sc <= sc + 1'b1;
            if (now && !stall && slower)
                waited <= 1;
        end
        if (ce) begin
            sc <= 0;
            waited <= 0;
        end
        c_rst <= !running;
        running <= loaded && save_ready && !reset_btn && !rst;
        if (c_rst) begin
            sc <= 0;
            waited <= 0;
            fast_l <= 0;
        end
    end

    // The card's banks
    wire   [6:0] bk = a[19:13];
    wire   [8:0] rb = !bk[6] ? {2'd0, bk & lo_mask} : sf2 ? {1'b0, page, bk[5:0]} + 9'h040 : {2'd0, hi_base + (bk & hi_mask)};
    always_comb begin
        c_rd = 0;
        c_wr = 0;
        c_a = {rb, a[12:0]};
        c_d = l_d;
        if (l_act) begin
            c_wr = 1;
            c_a = l_a;
        end else if (look) begin
            c_rd = 1;
            c_a = 22'h001fff;
        end else if (!c_rst)
            c_rd = rom && cpu_rd && now;
    end
    always_ff @(posedge clk) begin
        if (ce && cpu_wr && sf2 && rom && a[19:13] == 0 && a[12:2] == 11'h7fc)
            page <= a[1:0];
        if (c_rst)
            page <= 0;
    end

    // RAM
    logic  [7:0] mem8 [0:8191] /* synthesis syn_ramstyle="block_ram" */;
    logic  [7:0] ram_q;
    always_ff @(posedge clk) begin
        if (ce && cpu_wr && ram)
            mem8[a[12:0]] <= q;
        ram_q <= mem8[a[12:0]];
    end

    // The CD-ROM drive's RAM, which many HuCards use, too: here each has its own 2 KB, kept in
    // a file on the SD card. The upper half is what that has. A new one gets the few bytes
    // that say it is empty and ready, so that no game has to ask whether it may prepare it.
    logic  [7:0] mem2 [0:4095] /* synthesis syn_ramstyle="block_ram" */;
    logic  [7:0] bram_q, m_mem, m_q;
    wire   [7:0] m_d;
    wire         m_req, m_wr, m_card;
    wire  [10:0] m_a;
    logic        m_go, m_got, m_done;
    logic  [7:0] fresh;
    always_comb
        case (m_a)
        11'd0: fresh = "H"; 11'd1: fresh = "U"; 11'd2: fresh = "B"; 11'd3: fresh = "M";
        11'd5: fresh = 8'h88; 11'd6: fresh = 8'h10; 11'd7: fresh = 8'h80;
        default: fresh = 8'h00;
        endcase
    always_ff @(posedge clk)
        if (ce && cpu_wr && bram)
            mem2[{1'b0, a[10:0]}] <= q;
        else
            bram_q <= mem2[{1'b0, a[10:0]}];
    always_ff @(posedge clk)
        if (m_go && m_wr)
            mem2[{m_card, m_a}] <= !m_card && m_d == 0 ? fresh : m_d;
        else
            m_mem <= mem2[{m_card, m_a}];
    always_ff @(posedge clk) begin
        m_go <= m_req && !m_go && !m_got && !m_done;
        m_got <= m_go;
        m_done <= m_got;
        if (m_got)
            m_q <= m_mem;
    end
    cart_save #(.QUIET(HZ), .LATEST(10 * HZ), .SEC_BITS(2)) save (
        .clk(clk), .rst(rst), .start(loaded), .battery(1'b1), .last(2'd3), .ready(save_ready), .fault(fault), .writing(),
        .touched(ce && cpu_wr && bram), .flush(1'b0),
        .save_base(save_base), .c_req(s_req), .c_write(s_write), .sec(s_sec), .c_done(s_done), .c_err(s_err), .c_idle(s_idle),
        .c_addr(s_addr), .c_we(s_we), .c_wdata(s_wdata), .c_rdata(s_rdata),
        .m_req(m_req), .m_wr(m_wr), .m_card(m_card), .m_a(m_a), .m_d(m_d), .m_q(m_q), .m_done(m_done)
    );

    // ---------------------------------------------------------------------
    // Timer, interrupts, pads

    logic  [6:0] t_load, t_n;
    logic        t_on, t_irq;
    logic [11:0] t_pre;                 // 1024 cycles of 7.16 MHz
    logic  [2:0] off;                   // interrupts that are masked: timer, VDC, the port's
    logic  [7:0] io_q;                  // the last byte on the inner bus
    assign tiq = t_irq && !off[2];
    assign irq1 = irq_v && !off[1];
    assign irq2 = 1'b0;
    logic        j_sel, j_clr;
    logic  [2:0] j_n;                   // the pad on the multitap
    wire   [7:0] pad1, pad2;
    wire   [7:0] pad = j_n == 0 ? pad1 : j_n == 3'd1 ? pad2 : 8'd0;     // {right, left, down, up, run, select, II, I}
    logic  [3:0] j_q;
    assign j_q = j_clr || j_n > 3'd4 ? 4'h0 : j_sel ? ~{pad[6], pad[5], pad[7], pad[4]} : ~pad[3:0];
    always_ff @(posedge clk) begin
        if (t_on) begin
            t_pre <= t_pre + 1'b1;
            if (t_pre == 12'd3071) begin
                t_pre <= 0;
                t_n <= t_n - 1'b1;
                if (t_n == 0) begin
                    t_n <= t_load;
                    t_irq <= 1;
                end
            end
        end
        if (ce && io && a[12:11] != 0 && (cpu_wr || cpu_rd))
            io_q <= cpu_wr ? q : d;
        if (ce && cpu_wr && tim)
            if (!a[0])
                t_load <= q[6:0];
            else begin
                t_on <= q[0];
                if (q[0] && !t_on) begin
                    t_n <= t_load;
                    t_pre <= 0;
                end
            end
        if (ce && cpu_wr && ints && a[1:0] == 2'd2)
            off <= q[2:0];
        if (ce && cpu_wr && ints && a[1:0] == 2'd3)
            t_irq <= 0;
        if (ce && cpu_wr && joy) begin
            j_sel <= q[0];
            j_clr <= q[1];
            if (q[1])
                j_n <= 0;
            else if (q[0] && !j_sel && j_n != 3'd5)
                j_n <= j_n + 1'b1;
        end
        if (c_rst) begin
            t_on <= 0;
            t_irq <= 0;
            t_load <= 0;
            t_n <= 0;
            t_pre <= 0;
            off <= 0;
            j_sel <= 0;
            j_clr <= 0;
            j_n <= 0;
            io_q <= 0;
        end
    end

    wire   [7:0] vdc_q, vce_q;
    always_comb begin
        d = 8'hff;
        if (rom)
            d = turned ? {<<{c_q}} : c_q;
        if (ram)
            d = ram_q;
        if (bram)
            d = bram_q;
        if (vdc)
            d = vdc_q;
        if (vce)
            d = vce_q;
        if (psg)
            d = io_q;
        if (tim)
            d = {io_q[7], t_n};
        if (joy)                        // (no CD-ROM drive; the country's bit is 0 for all cards to run)
            d = {4'b1011, j_q};
        if (ints)
            d = a[1:0] == 2'd2 ? {io_q[7:3], off} : a[1:0] == 2'd3 ? {io_q[7:3], t_irq, irq_v, 1'b0} : io_q;
    end

    // ---------------------------------------------------------------------
    // Picture and sound

    wire         cen, l_hs, l_vs, de, de_c;
    wire   [8:0] pix, color;
    huc6270 vdc_i (
        .clk(clk), .rst(c_rst), .cen(cen), .hs(l_hs), .vs(l_vs),
        .ce(ce), .rd(cpu_rd && vdc), .wr(cpu_wr && vdc), .a(a[1:0]), .d(q), .q(vdc_q), .hold(vdc_hold), .irq(irq_v),
        .slot(p == 2'd1), .v_ok(v_ok), .v_rd(v_rd), .v_wr(v_wr), .v_a(v_a), .v_d(v_d), .v_q(v_q),
        .de(de), .pix(pix)
    );
    huc6260 vce_i (
        .clk(clk), .rst(rst), .cen(cen), .hs(l_hs), .vs(l_vs),
        .ce(ce), .rd(cpu_rd && vce), .wr(cpu_wr && vce), .a(a[2:0]), .d(q), .q(vce_q),
        .de(de), .pix(pix), .de_q(de_c), .color(color)
    );
    pce_video video (
        .clk(clk), .hs(l_hs), .vs(l_vs), .de(de_c), .color(color), .px(px), .px_rst(px_rst),
        .show(running), .backdrop(fault ? 24'h601010 : 24'h000000), .rgb(rgb), .blank(blank), .hsync(hs), .vsync(vs)
    );

    wire  [15:0] snd_l, snd_r;
    huc_psg sound (.clk(clk), .rst(c_rst), .wr(ce && cpu_wr && psg), .a(a[3:0]), .d(q), .l(snd_l), .r(snd_r));
    audio48 audio (.clk(clk), .rst(rst), .l(snd_l), .r(snd_r), .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r));

    wire         rin_valid;
    wire  [47:0] rin_rpt;
    remote_kbd #(.CLK_HZ(HZ)) kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    pads pads_i (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .pad1(pad1), .pad2(pad2), .lr(), .x1(), .x2()
    );
endmodule

`default_nettype wire
