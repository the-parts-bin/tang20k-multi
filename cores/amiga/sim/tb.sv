// The Amiga with models of the SDRAM and the SPI flash (of the ROM's 1 MB the machine loads the
// first 4 KB, the rest is in the SDRAM already). What the chipset reads from RAM and ROM must be
// what belongs there, in time.
`default_nettype none

module tb (
    input  wire        clk, clk_z, rst, reset_btn, flush, px, px_rst,     // clk: 57 MHz, clk_z: 28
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
    wire        f_clk, f_cs_n, f_mosi;
    logic       f_miso;
    assign saving = 1'b0;
    assign fault = 1'b0;
    assign late = 0;

    machine #(.ROM_WORDS(2048)) sys (
        .clk(clk_z), .clk2(clk), .rst(rst), .reset_btn(reset_btn), .px(px), .px_rst(px_rst),
        .sdram_dq(dq), .sdram_a(a), .sdram_ba(ba), .sdram_dqm(dqm), .sdram_cs_n(cs_n), .sdram_we_n(we_n),
        .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_cke(cke),
        .flash_clk(f_clk), .flash_cs_n(f_cs_n), .flash_mosi(f_mosi), .flash_miso(f_miso),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .rpt_valid(1'b0), .rpt_port(1'b0), .rpt(56'd0), .typ(4'd0), .uart_rx(uart_rx),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .running(running)
    );
    sdram_chip #(.NS(17.62), .LATE(1), .ROWS(1)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );
    logic [15:0] kick [0:524287];
    initial begin
        $readmemh("cache/kick.hex", kick);
        for (int i = 2048; i < 524288; i += 2)
            chip.mem[21'h1e0000 ^ {3'd0, i[18], 17'd0} | i[17:1]] = {kick[i], kick[i + 1]};
    end

    // The flash: READ only
    logic  [5:0] fn;
    logic [31:0] fc;
    logic [23:0] fa;
    logic  [2:0] fb;
    always @(posedge f_clk or posedge f_cs_n)
        if (f_cs_n)
            fn <= 0;
        else if (fn != 6'd32) begin
            fc <= {fc[30:0], f_mosi};
            fn <= fn + 1'b1;
            if (fn == 6'd31) begin
                fa <= {fc[22:0], f_mosi} - 24'h200000;
                fb <= 0;
            end
        end else begin
            fb <= fb + 1'b1;
            if (&fb) fa <= fa + 1'b1;
        end
    always @(negedge f_clk)
        f_miso <= fn == 6'd32 && fc[31:24] == 8'h03 ? kick[fa[19:1]][{!fa[0], ~fb}] : 1'b1;

    // What the chipset reads, at the edge it takes it
    logic [15:0] ram [0:4194303];
    logic  [1:0] known [0:4194303];
    initial for (int i = 0; i < 524288; i++) begin
        ram[22'h3c0000 ^ {3'd0, i[18], 18'd0} | i[17:0]] = kick[i];
        known[22'h3c0000 ^ {3'd0, i[18], 18'd0} | i[17:0]] = 2'b11;
    end
    wire  [22:1] at = sys.ram_a[22:1];
    always @(posedge clk_z)
        if (sys.clk7_en && !sys.refresh && sys.running) begin
            if (!sys.oe_n) begin
                reads <= reads + 1;
                if ((known[at][1] && sys.ram_q[15:8] != ram[at][15:8]) || (known[at][0] && sys.ram_q[7:0] != ram[at][7:0])) begin
                    if (wrong < 10) $display("%06x: %04x, not %04x, read %0d", {at, 1'b0}, sys.ram_q, ram[at], reads);
                    wrong <= wrong + 1;
                end
            end
            if (!sys.we_n) begin
                if (!sys.bhe_n) begin ram[at][15:8] <= sys.ram_d[15:8]; known[at][1] <= 1; end
                if (!sys.ble_n) begin ram[at][7:0] <= sys.ram_d[7:0]; known[at][0] <= 1; end
            end
        end
`ifdef TRACE
    int ms28 = 0, ide_n = 0;
    logic lev, as_r, io_wr;
    logic [23:0] io_a;
    logic [15:0] io_d;
    always @(posedge clk_z) begin
        ms28 <= ms28 + 1;
        lev <= sys.k_level;
        if (sys.k_level != lev) $display("%0d ms: key %02x", ms28 / 28375, sys.k_code);
        if (sys.disk.m_req && sys.disk.m_done) $display("%0d ms: %s %0d", ms28 / 28375, sys.disk.m_write ? "write" : "read", sys.disk.lba);
        // The IDE port, as a cycle ends
        as_r <= sys.ami.chip_as;
        if (!sys.ami.chip_as) {io_wr, io_a, io_d} <= {!sys.ami.chip_rw, sys.ami.chip_addr, 1'b0, sys.ami.chip_rw ? sys.ami.chip_dout : sys.ami.chip_din};
        if (sys.ami.chip_as && !as_r && io_a[23:14] == 10'b1101_1010_00 && ide_n < 3000) begin
            ide_n <= ide_n + 1;
            $display("%0d ms: %s %06x %04x", ms28 / 28375, io_wr ? "to" : "from", io_a, io_d);
        end
        if (sys.disk.mounted != 0) $display("%0d ms: mounted %b, %0d bytes", ms28 / 28375, sys.disk.mounted, sys.disk.size);
    end
`endif
endmodule

`default_nettype wire
