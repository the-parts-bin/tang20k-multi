// The PC: an XT-class machine with a VGA, for the Tang Nano 20K. From the
// kr260-pc project's XT (machines/xt/xt_machine.sv), with a CPU of its own.
//
// One clock, clk = 25.2 MHz (the VGA's dot clock), with clock enables:
//   XT    4.772727 MHz  an XT's CPU clock: the throttle's and the 8237's
//   PIT   1.193182 MHz  a phase accumulator on clk, exact on average
//   OPL   3.579545 MHz  the same way
//
// CPU: rtl/cpu/cpu186.sv, an 80186-class real-mode CPU at the full clock,
// on a byte-wide bus of its own (below), with a throttle: it can be held to
// about an XT's speed or a Turbo XT's, for the software that counts on that.
// Chipset: the KFPC-XT 8259, 8253, 8255 and 8237.
//
// Memory, all of it in SDRAM through one port (mem_*, rtl/mem/sdram.sv):
//   00000-9FFFF  RAM
//   A0000-BFFFF  the VGA's (its own words in SDRAM, bank 1)
//   C0000-C9FFF  ROM: the VGA BIOS at C0000, the XTIDE Universal BIOS at C8000
//   CA000-DFFFF  RAM (upper memory, for a UMB driver: tools/dosimg/umb.asm)
//   E0000-EFFFF  the EMS page frame: four 16 KiB windows onto 4 MiB of
//                expanded memory (SDRAM banks 2 and 3), as on a Lo-tech 2 MB
//                EMS board with 8-bit page registers (its driver, LTEMM.EXE,
//                works it); without EMS, RAM
//   F0000-FFFFF  ROM: the system BIOS at its top
// The ROMs are loaded from the board's flash before the machine leaves
// reset (rtl/rom_loader.sv); the machine cannot write them.
//
// The CPU's memory (all but the VGA's) is behind an 8 KiB cache: direct
// mapped, a 4-byte SDRAM word a line, write-through, tagged with the SDRAM
// address (an EMS window's page, not the CPU's address: remapping needs no
// flush). A read that hits takes two clocks, one if it is in the word read
// last (the line buffer: an instruction's next bytes, a word's second); a
// miss waits for the SDRAM (its turn after the display's, then five
// clocks). A write takes two clocks into a queue of four SDRAM words (a
// write to the newest's word joins it), which the SDRAM empties in the
// background; a miss's read goes first unless the queue holds its word.
//
// I/O: 00-0F 8237 DMA (channel 0 the refresh the BIOS expects, without
// its cost; channel 1 the Sound Blaster's), 20-21 8259 PIC, 40-43 8253 PIT, 60-63 8255 PPI, 80-83 DMA page
// registers (80: the POST code), A0 NMI mask, 300-31F XT-IDE (XT-CF layout,
// the XTIDE Universal BIOS default) with one ATA disk, 388-389 AdLib (OPL2,
// jtopl), 220-22F Sound Blaster 2.0 (rtl/pc/sb_dsp.sv: the DSP, IRQ 7,
// DMA 1; 228-229 the same OPL2), 260-263 the EMS page registers (write
// only, a 16 KiB page number each), 3B0-3DF VGA, 3F8-3FF COM1 (8250, IRQ 4) with a Microsoft serial
// mouse, 2E0-2E7 the link to the computer at the board's USB serial port
// (rtl/serial/serial_link.sv), E9 the debug port (its bytes out that link).
//
// The disk's sectors come from the SD card through the disk mailbox
// (m_blk_*, rtl/storage/sd_card.sv).
`default_nettype none

module pcxt #(
    parameter int CLK_HZ = 25_200_000,
    parameter bit UMB = 1,              // RAM at CA000-DFFFF (and E0000-EFFFF without EMS)
    parameter bit EMS = 1               // the EMS board (its frame at E0000)
) (
    input  wire         clk,
    input  wire         rst,

    input  wire   [7:0] sw1,            // configuration switch block 1
    input  wire   [1:0] speed,          // the CPU's: 0 about an XT's, 1 a Turbo XT's (8 MHz), 2 full
    input  wire         dump_go,        // a pulse: the CPU's state out of the serial link (rtl/debug_dump.sv)

    // Memory (the SDRAM's general port)
    output logic        mem_req,
    output logic        mem_we,
    output logic [20:0] mem_a,          // word: {bank, row, column}
    output logic  [3:0] mem_be,
    output logic [31:0] mem_wd,
    input  wire         mem_grant,      // (this clock: the access begins)
    input  wire         mem_start,      // (a clock: it has begun, a read's mem_ack four on)
    input  wire         mem_ack,
    input  wire  [31:0] mem_q,
    // The display's fetches
    output wire         disp_req,
    output wire  [20:0] disp_a,
    input  wire         disp_valid,
    input  wire  [31:0] disp_q,

    // Keyboard bytes (XT scan codes) and Microsoft serial mouse bytes
    input  wire         kbd_valid,
    input  wire   [7:0] kbd_data,
    output wire         kbd_ready,
    input  wire         mouse_valid,
    input  wire   [7:0] mouse_data,
    output wire         mouse_ready,

    // Bytes written to port E9h
    output logic        e9_valid,
    output logic  [7:0] e9_data,

    // The board's USB serial port (rtl/serial/serial_link.sv), its rate
    input  wire         uart_rx,
    output wire         uart_tx,
    output wire   [2:0] link_rate,
    // Keyboard and mouse reports from the computer, through that link
    output wire         rin_valid,
    output wire         rin_kbd,
    output wire  [47:0] rin_rpt,

    // The picture: a dot a clock, hs and vs positive pulses, their
    // polarities as the software set them (vertical, horizontal; 1 negative);
    // blank outside the picture (the border is not shown)
    output wire         vid_hs,
    output wire         vid_vs,
    output wire         vid_blank,
    output wire  [23:0] vid_rgb,
    output wire   [1:0] vid_pol,

    // Disk mailbox, machine side
    input  wire  [27:0] hd_sectors,
    output wire         m_blk_req,
    output wire         m_blk_write,
    output wire   [3:0] m_blk_count,
    output wire  [31:0] m_blk_lba,
    input  wire         m_blk_done,
    input  wire         m_blk_err,
    input  wire         m_blk_idle,
    output wire  [11:0] m_blk_addr,
    output wire         m_blk_we,
    output wire   [7:0] m_blk_wdata,
    input  wire   [7:0] m_blk_rdata,

    output wire         speaker,
    output wire         aud_valid,      // 48 kHz stereo samples
    output wire  [15:0] aud_l,
    output wire  [15:0] aud_r,
    output logic  [7:0] post_code,

    // Debug: one pulse per CPU access (with its type: 0 interrupt
    // acknowledge, 1 I/O read, 2 I/O write, 5 memory read, 6 memory write;
    // address and data); one per instruction
    output logic        dbg_cyc,
    output logic  [2:0] dbg_type,
    output logic [19:0] dbg_addr,
    output logic  [7:0] dbg_data,
    output wire         dbg_inst
);
    // =====================================================================
    // Clock enables

    localparam logic [31:0] XT_INC = 32'((longint'(4772727) << 32) / CLK_HZ);
    localparam logic [31:0] PIT_INC = 32'((longint'(2386364) << 32) / CLK_HZ);  // both edges
    localparam logic [31:0] OPL_INC = 32'((longint'(3579545) << 32) / CLK_HZ);
    logic [31:0] xt_phase, pit_phase, opl_phase;
    logic        xt_ce, xt_ce_d, xt_ce_neg, pit_tick, opl_cen, timer_clk;

    always_ff @(posedge clk) begin
        {xt_ce, xt_phase} <= {1'b0, xt_phase} + {1'b0, XT_INC};
        xt_ce_d <= xt_ce;
        xt_ce_neg <= xt_ce_d;
        {pit_tick, pit_phase} <= {1'b0, pit_phase} + {1'b0, PIT_INC};
        {opl_cen, opl_phase} <= {1'b0, opl_phase} + {1'b0, OPL_INC};
        if (pit_tick)
            timer_clk <= !timer_clk;
        if (rst) begin
            timer_clk <= 0;
            xt_phase <= 0;
            pit_phase <= 0;
            opl_phase <= 0;
        end
    end

    // =====================================================================
    // CPU

    localparam logic [2:0] S_INTA = 3'd0, S_IOR = 3'd1, S_IOW = 3'd2, S_HALT = 3'd3,
                           S_CODE = 3'd4, S_MEMR = 3'd5, S_MEMW = 3'd6, S_PASV = 3'd7;

    logic        c_req /* verilator public_flat_rd */, c_ack /* verilator public_flat_rd */;
    logic        c_io, c_we, c_inta, c_done, th_valid;
    logic  [7:0] th_cost;
    logic [19:0] c_addr;
    logic  [7:0] c_wd, c_rd;
    logic        intr;
    logic        th_stall /* verilator public_flat_rd */;
    wire [223:0] cpu_state /* verilator public_flat_rd */;

    cpu186 #(.SHIFT_MASK(1)) cpu (
        .clk(clk), .rst(rst), .stall(th_stall),
        .m_req(c_req), .m_io(c_io), .m_we(c_we), .m_inta(c_inta), .m_addr(c_addr),
        .m_wdata(c_wd), .m_ack(c_ack), .m_rdata(c_rd),
        .intr(intr), .inst_done(c_done), .halted(), .th_valid(th_valid), .th_cost(th_cost),
        .ld_en(1'b0), .ld_state(224'd0), .dbg_state(cpu_state)
    );
    assign dbg_inst = c_done;

    // The throttle: credit comes at an 8088's clock rate (an XT's 4.77 MHz,
    // or a Turbo XT's 8; up to a little in hand), and what the CPU does
    // spends it by its estimate of an 8088's time (th_cost); held to one of
    // those speeds, the CPU waits at an instruction boundary (or a string
    // instruction's next iteration) while there is none. It then runs in
    // bursts, at about that 8088's speed on average.
    localparam logic [31:0] T8_INC = 32'((longint'(8000000) << 32) / CLK_HZ);
    wire turbo = speed == 2'd2;
    logic [31:0] th_phase;
    logic        th_ce;
    always_ff @(posedge clk)
        {th_ce, th_phase} <= {1'b0, th_phase} + {1'b0, speed == 2'd1 ? T8_INC : XT_INC};
    logic signed [19:0] credit /* verilator public_flat_rd */;
    always_ff @(posedge clk) begin
        logic signed [19:0] c;
        c = credit;
        if (th_ce && c < 20'sd32)
            c = c + 20'sd1;
        if (th_valid)
            c = c - signed'({12'd0, th_cost});
        if (!turbo || c > -20'sd100000)
            credit <= c;
        else
            credit <= -20'sd100000;     // (turbo: no debt to pay off later)
        if (rst)
            credit <= 0;
    end
    assign th_stall = !turbo && credit < 0;

    // =====================================================================
    // The devices' bus. The CPU's I/O accesses (and the VGA's memory) are
    // made into the bus cycles the devices expect: a cycle of type cyc_type
    // at cyc_addr is active (cyc_active) for a few clocks; a write is a
    // strobe (wr_strobe, wr_cnt counting 2, 1) with wr_data. Devices see
    // every cycle's strobes rise and fall (the 8253's LSB/MSB toggle on the
    // end of a read, the disk's data register, the VGA's reads), with a
    // clock or more between cycles.

    logic  [2:0] cyc_type;
    logic [19:0] cyc_addr;
    logic        cyc_active;
    logic  [7:0] wr_data;
    logic  [1:0] wr_cnt;
    wire         wr_strobe = wr_cnt != 0;
    logic  [7:0] din;                   // what a device's read gives

    wire mem_rcyc = cyc_type == S_MEMR || cyc_type == S_CODE;
    wire io_cyc = cyc_type == S_IOR || cyc_type == S_IOW;
    wire io_rd = cyc_active && cyc_type == S_IOR;
    wire io_wr = wr_strobe && cyc_type == S_IOW;
    wire mem_wr = wr_strobe && cyc_type == S_MEMW && wr_cnt == 2;
    wire inta = cyc_active && cyc_type == S_INTA;
    wire [15:0] port = cyc_addr[15:0];

    wire sel_vmem = cyc_addr[19:17] == 3'b101;          // A0000-BFFFF
    logic vga_mem_sel, vga_io_sel;                      // the VGA claims it

    // I/O decode (the XT decodes only A0-A9)
    wire sel_dma  = port[9:4] == 6'h00;
    wire sel_pic  = port[9:4] == 6'h02;
    wire sel_pit  = port[9:4] == 6'h04;
    wire sel_ppi  = port[9:4] == 6'h06;
    wire sel_page = port[9:4] == 6'h08;
    wire sel_nmi  = port[9:4] == 6'h0a;
    wire sel_vgai = port[9:4] >= 6'h3b && port[9:4] <= 6'h3d;
    wire sel_ide  = port[9:5] == 5'b11000;               // 300-31F
    wire sel_opl  = port[9:1] == 9'h1c4 || port[9:1] == 9'h114;     // 388-389, 228-229
    wire sel_sb   = port[9:4] == 6'h22;                  // 220-22F
    wire sel_ems  = EMS && port[9:2] == 8'h98;           // 260-263
    wire sel_com1 = port[9:3] == 7'h7f;                  // 3F8-3FF
    wire sel_link = port[9:3] == 7'h5c;                  // 2E0-2E7

    // =====================================================================
    // The CPU's accesses

    // The EMS board's page registers: the 16 KiB page (of 256) each window
    // of E0000-EFFFF shows. (After reset pages 0-3, so that without the
    // driver the frame is RAM.)
    logic [7:0] ems_pg [0:3];
    always_ff @(posedge clk)
        if (rst) begin
            ems_pg[0] <= 8'd0;
            ems_pg[1] <= 8'd1;
            ems_pg[2] <= 8'd2;
            ems_pg[3] <= 8'd3;
        end else if (io_wr && wr_cnt == 2 && sel_ems)
            ems_pg[port[1:0]] <= wr_data;

    // An address in the SDRAM: the CPU's megabyte in bank 0, the EMS
    // board's pages in banks 2 and 3 (the VGA's words are in bank 1). sd_word
    // gives the SDRAM word, sd_tag the cache's tag (bits 22-13 of the SDRAM
    // byte address, as {EMS, page, offset bit 13} or {0, 0, address bits
    // 19-13}).
    function automatic logic [20:0] sd_word(input logic [19:0] x, input logic [7:0] pg);
        if (EMS && x[19:16] == 4'he)
            return {1'b1, pg, x[13:2]};
        return {3'b000, x[19:2]};
    endfunction
    function automatic logic [9:0] sd_tag(input logic [19:0] x, input logic [7:0] pg);
        if (EMS && x[19:16] == 4'he)
            return {1'b1, pg, x[13]};
        return {3'b000, x[19:13]};
    endfunction
    localparam logic [9:0] TAG_NONE = 10'h050;  // (A0000: never cached)

    // RAM: the 640K, the upper memory (CA000-DFFFF, past the ROMs at C0000
    // and C8000), the EMS page frame
    function automatic logic is_ram(input logic [19:0] x);
        return x[19:16] < 4'ha || UMB && (x[19:16] == 4'hd || x[19:16] == 4'hc && x[15:13] >= 3'd5)
            || (UMB || EMS) && x[19:16] == 4'he;
    endfunction

    // The CPU's address: in the SDRAM (RAM or ROM), RAM, the VGA's
    wire c_rom = c_addr[19:16] == 4'hc || c_addr[19:16] == 4'hf;
    wire c_ram = is_ram(c_addr);
    wire c_sd = c_rom || c_ram;
    wire c_vmem = c_addr[19:17] == 3'b101;
    wire [7:0]  c_pg = ems_pg[c_addr[15:14]];
    wire [20:0] c_word = sd_word(c_addr, c_pg);
    wire [9:0]  c_tag = sd_tag(c_addr, c_pg);

    // The cache: four byte lanes and the tags, read at the CPU's address
    // every clock; written by the bus below
    (* ram_style = "block" *) logic [7:0] cl0 [0:2047];
    (* ram_style = "block" *) logic [7:0] cl1 [0:2047];
    (* ram_style = "block" *) logic [7:0] cl2 [0:2047];
    (* ram_style = "block" *) logic [7:0] cl3 [0:2047];
    (* ram_style = "block" *) logic [9:0] ctag [0:2047];
    logic  [7:0] cq0, cq1, cq2, cq3;
    logic  [9:0] ctq;
    logic [10:0] cw_a;
    logic  [3:0] cw_lane;
    logic [31:0] cw_d;
    logic        cw_tag_we;
    logic  [9:0] cw_tag;
    wire  [10:0] cr_a = c_addr[12:2];
    always_ff @(posedge clk) begin
        if (cw_lane[0]) cl0[cw_a] <= cw_d[7:0];
        cq0 <= cl0[cr_a];
    end
    always_ff @(posedge clk) begin
        if (cw_lane[1]) cl1[cw_a] <= cw_d[15:8];
        cq1 <= cl1[cr_a];
    end
    always_ff @(posedge clk) begin
        if (cw_lane[2]) cl2[cw_a] <= cw_d[23:16];
        cq2 <= cl2[cr_a];
    end
    always_ff @(posedge clk) begin
        if (cw_lane[3]) cl3[cw_a] <= cw_d[31:24];
        cq3 <= cl3[cr_a];
    end
    always_ff @(posedge clk) begin
        if (cw_tag_we) ctag[cw_a] <= cw_tag;
        ctq <= ctag[cr_a];
    end
    // A read in the clock the same line is written gives nothing certain:
    // the block RAMs' two-port mode has no read-before-write (Verilator's
    // model gives the old contents, the GW2AR's need not). c_coll says the
    // words read this clock are such a read: B_CACHE reads again.
    logic      c_coll;
    always_ff @(posedge clk)
        c_coll <= (cw_lane != 0 || cw_tag_we) && cw_a == cr_a;
    wire       c_hit = ctq == c_tag;
    logic [7:0] c_byte;
    always_comb
        case (c_addr[1:0])
        2'd0: c_byte = cq0;
        2'd1: c_byte = cq1;
        2'd2: c_byte = cq2;
        default: c_byte = cq3;
        endcase

    // The bus for the CPU
    typedef enum logic [3:0] {B_CLR, B_IDLE, B_CACHE, B_FILL, B_IO, B_IOW, B_VGAW, B_VGAR, B_DONE} b_t;
    b_t          b_st;
    logic  [7:0] b_rd;                  // the answer B_DONE gives
    logic  [2:0] io_t;
    // The write queue: four SDRAM words to write, oldest at wq_h; wb_run:
    // the oldest's write is under way. A write to the newest's word goes
    // into it (a word's two bytes, one write) unless that is the oldest,
    // which may be starting.
    logic [20:0] wq_word [4];
    logic  [3:0] wq_be [4];
    logic [31:0] wq_data [4];
    logic  [1:0] wq_h;
    logic  [2:0] wq_n;
    logic        wb_run;
    wire   [1:0] wq_t = wq_h + 2'(wq_n - 3'd1);     // the newest
    wire         wq_merge = wq_n >= 3'd2 && wq_word[wq_t] == c_word;
    wire         wq_take = wq_merge || wq_n != 3'd4;
    // a queued write of the word a miss reads (it goes first)
    logic        wq_has;
    always_comb begin
        wq_has = 0;
        for (int i = 0; i < 4; i++)
            if (3'(i) < wq_n && wq_word[2'(wq_h + 2'(i))] == c_word)
                wq_has = 1;
    end
    // The line buffer: the last SDRAM word the CPU read (from the cache or
    // the SDRAM), by its SDRAM address (an EMS window's page included). A
    // read in that word is answered at once, in B_IDLE: the next bytes of
    // an instruction, a word's second byte. CPU writes update it, DMA
    // writes clear it.
    logic        lb_v;
    logic [20:0] lb_word;
    logic [31:0] lb_d;
    wire         lb_hit = lb_v && lb_word == c_word && c_req && !c_io && !c_inta && !c_we && c_sd;
    logic        fill_run;
    logic        vg_run;

    // The 8237's bus request and acknowledge (the chipset, below)
    logic        dma_hrq /* verilator public_flat_rd */;
    logic        dma_hlda;
    // DMA channel 1's memory accesses (below), the 8237's side
    logic        dma_ch1;               // channel 1's DACK
    logic        dma_mr_n /* verilator public_flat_rd */;
    logic        dma_mw_n, dma_mr_d, dma_mw_d;
    logic [19:0] dma_addr;
    logic        dma_rd_pend /* verilator public_flat_rd */;
    logic        dma_wr_pend, dma_run, dma_inv;
    logic [20:0] dma_word;
    logic  [1:0] dma_lane;
    logic [10:0] dma_cidx;
    logic  [7:0] dma_byte /* verilator public_flat_rd */;
    logic  [7:0] dma_wbyte, sb_dma_wdata;
    wire d_ram = is_ram(dma_addr);
    wire d_sd = d_ram || dma_addr[19:16] == 4'hc || dma_addr[19:16] == 4'hf;
    wire [20:0] d_word = sd_word(dma_addr, ems_pg[dma_addr[15:14]]);

    logic        xm_req, xm_we, xm_ack;
    logic [15:0] xm_a;
    logic  [3:0] xm_be;
    logic [31:0] xm_wd;
    logic        vga_rdone, vga_wbusy;
    logic  [7:0] vga_mem_q;
    wire  [15:0] vga_disp_a;
    assign disp_a = {2'b01, 3'b000, vga_disp_a};
    assign xm_ack = mem_ack && vg_run;
    wire   fill_ack = mem_ack && fill_run;
    wire [7:0] mem_q_byte = mem_q[{c_addr[1:0], 3'b000} +: 8];

    always_comb begin
        c_ack = 0;
        c_rd = b_rd;
        case (b_st)
        B_IDLE:
            if (lb_hit && !dma_inv) begin
                c_ack = 1;
                c_rd = lb_d[{c_addr[1:0], 3'b000} +: 8];
            end
        B_CACHE:
            if (c_coll)
                ;
            else if (c_we)
                c_ack = wq_take;
            else begin
                c_ack = c_hit;
                c_rd = c_byte;
            end
        B_FILL: begin
            c_ack = fill_ack;
            c_rd = mem_q_byte;
        end
        B_DONE: c_ack = 1;
        default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        logic wq_push, wq_pop;          // a write queued, one done (this clock)
        wq_push = 0;
        wq_pop = 0;
        cw_lane <= 0;
        cw_tag_we <= 0;
        dbg_cyc <= c_req && c_ack;
        dbg_type <= c_inta ? 3'd0 : c_io ? (c_we ? 3'd2 : 3'd1) : c_we ? 3'd6 : b_st == B_FILL ? 3'd4 : 3'd5;
        dbg_addr <= c_addr;
        dbg_data <= c_we ? c_wd : c_rd;

        case (b_st)
        // (after reset: every tag cleared)
        B_CLR: begin
            cw_a <= cw_a + 1'b1;
            cw_tag <= TAG_NONE;
            cw_tag_we <= 1;
            if (cw_a == 11'h7ff)
                b_st <= B_IDLE;
        end
        B_IDLE:
            if (dma_inv) begin
                // (a DMA write went to the SDRAM: its line out of the cache)
                cw_a <= dma_cidx;
                cw_tag <= TAG_NONE;
                cw_tag_we <= 1;
                dma_inv <= 0;
            end else if (lb_hit)
                ;                       // (answered from the line buffer)
            else if (c_req) begin
                if (c_io || c_inta)
                    b_st <= B_IO;
                else if (c_sd && !(c_we && !c_ram))
                    b_st <= B_CACHE;
                else if (c_vmem)
                    b_st <= c_we ? B_VGAW : B_VGAR;
                else begin
                    // nothing there (or a write of ROM)
                    b_rd <= 8'hff;
                    b_st <= B_DONE;
                end
            end
        B_CACHE:
            if (c_coll)
                b_st <= B_IDLE;         // (read again: no write this clock)
            else if (c_we) begin
                if (wq_take) begin
                    if (wq_merge) begin
                        wq_be[wq_t][c_addr[1:0]] <= 1;
                        wq_data[wq_t][{c_addr[1:0], 3'b000} +: 8] <= c_wd;
                    end else begin
                        wq_word[2'(wq_h + 2'(wq_n))] <= c_word;
                        wq_be[2'(wq_h + 2'(wq_n))] <= 4'b0001 << c_addr[1:0];
                        wq_data[2'(wq_h + 2'(wq_n))] <= {4{c_wd}};
                        wq_push = 1;
                    end
                    if (lb_v && lb_word == c_word)
                        lb_d[{c_addr[1:0], 3'b000} +: 8] <= c_wd;
                    if (c_hit) begin
                        cw_a <= c_addr[12:2];
                        cw_d <= {4{c_wd}};
                        cw_lane <= 4'b0001 << c_addr[1:0];
                    end
                    b_st <= B_IDLE;
                end
            end else if (c_hit) begin
                lb_v <= 1;
                lb_word <= c_word;
                lb_d <= {cq3, cq2, cq1, cq0};
                b_st <= B_IDLE;
            end else
                b_st <= B_FILL;
        B_FILL:
            if (fill_ack) begin
                cw_a <= c_addr[12:2];
                cw_d <= mem_q;
                cw_lane <= 4'b1111;
                cw_tag <= c_tag;
                cw_tag_we <= 1;
                lb_v <= 1;
                lb_word <= c_word;
                lb_d <= mem_q;
                b_st <= B_IDLE;
            end
        // I/O: the cycle, active six clocks, the read's data at its end.
        // (The 8237 ignores its ports while it has the bus, S1-S4: an
        // access to them waits until it is idle, and it is not given the
        // bus during one.)
        B_IO: if (!(c_io && !c_inta && c_addr[9:4] == 6'h00 && (dma_hrq || dma_hlda))) begin
            cyc_type <= c_inta ? S_INTA : c_we ? S_IOW : S_IOR;
            cyc_addr <= {4'h0, c_addr[15:0]};
            cyc_active <= 1;
            wr_data <= c_wd;
            if (c_we && !c_inta)
                wr_cnt <= 2;
            io_t <= 3'd5;
            b_st <= B_IOW;
        end
        B_IOW:
            if (io_t != 0)
                io_t <= io_t - 1'b1;
            else begin
                b_rd <= din;
                cyc_active <= 0;
                b_st <= B_DONE;
            end
        // The VGA's memory: a write once the VGA's last has gone; a read
        // until the VGA has its data (or does not claim the address)
        B_VGAW:
            if (!vga_wbusy && !wr_strobe) begin
                cyc_type <= S_MEMW;
                cyc_addr <= c_addr;
                wr_data <= c_wd;
                wr_cnt <= 2;
                b_st <= B_DONE;
            end
        B_VGAR:
            if (!cyc_active) begin
                cyc_type <= S_MEMR;
                cyc_addr <= c_addr;
                cyc_active <= 1;
                io_t <= 3'd1;
            end else if (io_t != 0)
                io_t <= io_t - 1'b1;
            else if (!vga_mem_sel || vga_rdone) begin
                b_rd <= vga_mem_sel ? vga_mem_q : 8'hff;
                cyc_active <= 0;
                b_st <= B_DONE;
            end
        default: b_st <= B_IDLE;
        endcase
        if (wr_cnt != 0)
            wr_cnt <= wr_cnt - 1'b1;

        // DMA (channel 1) in the memory: the 8237's memory read begins a
        // read of the SDRAM (the 8237 waits, ready low, until it has the
        // byte); its memory write ends with a write of the SDRAM (and the
        // line out of the cache). Only RAM is written; what is not in the
        // SDRAM reads FFh.
        dma_mr_d <= dma_mr_n;
        dma_mw_d <= dma_mw_n;
        if (dma_ch1 && dma_mr_d && !dma_mr_n) begin
            if (d_sd) begin
                dma_rd_pend <= 1;
                dma_word <= d_word;
                dma_lane <= dma_addr[1:0];
            end else
                dma_byte <= 8'hff;
        end
        if (dma_ch1 && dma_mw_d && !dma_mw_n && d_ram) begin
            dma_wr_pend <= 1;
            dma_word <= d_word;
            dma_lane <= dma_addr[1:0];
            dma_cidx <= dma_addr[12:2];
            dma_wbyte <= sb_dma_wdata;
        end

        // The SDRAM's general port: a miss's read first (the CPU waits for
        // it; but after a queued write of its word, and after a DMA write),
        // then the write queue, then DMA's access (with the queue empty: it
        // may hold the word), then the VGA
        if (mem_req) begin
            if (mem_ack) begin
                mem_req <= 0;
                fill_run <= 0;
                vg_run <= 0;
                if (wb_run) begin
                    wb_run <= 0;
                    wq_h <= wq_h + 1'b1;
                    wq_pop = 1;
                end
                if (dma_run) begin
                    dma_run <= 0;
                    if (dma_rd_pend) begin
                        dma_rd_pend <= 0;
                        dma_byte <= mem_q[{dma_lane, 3'b000} +: 8];
                    end else begin
                        dma_wr_pend <= 0;
                        dma_inv <= 1;
                        if (lb_word == dma_word)
                            lb_v <= 0;
                    end
                end
            end
        end else if (b_st == B_FILL && !fill_run && !wq_has && !dma_inv) begin
            mem_req <= 1;
            mem_we <= 0;
            mem_a <= c_word;
            fill_run <= 1;
        end else if (wq_n != 0) begin
            mem_req <= 1;
            mem_we <= 1;
            mem_a <= wq_word[wq_h];
            mem_be <= wq_be[wq_h];
            mem_wd <= wq_data[wq_h];
            wb_run <= 1;
        end else if (dma_rd_pend || dma_wr_pend) begin
            mem_req <= 1;
            mem_we <= dma_wr_pend && !dma_rd_pend;
            mem_a <= dma_word;
            mem_be <= 4'b0001 << dma_lane;
            mem_wd <= {4{dma_wbyte}};
            dma_run <= 1;
        end else if (xm_req) begin
            mem_req <= 1;
            mem_we <= xm_we;
            mem_a <= {2'b01, 3'b000, xm_a};
            mem_be <= xm_be;
            mem_wd <= xm_wd;
            vg_run <= 1;
        end

        wq_n <= wq_n + 3'(wq_push) - 3'(wq_pop);

        if (rst) begin
            b_st <= B_CLR;
            cw_a <= 0;
            cyc_type <= S_PASV;
            cyc_active <= 0;
            wr_cnt <= 0;
            mem_req <= 0;
            mem_we <= 0;
            wq_h <= 0;
            wq_n <= 0;
            wb_run <= 0;
            lb_v <= 0;
            fill_run <= 0;
            vg_run <= 0;
            dma_rd_pend <= 0;
            dma_wr_pend <= 0;
            dma_run <= 0;
            dma_inv <= 0;
            dma_mr_d <= 1;
            dma_mw_d <= 1;
        end
    end

    // =====================================================================
    // Chipset

    logic [7:0] pic_q, pit_q, ppi_q, dma_q;
    logic [7:0] irq /* verilator public_flat_rd */;
    logic [2:0] timer_out;
    logic [7:0] port_b_out, port_a_in, port_c_in, pb;
    logic       port_b_io;
    logic [7:0] kbd_byte;
    logic       kbd_irq;
    logic       nmi_mask;

    // KF chips latch a write on the rising edge of write_enable_n while
    // chip_select_n is low; cyc_addr (and so the selects) stays valid until
    // the next bus cycle.
    wire io_read_n = !io_rd;
    wire io_write_n = !io_wr;

    KF8259 pic (
        .clock(clk), .reset(rst),
        .chip_select_n(!(io_cyc && sel_pic)), .read_enable_n(io_read_n),
        .write_enable_n(io_write_n), .address(port[0]),
        .data_bus_in(wr_data), .data_bus_out(pic_q), .data_bus_io(),
        .cascade_in(3'd0), .cascade_out(), .cascade_io(),
        .slave_program_n(1'b1), .buffer_enable(), .slave_program_or_enable_buffer(),
        .interrupt_acknowledge_n(!inta), .interrupt_to_cpu(intr),
        .interrupt_request(irq)
    );

    KF8253 pit (
        .clock(clk), .reset(rst),
        .chip_select_n(!(io_cyc && sel_pit)), .read_enable_n(io_read_n),
        .write_enable_n(io_write_n), .address(port[1:0]),
        .data_bus_in(wr_data), .data_bus_out(pit_q),
        .counter_0_clock(timer_clk), .counter_0_gate(1'b1), .counter_0_out(timer_out[0]),
        .counter_1_clock(timer_clk), .counter_1_gate(1'b1), .counter_1_out(timer_out[1]),
        .counter_2_clock(timer_clk), .counter_2_gate(port_b_out[0] && !port_b_io),
        .counter_2_out(timer_out[2])
    );

    KF8255 ppi (
        .clock(clk), .reset(rst),
        .chip_select_n(!(io_cyc && sel_ppi)), .read_enable_n(io_read_n),
        .write_enable_n(io_write_n), .address(port[1:0]),
        .data_bus_in(wr_data), .data_bus_out(ppi_q),
        .port_a_in(port_a_in), .port_a_out(), .port_a_io(),
        .port_b_in(8'hff), .port_b_out(port_b_out), .port_b_io(port_b_io),
        .port_c_in(port_c_in), .port_c_out(), .port_c_io()
    );

    assign pb = port_b_io ? 8'h00 : port_b_out;

    // Port A: keyboard data, or the switches with PB7 set (as on the
    // 5150). Port C: switch nibble (PB3 selects high or low), timer 2
    // output, no parity errors.
    assign port_a_in = pb[7] ? sw1 : kbd_byte;
    assign port_c_in = {2'b00, timer_out[2], 1'b0, pb[3] ? sw1[7:4] : sw1[3:0]};
    assign speaker = timer_out[2] && pb[1];

    // The keyboard (its timing from the OPL's 3.58 MHz enable)
    xt_kbd #(.OSC_HZ(3579545)) kbd (
        .clk(clk), .rst(rst), .osc_ce(opl_cen),
        .clk_line(pb[6]), .clear(pb[7]),
        .rd(io_rd && sel_ppi && port[1:0] == 2'd0 && !pb[7]),
        .host_valid(kbd_valid), .host_data(kbd_data), .host_ready(kbd_ready),
        .data(kbd_byte), .irq(kbd_irq)
    );

    logic com1_irq, vga_irq, sb_irq;
    assign irq = {sb_irq, 2'b00, com1_irq, 1'b0, vga_irq, kbd_irq, timer_out[0]};

    // DMA controller. Channel 0 does the DRAM refresh: on the XT, PIT
    // channel 1 sets a flip-flop that requests it every 15 us, and DACK0
    // clears it (the BIOS checks that channel 0 counts). Here nothing is
    // read or written for it (the SDRAM is refreshed by its controller).
    // Channel 1 is the Sound Blaster's: its transfers read or write the
    // memory through the SDRAM's port (the bus above), the 8237 waiting
    // (ready low) for a read's byte. The 8237 gets its acknowledge (HLDA)
    // whenever it asks and the CPU goes on meanwhile: an XT's CPU loses
    // about a twentieth of its time to the refresh, this one none.
    // GLaBIOS checks on a cold boot that channel 0 reached its terminal
    // count (65536 refreshes, a second) during the memory test, which this
    // CPU finishes sooner: until channel 0 first reaches it after a reset,
    // refresh is requested again as soon as the 8237 lets the bus go (a
    // count in some 60 ms).
    logic [3:0] dma_ack_n /* verilator public_flat_rd */;
    logic       refresh_req, timer1_d, refresh_fast, dma_eop_n;
    logic [15:0] dma_a16;
    logic [3:0] dma_page1;          // 83h: channel 1's address bits 19-16
    logic       sb_drq /* verilator public_flat_rd */;
    logic       dack1_d;
    assign dma_ch1 = !dma_ack_n[1];
    assign dma_addr = {dma_page1, dma_a16};
    wire   sb_dma_done = dack1_d && !dma_ch1;
    always_ff @(posedge clk)
        dack1_d <= dma_ch1 && !rst;

    always_ff @(posedge clk) begin
        if (xt_ce)
            dma_hlda <= dma_hrq && !(cyc_active && io_cyc && sel_dma);
        timer1_d <= timer_out[1];
        if ((timer_out[1] && !timer1_d) || (refresh_fast && !dma_hrq && !dma_hlda))
            refresh_req <= 1;
        else if (!dma_ack_n[0])
            refresh_req <= 0;
        if (!dma_ack_n[0] && !dma_eop_n)
            refresh_fast <= 0;
        if (rst) begin
            dma_hlda <= 0;
            refresh_req <= 0;
            refresh_fast <= 1;
        end
    end

    KF8237 dma (
        .clock(clk), .cpu_ce_posedge(xt_ce), .cpu_ce_negedge(xt_ce_neg), .reset(rst),
        .chip_select_n(!(io_cyc && sel_dma)), .ready(!dma_rd_pend), .hold_acknowledge(dma_hlda),
        .dma_request({2'b00, sb_drq, refresh_req}), .data_bus_in(wr_data),
        .data_bus_out(dma_q),
        .io_read_n_in(io_read_n), .io_read_n_out(), .io_read_n_io(),
        .io_write_n_in(io_write_n), .io_write_n_out(), .io_write_n_io(),
        .end_of_process_n_in(1'b1), .end_of_process_n_out(dma_eop_n),
        .address_in(port[3:0]), .address_out(dma_a16), .output_highst_address(),
        .hold_request(dma_hrq), .dma_acknowledge(dma_ack_n), .address_enable(), .address_strobe(),
        .memory_read_n(dma_mr_n), .memory_write_n(dma_mw_n)
    );

    always_ff @(posedge clk) begin
        if (io_wr && sel_page && port[1:0] == 2'd0)
            post_code <= wr_data;
        if (io_wr && sel_page && port[1:0] == 2'd3)
            dma_page1 <= wr_data[3:0];
        if (io_wr && sel_nmi)
            nmi_mask <= wr_data[7];
        if (rst) begin
            post_code <= 0;
            dma_page1 <= 0;
            nmi_mask <= 0;
        end
    end

    // Port E9h: to the board's serial port
    always_ff @(posedge clk) begin
        e9_valid <= io_wr && wr_cnt == 2 && port[9:0] == 10'h0e9;
        e9_data <= wr_data;
    end

    // =====================================================================
    // Sound: the speaker, the AdLib's OPL2 (the Sound Blaster's too) and
    // the Sound Blaster's DSP

    logic        [7:0] opl_q;
    logic signed [15:0] opl_snd;

    jtopl2 opl (
        .rst(rst), .clk(clk), .cen(opl_cen),
        .din(wr_data), .addr(port[0]),
        .cs_n(!(io_cyc && sel_opl)), .wr_n(!(io_wr && sel_opl && wr_cnt == 2)),
        .dout(opl_q), .irq_n(), .snd(opl_snd), .sample()
    );

    logic        [7:0] sb_q;
    logic signed [15:0] sb_dac, snd;
    sb_dsp #(.CLK_HZ(CLK_HZ)) sb (
        .clk(clk), .rst(rst),
        .a(port[3:0]), .rd(io_rd && sel_sb), .wr(io_wr && sel_sb && wr_cnt == 2),
        .wdata(wr_data), .rdata(sb_q), .irq(sb_irq),
        .drq(sb_drq), .dack(dma_ch1), .dma_done(sb_dma_done), .dma_rdata(dma_byte),
        .dma_wdata(sb_dma_wdata), .dac(sb_dac)
    );
    always_ff @(posedge clk)
        snd <= (opl_snd >>> 1) + (sb_dac >>> 1);

    pcm_sampler #(.CLK_HZ(real'(CLK_HZ))) audio (
        .clk(clk), .rst(rst), .speaker(speaker), .snd_l(snd), .snd_r(snd),
        .valid(aud_valid), .left(aud_l), .right(aud_r)
    );

    // =====================================================================
    // The link to the computer (and port E9h's bytes)

    logic [7:0] link_q;
    wire        dd_valid;
    wire  [7:0] dd_data;
    debug_dump #(.CLK_HZ(CLK_HZ), .WATCH(20'hA0000)) dump (
        .clk(clk), .rst(rst), .go(dump_go),
        .state(cpu_state), .inst_done(c_done), .intr(intr),
        .cyc(dbg_cyc), .cyc_type(dbg_type), .cyc_addr(dbg_addr), .cyc_data(dbg_data),
        .valid(dd_valid), .data(dd_data)
    );
    serial_link #(.CLK_HZ(CLK_HZ)) link (
        .clk(clk), .rst(rst),
        .a(port[2:0]), .rd(io_rd && sel_link), .wr(io_wr && sel_link && wr_cnt == 2),
        .wdata(wr_data), .rdata(link_q),
        .e9_valid(e9_valid || dd_valid), .e9_data(dd_valid ? dd_data : e9_data),
        .rx(uart_rx), .tx(uart_tx),
        .rin_valid(rin_valid), .rin_kbd(rin_kbd), .rin_rpt(rin_rpt),
        .rate(link_rate)
    );

    // =====================================================================
    // COM1 and the mouse on it

    logic [7:0] com1_q, m_rx_data;
    logic       m_rx_valid, m_rx_ready, com1_dtr, com1_rts;
    uart8250 #(.CLK_HZ(real'(CLK_HZ))) com1 (
        .clk(clk), .rst(rst), .a(port[2:0]),
        .rd(io_rd && sel_com1), .wr(io_wr && sel_com1 && wr_cnt == 2),
        .wdata(wr_data), .rdata(com1_q), .irq(com1_irq),
        .rx_valid(m_rx_valid), .rx_data(m_rx_data), .rx_ready(m_rx_ready),
        .tx_valid(), .tx_data(),
        .dtr(com1_dtr), .rts(com1_rts), .cts(1'b0), .dsr(1'b0), .ri(1'b0), .dcd(1'b0)
    );
    serial_mouse #(.CLK_HZ(real'(CLK_HZ))) mouse (
        .clk(clk), .rst(rst),
        .in_valid(mouse_valid), .in_data(mouse_data), .in_ready(mouse_ready),
        .dtr(com1_dtr), .rts(com1_rts),
        .rx_valid(m_rx_valid), .rx_data(m_rx_data), .rx_ready(m_rx_ready)
    );

    // =====================================================================
    // VGA

    logic [7:0] vga_io_q;

    // Writes as one pulse (the attribute controller's flip-flop toggles on
    // each); reads as levels (side effects happen on the first cycle)
    // vid_blank: outside the picture itself (the CRTC's display enable),
    // its border too, so that the HDMI's active picture is always the
    // mode's 640 x 350/400/480, whatever the border's width (Keen 4 widens
    // it, and a monitor gave up on the 672 dots that made)
    // (and blanked as the CRTC has it: unprogrammed, at reset, its display
    // enable comes and goes every few dots)
    wire vid_de, vga_blank;
    assign vid_blank = vga_blank || !vid_de;

    vga #(.VGA(1), .FIXED(1), .CLK_HZ(CLK_HZ)) vga_card (
        .clk(clk), .rst(rst), .dce14(1'b0), .dce16(1'b0), .dce25(1'b1), .dce28(1'b0),
        .io_wr(io_wr && sel_vgai && wr_cnt == 2), .io_rd(io_rd && sel_vgai),
        .io_a(port[9:0]), .io_wdata(wr_data), .io_rdata(vga_io_q), .io_sel(vga_io_sel),
        .vse46_wr(1'b0),
        .mem_wr(mem_wr), .mem_rd(cyc_active && mem_rcyc && sel_vmem),
        .mem_lin(1'b0), .mem_a(cyc_addr), .mem_a_hi(2'd0),
        .mem_wdata(wr_data), .mem_rdata(vga_mem_q), .mem_sel(vga_mem_sel),
        .mem_rdone(vga_rdone), .mem_wbusy(vga_wbusy),
        .xm_req(xm_req), .xm_we(xm_we), .xm_a(xm_a), .xm_be(xm_be), .xm_wd(xm_wd),
        .xm_ack(xm_ack), .xm_q(mem_q),
        .xm_disp_req(disp_req), .xm_disp_a(vga_disp_a),
        .xm_disp_valid(disp_valid), .xm_disp_q(disp_q),
        .sync_pol(vid_pol),
        .irq(vga_irq),
        .s3_map(), .s3_cfg(), .s3_bar_wr(1'b0), .s3_bar_d(8'd0),
        .eng_go(1'b0), .eng_row(19'd0), .eng_be(8'd0), .eng_wd(64'd0), .eng_q(),
        .vm_go(), .vm_row(), .vm_be(), .vm_wd(),
        .vr_req(), .vr_row(), .vr_q(64'd0), .vr_done(1'b0), .vr_wait(),
        .sc_go(), .sc_cur(), .sc_cur_line(), .sc_line(), .sc_beats(), .sc_bank(), .sc_start(),
        .sc_wr(1'b0), .sc_a(9'd0), .sc_cur_wr(1'b0), .sc_d(128'd0),
        .ce(), .hs(vid_hs), .vs(vid_vs), .blank(vga_blank), .de(vid_de), .rgb(vid_rgb),
        .test_en(1'b0), .test_a(16'd0), .test_q(),
        .dbg_a(8'd0), .dbg_q()
    );

    // =====================================================================
    // XT-IDE and disk

    logic [7:0]  ide_q;
    logic        ide_cs1, ide_cs3, ide_rd_n, ide_wr_n;
    logic [2:0]  ide_a;
    logic [15:0] ide_wdata, ide_rdata;

    xtide xtide (
        .clk(clk), .rst(rst), .mode(2'd2),
        .cs(io_cyc && sel_ide), .a(port[4:0]),
        .ior_n(!(io_rd && sel_ide)), .iow_n(!(io_wr && sel_ide)),
        .wdata(wr_data), .rdata(ide_q),
        .ide_cs1(ide_cs1), .ide_cs3(ide_cs3), .ide_a(ide_a),
        .ide_rd_n(ide_rd_n), .ide_wr_n(ide_wr_n),
        .ide_wdata(ide_wdata), .ide_rdata(ide_rdata)
    );

    ata_disk hd (
        .clk(clk), .rst(rst), .sectors(hd_sectors),
        .cs1(ide_cs1), .cs3(ide_cs3), .a(ide_a), .rd_n(ide_rd_n), .wr_n(ide_wr_n),
        .wdata(ide_wdata), .rdata(ide_rdata), .irq(),
        .m_lock(), .m_req(m_blk_req), .m_write(m_blk_write), .m_dev(),
        .m_count(m_blk_count), .m_lba(m_blk_lba), .m_done(m_blk_done),
        .m_err(m_blk_err), .m_idle(m_blk_idle), .m_addr(m_blk_addr),
        .m_we(m_blk_we), .m_wdata(m_blk_wdata), .m_rdata(m_blk_rdata)
    );

    // =====================================================================
    // A device's read data

    always_comb begin
        din = 8'hff;
        case (cyc_type)
        S_IOR:
            if (sel_pic)       din = pic_q;
            else if (sel_pit)  din = pit_q;
            else if (sel_ppi)  din = ppi_q;
            else if (sel_dma)  din = dma_q;
            else if (sel_vgai && vga_io_sel) din = vga_io_q;
            else if (sel_ide)  din = ide_q;
            else if (sel_opl)  din = opl_q;
            else if (sel_sb)   din = sb_q;
            else if (sel_com1) din = com1_q;
            else if (sel_link) din = link_q;
        S_INTA:
            din = pic_q;
        default: ;
        endcase
    end
endmodule

`default_nettype wire
