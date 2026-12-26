// An MSX of the first generation, without the board: CPU, VDP, sound chip, keyboard, 64 KB
// of RAM, a cartridge from the SD card.
//
// All on one clock of 21.477 MHz: six for one of the CPU's 3.58, four for a dot. The
// SDRAM: the cartridge from 0 on, the RAM at 700000, the pictures for the output at 7c0000
// (frame_store.sv). The BIOS and the VDP's memory are block RAM.
//
// Slots: 0 the BIOS (32 KB, and its logo at 8000), 1 the cartridge, 3 the RAM.
`default_nettype none

module machine (
    input  wire         clk,            // 21.477 MHz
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
    localparam int HZ = 21_477_272;

    // ---------------------------------------------------------------------
    // The cartridge, up to 4 MB: more means that there is none, but the whole card

    localparam int MOST = 8192;         // sectors
    wire         loading, rom_valid, eof, mem_ready, b_done;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    logic [22:0] n;                     // bytes seen
    logic        ld_req, none;
    logic [21:0] ld_a;
    logic  [7:0] ld_d;
    wire         too_big = sectors > 28'(MOST);
    rom_reader #(.CLK_HZ(HZ)) reader (
        .clk(clk), .rst(rst || !mem_ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(), .s_req(1'b0), .s_write(1'b0), .s_sec(4'd0), .s_done(),
        .s_err(), .s_idle(), .s_addr(9'd0), .s_we(1'b0), .s_wdata(8'd0), .rdata()
    );

    logic [19:0] res_t;                 // 49 ms of reset
    logic        f11_r, f12_r;
    wire         f11, f12;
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
        // F12: again; F11: again, with the cartridge's next kind of mapper
        f11_r <= f11;
        f12_r <= f12;
        if (res_t != 0)
            res_t <= res_t - 1'b1;
        if (!running || reset_btn || (f11 && !f11_r) || (f12 && !f12_r))
            res_t <= '1;
        if (rst) begin
            running <= 0;
            none <= 0;
            ld_req <= 0;
        end
    end
`ifdef VERILATOR
    wire         cpu_rst = res_t[19:4] == '1;       // (no time for that)
