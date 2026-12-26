// The Atari with models of the SDRAM and the SPI flash (of the ROM's 256 KB the machine loads
// the first 4, the rest is in the SDRAM already). What the chipset reads from RAM and ROM must
// be what belongs there, in time.
`default_nettype none

module tb (
    input  wire        clk, clk_z, rst, reset_btn, flush, px, px_rst,     // clk: 64 MHz, clk_z: 32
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
    sdram_chip #(.NS(15.58), .LATE(1), .ROWS(1)) chip (
        .clk(clk), .rst(rst), .dq(dq), .a(a), .ba(ba), .dqm(dqm), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .errors(errors), .refreshes(refreshes)
    );
    logic [15:0] tos [0:131071];
    initial begin
        $readmemh("cache/tos.hex", tos);
        for (int i = 2048; i < 131072; i += 2)
            chip.mem[21'h100000 + i / 2] = {tos[i], tos[i + 1]};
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
                fa <= {fc[22:0], f_mosi} - 24'h1c0000;
                fb <= 0;
            end
        end else begin
            fb <= fb + 1'b1;
            if (&fb) fa <= fa + 1'b1;
        end
    always @(negedge f_clk)
        f_miso <= fn == 6'd32 && fc[31:24] == 8'h03 ? tos[fa[17:1]][{!fa[0], ~fb}] : 1'b1;

    logic [15:0] ram [0:2097151];
    logic  [1:0] known [0:2097151];
    logic [20:0] at;
    logic  [3:0] n = 15;
    logic        cs_r, rom_r;
    logic [17:1] rom_at;
    wire         cs = !sys.ras_n && !sys.ram_a[23] && !sys.ram_ref;
    always @(posedge clk_z) begin
        cs_r <= cs;
        rom_r <= !sys.rom_n;
        rom_at <= sys.rom_a[17:1];
        n <= n == 15 ? n : n + 1'b1;
        if (cs && !cs_r) begin
            n <= 1;
            at <= sys.ram_a[21:1];
        end
        if (n == 2 && !sys.ram_we_n) begin
            if (!sys.cash_n) begin ram[at][15:8] <= sys.ram_d[15:8]; known[at][1] <= 1; end
            if (!sys.casl_n) begin ram[at][7:0] <= sys.ram_d[7:0]; known[at][0] <= 1; end
        end
        if (n == 4 && sys.ram_we_n && sys.running) begin
            reads <= reads + 1;
            if ((known[at][1] && sys.ram_q[15:8] != ram[at][15:8]) || (known[at][0] && sys.ram_q[7:0] != ram[at][7:0])) begin
                if (wrong < 10) $display("RAM %06x: %04x, not %04x, clock %0d", {at, 1'b0}, sys.ram_q, ram[at], reads);
                wrong <= wrong + 1;
            end
        end
        // What the CPU took is what was there when the read ended
        if (sys.rom_n && rom_r && sys.running) begin
            reads <= reads + 1;
            if (sys.rom_q != tos[rom_at]) begin
                if (wrong < 10) $display("ROM %05x: %04x, not %04x, clock %0d", {rom_at, 1'b0}, sys.rom_q, tos[rom_at], reads);
                wrong <= wrong + 1;
            end
        end
    end
`ifdef TRACE
    // The keyboard's line and the disk
    int ms32 = 0;
    always @(posedge clk_z) begin
        ms32 <= ms32 + 1;
        if (sys.ikbd.got) $display("%0d ms: to the keyboard %02x", ms32 / 32085, sys.ikbd.rx_b);
        if (sys.ikbd.put) $display("%0d ms: from it %02x", ms32 / 32085, sys.ikbd.put_d);
        if (sys.disk.m_req && sys.disk.m_done) $display("%0d ms: %s %0d", ms32 / 32085, sys.disk.m_write ? "write" : "read", sys.disk.lba);
    end
`endif
endmodule

`default_nettype wire
