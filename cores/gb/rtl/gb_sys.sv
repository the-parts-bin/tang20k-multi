// The Game Boy and Game Boy Color without the board: MiSTer's machine as Open Pocket
// GBC has it for the Tang Nano 20K (cache/pocketgbc), its cartridge in the SDRAM and
// from the SD card, picture and sound for the HDMI output, buttons.
//
// The SDRAM: 000000 the cartridge's ROM, up to 4 MB, 600000 its RAM and, behind that, its
// clock, 640000 what the card has of both, 700000 three pictures.
`default_nettype none

module gb_sys #(
    parameter int SAVE_QUIET = 33_750_000,
    parameter int SAVE_LATEST = 337_500_000,
    parameter bit FAST = 0              // no logo at the start
) (
    input  wire         clk,            // 33.75 MHz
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

    input  wire         flush,          // write what there is to save now
    output wire         saving,
    output logic        running,
    output logic        fault,          // no game, or a file that is too large
    output logic        missing         // it needs a chip that isn't here
);
    // ---------------------------------------------------------------------
    // The game: the whole file, less the 512 bytes that some copiers put in
    // front (then its sectors are odd in number)

    wire         loading, rom_valid, eof, mem_ready;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    logic [22:0] n;                     // bytes seen
    logic        loaded, ld_req, ld_word;
    logic [21:0] ld_a;
    logic  [7:0] ld_d, ld_low;
    wire         header = sectors[0] && sectors != 1;
    wire  [27:0] size = header ? sectors - 1'b1 : sectors;
    wire         too_big = size > 28'd8192;
    wire  [21:0] at = 22'(n - (header ? 23'd512 : 23'd0));
    logic        has_clock;             // MBC3 with its clock

    wire         save_ready, save_fault, b_done;
    wire  [31:0] save_base, b_q;
    wire         c_req, c_write, c_done, c_err, c_idle, c_we;
    wire   [8:0] c_sec, c_addr;
    wire   [7:0] c_wdata, c_rdata;

    rom_reader #(.CLK_HZ(33_750_000), .SEC_BITS(9), .SAVE_SECTORS(257)) reader (
        .clk(clk), .rst(rst || !mem_ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(save_base), .s_req(c_req), .s_write(c_write), .s_sec(c_sec), .s_done(c_done),
        .s_err(c_err), .s_idle(c_idle), .s_addr(c_addr), .s_we(c_we), .s_wdata(c_wdata), .rdata(c_rdata)
    );

    wire         ld_done;
    always_ff @(posedge clk) begin
        ld_word <= 0;
        if (ld_done)
            ld_req <= 0;
        if (!loading && !eof)
            n <= 0;                     // (also when it starts again)
        else if (rom_valid) begin
            n <= n + 1'b1;
            if (!(header && n < 23'd512)) begin
                ld_req <= 1;
                ld_a <= at;
                ld_d <= rom_data;
                ld_low <= ld_d;
                ld_word <= at[0];
                if (at == 22'h147) begin
                    has_clock <= rom_data == 8'h0f || rom_data == 8'h10;
                    case (rom_data)
                    8'h00, 8'h01, 8'h02, 8'h03, 8'h05, 8'h06, 8'h08, 8'h09, 8'h0f, 8'h10, 8'h11, 8'h12, 8'h13,
                    8'h19, 8'h1a, 8'h1b, 8'h1c, 8'h1d, 8'h1e, 8'hff: missing <= 0;
                    default: missing <= 1;
                    endcase
                end
            end
        end
        if (eof && !loaded && !fault && !ld_req) begin
            loaded <= n > 23'd1024 && !missing;
            fault <= n <= 23'd1024 || missing;
        end
        if ((loading && too_big) || save_fault)
            fault <= 1;
        if (rst) begin
            loaded <= 0;
            fault <= 0;
            missing <= 0;
            ld_req <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The machine

    logic        reset = 1, clock_ready;
    always_ff @(posedge clk)
        reset <= rst || !save_ready || !clock_ready || reset_btn;
    assign running = !reset;

    wire         ce, ce_n, ce_2x;
    ce_gen ces (.clk_sys(clk), .pause(1'b0), .fast(1'b0), .slow(1'b0), .ce(ce), .ce_n(ce_n), .ce_2x(ce_2x), .paused());

    wire  [14:0] cart_a;
    wire         cart_a15, cart_rd, cart_wr, cart_oe, cart_ncs, is_cram, cram_wr, speed, gbc_game;
    wire   [7:0] cart_do, cart_di, cart_q, ram_last;
    wire  [22:0] mbc_a;
    wire  [16:0] cram_a;
    wire         has_save;
    wire  [15:0] al, ar;
    wire         lcd_en, lcd_on, lcd_vs;
    wire  [14:0] lcd_d;
    wire   [1:0] lcd_mode, joy_sel;
    wire  [47:0] rtc_now;
    wire         rtc_used;
    logic        color;                 // the game is for the Game Boy Color
    always_ff @(posedge clk)
        if (reset)
            color <= gbc_game;

    wire   [7:0] pad1, pad2;            // {right, left, down, up, start, select, B, A}
    wire   [1:0] lr;
    wire   [3:0] keys = ({~pad1[5], ~pad1[4], ~pad1[6], ~pad1[7]} | {4{joy_sel[0]}})
                      & (~pad1[3:0] | {4{joy_sel[1]}});

    gb machine (
        .reset(reset), .clk_sys(clk), .ce(ce), .ce_n(ce_n), .ce_2x(ce_2x),
        .joystick(8'd0), .isGBC(color), .real_cgb_boot(1'b0), .isSGB(1'b0), .extra_spr_en(1'b0),
        .ext_bus_addr(cart_a), .ext_bus_a15(cart_a15), .cart_rd(cart_rd), .cart_wr(cart_wr),
        .cart_do(cart_do), .cart_di(cart_di), .cart_oe(cart_oe), .nCS(cart_ncs), .PHI(), .sdram_rd(),
        .cgb_boot_download(1'b0), .dmg_boot_download(1'b0), .sgb_boot_download(1'b0),
        .ioctl_wr(1'b0), .ioctl_addr(25'd0), .ioctl_dout(16'd0),
        .boot_gba_en(1'b0), .fast_boot_en(FAST),
        .audio_l(al), .audio_r(ar), .audio_channels(), .audio_no_pops(1'b0), .megaduck(1'b0),
        .lcd_clkena(lcd_en), .lcd_data(lcd_d), .lcd_data_gb(), .lcd_mode(lcd_mode), .lcd_on(lcd_on), .lcd_vsync(lcd_vs),
        .joy_p54(joy_sel), .joy_din(keys), .speed(speed), .DMA_on(),
        .gg_reset(1'b0), .gg_en(1'b0), .gg_code(129'd0), .gg_available(),
        .sc_int_clock2(), .serial_clk_in(1'b1), .serial_clk_out(), .serial_data_in(1'b1), .serial_data_out(),
        .increaseSSHeaderCount(1'b0), .cart_ram_size(8'd0), .save_state(1'b0), .load_state(1'b0),
        .savestate_number(2'd0), .sleep_savestate(), .savestate_ovr(),
        .SaveStateExt_Din(), .SaveStateExt_Adr(), .SaveStateExt_wren(), .SaveStateExt_rst(),
        .SaveStateExt_Dout(64'd0), .SaveStateExt_load(),
        .Savestate_CRAMAddr(), .Savestate_CRAMRdEn(), .Savestate_CRAMRWrEn(), .Savestate_CRAMWriteData(),
        .Savestate_CRAMReadData(16'd0), .SAVE_out_Din(), .SAVE_out_Dout(64'd0), .SAVE_out_Adr(),
        .SAVE_out_rnw(), .SAVE_out_ena(), .SAVE_out_be(), .SAVE_out_done(1'b0),
        .savestate_sdram_busy(1'b0), .rewind_on(1'b0), .rewind_active(1'b0)
    );

    logic        bk_rtc_wr;
    logic  [2:0] bk_n;
    wire  [15:0] bk_d;
    logic        ce_32k;
    logic  [9:0] div_32k = 0;
    always_ff @(posedge clk) begin      // (32.96 kHz: as fast as the rest is)
        div_32k <= div_32k + 1'b1;
        ce_32k <= div_32k == 0;
    end
    cart_top cart (
        .reset(reset), .clk_sys(clk), .ce_cpu(ce), .ce_cpu2x(ce_2x), .speed(speed),
        .megaduck(1'b0), .duck_md0_mode(1'b0), .mapper_sel(3'd0),
        .cart_addr(cart_a), .cart_a15(cart_a15), .cart_rd(cart_rd), .cart_wr(cart_wr),
        .cart_do(cart_do), .cart_di(cart_di), .cart_oe(cart_oe), .nCS(cart_ncs), .mbc_addr(mbc_a),
        .dn_write(), .cart_ready(), .is_cram_addr(is_cram), .cram_rd(), .cram_wr(cram_wr), .cram_bram_wr(),
        .cram_addr(cram_a), .cart_download(loading), .ram_mask_file(ram_last), .ram_size(), .has_save(has_save),
        .bram_save(), .isGBC_game(gbc_game), .isSGB_game(),
        .ioctl_download(loading), .ioctl_wr(ld_word), .ioctl_addr({3'd0, ld_a[21:1], 1'b0}),
        .ioctl_dout({ld_d, ld_low}), .ioctl_wait(),
        .bk_wr(1'b0), .bk_rtc_wr(bk_rtc_wr), .bk_addr({14'd0, bk_n}), .bk_data(bk_d), .bk_q(), .img_size(64'd0),
        .rom_di(cart_q), .joystick_analog_0(16'd0),
        .ce_32k(ce_32k), .RTC_time(33'd0), .RTC_timestampOut(), .RTC_savedtimeOut(rtc_now), .RTC_inuse(rtc_used),
        .SaveStateExt_Din(64'd0), .SaveStateExt_Adr(10'd0), .SaveStateExt_wren(1'b0), .SaveStateExt_rst(rst),
        .SaveStateExt_Dout(), .savestate_load(1'b0), .savestate_ovr(1'b0),
        .Savestate_CRAMAddr(20'd0), .Savestate_CRAMRWrEn(1'b0), .Savestate_CRAMWriteData(16'd0),
        .Savestate_CRAM_Q(), .rumbling()
    );

    // ---------------------------------------------------------------------
    // The SDRAM. The cartridge's next byte is on its way as soon as its address
    // is there, 24 clocks or, at double speed, 12 before the CPU takes it. The
    // others take turns.

    wire         cart_ok;
    wire         m_req, m_wr, m_card, m_done;
    wire  [17:0] m_a;
    wire   [7:0] m_d;
    logic        r_req, r_wr;           // the clock's word
    wire         r_done;
    wire  [17:0] r_a = {9'(ram_last) + 9'd1, 9'd0};    // behind the RAM
    wire         wq_empty, f_req, f_done, vs_event;
    wire   [5:0] wq_level;
    wire  [20:0] wq_a;
    wire  [31:0] wq_d;
    wire  [15:0] f_a;
    wire   [1:0] rd_buf, newest;

    enum logic [2:0] {NOBODY, LOAD, SAVE, CLOCK, DRAW, SHOW} who;
    always_ff @(posedge clk)
        if (rst)
            who <= NOBODY;
        else if (who != NOBODY) begin
            if (b_done)
                who <= NOBODY;
        end else if (ld_req)
            who <= LOAD;
        else if (!wq_empty && wq_level >= 6'd8)
            who <= DRAW;
        else if (f_req)
            who <= SHOW;
        else if (!wq_empty)
            who <= DRAW;
        else if (r_req)
            who <= CLOCK;
        else if (m_req)
            who <= SAVE;
    assign ld_done = b_done && who == LOAD;
    assign m_done = b_done && who == SAVE;
    assign r_done = b_done && who == CLOCK;
    assign f_done = b_done && who == SHOW;

    logic [22:0] b_a;
    logic  [3:0] b_be;
    logic [31:0] b_d;
    logic        b_wr;
    always_comb begin
        b_a = {1'b0, ld_a};
        b_be = 4'b0001 << ld_a[1:0];
        b_d = {4{ld_d}};
        b_wr = 1;
        case (who)
        SAVE: begin
            b_a = {4'b1100, m_card, m_a};
            b_be = 4'b0001 << m_a[1:0];
            b_d = {4{m_d}};
            b_wr = m_wr;
        end
        CLOCK: begin
            b_a = {5'b11000, r_a};
            b_be = 4'b1111;
            b_d = {3'b101, rtc_now[28:0]};
            b_wr = r_wr;
        end
        DRAW: begin
            b_a = {wq_a, 2'b00};
            b_be = 4'b1111;
            b_d = wq_d;
        end
        SHOW: begin
            b_a = {5'b11100, f_a, 2'b00};
            b_wr = 0;
        end
        default: ;
        endcase
    end

    sdram_ctl #(.CLK_HZ(33_750_000)) mem (
        .clk(clk), .rst(rst), .ready(mem_ready),
        .en(running), .a(is_cram ? {6'b110000, cram_a} : {1'b0, mbc_a[21:0]}),
        .wr(cram_wr && running), .d(cart_di), .q(cart_q), .ok(cart_ok),
        .b_req(who != NOBODY), .b_wr(b_wr), .b_a(b_a[22:2]), .b_be(b_be), .b_d(b_d), .b_q(b_q), .b_done(b_done),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    // ---------------------------------------------------------------------
    // What it saves: the RAM, as other emulators' files have it, and in the sector
    // behind it one word with an MBC3's clock, which goes on from there the
    // next time (there is nothing on the board that knows how long that was)

    cart_save #(.QUIET(SAVE_QUIET), .LATEST(SAVE_LATEST), .SEC_BITS(9)) save (
        .clk(clk), .rst(rst), .start(loaded), .battery(has_save || has_clock),
        .last(9'(ram_last) + 9'(has_clock)),
        .ready(save_ready), .fault(save_fault), .writing(saving),
        .touched(running && (cram_wr || (flush && rtc_used))), .flush(flush),
        .save_base(save_base), .c_req(c_req), .c_write(c_write), .sec(c_sec), .c_done(c_done), .c_err(c_err),
        .c_idle(c_idle), .c_addr(c_addr), .c_we(c_we), .c_wdata(c_wdata), .c_rdata(c_rdata),
        .m_req(m_req), .m_wr(m_wr), .m_card(m_card), .m_a(m_a), .m_d(m_d),
        .m_q(b_q[{m_a[1:0], 3'b000} +: 8]), .m_done(m_done)
    );

    logic [28:0] rtc_r;
    logic [31:0] word;
    logic        bk_on;
    assign bk_d = !bk_n[1] ? 16'hffff : bk_n[0] ? word[31:16] : word[15:0];
    always_ff @(posedge clk) begin
        bk_rtc_wr <= 0;
        if (r_done)
            r_req <= 0;
        if (!save_ready) begin
            clock_ready <= 0;
            bk_n <= 0;
            bk_on <= 0;
        end else if (!clock_ready) begin
            // Into the clock, by the way that MiSTer's files take: the time of
            // saving (always past, so that nothing is made up for), the clock, go
            if (!has_clock)
                clock_ready <= 1;
            else if (!bk_on) begin
                r_wr <= 0;
                r_req <= !r_done;
                if (r_done) begin
                    clock_ready <= b_q[31:29] != 3'b101;
                    word <= {3'd0, b_q[28:0]};
                    bk_on <= 1;
                end
            end else if (!bk_rtc_wr)
                bk_rtc_wr <= 1;
            else begin
                bk_n <= bk_n + 1'b1;
                clock_ready <= bk_n == 3'd5;
            end
        end else if (has_clock && running && !r_req && rtc_now[28:0] != rtc_r) begin
            rtc_r <= rtc_now[28:0];
            r_wr <= 1;
            r_req <= 1;
        end
        if (rst) begin
            r_req <= 0;
            clock_ready <= 0;
            bk_n <= 0;
            bk_on <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Buttons, picture and sound

    wire         rin_valid;
    wire  [47:0] rin_rpt;
    remote_kbd #(.CLK_HZ(33_750_000)) kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    pads pads (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .pad1(pad1), .pad2(pad2), .lr(lr)
    );

    // L and R go through the colours for games without any: grey first
    logic  [2:0] palette;
    logic  [1:0] lr_r;
    always_ff @(posedge clk) begin
        lr_r <= lr;
        if (lr[1] && !lr_r[1])
            palette <= palette == 3'd5 ? 3'd0 : palette + 1'b1;
        if (lr[0] && !lr_r[0])
            palette <= palette == 3'd0 ? 3'd5 : palette - 1'b1;
        if (rst)
            palette <= 0;
    end

    fb_writer pictures (
        .clk(clk), .reset(reset), .ce(ce), .isGBC(color), .lcd_clkena(lcd_en), .lcd_data(lcd_d),
        .lcd_mode(lcd_mode), .lcd_on(lcd_on), .lcd_vsync(lcd_vs), .vs_event(vs_event), .rd_buf(rd_buf), .newest(newest),
        .wq_empty(wq_empty), .wq_addr(wq_a), .wq_data(wq_d), .wq_level(wq_level), .wq_pop(b_done && who == DRAW),
        .fb_en(1'b1), .px_we(), .px_first(), .px_data()
    );
    logic  [1:0] fault_s, missing_s;
    always_ff @(posedge px) begin
        fault_s <= {fault_s[0], fault};
        missing_s <= {missing_s[0], missing};
    end
    gb_video video (
        .clk(clk), .rst(rst), .newest(newest), .vs_event(vs_event), .rd_buf(rd_buf),
        .f_req(f_req), .f_a(f_a), .f_q(b_q), .f_done(f_done), .color(color), .palette(palette),
        .px(px), .px_rst(px_rst), .show(running),
        .backdrop(fault_s[1] ? (missing_s[1] ? 24'h101060 : 24'h601010) : 24'h000000),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs)
    );
    audio48 #(.LP(8)) audio (
        .clk(clk), .rst(rst || !running), .l(al), .r(ar),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );
endmodule

`default_nettype wire
