// The Mega Drive without the board: Gen Thang's machine (md_machine.sv), its
// cartridge in the SDRAM and from the SD card, picture and sound for the HDMI output,
// controllers.
//
// The machine and the SDRAM have clk; all else has clk_z, half as fast and from the
// same PLL, and hands over one thing at a time.
//
// The SDRAM: md_sdram.sv.
`default_nettype none

module md_sys #(
    parameter int SAVE_QUIET = 27_000_000,
    parameter int SAVE_LATEST = 260_000_000
) (
    input  wire         clk,            // 54 MHz
    input  wire         clk_z,          // 27 MHz
    input  wire         rst,            // (clk_z)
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
    output logic        fault           // no game, or a file that is too large
);
    // ---------------------------------------------------------------------
    // The game: the whole file

    localparam int MOST = 11264;        // sectors: 5.5 MB

    wire         loading, rom_valid, eof;
    wire   [7:0] rom_data;
    wire  [27:0] sectors;
    logic [22:0] n;                     // bytes seen
    logic        loaded, ld_req, ready;
    logic [22:0] ld_a;
    logic  [7:0] ld_d;
    wire         too_big = sectors > 28'(MOST);

    wire         save_ready, save_fault, b_done;
    wire  [31:0] save_base, b_q;
    wire         c_req, c_write, c_done, c_err, c_idle, c_we;
    wire   [6:0] c_sec;
    wire   [8:0] c_addr;
    wire   [7:0] c_wdata, c_rdata;

    rom_reader #(.CLK_HZ(27_000_000), .GAP(12), .SEC_BITS(7), .SAVE_SECTORS(128)) reader (
        .clk(clk_z), .rst(rst || !ready),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loading && too_big), .eof(eof),
        .sectors(sectors),
        .save_base(save_base), .s_req(c_req), .s_write(c_write), .s_sec(c_sec), .s_done(c_done),
        .s_err(c_err), .s_idle(c_idle), .s_addr(c_addr), .s_we(c_we), .s_wdata(c_wdata), .rdata(c_rdata)
    );

    always_ff @(posedge clk_z) begin
        if (b_done)
            ld_req <= 0;
        if (!loading && !eof)
            n <= 0;                     // (also when it starts again)
        else if (rom_valid) begin
            n <= n + 1'b1;
            ld_req <= 1;
            ld_a <= n;
            ld_d <= rom_data;
        end
        if (eof && !loaded && !fault && !ld_req) begin
            loaded <= n > 23'd512;
            fault <= n <= 23'd512;
        end
        if ((loading && too_big) || save_fault)
            fault <= 1;
        if (rst) begin
            loaded <= 0;
            fault <= 0;
            ld_req <= 0;
        end
    end

    wire         ram, japan, q_fmbusy, q_noram, q_sram, q_eeprom, q_schan, q_fifo;
    wire   [6:0] ram_last;
    md_header header (
        .clk(clk_z), .rst(rst || (!loading && !eof)), .valid(rom_valid), .n(n), .d(rom_data),
        .ram(ram), .last(ram_last), .japan(japan), .q_fmbusy(q_fmbusy), .q_noram(q_noram), .q_sram(q_sram),
        .q_eeprom(q_eeprom), .q_schan(q_schan), .q_fifo(q_fifo)
    );

    // ---------------------------------------------------------------------
    // The machine

    wire  [15:0] al, ar;
    wire   [3:0] red, green, blue;
    wire         hbl, vbl, ce_pix, field;
    wire   [1:0] res;
    logic [11:0] joy1, joy2;            // {Z, Y, X, Mode, Start, C, B, A, up, down, left, right}
    logic        three;                 // three buttons: Mode was held at the start

    wire         mem_req, mem_ack, mem_we;
    wire  [24:1] mem_a;
    wire  [15:0] mem_d, mem_q;
    wire   [1:0] mem_be;
    wire         v16_req, v16_ack, v16_we, v16_u_n, v16_l_n, v32_req, v32_ack;
    wire  [15:1] v16_a, v32_a;
    wire  [15:0] v16_d, v16_q;
    wire  [31:0] v32_q;

    logic  [1:0] run_s = 0, btn_s = 0;
    always_ff @(posedge clk) begin
        run_s <= {run_s[0], running};
        btn_s <= {btn_s[0], reset_btn};
    end
    always_ff @(posedge clk_z)
        running <= save_ready && !rst;

    md_machine machine (
        .RESET_N(run_s[1]), .SOFT_RESET(btn_s[1]), .MCLK(clk), .CLK_Z80(clk_z), .AUDIO_L(al), .AUDIO_R(ar),
        .EXPORT(!japan), .ROMSZ({2'b00, n[22:1]}), .SRAM_REG(ram), .FMBUSY_QUIRK(q_fmbusy), .NORAM_QUIRK(q_noram),
        .SRAM_QUIRK(q_sram), .EEPROM_QUIRK(q_eeprom), .SCHAN_QUIRK(q_schan), .FAST_FIFO(q_fifo),
        .RED(red), .GREEN(green), .BLUE(blue), .HBL(hbl), .VBL(vbl), .CE_PIX(ce_pix), .FIELD(field), .RESOLUTION(res),
        .J3BUT(three), .JOY_1(joy1), .JOY_2(joy2),
        .MEM_ADDR(mem_a), .MEM_DATA(mem_q), .MEM_WDATA(mem_d), .MEM_WE(mem_we), .MEM_BE(mem_be),
        .MEM_REQ(mem_req), .MEM_ACK(mem_ack),
        .VRAM_REQ(v16_req), .VRAM_ACK(v16_ack), .VRAM_WE(v16_we), .VRAM_U_N(v16_u_n), .VRAM_L_N(v16_l_n),
        .VRAM_A(v16_a), .VRAM_D(v16_d), .VRAM_Q(v16_q),
        .VRAM32_REQ(v32_req), .VRAM32_ACK(v32_ack), .VRAM32_A(v32_a), .VRAM32_Q(v32_q)
    );

    // ---------------------------------------------------------------------
    // The SDRAM

    logic  [2:0] rst_s = '1;
    always_ff @(posedge clk)
        rst_s <= {rst_s[1:0], rst};

    wire         m_req, m_wr, m_card, aux_ack, clear_done;
    wire  [15:0] m_a;
    wire   [7:0] m_d;
    logic        aux_req = 0, aux_we;
    logic  [1:0] aux_s = 0;
    logic [22:0] aux_a;
    logic  [3:0] aux_be;
    logic  [7:0] aux_d;
    wire  [31:0] dq_w;
    wire         dq_oe;
    always_ff @(posedge clk)
        aux_s <= {aux_s[0], aux_req};
    assign sdram_dq = dq_oe ? dq_w : 32'bz;
    assign sdram_cke = 1'b1;
    md_sdram mem (
        .clk(clk), .resetn(!rst_s[2]), .ready(), .clear_done(clear_done),
        .cmd({sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n}), .sa(sdram_a), .ba(sdram_ba), .dqm(sdram_dqm),
        .dq_out(dq_w), .dq_oe(dq_oe), .dq_in(sdram_dq),
        .mem_req(mem_req), .mem_ack(mem_ack), .mem_we(mem_we), .mem_addr(mem_a), .mem_din(mem_d), .mem_be(mem_be),
        .mem_dout(mem_q),
        .v16_req(v16_req), .v16_ack(v16_ack), .v16_we(v16_we), .v16_addr(v16_a), .v16_din(v16_d),
        .v16_be(~{v16_u_n, v16_l_n}), .v16_dout(v16_q),
        .v32_req(v32_req), .v32_ack(v32_ack), .v32_addr(v32_a[15:2]), .v32_dout(v32_q),
        .aux_req(aux_s[1]), .aux_ack(aux_ack), .aux_we(aux_we), .aux_addr(aux_a[22:2]), .aux_din({4{aux_d}}),
        .aux_be(aux_be), .aux_dout(b_q)
    );

    // The loader's and the saves' bytes. All of a request is there a clock before
    // it is made.
    enum logic [1:0] {IDLE, ASK, WAIT, DONE} st;
    wire         ask = loaded ? m_req : ld_req;
    wire  [22:0] ask_a = loaded ? {6'b101_101 + {5'd0, m_card}, 1'b0, m_a} : ld_a;
    assign b_done = st == DONE;
    always_ff @(posedge clk_z) begin
        ready <= clear_done;
        case (st)
        IDLE:
            if (ask) begin
                aux_a <= ask_a;
                aux_be <= 4'b0001 << {ask_a[1], !ask_a[0]};
                aux_we <= !loaded || m_wr;
                aux_d <= loaded ? m_d : ld_d;
                st <= ASK;
            end
        ASK: begin
            aux_req <= !aux_req;
            st <= WAIT;
        end
        WAIT:
            if (aux_ack == aux_req)
                st <= DONE;
        default: st <= IDLE;
        endcase
        if (rst)
            st <= IDLE;
    end

    // What it saves: 64 KB as the 68000 sees them from 200000 on, of which most
    // cartridges have only the odd ones
    logic        wrote = 0;
    logic  [2:0] wrote_s;
    logic        mem_req_r;
    always_ff @(posedge clk) begin
        mem_req_r <= mem_req;
        if (mem_req != mem_req_r && mem_we && mem_a[24:16] == 9'b0_1000_0010)
            wrote <= !wrote;
    end
    always_ff @(posedge clk_z)
        wrote_s <= {wrote_s[1:0], wrote};
    cart_save #(.QUIET(SAVE_QUIET), .LATEST(SAVE_LATEST), .SEC_BITS(7)) save (
        .clk(clk_z), .rst(rst), .start(loaded), .battery(ram), .last(ram ? ram_last : 7'd127),
        .ready(save_ready), .fault(save_fault), .writing(saving), .touched(wrote_s[2] != wrote_s[1]), .flush(flush),
        .save_base(save_base), .c_req(c_req), .c_write(c_write), .sec(c_sec), .c_done(c_done), .c_err(c_err),
        .c_idle(c_idle), .c_addr(c_addr), .c_we(c_we), .c_wdata(c_wdata), .c_rdata(c_rdata),
        .m_req(m_req), .m_wr(m_wr), .m_card(m_card), .m_a(m_a), .m_d(m_d),
        .m_q(b_q[{aux_a[1], !aux_a[0], 3'b000} +: 8]), .m_done(b_done && loaded)
    );

    // ---------------------------------------------------------------------
    // Controllers, picture and sound

    wire         rin_valid;
    wire  [47:0] rin_rpt;
    wire  [11:0] pad1, pad2;            // {R, L, X, A, right, left, down, up, start, select, Y, B}
    function automatic logic [11:0] six(input logic [11:0] p);
        six = {p[11], p[9], p[10], p[2], p[3], p[8], p[0], p[1], p[4], p[5], p[6], p[7]};
    endfunction
    remote_kbd #(.CLK_HZ(27_000_000)) kbd (.clk(clk_z), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    pads pads (
        .clk(clk_z), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .pad1(pad1), .pad2(pad2)
    );
    always_ff @(posedge clk_z) begin
        joy1 <= six(pad1);
        joy2 <= six(pad2);
        if (!running)
            three <= joy1[8];
    end

    logic  [1:0] fault_s;
    always_ff @(posedge px)
        fault_s <= {fault_s[0], fault};
    md_video video (
        .clk(clk), .ce_pix(ce_pix), .hbl(hbl), .vbl(vbl), .res(res), .field(field), .color({red, green, blue}),
        .px(px), .px_rst(px_rst), .show(running), .backdrop(fault_s[1] ? 24'h601010 : 24'h000000),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs)
    );
    logic [15:0] al_r, ar_r;
    always_ff @(posedge clk_z) begin
        al_r <= al;
        ar_r <= ar;
    end
    audio48 #(.LP(9)) audio (           // 8.4 kHz
        .clk(clk_z), .rst(rst || !running), .l(al_r), .r(ar_r),
        .px(px), .valid(aud_valid), .out_l(aud_l), .out_r(aud_r)
    );
endmodule

`default_nettype wire
