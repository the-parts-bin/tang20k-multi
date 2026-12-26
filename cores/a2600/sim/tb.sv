// a2600_sys with a model of the SDRAM, and a look over the machine's shoulder: what
// the CPU reads from the cartridge must be what is in the file.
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
    output int         late             // cycles in which the byte wasn't there
);
    wire [31:0] dq;
    wire [10:0] a;
    wire  [1:0] ba;
    wire  [3:0] dqm;
    wire        cs_n, we_n, ras_n, cas_n, cke, no_type;
    assign saving = 1'b0;

    // clk / 5, as the CLKDIV makes it
    logic       clk_tia = 0;
    logic [2:0] div = 0;
    always_ff @(posedge clk) begin
        div <= div == 3'd4 ? 3'd0 : div + 1'b1;
        clk_tia <= div < 3'd2;
    end

    a2600_sys sys (
        .clk(clk), .clk_tia(clk_tia), .rst(rst), .reset_btn(reset_btn), .px(px), .px_rst(px_rst),
        .sdram_dq(dq), .sdram_a(a), .sdram_ba(ba), .sdram_dqm(dqm), .sdram_cs_n(cs_n), .sdram_we_n(we_n),
        .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_cke(cke),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(1'b0), .rpt_port(1'b0), .rpt(56'd0), .typ(4'd0), .uart_rx(uart_rx),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .running(running), .fault(fault), .no_type(no_type)
    );
    sdram_chip #(.NS(55.5)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );

    logic [7:0] rom [0:4194303] /* verilator public_flat_rw */;
    int         rom_size /* verilator public_flat_rw */;
    wire [15:0] ra = sys.rom_a & sys.mask;
    always @(posedge clk_tia)
        if (running && !sys.reset && sys.machine.ph0_en && sys.machine.ms_A2601.read && sys.machine.cpu_a[12] && int'(ra) < rom_size) begin
            reads <= reads + 1;
            if (!sys.rom_ok)
                late <= late + 1;
            else if (sys.rom_do != rom[ra]) begin
                if (wrong < 10) $display("ROM %04x: %02x at %0t", ra, sys.rom_do, $time);
                wrong <= wrong + 1;
            end
        end
endmodule

`default_nettype wire
