// Ported from MiSTer's VHDL (rtl/z80/README.md says how it was checked).
//------------------------------------------------------------------------------
// ****
// T80(c) core. Attempt to finish all undocumented features and provide
//              accurate timings.
// Version 350.
// Copyright (c) 2018 Sorgelig
//  Test passed: ZEXDOC, ZEXALL, Z80Full(*), Z80memptr
//  (*) Currently only SCF and CCF instructions aren't passed X/Y flags check as
//      correct implementation is still unclear.
//
// ****
// T80(b) core. In an effort to merge and maintain bug fixes ....
//
// Ver 303 add undocumented DDCB and FDCB opcodes by TobiFlex 20.04.2010
// Ver 300 started tidyup
// MikeJ March 2005
// Latest version from www.fpgaarcade.com (original www.opencores.org)
//
// ****
// Z80 compatible microprocessor core
//
// Version : 0250
// Copyright (c) 2001-2002 Daniel Wallner (jesus@opencores.org)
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
//      0208 : First complete release
//      0211 : Fixed IM 1
//      0214 : Fixed mostly flags, only the block instructions now fail the zex regression test
//      0235 : Added IM 2 fix by Mike Johnson
//      0238 : Added NoRead signal
//      0238b: Fixed instruction timing for POP and DJNZ
//      0240 : Added (IX/IY+d) states, removed op-codes from mode 2 and added all remaining mode 3 op-codes
//      0240mj1 fix for HL inc/dec for INI, IND, INIR, INDR, OUTI, OUTD, OTIR, OTDR
//      0242 : Fixed I/O instruction timing, cleanup
//      0250 : Added R800 Multiplier by TobiFlex 2017.10.15
//

module T80_MCode
	import T80_Pack::*;
#(
	parameter int Mode = 0,
	parameter int Flag_C = 0,
	parameter int Flag_N = 1,
	parameter int Flag_P = 2,
	parameter int Flag_X = 3,
	parameter int Flag_H = 4,
	parameter int Flag_Y = 5,
	parameter int Flag_Z = 6,
	parameter int Flag_S = 7
) (
	input  logic [7:0] IR,
	input  logic [1:0] ISet,
	input  logic [2:0] MCycle,
	input  logic [7:0] F,
	input  logic NMICycle,
	input  logic IntCycle,
	input  logic [1:0] XY_State,
	output logic [2:0] MCycles,
	output logic [2:0] TStates,
	output logic [1:0] Prefix,  // None,CB,ED,DD/FD
	output logic Inc_PC,
	output logic Inc_WZ,
	output logic [3:0] IncDec_16,  // BC,DE,HL,SP   0 is inc
	output logic Read_To_Reg,
	output logic Read_To_Acc,
	output logic [3:0] Set_BusA_To,  // B,C,D,E,H,L,DI/DB,A,SP(L),SP(M),0,F
	output logic [3:0] Set_BusB_To,  // B,C,D,E,H,L,DI,A,SP(L),SP(M),1,F,PC(L),PC(M),0
	output logic [3:0] ALU_Op,
	// ADD, ADC, SUB, SBC, AND, XOR, OR, CP, ROT, BIT, SET, RES, DAA, RLD, RRD, None
	output logic Save_ALU,
	output logic Rot_Akku,
	output logic PreserveC,
	output logic Arith16,
	output logic [2:0] Set_Addr_To,  // aNone,aXY,aIOA,aSP,aBC,aDE,aZI
	output logic IORQ,
	output logic Jump,
	output logic JumpE,
	output logic JumpXY,
	output logic Call,
	output logic RstP,
	output logic LDZ,
	output logic LDW,
	output logic LDSPHL,
	output logic LDHLSP,
	output logic ADDSPdd,
	output logic [2:0] Special_LD,  // A,I;A,R;I,A;R,A;None
	output logic ExchangeDH,
	output logic ExchangeRp,
	output logic ExchangeAF,
	output logic ExchangeRS,
	output logic ExchangeWH,
	output logic I_DJNZ,
	output logic I_CPL,
	output logic I_CCF,
	output logic I_SCF,
	output logic I_RETN,
	output logic I_BT,
	output logic I_BC,
	output logic I_BTR,
	output logic I_RLD,
	output logic I_RRD,
	output logic I_INRC,
	output logic I_MULUB,
	output logic I_MULU,
	output logic [1:0] SetWZ,
	output logic SetDI,
	output logic SetEI,
	output logic [1:0] IMode,
	output logic Halt,
	output logic NoRead,
	output logic Write,
	input  logic R800_mode,
	output logic No_PC,
	output logic XYbit_undoc
);

function automatic logic is_cc_true(input logic [7:0] F, input logic [2:0] cc);
	if (Mode == 3) begin
		case (cc)
			3'b000: begin  // NZ
				return !F[Flag_Z];
			end
			3'b001: begin  // Z
				return F[Flag_Z];
			end
			3'b010: begin  // NC
				return !F[Flag_C];
			end
			3'b011: begin  // C
				return F[Flag_C];
			end
			3'b100: begin
				return 1'b0;
			end
			3'b101: begin
				return 1'b0;
			end
			3'b110: begin
				return 1'b0;
			end
			3'b111: begin
				return 1'b0;
			end
		endcase
	end else begin
		case (cc)
			3'b000: begin  // NZ
				return !F[Flag_Z];
			end
			3'b001: begin  // Z
				return F[Flag_Z];
			end
			3'b010: begin  // NC
				return !F[Flag_C];
			end
			3'b011: begin  // C
				return F[Flag_C];
			end
			3'b100: begin  // PO
				return !F[Flag_P];
			end
			3'b101: begin  // PE
				return F[Flag_P];
			end
			3'b110: begin  // P
				return !F[Flag_S];
			end
			3'b111: begin  // M
				return F[Flag_S];
			end
		endcase
	end
endfunction

