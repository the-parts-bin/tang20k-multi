// blit.sv on the real SDRAM controller, for tb_blit.cpp: clk is every other sys_clk
module tb_blit (
    input  wire        sys_clk, clk, rst,
    input  wire        we,
    input  wire  [2:0] sel,
    input  wire [31:0] wdata,
    output wire        full, busy,
    input  wire        dma_start,       // the picture's share
    output wire        init_done,
    output wire  [3:0] cmd,
    output wire  [3:0] dqm,
    output wire [10:0] addr,
    output wire  [1:0] ba,
    output wire [31:0] dq_out,
    output wire        dq_oe,
    input  wire [31:0] dq_q0
);
    wire        req, wr, ack, x_eng, vr_write;
    wire [16:0] ea;
    wire [63:0] rd, vd;
    wire  [7:0] mask;
    wire  [9:0] va;
    blit dut (.clk, .rst, .we, .sel, .wdata, .full, .busy, .used(), .sys_clk,
              .eng_req_toggle(req), .eng_write(wr), .eng_addr(ea), .eng_ack_toggle(ack), .eng_rdata(rd),
              .eng_rmask(mask), .vr_write, .x_eng, .vr_addr(va), .vr_write_data(vd));
    sdram_ctrl #(.LINE_SYNC(1), .CL(3'd3), .T_RCD(3), .T_RP(3), .T_WR(2), .T_RFC(8), .INIT_WAIT(20), .REF_INT(700)) ctrl (
        .system_clk(sys_clk), .rst_n(!rst), .rd_extra(2'd1), .rd_fall(1'b0), .align_off(1'b0), .align_sel(1'b0),
        .reinit(1'b0), .init_done, .dma_start, .dma_psram_block(16'd0), .dma_hr_block(5'd0), .dma_count(5'd5),
        .dma_busy(), .line_req_toggle(1'b0), .line_write(1'b0), .line_addr(18'd0), .line_ack_toggle(), .burst_line(),
        .eng_req_toggle(req), .eng_write(wr), .eng_addr(ea), .eng_rdata(rd), .eng_rmask(mask), .eng_ack_toggle(ack),
        .x_eng, .vr_read(), .vr_write, .vr_addr(va), .vr_read_data(64'd0), .vr_write_data(vd),
        .O_sdram_cke(), .O_sdram_cs_n(cmd[3]), .O_sdram_ras_n(cmd[2]), .O_sdram_cas_n(cmd[1]), .O_sdram_wen_n(cmd[0]),
        .O_sdram_dqm(dqm), .O_sdram_addr(addr), .O_sdram_ba(ba), .dq_out, .dq_oe, .dq_q0, .dq_q1(32'hbad0bad0));
endmodule
