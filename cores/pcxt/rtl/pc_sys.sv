// The whole system but the board's clocks and pins (rtl/top.sv has those;
// sim/ runs this with models of the SDRAM, the flash and the SD card): the
// PC (pcxt.sv), its memory in SDRAM, the ROM loader, the SD card as its
// disk, USB reports to its keyboard and mouse, its picture and sound to
// HDMI, and the link to the computer at the board's serial port.
//
// Reset: rst (power-up, the button) starts the SDRAM's initialisation; the
// ROMs are then loaded from the flash and the SD card is tried; the machine
// leaves reset when both are done.
`include "flash_map.svh"
`default_nettype none

module pc_sys #(
    parameter int CLK_HZ = 25_200_000,
    parameter bit HDMI_AUDIO = 1,
    parameter logic [23:0] FLASH_BASE = `FLASH_PCXT_ROMS
) (
    input  wire         clk,
    input  wire         rst,
    input  wire   [7:0] sw1,

    // SDRAM
    output wire   [3:0] sd_cmd,
    output wire  [10:0] sd_a,
    output wire   [1:0] sd_ba,
    output wire   [3:0] sd_dqm,
    output wire  [31:0] sd_dq_out,
    output wire         sd_dq_oe,
    input  wire  [31:0] sd_dq_in,

    // SPI flash, SD card
    output wire         flash_clk,
    output wire         flash_cs_n,
    output wire         flash_mosi,
    input  wire         flash_miso,
    output wire         sdc_clk,
    output wire         sdc_cs_n,
    output wire         sdc_mosi,
    input  wire         sdc_miso,

    // USB reports (see rtl/pc/hid_input.sv)
    input  wire         rpt_valid,
    input  wire         rpt_port,
    input  wire  [47:0] rpt,
    input  wire   [3:0] typ,

    // HDMI: the three channels' TMDS characters; the picture and the sound
    // before that (for the simulation)
    output wire   [9:0] tmds [2:0],
    output wire         vid_hs,
    output wire         vid_vs,
    output wire         vid_blank,
    output wire  [23:0] vid_rgb,
    output wire         aud_valid,
    output wire  [15:0] aud_l,
    output wire  [15:0] aud_r,

    // The board's USB serial port: the PC's link (and port E9h's bytes)
    input  wire         uart_rx,
    output wire         uart_tx,
    output wire   [2:0] link_rate,

    // Status
    output wire         sdram_ready,
    output wire         rom_done,
    output wire         rom_error,
    output wire         card_ok,
    output wire         disk_busy,
    output wire         machine_rst,
    output wire   [7:0] post_code,
    output wire         dbg_cyc,
    output wire   [2:0] dbg_type,
    output wire  [19:0] dbg_addr,
    output wire   [7:0] dbg_data,
    output wire         e9_valid,
    output wire   [7:0] e9_data,
    output wire         dbg_inst,       // an instruction done
    output wire   [1:0] speed,          // the CPU's (rtl/pc/hid_input.sv)
    input  wire         dump_go         // a pulse: the CPU's state out of the serial link
);
    // ---------------------------------------------------------------------
    // SDRAM: the loader has the general port until it is done

    wire        disp_req, disp_valid, mem_ack, mem_start, mem_grant;
    wire [20:0] disp_a;
    wire [31:0] disp_q, mem_q;
    wire        m_req, m_we, l_req;
    wire [20:0] m_a, l_a;
    wire  [3:0] m_be, l_be;
    wire [31:0] m_wd, l_wd;

    sdram #(.CLK_HZ(CLK_HZ)) ram (
        .clk(clk), .rst(rst), .ready(sdram_ready),
        .disp_req(disp_req), .disp_a(disp_a), .disp_q(disp_q), .disp_valid(disp_valid),
        .req(rom_done ? m_req : l_req), .we(rom_done ? m_we : 1'b1),
        .a(rom_done ? m_a : l_a), .be(rom_done ? m_be : l_be), .wd(rom_done ? m_wd : l_wd),
        .grant(mem_grant), .start(mem_start), .ack(mem_ack), .q(mem_q),
        .sd_cmd(sd_cmd), .sd_a(sd_a), .sd_ba(sd_ba), .sd_dqm(sd_dqm),
        .sd_dq_out(sd_dq_out), .sd_dq_oe(sd_dq_oe), .sd_dq_in(sd_dq_in)
    );

    rom_loader #(.FLASH_BASE(FLASH_BASE), .CLK_HZ(CLK_HZ)) loader (
        .clk(clk), .rst(rst), .start(sdram_ready), .done(rom_done), .error(rom_error),
        .flash_clk(flash_clk), .flash_cs_n(flash_cs_n), .flash_mosi(flash_mosi),
        .flash_miso(flash_miso),
        .req(l_req), .a(l_a), .be(l_be), .wd(l_wd), .ack(mem_ack && !rom_done)
    );

    // ---------------------------------------------------------------------
    // The SD card

    wire [27:0] hd_sectors;
    wire        sd_init_done;
    wire        b_req, b_write, b_done, b_err, b_idle, b_we;
    wire  [3:0] b_count;
    wire [31:0] b_lba;
    wire [11:0] b_addr;
    wire  [7:0] b_wdata, b_rdata;

    sd_card #(.CLK_HZ(CLK_HZ)) card (
        .clk(clk), .rst(rst),
        .sd_clk(sdc_clk), .sd_cs_n(sdc_cs_n), .sd_mosi(sdc_mosi), .sd_miso(sdc_miso),
        .sectors(hd_sectors), .init_done(sd_init_done), .card_ok(card_ok),
        .save_base(32'd0), .m_req(b_req), .m_write(b_write), .m_count(b_count), .m_lba(b_lba),
        .m_done(b_done), .m_err(b_err), .m_idle(b_idle),
        .m_addr(b_addr), .m_we(b_we), .m_wdata(b_wdata), .m_rdata(b_rdata),
        .dbg_st()
    );
    assign disk_busy = b_req;

    // ---------------------------------------------------------------------
    // The machine, out of reset a little after the ROMs are in and the
    // card has been tried

    logic [7:0] rst_cnt;
    logic       mrst;
    always_ff @(posedge clk) begin
        if (rst || !rom_done || !sd_init_done) begin
            rst_cnt <= 0;
            mrst <= 1;
        end else if (rst_cnt != 8'hff)
            rst_cnt <= rst_cnt + 1'b1;
        else
            mrst <= 0;
    end
    assign machine_rst = mrst;

    wire        kbd_valid, kbd_ready, mouse_valid, mouse_ready;
    wire  [7:0] kbd_data, mouse_data;
    wire  [1:0] vid_pol;
    wire        rin_valid, rin_kbd;
    wire [47:0] rin_rpt;

    pcxt #(.CLK_HZ(CLK_HZ)) pc (
        .clk(clk), .rst(mrst), .sw1(sw1),
        .mem_req(m_req), .mem_we(m_we), .mem_a(m_a), .mem_be(m_be), .mem_wd(m_wd),
        .mem_grant(mem_grant), .mem_start(mem_start && rom_done), .mem_ack(mem_ack && rom_done),
        .mem_q(mem_q),
        .disp_req(disp_req), .disp_a(disp_a), .disp_valid(disp_valid), .disp_q(disp_q),
        .kbd_valid(kbd_valid), .kbd_data(kbd_data), .kbd_ready(kbd_ready),
        .mouse_valid(mouse_valid), .mouse_data(mouse_data), .mouse_ready(mouse_ready),
        .e9_valid(e9_valid), .e9_data(e9_data),
        .uart_rx(uart_rx), .uart_tx(uart_tx), .link_rate(link_rate),
        .rin_valid(rin_valid), .rin_kbd(rin_kbd), .rin_rpt(rin_rpt),
        .vid_hs(vid_hs), .vid_vs(vid_vs), .vid_blank(vid_blank), .vid_rgb(vid_rgb),
        .vid_pol(vid_pol),
        .hd_sectors(hd_sectors),
        .m_blk_req(b_req), .m_blk_write(b_write), .m_blk_count(b_count), .m_blk_lba(b_lba),
        .m_blk_done(b_done), .m_blk_err(b_err), .m_blk_idle(b_idle),
        .m_blk_addr(b_addr), .m_blk_we(b_we), .m_blk_wdata(b_wdata), .m_blk_rdata(b_rdata),
        .speaker(), .aud_valid(aud_valid), .aud_l(aud_l), .aud_r(aud_r),
        .post_code(post_code),
        .dbg_cyc(dbg_cyc), .dbg_type(dbg_type), .dbg_addr(dbg_addr), .dbg_data(dbg_data),
        .dbg_inst(dbg_inst), .speed(speed), .dump_go(dump_go)
    );

    hid_input #(.CLK_HZ(CLK_HZ)) hid (
        .clk(clk), .rst(mrst),
        .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
        .ext_valid(rin_valid), .ext_kbd(rin_kbd), .ext_rpt(rin_rpt),
        .kbd_valid(kbd_valid), .kbd_data(kbd_data), .kbd_ready(kbd_ready),
        .mouse_valid(mouse_valid), .mouse_data(mouse_data), .mouse_ready(mouse_ready),
        .speed(speed)
    );

    // (in reset: a blanked picture with no syncs)
    hdmi_out #(.AUDIO(HDMI_AUDIO)) hdmi (
        .clk(clk), .rst(rst),
        .rgb(vid_rgb), .blank(vid_blank || mrst), .hs(vid_hs && !mrst), .vs(vid_vs && !mrst),
        .pol(vid_pol),
        .aud_valid(aud_valid && !mrst), .aud_l(aud_l), .aud_r(aud_r),
        .tmds(tmds)
    );

endmodule

`default_nettype wire