always_comb begin : p1
	logic [2:0] DDD;
	logic [2:0] SSS;
	logic [1:0] DPair;
	logic [7:0] IRB;
	DDD = IR[5:3];
	SSS = IR[2:0];
	DPair = IR[5:4];
	IRB = IR;

	MCycles = 3'b001;
	if (MCycle == 3'b001) begin
		TStates = 3'b100;
	end else begin
		TStates = 3'b011;
	end
	Prefix = 2'b00;
	Inc_PC = 1'b0;
	Inc_WZ = 1'b0;
	IncDec_16 = 4'b0000;
	Read_To_Acc = 1'b0;
	Read_To_Reg = 1'b0;
	Set_BusB_To = 4'b0000;
	Set_BusA_To = 4'b0000;
	ALU_Op = {1'b0, IR[5:3]};
	Save_ALU = 1'b0;
	Rot_Akku = 1'b0;
	PreserveC = 1'b0;
	Arith16 = 1'b0;
	IORQ = 1'b0;
	Set_Addr_To = aNone;
	Jump = 1'b0;
	JumpE = 1'b0;
	JumpXY = 1'b0;
	Call = 1'b0;
	RstP = 1'b0;
	LDZ = 1'b0;
	LDW = 1'b0;
	LDSPHL = 1'b0;
	LDHLSP = 1'b0;
	ADDSPdd = 1'b0;
	Special_LD = 3'b000;
	ExchangeDH = 1'b0;
	ExchangeRp = 1'b0;
	ExchangeAF = 1'b0;
	ExchangeRS = 1'b0;
	ExchangeWH = 1'b0;
	I_DJNZ = 1'b0;
	I_CPL = 1'b0;
	I_CCF = 1'b0;
	I_SCF = 1'b0;
	I_RETN = 1'b0;
	I_BT = 1'b0;
	I_BC = 1'b0;
	I_BTR = 1'b0;
	I_RLD = 1'b0;
	I_RRD = 1'b0;
	I_INRC = 1'b0;
	I_MULUB = 1'b0;
	I_MULU = 1'b0;
	SetDI = 1'b0;
	SetEI = 1'b0;
	IMode = 2'b11;
	Halt = 1'b0;
	NoRead = 1'b0;
	Write = 1'b0;
	No_PC = 1'b0;
	XYbit_undoc = 1'b0;
	SetWZ = 2'b00;

	case (ISet)
		2'b00: begin

			//----------------------------------------------------------------------------
			//
			//	Unprefixed instructions
			//
			//----------------------------------------------------------------------------

			case (IRB)
				// 8 BIT LOAD GROUP
				8'b0100_0000, 8'b0100_0001, 8'b0100_0010, 8'b0100_0011, 8'b0100_0100, 8'b0100_0101, 8'b0100_0111, 8'b0100_1000,
					8'b0100_1001, 8'b0100_1010, 8'b0100_1011, 8'b0100_1100, 8'b0100_1101, 8'b0100_1111, 8'b0101_0000, 8'b0101_0001,
					8'b0101_0010, 8'b0101_0011, 8'b0101_0100, 8'b0101_0101, 8'b0101_0111, 8'b0101_1000, 8'b0101_1001, 8'b0101_1010,
					8'b0101_1011, 8'b0101_1100, 8'b0101_1101, 8'b0101_1111, 8'b0110_0000, 8'b0110_0001, 8'b0110_0010, 8'b0110_0011,
					8'b0110_0100, 8'b0110_0101, 8'b0110_0111, 8'b0110_1000, 8'b0110_1001, 8'b0110_1010, 8'b0110_1011, 8'b0110_1100,
					8'b0110_1101, 8'b0110_1111, 8'b0111_1000, 8'b0111_1001, 8'b0111_1010, 8'b0111_1011, 8'b0111_1100, 8'b0111_1101,
					8'b0111_1111: begin
					// LD r,r'
					Set_BusB_To[2:0] = SSS;
					ExchangeRp = 1'b1;
					Set_BusA_To[2:0] = DDD;
					Read_To_Reg = 1'b1;
				end
				8'b0000_0110, 8'b0000_1110, 8'b0001_0110, 8'b0001_1110, 8'b0010_0110, 8'b0010_1110, 8'b0011_1110: begin
					// LD r,n
					MCycles = 3'b010;
					case (MCycle)
						3'd2: begin
							Inc_PC = 1'b1;
							Set_BusA_To[2:0] = DDD;
							Read_To_Reg = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0100_0110, 8'b0100_1110, 8'b0101_0110, 8'b0101_1110, 8'b0110_0110, 8'b0110_1110, 8'b0111_1110: begin
					// LD r,(HL)
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							Set_BusA_To[2:0] = DDD;
							Read_To_Reg = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0111_0000, 8'b0111_0001, 8'b0111_0010, 8'b0111_0011, 8'b0111_0100, 8'b0111_0101, 8'b0111_0111: begin
					// LD (HL),r
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
							Set_BusB_To[2:0] = SSS;
							Set_BusB_To[3] = 1'b0;
						end
						3'd2: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0011_0110: begin
					// LD (HL),n
					MCycles = 3'b011;
					case (MCycle)
						3'd2: begin
							Inc_PC = 1'b1;
							Set_Addr_To = aXY;
							Set_BusB_To[2:0] = SSS;
							Set_BusB_To[3] = 1'b0;
						end
						3'd3: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0000_1010: begin
					// LD A,(BC)
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aBC;
						end
						3'd2: begin
							Read_To_Acc = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0001_1010: begin
					// LD A,(DE)
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aDE;
						end
						3'd2: begin
							Read_To_Acc = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0011_1010: begin
					if (Mode == 3) begin
						// LDD A,(HL)
						MCycles = 3'b010;
						case (MCycle)
							3'd1: begin
								Set_Addr_To = aXY;
							end
							3'd2: begin
								Read_To_Acc = 1'b1;
								IncDec_16 = 4'b1110;
							end
							default: ;
						endcase
					end else begin
						// LD A,(nn)
						MCycles = 3'b100;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								LDZ = 1'b1;
							end
							3'd3: begin
								Set_Addr_To = aZI;
								Inc_PC = 1'b1;
							end
							3'd4: begin
								Read_To_Acc = 1'b1;
							end
							default: ;
						endcase
					end
				end
				8'b0000_0010: begin
					// LD (BC),A
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aBC;
							Set_BusB_To = 4'b0111;
							SetWZ = 2'b10;
						end
						3'd2: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0001_0010: begin
					// LD (DE),A
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aDE;
							Set_BusB_To = 4'b0111;
							SetWZ = 2'b10;
						end
						3'd2: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0011_0010: begin
					if (Mode == 3) begin
						// LDD (HL),A
						MCycles = 3'b010;
						case (MCycle)
							3'd1: begin
								Set_Addr_To = aXY;
								Set_BusB_To = 4'b0111;
							end
							3'd2: begin
								Write = 1'b1;
								IncDec_16 = 4'b1110;
							end
							default: ;
						endcase
					end else begin
						// LD (nn),A
						MCycles = 3'b100;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								LDZ = 1'b1;
							end
							3'd3: begin
								Set_Addr_To = aZI;
								SetWZ = 2'b10;
								Inc_PC = 1'b1;
								Set_BusB_To = 4'b0111;
							end
							3'd4: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end
				end

				// 16 BIT LOAD GROUP
				8'b0000_0001, 8'b0001_0001, 8'b0010_0001, 8'b0011_0001: begin
					// LD dd,nn
					MCycles = 3'b011;
					case (MCycle)
						3'd2: begin
							Inc_PC = 1'b1;
							Read_To_Reg = 1'b1;
							if (DPair == 2'b11) begin
								Set_BusA_To[3:0] = 4'b1000;
							end else begin
								Set_BusA_To[2:1] = DPair;
								Set_BusA_To[0] = 1'b1;
							end
						end
						3'd3: begin
							Inc_PC = 1'b1;
							Read_To_Reg = 1'b1;
							if (DPair == 2'b11) begin
								Set_BusA_To[3:0] = 4'b1001;
							end else begin
								Set_BusA_To[2:1] = DPair;
								Set_BusA_To[0] = 1'b0;
							end
						end
						default: ;
					endcase
				end
				8'b0010_1010: begin
					if (Mode == 3) begin
						// LDI A,(HL)
						MCycles = 3'b010;
						case (MCycle)
							3'd1: begin
								Set_Addr_To = aXY;
							end
							3'd2: begin
								Read_To_Acc = 1'b1;
								IncDec_16 = 4'b0110;
							end
							default: ;
						endcase
					end else begin
						// LD HL,(nn)
						MCycles = 3'b101;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								LDZ = 1'b1;
							end
							3'd3: begin
								Set_Addr_To = aZI;
								Inc_PC = 1'b1;
								LDW = 1'b1;
							end
							3'd4: begin
								Set_BusA_To[2:0] = 3'b101;  // L
								Read_To_Reg = 1'b1;
								Inc_WZ = 1'b1;
								Set_Addr_To = aZI;
							end
							3'd5: begin
								Set_BusA_To[2:0] = 3'b100;  // H
								Read_To_Reg = 1'b1;
							end
							default: ;
						endcase
					end
				end
				8'b0010_0010: begin
					if (Mode == 3) begin
						// LDI (HL),A
						MCycles = 3'b010;
						case (MCycle)
							3'd1: begin
								Set_Addr_To = aXY;
								Set_BusB_To = 4'b0111;
							end
							3'd2: begin
								Write = 1'b1;
								IncDec_16 = 4'b0110;
							end
							default: ;
						endcase
					end else begin
						// LD (nn),HL
						MCycles = 3'b101;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								LDZ = 1'b1;
							end
							3'd3: begin
								Set_Addr_To = aZI;
								Inc_PC = 1'b1;
								LDW = 1'b1;
								Set_BusB_To = 4'b0101;  // L
							end
							3'd4: begin
								Inc_WZ = 1'b1;
								Set_Addr_To = aZI;
								Write = 1'b1;
								Set_BusB_To = 4'b0100;  // H
							end
							3'd5: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end
				end
				8'b1111_1001: begin
					// LD SP,HL
					if (Mode == 3) begin
						MCycles = 3'b010;
						if (MCycle == 3'b010) begin
							LDSPHL = 1'b1;
						end
					end else begin
						TStates = 3'b110;
						LDSPHL = 1'b1;
					end
				end
				8'b1100_0101, 8'b1101_0101, 8'b1110_0101, 8'b1111_0101: begin
					// PUSH qq
					if (Mode == 3) begin
						MCycles = 3'b100;
						case (MCycle)
							3'd2: begin
								TStates = 3'b101;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								if (DPair == 2'b11) begin
									Set_BusB_To = 4'b0111;
								end else begin
									Set_BusB_To[2:1] = DPair;
									Set_BusB_To[0] = 1'b0;
									Set_BusB_To[3] = 1'b0;
								end
							end
							3'd3: begin
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								if (DPair == 2'b11) begin
									Set_BusB_To = 4'b1011;
								end else begin
									Set_BusB_To[2:1] = DPair;
									Set_BusB_To[0] = 1'b1;
									Set_BusB_To[3] = 1'b0;
								end
								Write = 1'b1;
							end
							3'd4: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end else begin
						MCycles = 3'b011;
						case (MCycle)
							3'd1: begin
								TStates = 3'b101;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								if (DPair == 2'b11) begin
									Set_BusB_To = 4'b0111;
								end else begin
									Set_BusB_To[2:1] = DPair;
									Set_BusB_To[0] = 1'b0;
									Set_BusB_To[3] = 1'b0;
								end
							end
							3'd2: begin
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								if (DPair == 2'b11) begin
									Set_BusB_To = 4'b1011;
								end else begin
									Set_BusB_To[2:1] = DPair;
									Set_BusB_To[0] = 1'b1;
									Set_BusB_To[3] = 1'b0;
								end
								Write = 1'b1;
							end
							3'd3: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end
				end
				8'b1100_0001, 8'b1101_0001, 8'b1110_0001, 8'b1111_0001: begin
					// POP qq
					MCycles = 3'b011;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aSP;
						end
						3'd2: begin
							IncDec_16 = 4'b0111;
							Set_Addr_To = aSP;
							Read_To_Reg = 1'b1;
							if (DPair == 2'b11) begin
								Set_BusA_To[3:0] = 4'b1011;
							end else begin
								Set_BusA_To[2:1] = DPair;
								Set_BusA_To[0] = 1'b1;
							end
						end
						3'd3: begin
							IncDec_16 = 4'b0111;
							Read_To_Reg = 1'b1;
							if (DPair == 2'b11) begin
								Set_BusA_To[3:0] = 4'b0111;
							end else begin
								Set_BusA_To[2:1] = DPair;
								Set_BusA_To[0] = 1'b0;
							end
						end
						default: ;
					endcase
				end

				// EXCHANGE, BLOCK TRANSFER AND SEARCH GROUP
				8'b1110_1011: begin
					if (Mode != 3) begin
						// EX DE,HL
						ExchangeDH = 1'b1;
					end
				end
				8'b0000_1000: begin
					if (Mode == 3) begin
						// LD (nn),SP
						MCycles = 3'b101;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								LDZ = 1'b1;
							end
							3'd3: begin
								Set_Addr_To = aZI;
								Inc_PC = 1'b1;
								LDW = 1'b1;
								Set_BusB_To = 4'b1000;
							end
							3'd4: begin
								Inc_WZ = 1'b1;
								Set_Addr_To = aZI;
								Write = 1'b1;
								Set_BusB_To = 4'b1001;
							end
							3'd5: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end else if (Mode < 2) begin
						// EX AF,AF'
						ExchangeAF = 1'b1;
					end
				end
				8'b1101_1001: begin
					if (Mode == 3) begin
						// RETI
						MCycles = 3'b100;
						case (MCycle)
							3'd1: begin
								Set_Addr_To = aSP;
							end
							3'd2: begin
								IncDec_16 = 4'b0111;
								Set_Addr_To = aSP;
								LDZ = 1'b1;
							end
							3'd3: begin
								Jump = 1'b1;
								IncDec_16 = 4'b0111;
								//I_RETN <= '1';
								SetEI = 1'b1;
							end
							default: ;
						endcase
					end else if (Mode < 2) begin
						// EXX
						ExchangeRS = 1'b1;
					end
				end
				8'b1110_0011: begin
					if (Mode != 3) begin
						// EX (SP),HL
						MCycles = 3'b101;
						case (MCycle)
							3'd1: begin
								Set_Addr_To = aSP;
							end
							3'd2: begin
								Set_Addr_To = aSP;
								LDZ = 1'b1;
								IncDec_16 = 4'b0111;  // SP <= SP+1
							end
							3'd3: begin
								TStates = 3'b100;
								Set_BusB_To = 4'b0100;
								Set_Addr_To = aSP;
								LDW = 1'b1;
							end
							3'd4: begin
								Set_BusB_To = 4'b0101;
								Write = 1'b1;
								IncDec_16 = 4'b1111;  // SP <= SP-1
								Set_Addr_To = aSP;
							end
							3'd5: begin
								ExchangeWH = 1'b1;  // save WZ to HL
								TStates = 3'b101;
								Write = 1'b1;
							end
							default: ;
						endcase
					end
				end

				// 8 BIT ARITHMETIC AND LOGICAL GROUP
				8'b1000_0000, 8'b1000_0001, 8'b1000_0010, 8'b1000_0011, 8'b1000_0100, 8'b1000_0101, 8'b1000_0111, 8'b1000_1000,
					8'b1000_1001, 8'b1000_1010, 8'b1000_1011, 8'b1000_1100, 8'b1000_1101, 8'b1000_1111, 8'b1001_0000, 8'b1001_0001,
					8'b1001_0010, 8'b1001_0011, 8'b1001_0100, 8'b1001_0101, 8'b1001_0111, 8'b1001_1000, 8'b1001_1001, 8'b1001_1010,
					8'b1001_1011, 8'b1001_1100, 8'b1001_1101, 8'b1001_1111, 8'b1010_0000, 8'b1010_0001, 8'b1010_0010, 8'b1010_0011,
					8'b1010_0100, 8'b1010_0101, 8'b1010_0111, 8'b1010_1000, 8'b1010_1001, 8'b1010_1010, 8'b1010_1011, 8'b1010_1100,
					8'b1010_1101, 8'b1010_1111, 8'b1011_0000, 8'b1011_0001, 8'b1011_0010, 8'b1011_0011, 8'b1011_0100, 8'b1011_0101,
					8'b1011_0111, 8'b1011_1000, 8'b1011_1001, 8'b1011_1010, 8'b1011_1011, 8'b1011_1100, 8'b1011_1101,
					8'b1011_1111: begin
					// ADD A,r
					// ADC A,r
					// SUB A,r
					// SBC A,r
					// AND A,r
					// OR A,r
					// XOR A,r
					// CP A,r
					Set_BusB_To[2:0] = SSS;
					Set_BusA_To[2:0] = 3'b111;
					Read_To_Reg = 1'b1;
					Save_ALU = 1'b1;
				end
				8'b1000_0110, 8'b1000_1110, 8'b1001_0110, 8'b1001_1110, 8'b1010_0110, 8'b1010_1110, 8'b1011_0110, 8'b1011_1110: begin
					// ADD A,(HL)
					// ADC A,(HL)
					// SUB A,(HL)
					// SBC A,(HL)
					// AND A,(HL)
					// OR A,(HL)
					// XOR A,(HL)
					// CP A,(HL)
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							Set_BusB_To[2:0] = SSS;
							Set_BusA_To[2:0] = 3'b111;
						end
						default: ;
					endcase
				end
				8'b1100_0110, 8'b1100_1110, 8'b1101_0110, 8'b1101_1110, 8'b1110_0110, 8'b1110_1110, 8'b1111_0110, 8'b1111_1110: begin
					// ADD A,n
					// ADC A,n
					// SUB A,n
					// SBC A,n
					// AND A,n
					// OR A,n
					// XOR A,n
					// CP A,n
					MCycles = 3'b010;
					if (MCycle == 3'b010) begin
						Inc_PC = 1'b1;
						Read_To_Reg = 1'b1;
						Save_ALU = 1'b1;
						Set_BusB_To[2:0] = SSS;
						Set_BusA_To[2:0] = 3'b111;
					end
				end
				8'b0000_0100, 8'b0000_1100, 8'b0001_0100, 8'b0001_1100, 8'b0010_0100, 8'b0010_1100, 8'b0011_1100: begin
					// INC r
					Set_BusB_To = 4'b1010;
					Set_BusA_To[2:0] = DDD;
					Read_To_Reg = 1'b1;
					Save_ALU = 1'b1;
					PreserveC = 1'b1;
					ALU_Op = 4'b0000;
				end
				8'b0011_0100: begin
					// INC (HL)
					MCycles = 3'b011;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							TStates = 3'b100;
							Set_Addr_To = aXY;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							PreserveC = 1'b1;
							ALU_Op = 4'b0000;
							Set_BusB_To = 4'b1010;
							Set_BusA_To[2:0] = DDD;
						end
						3'd3: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0000_0101, 8'b0000_1101, 8'b0001_0101, 8'b0001_1101, 8'b0010_0101, 8'b0010_1101, 8'b0011_1101: begin
					// DEC r
					Set_BusB_To = 4'b1010;
					Set_BusA_To[2:0] = DDD;
					Read_To_Reg = 1'b1;
					Save_ALU = 1'b1;
					PreserveC = 1'b1;
					ALU_Op = 4'b0010;
				end
				8'b0011_0101: begin
					// DEC (HL)
					MCycles = 3'b011;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							TStates = 3'b100;
							Set_Addr_To = aXY;
							ALU_Op = 4'b0010;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							PreserveC = 1'b1;
							Set_BusB_To = 4'b1010;
							Set_BusA_To[2:0] = DDD;
						end
						3'd3: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end

				// GENERAL PURPOSE ARITHMETIC AND CPU CONTROL GROUPS
				8'b0010_0111: begin
					// DAA
					Set_BusA_To[2:0] = 3'b111;
					Read_To_Reg = 1'b1;
					ALU_Op = 4'b1100;
					Save_ALU = 1'b1;
				end
				8'b0010_1111: begin
					// CPL
					I_CPL = 1'b1;
				end
				8'b0011_1111: begin
					// CCF
					I_CCF = 1'b1;
				end
				8'b0011_0111: begin
					// SCF
					I_SCF = 1'b1;
				end
				8'b0000_0000: begin
					if (NMICycle) begin
						// NMI
						MCycles = 3'b011;
						case (MCycle)
							3'd1: begin
								TStates = 3'b101;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								Set_BusB_To = 4'b1101;
							end
							3'd2: begin
								Write = 1'b1;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								Set_BusB_To = 4'b1100;
							end
							3'd3: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end else if (IntCycle) begin
						// INT (IM 2)
						if (Mode == 3) begin
							MCycles = 3'b100;
							case (MCycle)
								3'd1: begin
									TStates = 3'b110;
									IncDec_16 = 4'b1111;
									Set_Addr_To = aSP;
									Set_BusB_To = 4'b1101;
								end
								3'd2: begin
									Write = 1'b1;
								end
								3'd3: begin  // GB: interrupt is acknowledged on MCycle 3
									LDZ = 1'b1;
									IncDec_16 = 4'b1111;
									Set_Addr_To = aSP;
									Set_BusB_To = 4'b1100;
								end
								3'd4: begin
									Write = 1'b1;
								end
								default: ;
							endcase
						end else begin
							MCycles = 3'b101;
							case (MCycle)
								3'd1: begin
									TStates = 3'b101;
									IncDec_16 = 4'b1111;
									Set_Addr_To = aSP;
									Set_BusB_To = 4'b1101;
								end
								3'd2: begin
									//TStates <= "100";
									Write = 1'b1;
									IncDec_16 = 4'b1111;
									Set_Addr_To = aSP;
									Set_BusB_To = 4'b1100;
								end
								3'd3: begin
									//TStates <= "100";
									Write = 1'b1;
								end
								3'd4: begin
									Inc_PC = 1'b1;
									LDZ = 1'b1;
								end
								3'd5: begin
									Jump = 1'b1;
								end
								default: ;
							endcase
						end
					// NOP
					end
				end
				8'b0111_0110: begin
					// HALT
					Halt = 1'b1;
				end
				8'b1111_0011: begin
					// DI
					SetDI = 1'b1;
				end
				8'b1111_1011: begin
					// EI
					SetEI = 1'b1;
				end

				// 16 BIT ARITHMETIC GROUP
				8'b0000_1001, 8'b0001_1001, 8'b0010_1001, 8'b0011_1001: begin
					// ADD HL,ss
					if (Mode == 3) begin
						MCycles = 3'b010;
						case (MCycle)
							3'd1: begin
								NoRead = 1'b1;
								ALU_Op = 4'b0000;
								Read_To_Reg = 1'b1;
								Save_ALU = 1'b1;
								Set_BusA_To[2:0] = 3'b101;
								case (IR[5:4])
									2'd0, 2'd1, 2'd2: begin
										Set_BusB_To[2:1] = IR[5:4];
										Set_BusB_To[0] = 1'b1;
									end
									default: begin
										Set_BusB_To = 4'b1000;
									end
								endcase
								TStates = 3'b100;
								Arith16 = 1'b1;
								SetWZ = 2'b11;
							end
							3'd2: begin
								NoRead = 1'b1;
								Read_To_Reg = 1'b1;
								Save_ALU = 1'b1;
								ALU_Op = 4'b0001;
								Set_BusA_To[2:0] = 3'b100;
								case (IR[5:4])
									2'd0, 2'd1, 2'd2: begin
										Set_BusB_To[2:1] = IR[5:4];
									end
									default: begin
										Set_BusB_To = 4'b1001;
									end
								endcase
								Arith16 = 1'b1;
							end
							default: ;
						endcase
					end else begin
						MCycles = 3'b011;
						case (MCycle)
							3'd1: begin
								No_PC = 1'b1;
							end
							3'd2: begin
								NoRead = 1'b1;
								ALU_Op = 4'b0000;
								Read_To_Reg = 1'b1;
								Save_ALU = 1'b1;
								Set_BusA_To[2:0] = 3'b101;
								case (IR[5:4])
									2'd0, 2'd1, 2'd2: begin
										Set_BusB_To[2:1] = IR[5:4];
										Set_BusB_To[0] = 1'b1;
									end
									default: begin
										Set_BusB_To = 4'b1000;
									end
								endcase
								TStates = 3'b100;
								Arith16 = 1'b1;
								SetWZ = 2'b11;
								No_PC = 1'b1;
							end
							3'd3: begin
								NoRead = 1'b1;
								Read_To_Reg = 1'b1;
								Save_ALU = 1'b1;
								ALU_Op = 4'b0001;
								Set_BusA_To[2:0] = 3'b100;
								case (IR[5:4])
									2'd0, 2'd1, 2'd2: begin
										Set_BusB_To[2:1] = IR[5:4];
									end
									default: begin
										Set_BusB_To = 4'b1001;
									end
								endcase
								Arith16 = 1'b1;
							end
							default: ;
						endcase
					end
				end
				8'b0000_0011, 8'b0001_0011, 8'b0010_0011, 8'b0011_0011: begin
					// INC ss
					if (Mode == 3) begin
						MCycles = 3'b010;
						case (MCycle)
							3'd2: begin
								IncDec_16[3:2] = 2'b01;
								IncDec_16[1:0] = DPair;
							end
							default: ;
						endcase
					end else begin
						TStates = 3'b110;
						IncDec_16[3:2] = 2'b01;
						IncDec_16[1:0] = DPair;
					end
				end
				8'b0000_1011, 8'b0001_1011, 8'b0010_1011, 8'b0011_1011: begin
					// DEC ss
					if (Mode == 3) begin
						MCycles = 3'b010;
						case (MCycle)
							3'd2: begin
								IncDec_16[3:2] = 2'b11;
								IncDec_16[1:0] = DPair;
							end
							default: ;
						endcase
					end else begin
						TStates = 3'b110;
						IncDec_16[3:2] = 2'b11;
						IncDec_16[1:0] = DPair;
					end
				end

				// ROTATE AND SHIFT GROUP
				8'b0000_0111, 8'b0001_0111, 8'b0000_1111, 8'b0001_1111: begin
					// RLCA
					// RLA
					// RRCA
					// RRA
					Set_BusA_To[2:0] = 3'b111;
					ALU_Op = 4'b1000;
					Read_To_Reg = 1'b1;
					Rot_Akku = 1'b1;
					Save_ALU = 1'b1;
				end

				// JUMP GROUP
				8'b1100_0011: begin
					// JP nn
					if (Mode == 3) begin
						MCycles = 3'b100;
					end else begin
						MCycles = 3'b011;
					end
					case (MCycle)
						3'd2: begin
							Inc_PC = 1'b1;
							LDZ = 1'b1;
						end
						3'd3: begin
							Inc_PC = 1'b1;
							Jump = 1'b1;
							if (Mode != 3) begin
								LDW = 1'b1;
							end
						end
						default: ;
					endcase
				end
				8'b1100_0010, 8'b1100_1010, 8'b1101_0010, 8'b1101_1010, 8'b1110_0010, 8'b1110_1010, 8'b1111_0010, 8'b1111_1010: begin
					if (IR[5] && Mode == 3) begin
						case (IRB[4:3])
							2'b00: begin
								// LD ($FF00+C),A
								MCycles = 3'b010;
								case (MCycle)
									3'd1: begin
										Set_Addr_To = aBC;
										Set_BusB_To = 4'b0111;
										IORQ = 1'b1;  //TH  must be earlier to be stable when address is generated
									end
									3'd2: begin
										Write = 1'b1;
									end
									default: ;
								endcase
							end
							2'b01: begin
								// LD (nn),A
								MCycles = 3'b100;
								case (MCycle)
									3'd2: begin
										Inc_PC = 1'b1;
										LDZ = 1'b1;
									end
									3'd3: begin
										Set_Addr_To = aZI;
										Inc_PC = 1'b1;
										Set_BusB_To = 4'b0111;
									end
									3'd4: begin
										Write = 1'b1;
									end
									default: ;
								endcase
							end
							2'b10: begin
								// LD A,($FF00+C)
								MCycles = 3'b010;
								case (MCycle)
									3'd1: begin
										Set_Addr_To = aBC;
										IORQ = 1'b1;  //TH  must be earlier to be stable when address is generated
									end
									3'd2: begin
										Read_To_Acc = 1'b1;
									end
									default: ;
								endcase
							end
							2'b11: begin
								// LD A,(nn)
								MCycles = 3'b100;
								case (MCycle)
									3'd2: begin
										Inc_PC = 1'b1;
										LDZ = 1'b1;
									end
									3'd3: begin
										Set_Addr_To = aZI;
										Inc_PC = 1'b1;
									end
									3'd4: begin
										Read_To_Acc = 1'b1;
									end
									default: ;
								endcase
							end
						endcase
					end else begin
						// JP cc,nn
						if (Mode == 3) begin
							MCycles = 3'b100;
						end else begin
							MCycles = 3'b011;
						end
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								LDZ = 1'b1;
							end
							3'd3: begin
								if (Mode != 3) begin
									LDW = 1'b1;
								end
								Inc_PC = 1'b1;
								if (is_cc_true(F, IR[5:3])) begin
									Jump = 1'b1;
								end else if (Mode == 3) begin
									MCycles = 3'b011;
								end
							end
							default: ;
						endcase
					end
				end
				8'b0001_1000: begin
					if (Mode != 2) begin
						// JR e
						MCycles = 3'b011;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								No_PC = 1'b1;
							end
							3'd3: begin
								NoRead = 1'b1;
								JumpE = 1'b1;
								TStates = 3'b101;
							end
							default: ;
						endcase
					end
				end
				8'b0011_1000: begin
					if (Mode != 2) begin
						// JR C,e
						MCycles = 3'b011;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								if (!F[Flag_C]) begin
									MCycles = 3'b010;
								end else begin
									No_PC = 1'b1;
								end
							end
							3'd3: begin
								NoRead = 1'b1;
								JumpE = 1'b1;
								TStates = 3'b101;
							end
							default: ;
						endcase
					end
				end
				8'b0011_0000: begin
					if (Mode != 2) begin
						// JR NC,e
						MCycles = 3'b011;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								if (F[Flag_C]) begin
									MCycles = 3'b010;
								end else begin
									No_PC = 1'b1;
								end
							end
							3'd3: begin
								NoRead = 1'b1;
								JumpE = 1'b1;
								TStates = 3'b101;
							end
							default: ;
						endcase
					end
				end
				8'b0010_1000: begin
					if (Mode != 2) begin
						// JR Z,e
						MCycles = 3'b011;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								if (!F[Flag_Z]) begin
									MCycles = 3'b010;
								end else begin
									No_PC = 1'b1;
								end
							end
							3'd3: begin
								NoRead = 1'b1;
								JumpE = 1'b1;
								TStates = 3'b101;
							end
							default: ;
						endcase
					end
				end
				8'b0010_0000: begin
					if (Mode != 2) begin
						// JR NZ,e
						MCycles = 3'b011;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								if (F[Flag_Z]) begin
									MCycles = 3'b010;
								end else begin
									No_PC = 1'b1;
								end
							end
							3'd3: begin
								NoRead = 1'b1;
								JumpE = 1'b1;
								TStates = 3'b101;
							end
							default: ;
						endcase
					end
				end
				8'b1110_1001: begin
					// JP (HL)
					JumpXY = 1'b1;
				end
				8'b0001_0000: begin
					if (Mode == 3) begin  // STOP and skip next byte
						MCycles = 3'b010;
						I_DJNZ = 1'b1;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
							end
							default: ;
						endcase
					end else if (Mode < 2) begin
						// DJNZ,e
						MCycles = 3'b011;
						case (MCycle)
							3'd1: begin
								TStates = 3'b101;
								I_DJNZ = 1'b1;
								Set_BusB_To = 4'b1010;
								Set_BusA_To[2:0] = 3'b000;
								Read_To_Reg = 1'b1;
								Save_ALU = 1'b1;
								ALU_Op = 4'b0010;
							end
							3'd2: begin
								I_DJNZ = 1'b1;
								Inc_PC = 1'b1;
								No_PC = 1'b1;
							end
							3'd3: begin
								NoRead = 1'b1;
								JumpE = 1'b1;
								TStates = 3'b101;
							end
							default: ;
						endcase
					end
				end

				// CALL AND RETURN GROUP
				8'b1100_1101: begin
					// CALL nn
					if (Mode == 3) begin
						MCycles = 3'b110;
					end else begin
						MCycles = 3'b101;
					end
					case (MCycle)
						3'd2: begin
							Inc_PC = 1'b1;
							LDZ = 1'b1;
						end
						3'd3: begin
							IncDec_16 = 4'b1111;
							Inc_PC = 1'b1;
							TStates = 3'b100;
							Set_Addr_To = aSP;
							LDW = 1'b1;
							Set_BusB_To = 4'b1101;
						end
						3'd4: begin
							Write = 1'b1;
							IncDec_16 = 4'b1111;
							Set_Addr_To = aSP;
							Set_BusB_To = 4'b1100;
						end
						3'd5: begin
							Write = 1'b1;
							Call = 1'b1;
						end
						default: ;
					endcase
				end
				8'b1100_0100, 8'b1100_1100, 8'b1101_0100, 8'b1101_1100, 8'b1110_0100, 8'b1110_1100, 8'b1111_0100, 8'b1111_1100: begin
					if (!IR[5] || Mode != 3) begin
						// CALL cc,nn
						if (Mode == 3) begin
							MCycles = 3'b110;
						end else begin
							MCycles = 3'b101;
						end
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								LDZ = 1'b1;
							end
							3'd3: begin
								Inc_PC = 1'b1;
								LDW = 1'b1;
								if (is_cc_true(F, IR[5:3])) begin
									IncDec_16 = 4'b1111;
									Set_Addr_To = aSP;
									TStates = 3'b100;
									Set_BusB_To = 4'b1101;
								end else begin
									MCycles = 3'b011;
								end
							end
							3'd4: begin
								Write = 1'b1;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								Set_BusB_To = 4'b1100;
							end
							3'd5: begin
								Write = 1'b1;
								Call = 1'b1;
							end
							default: ;
						endcase
					end
				end
				8'b1100_1001: begin
					// RET
					if (Mode == 3) begin
						MCycles = 3'b100;
						case (MCycle)
							3'd2: begin
								Set_Addr_To = aSP;
							end
							3'd3: begin
								IncDec_16 = 4'b0111;
								Set_Addr_To = aSP;
								LDZ = 1'b1;
							end
							3'd4: begin
								Jump = 1'b1;
								IncDec_16 = 4'b0111;
							end
							default: ;
						endcase
					end else begin
						MCycles = 3'b011;
						case (MCycle)
							3'd1: begin
								//TStates <= "101";
								Set_Addr_To = aSP;
							end
							3'd2: begin
								IncDec_16 = 4'b0111;
								Set_Addr_To = aSP;
								LDZ = 1'b1;
							end
							3'd3: begin
								Jump = 1'b1;
								IncDec_16 = 4'b0111;
							end
							default: ;
						endcase
					end
				end
				8'b1100_0000, 8'b1100_1000, 8'b1101_0000, 8'b1101_1000, 8'b1110_0000, 8'b1110_1000, 8'b1111_0000, 8'b1111_1000: begin
					if (IR[5] && Mode == 3) begin
						case (IRB[4:3])
							2'b00: begin
								// LD ($FF00+nn),A
								MCycles = 3'b011;
								case (MCycle)
									3'd2: begin
										Inc_PC = 1'b1;
										Set_Addr_To = aIOA;
										Set_BusB_To = 4'b0111;
									end
									3'd3: begin
										Write = 1'b1;
									end
									default: ;
								endcase
							end
							2'b01: begin
								// ADD SP,n
								MCycles = 3'b100;
								case (MCycle)
									3'd3: begin
										Inc_PC = 1'b1;
										ADDSPdd = 1'b1;
									end
									default: ;
								endcase
							end
							2'b10: begin
								// LD A,($FF00+nn)
								MCycles = 3'b011;
								case (MCycle)
									3'd2: begin
										Inc_PC = 1'b1;
										Set_Addr_To = aIOA;
									end
									3'd3: begin
										Read_To_Acc = 1'b1;
									end
									default: ;
								endcase
							end
							2'b11: begin
								// LD HL,SP+n
								MCycles = 3'b011;
								case (MCycle)
									3'd1: begin
										Inc_PC = 1'b1;
									end
									3'd2: begin
										LDHLSP = 1'b1;
										Inc_PC = 1'b1;
									end
									3'd3: begin
										LDHLSP = 1'b1;
									end
									default: ;
								endcase
							end
						endcase
					end else begin
						// RET cc
						if (Mode == 3) begin
							MCycles = 3'b101;
							case (MCycle)
								3'd2: begin
									if (is_cc_true(F, IR[5:3])) begin
										Set_Addr_To = aSP;
									end else begin
										MCycles = 3'b010;
									end
									TStates = 3'b101;
								end
								3'd3: begin
									IncDec_16 = 4'b0111;
									Set_Addr_To = aSP;
									LDZ = 1'b1;
								end
								3'd4: begin
									Jump = 1'b1;
									IncDec_16 = 4'b0111;
								end
								default: ;
							endcase
						end else begin
							MCycles = 3'b011;
							case (MCycle)
								3'd1: begin
									if (is_cc_true(F, IR[5:3])) begin
										Set_Addr_To = aSP;
									end else begin
										MCycles = 3'b001;
									end
									TStates = 3'b101;
								end
								3'd2: begin
									IncDec_16 = 4'b0111;
									Set_Addr_To = aSP;
									LDZ = 1'b1;
								end
								3'd3: begin
									Jump = 1'b1;
									IncDec_16 = 4'b0111;
								end
								default: ;
							endcase
						end
					end
				end
				8'b1100_0111, 8'b1100_1111, 8'b1101_0111, 8'b1101_1111, 8'b1110_0111, 8'b1110_1111, 8'b1111_0111, 8'b1111_1111: begin
					// RST p
					if (Mode == 3) begin
						MCycles = 3'b100;
						case (MCycle)
							3'd2: begin
								TStates = 3'b101;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								Set_BusB_To = 4'b1101;
							end
							3'd3: begin
								Write = 1'b1;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								Set_BusB_To = 4'b1100;
							end
							3'd4: begin
								Write = 1'b1;
								RstP = 1'b1;
							end
							default: ;
						endcase
					end else begin
						MCycles = 3'b011;
						case (MCycle)
							3'd1: begin
								TStates = 3'b101;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								Set_BusB_To = 4'b1101;
							end
							3'd2: begin
								Write = 1'b1;
								IncDec_16 = 4'b1111;
								Set_Addr_To = aSP;
								Set_BusB_To = 4'b1100;
							end
							3'd3: begin
								Write = 1'b1;
								RstP = 1'b1;
							end
							default: ;
						endcase
					end
				end

				// INPUT AND OUTPUT GROUP
				8'b1101_1011: begin
					if (Mode != 3) begin
						// IN A,(n)
						MCycles = 3'b011;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								Set_Addr_To = aIOA;
							end
							3'd3: begin
								Read_To_Acc = 1'b1;
								IORQ = 1'b1;
							end
							default: ;
						endcase
					end
				end
				8'b1101_0011: begin
					if (Mode != 3) begin
						// OUT (n),A
						MCycles = 3'b011;
						case (MCycle)
							3'd2: begin
								Inc_PC = 1'b1;
								Set_Addr_To = aIOA;
								Set_BusB_To = 4'b0111;
							end
							3'd3: begin
								Write = 1'b1;
								IORQ = 1'b1;
							end
							default: ;
						endcase
					end
				end

				//----------------------------------------------------------------------------
				//----------------------------------------------------------------------------
				// MULTIBYTE INSTRUCTIONS
				//----------------------------------------------------------------------------
				//----------------------------------------------------------------------------

				8'b1100_1011: begin
					if (Mode != 2) begin
						Prefix = 2'b01;
					end
				end

				8'b1110_1101: begin
					if (Mode < 2) begin
						Prefix = 2'b10;
					end
				end

				8'b1101_1101, 8'b1111_1101: begin
					if (Mode < 2) begin
						Prefix = 2'b11;
					end
				end

			endcase
		end

		2'b01: begin

			//----------------------------------------------------------------------------
			//
			//	CB prefixed instructions
			//
			//----------------------------------------------------------------------------

			Set_BusA_To[2:0] = IR[2:0];
			Set_BusB_To[2:0] = IR[2:0];

			case (IRB)
				8'b0000_0000, 8'b0000_0001, 8'b0000_0010, 8'b0000_0011, 8'b0000_0100, 8'b0000_0101, 8'b0000_0111, 8'b0001_0000,
					8'b0001_0001, 8'b0001_0010, 8'b0001_0011, 8'b0001_0100, 8'b0001_0101, 8'b0001_0111, 8'b0000_1000, 8'b0000_1001,
					8'b0000_1010, 8'b0000_1011, 8'b0000_1100, 8'b0000_1101, 8'b0000_1111, 8'b0001_1000, 8'b0001_1001, 8'b0001_1010,
					8'b0001_1011, 8'b0001_1100, 8'b0001_1101, 8'b0001_1111, 8'b0010_0000, 8'b0010_0001, 8'b0010_0010, 8'b0010_0011,
					8'b0010_0100, 8'b0010_0101, 8'b0010_0111, 8'b0010_1000, 8'b0010_1001, 8'b0010_1010, 8'b0010_1011, 8'b0010_1100,
					8'b0010_1101, 8'b0010_1111, 8'b0011_0000, 8'b0011_0001, 8'b0011_0010, 8'b0011_0011, 8'b0011_0100, 8'b0011_0101,
					8'b0011_0111, 8'b0011_1000, 8'b0011_1001, 8'b0011_1010, 8'b0011_1011, 8'b0011_1100, 8'b0011_1101,
					8'b0011_1111: begin
					// RLC r
					// RL r
					// RRC r
					// RR r
					// SLA r
					// SRA r
					// SRL r
					// SLL r (Undocumented) / SWAP r
					if (XY_State == 2'b00) begin
						if (MCycle == 3'b001) begin
							ALU_Op = 4'b1000;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
						end
					end else begin
						// R/S (IX+d),Reg, undocumented
						MCycles = 3'b011;
						XYbit_undoc = 1'b1;
						case (MCycle)
							3'd1, 3'd7: begin
								Set_Addr_To = aXY;
							end
							3'd2: begin
								ALU_Op = 4'b1000;
								Read_To_Reg = 1'b1;
								Save_ALU = 1'b1;
								Set_Addr_To = aXY;
								TStates = 3'b100;
							end
							3'd3: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end
				end

				8'b0000_0110, 8'b0001_0110, 8'b0000_1110, 8'b0001_1110, 8'b0010_1110, 8'b0011_1110, 8'b0010_0110, 8'b0011_0110: begin
					// RLC (HL)
					// RL (HL)
					// RRC (HL)
					// RR (HL)
					// SRA (HL)
					// SRL (HL)
					// SLA (HL)
					// SLL (HL) (Undocumented) / SWAP (HL)
					MCycles = 3'b011;
					case (MCycle)
						3'd1, 3'd7: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							ALU_Op = 4'b1000;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							Set_Addr_To = aXY;
							TStates = 3'b100;
						end
						3'd3: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0100_0000, 8'b0100_0001, 8'b0100_0010, 8'b0100_0011, 8'b0100_0100, 8'b0100_0101, 8'b0100_0111, 8'b0100_1000,
					8'b0100_1001, 8'b0100_1010, 8'b0100_1011, 8'b0100_1100, 8'b0100_1101, 8'b0100_1111, 8'b0101_0000, 8'b0101_0001,
					8'b0101_0010, 8'b0101_0011, 8'b0101_0100, 8'b0101_0101, 8'b0101_0111, 8'b0101_1000, 8'b0101_1001, 8'b0101_1010,
					8'b0101_1011, 8'b0101_1100, 8'b0101_1101, 8'b0101_1111, 8'b0110_0000, 8'b0110_0001, 8'b0110_0010, 8'b0110_0011,
					8'b0110_0100, 8'b0110_0101, 8'b0110_0111, 8'b0110_1000, 8'b0110_1001, 8'b0110_1010, 8'b0110_1011, 8'b0110_1100,
					8'b0110_1101, 8'b0110_1111, 8'b0111_0000, 8'b0111_0001, 8'b0111_0010, 8'b0111_0011, 8'b0111_0100, 8'b0111_0101,
					8'b0111_0111, 8'b0111_1000, 8'b0111_1001, 8'b0111_1010, 8'b0111_1011, 8'b0111_1100, 8'b0111_1101,
					8'b0111_1111: begin
					// BIT b,r
					if (XY_State == 2'b00) begin
						if (MCycle == 3'b001) begin
							Set_BusB_To[2:0] = IR[2:0];
							ALU_Op = 4'b1001;
						end
					end else begin
						// BIT b,(IX+d), undocumented
						MCycles = 3'b010;
						XYbit_undoc = 1'b1;
						case (MCycle)
							3'd1, 3'd7: begin
								Set_Addr_To = aXY;
							end
							3'd2: begin
								ALU_Op = 4'b1001;
								TStates = 3'b100;
							end
							default: ;
						endcase
					end
				end

				8'b0100_0110, 8'b0100_1110, 8'b0101_0110, 8'b0101_1110, 8'b0110_0110, 8'b0110_1110, 8'b0111_0110, 8'b0111_1110: begin
					// BIT b,(HL)
					MCycles = 3'b010;
					case (MCycle)
						3'd1, 3'd7: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							ALU_Op = 4'b1001;
							TStates = 3'b100;
						end
						default: ;
					endcase
				end
				8'b1100_0000, 8'b1100_0001, 8'b1100_0010, 8'b1100_0011, 8'b1100_0100, 8'b1100_0101, 8'b1100_0111, 8'b1100_1000,
					8'b1100_1001, 8'b1100_1010, 8'b1100_1011, 8'b1100_1100, 8'b1100_1101, 8'b1100_1111, 8'b1101_0000, 8'b1101_0001,
					8'b1101_0010, 8'b1101_0011, 8'b1101_0100, 8'b1101_0101, 8'b1101_0111, 8'b1101_1000, 8'b1101_1001, 8'b1101_1010,
					8'b1101_1011, 8'b1101_1100, 8'b1101_1101, 8'b1101_1111, 8'b1110_0000, 8'b1110_0001, 8'b1110_0010, 8'b1110_0011,
					8'b1110_0100, 8'b1110_0101, 8'b1110_0111, 8'b1110_1000, 8'b1110_1001, 8'b1110_1010, 8'b1110_1011, 8'b1110_1100,
					8'b1110_1101, 8'b1110_1111, 8'b1111_0000, 8'b1111_0001, 8'b1111_0010, 8'b1111_0011, 8'b1111_0100, 8'b1111_0101,
					8'b1111_0111, 8'b1111_1000, 8'b1111_1001, 8'b1111_1010, 8'b1111_1011, 8'b1111_1100, 8'b1111_1101,
					8'b1111_1111: begin
					// SET b,r
					if (XY_State == 2'b00) begin
						if (MCycle == 3'b001) begin
							ALU_Op = 4'b1010;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
						end
					end else begin
						// SET b,(IX+d),Reg, undocumented
						MCycles = 3'b011;
						XYbit_undoc = 1'b1;
						case (MCycle)
							3'd1, 3'd7: begin
								Set_Addr_To = aXY;
							end
							3'd2: begin
								ALU_Op = 4'b1010;
								Read_To_Reg = 1'b1;
								Save_ALU = 1'b1;
								Set_Addr_To = aXY;
								TStates = 3'b100;
							end
							3'd3: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end
				end

				8'b1100_0110, 8'b1100_1110, 8'b1101_0110, 8'b1101_1110, 8'b1110_0110, 8'b1110_1110, 8'b1111_0110, 8'b1111_1110: begin
					// SET b,(HL)
					MCycles = 3'b011;
					case (MCycle)
						3'd1, 3'd7: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							ALU_Op = 4'b1010;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							Set_Addr_To = aXY;
							TStates = 3'b100;
						end
						3'd3: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b1000_0000, 8'b1000_0001, 8'b1000_0010, 8'b1000_0011, 8'b1000_0100, 8'b1000_0101, 8'b1000_0111, 8'b1000_1000,
					8'b1000_1001, 8'b1000_1010, 8'b1000_1011, 8'b1000_1100, 8'b1000_1101, 8'b1000_1111, 8'b1001_0000, 8'b1001_0001,
					8'b1001_0010, 8'b1001_0011, 8'b1001_0100, 8'b1001_0101, 8'b1001_0111, 8'b1001_1000, 8'b1001_1001, 8'b1001_1010,
					8'b1001_1011, 8'b1001_1100, 8'b1001_1101, 8'b1001_1111, 8'b1010_0000, 8'b1010_0001, 8'b1010_0010, 8'b1010_0011,
					8'b1010_0100, 8'b1010_0101, 8'b1010_0111, 8'b1010_1000, 8'b1010_1001, 8'b1010_1010, 8'b1010_1011, 8'b1010_1100,
					8'b1010_1101, 8'b1010_1111, 8'b1011_0000, 8'b1011_0001, 8'b1011_0010, 8'b1011_0011, 8'b1011_0100, 8'b1011_0101,
					8'b1011_0111, 8'b1011_1000, 8'b1011_1001, 8'b1011_1010, 8'b1011_1011, 8'b1011_1100, 8'b1011_1101,
					8'b1011_1111: begin
					// RES b,r
					if (XY_State == 2'b00) begin
						if (MCycle == 3'b001) begin
							ALU_Op = 4'b1011;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
						end
					end else begin
						// RES b,(IX+d),Reg, undocumented
						MCycles = 3'b011;
						XYbit_undoc = 1'b1;
						case (MCycle)
							3'd1, 3'd7: begin
								Set_Addr_To = aXY;
							end
							3'd2: begin
								ALU_Op = 4'b1011;
								Read_To_Reg = 1'b1;
								Save_ALU = 1'b1;
								Set_Addr_To = aXY;
								TStates = 3'b100;
							end
							3'd3: begin
								Write = 1'b1;
							end
							default: ;
						endcase
					end
				end

				8'b1000_0110, 8'b1000_1110, 8'b1001_0110, 8'b1001_1110, 8'b1010_0110, 8'b1010_1110, 8'b1011_0110, 8'b1011_1110: begin
					// RES b,(HL)
					MCycles = 3'b011;
					case (MCycle)
						3'd1, 3'd7: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							ALU_Op = 4'b1011;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							Set_Addr_To = aXY;
							TStates = 3'b100;
						end
						3'd3: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
			endcase
		end

		default: begin

			//----------------------------------------------------------------------------
			//
			//	ED prefixed instructions
			//
			//----------------------------------------------------------------------------

			case (IRB)
				8'b0000_0000, 8'b0000_0001, 8'b0000_0010, 8'b0000_0011, 8'b0000_0100, 8'b0000_0101, 8'b0000_0110, 8'b0000_0111,
					8'b0000_1000, 8'b0000_1001, 8'b0000_1010, 8'b0000_1011, 8'b0000_1100, 8'b0000_1101, 8'b0000_1110, 8'b0000_1111,
					8'b0001_0000, 8'b0001_0001, 8'b0001_0010, 8'b0001_0011, 8'b0001_0100, 8'b0001_0101, 8'b0001_0110, 8'b0001_0111,
					8'b0001_1000, 8'b0001_1001, 8'b0001_1010, 8'b0001_1011, 8'b0001_1100, 8'b0001_1101, 8'b0001_1110, 8'b0001_1111,
					8'b0010_0000, 8'b0010_0001, 8'b0010_0010, 8'b0010_0011, 8'b0010_0100, 8'b0010_0101, 8'b0010_0110, 8'b0010_0111,
					8'b0010_1000, 8'b0010_1001, 8'b0010_1010, 8'b0010_1011, 8'b0010_1100, 8'b0010_1101, 8'b0010_1110, 8'b0010_1111,
					8'b0011_0000, 8'b0011_0001, 8'b0011_0010, 8'b0011_0011, 8'b0011_0100, 8'b0011_0101, 8'b0011_0110, 8'b0011_0111,
					8'b0011_1000, 8'b0011_1001, 8'b0011_1010, 8'b0011_1011, 8'b0011_1100, 8'b0011_1101, 8'b0011_1110, 8'b0011_1111,
					8'b1000_0000, 8'b1000_0001, 8'b1000_0010, 8'b1000_0011, 8'b1000_0100, 8'b1000_0101, 8'b1000_0110, 8'b1000_0111,
					8'b1000_1000, 8'b1000_1001, 8'b1000_1010, 8'b1000_1011, 8'b1000_1100, 8'b1000_1101, 8'b1000_1110, 8'b1000_1111,
					8'b1001_0000, 8'b1001_0001, 8'b1001_0010, 8'b1001_0011, 8'b1001_0100, 8'b1001_0101, 8'b1001_0110, 8'b1001_0111,
					8'b1001_1000, 8'b1001_1001, 8'b1001_1010, 8'b1001_1011, 8'b1001_1100, 8'b1001_1101, 8'b1001_1110, 8'b1001_1111,
					8'b1010_0100, 8'b1010_0101, 8'b1010_0110, 8'b1010_0111, 8'b1010_1100, 8'b1010_1101, 8'b1010_1110, 8'b1010_1111,
					8'b1011_0100, 8'b1011_0101, 8'b1011_0110, 8'b1011_0111, 8'b1011_1100, 8'b1011_1101, 8'b1011_1110, 8'b1011_1111,
					8'b1100_0000, 8'b1100_0010, 8'b1100_0100, 8'b1100_0101, 8'b1100_0110, 8'b1100_0111, 8'b1100_1000, 8'b1100_1010,
					8'b1100_1011, 8'b1100_1100, 8'b1100_1101, 8'b1100_1110, 8'b1100_1111, 8'b1101_0000, 8'b1101_0010, 8'b1101_0011,
					8'b1101_0100, 8'b1101_0101, 8'b1101_0110, 8'b1101_0111, 8'b1101_1000, 8'b1101_1010, 8'b1101_1011, 8'b1101_1100,
					8'b1101_1101, 8'b1101_1110, 8'b1101_1111, 8'b1110_0000, 8'b1110_0001, 8'b1110_0010, 8'b1110_0011, 8'b1110_0100,
					8'b1110_0101, 8'b1110_0110, 8'b1110_0111, 8'b1110_1000, 8'b1110_1001, 8'b1110_1010, 8'b1110_1011, 8'b1110_1100,
					8'b1110_1101, 8'b1110_1110, 8'b1110_1111, 8'b1111_0000, 8'b1111_0001, 8'b1111_0010, 8'b1111_0100, 8'b1111_0101,
					8'b1111_0110, 8'b1111_0111, 8'b1111_1000, 8'b1111_1001, 8'b1111_1010, 8'b1111_1011, 8'b1111_1100, 8'b1111_1101,
					8'b1111_1110, 8'b1111_1111: ;
				// NOP, undocumented
				8'b0111_0111, 8'b0111_1111: ;
				// NOP, undocumented
				// 8 BIT LOAD GROUP
				8'b0101_0111: begin
					// LD A,I
					Special_LD = 3'b100;
					TStates = 3'b101;
				end
				8'b0101_1111: begin
					// LD A,R
					Special_LD = 3'b101;
					TStates = 3'b101;
				end
				8'b0100_0111: begin
					// LD I,A
					Special_LD = 3'b110;
					TStates = 3'b101;
				end
				8'b0100_1111: begin
					// LD R,A
					Special_LD = 3'b111;
					TStates = 3'b101;
				end
				// 16 BIT LOAD GROUP
				8'b0100_1011, 8'b0101_1011, 8'b0110_1011, 8'b0111_1011: begin
					// LD dd,(nn)
					MCycles = 3'b101;
					case (MCycle)
						3'd2: begin
							Inc_PC = 1'b1;
							LDZ = 1'b1;
						end
						3'd3: begin
							Set_Addr_To = aZI;
							Inc_PC = 1'b1;
							LDW = 1'b1;
						end
						3'd4: begin
							Read_To_Reg = 1'b1;
							if (IR[5:4] == 2'b11) begin
								Set_BusA_To = 4'b1000;
							end else begin
								Set_BusA_To[2:1] = IR[5:4];
								Set_BusA_To[0] = 1'b1;
							end
							Inc_WZ = 1'b1;
							Set_Addr_To = aZI;
						end
						3'd5: begin
							Read_To_Reg = 1'b1;
							if (IR[5:4] == 2'b11) begin
								Set_BusA_To = 4'b1001;
							end else begin
								Set_BusA_To[2:1] = IR[5:4];
								Set_BusA_To[0] = 1'b0;
							end
						end
						default: ;
					endcase
				end
				8'b0100_0011, 8'b0101_0011, 8'b0110_0011, 8'b0111_0011: begin
					// LD (nn),dd
					MCycles = 3'b101;
					case (MCycle)
						3'd2: begin
							Inc_PC = 1'b1;
							LDZ = 1'b1;
						end
						3'd3: begin
							Set_Addr_To = aZI;
							Inc_PC = 1'b1;
							LDW = 1'b1;
							if (IR[5:4] == 2'b11) begin
								Set_BusB_To = 4'b1000;
							end else begin
								Set_BusB_To[2:1] = IR[5:4];
								Set_BusB_To[0] = 1'b1;
								Set_BusB_To[3] = 1'b0;
							end
						end
						3'd4: begin
							Inc_WZ = 1'b1;
							Set_Addr_To = aZI;
							Write = 1'b1;
							if (IR[5:4] == 2'b11) begin
								Set_BusB_To = 4'b1001;
							end else begin
								Set_BusB_To[2:1] = IR[5:4];
								Set_BusB_To[0] = 1'b0;
								Set_BusB_To[3] = 1'b0;
							end
						end
						3'd5: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b1010_0000, 8'b1010_1000, 8'b1011_0000, 8'b1011_1000: begin
					// LDI, LDD, LDIR, LDDR
					MCycles = 3'b100;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
							IncDec_16 = 4'b1100;  // BC
						end
						3'd2: begin
							Set_BusB_To = 4'b0110;
							Set_BusA_To[2:0] = 3'b111;
							ALU_Op = 4'b0000;
							Set_Addr_To = aDE;
							if (!IR[3]) begin
								IncDec_16 = 4'b0110;  // IX
							end else begin
								IncDec_16 = 4'b1110;
							end
						end
						3'd3: begin
							I_BT = 1'b1;
							TStates = 3'b101;
							Write = 1'b1;
							if (!IR[3]) begin
								IncDec_16 = 4'b0101;  // DE
							end else begin
								IncDec_16 = 4'b1101;
							end
							No_PC = 1'b1;
						end
						3'd4: begin
							NoRead = 1'b1;
							TStates = 3'b101;
						end
						default: ;
					endcase
				end
				8'b1010_0001, 8'b1010_1001, 8'b1011_0001, 8'b1011_1001: begin
					// CPI, CPD, CPIR, CPDR
					MCycles = 3'b100;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
							IncDec_16 = 4'b1100;  // BC
						end
						3'd2: begin
							Set_BusB_To = 4'b0110;
							Set_BusA_To[2:0] = 3'b111;
							ALU_Op = 4'b0111;
							Save_ALU = 1'b1;
							PreserveC = 1'b1;
							if (!IR[3]) begin
								IncDec_16 = 4'b0110;
							end else begin
								IncDec_16 = 4'b1110;
							end
							No_PC = 1'b1;
						end
						3'd3: begin
							NoRead = 1'b1;
							I_BC = 1'b1;
							TStates = 3'b101;
							No_PC = 1'b1;
						end
						3'd4: begin
							NoRead = 1'b1;
							TStates = 3'b101;
						end
						default: ;
					endcase
				end
				8'b0100_0100, 8'b0100_1100, 8'b0101_0100, 8'b0101_1100, 8'b0110_0100, 8'b0110_1100, 8'b0111_0100, 8'b0111_1100: begin
					// NEG
					ALU_Op = 4'b0010;
					Set_BusB_To = 4'b0111;
					Set_BusA_To = 4'b1010;
					Read_To_Acc = 1'b1;
					Save_ALU = 1'b1;
				end
				8'b0100_0110, 8'b0100_1110, 8'b0110_0110, 8'b0110_1110: begin
					// IM 0
					IMode = 2'b00;
				end
				8'b0101_0110, 8'b0111_0110: begin
					// IM 1
					IMode = 2'b01;
				end
				8'b0101_1110, 8'b0111_1110: begin
					// IM 2
					IMode = 2'b10;
				end
				// 16 bit arithmetic
				8'b0100_1010, 8'b0101_1010, 8'b0110_1010, 8'b0111_1010: begin
					// ADC HL,ss
					MCycles = 3'b011;
					case (MCycle)
						3'd1: begin
							No_PC = 1'b1;
						end
						3'd2: begin
							NoRead = 1'b1;
							ALU_Op = 4'b0001;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							Set_BusA_To[2:0] = 3'b101;
							case (IR[5:4])
								2'd0, 2'd1, 2'd2: begin
									Set_BusB_To[2:1] = IR[5:4];
									Set_BusB_To[0] = 1'b1;
								end
								default: begin
									Set_BusB_To = 4'b1000;
								end
							endcase
							TStates = 3'b100;
							SetWZ = 2'b11;
							No_PC = 1'b1;
						end
						3'd3: begin
							NoRead = 1'b1;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							ALU_Op = 4'b0001;
							Set_BusA_To[2:0] = 3'b100;
							case (IR[5:4])
								2'd0, 2'd1, 2'd2: begin
									Set_BusB_To[2:1] = IR[5:4];
									Set_BusB_To[0] = 1'b0;
								end
								default: begin
									Set_BusB_To = 4'b1001;
								end
							endcase
						end
						default: ;
					endcase
				end
				8'b0100_0010, 8'b0101_0010, 8'b0110_0010, 8'b0111_0010: begin
					// SBC HL,ss
					MCycles = 3'b011;
					case (MCycle)
						3'd1: begin
							No_PC = 1'b1;
						end
						3'd2: begin
							NoRead = 1'b1;
							ALU_Op = 4'b0011;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							Set_BusA_To[2:0] = 3'b101;
							case (IR[5:4])
								2'd0, 2'd1, 2'd2: begin
									Set_BusB_To[2:1] = IR[5:4];
									Set_BusB_To[0] = 1'b1;
								end
								default: begin
									Set_BusB_To = 4'b1000;
								end
							endcase
							TStates = 3'b100;
							SetWZ = 2'b11;
							No_PC = 1'b1;
						end
						3'd3: begin
							NoRead = 1'b1;
							ALU_Op = 4'b0011;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							Set_BusA_To[2:0] = 3'b100;
							case (IR[5:4])
								2'd0, 2'd1, 2'd2: begin
									Set_BusB_To[2:1] = IR[5:4];
								end
								default: begin
									Set_BusB_To = 4'b1001;
								end
							endcase
						end
						default: ;
					endcase
				end
				8'b0110_1111: begin
					// RLD -- Read in M2, not M3! fixed by Sorgelig
					MCycles = 3'b100;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							Read_To_Reg = 1'b1;
							Set_BusB_To[2:0] = 3'b110;
							Set_BusA_To[2:0] = 3'b111;
							ALU_Op = 4'b1101;
							Save_ALU = 1'b1;
							No_PC = 1'b1;
						end
						3'd3: begin
							TStates = 3'b100;
							I_RLD = 1'b1;
							NoRead = 1'b1;
							Set_Addr_To = aXY;
						end
						3'd4: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0110_0111: begin
					// RRD -- Read in M2, not M3! fixed by Sorgelig
					MCycles = 3'b100;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aXY;
						end
						3'd2: begin
							Read_To_Reg = 1'b1;
							Set_BusB_To[2:0] = 3'b110;
							Set_BusA_To[2:0] = 3'b111;
							ALU_Op = 4'b1110;
							Save_ALU = 1'b1;
							No_PC = 1'b1;
						end
						3'd3: begin
							TStates = 3'b100;
							I_RRD = 1'b1;
							NoRead = 1'b1;
							Set_Addr_To = aXY;
						end
						3'd4: begin
							Write = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0100_0101, 8'b0100_1101, 8'b0101_0101, 8'b0101_1101, 8'b0110_0101, 8'b0110_1101, 8'b0111_0101, 8'b0111_1101: begin
					// RETI/RETN
					MCycles = 3'b011;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aSP;
						end
						3'd2: begin
							IncDec_16 = 4'b0111;
							Set_Addr_To = aSP;
							LDZ = 1'b1;
						end
						3'd3: begin
							Jump = 1'b1;
							IncDec_16 = 4'b0111;
							LDW = 1'b1;
							I_RETN = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0100_0000, 8'b0100_1000, 8'b0101_0000, 8'b0101_1000, 8'b0110_0000, 8'b0110_1000, 8'b0111_0000, 8'b0111_1000: begin
					// IN r,(C)
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aBC;
							SetWZ = 2'b01;
						end
						3'd2: begin
							IORQ = 1'b1;
							if (IR[5:3] != 3'b110) begin
								Read_To_Reg = 1'b1;
								Set_BusA_To[2:0] = IR[5:3];
							end
							I_INRC = 1'b1;
						end
						default: ;
					endcase
				end
				8'b0100_0001, 8'b0100_1001, 8'b0101_0001, 8'b0101_1001, 8'b0110_0001, 8'b0110_1001, 8'b0111_0001, 8'b0111_1001: begin
					// OUT (C),r
					// OUT (C),0
					MCycles = 3'b010;
					case (MCycle)
						3'd1: begin
							Set_Addr_To = aBC;
							SetWZ = 2'b01;
							Set_BusB_To[2:0] = IR[5:3];
							if (IR[5:3] == 3'b110) begin
								Set_BusB_To[3] = 1'b1;
							end
						end
						3'd2: begin
							Write = 1'b1;
							IORQ = 1'b1;
						end
						default: ;
					endcase
				end
				8'b1010_0010, 8'b1010_1010, 8'b1011_0010, 8'b1011_1010: begin
					// INI, IND, INIR, INDR
					MCycles = 3'b100;
					case (MCycle)
						3'd1: begin
							TStates = 3'b101;
							Set_Addr_To = aBC;
							Set_BusB_To = 4'b1010;
							Set_BusA_To = 4'b0000;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							ALU_Op = 4'b0010;
							SetWZ = 2'b11;
							IncDec_16[3] = IR[3];
						end
						3'd2: begin
							IORQ = 1'b1;
							Set_BusB_To = 4'b0110;
							Set_Addr_To = aXY;
						end
						3'd3: begin
							if (!IR[3]) begin
								IncDec_16 = 4'b0110;
							end else begin
								IncDec_16 = 4'b1110;
							end
							Write = 1'b1;
							I_BTR = 1'b1;
						end
						3'd4: begin
							NoRead = 1'b1;
							TStates = 3'b101;
						end
						default: ;
					endcase
				end
				8'b1010_0011, 8'b1010_1011, 8'b1011_0011, 8'b1011_1011: begin
					// OUTI, OUTD, OTIR, OTDR
					MCycles = 3'b100;
					case (MCycle)
						3'd1: begin
							TStates = 3'b101;
							Set_Addr_To = aXY;
							Set_BusB_To = 4'b1010;
							Set_BusA_To = 4'b0000;
							Read_To_Reg = 1'b1;
							Save_ALU = 1'b1;
							ALU_Op = 4'b0010;
						end
						3'd2: begin
							Set_BusB_To = 4'b0110;
							Set_Addr_To = aBC;
							SetWZ = 2'b11;
							IncDec_16[3] = IR[3];
						end
						3'd3: begin
							if (!IR[3]) begin
								IncDec_16 = 4'b0110;
							end else begin
								IncDec_16 = 4'b1110;
							end
							IORQ = 1'b1;
							Write = 1'b1;
							I_BTR = 1'b1;
						end
						3'd4: begin
							NoRead = 1'b1;
							TStates = 3'b101;
						end
						default: ;
					endcase
				end
				8'b1100_0001, 8'b1100_1001, 8'b1101_0001, 8'b1101_1001: begin
					//R800 MULUB
					if (R800_mode) begin
						MCycles = 3'b010;
						case (MCycle)
							3'd1: begin
								NoRead = 1'b1;
								I_MULUB = 1'b1;
								Set_BusB_To[2:0] = IR[5:3];
								Set_BusB_To[3] = 1'b0;
							end
							3'd2: begin
								NoRead = 1'b1;
								I_MULU = 1'b1;
								Set_BusA_To[2:0] = 3'b100;
							end
							default: ;
						endcase
					end
				end
				8'b1100_0011, 8'b1111_0011: begin
					//R800 MULUW
					if (R800_mode) begin
						MCycles = 3'b010;
						case (MCycle)
							3'd1: begin
								NoRead = 1'b1;
								if (DPair == 2'b11) begin
									Set_BusB_To[3:0] = 4'b1000;
								end else begin
									Set_BusB_To[2:1] = DPair;
									Set_BusB_To[0] = 1'b0;
									Set_BusB_To[3] = 1'b0;
								end
								Set_BusA_To[2:0] = 3'b100;
							end
							3'd2: begin
								TStates = 3'b101;
								NoRead = 1'b1;
								I_MULU = 1'b1;
								Set_BusA_To[2:0] = 3'b100;
							end
							default: ;
						endcase
					end
				end
			endcase
		end

	endcase

	if (Mode == 1) begin
		if (MCycle == 3'b001) begin
			//				TStates <= "100";
		end else begin
			TStates = 3'b011;
		end
	end

	if (Mode == 3) begin
		if (MCycle == 3'b001) begin
			//				TStates <= "100";
		end else begin
			TStates = 3'b100;
		end
	end

	if (Mode < 2) begin
		if (MCycle == 3'b110) begin
			Inc_PC = 1'b1;
			if (Mode == 1) begin
				Set_Addr_To = aXY;
				TStates = 3'b100;
				Set_BusB_To[2:0] = SSS;
				Set_BusB_To[3] = 1'b0;
			end
			if (IRB == 8'b0011_0110 || IRB == 8'b1100_1011) begin
				Set_Addr_To = aNone;
			end
			if (!(IRB == 8'b0011_0110 || ISet == 2'b01)) begin
				No_PC = 1'b1;
			end
		end
		if (MCycle == 3'b111) begin
			if (Mode == 0) begin
				TStates = 3'b101;
			end
			if (ISet != 2'b01) begin
				Set_Addr_To = aXY;
			end
			Set_BusB_To[2:0] = SSS;
			Set_BusB_To[3] = 1'b0;
			if (IRB == 8'b0011_0110 || ISet == 2'b01) begin
				// LD (HL),n
				Inc_PC = 1'b1;
			end else begin
				NoRead = 1'b1;
			end
		end
	end
end

endmodule
