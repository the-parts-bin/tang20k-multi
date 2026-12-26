// snes_sys with a model of the GW2AR's SDRAM (2K rows x 256 columns x 4 banks x
// 32 bits), and a look over the machine's shoulder: what the CPU and the sound
// chip read must be what was last written there.
`default_nettype none

module tb (
    input  wire        clk, fclk, rst, reset_btn, px, px_rst,
    output wire        sd_clk, sd_cs_n, sd_mosi,
    input  wire        sd_miso, uart_rx,
    output wire [23:0] rgb,
    output wire        blank, hs, vs, aud_valid,
    output wire [15:0] aud_l, aud_r,
    output wire        running, fault, big,
    output int         errors,          // the SDRAM's rules broken
    output int         wrong,           // bytes misread
    output int         reads, late, refreshes, clashes
);
    wire [31:0] dq;
    wire [10:0] a;
    wire  [1:0] ba;
    wire  [3:0] dqm;
    wire        cs_n, we_n, ras_n, cas_n, cke;
    snes_sys sys (
        .clk(clk), .fclk(fclk), .rst(rst), .reset_btn(reset_btn), .px(px), .px_rst(px_rst),
        .sdram_dq(dq), .sdram_a(a), .sdram_ba(ba), .sdram_dqm(dqm), .sdram_cs_n(cs_n), .sdram_we_n(we_n),
        .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_cke(cke),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(1'b0), .rpt_port(1'b0), .rpt(56'd0), .typ(4'd0), .uart_rx(uart_rx),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .running(running), .fault(fault)
    );
    assign big = sys.big;

    // ---------------------------------------------------------------------
    // The SDRAM. It takes commands half a clock after the controller
    // sends them; what it reads is there two clocks later, until the
    // controller has taken it (in the chip not much longer, either).

    logic [31:0] mem [0:2097151] /* verilator public_flat_rw */;
    logic [10:0] row [0:3];
    logic  [3:0] open = 0;
    int          t = 0;
    int          act [0:3], ready_at [0:3], ref_at = -100;     // ready_at: precharged by itself
    logic [31:0] out1, out2, out3;
    logic        oe1 = 0, oe2 = 0, oe3 = 0;
    logic        off = 0;
    always @(posedge fclk) off <= oe3;
    assign dq = oe3 && !off ? out3 : 32'hzzzzzzzz;
    wire  [2:0] cmd = {ras_n, cas_n, we_n};
    wire [20:0] at = {ba, row[ba], a[7:0]};
    task automatic complain(input string what);
        if (errors < 10)
            $display("SDRAM: %s, bank %0d, clock %0d", what, ba, t);
        errors <= errors + 1;
    endtask
    logic mode = 0;
    logic [15:0] rst_r = '1;
    always @(negedge fclk) begin
        t <= t + 1;
        out2 <= out1;
        oe2 <= oe1;
        out3 <= out2;
        oe3 <= oe2;
        off <= 0;
        oe1 <= 0;
        rst_r <= {rst_r[14:0], rst};
        if (!cs_n && !rst_r[15])         // (nothing is on the pins before the reset)
            case (cmd)
            3'b011: begin
                if (open[ba]) complain("activated twice");
                if (t < ready_at[ba]) complain("activated before the precharge is over");
                if (t - act[ba] < 6) complain("tRC");
                if (t - ref_at < 6) complain("activated in a refresh");
                open[ba] <= 1;
                row[ba] <= a;
                act[ba] <= t;
            end
            3'b101, 3'b100: begin
                if (!open[ba]) complain("read or write without a row");
                if (t - act[ba] < 2) complain("tRCD");
                if (!a[10]) complain("no precharge");
                open[ba] <= 0;
                if (we_n) begin
                    out1 <= mem[at];
                    oe1 <= 1;
                    ready_at[ba] <= t + 3;
                end else begin
                    for (int i = 0; i < 4; i++)
                        if (!dqm[i]) mem[at][8 * i +: 8] <= dq[8 * i +: 8];
                    ready_at[ba] <= t + 4;
                end
            end
            3'b001: begin
                if (open != 0) complain("refresh with a row open");
                for (int i = 0; i < 4; i++)
                    if (mode && t < ready_at[i]) complain("refresh before the precharge is over");
                ref_at <= t;
                refreshes <= refreshes + 1;
            end
            3'b010: open <= 0;
            3'b000: begin
                mode <= 1;
                if (a != 11'h020) complain("mode");
            end
            default: ;
            endcase
    end

    // ---------------------------------------------------------------------
    // The machine's reads. The 65C816 takes its byte with SYSCLKF_CE, a DMA with
    // SYSCLKR_CE, the sound chips with SMP_CE.

    logic [7:0] wram [0:131071], bsram [0:131071], aram [0:65535];
    logic       wk [0:131071], bk [0:131071], ak [0:65535];
    wire        dma = sys.main.SNES.CPU.DMA_ACTIVE;
    wire        take = running && !sys.main.SNES.CPU.REFRESHED
                       && (dma ? sys.main.SNES.CPU.SYSCLKR_CE : sys.main.SNES.CPU.SYSCLKF_CE);
    wire  [7:0] wq = sys.wram_a[0] ? sys.port1[15:8] : sys.port1[7:0];
    wire  [7:0] aq = sys.aram_a[0] ? sys.aram_q[15:8] : sys.aram_q[7:0];
    wire        ace = sys.main.SNES.dsp.CE;
    logic       ww, bw, aw;
    task automatic compare(input string what, input logic [16:0] adr, input logic [7:0] got, input logic [7:0] want);
        reads <= reads + 1;
        if (got != want) begin
            if (wrong < 10) $display("%s %05x: %02x, not %02x, at %0d%s", what, adr, got, want, t, dma ? ", DMA" : "");
            wrong <= wrong + 1;
        end
    endtask
    always @(posedge clk) begin
        ww <= sys.wram_wr;
        bw <= sys.bsram_wr;
        aw <= sys.aram_wr;
        if (sys.wram_wr && !ww) begin wram[sys.wram_a] <= sys.wram_d; wk[sys.wram_a] <= 1; end
        if (sys.bsram_wr && !bw) begin bsram[sys.bsram_a[16:0]] <= sys.bsram_d; bk[sys.bsram_a[16:0]] <= 1; end
        if (sys.aram_wr && (!aw || sys.aram_a != sys.aram_a_r)) begin aram[sys.aram_a] <= sys.aram_d; ak[sys.aram_a] <= 1; end
        if (take && sys.wram_rd && wk[sys.wram_a])
            compare("WRAM", sys.wram_a, wq, wram[sys.wram_a]);
        if (take && sys.bsram_rd && bk[sys.bsram_a[16:0]])
            compare("cartridge RAM", sys.bsram_a[16:0], sys.bsram_q, bsram[sys.bsram_a[16:0]]);
        if (take && !sys.rom_ce_n && sys.rom_a[21:0] < 22'(rom_size) && !sys.wram_rd && !sys.bsram_rd)
            compare("ROM", sys.rom_a[16:0], sys.rom_a[0] ? sys.port0[15:8] : sys.port0[7:0], rom[sys.rom_a[21:0]]);
        if (ace && sys.aram_rd && ak[sys.aram_a])
            compare("ARAM", {1'b0, sys.aram_a}, aq, aram[sys.aram_a]);
        if (running && sys.main.SNES.dsp.CE_LATE && !ace)
            late <= late + 1;
        if (running && take && dma && sys.wram_rd)
            clashes <= clashes + 1;
    end

    logic [7:0] rom [0:4194303] /* verilator public_flat_rw */;
    int         rom_size /* verilator public_flat_rw */;
endmodule

`default_nettype wire
