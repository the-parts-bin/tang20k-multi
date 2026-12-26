// The machine with a model of the SDRAM. What the CPU reads from the expansion port must be what was
// last written there, by itself, the starter or insert.sv, and be there in time.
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
    sdram_chip #(.NS(32.2)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );

    logic [7:0] rom [0:4194303] /* verilator public_flat_rw */;
    int         rom_size /* verilator public_flat_rw */;
    logic [7:0] ram [0:65535];
    logic       known [0:65535];
    always @(posedge clk) begin
        if (sys.en_cpu && sys.rw && sys.m_en && !sys.sys_rst) begin
            reads <= reads + 1;
            if (!sys.ram_ok)
                late <= late + 1;
            else if (known[sys.a] && sys.port_q != ram[sys.a]) begin
                if (wrong < 10) $display("RAM %04x: %02x, not %02x at %0t", sys.a, sys.port_q, ram[sys.a], $time);
                wrong <= wrong + 1;
            end
        end
        if (sys.m_wr) begin
            ram[sys.a] <= sys.d;
            known[sys.a] <= 1;
        end
        if (sys.b_done && sys.b_wr && sys.b_a < 23'h10000) begin
            ram[sys.b_a[15:0]] <= sys.running ? sys.s_d : sys.i_d;
            known[sys.b_a[15:0]] <= 1;
        end
    end
endmodule

`default_nettype wire
