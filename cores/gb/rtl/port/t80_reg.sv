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
// T80 Registers, technology independent
//
// Version : 0244
//
// Copyright (c) 2002 Daniel Wallner (jesus@opencores.org)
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
//      http://www.opencores.org/cvsweb.shtml/t51/
//
// Limitations :
//
// File history :
//
//      0242 : Initial release
//
//      0244 : Changed to single register file
//

module T80_Reg
	import pBus_savestates_pkg::*;
	import pReg_savestates_pkg::*;
(
	input  logic RESET_n,
	input  logic Clk,
	input  logic CEN,
	input  logic WEH,
	input  logic WEL,
	input  logic [2:0] AddrA,
	input  logic [2:0] AddrB,
	input  logic [2:0] AddrC,
	input  logic [7:0] DIH,
	input  logic [7:0] DIL,
	output logic [7:0] DOAH,
	output logic [7:0] DOAL,
	output logic [7:0] DOBH,
	output logic [7:0] DOBL,
	output logic [7:0] DOCH,
	output logic [7:0] DOCL,
	// savestates
	input  logic [BUS_buswidth - 1:0] SaveStateBus_Din,
	input  logic [BUS_busadr - 1:0] SaveStateBus_Adr,
	input  logic SaveStateBus_wren,
	input  logic SaveStateBus_rst,
	output logic [BUS_buswidth - 1:0] SaveStateBus_Dout
);

// GB doesn't have alternate registers, only lower 4 can be addressed!
logic [7:0] RegsH [0:7];
logic [7:0] RegsL [0:7];

// savestates
logic [63:0] SS_REGS;
logic [63:0] SS_REGS_BACK;

eReg_Savestate #(.Reg(REG_SAVESTATE_CPUREGS)) iREG_SAVESTATE_CPUREGS (
	.clk     (Clk),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(SaveStateBus_Dout),
	.Din     (SS_REGS_BACK),
	.Dout    (SS_REGS)
);

assign SS_REGS_BACK[63:56] = RegsH[3];
assign SS_REGS_BACK[55:48] = RegsH[2];
assign SS_REGS_BACK[47:40] = RegsH[1];
assign SS_REGS_BACK[39:32] = RegsH[0];
assign SS_REGS_BACK[31:24] = RegsL[3];
assign SS_REGS_BACK[23:16] = RegsL[2];
assign SS_REGS_BACK[15:8] = RegsL[1];
assign SS_REGS_BACK[7:0] = RegsL[0];

always_ff @(posedge Clk) begin
	if (!RESET_n) begin
		RegsH[3] <= SS_REGS[63:56];
		RegsH[2] <= SS_REGS[55:48];
		RegsH[1] <= SS_REGS[47:40];
		RegsH[0] <= SS_REGS[39:32];
		RegsL[3] <= SS_REGS[31:24];
		RegsL[2] <= SS_REGS[23:16];
		RegsL[1] <= SS_REGS[15:8];
		RegsL[0] <= SS_REGS[7:0];
	end else if (CEN) begin
		if (WEH) begin
			RegsH[AddrA] <= DIH;
		end
		if (WEL) begin
			RegsL[AddrA] <= DIL;
		end
	end
end

assign DOAH = RegsH[AddrA];
assign DOAL = RegsL[AddrA];
assign DOBH = RegsH[AddrB];
assign DOBL = RegsL[AddrB];
assign DOCH = RegsH[AddrC];
assign DOCL = RegsL[AddrC];

endmodule
