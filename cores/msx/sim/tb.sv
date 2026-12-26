// machine with a model of the SDRAM. What the CPU reads from RAM must be what it wrote
// there, from the cartridge what is in the file.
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
    sdram_chip #(.NS(46.5)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );

    logic [7:0] rom [0:4194303] /* verilator public_flat_rw */;
    int         rom_size /* verilator public_flat_rw */;
    logic [7:0] ram [0:65535];
    logic       known [0:65535];
    wire [15:0] ra = sys.a;
    wire        rd = sys.mem_rd && sys.ram_on;
    logic       rd_r, f_r, ok_r, wr_r;
    logic [7:0] q_r;
    logic [15:0] ra_r;
    logic [23:0] fa_r;
    task automatic got(input logic good, input logic [7:0] want, input int at, input string what);
        reads <= reads + 1;
        if (!ok_r)
            late <= late + 1;
        else if (good && q_r != want) begin
            if (wrong < 10) $display("%s %06x: %02x, not %02x at %0t", what, at, q_r, want, $time);
            wrong <= wrong + 1;
        end
    endtask
    // The last clock of a read counts
    always @(posedge clk) begin
        rd_r <= rd;
        f_r <= (sys.mem_rd && sys.cart_on);
        ok_r <= sys.ram_ok;
        q_r <= sys.ram_q;
        ra_r <= ra;
        fa_r <= {2'b00, sys.c_at};
        wr_r <= sys.mem_wr;
        if (rd_r && !rd)
            got(known[ra_r], ram[ra_r], int'(ra_r), "RAM");
        if (f_r && !(sys.mem_rd && sys.cart_on) && int'(fa_r) < rom_size)
            got(1'b1, rom[fa_r[21:0]], int'(fa_r), "file");
        if (sys.mem_wr && !wr_r && sys.ram_on) begin
            ram[ra] <= sys.d;
            known[ra] <= 1;
        end
    end
endmodule

`default_nettype wire
