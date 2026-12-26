// Ported from A2600Nano's VHDL (cores/a2600/README.md says how it was checked).

// ****
// T65(b) core. In an effort to merge and maintain bug fixes ....
//
// See list of changes in T65 top file (T65.vhd)...
//
// ****
// 65xx compatible microprocessor core
//
// FPGAARCADE SVN: $Id: T65_ALU.vhd 1234 2015-02-28 20:14:50Z wolfgang.scherr $
//
// Copyright (c) 2002...2015
//               Daniel Wallner (jesus <at> opencores <dot> org)
//               Mike Johnson   (mikej <at> fpgaarcade <dot> com)
//               Wolfgang Scherr (WoS <at> pin4 <dot> at>
//               Morten Leikvoll ()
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
// Please report bugs to the author(s), but before you do so, please
// make sure that this is not a derivative work and that
// you have the latest version of this file.
//
// Limitations :
//   See in T65 top file (T65.vhd)...

module T65_ALU
	import T65_Pack::*;
(
	input  logic [1:0] Mode,  // "00" => 6502, "01" => 65C02, "10" => 65816
	input  logic BCD_en,
	input  T_ALU_OP Op,
	input  logic [7:0] BusA,
	input  logic [7:0] BusB,
	input  logic [7:0] P_In,
	output logic [7:0] P_Out,
	output logic [7:0] Q
);

// AddSub variables (temporary signals)
logic ADC_Z;
logic ADC_C;
logic ADC_V;
logic ADC_N;
logic [7:0] ADC_Q;
logic SBC_Z;
logic SBC_C;
logic SBC_V;
logic SBC_N;
logic [7:0] SBC_Q;
logic [7:0] SBX_Q;

