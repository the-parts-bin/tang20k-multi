// An Amiga, without the board: Minimig's chipset and a 68000 (nanomig.v, patched a little), with
// a Kickstart from the SPI flash and the launched image as its floppies or hard disk. With a
// Kickstart 1.x it is an A500 (OCS, 512 KB of chip RAM and as much slow RAM), which is what the
// games of that time want, with a newer one an A600 with more: ECS, 2 MB, 1 MB.
//
// clk is the chipset's, 28.375 MHz, clk2 twice that for the SDRAM.
`include "flash_map.svh"
`default_nettype none

module machine #(
    parameter int ROM_WORDS = 524288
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
    localparam int HZ = 28_375_160;

    // ---------------------------------------------------------------------
    // Resets

    wire         mem_ready, rom_ok, disk_ok, old, reset_keys;
    logic        f11, f12, scroll;
    logic  [2:0] rst2_s = '1;           // for clk2
    logic [18:0] res_t;                 // 18 ms
    always_ff @(posedge clk2)
        rst2_s <= {rst2_s[1:0], rst};
    always_ff @(posedge clk) begin
        running <= rom_ok && disk_ok && res_t == 0;
        if (res_t != 0)
            res_t <= res_t - 1'b1;
        if (reset_btn || f12 || reset_keys || rst)
            res_t <= '1;
        if (rst)
            running <= 0;
    end

    // ---------------------------------------------------------------------
    // Memory

    wire         clk7_en, oe_n, we_n, bhe_n, ble_n, refresh;
    wire  [23:1] ram_a;
    wire  [15:0] ram_d, ram_q;
    wire         l_req, l_ack;
    wire  [22:1] l_a;
    wire  [15:0] l_d;
    wire         w_req, w_take, r_req, r_take, r_valid;
    wire  [18:0] w_at, r_at;
    wire  [95:0] w_d;
    wire  [31:0] r_q;
    ami_mem mem (
        .clk(clk), .clk2(clk2), .rst(rst2_s[2]), .ready(mem_ready),
        .clk7_en(clk7_en), .oe_n(oe_n), .we_n(we_n), .refresh(refresh), .ds_n({bhe_n, ble_n}), .a(ram_a[22:1]), .d(ram_d), .q(ram_q),
        .ld_req(l_req), .ld_a(l_a), .ld_d(l_d), .ld_ack(l_ack),
        .w_req(w_req), .w_at(w_at), .w_d(w_d), .w_take(w_take), .r_req(r_req), .r_at(r_at), .r_take(r_take), .r_valid(r_valid), .r_q(r_q),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );
    ami_rom #(.WORDS(ROM_WORDS), .FLASH_BASE(`FLASH_AMIGA_ROM), .CLK_HZ(HZ)) loader (
        .clk(clk), .rst(rst), .start(mem_ready), .done(rom_ok), .old(old),
        .flash_clk(flash_clk), .flash_cs_n(flash_cs_n), .flash_mosi(flash_mosi), .flash_miso(flash_miso),
        .req(l_req), .a(l_a), .d(l_d), .ack(l_ack)
    );

    // ---------------------------------------------------------------------
    // The disks

    wire         two, d_busy, d_done, d_put;
    wire   [7:0] d_mounted, d_rd, d_wr, d_q, d_d;
    wire  [31:0] d_size, d_sector;
    wire   [8:0] d_at;
    ami_disk #(.CLK_HZ(HZ)) disk (
        .clk(clk), .rst(rst), .change(f11), .ready(disk_ok), .two(two), .mounted(d_mounted), .size(d_size),
        .rd(d_rd), .wr(d_wr), .sector(d_sector), .busy(d_busy), .done(d_done), .at(d_at), .put(d_put), .q(d_q), .d(d_d),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso)
    );

    // ---------------------------------------------------------------------
    // The Amiga

    wire         hs_n, vs_n, k_level, k_ack;
    wire   [3:0] r, g, b;
    wire  [14:0] snd_l, snd_r;
    wire   [7:0] k_code;
    wire  [11:0] pad1, pad2;
    wire   [3:0] quad;
    wire         mouse = typ[1:0] == 2'd2 || typ[3:2] == 2'd2;
    logic  [2:0] m_btn;
    nanomig ami (
        .clk_sys(clk), .reset(!running), .por(rst), .clk7_en(clk7_en), .clk7n_en(), .cpu_nrst_out(),
        .pwr_led(), .fdd_led(), .fdd_step_n(), .hdd_led(),
        .hs(hs_n), .vs(vs_n), .r(r), .g(g), .b(b), .display_pal(), .native_timing(), .long_frame(), .interlace(),
        .memory_config(old ? 8'b0000_01_00 : 8'b0000_10_11), .fastram_config(3'd0), .cpu_config(2'd0),
        .chipset_config(old ? 6'b000000 : 6'b001000), .floppy_config({1'b0, two, 2'b00}), .video_config(4'd0), .ide_config({5'b10000, !old}),
        .audio_left(snd_l), .audio_right(snd_r),
        .mouse_buttons(m_btn), .kbd_mouse_level(k_level), .kbd_mouse_type(2'd2), .kbd_mouse_data(k_code), .keyboard_ack(k_ack),
        .joystick0({2'd0, pad1[5:0]}), .joystick1(mouse ? {4'd0, quad} : {2'd0, pad2[5:0]}),
        .uart_tx(), .uart_rx(1'b1),
        .sdc_img_mounted(d_mounted), .sdc_img_size({32'd0, d_size}), .sdc_rd(d_rd), .sdc_wr(d_wr), .sdc_sector(d_sector),
        .sdc_busy(d_busy), .sdc_done(d_done), .sdc_byte_in_strobe(d_put), .sdc_byte_addr(d_at), .sdc_byte_in_data(d_q), .sdc_byte_out_data(d_d),
        .ram_data(ram_d), .ramdata_in(ram_q), .chip48(48'd0), .refresh(refresh), .ram_address(ram_a),
        ._ram_bhe(bhe_n), ._ram_ble(ble_n), ._ram_we(we_n), ._ram_oe(oe_n),
        .fastram_sel(), .fastram_addr(), .fastram_lds(), .fastram_uds(), .fastram_dout(16'd0), .fastram_dout48(48'd0),
        .fastram_din(), .fastram_wr(), .fastram_ready(1'b0)
    );

    // (the filter has to find the offset first, which would be heard)
    wire  [15:0] f_l, f_r;
    logic [21:0] quiet_t;
    audio48 audio (
        .clk(clk), .rst(rst || !running), .l({snd_l, 1'b0}), .r({snd_r, 1'b0}), .px(px), .valid(aud_valid), .out_l(f_l), .out_r(f_r)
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
    remote_kbd #(.CLK_HZ(HZ)) kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    hid_scan hid (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .key(key), .first(k_first), .last(k_last), .joy1(pad1), .joy2(pad2)
    );
    wire         m_valid = rpt_valid && (rpt_port ? typ[3:2] : typ[1:0]) == 2'd2;
    ami_input in (
        .clk(clk), .rst(rst || !running), .key(key), .first(k_first), .last(k_last), .reset_keys(reset_keys),
        .level(k_level), .code_out(k_code), .ack(k_ack), .m_valid(m_valid), .m_dx(rpt[15:8]), .m_dy(rpt[23:16]), .quad(quad)
    );

    // Ours: seen in one round of the keys, and then no more until they have been up in one
    logic  [1:0] seen, held;            // {F11, Scroll Lock}
    logic        crop;
    always_ff @(posedge clk) begin
        f12 <= key == 8'h45;
        f11 <= 0;
        scroll <= 0;
        if (key == 8'h44) seen[1] <= 1;
        if (key == 8'h47) seen[0] <= 1;
        if (k_last) begin
            seen <= 0;
            held <= seen;
            {f11, scroll} <= seen & ~held;
        end
        if (scroll)
            crop <= !crop;
        if (m_valid)
            m_btn <= rpt[2:0];
        if (!mouse)
            m_btn <= 0;
        if (rst) begin
            seen <= 0;
            held <= 0;
            crop <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Picture

    wire  [11:0] c;
    ami_frame frame (
        .clk(clk), .clk2(clk2), .rst(rst2_s[2]), .hs_n(hs_n), .vs_n(vs_n), .dot({r, g, b}), .crop(crop),
        .w_req(w_req), .w_at(w_at), .w_d(w_d), .w_take(w_take), .r_req(r_req), .r_at(r_at), .r_take(r_take), .r_valid(r_valid), .r_q(r_q),
        .px(px), .px_rst(px_rst), .q(c), .blank(blank), .hs(hs), .vs(vs)
    );
    assign rgb = blank ? 24'd0 : {{2{c[11:8]}}, {2{c[7:4]}}, {2{c[3:0]}}};
endmodule

`default_nettype wire
