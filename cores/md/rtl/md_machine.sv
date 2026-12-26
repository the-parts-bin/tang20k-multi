// The Mega Drive: 68000, Z80, VDP, YM2612, PSG and controllers around the two buses.
// Gen Thang's system.sv (see scripts/fetch.manifest) without what this core has no use
// for: save states, pausing, faster CPUs, filters, the SVP and the ports for them. The bus
// timing is that file's, line by line: its docs/known-issues.md says what that
// is worth. What has its license, from there:
//
// Copyright (c) 2010 Gregory Estrade (greg@torlus.com)
// Copyright (c) 2018 Sorgelig
//
// All rights reserved
//
// Redistribution and use in source and synthezised forms, with or without
// modification, are permitted provided that the following conditions are met:
//
// Redistributions of source code must retain the above copyright notice,
// this list of conditions and the following disclaimer.
//
// Redistributions in synthesized form must reproduce the above copyright
// notice, this list of conditions and the following disclaimer in the
// documentation and/or other materials provided with the distribution.
//
// Neither the name of the author nor the names of other contributors may
// be used to endorse or promote products derived from this software without
// specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE
// LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.
//
// Please report bugs to the author, but before you do so, please
// make sure that this is not a derivative work and that
// you have the latest version of this file.
//
//
// Changes for Tang boards by nand2mario, 10/2024, then by the authors of Gen Thang
// (GPL-3.0): a clock of its own for the Z80, half as fast; VRAM, work RAM and the
// cartridge's RAM in the SDRAM; two pads.

module md_machine
(
	input         RESET_N,
	input         SOFT_RESET,		// the button
	input         MCLK,			// 54 MHz (53.69 in the console)
	input         CLK_Z80,		// half of that, from the same PLL

	output signed [15:0] AUDIO_L,
	output signed [15:0] AUDIO_R,

	input         EXPORT,			// not a Japanese console
	input  [24:1] ROMSZ,			// words
	input         SRAM_REG,		// the cartridge (or the locked-on one) declares backup RAM: $A130F1 maps it over ROM
	// what some cartridges need (md_header.sv)
	input         FMBUSY_QUIRK,
	input         NORAM_QUIRK,
	input         SRAM_QUIRK,
	input         EEPROM_QUIRK,
	input         SCHAN_QUIRK,
	input         FAST_FIFO,

	output  [3:0] RED,
	output  [3:0] GREEN,
	output  [3:0] BLUE,
	output        HBL,
	output        VBL,
	output        CE_PIX,
	output        FIELD,
	output  [1:0] RESOLUTION,

	input         J3BUT,			// controllers with three buttons
	input  [11:0] JOY_1,		// {Z,Y,X,Mode,Start,C,B,A,Up,Down,Left,Right}, active high
	input  [11:0] JOY_2,

	// The memories, toggle req/ack handshakes (md_sdram.sv)
	output reg [24:1] MEM_ADDR,
	input  [15:0] MEM_DATA,
	output [15:0] MEM_WDATA,
	output reg    MEM_WE,
	output  [1:0] MEM_BE,
	output reg    MEM_REQ,
	input         MEM_ACK,

	output        VRAM_REQ,
	input         VRAM_ACK,
	output        VRAM_WE,
	output        VRAM_U_N,
	output        VRAM_L_N,
	output [15:1] VRAM_A,
	output [15:0] VRAM_D,
	input  [15:0] VRAM_Q,
	output        VRAM32_REQ,
	input         VRAM32_ACK,
	output [15:1] VRAM32_A,
	input  [31:0] VRAM32_Q
);

wire [23:1] M68K_A;
wire [15:0] M68K_DO;
wire        M68K_AS_N;
wire        M68K_UDS_N;
wire        M68K_LDS_N;
wire        M68K_RNW;
wire  [2:0] M68K_FC;
wire        M68K_BG_N;

wire        M68K_EXINT;
wire        M68K_HINT;
wire        M68K_VINT;
wire        Z80_VINT;

reg         M68K_MBUS_DTACK_N;
reg         Z80_MBUS_DTACK_N;
reg         VDP_MBUS_DTACK_N;

reg  [15:0] M68K_MBUS_D;
reg   [7:0] Z80_MBUS_D;
reg  [15:0] VDP_MBUS_D;

reg  [23:1] MBUS_A;
reg  [15:0] MBUS_DO;
reg         MBUS_RNW;
reg         MBUS_UDS_N;
reg         MBUS_LDS_N;

reg  [15:0] NO_DATA;

reg   [4:0] BANK_REG[0:7];
reg         BANK_ROM;
reg         BANK_SRAM;

reg         VDP_SEL;
wire [15:0] VDP_DO;
wire        VDP_DTACK_N;
wire [23:1] VBUS_A;
wire        VBUS_SEL;
wire        VBUS_BR_N;
wire        VBUS_BGACK_N;

reg         IO_SEL;
wire  [7:0] IO_DO;
wire        IO_DTACK_N;

reg         Z80_RESET_N;
reg         Z80_BUSRQ_N = 1;
wire        Z80_BUSAK_N;
wire        Z80_MREQ_N;
wire        Z80_RD_N;
wire        Z80_WR_N;
wire [15:0] Z80_A;
wire  [7:0] Z80_DO;
wire        Z80_IO = ~Z80_MREQ_N & (~Z80_RD_N | ~Z80_WR_N);
wire        Z80_ZBUS;
reg         Z80_BR_N;
reg         Z80_BGACK_N;

