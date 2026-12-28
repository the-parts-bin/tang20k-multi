// The PC Engine with a model of the SDRAM. What the processor reads from the HuCard must be
// what the file has there, and what the video memory gives what was written into it.
`default_nettype none

module tb (
    input  wire        clk, clk_z, rst, reset_btn, flush, px, px_rst,     // clk: 43 MHz, clk_z: 21.5
    output wire        sd_clk, sd_cs_n, sd_mosi,
    input  wire        sd_miso, uart_rx,
    output wire [23:0] rgb,
    output wire        blank, hs, vs, aud_valid,
    output wire [15:0] aud_l, aud_r,
    output wire        running, fault, saving,
    output int         errors,          // the SDRAM's rules broken
    output int         refreshes,
    output int         reads, wrong,
    output int         late
);
    wire [31:0] dq;
    wire [10:0] a;
    wire  [1:0] ba;
    wire  [3:0] dqm;
    wire        cs_n, we_n, ras_n, cas_n, cke;
    assign saving = 1'b0;
    initial late = 0;                   // tiles of the background that hadn't come when the next one was due
    always @(posedge clk_z)
        if (sys.vdc_i.bf_on && sys.vdc_i.tile_take && sys.vdc_i.lead) late <= late + 1;

    machine sys (
        .clk(clk_z), .clk2(clk), .rst(rst), .reset_btn(reset_btn), .px(px), .px_rst(px_rst),
        .sdram_dq(dq), .sdram_a(a), .sdram_ba(ba), .sdram_dqm(dqm), .sdram_cs_n(cs_n), .sdram_we_n(we_n),
        .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_cke(cke),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(1'b0), .rpt_port(1'b0), .rpt(56'd0), .typ(4'd0), .uart_rx(uart_rx),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .running(running), .fault(fault)
    );
    sdram_chip #(.NS(23.28), .LATE(1)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );

    logic  [7:0] rom [0:4194303] /* verilator public_flat_rw */;
    int          rom_size /* verilator public_flat_rw */;
    logic [15:0] vram [0:32767];
    logic        v_got = 0;
    logic [14:0] v_at;
    logic        none;
    always @(posedge clk_z) if (sys.running) begin
        if (sys.ce && sys.cpu_rd && sys.rom) begin
            reads <= reads + 1;
            if (32'(sys.c_a) < rom_size && sys.c_q != rom[sys.c_a]) begin
                if (wrong < 10) $display("card %06x: %02x, not %02x", sys.c_a, sys.c_q, rom[sys.c_a]);
                wrong <= wrong + 1;
            end
        end
        if (sys.p == 1) begin
            v_got <= sys.v_rd && sys.v_ok;
            v_at <= sys.v_a[14:0];
            none <= sys.v_a[15];
            if (sys.v_wr && sys.v_ok && !sys.v_a[15]) vram[sys.v_a[14:0]] <= sys.v_d;
            if (v_got) begin
                reads <= reads + 1;
                if (sys.v_q != (none ? 0 : {vram[v_at | 8], vram[v_at & ~15'd8]})) begin
                    if (wrong < 10) $display("video memory %04x: %08x", v_at, sys.v_q);
                    wrong <= wrong + 1;
                end
            end
        end
    end
endmodule

`default_nettype wire
