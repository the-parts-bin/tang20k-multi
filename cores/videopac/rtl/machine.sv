// The Philips Videopac+ G7400 without the board: MiSTer's (cache/odyssey2, by Jamie Blanks)
// with this repository's files, keys, picture and sound.
//
// All on one clock of 35.468952 MHz, the G7400's crystal (8.867 MHz) times four. The cartridge
// is in block RAM, as is all of the machine's memory; the SDRAM only has the pictures for the
// output (frame_store.sv).
`default_nettype none

module machine
    import o2_pkg::*, cart_pkg::*;
(
    input  wire         clk,            // 35.468952 MHz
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
    // The cartridge: up to 16 KB, else none (the whole card). The loader finds out which kind
    // it is, by its size and a table of checksums, and puts the banks where that has them

    wire         loading, rom_valid, eof, mem_ready;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    logic [14:0] n;                     // bytes so far
    logic        none, load, wr;
    logic  [7:0] wr_d;
    logic [13:0] wr_a;
    wire         too_big = sectors > 28'd32;
    rom_reader #(.CLK_HZ(35_468_952)) reader (
        .clk(clk), .rst(rst || !mem_ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(), .s_req(1'b0), .s_write(1'b0), .s_sec(4'd0), .s_done(),
        .s_err(), .s_idle(), .s_addr(9'd0), .s_we(1'b0), .s_wdata(8'd0), .rdata()
    );
    always_ff @(posedge clk) begin
        wr <= rom_valid && !too_big && !n[14];
        wr_a <= n[13:0];
        wr_d <= rom_data;
        load <= loading && !too_big;
        if (rom_valid && !n[14])
            n <= n + 1'b1;
        if (loading && too_big)
            none <= 1;
        if (rst) begin
            n <= 0;
            none <= 0;
        end
    end

    wire  [13:0] c_a;
    wire   [7:0] c_d, c_q;
    wire         c_we, laid_out;
    cart_type_e  c_type;
    wire   [1:0] c_aw;
    wire         c_gnd;
    o2_load loader (
        .clk(clk), .ioctl_download(load), .ioctl_index(8'd0), .ioctl_wr(wr), .ioctl_addr({11'd0, wr_a}), .ioctl_dout(wr_d),
        .osd_type_i(CART_NONE), .osd_pin_b_i(2'd0),
        .rom_wr_addr(c_a), .rom_wr_data(c_d), .rom_wr_en(c_we), .rom_rd_data(c_q),
        .chr_wr_addr(), .chr_wr_data(), .chr_wr_en(),
        .type_o(c_type), .rom_aw_o(c_aw), .b_gnd_o(c_gnd), .size_o(), .crc_o(), .model_o(), .voice_o(), .busy_o(),
        .cold_start_o(laid_out)
    );

    // All registers to their state at power on, for some clocks
    logic  [3:0] cold_t;
    wire         cold = cold_t != 0;
    always_ff @(posedge clk) begin
        if (laid_out || none)
            running <= 1;
        if (cold)
            cold_t <= cold_t - 1'b1;
        if (!running || reset_btn)
            cold_t <= '1;
        if (rst)
            running <= 0;
    end

    // ---------------------------------------------------------------------
    // The machine

    wire         ce_cpu, ce_cpu_fall, ce_xv, ce_xv_fall;
    o2_clocks clocks (
        .clk(clk), .model(O2_G7400), .run(!cold), .cpu_run(3'b111), .voice_fit(1'b0), .c7010_fit(1'b0), .c7420_fit(1'b0),
        .park(1'b0), .ce_cpu(ce_cpu), .ce_cpu_fall(ce_cpu_fall), .ce_vdc(), .ce_vdc_fall(), .ce_xv(ce_xv), .ce_xv_fall(ce_xv_fall),
        .ce_voice(), .ce_c7010(), .ce_c7420(), .ce_c7420_fall(),
        .ss_din(64'd0), .ss_addr(10'd0), .ss_wren(1'b0), .ss_rst(cold), .ss_dout()
    );

    wire   [7:0] row_n, col_n;
    wire   [4:0] right_n, left_n;
    wire         reset_key;
    wire   [3:0] level;
    o2_cart_down_t down;
    o2_cart_up_t up;
    o2_video_t   vid;
    board_g7400 #(.SAVESTATE(1'b0)) board (
        .clk(clk), .ce_cpu(ce_cpu), .ce_cpu_fall(ce_cpu_fall), .ce_vdc(1'b0), .ce_vdc_fall(1'b0),
        .ce_xv(ce_xv), .ce_xv_fall(ce_xv_fall), .opt_sync_tl_i(1'b0), .reset_key_i(reset_key),
        .kb_row_n_o(row_n), .kb_col_n_i(col_n), .joy_row0_n_i(right_n), .joy_row1_n_i(left_n),
        .cart_down_o(down), .cart_up_i(up), .video_o(vid), .snd_o(), .snd_level_o(level),
        .bios_wr_addr(11'd0), .bios_wr_data(8'd0), .bios_wr_en(1'b0), .chr_wr_addr(9'd0), .chr_wr_data(8'd0), .chr_wr_en(1'b0),
        .ss_din(64'd0), .ss_addr(10'd0), .ss_wren(1'b0), .ss_rst(cold), .ss_dout(), .ss_ready(), .ss_window(), .ss_busy(),
        .ss_mem_type(3'd0), .ss_mem_addr(15'd0), .ss_mem_din(8'd0), .ss_mem_wren(1'b0), .ss_mem_dout(),
        .dbg_ale_o(), .dbg_rd_n_o(), .dbg_wr_n_o()
    );
    cart_slot #(.SAVESTATE(1'b0)) slot (
        .clk(clk), .cart_down_i(down), .cart_up_o(up), .type_i(c_type), .rom_aw_i(c_aw), .b_gnd_i(c_gnd),
        .rom_wr_addr(c_a), .rom_wr_data(c_d), .rom_wr_en(c_we), .rom_rd_data(c_q),
        .ss_din(64'd0), .ss_addr(10'd0), .ss_wren(1'b0), .ss_rst(cold), .ss_dout(), .dbg_display_o()
    );

    wire         rin_valid, k_first, k_last;
    wire  [47:0] rin_rpt;
    wire   [7:0] key;
    wire  [11:0] joy1, joy2;
    remote_kbd #(.CLK_HZ(35_468_952)) rkbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    hid_scan hid (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .key(key), .first(k_first), .last(k_last), .joy1(joy1), .joy2(joy2)
    );
    vp_keys keys (
        .clk(clk), .rst(rst), .key(key), .first(k_first), .last(k_last), .pad1(joy1), .pad2(joy2), .two(typ == 4'hf),
        .row_n(row_n), .col_n(col_n), .right_n(right_n), .left_n(left_n), .reset(reset_key)
    );

    audio48 #(.LP(9)) audio (
        .clk(clk), .rst(rst || !running), .l({2'd0, level, 10'd0}), .r({2'd0, level, 10'd0}),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );

    // ---------------------------------------------------------------------
    // Picture: 368 dots of 7.09 MHz in 242 lines, of which 320 and 240 are shown, where the
    // EF9340 has its 40 x 24 characters (the 8245 has 320 there too, or nearly). A line
    // begins when the blanking ends; between frames it doesn't for longer than a line. (There is
    // one more line on its own, which isn't a frame)

    localparam int LEFT = 16, TOP = 2;
    logic        blank_r, over;
    logic  [8:0] x;
    logic  [1:0] skip;
    logic  [7:0] lines;
    logic  [8:0] dark;                  // dots since the blanking began
    logic        frame, line;
    wire         begins = blank_r && !vid.blank;
    always_ff @(posedge clk) begin
        frame <= 0;
        line <= 0;
        blank_r <= vid.blank;
        if (vid.ce_pix) begin
            if (!vid.blank && x != '1)
                x <= x + 1'b1;
            dark <= !vid.blank ? 9'd0 : dark == '1 ? dark : dark + 1'b1;
        end
        if (dark == '1 && !over) begin
            over <= 1;
            frame <= lines[7];
            lines <= 0;
            skip <= 2'(TOP);
        end
        if (begins) begin
            over <= 0;
            lines <= lines + 1'b1;
            x <= 0;
            line <= skip == 0;
            if (skip != 0)
                skip <= skip - 1'b1;
        end
        if (cold) begin
            over <= 0;
            lines <= 0;
            dark <= 0;
        end
    end

    wire         o_blank, o_hs, o_vs, f_req, f_wr, b_done;
    wire  [22:2] f_a;
    wire  [31:0] f_d, b_q;
    wire   [3:0] o_q;
    logic  [1:0] seen;                  // frames since the start: the first isn't complete
    logic  [1:0] show_s;
    frame_store store (
        .clk(clk), .rst(rst || !running), .frame(frame), .line(line), .ce(vid.ce_pix && !vid.blank), .de(x >= 9'(LEFT)),
        .dot({vid.r, vid.g, vid.b, vid.l}),
        .b_req(f_req), .b_wr(f_wr), .b_a(f_a), .b_d(f_d), .b_q(b_q), .b_done(b_done),
        .px(px), .px_rst(px_rst), .q(o_q), .blank(o_blank), .hs(o_hs), .vs(o_vs)
    );
    sdram_ctl #(.CLK_HZ(35_468_952)) sdram (
        .clk(clk), .rst(rst), .ready(mem_ready), .en(1'b0), .a(23'd0), .wr(1'b0), .d(8'd0), .q(), .ok(),
        .b_req(f_req), .b_wr(f_wr), .b_a(f_a), .b_be(4'hf), .b_d(f_d), .b_q(b_q), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );
    // The TEA1002's colours: 75%, but for white, and a step of brightness (after MiSTer)
    function automatic logic [7:0] tea(input logic on, input logic l);
        tea = on ? (l ? 8'hff : 8'hbf) : l ? 8'h4b : 8'h00;
    endfunction
    always_ff @(posedge clk) begin
        if (frame && seen != '1)
            seen <= seen + 1'b1;
        if (!running)
            seen <= 0;
    end
    always_ff @(posedge px) begin
        show_s <= {show_s[0], seen == '1};
        rgb <= !show_s[1] || o_blank ? 24'd0 : o_q[3:1] == '1 ? 24'hffffff :
               {tea(o_q[3], o_q[0]), tea(o_q[2], o_q[0]), tea(o_q[1], o_q[0])};
        blank <= o_blank;
        hs <= o_hs;
        vs <= o_vs;
    end
endmodule

`default_nettype wire