reg         ZBUS_SEL;
reg  [14:0] ZBUS_A;
reg         ZBUS_WE;
reg   [7:0] ZBUS_DO;
reg   [7:0] MBUS_ZBUS_D;
reg   [7:0] Z80_ZBUS_D;
reg         MBUS_ZBUS_DTACK_N;
reg         Z80_ZBUS_DTACK_N;
reg  [23:15] BAR;

wire  [7:0] FM_DO;
reg         CTRL_SEL;
wire [15:0] CTRL_DO;

reg         soft_reset = 1'b0;
always @(posedge MCLK) soft_reset <= RESET_N & SOFT_RESET;
wire        hard_reset = ~RESET_N;
wire        reset = hard_reset | soft_reset;

//--------------------------------------------------------------
// CLOCK ENABLERS
//--------------------------------------------------------------
reg  M68K_CLKENp, M68K_CLKENn;
reg  Z80_CLKENp, Z80_CLKENn, PSG_CLKEN;
reg  FM_CLKEN;
reg clk_z80_cycle;			// 0: CLK_Z80 is high (first half), 1: low (second half)
always @(posedge MCLK) if (CLK_Z80) clk_z80_cycle <= 1;

always @(posedge MCLK) begin
	reg [3:0] FCLKCNT;
	reg [3:0] VCLKCNT;
	reg [3:0] ZCLKCNT;
	reg [3:0] PCLKCNT;

	if(~RESET_N) begin
		VCLKCNT <= 0;
		PCLKCNT <= 0;
		FCLKCNT <= 0;
		Z80_CLKENp <= 1;
		Z80_CLKENn <= 1;
		PSG_CLKEN <= 1;
		M68K_CLKENp <= 1;
		M68K_CLKENn <= 1;
	end
	else begin
		Z80_CLKENn <= 0;				
		ZCLKCNT <= ZCLKCNT + 1'b1;
		if (ZCLKCNT == 14)
			ZCLKCNT <= 0;
		if (clk_z80_cycle) 				// make sure Z80_CLKENn is 2 MCLK wide and aligned with CLK_Z80
			if (ZCLKCNT == 13 | ZCLKCNT == 14) 
				Z80_CLKENn <= 1;
			else
				Z80_CLKENn <= 0;
		
		Z80_CLKENp <= 0;
		if (ZCLKCNT == 7) begin
			Z80_CLKENp <= 1;
		end

		PSG_CLKEN <= 0;
		PCLKCNT <= PCLKCNT + 1'b1;
		if (PCLKCNT == 14) begin
			PCLKCNT <= 0;
			PSG_CLKEN <= 1;
		end

		M68K_CLKENp <= 0;
		VCLKCNT <= VCLKCNT + 1'b1;
		if (VCLKCNT == 6) begin
			VCLKCNT <= 0;
			M68K_CLKENp <= 1;
		end

		M68K_CLKENn <= 0;
		if (VCLKCNT == 3) begin
			M68K_CLKENn <= 1;
		end

		FM_CLKEN <= 0;
		FCLKCNT <= FCLKCNT + 1'b1;
		if (FCLKCNT == 6) begin
			FCLKCNT <= 0;
			FM_CLKEN <= 1;
		end
	end
end


//--------------------------------------------------------------
// CPU 68000
//--------------------------------------------------------------
reg   [2:0] M68K_IPL_N;
always @(posedge MCLK) begin
	reg       old_as;
	reg [1:0] scnt;
	
	if(reset) M68K_IPL_N <= 3'b111;
	else if (M68K_CLKENp) begin
		old_as <= M68K_AS_N;
		scnt <= scnt + 1'd1;
		if(~M68K_AS_N) scnt <= 0;
		if((~old_as & M68K_AS_N) || &scnt) begin
			if (M68K_VINT) M68K_IPL_N <= 3'b001;
			else if (M68K_HINT) M68K_IPL_N <= 3'b011;
			else if (M68K_EXINT) M68K_IPL_N <= 3'b101;
			else M68K_IPL_N <= 3'b111;
		end
	end
end

wire M68K_INTACK = &M68K_FC;

