// gb_sys with a model of the SDRAM, and a look over the machine's shoulder: what the
// CPU reads from the cartridge must be what is in the file, or what was
// last written to its RAM.
`default_nettype none

module tb (
    input  wire        clk, rst, reset_btn, flush, px, px_rst,
    output wire        sd_clk, sd_cs_n, sd_mosi,
    input  wire        sd_miso, uart_rx,
    output wire [23:0] rgb,
    output wire        blank, hs, vs, aud_valid,
    output wire [15:0] aud_l, aud_r,
    output wire        running, fault, saving,
    output int         errors,          // the SDRAM's rules broken
    output int         refreshes,
    output int         reads, wrong,    // the CPU's
    output int         late             // clocks that it had to wait
);
    wire [31:0] dq;
    wire [10:0] a;
    wire  [1:0] ba;
    wire  [3:0] dqm;
    wire        cs_n, we_n, ras_n, cas_n, cke;
    // (a pass over the saves 5 ms after the last write, 10 at the latest)
    gb_sys #(.SAVE_QUIET(168_750), .SAVE_LATEST(337_500), .FAST(1)) sys (
        .clk(clk), .rst(rst), .reset_btn(reset_btn), .px(px), .px_rst(px_rst),
        .sdram_dq(dq), .sdram_a(a), .sdram_ba(ba), .sdram_dqm(dqm), .sdram_cs_n(cs_n), .sdram_we_n(we_n),
        .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_cke(cke),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(1'b0), .rpt_port(1'b0), .rpt(56'd0), .typ(4'd0), .uart_rx(uart_rx),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .flush(flush), .saving(saving), .running(running), .fault(fault), .missing()
    );
    sdram_chip #(.NS(29.6)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );

    logic [7:0] rom [0:4194303] /* verilator public_flat_rw */;
    int         rom_size /* verilator public_flat_rw */;
    logic [7:0] sram [0:131071];
    logic       known [0:131071];
    // (the boot ROM without the logo: half a second less of silence)
    always @(posedge rst) begin
        sys.machine.boot_rom.rom[12'h991] = 1;
        sys.machine.boot_rom.rom[12'h9a1] = 1;
    end
    // (the CPU takes its byte at the end of T3, an OAM DMA later than that)
    wire        take = running && sys.cart_rd && sys.machine.cpu_clken && sys.machine.cpu_tstate == 3'd3;
    logic       we_r;
    always @(posedge clk) begin
        we_r <= sys.cram_wr;
        if (sys.cram_wr && !we_r) begin
            sram[sys.cram_a] <= sys.cart_di;
            known[sys.cram_a] <= 1;
        end
        if (take && !sys.cart_ok)
            late <= late + 1;
        else if (take && sys.is_cram ? known[sys.cram_a] : take && int'(sys.mbc_a) < rom_size) begin
            reads <= reads + 1;
            if (sys.cart_q != (sys.is_cram ? sram[sys.cram_a] : rom[sys.mbc_a[21:0]])) begin
                if (wrong < 10) $display("%s %06x: %02x at %0t", sys.is_cram ? "RAM" : "ROM", sys.mbc_a, sys.cart_q, $time);
                wrong <= wrong + 1;
            end
        end
    end
endmodule

`default_nettype wire