always_comb begin : p1
	logic [6:0] AL;
	logic [6:0] AH;
	logic C;
	AL = 7'({BusA[3:0], P_In[Flag_C]}) + 7'({BusB[3:0], 1'b1});
	AH = 7'({BusA[7:4], AL[5]}) + 7'({BusB[7:4], 1'b1});
	// pragma translate_off
	// pragma translate_on

	if (AL[4:1] == 4'd0 && AH[4:1] == 4'd0) begin
		ADC_Z = 1'b1;
	end else begin
		ADC_Z = 1'b0;
	end

	if (AL[5:1] > 5'd9 && P_In[Flag_D] && BCD_en) begin
		AL[6:1] = AL[6:1] + 6'd6;
	end

	C = AL[6] | AL[5];
	AH = 7'({BusA[7:4], C}) + 7'({BusB[7:4], 1'b1});

	ADC_N = AH[4];
	ADC_V = (AH[4] ^ BusA[7]) & ~(BusA[7] ^ BusB[7]);
	// pragma translate_off
	// pragma translate_on

	if (AH[5:1] > 5'd9 && P_In[Flag_D] && BCD_en) begin
		AH[6:1] = AH[6:1] + 6'd6;
	end

	ADC_C = AH[6] | AH[5];

	ADC_Q = {AH[4:1], AL[4:1]};
end

always_comb begin : p2
	logic [6:0] AL;
	logic [5:0] AH;
	logic C;
	logic CT;
	CT = 1'b0;
	if (Op == ALU_OP_AND || Op == ALU_OP_ADC || Op == ALU_OP_EQ2 || Op == ALU_OP_SBC || Op == ALU_OP_ROL ||
		Op == ALU_OP_ROR || Op == ALU_OP_INC) begin  //"0001" These OpCodes used to have LSB set
		//"0011"
		//"0101"
		//"0111"
		//"1001"
		//"1011"
		//         Op=ALU_OP_EQ3 or	--"1101"
		//"1111"
		CT = 1'b1;
	end

	C = P_In[Flag_C] | ~CT;  //was: or not Op(0);
	AL = 7'({BusA[3:0], C}) - 6'({BusB[3:0], 1'b1});
	AH = 6'({BusA[7:4], 1'b0}) - 6'({BusB[7:4], AL[5]});
	// pragma translate_off
	// pragma translate_on

	if (AL[4:1] == 4'd0 && AH[4:1] == 4'd0) begin
		SBC_Z = 1'b1;
	end else begin
		SBC_Z = 1'b0;
	end

	SBC_C = ~AH[5];
	SBC_V = (AH[4] ^ BusA[7]) & (BusA[7] ^ BusB[7]);
	SBC_N = AH[4];

	SBX_Q = {AH[4:1], AL[4:1]};

	if (P_In[Flag_D] && BCD_en) begin
		if (AL[5]) begin
			AL[5:1] = AL[5:1] - 5'd6;
		end
		AH = 6'({BusA[7:4], 1'b0}) - 6'({BusB[7:4], AL[6]});
		if (AH[5]) begin
			AH[5:1] = AH[5:1] - 5'd6;
		end
	end

	SBC_Q = {AH[4:1], AL[4:1]};
end

always_comb begin : p3
	logic [7:0] Q_t;
	logic [7:0] Q2_t;
	// ORA, AND, EOR, ADC, NOP, LD, CMP, SBC
	// ASL, ROL, LSR, ROR, BIT, LD, DEC, INC
	P_Out = P_In;
	Q_t = BusA;
	Q2_t = BusA;
	case (Op)
		ALU_OP_OR: begin
			Q_t = BusA | BusB;
		end
		ALU_OP_AND: begin
			Q_t = BusA & BusB;
		end
		ALU_OP_EOR: begin
			Q_t = BusA ^ BusB;
		end
		ALU_OP_ADC: begin
			P_Out[Flag_V] = ADC_V;
			P_Out[Flag_C] = ADC_C;
			Q_t = ADC_Q;
		end
		ALU_OP_CMP: begin
			P_Out[Flag_C] = SBC_C;
		end
		ALU_OP_SAX: begin
			P_Out[Flag_C] = SBC_C;
			Q_t = SBX_Q;  // undoc: subtract (A & X) - (immediate)
		end
		ALU_OP_SBC: begin
			P_Out[Flag_V] = SBC_V;
			P_Out[Flag_C] = SBC_C;
			Q_t = SBC_Q;  // undoc: subtract  (A & X) - (immediate), then decimal correction
		end
		ALU_OP_ASL: begin
			Q_t = {BusA[6:0], 1'b0};
			P_Out[Flag_C] = BusA[7];
		end
		ALU_OP_ROL: begin
			Q_t = {BusA[6:0], P_In[Flag_C]};
			P_Out[Flag_C] = BusA[7];
		end
		ALU_OP_LSR: begin
			Q_t = {1'b0, BusA[7:1]};
			P_Out[Flag_C] = BusA[0];
		end
		ALU_OP_ROR: begin
			Q_t = {P_In[Flag_C], BusA[7:1]};
			P_Out[Flag_C] = BusA[0];
		end
		ALU_OP_ARR: begin
			Q_t = {P_In[Flag_C], BusA[7:1] & BusB[7:1]};
			P_Out[Flag_V] = Q_t[5] ^ Q_t[6];
			Q2_t = Q_t;
			if (P_In[Flag_D] && BCD_en) begin
				if ((BusA[3:0] & BusB[3:0]) > 4'b0100) begin
					Q2_t[3:0] = Q_t[3:0] + 4'h6;
				end
				if ((BusA[7:4] & BusB[7:4]) > 4'b0100) begin
					Q2_t[7:4] = Q_t[7:4] + 4'h6;
					P_Out[Flag_C] = 1'b1;
				end else begin
					P_Out[Flag_C] = 1'b0;
				end
			end else begin
				P_Out[Flag_C] = Q_t[6];
			end
		end
		ALU_OP_BIT: begin
			P_Out[Flag_V] = BusB[6];
		end
		ALU_OP_DEC: begin
			Q_t = BusA - 8'd1;
		end
		ALU_OP_INC: begin
			Q_t = BusA + 8'd1;
		end
		default: ;
		//EQ1,EQ2,EQ3 passes BusA to Q_t and P_in to P_out
	endcase

	case (Op)
		ALU_OP_ADC: begin
			P_Out[Flag_N] = ADC_N;
			P_Out[Flag_Z] = ADC_Z;
		end
		ALU_OP_CMP, ALU_OP_SBC, ALU_OP_SAX: begin
			P_Out[Flag_N] = SBC_N;
			P_Out[Flag_Z] = SBC_Z;
		end
		ALU_OP_EQ1: ;  //dont touch P
		ALU_OP_BIT: begin
			P_Out[Flag_N] = BusB[7];
			if ((BusA & BusB) == 8'b0000_0000) begin
				P_Out[Flag_Z] = 1'b1;
			end else begin
				P_Out[Flag_Z] = 1'b0;
			end
		end
		ALU_OP_ANC: begin
			P_Out[Flag_N] = Q_t[7];
			P_Out[Flag_C] = Q_t[7];
			if (Q_t == 8'b0000_0000) begin
				P_Out[Flag_Z] = 1'b1;
			end else begin
				P_Out[Flag_Z] = 1'b0;
			end
		end
		default: begin
			P_Out[Flag_N] = Q_t[7];
			if (Q_t == 8'b0000_0000) begin
				P_Out[Flag_Z] = 1'b1;
			end else begin
				P_Out[Flag_Z] = 1'b0;
			end
		end
	endcase

	if (Op == ALU_OP_ARR) begin
		// handled above in ARR code
		Q = Q2_t;
	end else begin
		Q = Q_t;
	end
end

endmodule
