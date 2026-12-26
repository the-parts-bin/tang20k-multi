// Ported from Open Pocket GBC's VHDL (cores/gb/README.md says how it was checked).

// ****
// T80(b) core. In an effort to merge and maintain bug fixes ....
//
//
// Ver 300 started tidyup
// MikeJ March 2005
// Latest version from www.fpgaarcade.com (original www.opencores.org)
//
// ****
//
// Z80 compatible microprocessor core, synchronous top level with clock enable
// Different timing than the original z80
// Inputs needs to be synchronous and outputs may glitch
//
// Version : 0240
//
// Copyright (c) 2001-2002 Daniel Wallner (jesus@opencores.org)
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
// The latest version of this file can be found at:
//      http://www.opencores.org/cvsweb.shtml/t80/
//
// Limitations :
//
// File history :
//
//      0235 : First release
//
//      0236 : Added T2Write generic
//
//      0237 : Fixed T2Write with wait state
//
//      0238 : Updated for T80 interface change
//
//      0240 : Updated for T80 interface change
//
//      0242 : Updated for T80 interface change
//

module GBse
	import T80_Pack::*;
	import pBus_savestates_pkg::*;
	import pReg_savestates_pkg::*;
#(
	parameter int T2Write = 2,  // 0 => WR_n active in T3, 1 => WR_n active in T2, Other => WR_n active in T2+T3
	parameter int IOWait = 1  // 0 => Single cycle I/O, 1 => Std I/O cycle
) (
	input  logic RESET_n,
	input  logic CLK_n,
	input  logic CLKEN,
	input  logic WAIT_n,
	input  logic INT_n,
	input  logic NMI_n,
	input  logic BUSRQ_n,
	output logic M1_n,
	output logic MREQ_n,
	output logic IORQ_n,
	output logic RD_n,
	output logic WR_n,
	output logic RFSH_n,
	output logic HALT_n,
	output logic BUSAK_n,
	output logic STOP,
	output logic [15:0] A,
	input  logic [7:0] DI,
	output logic [7:0] DO,
	output logic [2:0] TS,
	input  logic isGBC,  // Gameboy Color
	// savestates
	input  logic [BUS_buswidth - 1:0] SaveStateBus_Din,
	input  logic [BUS_busadr - 1:0] SaveStateBus_Adr,
	input  logic SaveStateBus_wren,
	input  logic SaveStateBus_rst,
	output logic [BUS_buswidth - 1:0] SaveStateBus_Dout
);

logic IntCycle_n;
logic NoRead;
logic Write;
logic IORQ;
logic [7:0] DI_Reg;
logic [2:0] MCycle;
logic [2:0] TState;

// savestates
logic [63:0] reg_wired_or [0:1];

logic [11:0] SS_GBSE;
logic [11:0] SS_GBSE_BACK;

eReg_Savestate #(.Reg(REG_SAVESTATE_GBSE)) iREG_SAVESTATE_GBSE (
	.clk     (CLK_n),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[0]),
	.Din     (SS_GBSE_BACK),
	.Dout    (SS_GBSE)
);

assign SS_GBSE_BACK[0] = RD_n;
assign SS_GBSE_BACK[1] = WR_n;
assign SS_GBSE_BACK[2] = IORQ_n;
assign SS_GBSE_BACK[3] = MREQ_n;
assign SS_GBSE_BACK[11:4] = DI_Reg;

always_comb begin : p1
	logic [63:0] wired_or;
	wired_or = reg_wired_or[0];
	for (int i = 1; i <= 1; i++) begin
		wired_or = wired_or | reg_wired_or[i];
	end
	SaveStateBus_Dout = wired_or;
end

assign TS = TState;

T80 #(.Mode(3), .IOWait(IOWait), .Flag_S(0), .Flag_P(0), .Flag_X(0), .Flag_Y(0), .Flag_C(4), .Flag_H(5),
	.Flag_N(6), .Flag_Z(7)) u0 (
	.CEN              (CLKEN),
	.M1_n             (M1_n),
	.IORQ             (IORQ),
	.NoRead           (NoRead),
	.Write            (Write),
	.RFSH_n           (RFSH_n),
	.HALT_n           (HALT_n),
	.Stop             (STOP),
	.WAIT_n           (WAIT_n),
	.INT_n            (INT_n),
	.NMI_n            (NMI_n),
	.RESET_n          (RESET_n),
	.BUSRQ_n          (BUSRQ_n),
	.BUSAK_n          (BUSAK_n),
	.CLK_n            (CLK_n),
	.A                (A),
	.DInst            (DI),
	.DI               (DI_Reg),
	.DO               (DO),
	.MC               (MCycle),
	.TS               (TState),
	.IntCycle_n       (IntCycle_n),
	.isGBC            (isGBC),
	// savestates
	.SaveStateBus_Din (SaveStateBus_Din),
	.SaveStateBus_Adr (SaveStateBus_Adr),
	.SaveStateBus_wren(SaveStateBus_wren),
	.SaveStateBus_rst (SaveStateBus_rst),
	.SaveStateBus_Dout(reg_wired_or[1]),
	.IntE             ()
);

always_ff @(posedge CLK_n) begin
	if (!RESET_n) begin
		RD_n <= SS_GBSE[0];  // '1';
		WR_n <= SS_GBSE[1];  // '1';
		IORQ_n <= SS_GBSE[2];  // '1';
		MREQ_n <= SS_GBSE[3];  // '1';
		DI_Reg <= SS_GBSE[11:4];  // "00000000";
	end else if (CLKEN) begin
		RD_n <= 1'b1;
		WR_n <= 1'b1;
		IORQ_n <= 1'b1;
		MREQ_n <= 1'b1;
		if (MCycle == 3'b001) begin
			if (TState == 3'b001 || TState == 3'b010) begin
				RD_n <= ~IntCycle_n;
				MREQ_n <= ~IntCycle_n;
			end
			if (TState == 3'b011) begin
				MREQ_n <= 1'b0;
			end
		end else if (MCycle == 3'b011 && !IntCycle_n) begin
			if (TState == 3'b010) begin
				IORQ_n <= 1'b0;  // Acknowledge IRQ
			end
		end else begin
			if ((TState == 3'b001 || TState == 3'b010) && !NoRead && !Write) begin
				RD_n <= 1'b0;
				IORQ_n <= ~IORQ;
				MREQ_n <= IORQ;
			end
			if (T2Write == 0) begin
				if (TState == 3'b010 && Write) begin
					WR_n <= 1'b0;
					IORQ_n <= ~IORQ;
					MREQ_n <= IORQ;
				end
			end else if (T2Write == 1) begin
				if ((TState == 3'b001 || (TState == 3'b010 && !WAIT_n)) && Write) begin
					WR_n <= 1'b0;
					IORQ_n <= ~IORQ;
					MREQ_n <= IORQ;
				end
			end else begin
				if ((TState == 3'b001 || TState == 3'b010) && Write) begin
					WR_n <= 1'b0;
					IORQ_n <= ~IORQ;
					MREQ_n <= IORQ;
				end
			end
		end
		if (TState == 3'b011 && WAIT_n) begin
			DI_Reg <= DI;
		end
	end
end

endmodule
