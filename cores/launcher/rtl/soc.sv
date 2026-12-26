// The menu's computer: the m20's (VexiiRiscv, its caches' bridge, the SDRAM
// controller, SPI, UART) without its FPU and span engine, at 48 MHz, with
// the 2D engine (blit.sv), a 640 x 480 picture (scan.sv) and our USB host.
//
// Addresses (24 bits):
//   000000  boot ROM, 4 KB
//   800000  SDRAM, 8 MB, cached
//   410000  UART: DATA {busy, valid, byte}, STATUS {overrun, valid, busy}, DIV
//   420000  the line table (scan.sv), 480 words, write only
//   430000  CTRL: 0 VIDEO on; 4 IRQ_PENDING (write 1 to clear); 8 IRQ_ENABLE;
//           C AUDIO on; 10, 14 AUDIO_PTR_A, _B: byte offset (256-aligned) of 1 KB
//           of samples to fetch. Interrupts: 0 vertical blank, 1 half A played,
//           2 half B, 3 a USB report
//   44000C  CLOCK_CNT, 48 MHz
//   450000  SPI: DATA; 4 CTRL {8 busy, 4 drive the flash's pins, 1 SD card, 0 flash};
//           8 DIV (48 MHz / (2 (div + 1))); C STREAM; 1C LAST (spi.v)
//   460000  USB port 0, 460010 port 1: 0 STATUS {[15:8] reports so far, [1:0] type};
//           4 the report's bytes 0-3; 8 bytes 4-6 (rtl/usb8)
//   480000  SDRAM_CFG: where to sample what is read (the boot ROM finds it)
//   490000  BLIT: 0-10 as in blit.sv, waiting while its FIFO is full; read: {31 busy,
//           [8:0] words waiting}
//   4A0000  BOARD: write {[13:8] LEDs, 0 the SD card is ours, not the BL616's};
//           read {[17:16] buttons S2 S1, 2 the BL616 selects the card now,
//           1 has done so since this bit was last cleared by writing it as 1, 0}
`default_nettype none

module soc #(
    parameter BOOTROM = "bootrom/bootrom.hex"
) (
    input  wire         clk,            // 48 MHz
    input  wire         sys_clk,        // 96 MHz, in step with it
    input  wire         rst_n,
    input  wire         pix_clk,
    input  wire         pix_rst,

    input  wire         rxd,
    output wire         txd,
    output wire         uart_reset,     // the reset string was received (uart.v)

    output wire  [23:0] rgb,
    output wire         blank, hs, vs,
    output wire         aud_valid,
    output wire  [15:0] aud_l, aud_r,

    output wire         spi_clk,
    output wire         spi_mosi,
    output wire         flash_cs,       // active high, as sd_cs
    output wire         flash_oe,
    input  wire         flash_miso,
    output wire         sd_cs,
    output logic        sd_ours,
    input  wire         sd_miso,
    input  wire         bl_cs_n,

    input  wire   [1:0] btn,
    output logic  [5:0] led,

    input  wire   [3:0] usb_typ,
    input  wire         usb_valid,
    input  wire         usb_port,
    input  wire  [55:0] usb_rpt,

    output wire         sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_wen_n,
    output wire   [3:0] sdram_dqm,
    output wire  [10:0] sdram_addr,
    output wire   [1:0] sdram_ba,
    output wire  [31:0] dq_out,
    output wire         dq_oe,
    input  wire  [31:0] dq_q0, dq_q1,
    output logic  [2:0] dq_dly          // the IODELAYs' {VALUE, SETN, SDTAP}
);
    // ---------------------------------------------------------------------
    // The CPU

    wire        f_cyc, f_stb, f_we, f_ack, d_cyc, d_stb, d_we, d_ack;
    wire [20:0] f_adr, d_adr;           // 64-bit words
    wire [63:0] f_wd, d_wd, m_rd;
    wire  [7:0] f_sel, d_sel;
    wire  [2:0] f_cti, d_cti;
    wire        io_cyc, io_stb, io_we;
    wire [21:0] io_adr;                 // 32-bit words
    wire [31:0] io_wd;
    wire  [3:0] io_sel;
    logic [31:0] io_rd;
    logic       io_ack;
    wire        irq;

    VexiiRiscv cpu (
        .clk(clk), .reset(!rst_n),
        .PrivilegedPlugin_logic_rdtime(64'd0),
        .PrivilegedPlugin_logic_harts_0_int_m_timer(1'b0),
        .PrivilegedPlugin_logic_harts_0_int_m_software(1'b0),
        .PrivilegedPlugin_logic_harts_0_int_m_external(irq),
        .FetchL1WishbonePlugin_logic_bus_CYC(f_cyc), .FetchL1WishbonePlugin_logic_bus_STB(f_stb),
        .FetchL1WishbonePlugin_logic_bus_ACK(f_ack), .FetchL1WishbonePlugin_logic_bus_WE(f_we),
        .FetchL1WishbonePlugin_logic_bus_ADR(f_adr), .FetchL1WishbonePlugin_logic_bus_DAT_MISO(m_rd),
        .FetchL1WishbonePlugin_logic_bus_DAT_MOSI(f_wd), .FetchL1WishbonePlugin_logic_bus_SEL(f_sel),
        .FetchL1WishbonePlugin_logic_bus_ERR(1'b0), .FetchL1WishbonePlugin_logic_bus_CTI(f_cti),
        .FetchL1WishbonePlugin_logic_bus_BTE(),
        .LsuL1WishbonePlugin_logic_bus_CYC(d_cyc), .LsuL1WishbonePlugin_logic_bus_STB(d_stb),
        .LsuL1WishbonePlugin_logic_bus_ACK(d_ack), .LsuL1WishbonePlugin_logic_bus_WE(d_we),
        .LsuL1WishbonePlugin_logic_bus_ADR(d_adr), .LsuL1WishbonePlugin_logic_bus_DAT_MISO(m_rd),
        .LsuL1WishbonePlugin_logic_bus_DAT_MOSI(d_wd), .LsuL1WishbonePlugin_logic_bus_SEL(d_sel),
        .LsuL1WishbonePlugin_logic_bus_ERR(1'b0), .LsuL1WishbonePlugin_logic_bus_CTI(d_cti),
        .LsuL1WishbonePlugin_logic_bus_BTE(),
        .LsuCachelessWishbonePlugin_logic_bridge_down_CYC(io_cyc),
        .LsuCachelessWishbonePlugin_logic_bridge_down_STB(io_stb),
        .LsuCachelessWishbonePlugin_logic_bridge_down_ACK(io_ack),
        .LsuCachelessWishbonePlugin_logic_bridge_down_WE(io_we),
        .LsuCachelessWishbonePlugin_logic_bridge_down_ADR(io_adr),
        .LsuCachelessWishbonePlugin_logic_bridge_down_DAT_MISO(io_rd),
        .LsuCachelessWishbonePlugin_logic_bridge_down_DAT_MOSI(io_wd),
        .LsuCachelessWishbonePlugin_logic_bridge_down_SEL(io_sel),
        .LsuCachelessWishbonePlugin_logic_bridge_down_ERR(1'b0),
        .LsuCachelessWishbonePlugin_logic_bridge_down_CTI(),
        .LsuCachelessWishbonePlugin_logic_bridge_down_BTE()
    );

    // ---------------------------------------------------------------------
    // The two caches on one bus, data first; a line isn't interrupted

    logic       locked, locked_d;
    wire        sel_d  = locked ? locked_d : d_cyc;
    wire        m_cyc  = sel_d ? d_cyc : f_cyc;
    wire        m_stb  = sel_d ? d_stb : f_stb;
    wire        m_we   = sel_d ? d_we : f_we;
    wire [20:0] m_adr  = sel_d ? d_adr : f_adr;
    wire  [2:0] m_cti  = sel_d ? d_cti : f_cti;
    always_ff @(posedge clk) begin
        locked <= m_cyc && rst_n;
        locked_d <= sel_d;
    end
    wire        m_ram = m_adr[20];
    wire        br_ack, br_rd_ack;
    logic       rom_ack, rom_pend;
    wire        other_ack = m_ram ? br_ack && !br_rd_ack : rom_ack;
    assign d_ack = (other_ack && sel_d) || (br_rd_ack && locked_d);
    assign f_ack = (other_ack && !sel_d) || (br_rd_ack && !locked_d);

    logic [63:0] rom [0:511];
    logic [63:0] rom_q;
    initial $readmemh(BOOTROM, rom);
    always_ff @(posedge clk) begin
        rom_q <= rom[m_adr[8:0]];
        rom_ack <= 0;
        if (rom_pend) begin
            rom_pend <= 0;
            rom_ack <= 1;
        end else if (m_cyc && m_stb && !m_ram && !rom_ack) begin
            if (m_we)
                rom_ack <= 1;
            else
                rom_pend <= 1;
        end
        if (!rst_n)
            rom_pend <= 0;
    end

    wire        line_req, line_write, line_ack, burst_line, x_eng, vr_write;
    wire [17:0] line_addr;
    wire  [9:0] vr_addr;
    wire [63:0] vr_wd, wbuf_rd, br_rd;
    psram_bridge #(.SYNC(1)) bridge (
        .clk(clk), .rst_n(rst_n),
        .cyc(m_cyc && m_ram), .stb(m_stb), .we(m_we), .adr({9'd0, m_adr[19:0]}), .dat_w(d_wd),
        .cti(m_cti), .ack(br_ack), .rd_ack(br_rd_ack), .dat_r(br_rd),
        .system_clk(sys_clk), .line_req_toggle(line_req), .line_write(line_write),
        .line_addr(line_addr), .line_ack_toggle(line_ack),
        .buf_idx(vr_addr[2:0]), .rbuf_we(vr_write && burst_line && !x_eng), .rbuf_wdata(vr_wd),
        .wbuf_rdata(wbuf_rd)
    );
    assign m_rd = m_ram ? br_rd : rom_q;

    // ---------------------------------------------------------------------
    // I/O: a clock to answer, more where something has to be waited for

    wire        io_req = io_cyc && io_stb && !io_ack;
    wire        io_wait;
    wire        wr = io_req && io_we;
    wire        rd = io_req && !io_we;
    wire  [3:0] dev = io_adr[17:14];
    wire  [2:0] r = io_adr[2:0];
    always_ff @(posedge clk)
        io_ack <= rst_n && io_req && !io_wait;

    // UART
    wire        is_uart = dev == 4'h1;
    wire  [7:0] rx_data;
    wire        rx_valid, tx_busy, overrun;
    wire [15:0] uart_div;
    uart uart (
        .clk(clk), .rst_n(rst_n), .rx(rxd), .tx(txd),
        .tx_wr(is_uart && wr && r[1:0] == 2'd0), .tx_data(io_wd[7:0]),
        .rx_rd(is_uart && rd && r[1:0] == 2'd0),
        .div_wr(is_uart && wr && r[1:0] == 2'd2), .div_data(io_wd[15:0]),
        .ovr_clr(is_uart && wr && r[1:0] == 2'd1 && io_wd[2]),
        .rx_data(rx_data), .rx_valid(rx_valid), .tx_busy(tx_busy), .rx_overrun(overrun),
        .div(uart_div), .reset_req(uart_reset)
    );

    // SPI: the flash and the SD card
    wire        is_spi = dev == 4'h5;
    logic [1:0] spi_cs;
    logic       spi_flash;
    logic [7:0] spi_div;
    logic [31:0] spi_word;
    wire [31:0] spi_rx;
    wire        spi_busy, sclk;
    wire        stream    = is_spi && r[1:0] == 2'd3;
    wire        stream_rd = stream && rd && !spi_busy;
    wire        spi_wide  = (stream_rd && !r[2]) || (stream && wr);
    always_ff @(posedge clk) begin
        if (stream_rd)
            spi_word <= {spi_rx[7:0], spi_rx[15:8], spi_rx[23:16], spi_rx[31:24]};
        if (is_spi && wr && r[1:0] == 2'd1)
            {spi_flash, spi_cs} <= {io_wd[4], io_wd[1:0]};
        if (is_spi && wr && r[1:0] == 2'd2)
            spi_div <= io_wd[7:0];
        if (!rst_n) begin
            {spi_flash, spi_cs} <= 0;
            spi_div <= 8'd59;           // 400 kHz
        end
    end
    spi_master spi (
        .clk(clk), .rst(!rst_n), .div(spi_div), .fast(1'b0), .fast_sample(2'd0), .miso_mid(1'b1),
        .start((is_spi && wr && r[1:0] == 2'd0) || spi_wide), .wide(spi_wide), .tx(io_wd[7:0]),
        .rx(spi_rx), .busy(spi_busy), .sclk(sclk), .bit_on(), .mosi(spi_mosi),
        .miso(spi_cs[0] ? flash_miso : sd_miso)
    );
    assign spi_clk = sclk;
    assign flash_cs = spi_cs[0];
    assign flash_oe = spi_flash;
    assign sd_cs = spi_cs[1];

    // The 2D engine
    wire        is_blit = dev == 4'h9;
    wire        blit_full, blit_busy, eng_req, eng_write, eng_ack;
    wire  [8:0] blit_used;
    wire [16:0] eng_addr;
    wire [63:0] eng_rd;
    wire  [7:0] eng_mask;
    blit blit (
        .clk(clk), .rst(!rst_n), .we(is_blit && wr && !blit_full), .sel(r), .wdata(io_wd),
        .full(blit_full), .busy(blit_busy), .used(blit_used),
        .sys_clk(sys_clk), .eng_req_toggle(eng_req), .eng_write(eng_write), .eng_addr(eng_addr),
        .eng_ack_toggle(eng_ack), .eng_rdata(eng_rd), .eng_rmask(eng_mask),
        .vr_write(vr_write), .x_eng(x_eng), .vr_addr(vr_addr), .vr_write_data(vr_wd)
    );
    assign io_wait = (stream && rd && spi_busy) || (is_blit && wr && blit_full);

    // Control, interrupts, the board
    wire        is_ctrl = dev == 4'h3;
    logic       video_on, audio_on;
    logic [3:0] pending, enable;
    logic [14:0] ptr_a, ptr_b;
    logic [1:0] fill_toggle;
    wire  [2:0] irq_toggle;
    logic [2:0] irq0, irq1, irq2;
    wire  [3:0] event_ = {usb_valid, irq1 ^ irq2};
    logic [31:0] clock_cnt;
    logic [1:0] bl0, btn0, btn1;
    logic       bl_seen;
    assign irq = |(pending & enable);
    always_ff @(posedge clk) begin
        clock_cnt <= clock_cnt + 1'b1;
        {irq2, irq1, irq0} <= {irq1, irq0, irq_toggle};
        pending <= pending | event_;
        bl0 <= {bl0[0], !bl_cs_n};
        {btn1, btn0} <= {btn0, btn};
        bl_seen <= bl_seen || bl0[1];
        if (is_ctrl && wr)
            case (r)
                3'd0: video_on <= io_wd[0];
                3'd1: pending <= (pending & ~io_wd[3:0]) | event_;
                3'd2: enable <= io_wd[3:0];
                3'd3: audio_on <= io_wd[0];
                3'd4: begin
                    ptr_a <= io_wd[22:8];
                    fill_toggle[0] <= !fill_toggle[0];
                end
                3'd5: begin
                    ptr_b <= io_wd[22:8];
                    fill_toggle[1] <= !fill_toggle[1];
                end
                default: ;
            endcase
        if (dev == 4'ha && wr) begin
            led <= io_wd[13:8];
            sd_ours <= io_wd[0];
            if (io_wd[1])
                bl_seen <= bl0[1];
        end
        if (!rst_n) begin
            clock_cnt <= 0;
            {video_on, audio_on} <= 0;
            pending <= 0;
            enable <= 0;
            fill_toggle <= 0;
            led <= 0;
            sd_ours <= 0;
            bl_seen <= 0;
        end
    end

    // USB: each port's last report
    logic [55:0] rpt [0:1];
    logic  [7:0] rpt_n [0:1];
    wire         p = r[2];
    always_ff @(posedge clk) begin
        if (usb_valid) begin
            rpt[usb_port] <= usb_rpt;
            rpt_n[usb_port] <= rpt_n[usb_port] + 1'b1;
        end
        if (!rst_n) begin
            rpt_n[0] <= 0;
            rpt_n[1] <= 0;
        end
    end

    // The SDRAM's sampling
    logic [1:0] rd_extra;
    logic       rd_fall, align_off, align_sel, reinit;
    wire        init_done;
    always_ff @(posedge clk) begin
        reinit <= 0;
        if (dev == 4'h8 && wr) begin
            {dq_dly, align_sel, align_off} <= {io_wd[18:16], io_wd[10:9]};
            {reinit, rd_fall, rd_extra} <= {io_wd[8], io_wd[6:4]};
        end
        if (!rst_n) begin
            {dq_dly, align_sel, align_off} <= 0;
            {reinit, rd_fall, rd_extra} <= 4'b0001;
        end
    end

    // Reading
    always_comb
        case (dev)
            4'h1:
                case (r[1:0])
                    2'd0: io_rd = {22'd0, tx_busy, rx_valid, rx_data};
                    2'd1: io_rd = {29'd0, overrun, rx_valid, tx_busy};
                    default: io_rd = {16'd0, uart_div};
                endcase
            4'h3: io_rd = r == 3'd0 ? {31'd0, video_on} : r == 3'd1 ? {28'd0, pending} : {28'd0, enable};
            4'h4: io_rd = clock_cnt;
            4'h5:
                case (r[1:0])
                    2'd0: io_rd = {24'd0, spi_rx[7:0]};
                    2'd1: io_rd = {23'd0, spi_busy, 3'd0, spi_flash, 2'd0, spi_cs};
                    2'd2: io_rd = {24'd0, spi_div};
                    default: io_rd = spi_word;
                endcase
            4'h6:
                case (r[1:0])
                    2'd0: io_rd = {16'd0, rpt_n[p], 6'd0, usb_typ[{p, 1'b0} +: 2]};
                    2'd1: io_rd = rpt[p][31:0];
                    default: io_rd = {8'd0, rpt[p][55:32]};
                endcase
            4'h8: io_rd = {15'd0, init_done, 5'd0, align_sel, align_off, 2'd0, rd_fall, rd_extra, 4'd0};
            4'h9: io_rd = {blit_busy, 22'd0, blit_used};
            4'ha: io_rd = {14'd0, btn1, 13'd0, bl0[1], bl_seen, sd_ours};
            default: io_rd = 32'd0;
        endcase

    // ---------------------------------------------------------------------
    // The picture and the SDRAM

    logic [1:0] rst_s = 0;
    always_ff @(posedge sys_clk or negedge rst_n)
        if (!rst_n) rst_s <= 0;
        else        rst_s <= {rst_s[0], 1'b1};

    wire        dma_start, dma_busy;
    wire [15:0] dma_block;
    wire  [4:0] dma_to, dma_count;
    scan scan (
        .clk(pix_clk), .rst(pix_rst), .rgb(rgb), .blank(blank), .hs(hs), .vs(vs),
        .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .cpu_clk(clk), .table_we(dev == 4'h2 && wr), .table_wa(io_adr[8:0]), .table_wd(io_wd[22:0]),
        .video_on(video_on), .audio_on(audio_on), .fill_toggle(fill_toggle),
        .block_a(ptr_a), .block_b(ptr_b), .irq_toggle(irq_toggle),
        .sys_clk(sys_clk), .dma_start(dma_start), .dma_block(dma_block), .dma_to(dma_to),
        .dma_count(dma_count), .dma_busy(dma_busy),
        .buf_we(vr_write && !burst_line), .buf_wa(vr_addr), .buf_wd(vr_wd)
    );

    // 96 MHz: 10.4 ns. As the m20 at 120 MHz, on the safe side
    sdram_ctrl #(
        .LINE_SYNC(1), .CL(3'd3), .T_RCD(3), .T_RP(3), .T_WR(2), .T_RFC(8), .T_MRD(3),
        .INIT_WAIT(21000), .REF_INT(700)
    ) sdram (
        .system_clk(sys_clk), .rst_n(rst_s[1]),
        .rd_extra(rd_extra), .rd_fall(rd_fall), .align_off(align_off), .align_sel(align_sel),
        .reinit(reinit), .init_done(init_done),
        .dma_start(dma_start), .dma_psram_block(dma_block), .dma_hr_block(dma_to),
        .dma_count(dma_count), .dma_busy(dma_busy),
        .line_req_toggle(line_req), .line_write(line_write), .line_addr(line_addr),
        .line_ack_toggle(line_ack), .burst_line(burst_line),
        .eng_req_toggle(eng_req), .eng_write(eng_write), .eng_addr(eng_addr), .eng_rdata(eng_rd),
        .eng_rmask(eng_mask), .eng_ack_toggle(eng_ack), .x_eng(x_eng),
        .vr_read(), .vr_write(vr_write), .vr_addr(vr_addr), .vr_read_data(wbuf_rd),
        .vr_write_data(vr_wd),
        .O_sdram_cke(sdram_cke), .O_sdram_cs_n(sdram_cs_n), .O_sdram_ras_n(sdram_ras_n),
        .O_sdram_cas_n(sdram_cas_n), .O_sdram_wen_n(sdram_wen_n), .O_sdram_dqm(sdram_dqm),
        .O_sdram_addr(sdram_addr), .O_sdram_ba(sdram_ba),
        .dq_out(dq_out), .dq_oe(dq_oe), .dq_q0(dq_q0), .dq_q1(dq_q1)
    );
endmodule

`default_nettype wire