fx68k M68K
(
	.clk(MCLK),
	.extReset(reset),
	.pwrUp(hard_reset),
	.enPhi1(M68K_CLKENp),
	.enPhi2(M68K_CLKENn),

	.eRWn(M68K_RNW),
	.ASn(M68K_AS_N),
	.UDSn(M68K_UDS_N),
	.LDSn(M68K_LDS_N),

	.FC0(M68K_FC[0]),
	.FC1(M68K_FC[1]),
	.FC2(M68K_FC[2]),

	.BGn(M68K_BG_N),
	.BRn(VBUS_BR_N & Z80_BR_N),
	.BGACKn(VBUS_BGACK_N & Z80_BGACK_N),
	.HALTn(1'b1),

	.DTACKn(M68K_MBUS_DTACK_N),
	.VPAn(~M68K_INTACK),
	.BERRn(1'b1),
	.IPL0n(M68K_IPL_N[0]),
	.IPL1n(M68K_IPL_N[1]),
	.IPL2n(M68K_IPL_N[2]),
	.iEdb(M68K_MBUS_D),
	.oEdb(M68K_DO),
	.eab(M68K_A)
);

//--------------------------------------------------------------
// VDP + PSG
//--------------------------------------------------------------
vdp #(.ADAPTIVE_BLEND(0)) vdp
(
	.RST_N(~hard_reset),
	.CLK(MCLK),
	.CE(1'b1),

	.SEL(VDP_SEL),
	.A({MBUS_A[4:1], 1'b0}),
	.RNW(MBUS_RNW),
	.DI(MBUS_DO),
	.DO(VDP_DO),
	.DTACK_N(VDP_DTACK_N),

	.vram_req(VRAM_REQ),
	.vram_ack(VRAM_ACK),
	.vram_we(VRAM_WE),
	.vram_u_n(VRAM_U_N),
	.vram_l_n(VRAM_L_N),
	.vram_a(VRAM_A),
	.vram_d(VRAM_D),
	.vram_q(VRAM_Q),

	.vram32_req(VRAM32_REQ),
	.vram32_ack(VRAM32_ACK),
	.vram32_a(VRAM32_A),
	.vram32_q(VRAM32_Q),
	
	.EXINT(M68K_EXINT),
	.HL(1'b1),
	
	.HINT(M68K_HINT),
	.VINT_TG68(M68K_VINT),
	.INTACK(M68K_INTACK),

	.VINT_T80(Z80_VINT),

	.VBUS_ADDR(VBUS_A),
	.VBUS_DATA(VDP_MBUS_D),
	.VBUS_SEL(VBUS_SEL),
	.VBUS_DTACK_N(VDP_MBUS_DTACK_N),

	.BG_N(M68K_BG_N),
	.BR_N(VBUS_BR_N),
	.BGACK_N(VBUS_BGACK_N),

	.VRAM_SPEED(~FAST_FIFO),
	.VSCROLL_BUG(1'b1),		// as the hardware
	.BORDER_EN(1'b0),
	.CRAM_DOTS(1'b0),
	.SVP_QUIRK(1'b0),
	.OBJ_LIMIT_HIGH_EN(1'b0),

	.FIELD_OUT(FIELD),
	.INTERLACE(),
	.RESOLUTION(RESOLUTION),

	.PAL(1'b0),
	.R(RED),
	.G(GREEN),
	.B(BLUE),
	.HS(),
	.VS(),
	.CE_PIX(CE_PIX),
	.HBL(HBL),
	.VBL(VBL),

	.TRANSP_DETECT(),
	.DEPTH(),
	
	.BGA_EN(1'b1),
	.BGB_EN(1'b1),
	.SPR_EN(1'b1),
	.dbg_in(8'd0),
	.dbg_out()
);

// PSG 0x10-0x17 in VDP space
wire signed [10:0] PSG_SND;
jt89 psg
(
	.rst(reset),
	.clk(MCLK),
	.clk_en(PSG_CLKEN),

	.wr_n(MBUS_RNW | ~VDP_SEL | ~MBUS_A[4] | MBUS_A[3]),
	.din(MBUS_DO[15:8]),

	.sound(PSG_SND)
);

//--------------------------------------------------------------
// Gamepads
//--------------------------------------------------------------
gen_io_minimal io
(
	.RESET(hard_reset),
	.CLK(MCLK),
	.CE(M68K_CLKENp),
	.J3BUT(J3BUT),
	.PAD_SIX_BUTTON(2'b11),
	.PAD_PRESENT(2'b11),
	.P1_UP(~JOY_1[3]),
	.P1_DOWN(~JOY_1[2]),
	.P1_LEFT(~JOY_1[1]),
	.P1_RIGHT(~JOY_1[0]),
	.P1_A(~JOY_1[4]),
	.P1_B(~JOY_1[5]),
	.P1_C(~JOY_1[6]),
	.P1_START(~JOY_1[7]),
	.P1_MODE(~JOY_1[8]),
	.P1_X(~JOY_1[9]),
	.P1_Y(~JOY_1[10]),
	.P1_Z(~JOY_1[11]),
	.P2_UP(~JOY_2[3]),
	.P2_DOWN(~JOY_2[2]),
	.P2_LEFT(~JOY_2[1]),
	.P2_RIGHT(~JOY_2[0]),
	.P2_A(~JOY_2[4]),
	.P2_B(~JOY_2[5]),
	.P2_C(~JOY_2[6]),
	.P2_START(~JOY_2[7]),
	.P2_MODE(~JOY_2[8]),
	.P2_X(~JOY_2[9]),
	.P2_Y(~JOY_2[10]),
	.P2_Z(~JOY_2[11]),
	.PAL(1'b0),
	.EXPORT(EXPORT),
	.SEL(IO_SEL),
	.A(MBUS_A[4:1]),
	.RNW(MBUS_RNW),
	.DI(MBUS_DO[7:0]),
	.DO(IO_DO),
	.DTACK_N(IO_DTACK_N)
);

//-----------------------------------------------------------------------
// MBUS Handling
//-----------------------------------------------------------------------
assign MEM_BE = ~{MBUS_UDS_N, MBUS_LDS_N};
assign MEM_WDATA = MBUS_DO;

reg  [3:0] mstate;
reg  [1:0] msrc;

localparam	MSRC_NONE = 0,
			MSRC_M68K = 1,
			MSRC_Z80  = 2,
			MSRC_VDP  = 3;

localparam 	MBUS_IDLE         = 0,
			MBUS_SELECT       = 1,
			MBUS_RAM_READ     = 2,
			MBUS_ROM_READ     = 3,
			MBUS_ROM_WRITE    = 4,
			MBUS_VDP_READ     = 5,
			MBUS_IO_READ      = 6,
			MBUS_SRAM_READ    = 8,
			MBUS_ZBUS_PRE     = 9,
			MBUS_ZBUS_WS 	   = 10,
			MBUS_ZBUS_READ    = 11,
			MBUS_FINISH       = 14,
			MBUS_Z80_PREREAD  = 15,
			MBUS_WAIT_FOR_S4  = 13;

				
always @(posedge MCLK) begin
	reg [15:0] data;
	reg [6:0] refresh_timer;
	reg rfs_pend;
	reg rfs_wait;
	reg vbus_bgack_r;
	reg [1:0] cycle_cnt;
	reg wr_posted;

	if (reset) begin
		M68K_MBUS_DTACK_N <= 1;
		Z80_MBUS_DTACK_N  <= 1;
		VDP_MBUS_DTACK_N  <= 1;
		wr_posted <= 0;
		refresh_timer <= 7'h7F;
		rfs_pend <= 0;
		rfs_wait <= 0;
		VDP_SEL <= 0;
		IO_SEL <= 0;
		ZBUS_SEL <= 0;
		BANK_ROM <= 0;
		BANK_SRAM <= 0;
		mstate <= MBUS_IDLE;
		MBUS_RNW <= 1;
		NO_DATA <= 'h4E71;
		BANK_REG <= '{0,1,2,3,4,5,6,7};
	end
	else begin
		if (M68K_CLKENp) begin
			if (cycle_cnt) cycle_cnt <= cycle_cnt - 1'd1;
		end

		if (M68K_AS_N) M68K_MBUS_DTACK_N <= 1;
		if (~Z80_IO)   Z80_MBUS_DTACK_N  <= 1;
		if (~VBUS_SEL) VDP_MBUS_DTACK_N  <= 1;

		case(mstate)
		MBUS_IDLE:
			begin
				CTRL_SEL <= 0;
				MBUS_RNW <= 1;
				MBUS_UDS_N <= 1;
				MBUS_LDS_N <= 1;
				
				if (!M68K_AS_N && M68K_MBUS_DTACK_N && !rfs_pend) begin		// refresh holds the 68K
					msrc <= MSRC_M68K;
					MBUS_A <= M68K_A[23:1];
					data <= NO_DATA;
					MBUS_DO <= M68K_DO;
					MBUS_RNW <= M68K_RNW;
					mstate <= M68K_RNW ? MBUS_SELECT : MBUS_WAIT_FOR_S4;
					// plain ROM / work RAM reads go to memory without the SELECT cycle
					if (M68K_RNW && &M68K_A[23:21]) begin
						MEM_REQ <= ~MEM_ACK;
						MEM_ADDR <= {9'b0_1000_0000, M68K_A[15:1]};
						MEM_WE <= 0;
						MBUS_UDS_N <= M68K_UDS_N;
						MBUS_LDS_N <= M68K_LDS_N;
						mstate <= MBUS_RAM_READ;
					end
					else if (M68K_RNW && M68K_A[23:20] < 'hA && M68K_A < ROMSZ && !(BANK_SRAM && M68K_A[23:21] == 1) &&
					         !EEPROM_QUIRK && !SRAM_QUIRK) begin
						MEM_REQ <= ~MEM_ACK;
						MEM_ADDR <= BANK_ROM ? {BANK_REG[M68K_A[21:19]], M68K_A[18:1]} : M68K_A;
						MEM_WE <= 0;
						mstate <= MBUS_ROM_READ;
					end
				end
				else if (VBUS_SEL && VDP_MBUS_DTACK_N) begin
					msrc <= MSRC_VDP;
					MBUS_A <= VBUS_A;
					data <= NO_DATA;
					MBUS_DO <= 0;
					mstate <=  MBUS_SELECT;
				end
				else if (Z80_IO && !Z80_ZBUS && Z80_MBUS_DTACK_N && !Z80_BGACK_N && Z80_BR_N) begin
					msrc <= MSRC_Z80;
					MBUS_A <= Z80_A[15] ? {BAR[23:15],Z80_A[14:1]} : {16'hC000, Z80_A[7:1]};
					data <= 16'hFFFF;
					MBUS_DO <= {Z80_DO,Z80_DO};
					MBUS_RNW <= Z80_WR_N;
					mstate <= MBUS_Z80_PREREAD;
					cycle_cnt <= 2'd1;
				end
			end
		
		MBUS_WAIT_FOR_S4:			// nand2mario: datasheet 5.8, "STATE 4: Entering the high clock
									// period of S4, UDS, LDS, and/or DS is asserted(during a write 
									// cycle) on the rising edge of the clock."
									// --> UDS/LDS is delayed one full clock cycle for writes
									//     So we wait a cycle here.
			if (M68K_CLKENp)
				mstate <= MBUS_SELECT;

		MBUS_Z80_PREREAD:
			begin
				if (cycle_cnt) begin
					mstate <= MBUS_SELECT;
					cycle_cnt <= 2'd1;
				end
			end

		MBUS_SELECT:
			begin
				//NO DEVICE (usually lockup on real HW)
				mstate <= MBUS_FINISH;

				if (MBUS_A[23:20]<'hA || (msrc == MSRC_Z80 && MBUS_A[23:20]<'hE && ROMSZ[24:20]>='hA)) begin
					//ROM: 000000-9FFFFF (A00000-DFFFFF)
					if (BANK_SRAM && MBUS_A[23:21] == 1) begin
						// 200000-3FFFFF SRAM overrides ROM when bank is selected
						MEM_REQ <= ~MEM_ACK;
						MEM_ADDR <= {8'b0_1000_001, MBUS_A[16:1]};
						MEM_WE <= ~MBUS_RNW;
						MBUS_UDS_N <= M68K_UDS_N;
						MBUS_LDS_N <= M68K_LDS_N;
						mstate <= MBUS_SRAM_READ;
					end
					else if (EEPROM_QUIRK && {MBUS_A,1'b0} == 'h200000) begin
						data <= 0;
						mstate <= MBUS_FINISH;
					end
					else if (SRAM_QUIRK && {MBUS_A,1'b0} == 'h200000) begin
						MEM_REQ <= ~MEM_ACK;
						MEM_ADDR <= {8'b0_1000_001, MBUS_A[16:1]};
						MEM_WE <= ~MBUS_RNW;
						MBUS_UDS_N <= M68K_UDS_N;
						MBUS_LDS_N <= M68K_LDS_N;
						mstate <= MBUS_SRAM_READ;
					end
					else if (SCHAN_QUIRK && ~MBUS_RNW && (MBUS_A < 'h400000)) begin
						mstate <= MBUS_ROM_WRITE;
					end
					else if (MBUS_A < ROMSZ) begin
						MEM_WE <= 0;
						MEM_REQ <= ~MEM_ACK;
						MEM_ADDR <= BANK_ROM ? {BANK_REG[MBUS_A[21:19]], MBUS_A[18:1]} : MBUS_A;
						mstate <= MBUS_ROM_READ;
					end
					else if(MBUS_A[23:21] == 1 && ~&MBUS_A[20:19] && ~NORAM_QUIRK) begin
						// 200000-37FFFF
						MEM_REQ <= ~MEM_ACK;
						MEM_ADDR <= {8'b0_1000_001, MBUS_A[16:1]};
						MEM_WE <= ~MBUS_RNW;
						MBUS_UDS_N <= M68K_UDS_N;
						MBUS_LDS_N <= M68K_LDS_N;
						mstate <= MBUS_SRAM_READ;
					end
					else begin
						data <= 0;
						mstate <= MBUS_FINISH;
					end
				end

				//ZBUS: A00000-A07FFF (A08000-A0FFFF)
				else if(MBUS_A[23:16] == 'hA0) mstate <= !Z80_BUSRQ_N ? MBUS_ZBUS_PRE : MBUS_FINISH;

				//I/O: A10000-A1001F (+mirrors)
				else if(MBUS_A[23:5] == {16'hA100, 3'b000}) begin
					IO_SEL <= 1;
					mstate <= MBUS_IO_READ;
				end

				//CTL: A11100, A11200
				else if(MBUS_A[23:12] == 12'hA11 && !MBUS_A[7:1]) begin
					CTRL_SEL <= 1;
					data <= CTRL_DO;
					mstate <= MBUS_FINISH;
				end

				// BANK Register A13XXX
				else if (MBUS_A[23:8] == 'hA130) begin
					if (~MBUS_RNW) begin
						if (ROMSZ > 'h200000) begin // SSF2/Pier Solar ROM banking
							if (MBUS_A[3:1]) begin
								BANK_ROM <= 1;
								BANK_REG[MBUS_A[3:1]] <= MBUS_DO[4:0];
							end
							else // SRAM control only in the first register on SSF2 mapper
								BANK_SRAM <= MBUS_DO[0];
						end else if (SRAM_REG) begin
							// Without backup RAM the cartridge has no such register. Sonic & Knuckles
							// writes 1 here before jumping to the locked-on Sonic 2 code at $300000.
							BANK_SRAM <= MBUS_DO[0];
						end
					end
					mstate <= MBUS_FINISH;
				end
				
				//VDP: C00000-C0001F (+mirrors)
				else if(MBUS_A[23:21] == 3'b110 && !MBUS_A[18:16] && !MBUS_A[7:5]) begin
					VDP_SEL <= 1;
					mstate <= MBUS_VDP_READ;
				end

				//RAM: E00000-FFFFFF
				else if(&MBUS_A[23:21]) begin
					MEM_REQ <= ~MEM_ACK;
					MEM_ADDR <= {9'b0_1000_0000, MBUS_A[15:1]};
					MEM_WE <= ~MBUS_RNW;
					MBUS_UDS_N <= M68K_UDS_N;
					MBUS_LDS_N <= M68K_LDS_N;
					mstate <= MBUS_RAM_READ;
				end
			end
			
		MBUS_ZBUS_PRE:
			case(msrc)
			MSRC_M68K:
				if(M68K_AS_N | (~M68K_UDS_N | ~M68K_LDS_N)) begin
					MBUS_UDS_N <= M68K_UDS_N;
					MBUS_LDS_N <= M68K_LDS_N;
					ZBUS_SEL <= 1;
					cycle_cnt <= 2'd1;
					mstate <= MBUS_RNW ? MBUS_ZBUS_WS : MBUS_ZBUS_READ;
				end

			MSRC_Z80:
				begin
					MBUS_UDS_N <= Z80_A[0];
					MBUS_LDS_N <= ~Z80_A[0];
					ZBUS_SEL <= 1;
					mstate <= MBUS_ZBUS_READ;
				end

			MSRC_VDP:
				begin
					MBUS_UDS_N <= 0;
					MBUS_LDS_N <= 0;
					ZBUS_SEL <= 1;
					mstate <= MBUS_ZBUS_READ;
				end
			endcase

		MBUS_ZBUS_WS:			// 68K reads of the Z80 area take one wait state (BlastEm io_read)
			begin
				if (M68K_CLKENp && !cycle_cnt) begin
					mstate <= MBUS_ZBUS_READ;
				end
			end
			
		MBUS_ZBUS_READ:
			begin
				if(~MBUS_ZBUS_DTACK_N) begin
					ZBUS_SEL <= 0;
					data <= {MBUS_ZBUS_D, MBUS_ZBUS_D};
					mstate <= MBUS_FINISH;
				end
			end

		MBUS_RAM_READ:
			if (MEM_REQ == MEM_ACK) begin
				data <= MEM_DATA;
				if(msrc == MSRC_M68K) begin
					NO_DATA <= MEM_DATA;
					M68K_MBUS_D <= MEM_DATA;
					if (~wr_posted) M68K_MBUS_DTACK_N <= 0;
				end
				wr_posted <= 0;
				mstate <= wr_posted ? MBUS_IDLE : MBUS_FINISH;
			end else if (msrc == MSRC_M68K && ~MBUS_RNW && ~wr_posted) begin
				// write data is latched: let the 68K go on while SDRAM finishes
				M68K_MBUS_DTACK_N <= 0;
				wr_posted <= 1;
			end

		MBUS_ROM_WRITE:
			case(msrc)
			MSRC_M68K:
				if(M68K_AS_N | (~M68K_UDS_N | ~M68K_LDS_N)) begin
					MBUS_UDS_N <= M68K_UDS_N;
					MBUS_LDS_N <= M68K_LDS_N;
					MEM_WE <= 1;
					MEM_REQ <= ~MEM_ACK;
					MEM_ADDR <= BANK_ROM ? {BANK_REG[MBUS_A[21:19]], MBUS_A[18:1]} : MBUS_A;
					mstate <= MBUS_ROM_READ;
				end

			MSRC_Z80:
				begin
					MBUS_UDS_N <= Z80_A[0];
					MBUS_LDS_N <= ~Z80_A[0];
					MEM_WE <= 1;
					MEM_REQ <= ~MEM_ACK;
					MEM_ADDR <= BANK_ROM ? {BANK_REG[MBUS_A[21:19]], MBUS_A[18:1]} : MBUS_A;
					mstate <= MBUS_ROM_READ;
				end
			endcase

		MBUS_ROM_READ:
			if (MEM_REQ == MEM_ACK) begin
				data <= MEM_DATA;
				if(msrc == MSRC_M68K) begin
					NO_DATA <= MEM_DATA;
					M68K_MBUS_D <= MEM_DATA;
					M68K_MBUS_DTACK_N <= 0;
				end
				if (msrc != MSRC_Z80 || !cycle_cnt)
					mstate <= MBUS_FINISH;
			end

		MBUS_SRAM_READ:
			if (MEM_REQ == MEM_ACK) begin
				data <= MEM_DATA;
				if(msrc == MSRC_M68K) begin
					NO_DATA <= MEM_DATA;
					M68K_MBUS_D <= MEM_DATA;
					M68K_MBUS_DTACK_N <= 0;
				end
				mstate <= MBUS_FINISH;
			end

		MBUS_VDP_READ:
			if (~VDP_DTACK_N) begin
				VDP_SEL <= 0;
				data <= VDP_DO;
				if(MBUS_A[4:2] == 1) data[15:10] <= NO_DATA[15:10]; //unused status bits
				else if(MBUS_A[4]) data <= NO_DATA; // PSG/debug registers
				// a 68K write completes as soon as the VDP accepts it (no extra wait state);
				// a full FIFO still stalls by delaying VDP_DTACK_N
				if (msrc == MSRC_M68K && ~MBUS_RNW) M68K_MBUS_DTACK_N <= 0;
				mstate <= MBUS_FINISH;
			end

		MBUS_IO_READ:
			if(~IO_DTACK_N) begin
				IO_SEL <= 0;
				data <= {IO_DO, IO_DO};
				mstate <= MBUS_FINISH;
			end

		MBUS_FINISH:
			begin
				case(msrc)
				MSRC_M68K:
					begin
						M68K_MBUS_D <= data;
						M68K_MBUS_DTACK_N <= 0;
						if((M68K_AS_N | MBUS_RNW | ~M68K_UDS_N | ~M68K_LDS_N)) begin
							MBUS_UDS_N <= M68K_UDS_N;
							MBUS_LDS_N <= M68K_LDS_N;
							mstate <= MBUS_IDLE;
						end
					end

				MSRC_Z80:
					begin
						if (Z80_CLKENp) begin
							Z80_MBUS_D <= Z80_A[0] ? data[7:0] : data[15:8];
							Z80_MBUS_DTACK_N <= 0;
							MBUS_UDS_N <= Z80_A[0];
							MBUS_LDS_N <= ~Z80_A[0];
							mstate <= MBUS_IDLE;
						end
					end

				MSRC_VDP:
					begin
						VDP_MBUS_D <= data;
						VDP_MBUS_DTACK_N <= 0;
						mstate <= MBUS_IDLE;
					end
				endcase
			end
		endcase

		// 68K DRAM refresh: every 128 CPU cycles the next 68K bus cycle waits 2 CPU cycles (BlastEm
		// REFRESH_INTERVAL/REFRESH_DELAY). A counter, not the old period-127 LFSR, whose extra 0.8% refreshes
		// made long CPU-bound loops drift lines behind BlastEm; like BlastEm, the end of a DMA restarts the
		// interval. The hold is counted here rather than in the bus state machine, because the device is full.
		// REGRESSION-SENSITIVE: the DMA-end restart below is a trade-off, not a settled model. Removing it
		// (d294e0f, reverted) fixed Aladdin scenes-6 but broke Alien 3 boot-7 (30 frames) and the SOR2
		// trash-can demo. Any change here needs those three plus a full campaign; see docs/known-issues.md.
		vbus_bgack_r <= VBUS_BGACK_N;
		if (VBUS_BGACK_N && !vbus_bgack_r) begin
			refresh_timer <= 7'd0;
			rfs_pend <= 0;
			rfs_wait <= 0;
		end
		else if (M68K_CLKENp) begin
			refresh_timer <= refresh_timer + 7'd1;
			if (&refresh_timer) begin
				rfs_pend <= 1;
			end
			else if (rfs_pend && mstate == MBUS_IDLE && !M68K_AS_N && M68K_MBUS_DTACK_N) begin
				rfs_wait <= ~rfs_wait;
				if (rfs_wait) rfs_pend <= 0;
			end
		end
	end
end

//--------------------------------------------------------------
// CPU Z80
//--------------------------------------------------------------
T80s #(.T2Write(1)) Z80
(
	.RESET_n(Z80_RESET_N),
	.CLK(CLK_Z80),
	.CEN(Z80_CLKENn),			// 1-CLK_Z80 or 2-MCLK wide
	.WAIT_n(~Z80_MBUS_DTACK_N | ~Z80_ZBUS_DTACK_N | ~Z80_IO),
	.INT_n(~Z80_VINT),
	.NMI_n(1'b1),
	.BUSRQ_n(Z80_BUSRQ_N),
	.BUSAK_n(Z80_BUSAK_N),
	.M1_n(),
	.IORQ_n(),
	.RFSH_n(),
	.HALT_n(),
	.MREQ_n(Z80_MREQ_N),
	.RD_n(Z80_RD_N),
	.WR_n(Z80_WR_N),
	.OUT0(1'b0),
	.A(Z80_A),
	.DI((~Z80_MBUS_DTACK_N) ? Z80_MBUS_D : Z80_ZBUS_D),
	.DO(Z80_DO),
	.InstStart()
);

reg z80_reset_n, z80_busrq_n;
always @(posedge CLK_Z80) begin			// crossing from MCLK to CLK_Z80
	Z80_RESET_N <= z80_reset_n;
	Z80_BUSRQ_N <= z80_busrq_n;
end

wire   CTRL_F  = (MBUS_A[11:8] == 1) ? Z80_BUSAK_N : (MBUS_A[11:8] == 2) ? z80_reset_n : NO_DATA[8];
assign CTRL_DO = {NO_DATA[15:9], CTRL_F, NO_DATA[7:0]};
always @(posedge MCLK) begin
	if (reset) begin
		z80_busrq_n <= 1;
		z80_reset_n <= 0;
	end
	else if(CTRL_SEL & ~MBUS_RNW & ~MBUS_UDS_N) begin
		if (MBUS_A[11:8] == 1) z80_busrq_n <= ~MBUS_DO[8];
		if (MBUS_A[11:8] == 2) z80_reset_n <=  MBUS_DO[8];
	end
end

//-----------------------------------------------------------------------
// ZBUS Handling
//-----------------------------------------------------------------------
// Z80:   0000-7EFF
// 68000: A00000-A07FFF (A08000-A0FFFF)

assign     Z80_ZBUS  = ~Z80_A[15] && ~&Z80_A[14:8];

wire       FM_SEL = ZBUS_A[14:13] == 2'b10;
// RAM 0000-1FFF (2000-3FFF)
wire ZRAM_SEL = ~ZBUS_A[14];

wire  [7:0] ZRAM_DO;
dpram #(13) ramZ80
(
	.clock(MCLK),
	.address_a(ZBUS_A[12:0]),
	.data_a(ZBUS_DO),
	.wren_a(ZBUS_WE & ZRAM_SEL),
	.q_a(ZRAM_DO),
	.address_b(13'd0),
	.data_b(8'd0),
	.wren_b(1'b0),
	.q_b()
);

wire       ZBUS_NO_BUSY = ZBUS_A[14] && ~|ZBUS_A[13:2] && |ZBUS_A[1:0] && FMBUSY_QUIRK;

wire [7:0] ZBUS_DI = ZRAM_SEL ? ZRAM_DO : (FM_SEL ? (ZBUS_NO_BUSY ? {1'b0, FM_DO[6:0]} : FM_DO) : 8'hFF);

wire       Z80_ZBUS_SEL = Z80_ZBUS & Z80_IO;
wire       ZBUS_FREE = ~Z80_BUSRQ_N & Z80_RESET_N;

wire       Z80_MBUS_SEL = Z80_IO & ~Z80_ZBUS;

always @(posedge MCLK) begin
	reg [1:0] zstate;
	reg [1:0] zsrc;
	reg Z80_BGACK_DIS;

	localparam 	ZSRC_MBUS = 0,
				ZSRC_Z80  = 1;

	localparam	ZBUS_IDLE   = 0,
				ZBUS_READ   = 1,
				ZBUS_FINISH = 2;

	ZBUS_WE <= 0;
	
	if (reset) begin
		MBUS_ZBUS_DTACK_N <= 1;
		Z80_ZBUS_DTACK_N  <= 1;
		zstate <= ZBUS_IDLE;
		
		Z80_BR_N <= 1;
		Z80_BGACK_N <= 1;
		Z80_BGACK_DIS <= 0;
	end
	else begin
		if (~ZBUS_SEL)     					MBUS_ZBUS_DTACK_N <= 1;
		if (~Z80_ZBUS_SEL) 	Z80_ZBUS_DTACK_N  <= 1;

		case (zstate)
		ZBUS_IDLE:
			begin
				if (Z80_RD_N)      Z80_ZBUS_D <= 8'hFF;

				if (ZBUS_SEL & MBUS_ZBUS_DTACK_N) begin
					ZBUS_A <= {MBUS_A[14:1], MBUS_UDS_N};
					ZBUS_DO <= (~MBUS_UDS_N) ? MBUS_DO[15:8] : MBUS_DO[7:0];
					ZBUS_WE <= ~MBUS_RNW & ZBUS_FREE;
					zsrc <= ZSRC_MBUS;
					zstate <= ZBUS_READ;
				end
				else if (Z80_ZBUS_SEL & Z80_ZBUS_DTACK_N) begin
					ZBUS_A <= Z80_A[14:0];
					ZBUS_DO <= Z80_DO;
					ZBUS_WE <= ~Z80_WR_N;
					zsrc <= ZSRC_Z80;
					zstate <= ZBUS_READ;
				end
			end

		ZBUS_READ:
			zstate <= ZBUS_FINISH;

		ZBUS_FINISH:
			begin
				case(zsrc)
				ZSRC_MBUS:
					begin
						MBUS_ZBUS_D <= ZBUS_FREE ? ZBUS_DI : 8'hFF;
						MBUS_ZBUS_DTACK_N <= 0;
					end

				ZSRC_Z80: 
					begin
						Z80_ZBUS_D <= ZBUS_DI;
						Z80_ZBUS_DTACK_N <= 0;
					end
				endcase
				zstate <= ZBUS_IDLE;
			end
		endcase
		
		if (Z80_MBUS_SEL && Z80_BR_N && Z80_BGACK_N && VBUS_BR_N && VBUS_BGACK_N && M68K_CLKENp) begin
			Z80_BR_N <= 0;
		end
		else if (!Z80_BR_N && !M68K_BG_N && M68K_AS_N && M68K_CLKENn) begin
			Z80_BGACK_N <= 0;
		end
		else if (!Z80_BGACK_N && !Z80_BR_N && !M68K_BG_N && M68K_CLKENp) begin
			Z80_BR_N <= 1;
		end
		else if (!Z80_BGACK_DIS && !Z80_BGACK_N && Z80_BR_N && !Z80_MBUS_SEL && M68K_CLKENn) begin
			Z80_BGACK_DIS <= 1;
		end
		else if (!Z80_BGACK_N && Z80_BGACK_DIS && M68K_CLKENn) begin
			Z80_BGACK_N <= 1;
			Z80_BGACK_DIS <= 0;
		end
	end
end

//-----------------------------------------------------------------------
// Z80 BANK REGISTER
//-----------------------------------------------------------------------
// 6000-60FF

wire BANK_SEL = ZBUS_A[14:8] == 7'h60;

always @(posedge MCLK) begin
	if (reset) BAR <= 0;
	else if (BANK_SEL & ZBUS_WE) BAR <= {ZBUS_DO[0], BAR[23:16]};
end

//--------------------------------------------------------------
// YM2612
//--------------------------------------------------------------
// 4000-4003 (4000-5FFF)
wire signed [15:0] FM_right;
wire signed [15:0] FM_left;
jt12 fm
(
	.rst(~Z80_RESET_N),
	.clk(MCLK),
	.cen(FM_CLKEN),

	.cs_n(1'b0),
	.addr(ZBUS_A[1:0]),
	.wr_n(~(FM_SEL & ZBUS_WE)),
	.din(ZBUS_DO),
	.dout(FM_DO),
	.irq_n(),
	.en_hifi_pcm(1'b0),
	.ladder(1'b1),
	.snd_left(FM_left),
	.snd_right(FM_right),
	.snd_sample()
);

// Mixed as jt12_genmix does it (FM * 22 + PSG * 7), but at a level that never clips; audio48.sv
// has the low pass
wire signed [15:0] psg5 = {{3{PSG_SND[10]}}, PSG_SND, 2'b00} + {{5{PSG_SND[10]}}, PSG_SND};
assign AUDIO_L = {FM_left[11:0], 4'd0} + psg5;
assign AUDIO_R = {FM_right[11:0], 4'd0} + psg5;

endmodule
