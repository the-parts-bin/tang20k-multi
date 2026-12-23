// The NES without the board: NESTang's machine (NES, GameLoader, sdram_nes:
// cache/nestang), its game from the SD card, picture and sound for the HDMI
// output, controllers. As nestang_top.sv connects them, less its menu.
`default_nettype none

module nes_sys (
    input  wire         clk,            // 21.6 MHz
    input  wire         fclk,           // three times that, in phase
    input  wire         rst,
    input  wire         reset_btn,      // the console's reset button
    input  wire         px,             // 25.2 MHz
    input  wire         px_rst,

    inout  wire  [31:0] sdram_dq,
    output wire  [10:0] sdram_a,
    output wire   [1:0] sdram_ba,
    output wire   [3:0] sdram_dqm,
    output wire         sdram_cs_n, sdram_we_n, sdram_ras_n, sdram_cas_n, sdram_cke,

    output wire         sd_clk,
    output wire         sd_cs_n,
    output wire         sd_mosi,
    input  wire         sd_miso,

    input  wire         rpt_valid,
    input  wire         rpt_port,
    input  wire  [55:0] rpt,
    input  wire   [3:0] typ,
    input  wire         uart_rx,

    output wire  [23:0] rgb,
    output wire         blank, hs, vs,
    output wire         aud_valid,
    output wire  [15:0] aud,

    output logic        running,
    output logic        fault           // no game: not an NES file, or one that is cut short
);
    // ---------------------------------------------------------------------
    // The game

    wire        loading, rom_valid, eof, ram_busy;
    wire  [7:0] rom_data;
    logic       loading_r, ready;
    logic [3:0] settle;
    wire        ld_write, ld_done, ld_error;
    wire [21:0] ld_addr;
    wire  [7:0] ld_data;
    wire [63:0] ld_flags;
    logic [63:0] flags;
    wire        loader_done = ld_done && loading_r;

    rom_reader reader (
        .clk(clk), .rst(rst || ram_busy),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .loading(loading), .data(rom_data), .valid(rom_valid), .stop(loader_done), .eof(eof)
    );
    GameLoader loader (
        .clk(clk), .reset(rst || (loading && !loading_r)), .downloading(loading),
        .filetype(8'd2), .is_bios(1'b0), .invert_mirroring(1'b0),
        .indata(rom_data), .indata_clk(rom_valid),
        .mem_addr(ld_addr), .mem_data(ld_data), .mem_write(ld_write),
        .bios_download(), .mapper_flags(ld_flags), .busy(), .done(ld_done), .error(ld_error),
        .rom_loaded()
    );

    // To the SDRAM for two clocks: one of them is a clkref
    logic        wr, wr_r;
    logic [21:0] wr_addr;
    logic  [7:0] wr_data;
    logic        clkref = 0, stop_nes = 1;
    wire         halt = !ready || reset_btn;
    always_ff @(posedge clk) begin
        loading_r <= loading;
        wr <= ld_write || wr_r;
        wr_r <= ld_write;
        if (ld_write) begin
            wr_addr <= ld_addr;
            wr_data <= ld_data;
        end
        if (loader_done) begin
            flags <= ld_flags;
            fault <= ld_error;
            settle <= ld_error ? 4'd0 : 4'd15;
        end
        if (settle != 0)
            settle <= settle - 1'b1;    // (the last byte is still being written)
        if (settle == 4'd1)
            ready <= 1;
        if (eof && !ready && settle == 0)
            fault <= 1;

        // The SDRAM's cycles begin with the machine's
        clkref <= !clkref;
        stop_nes <= halt;
        if (stop_nes && !halt)
            clkref <= 1;
        if (rst) begin
            ready <= 0;
            settle <= 0;
            fault <= 0;
            stop_nes <= 1;
        end
    end
    assign running = !stop_nes;

    // ---------------------------------------------------------------------
    // The machine

    wire [15:0] sample;
    wire  [5:0] color;
    wire  [8:0] cycle, scanline;
    wire  [2:0] joy_out;
    wire  [1:0] joy_clk;
    logic [7:0] joy1, joy2;
    logic [1:0] joy_clk_r;
    wire  [7:0] pad1, pad2;
    wire [21:0] cpu_a, ppu_a;
    wire        cpu_rd, cpu_wr, ppu_rd, ppu_wr;
    wire  [7:0] cpu_q, cpu_d, ppu_q, ppu_d;

    NES nes (
        .clk(clk), .reset_nes(stop_nes), .cold_reset(1'b0), .sys_type(2'd0), .nes_div(),
        .mapper_flags(flags), .sample(sample), .color(color),
        .joypad_out(joy_out), .joypad_clock(joy_clk),
        .joypad1_data({4'd0, joy1[0]}), .joypad2_data({4'd0, joy2[0]}),
        .fds_busy(1'b0), .fds_eject(1'b0), .diskside_req(), .diskside(2'd0),
        .audio_channels(5'b11111),
        .cpumem_addr(cpu_a), .cpumem_read(cpu_rd), .cpumem_write(cpu_wr),
        .cpumem_dout(cpu_d), .cpumem_din(cpu_q),
        .ppumem_addr(ppu_a), .ppumem_read(ppu_rd), .ppumem_write(ppu_wr),
        .ppumem_dout(ppu_d), .ppumem_din(ppu_q),
        .bram_addr(), .bram_din(8'd0), .bram_dout(), .bram_write(), .bram_override(),
        .cycle(cycle), .scanline(scanline),
        .int_audio(1'b1), .ext_audio(flags[7:0] == 8'd19 || flags[7:0] == 8'd24 || flags[7:0] == 8'd26),
        .apu_ce(), .gg(1'b0), .gg_code(129'd0), .gg_avail(), .gg_reset(1'b0),
        .emphasis(), .save_written()
    );

    sdram_nes sdram (
        .clk(fclk), .clkref(clkref), .resetn(!rst), .busy(ram_busy),
        .SDRAM_DQ(sdram_dq), .SDRAM_A(sdram_a), .SDRAM_BA(sdram_ba), .SDRAM_nCS(sdram_cs_n),
        .SDRAM_nWE(sdram_we_n), .SDRAM_nRAS(sdram_ras_n), .SDRAM_nCAS(sdram_cas_n),
        .SDRAM_CKE(sdram_cke), .SDRAM_DQM(sdram_dqm),
        .addrA(ppu_a), .weA(ppu_wr), .dinA(ppu_d), .oeA(ppu_rd), .doutA(ppu_q),
        .addrB(ready ? cpu_a : wr_addr), .weB(ready ? cpu_wr : wr),
        .dinB(ready ? cpu_d : wr_data), .oeB(ready && cpu_rd), .doutB(cpu_q),
        .rv_addr(20'd0), .rv_din(16'd0), .rv_ds(2'd0), .rv_dout(), .rv_req(1'b0), .rv_req_ack(),
        .rv_we(1'b0)
    );

    // The controllers' shift registers
    always_ff @(posedge clk) begin
        joy_clk_r <= joy_clk;
        if (joy_out[0]) begin
            joy1 <= pad1;
            joy2 <= pad2;
        end else begin
            if (!joy_clk[0] && joy_clk_r[0])
                joy1 <= {1'b1, joy1[7:1]};
            if (!joy_clk[1] && joy_clk_r[1])
                joy2 <= {1'b1, joy2[7:1]};
        end
    end

    wire        rin_valid;
    wire [47:0] rin_rpt;
    remote_kbd kbd (.clk(clk), .rst(rst), .rx(uart_rx), .valid(rin_valid), .rpt(rin_rpt));
    pads pads (
        .clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .rin_valid(rin_valid), .rin_rpt(rin_rpt), .pad1(pad1), .pad2(pad2)
    );

    // ---------------------------------------------------------------------
    // Picture and sound

    logic [1:0] fault_s;
    always_ff @(posedge px)
        fault_s <= {fault_s[0], fault};
    nes_video video (
        .clk(clk), .color(color), .cycle(cycle), .scanline(scanline),
        .px(px), .px_rst(px_rst), .show(running), .backdrop(fault_s[1] ? 24'h601010 : 24'h000000),
        .rgb(rgb), .blank(blank), .hs(hs), .vs(vs)
    );
    nes_audio audio (
        .clk(clk), .rst(rst || !running), .sample(sample), .px(px), .valid(aud_valid), .out(aud)
    );
endmodule

`default_nettype wire
