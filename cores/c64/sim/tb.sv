// machine with a model of the SDRAM. What the CPU reads from RAM must be what was last
// written there, by itself or the starter, and be there in time, as what the VIC-II reads.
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
    output int         late             // reads for which the byte wasn't there
);
    wire [31:0] dq;
    wire [10:0] a;
    wire  [1:0] ba;
    wire  [3:0] dqm;
    wire        cs_n, we_n, ras_n, cas_n, cke;
    assign saving = 1'b0;
    assign fault = 1'b0;

    machine sys (
        .clk(clk), .rst(rst), .reset_btn(reset_btn), .px(px), .px_rst(px_rst),
        .sdram_dq(dq), .sdram_a(a), .sdram_ba(ba), .sdram_dqm(dqm), .sdram_cs_n(cs_n), .sdram_we_n(we_n),
        .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_cke(cke),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(1'b0), .rpt_port(1'b0), .rpt(56'd0), .typ(4'd0), .uart_rx(uart_rx),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .running(running)
    );
    sdram_chip #(.NS(31.7)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );

    logic [7:0] rom [0:4194303] /* verilator public_flat_rw */;
    int         rom_size /* verilator public_flat_rw */;
    logic [7:0] ram [0:65535];
    logic       known [0:65535];
    wire        rd = sys.at == 0 && sys.running && !(sys.cpu_bus && sys.cpu_we) && !sys.sys_rst;
    always @(posedge clk) begin
        // What counts is the last clock of either half
        if (sys.running && sys.in_ram && !sys.sys_rst && ((sys.cyc == 5'd31 && sys.cpu_bus && !sys.cpu_we) || (sys.vic_data && !sys.cpu_bus && sys.aec))) begin
            reads <= reads + 1;
            if (!sys.ram_ok)
                late <= late + 1;
            else if (rd && known[sys.sa] && sys.ram_q != ram[sys.sa]) begin
                if (wrong < 10) $display("RAM %04x: %02x, not %02x at %0t", sys.sa, sys.ram_q, ram[sys.sa], $time);
                wrong <= wrong + 1;
            end
        end
        if (sys.m_wr && sys.at == 0) begin
            ram[sys.a] <= sys.port ? sys.vic_last : sys.d;
            known[sys.a] <= 1;
        end
        if (sys.s_done && sys.s_wr) begin
            ram[sys.s_a[15:0]] <= sys.s_d;
            known[sys.s_a[15:0]] <= 1;
        end
    end
`ifdef TRACE
    logic [3:0] st_r;
    always @(posedge clk) begin
        st_r <= sys.start.st;
        if (sys.start.st != st_r && !(sys.start.st inside {10, 11}))
            $display("%0.1f ms: state %0d, what %0d, from %04x, to %04x, left %0d", $realtime / 63055.87, sys.start.st, sys.start.what, sys.start.from, sys.start.to, sys.start.left);
        if (sys.s_done && (!sys.s_wr || sys.start.st != 11 || sys.s_a < 23'h810))
            $display("  %s %06x %02x", sys.s_wr ? "write" : "read", sys.s_a, sys.s_wr ? sys.s_d : sys.byte_q);
    end
`endif
endmodule

`default_nettype wire
