// An Atari STE, or an ST if the ROM is one's, without the board: MiSTeryNano's chipset and 68000 (atarist.v, from MiSTery,
// patched to have the keyboard outside), with 4 MB of RAM, a TOS from the SPI flash, and the
// launched image as its floppy or hard disk.
//
// clk is the chipset's, 32.085 MHz, clk2 twice that for the SDRAM: 0 the RAM, 400000 the ROM,
// 600000 the pictures for the output.
`include "flash_map.svh"
`default_nettype none

module machine #(
    parameter int ROM_WORDS = 131072
) (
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

    output wire         flash_clk,
    output wire         flash_cs_n,
    output wire         flash_mosi,
    input  wire         flash_miso,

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

    output logic        running
);
    localparam int HZ = 32_084_988;

    // ---------------------------------------------------------------------
    // Resets: the chipset itself runs as soon as there is memory; the CPU waits for the ROM
    // and the card, and for a while after a button or F12.

    wire         mem_ready, rom_ok, disk_ok, f12;
    logic  [2:0] rst2_s = '1;           // for clk2
    logic        porb;
    logic [18:0] res_t;                 // 16 ms
    always_ff @(posedge clk2)
        rst2_s <= {rst2_s[1:0], rst};
    always_ff @(posedge clk) begin
        porb <= !rst && mem_ready;
        running <= rom_ok && disk_ok && res_t == 0;
        if (res_t != 0)
            res_t <= res_t - 1'b1;
        if (reset_btn || f12 || rst)
            res_t <= '1;
        if (rst)
            running <= 0;
    end

    // ---------------------------------------------------------------------
    // Memory

    wire         ras_n, cash_n, casl_n, ram_we_n, ram_ref, rom_n;
    wire  [23:1] ram_a, rom_a;
    wire  [15:0] ram_d, ram_q, rom_q;
    wire         l_req, l_done;         // the loader's, on clk
    wire  [22:1] l_a;
    wire  [15:0] l_d;
    logic        l_t = 0, l_req_r;
    logic  [2:0] l_s;
    logic        ld_req, ld_t = 0;
    wire         ld_done;
    logic  [2:0] ack_s;
    wire         f_req, f_wr, f_take, f_valid;
    wire  [20:5] f_a;
    wire   [2:0] f_n;
    wire  [31:0] f_d, f_q;

    always_ff @(posedge clk) begin
        l_req_r <= l_req;
        if (l_req && !l_req_r)
            l_t <= !l_t;
        ack_s <= {ack_s[1:0], ld_t};
    end
    assign l_done = ack_s[2] != ack_s[1];
    always_ff @(posedge clk2) begin
        l_s <= {l_s[1:0], l_t};
        if (l_s[2] != l_s[1])
            ld_req <= 1;
        else if (ld_done)
            ld_req <= 0;
        if (ld_done)
            ld_t <= !ld_t;
        if (rst2_s[2])
            ld_req <= 0;
    end
    st_mem mem (
        .clk(clk), .clk2(clk2), .rst(rst2_s[2]), .ready(mem_ready),
        .ras(!ras_n && !ram_a[23]), .refresh(ram_ref), .we(!ram_we_n), .ds(~{cash_n, casl_n}),
        .a(ram_a[22:1]), .d(ram_d), .q(ram_q),
        .rom(!rom_n), .rom_a({1'b0, rom_a[17:1]}), .rom_q(rom_q),
        .ld_req(ld_req), .ld_a(l_a), .ld_d(l_d), .ld_done(ld_done),
        .f_req(f_req), .f_wr(f_wr), .f_a(f_a), .f_take(f_take), .f_n(f_n), .f_d(f_d), .f_valid(f_valid), .f_q(f_q),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );
    wire         plain;                 // the ROM is an ST's: be one, without the STE's extras
    st_rom #(.WORDS(ROM_WORDS), .FLASH_BASE(`FLASH_ATARIST_ROM), .CLK_HZ(HZ)) loader (
        .clk(clk), .rst(rst), .start(mem_ready), .done(rom_ok), .error(), .st_rom_in(plain),
        .flash_clk(flash_clk), .flash_cs_n(flash_cs_n), .flash_mosi(flash_mosi), .flash_miso(flash_miso),
        .req(l_req), .a(l_a), .d(l_d), .ack(l_done)
    );

    // ---------------------------------------------------------------------
    // The disk

    wire         floppy, hard, mounted, d_put;
    wire  [31:0] d_size, f_lba, h_lba;
    wire   [1:0] fd_rd, fd_wr, hd_rd, hd_wr;
    wire         fd_ack, hd_ack, hd_done;
    wire   [7:0] fd_d, hd_d, d_q;
    wire   [8:0] d_at;
    st_disk #(.CLK_HZ(HZ)) disk (
        .clk(clk), .rst(rst), .ready(disk_ok), .floppy(floppy), .hard(hard), .mounted(mounted), .size(d_size),
        .f_rd(fd_rd[0]), .f_wr(fd_wr[0]), .f_lba(f_lba), .f_ack(fd_ack), .f_d(fd_d),
        .h_rd(hd_rd[0]), .h_wr(hd_wr[0]), .h_lba(h_lba), .h_ack(hd_ack), .h_done(hd_done), .h_d(hd_d),
        .at(d_at), .put(d_put), .q(d_q),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso)
    );

    // ---------------------------------------------------------------------
    // The chipset

    wire   [3:0] r, g, b;
    wire         hs_n, vs_n, kbd_reset, kbd_rx, kbd_tx;
    wire  [14:0] snd_l, snd_r;
    atarist st (
        .clk_32(clk), .porb(porb), .resb(running),
        .mono_detect(1'b1), .r(r), .g(g), .b(b), .hsync_n(hs_n), .vsync_n(vs_n), .de(), .blank_n(),
        .kbd_reset(kbd_reset), .ikbd_rx(kbd_rx), .ikbd_tx(kbd_tx),
        .audio_mix_l(snd_l), .audio_mix_r(snd_r),
        .sd_lba(f_lba), .sd_rd(fd_rd), .sd_wr(fd_wr), .sd_ack(fd_ack), .sd_buff_addr(d_at), .sd_dout(d_q), .sd_din(fd_d),
        .sd_dout_strobe(d_put && fd_ack), .sd_img_mounted({1'b0, mounted && hard, 1'b0, mounted && floppy}), .sd_img_size({32'd0, d_size}),
        .acsi_rd_req(hd_rd), .acsi_wr_req(hd_wr), .acsi_sd_lba(h_lba), .acsi_sd_done(hd_done), .acsi_sd_busy(hd_ack),
        .acsi_sd_rd_byte_strobe(d_put && hd_ack), .acsi_sd_rd_byte(d_q), .acsi_sd_wr_byte(hd_d), .acsi_sd_byte_addr(d_at),
        .rtc(12'd0),
        .serial_status(), .serial_tx_available(), .serial_tx_strobe(1'b0), .serial_tx_data(),
        .serial_rx_available(), .serial_rx_strobe(1'b0), .serial_rx_data(8'd0),
        .midi_rx(1'b1), .midi_tx(),
        .parallel_strobe_oe(), .parallel_strobe_in(1'b1), .parallel_strobe_out(), .parallel_data_oe(),
        .parallel_data_in(8'hff), .parallel_data_out(), .parallel_busy(1'b1),
        .ste(!plain), .mste(1'b0), .enable_extra_ram(1'b0), .blitter_en(1'b1), .floppy_protected(2'b00), .cubase_en(1'b0),
        .ram_ras_n(ras_n), .ram_cash_n(cash_n), .ram_casl_n(casl_n), .ram_we_n(ram_we_n), .ram_ref(ram_ref),
        .ram_addr(ram_a), .ram_data_in(ram_d), .ram_data_out(ram_q),
        .rom_n(rom_n), .rom_addr(rom_a), .rom_data_out(rom_q), .rom_stream(), .rom_stream_ok(1'b0),
        .rom_stream_hit(), .rom_stream_word(), .rom_stream_buf(), .leds()
    );
    // (its filter has to find the offset first, which would be heard)
    wire  [15:0] f_l, f_r;
    logic [21:0] quiet_t;
    audio48 audio (
        .clk(clk), .rst(rst || !running), .l({snd_l, 1'b0}), .r({snd_r, 1'b0}),
        .px(px), .valid(aud_valid), .out_l(f_l), .out_r(f_r)
    );
    always_ff @(posedge clk)
        if (!running)
            quiet_t <= '1;
        else if (quiet_t != 0)
            quiet_t <= quiet_t - 1'b1;
    assign aud_l = quiet_t == 0 ? f_l : 16'd0;
    assign aud_r = quiet_t == 0 ? f_r : 16'd0;

    // ---------------------------------------------------------------------
    // Keyboard, mouse, joysticks

    wire         rin_valid, k_first, k_last;
    wire  [47:0] rin_rpt;
    wire   [7:0] key;
    wire  [11:0] joy1, joy2;
    logic        f12_r;
    remote_kbd #(.CLK_HZ(HZ)) kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    hid_scan hid (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .key(key), .first(k_first), .last(k_last), .joy1(joy1), .joy2(joy2)
    );
    always_ff @(posedge clk)
        f12_r <= key == 8'h45;
    assign f12 = f12_r;
    st_ikbd ikbd (
        .clk(clk), .rst(kbd_reset), .rx(kbd_rx), .tx(kbd_tx), .key(key), .first(k_first), .last(k_last), .pad1(joy1), .pad2(joy2),
        .m_valid(rpt_valid && (rpt_port ? typ[3:2] : typ[1:0]) == 2'd2), .m_btn(rpt[7:0]), .m_dx(rpt[15:8]), .m_dy(rpt[23:16])
    );

    // ---------------------------------------------------------------------
    // Picture

    wire  [11:0] c;
    st_frame frame (
        .clk(clk), .clk2(clk2), .rst(rst2_s[2]), .hs_n(hs_n), .vs_n(vs_n), .dot({r, g, b}),
        .f_req(f_req), .f_wr(f_wr), .f_a(f_a), .f_take(f_take), .f_n(f_n), .f_d(f_d), .f_valid(f_valid), .f_q(f_q),
        .px(px), .px_rst(px_rst), .q(c), .blank(blank), .hs(hs), .vs(vs)
    );
    assign rgb = blank ? 24'd0 : {{2{c[11:8]}}, {2{c[7:4]}}, {2{c[3:0]}}};
endmodule

// Parts of atarist.v for machines that this isn't: the Mega STE's cache, Cubase's dongles
module mste_cache (
    input  wire         clk, enable, flush,
    input  wire  [23:1] addr,
    input  wire         as_n, rw, uds_n, lds_n, supervisor,
    input  wire  [15:0] din, bus_din,
    input  wire         bus_latch,
    output wire         hit,
    output wire  [15:0] dout
);
    assign hit = 1'b0;
    assign dout = 16'hffff;
endmodule

module cubase2_dongle (
    input  wire         clk, reset, uds_n,
    input  wire   [7:0] A,
    output wire   [7:0] D
);
    assign D = 8'hff;
endmodule

module cubase3_dongle (
    input  wire         clk, reset, rom3_n, a8,
    output wire         d8
);
    assign d8 = 1'b1;
endmodule

`default_nettype wire
