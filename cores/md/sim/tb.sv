// md_sys with a model of the SDRAM, and a look over the machine's shoulder: what the
// 68000, the Z80 and the VDP's DMA read from the cartridge must be what is in the file, or
// what was last written to its RAM or the work RAM; and what the VDP reads what is in VRAM.
`default_nettype none

module tb #(parameter int QUIET = 270_000) (
    input  wire        clk, clk_z, rst, reset_btn, flush, px, px_rst,
    output wire        sd_clk, sd_cs_n, sd_mosi,
    input  wire        sd_miso, uart_rx,
    output wire [23:0] rgb,
    output wire        blank, hs, vs, aud_valid,
    output wire [15:0] aud_l, aud_r,
    output wire        running, fault, saving,
    output int         errors,          // the SDRAM's rules broken
    output int         refreshes,
    output int         reads, wrong,
    output int         late             // reads that took longer than MOST clocks
);
    localparam int MOST = 24;
    wire [31:0] dq;
    wire [10:0] a;
    wire  [1:0] ba;
    wire  [3:0] dqm;
    wire        cs_n, we_n, ras_n, cas_n, cke;
    // (a pass over the saves 10 ms after the last write, 20 at the latest)
    md_sys #(.SAVE_QUIET(QUIET), .SAVE_LATEST(2 * QUIET)) sys (
        .clk(clk), .clk_z(clk_z), .rst(rst), .reset_btn(reset_btn), .px(px), .px_rst(px_rst),
        .sdram_dq(dq), .sdram_a(a), .sdram_ba(ba), .sdram_dqm(dqm), .sdram_cs_n(cs_n), .sdram_we_n(we_n),
        .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_cke(cke),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(1'b0), .rpt_port(1'b0), .rpt(56'd0), .typ(4'd0), .uart_rx(uart_rx),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .flush(flush), .saving(saving), .running(running), .fault(fault)
    );
    sdram_chip #(.NS(18.518), .LATE(1)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );

    logic  [7:0] rom [0:6291455] /* verilator public_flat_rw */;
    int          rom_size /* verilator public_flat_rw */;
    logic [15:0] ram [0:131071];        // the cartridge's 64K words, then the work RAM's 32K
    logic  [1:0] known [0:131071];
    logic [15:0] vram [0:32767];
    logic  [1:0] v_known [0:32767];
    wire         is_ram = sys.mem_a[24:20] == 5'b01000;
    wire  [16:0] ra = {!sys.mem_a[17], sys.mem_a[16:1]};
    wire  [23:0] at = {sys.mem_a[23:1], 1'b0};
    wire  [15:0] want = is_ram ? ram[ra] : {rom[at], rom[at | 24'd1]};
    wire         sure = is_ram ? known[ra] == 2'b11 : at < rom_size;
    logic        req_r = 0, ack_r = 0, v_ack_r = 0, v32_ack_r = 0;
    int          t = 0;
    initial
        for (int i = 0; i < 131072; i++) begin
            known[i] = 0;
            v_known[i % 32768] = 0;
        end
    task automatic check(input string what, input logic [23:0] where, input logic [31:0] is, should);
        reads <= reads + 1;
        if (is != should) begin
            if (wrong < 10) $display("%s %06x: %08x, not %08x at %0t", what, where, is, should, $time);
            wrong <= wrong + 1;
        end
    endtask
    always @(posedge clk) begin
        ack_r <= sys.mem_ack;
        v_ack_r <= sys.v16_ack;
        v32_ack_r <= sys.v32_ack;
        t <= sys.mem_req != sys.mem_ack ? t + 1 : 0;
        if (running && sys.mem_ack != ack_r) begin
            if (t > MOST) late <= late + 1;
            if (sys.mem_we && is_ram)
                for (int i = 0; i < 2; i++)
                    if (sys.mem_be[i]) begin
                        ram[ra][8 * i +: 8] <= sys.mem_d[8 * i +: 8];
                        known[ra][i] <= 1;
                    end
            if (!sys.mem_we && sure)
                check(is_ram ? "RAM" : "ROM", at, {16'd0, sys.mem_q}, {16'd0, want});
        end
        if (running && sys.v16_ack != v_ack_r) begin
            if (sys.v16_we) begin
                for (int i = 0; i < 2; i++)
                    if (!(i == 1 ? sys.v16_u_n : sys.v16_l_n)) begin
                        vram[sys.v16_a][8 * i +: 8] <= sys.v16_d[8 * i +: 8];
                        v_known[sys.v16_a][i] <= 1;
                    end
            end else if (v_known[sys.v16_a] == 2'b11)
                check("VRAM", 24'({sys.v16_a, 1'b0}), {16'd0, sys.v16_q}, {16'd0, vram[sys.v16_a]});
        end
        // (what is written as it is read may be either)
        if (running && sys.v32_ack != v32_ack_r && sys.v16_req == sys.v16_ack
            && v_known[{sys.v32_a[15:2], 1'b0}] == 2'b11 && v_known[{sys.v32_a[15:2], 1'b1}] == 2'b11)
            check("VRAM32", 24'({sys.v32_a, 1'b0}), sys.v32_q, {vram[{sys.v32_a[15:2], 1'b1}], vram[{sys.v32_a[15:2], 1'b0}]});
    end
endmodule

`default_nettype wire