`else
    wire         cpu_rst = res_t != 0;
`endif

    // ---------------------------------------------------------------------
    // The CPU, with a clock more for each opcode, as in every MSX

    logic  [2:0] c, more;
    logic  [1:0] dot_n;
    wire         cen_p = c == 3'd0 && more == 0, cen_n = c == 3'd3;
    wire         dot_ce = dot_n == 2'd0;
    logic        m1_r, io_wr_r, io_rd_r, mem_wr_r;
    wire  [15:0] a;
    wire   [7:0] d;
    logic  [7:0] di;
    wire         m1_n, mreq_n, iorq_n, rd_n, wr_n, int_n;
    always_ff @(posedge clk) begin
        dot_n <= dot_n + 1'b1;
        m1_r <= m1_n;
        if (more != 0)
            more <= more - 1'b1;
        else
            c <= c == 3'd5 ? 3'd0 : c + 1'b1;
        if (!m1_n && m1_r)
            more <= 3'd6;
        if (rst) begin
            dot_n <= 0;
            c <= 0;
            more <= 0;
        end
    end
    T80pa cpu (
        .RESET_n(!cpu_rst), .CLK(clk), .CEN_p(cen_p), .CEN_n(cen_n && more == 0), .WAIT_n(1'b1), .INT_n(int_n), .NMI_n(1'b1),
        .BUSRQ_n(1'b1), .M1_n(m1_n), .MREQ_n(mreq_n), .IORQ_n(iorq_n), .RD_n(rd_n), .WR_n(wr_n), .RFSH_n(),
        .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(a), .DI(di), .DO(d)
    );
    wire         mem_rd = !mreq_n && !rd_n, mem_wr = !mreq_n && !wr_n;
    wire         io_rd = !iorq_n && !rd_n && m1_n, io_wr = !iorq_n && !wr_n;
    wire         wr_now = io_wr && !io_wr_r;
    wire         rd_over = !io_rd && io_rd_r;
    wire         mem_wr_now = mem_wr && !mem_wr_r;
    logic  [7:0] io_a;                  // (a may have changed when a read is over)
    always_ff @(posedge clk) begin
        io_wr_r <= io_wr;
        io_rd_r <= io_rd;
        mem_wr_r <= mem_wr;
        if (io_rd)
            io_a <= a[7:0];
    end

    // ---------------------------------------------------------------------
    // Memory

    logic  [7:0] slots, port_c;         // the PPI's ports A and C
    logic  [1:0] slot;
    always_comb
        case (a[15:14])
        2'd0: slot = slots[1:0];
        2'd1: slot = slots[3:2];
        2'd2: slot = slots[5:4];
        default: slot = slots[7:6];
        endcase

    logic  [7:0] bios [0:32767];
    logic  [7:0] logo [0:4095];
    initial begin
        $readmemh("cache/bios.hex", bios);
        $readmemh("cache/logo.hex", logo);
    end
    logic  [7:0] bios_q, logo_q;
    always_ff @(posedge clk) begin
        bios_q <= bios[a[14:0]];
        logo_q <= logo[a[11:0]];
    end

    wire         c_hit, is_scc;
    wire  [21:0] c_at;
    wire   [7:0] scc_q, ram_q;
    wire         ram_ok;
    cart cartridge (
        .clk(clk), .rst(cpu_rst), .clear(!loading && !eof), .load(rom_valid && !too_big), .n(n[21:0]), .d_in(rom_data),
        .other(f11 && !f11_r), .a(a), .wr(mem_wr_now && slot == 2'd1), .d(d), .hit(c_hit), .at(c_at), .scc(is_scc)
    );
    wire         cart_on = slot == 2'd1 && c_hit && !none && !is_scc;
    wire         ram_on = slot == 2'd3;

    wire         f_req, f_wr;
    wire  [22:2] f_a;
    wire  [31:0] f_d, b_q;
    sdram_ctl #(.CLK_HZ(HZ)) mem (
        .clk(clk), .rst(rst), .ready(mem_ready),
        .en(mem_rd && (cart_on || ram_on)),
        .a(ram_on ? {7'b1110000, a} : {1'b0, c_at}), .wr(mem_wr && ram_on), .d(d), .q(ram_q), .ok(ram_ok),
        .b_req(running ? f_req : ld_req), .b_wr(running ? f_wr : 1'b1), .b_a(running ? f_a : {1'b0, ld_a[21:2]}),
        .b_be(running ? 4'hf : 4'b0001 << ld_a[1:0]), .b_d(running ? f_d : {4{ld_d}}), .b_q(b_q), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    // ---------------------------------------------------------------------
    // Ports: 98, 99 VDP; a0-a2 sound chip; a8-ab PPI

    wire         p_vdp = a[7:1] == 7'h4c, p_psg = a[7:2] == 6'h28, p_ppi = a[7:2] == 6'h2a;
    wire   [7:0] vdp_q, ay_q, cols;
    always_comb begin
        di = 8'hff;
        if (!iorq_n) begin
            if (m1_n)
                di = p_vdp ? vdp_q : p_psg && a[1:0] == 2'd2 ? ay_q
                   : p_ppi ? (a[1:0] == 2'd0 ? slots : a[1:0] == 2'd1 ? cols : a[1:0] == 2'd2 ? port_c : 8'hff) : 8'hff;
        end else if (ram_on || cart_on)
            di = ram_q;
        else if (slot == 2'd1 && is_scc && !none)
            di = scc_q;
        else if (slot == 2'd0)
            di = !a[15] ? bios_q : a[15:12] == 4'h8 ? logo_q : 8'hff;
    end
    always_ff @(posedge clk) begin
        if (wr_now && p_ppi)
            case (a[1:0])
            2'd0: slots <= d;
            2'd2: port_c <= d;
            2'd3: if (!d[7])
                port_c[d[3:1]] <= d[0];
            default: ;
            endcase
        if (cpu_rst) begin
            slots <= 0;
            port_c <= 8'h50;
        end
    end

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
    msx_keys keys (
        .clk(clk), .rst(rst), .key(key), .first(k_first), .last(k_last), .start(joy1[11] || joy2[11]), .sel(joy1[10] || joy2[10]),
        .row(port_c[3:0]), .cols(cols), .f11(f11), .f12(f12)
    );

    // ---------------------------------------------------------------------
    // Sound: the chip at 1.79 MHz, a cartridge's SCC, the keys' click

    logic  [6:0] ay_t;
    wire   [7:0] ay_a, ay_b, ay_c, pb;
    wire  [11:0] joy = pb[6] ? joy2 : joy1;
    always_ff @(posedge clk)
        ay_t <= rst || ay_t == 7'd95 ? 7'd0 : ay_t + 1'b1;
    ay8910 ay (
        .clk(clk), .rst(cpu_rst), .ce(ay_t == 0), .sel(wr_now && p_psg && a[1:0] == 2'd0), .wr(wr_now && p_psg && a[1:0] == 2'd1),
        .d(d), .q(ay_q), .pa_in({2'b01, ~(joy[5] || joy[7]), ~(joy[4] || joy[6]), ~joy[0], ~joy[1], ~joy[2], ~joy[3]}),
        .pb_in(8'hff), .pa_out(), .pb_out(pb), .a(ay_a), .b(ay_b), .c(ay_c)
    );
    wire signed [11:0] scc_out;
    scc konami (
        .clk(clk), .rst(cpu_rst), .ce(cen_p), .wr(mem_wr_now && slot == 2'd1 && is_scc), .a(a[7:0]), .d(d), .q(scc_q), .out(scc_out)
    );
    logic signed [15:0] mix;
    wire         [9:0] ay_sum = 10'(ay_a) + 10'(ay_b) + 10'(ay_c);
    always_ff @(posedge clk)
        mix <= 16'({2'b00, ay_sum, 4'd0}) + 16'({4'b0000, ay_sum, 2'd0}) + (16'(scc_out) <<< 4) + (16'(scc_out) <<< 2)
             + (port_c[7] ? 16'sd2500 : 16'sd0);
    audio48 audio (
        .clk(clk), .rst(rst || !running), .l(mix), .r(mix),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );

    // ---------------------------------------------------------------------
    // Picture

    wire         frame, line, dot_out, dot_de, o_blank, o_hs, o_vs;
    wire   [3:0] dot, o_q;
    logic  [1:0] seen;                  // frames since the start: the first isn't complete
    logic  [1:0] show_s;
    vdp9918 vdp (
        .clk(clk), .rst(cpu_rst), .ce(dot_ce), .rd(rd_over && io_a[7:1] == 7'h4c), .wr(wr_now && p_vdp),
        .mode(rd_over ? io_a[0] : a[0]), .d(d), .q(vdp_q), .int_n(int_n),
        .frame(frame), .line(line), .o_ce(dot_out), .de(dot_de), .dot(dot)
    );
    frame_store store (
        .clk(clk), .rst(rst || !running), .frame(frame), .line(line), .ce(dot_out), .de(dot_de), .dot(dot),
        .b_req(f_req), .b_wr(f_wr), .b_a(f_a), .b_d(f_d), .b_q(b_q), .b_done(b_done && running),
        .px(px), .px_rst(px_rst), .q(o_q), .blank(o_blank), .hs(o_hs), .vs(o_vs)
    );
    always_ff @(posedge clk) begin
        if (frame && seen != '1)
            seen <= seen + 1'b1;
        if (!running)
            seen <= 0;
    end
    // (as measured by others, for a television's gamma)
    function automatic logic [23:0] colour(input logic [3:0] c);
        case (c)
        4'd2: colour = 24'h21c842;  4'd3: colour = 24'h5edc78;  4'd4: colour = 24'h5455ed;  4'd5: colour = 24'h7d76fc;
        4'd6: colour = 24'hd4524d;  4'd7: colour = 24'h42ebf5;  4'd8: colour = 24'hfc5554;  4'd9: colour = 24'hff7978;
        4'd10: colour = 24'hd4c154; 4'd11: colour = 24'he6ce80; 4'd12: colour = 24'h21b03b; 4'd13: colour = 24'hc95bba;
        4'd14: colour = 24'hcccccc; 4'd15: colour = 24'hffffff; default: colour = 24'h000000;
        endcase
    endfunction
    always_ff @(posedge px) begin
        show_s <= {show_s[0], seen == '1};
        rgb <= !show_s[1] || o_blank ? 24'd0 : colour(o_q);
        blank <= o_blank;
        hs <= o_hs;
        vs <= o_vs;
    end
endmodule

`default_nettype wire
