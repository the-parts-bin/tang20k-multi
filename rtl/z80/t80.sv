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
// Ver 301 parity flag is just parity for 8080, also overflow for Z80, by Sean Riddle
// Ver 300 started tidyup.
//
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
//      0210 : Fixed wait and halt
//      0211 : Fixed Refresh addition and IM 1
//      0214 : Fixed mostly flags, only the block instructions now fail the zex regression test
//      0232 : Removed refresh address output for Mode > 1 and added DJNZ M1_n fix by Mike Johnson
//      0235 : Added clock enable and IM 2 fix by Mike Johnson
//      0237 : Changed 8080 I/O address output, added IntE output
//      0238 : Fixed (IX/IY+d) timing and 16 bit ADC and SBC zero flag
//      0240 : Added interrupt ack fix by Mike Johnson, changed (IX/IY+d) timing and changed flags in GB mode
//      0242 : Added I/O wait, fixed refresh address, moved some registers to RAM
//      0247 : Fixed bus req/ack cycle
//      0250 : Added R800 Multiplier by TobiFlex 2017.10.15
//

module T80
	import T80_Pack::*;
#(
	parameter int Mode = 0,  // 0 => Z80, 1 => Fast Z80, 2 => 8080, 3 => GB
	parameter int IOWait = 0,  // 0 => Single cycle I/O, 1 => Std I/O cycle
	parameter int Flag_C = 0,
	parameter int Flag_N = 1,
	parameter int Flag_P = 2,
	parameter int Flag_X = 3,
	parameter int Flag_H = 4,
	parameter int Flag_Y = 5,
	parameter int Flag_Z = 6,
	parameter int Flag_S = 7
) (
	input  logic RESET_n,
	input  logic CLK_n,
	input  logic CEN,
	input  logic WAIT_n,
	input  logic INT_n,
	input  logic NMI_n,
	input  logic BUSRQ_n,
	output logic M1_n,
	output logic IORQ,
	output logic NoRead,
	output logic Write,
	output logic RFSH_n,
	output logic HALT_n,
	output logic BUSAK_n,
	output logic [15:0] A,
	input  logic [7:0] DInst,
	input  logic [7:0] DI,
	output logic [7:0] DO,
	output logic [2:0] MC,
	output logic [2:0] TS,
	output logic IntCycle_n,
	output logic IntE,
	output logic Stop,
	input  logic R800_mode,
	input  logic out0  // 0 => OUT(C),0, 1 => OUT(C),255
);

// Registers
logic [7:0] ACC;
logic [7:0] F;
logic [7:0] Ap;
logic [7:0] Fp;
logic [7:0] I;
logic [7:0] R;
logic [15:0] SP;
logic [15:0] PC;

logic [7:0] RegDIH;
logic [7:0] RegDIL;
logic [15:0] RegBusA;
logic [15:0] RegBusB;
logic [15:0] RegBusC;
logic [2:0] RegAddrA_r;
logic [2:0] RegAddrA;
logic [2:0] RegAddrB_r;
logic [2:0] RegAddrB;
logic [2:0] RegAddrC;
logic RegWEH;
logic RegWEL;
logic Alternate;

// Help Registers
logic [15:0] WZ;  // MEMPTR register
logic [15:0] TmpAddr2;  // Temporary address register
logic [7:0] IR;  // Instruction register
logic [1:0] ISet;  // Instruction set selector
logic [15:0] RegBusA_r;
logic [31:0] MULU_Prod32;
logic [31:0] MULU_tmp;
logic [15:0] MULU_Fakt1;

logic signed [15:0] ID16;
logic [7:0] Save_Mux;

logic [2:0] TState;
logic [2:0] MCycle;
logic IntE_FF1;
logic IntE_FF2;
logic Halt_FF;
logic BusReq_s = 1'b0;
logic BusAck = 1'b0;
logic ClkEn;
logic NMI_s;
logic [1:0] IStatus;

logic [7:0] DI_Reg;
logic T_Res;
logic [1:0] XY_State;
logic [2:0] Pre_XY_F_M;
logic NextIs_XY_Fetch;
logic XY_Ind;
logic No_BTR;
logic BTR_r;
logic BTR_r2;
logic Auto_Wait;
logic Auto_Wait_t1;
logic Auto_Wait_t2;
logic IncDecZ;
logic [7:0] last_B;

// Q register for Zilog SCF/CCF undocumented flag behavior
// Captures F[5,3] (YF,XF) after flag-modifying instructions
logic [7:0] Q_reg;
logic [7:0] F_last;

// ALU signals
logic [7:0] BusB;
logic [7:0] BusA;
logic [7:0] ALU_Q;
logic [7:0] F_Out;

// Registered micro code outputs
logic [4:0] Read_To_Reg_r;
logic Arith16_r;
logic Z16_r;
logic [3:0] ALU_Op_r;
logic Save_ALU_r;
logic PreserveC_r;
logic [2:0] MCycles;

// Micro code outputs
logic [2:0] MCycles_d;
logic [2:0] TStates;
logic IntCycle;
logic NMICycle;
logic Inc_PC;
logic Inc_WZ;
logic [3:0] IncDec_16;
logic [1:0] Prefix;
logic Read_To_Acc;
logic Read_To_Reg;
logic [3:0] Set_BusB_To;
logic [3:0] Set_BusA_To;
logic [3:0] ALU_Op;
logic Save_ALU;
logic Rot_Akku;
logic PreserveC;
logic Arith16;
logic [2:0] Set_Addr_To;
logic Jump;
logic JumpE;
logic JumpXY;
logic Call;
logic RstP;
logic LDZ;
logic LDW;
logic LDSPHL;
logic LDHLSP;
logic ADDSPdd;
logic IORQ_i;
logic [2:0] Special_LD;
logic ExchangeDH;
logic ExchangeRp;
logic ExchangeAF;
logic ExchangeRS;
logic ExchangeWH;
logic I_DJNZ;
logic I_CPL;
logic I_CCF;
logic I_SCF;
logic I_RETN;
logic I_BT;
logic I_BC;
logic I_BTR;
logic I_RLD;
logic I_RRD;
logic I_RXDD;
logic I_INRC;
logic I_MULUB;
logic I_MULU;
logic [1:0] SetWZ;
logic SetDI;
logic SetEI;
logic [1:0] IMode;
logic Halt;
logic XYbit_undoc;
logic No_PC;



T80_MCode #(.Mode(Mode), .Flag_C(Flag_C), .Flag_N(Flag_N), .Flag_P(Flag_P), .Flag_X(Flag_X), .Flag_H(Flag_H),
	.Flag_Y(Flag_Y), .Flag_Z(Flag_Z), .Flag_S(Flag_S)) mcode (
	.IR         (IR),
	.ISet       (ISet),
	.MCycle     (MCycle),
	.F          (F),
	.NMICycle   (NMICycle),
	.IntCycle   (IntCycle),
	.XY_State   (XY_State),
	.MCycles    (MCycles_d),
	.TStates    (TStates),
	.Prefix     (Prefix),
	.Inc_PC     (Inc_PC),
	.Inc_WZ     (Inc_WZ),
	.IncDec_16  (IncDec_16),
	.Read_To_Acc(Read_To_Acc),
	.Read_To_Reg(Read_To_Reg),
	.Set_BusB_To(Set_BusB_To),
	.Set_BusA_To(Set_BusA_To),
	.ALU_Op     (ALU_Op),
	.Save_ALU   (Save_ALU),
	.Rot_Akku   (Rot_Akku),
	.PreserveC  (PreserveC),
	.Arith16    (Arith16),
	.Set_Addr_To(Set_Addr_To),
	.IORQ       (IORQ_i),
	.Jump       (Jump),
	.JumpE      (JumpE),
	.JumpXY     (JumpXY),
	.Call       (Call),
	.RstP       (RstP),
	.LDZ        (LDZ),
	.LDW        (LDW),
	.LDSPHL     (LDSPHL),
	.LDHLSP     (LDHLSP),
	.ADDSPdd    (ADDSPdd),
	.Special_LD (Special_LD),
	.ExchangeDH (ExchangeDH),
	.ExchangeRp (ExchangeRp),
	.ExchangeAF (ExchangeAF),
	.ExchangeRS (ExchangeRS),
	.ExchangeWH (ExchangeWH),
	.I_DJNZ     (I_DJNZ),
	.I_CPL      (I_CPL),
	.I_CCF      (I_CCF),
	.I_SCF      (I_SCF),
	.I_RETN     (I_RETN),
	.I_BT       (I_BT),
	.I_BC       (I_BC),
	.I_BTR      (I_BTR),
	.I_RLD      (I_RLD),
	.I_RRD      (I_RRD),
	.I_INRC     (I_INRC),
	.I_MULUB    (I_MULUB),
	.I_MULU     (I_MULU),
	.SetWZ      (SetWZ),
	.SetDI      (SetDI),
	.SetEI      (SetEI),
	.IMode      (IMode),
	.Halt       (Halt),
	.NoRead     (NoRead),
	.Write      (Write),
	.R800_mode  (R800_mode),
	.No_PC      (No_PC),
	.XYbit_undoc(XYbit_undoc)
);

T80_ALU #(.Mode(Mode), .Flag_C(Flag_C), .Flag_N(Flag_N), .Flag_P(Flag_P), .Flag_X(Flag_X), .Flag_H(Flag_H),
	.Flag_Y(Flag_Y), .Flag_Z(Flag_Z), .Flag_S(Flag_S)) alu (
	.Arith16 (Arith16_r),
	.Z16     (Z16_r),
	.WZ      (WZ),
	.XY_State(XY_State),
	.ALU_Op  (ALU_Op_r),
	.Rot_Akku(Rot_Akku),
	.IR      (IR[5:0]),
	.ISet    (ISet),
	.BusA    (BusA),
	.BusB    (BusB),
	.F_In    (F),
	.Q       (ALU_Q),
	.F_Out   (F_Out)
);

assign ClkEn = CEN & ~BusAck;

assign T_Res = TState == TStates;

assign NextIs_XY_Fetch = XY_State != 2'b00 && !XY_Ind && (Set_Addr_To == aXY || (MCycle == 3'b001 &&
	IR == 8'b1100_1011) || (MCycle == 3'b001 && IR == 8'b0011_0110));

assign Save_Mux = 
	ExchangeRp ? BusB :
	!Save_ALU_r ? DI_Reg :
	ALU_Q;

always_ff @(posedge CLK_n or negedge RESET_n) begin : p1
	logic [7:0] n;
	logic [15:0] pc_tmp;
	logic [8:0] ioq;
	logic [8:0] temp_c;
	logic [4:0] temp_h;
	if (!RESET_n) begin
		PC <= '0;  // Program Counter
		A <= '0;
		WZ <= '0;
		IR <= 8'b0000_0000;
		ISet <= 2'b00;
		XY_State <= 2'b00;
		IStatus <= 2'b00;
		MCycles <= 3'b000;
		DO <= 8'b0000_0000;

		ACC <= '1;
		F <= '1;
		if (Mode == 3) begin
			ACC <= '0;
			F <= 8'b1111_0000;
		end

		Ap <= '1;
		Fp <= '1;
		I <= '0;
		R <= '0;
		SP <= '1;
		Alternate <= 1'b0;

		Read_To_Reg_r <= 5'b0_0000;
		Arith16_r <= 1'b0;
		BTR_r <= 1'b0;
		BTR_r2 <= 1'b0;
		Z16_r <= 1'b0;
		ALU_Op_r <= 4'b0000;
		Save_ALU_r <= 1'b0;
		PreserveC_r <= 1'b0;
		XY_Ind <= 1'b0;
		I_RXDD <= 1'b0;
		Q_reg <= '0;
		F_last <= '1;

	end else begin

		if (ClkEn) begin
			ALU_Op_r <= 4'b0000;
			Save_ALU_r <= 1'b0;
			Read_To_Reg_r <= 5'b0_0000;

			MCycles <= MCycles_d;

			if (LDHLSP && MCycle == 3'b011 && TState == 3'd1) begin
				temp_c = {1'b0, SP[7:0]} + {1'b0, Save_Mux};
				temp_h = {1'b0, SP[3:0]} + {1'b0, Save_Mux[3:0]};
				F[Flag_Z] <= 1'b0;
				F[Flag_N] <= 1'b0;
				F[Flag_H] <= temp_h[4];
				F[Flag_C] <= temp_c[8];
			end

			if (ADDSPdd && TState == 3'd1) begin
				temp_c = {1'b0, SP[7:0]} + {1'b0, Save_Mux};
				temp_h = {1'b0, SP[3:0]} + {1'b0, Save_Mux[3:0]};
				F[Flag_Z] <= 1'b0;
				F[Flag_N] <= 1'b0;
				F[Flag_H] <= temp_h[4];
				F[Flag_C] <= temp_c[8];
			end

			if (Mode == 3) begin
				IStatus <= 2'b10;
			end else if (IMode != 2'b11) begin
				IStatus <= IMode;
			end

			Arith16_r <= Arith16;
			PreserveC_r <= PreserveC;
			if (ISet == 2'b10 && !ALU_Op[2] && ALU_Op[0] && MCycle == 3'b011) begin
				Z16_r <= 1'b1;
			end else begin
				Z16_r <= 1'b0;
			end

			if (MCycle == 3'b001 && !TState[2]) begin
				// MCycle = 1 and TState = 1, 2, or 3

				if (TState == 3'd2 && WAIT_n) begin
					if (Mode < 2) begin
						A[7:0] <= R;
						A[15:8] <= I;
						R[6:0] <= R[6:0] + 7'd1;
					end

					if (!Jump && !Call && !NMICycle && !IntCycle && !(Halt_FF || Halt)) begin
						PC <= PC + 16'd1;
					end

					if (IntCycle && IStatus == 2'b01) begin
						IR <= 8'b1111_1111;
					end else if (Halt_FF || (IntCycle && IStatus == 2'b10) || NMICycle) begin
						IR <= 8'b0000_0000;
					end else begin
						IR <= DInst;
					end

					if (Mode <= 1 && IntCycle && IStatus == 2'b10) begin
						// IM2 vector address low byte from bus
						WZ[7:0] <= DInst;
					end

					ISet <= 2'b00;
					if (Prefix != 2'b00) begin
						if (Prefix == 2'b11) begin
							if (IR[5]) begin
								XY_State <= 2'b10;
							end else begin
								XY_State <= 2'b01;
							end
						end else begin
							if (Prefix == 2'b10) begin
								XY_State <= 2'b00;
								XY_Ind <= 1'b0;
							end
							ISet <= Prefix;
						end
					end else begin
						XY_State <= 2'b00;
						XY_Ind <= 1'b0;
					end
				end

			end else begin
				// either (MCycle > 1) OR (MCycle = 1 AND TState > 3)

				if (MCycle == 3'b110) begin
					XY_Ind <= 1'b1;
					if (Prefix == 2'b01) begin
						ISet <= 2'b01;
					end
				end

				if (T_Res) begin
					BTR_r <= (I_BT | I_BC | I_BTR) & ~No_BTR;
					BTR_r2 <= I_BTR;
					if (Jump) begin
						A[15:8] <= DI_Reg;
						A[7:0] <= WZ[7:0];
						PC[15:8] <= DI_Reg;
						PC[7:0] <= WZ[7:0];
					end else if (JumpXY) begin
						A <= RegBusC;
						PC <= RegBusC;
					end else if (Call || RstP) begin
						A <= WZ;
						PC <= WZ;
					end else if (MCycle == MCycles && NMICycle) begin
						A <= 16'b0000_0000_0110_0110;
						PC <= 16'b0000_0000_0110_0110;
					end else if (((Mode != 3 && MCycle == 3'b011) || (Mode == 3 && MCycle == 3'b100)) && IntCycle && IStatus == 2'b10) begin
						A[15:8] <= I;
						A[7:0] <= WZ[7:0];
						PC[15:8] <= I;
						PC[7:0] <= WZ[7:0];
					end else begin
						case (Set_Addr_To)
							aXY: begin
								if (XY_State == 2'b00) begin
									A <= RegBusC;
								end else begin
									if (NextIs_XY_Fetch) begin
										A <= PC;
									end else begin
										A <= WZ;
									end
								end
							end
							aIOA: begin
								if (Mode == 3) begin
									// Memory map I/O on GBZ80
									A[15:8] <= '1;
								end else if (Mode == 2) begin
									// Duplicate I/O address on 8080
									A[15:8] <= DI_Reg;
								end else begin
									A[15:8] <= ACC;
								end
								A[7:0] <= DI_Reg;
								WZ <= {ACC, DI_Reg} + 1'b1;
							end
							aSP: begin
								A <= SP;
							end
							aBC: begin
								if (Mode == 3 && IORQ_i) begin
									// Memory map I/O on GBZ80
									A[15:8] <= '1;
									A[7:0] <= RegBusC[7:0];
								end else begin
									A <= RegBusC;
									if (SetWZ == 2'b01) begin
										WZ <= RegBusC + 1'b1;
									end
									if (SetWZ == 2'b10) begin
										WZ[7:0] <= RegBusC[7:0] + 1'b1;
										WZ[15:8] <= ACC;
									end
								end
							end
							aDE: begin
								A <= RegBusC;
								if (SetWZ == 2'b10) begin
									WZ[7:0] <= RegBusC[7:0] + 1'b1;
									WZ[15:8] <= ACC;
								end
							end
							aZI: begin
								if (Inc_WZ) begin
									A <= WZ + 16'd1;
								end else begin
									A[15:8] <= DI_Reg;
									A[7:0] <= WZ[7:0];
									if (SetWZ == 2'b10) begin
										WZ[7:0] <= WZ[7:0] + 1'b1;
										WZ[15:8] <= ACC;
									end
								end
							end
							default: begin
								if (ISet == 2'b10 && IR[7:4] == 4'hB && IR[2:1] == 2'b01 && MCycle == 3'd3 && !No_BTR) begin
									// INIR, INDR, OTIR, OTDR
									A <= RegBusA_r;
								end else if (!No_PC || No_BTR || (I_DJNZ && IncDecZ) || Mode > 1) begin
									A <= PC;
								end
							end
						endcase
					end

					if (SetWZ == 2'b11) begin
						WZ <= ID16;
					end

					Save_ALU_r <= Save_ALU;
					ALU_Op_r <= ALU_Op;

					if (Mode == 3) begin
						if (I_CPL) begin
							// CPL
							ACC <= ~ACC;
							F[Flag_H] <= 1'b1;
							F[Flag_N] <= 1'b1;
						end
						if (I_CCF) begin
							// CCF
							F[Flag_C] <= ~F[Flag_C];
							F[Flag_H] <= 1'b0;
							F[Flag_N] <= 1'b0;
						end
						if (I_SCF) begin
							// SCF
							F[Flag_C] <= 1'b1;
							F[Flag_H] <= 1'b0;
							F[Flag_N] <= 1'b0;
						end
					end else begin
						if (I_CPL) begin
							// CPL
							ACC <= ~ACC;
							F[Flag_Y] <= ~ACC[5];
							F[Flag_H] <= 1'b1;
							F[Flag_X] <= ~ACC[3];
							F[Flag_N] <= 1'b1;
						end
						if (I_CCF) begin
							// CCF: Zilog Z80 behavior
							// Undocumented YF/XF: (A | (F & ~Q)) & 0x28
							F[Flag_C] <= ~F[Flag_C];
							F[Flag_Y] <= ACC[5] | (F[Flag_Y] & ~Q_reg[Flag_Y]);
							F[Flag_H] <= F[Flag_C];
							F[Flag_X] <= ACC[3] | (F[Flag_X] & ~Q_reg[Flag_X]);
							F[Flag_N] <= 1'b0;
							Q_reg[Flag_Y] <= ACC[5] | (F[Flag_Y] & ~Q_reg[Flag_Y]);
							Q_reg[Flag_X] <= ACC[3] | (F[Flag_X] & ~Q_reg[Flag_X]);
						end
						if (I_SCF) begin
							// SCF: Zilog Z80 behavior
							// Undocumented YF/XF: (A | (F & ~Q)) & 0x28
							F[Flag_C] <= 1'b1;
							F[Flag_Y] <= ACC[5] | (F[Flag_Y] & ~Q_reg[Flag_Y]);
							F[Flag_H] <= 1'b0;
							F[Flag_X] <= ACC[3] | (F[Flag_X] & ~Q_reg[Flag_X]);
							F[Flag_N] <= 1'b0;
							Q_reg[Flag_Y] <= ACC[5] | (F[Flag_Y] & ~Q_reg[Flag_Y]);
							Q_reg[Flag_X] <= ACC[3] | (F[Flag_X] & ~Q_reg[Flag_X]);
						end
					end
				end

				if ((TState == 3'd2 && I_BTR && IR[0]) || (TState == 3'd1 && I_BTR && !IR[0])) begin
					// INI/IND (IR(0)=0): T = M + (CÂ±1), WZ(7:0) has CÂ±1 from MCycle 1
					// OUTI/OUTD (IR(0)=1): T = M + L, ID16(7:0) has LÂ±1
					if (!IR[0]) begin
						ioq = {1'b0, DI_Reg} + {1'b0, WZ[7:0]};
					end else begin
						ioq = {1'b0, DI_Reg} + {1'b0, ID16[7:0]};
					end
					F[Flag_N] <= DI_Reg[7];
					F[Flag_C] <= ioq[8];
					F[Flag_H] <= ioq[8];
					ioq = (ioq & 9'b0_0000_0111) ^ {1'b0, BusA};
					F[Flag_P] <= ~(ioq[0] ^ ioq[1] ^ ioq[2] ^ ioq[3] ^ ioq[4] ^ ioq[5] ^ ioq[6] ^ ioq[7]);
					last_B <= BusA;
				end

				if (TState == 3'd2 && WAIT_n) begin
					if (ISet == 2'b01 && MCycle == 3'b111) begin
						IR <= DInst;
					end
					if (JumpE) begin
						PC <= $unsigned($signed(PC) + $signed(DI_Reg));
						WZ <= $unsigned($signed(PC) + $signed(DI_Reg));
					end else if (Inc_PC) begin
						PC <= PC + 16'd1;
					end
					if (BTR_r) begin
						pc_tmp = PC - 16'd2;
						PC <= pc_tmp;
						WZ <= PC - 1'b1;
						F[Flag_X] <= pc_tmp[11];
						F[Flag_Y] <= pc_tmp[13];
						if (BTR_r2) begin
							// INIR/INDR/OTIR/OTDR repeat: adjust HF and PF
							// balu = B-1 if CF&NF, B+1 if CF&!NF, else B
							n = last_B;
							if (F[Flag_C]) begin
								if (F[Flag_N]) begin
									F[Flag_H] <= ~(last_B[0] | last_B[1] | last_B[2] | last_B[3]);
									n = last_B - 1'b1;
								end else begin
									F[Flag_H] <= last_B[0] & last_B[1] & last_B[2] & last_B[3];
									n = last_B + 1'b1;
								end
							end
							// PF: XOR with parity of (balu & 7)
							F[Flag_P] <= F[Flag_P] ^ n[0] ^ n[1] ^ n[2];
						end
					end
					if (RstP) begin
						WZ <= '0;
						WZ[5:3] <= IR[5:3];
					end
				end
				if (TState == 3'd3 && MCycle == 3'b110) begin
					WZ <= $unsigned($signed(RegBusC) + $signed(DI_Reg));
				end

				if (MCycle == 3'b011 && TState == 3'd4 && !No_BTR) begin
					if (I_BT || I_BC) begin
						WZ <= PC - 1'b1;
					end
				end

				if ((TState == 3'd2 && WAIT_n) || (TState == 3'd4 && MCycle == 3'b001)) begin
					if (IncDec_16[2:0] == 3'b111) begin
						if (IncDec_16[3]) begin
							SP <= SP - 16'd1;
						end else begin
							SP <= SP + 16'd1;
						end
					end
				end

				if (ADDSPdd && TState == 3'd2) begin
					WZ <= SP;
					SP <= $unsigned($signed(SP) + $signed(Save_Mux));
				end

				if (LDSPHL) begin
					SP <= RegBusC;
				end
				if (ExchangeAF) begin
					Ap <= ACC;
					ACC <= Ap;
					Fp <= F;
					F <= Fp;
				end
				if (ExchangeRS) begin
					Alternate <= ~Alternate;
				end
			end

			if (TState == 3'd3) begin
				if (LDZ) begin
					WZ[7:0] <= DI_Reg;
				end
				if (LDW) begin
					WZ[15:8] <= DI_Reg;
				end

				if (Special_LD[2]) begin
					case (Special_LD[1:0])
						2'b00: begin
							ACC <= I;
							F[Flag_P] <= IntE_FF2;
							F[Flag_S] <= I[7];

							if (I == 8'h00) begin
								F[Flag_Z] <= 1'b1;
							end else begin
								F[Flag_Z] <= 1'b0;
							end

							F[Flag_Y] <= I[5];
							F[Flag_H] <= 1'b0;
							F[Flag_X] <= I[3];
							F[Flag_N] <= 1'b0;
						end

						2'b01: begin
							ACC <= R;
							F[Flag_P] <= IntE_FF2;
							F[Flag_S] <= R[7];

							if (R == 8'h00) begin
								F[Flag_Z] <= 1'b1;
							end else begin
								F[Flag_Z] <= 1'b0;
							end

							F[Flag_Y] <= R[5];
							F[Flag_H] <= 1'b0;
							F[Flag_X] <= R[3];
							F[Flag_N] <= 1'b0;
						end

						2'b10: begin
							I <= ACC;
						end
						default: begin
							R <= ACC;
						end
					endcase
				end
			end

			if ((!I_DJNZ && Save_ALU_r) || ALU_Op_r == 4'b1001) begin
				if (Mode == 3) begin
					F[6] <= F_Out[6];
					F[5] <= F_Out[5];
					F[7] <= F_Out[7];
					if (!PreserveC_r) begin
						F[4] <= F_Out[4];
					end
				end else begin
					F[7:1] <= F_Out[7:1];
					if (!PreserveC_r) begin
						F[Flag_C] <= F_Out[0];
					end
				end
			end
			if (T_Res && I_INRC) begin
				F[Flag_H] <= 1'b0;
				F[Flag_N] <= 1'b0;
				F[Flag_X] <= DI_Reg[3];
				F[Flag_Y] <= DI_Reg[5];
				if (DI_Reg[7:0] == 8'b0000_0000) begin
					F[Flag_Z] <= 1'b1;
				end else begin
					F[Flag_Z] <= 1'b0;
				end
				F[Flag_S] <= DI_Reg[7];
				F[Flag_P] <= ~(DI_Reg[0] ^ DI_Reg[1] ^ DI_Reg[2] ^ DI_Reg[3] ^ DI_Reg[4] ^ DI_Reg[5] ^ DI_Reg[6] ^ DI_Reg[7]);
			end

			if (TState == 3'd1 && !Auto_Wait_t1) begin
				// Keep D0 from M3 for RLD/RRD (Sorgelig)
				I_RXDD <= I_RLD | I_RRD;
				if (!I_RXDD) begin
					DO <= BusB;
				end
				if (I_RLD) begin
					DO[3:0] <= BusA[3:0];
					DO[7:4] <= BusB[3:0];
				end
				if (I_RRD) begin
					DO[3:0] <= BusB[7:4];
					DO[7:4] <= BusA[3:0];
				end
			end

			if (T_Res) begin
				Read_To_Reg_r[3:0] <= Set_BusA_To;
				Read_To_Reg_r[4] <= Read_To_Reg;
				if (Read_To_Acc) begin
					Read_To_Reg_r[3:0] <= 4'b0111;
					Read_To_Reg_r[4] <= 1'b1;
				end
			end

			if (TState == 3'd1 && I_BT) begin
				F[Flag_X] <= ALU_Q[3];
				F[Flag_Y] <= ALU_Q[1];
				F[Flag_H] <= 1'b0;
				F[Flag_N] <= 1'b0;
			end
			if (TState == 3'd1 && I_BC) begin
				n = ALU_Q - {7'b000_0000, F_Out[Flag_H]};
				F[Flag_X] <= n[3];
				F[Flag_Y] <= n[1];
			end
			if (I_BC || I_BT) begin
				F[Flag_P] <= IncDecZ;
			end

			if ((TState == 3'd1 && !Save_ALU_r && !Auto_Wait_t1) || (Save_ALU_r && ALU_Op_r != 4'b0111)) begin
				case (Read_To_Reg_r)
					5'b1_0111: begin
						ACC <= Save_Mux;
					end
					5'b1_0110: begin
						DO <= Save_Mux;
					end
					5'b1_1000: begin
						SP[7:0] <= Save_Mux;
					end
					5'b1_1001: begin
						SP[15:8] <= Save_Mux;
					end
					5'b1_1011: begin
						if (Mode == 3) begin
							F[7:4] <= Save_Mux[7:4];
							F[3:0] <= 4'b0000;  // bit 3 to 0 always return 0
						end else begin
							F <= Save_Mux;
						end
					end
					default: ;
				endcase
				if (XYbit_undoc) begin
					DO <= ALU_Q;
				end
			end

			// Q register update for Zilog SCF/CCF behavior
			// At end of instruction: if flags changed, Q = F & 0x28
			// If flags didn't change and not SCF/CCF, Q = 0
			// SCF/CCF update Q internally, so skip them here
			if (T_Res && Mode != 3) begin
				if (!I_SCF && !I_CCF) begin
					if (F != F_last) begin
						Q_reg[Flag_Y] <= F[Flag_Y];
						Q_reg[Flag_X] <= F[Flag_X];
					end else begin
						Q_reg[Flag_Y] <= 1'b0;
						Q_reg[Flag_X] <= 1'b0;
					end
				end
				F_last <= F;
			end
		end
	end
end

//-------------------------------------------------------------------------
//
// Multiply
//
//-------------------------------------------------------------------------
always_ff @(posedge CLK_n) begin
	if (ClkEn) begin
		if (T_Res) begin
			if (I_MULUB) begin
				MULU_Prod32[7:0] <= ACC;
				MULU_Prod32[15:8] <= 8'bx;
				MULU_Prod32[31:16] <= 16'h0000;
				MULU_Fakt1[7:0] <= 8'b0000_0000;
				if (Set_BusB_To[0]) begin
					MULU_Fakt1[15:8] <= RegBusB[7:0];
				end else begin
					MULU_Fakt1[15:8] <= RegBusB[15:8];
				end
			end else begin
				MULU_Prod32[15:0] <= RegBusA;
				MULU_Prod32[31:16] <= 16'h0000;
				MULU_Fakt1 <= RegBusB;
			end
		end else begin
			MULU_Prod32 <= MULU_tmp;
		end
	end
end
always_comb begin
	MULU_tmp[31:12] = 20'(MULU_Fakt1) * 20'(MULU_Prod32[3:0]) + {4'b0000, MULU_Prod32[31:16]};
	MULU_tmp[11:0] = MULU_Prod32[15:4];
end

//-------------------------------------------------------------------------
//
// BC('), DE('), HL('), IX and IY
//
//-------------------------------------------------------------------------
always_ff @(posedge CLK_n) begin
	if (ClkEn) begin
		// Bus A / Write
		RegAddrA_r <= {Alternate, Set_BusA_To[2:1]};
		if (!XY_Ind && XY_State != 2'b00 && Set_BusA_To[2:1] == 2'b10) begin
			RegAddrA_r <= {XY_State[1], 2'b11};
		end

		// Bus B
		RegAddrB_r <= {Alternate, Set_BusB_To[2:1]};
		if (!XY_Ind && XY_State != 2'b00 && Set_BusB_To[2:1] == 2'b10) begin
			RegAddrB_r <= {XY_State[1], 2'b11};
		end

		// Address from register
		RegAddrC <= {Alternate, Set_Addr_To[1:0]};
		// Jump (HL), LD SP,HL
		if (JumpXY || LDSPHL) begin
			RegAddrC <= {Alternate, 2'b10};
		end
		if (((JumpXY || LDSPHL) && XY_State != 2'b00) || MCycle == 3'b110) begin
			RegAddrC <= {XY_State[1], 2'b11};
		end

		if (I_DJNZ && Save_ALU_r && Mode < 2) begin
			IncDecZ <= F_Out[Flag_Z];
		end
		if ((TState == 3'd2 || (TState == 3'd3 && MCycle == 3'b001)) && IncDec_16[2:0] == 3'b100) begin
			if (ID16 == 16'sd0) begin
				IncDecZ <= 1'b0;
			end else begin
				IncDecZ <= 1'b1;
			end
		end

		RegBusA_r <= RegBusA;
	end
end

assign RegAddrA = 
	(TState == 3'd2 || (TState == 3'd3 && MCycle == 3'b001 && IncDec_16[2])) && XY_State == 2'b00 ? {Alternate, IncDec_16[1:0]} :
	(TState == 3'd2 || (TState == 3'd3 && MCycle == 3'b001 && IncDec_16[2])) && IncDec_16[1:0] == 2'b10 ? {XY_State[1], 2'b11} :
	ExchangeDH && TState == 3'd3 ? {Alternate, 2'b10} :
	(ExchangeDH || I_MULU) && TState == 3'd4 ? {Alternate, 2'b01} :
	ExchangeWH && XY_State == 2'b00 && TState == 3'd4 ? {Alternate, 2'b10} :
	ExchangeWH && TState == 3'd4 ? {XY_State[1], 2'b11} :
	LDHLSP && TState == 3'd4 ? 3'b010 :
	RegAddrA_r;
// 16 bit increment/decrement
// EX HL,DL
// EX (SP),HL (HL(IX,IY) <= WZ)
// LDHLSP

// Bus A / Write

assign RegAddrB = ExchangeDH && TState == 3'd3 ? {Alternate, 2'b01} : RegAddrB_r;
// EX HL,DL
// Bus B

assign ID16 = IncDec_16[3] ? $signed(RegBusA) - 16'sd1 : $signed(RegBusA) + 16'sd1;

always_comb begin
	RegWEH = 1'b0;
	RegWEL = 1'b0;
	if ((TState == 3'd1 && !Save_ALU_r && !Auto_Wait_t1) || (Save_ALU_r && ALU_Op_r != 4'b0111)) begin
		case (Read_To_Reg_r)
			5'b1_0000, 5'b1_0001, 5'b1_0010, 5'b1_0011, 5'b1_0100, 5'b1_0101: begin
				RegWEH = ~Read_To_Reg_r[0];
				RegWEL = Read_To_Reg_r[0];
			end
			default: ;
		endcase
	end

	if (I_MULU && (T_Res || TState == 3'd4)) begin  // TState = 4 DE write
		RegWEH = 1'b1;
		RegWEL = 1'b1;
	end

	if (ExchangeDH && (TState == 3'd3 || TState == 3'd4)) begin
		RegWEH = 1'b1;
		RegWEL = 1'b1;
	end

	if (((LDHLSP && MCycle == 3'b010) || ExchangeWH) && TState == 3'd4) begin
		RegWEH = 1'b1;
		RegWEL = 1'b1;
	end

	if (IncDec_16[2] && ((TState == 3'd2 && WAIT_n && MCycle != 3'b001) || (TState == 3'd3 && MCycle == 3'b001))) begin
		case (IncDec_16[1:0])
			2'b00, 2'b01, 2'b10: begin
				RegWEH = 1'b1;
				RegWEL = 1'b1;
			end
			default: ;
		endcase
	end
end

assign TmpAddr2 = $unsigned($signed(SP) + $signed(Save_Mux));

always_comb begin
	RegDIH = Save_Mux;
	RegDIL = Save_Mux;

	if (I_MULU) begin
		if (T_Res) begin
			RegDIH = MULU_Prod32[31:24];
			RegDIL = MULU_Prod32[23:16];
		end else begin
			RegDIH = MULU_tmp[15:8];  // TState = 4 DE write
			RegDIL = MULU_tmp[7:0];
		end
	end

	if (LDHLSP && MCycle == 3'b010 && TState == 3'd4) begin
		RegDIH = TmpAddr2[15:8];
		RegDIL = TmpAddr2[7:0];
	end

	if (ExchangeDH && TState == 3'd3) begin
		RegDIH = RegBusB[15:8];
		RegDIL = RegBusB[7:0];
	end
	if (ExchangeDH && TState == 3'd4) begin
		RegDIH = RegBusA_r[15:8];
		RegDIL = RegBusA_r[7:0];
	end
	if (ExchangeWH && TState == 3'd4) begin
		RegDIH = WZ[15:8];
		RegDIL = WZ[7:0];
	end
	if (IncDec_16[2] && ((TState == 3'd2 && MCycle != 3'b001) || (TState == 3'd3 && MCycle == 3'b001))) begin
		RegDIH = ID16[15:8];
		RegDIL = ID16[7:0];
	end
end

T80_Reg Regs (
	.Clk   (CLK_n),
	.CEN   (ClkEn),
	.WEH   (RegWEH),
	.WEL   (RegWEL),
	.AddrA (RegAddrA),
	.AddrB (RegAddrB),
	.AddrC (RegAddrC),
	.DIH   (RegDIH),
	.DIL   (RegDIL),
	.DOAH  (RegBusA[15:8]),
	.DOAL  (RegBusA[7:0]),
	.DOBH  (RegBusB[15:8]),
	.DOBL  (RegBusB[7:0]),
	.DOCH  (RegBusC[15:8]),
	.DOCL  (RegBusC[7:0])
);

//-------------------------------------------------------------------------
//
// Buses
//
//-------------------------------------------------------------------------
always_ff @(posedge CLK_n) begin
	if (ClkEn) begin
		case (Set_BusB_To)
			4'b0111: begin
				BusB <= ACC;
			end
			4'b0000, 4'b0001, 4'b0010, 4'b0011, 4'b0100, 4'b0101: begin
				if (Set_BusB_To[0]) begin
					BusB <= RegBusB[7:0];
				end else begin
					BusB <= RegBusB[15:8];
				end
			end
			4'b0110: begin
				BusB <= DI_Reg;
			end
			4'b1000: begin
				BusB <= SP[7:0];
			end
			4'b1001: begin
				BusB <= SP[15:8];
			end
			4'b1010: begin
				BusB <= 8'b0000_0001;
			end
			4'b1011: begin
				BusB <= F;
			end
			4'b1100: begin
				BusB <= PC[7:0];
			end
			4'b1101: begin
				BusB <= PC[15:8];
			end
			4'b1110: begin
				if (IR == 8'h71 && out0) begin
					BusB <= 8'b1111_1111;
				end else begin
					BusB <= 8'b0000_0000;
				end
			end
			default: begin
				BusB <= 8'bx;
			end
		endcase

		case (Set_BusA_To)
			4'b0111: begin
				BusA <= ACC;
			end
			4'b0000, 4'b0001, 4'b0010, 4'b0011, 4'b0100, 4'b0101: begin
				if (Set_BusA_To[0]) begin
					BusA <= RegBusA[7:0];
				end else begin
					BusA <= RegBusA[15:8];
				end
			end
			4'b0110: begin
				BusA <= DI_Reg;
			end
			4'b1000: begin
				BusA <= SP[7:0];
			end
			4'b1001: begin
				BusA <= SP[15:8];
			end
			4'b1010: begin
				BusA <= 8'b0000_0000;
			end
			default: begin
				BusA <= 8'bx;
			end
		endcase
		if (XYbit_undoc) begin
			BusA <= DI_Reg;
			BusB <= DI_Reg;
		end
	end
end

//-------------------------------------------------------------------------
//
// Generate external control signals
//
//-------------------------------------------------------------------------
always_ff @(posedge CLK_n or negedge RESET_n) begin
	if (!RESET_n) begin
		RFSH_n <= 1'b1;
	end else begin
		if (CEN) begin
			if (MCycle == 3'b001 && ((TState == 3'd2 && WAIT_n) || TState == 3'd3)) begin
				RFSH_n <= 1'b0;
			end else begin
				RFSH_n <= 1'b1;
			end
		end
	end
end

assign MC = MCycle;
assign TS = TState;
assign DI_Reg = DI;
assign HALT_n = ~Halt_FF;
assign BUSAK_n = ~(BusAck & RESET_n);
assign IntCycle_n = ~IntCycle;
assign IntE = IntE_FF1;
assign IORQ = IORQ_i;
assign Stop = I_DJNZ;
//-----------------------------------------------------------------------
//
// Main state machine
//
//-----------------------------------------------------------------------
always_ff @(posedge CLK_n or negedge RESET_n) begin : p8
	logic OldNMI_n;
	if (!RESET_n) begin
		MCycle <= 3'b001;
		TState <= 3'b000;
		Pre_XY_F_M <= 3'b000;
		Halt_FF <= 1'b0;
		//BusAck <= '0';
		NMICycle <= 1'b0;
		IntCycle <= 1'b0;
		IntE_FF1 <= 1'b0;
		IntE_FF2 <= 1'b0;
		No_BTR <= 1'b0;
		Auto_Wait_t1 <= 1'b0;
		Auto_Wait_t2 <= 1'b0;
		M1_n <= 1'b1;
		//BusReq_s <= '0';
		NMI_s <= 1'b0;
	end else begin
		begin
			if (!NMI_n && OldNMI_n) begin
				NMI_s <= 1'b1;
			end
			OldNMI_n = NMI_n;

			if (CEN) begin
				BusReq_s <= ~BUSRQ_n;
				Auto_Wait_t2 <= Auto_Wait_t1;
				if (T_Res) begin
					Auto_Wait_t1 <= 1'b0;
					Auto_Wait_t2 <= 1'b0;
				end else begin
					Auto_Wait_t1 <= Auto_Wait | IORQ_i;
				end
				No_BTR <= (I_BT & (~IR[4] | ~F[Flag_P])) | (I_BC & (~IR[4] | F[Flag_Z] | ~F[Flag_P])) | (I_BTR & (~IR[4] | F[Flag_Z]));
				if (TState == 3'd2) begin
					if (SetEI) begin
						IntE_FF1 <= 1'b1;
						IntE_FF2 <= 1'b1;
					end
					if (I_RETN) begin
						IntE_FF1 <= IntE_FF2;
					end
				end
				if (TState == 3'd3) begin
					if (SetDI) begin
						IntE_FF1 <= 1'b0;
						IntE_FF2 <= 1'b0;
					end
				end
				if (IntCycle || NMICycle) begin
					Halt_FF <= 1'b0;
				end
				if (MCycle == 3'b001 && TState == 3'd2 && WAIT_n) begin
					M1_n <= 1'b1;
				end
				if (BusReq_s && BusAck) begin
				end else begin
					BusAck <= 1'b0;
					if (TState == 3'd2 && !WAIT_n) begin
					end else if (T_Res) begin
						if (Halt && !(Mode == 3 && !INT_n && !IntE_FF1)) begin  // halt bug when Mode = 3 , INT_n = '0' and IME=0
							Halt_FF <= 1'b1;
						end
						if (BusReq_s) begin
							BusAck <= 1'b1;
						end else begin
							TState <= 3'b001;
							if (IntCycle && Mode == 3) begin  // GB: read interrupt at MCycle 3
								if (MCycle == 3'b010) begin
									M1_n <= 1'b0;
								end else begin
									M1_n <= 1'b1;
								end
							end
							if (NextIs_XY_Fetch) begin
								MCycle <= 3'b110;
								Pre_XY_F_M <= MCycle;
								if (IR == 8'b0011_0110 && Mode == 0) begin
									Pre_XY_F_M <= 3'b010;
								end
							end else if (MCycle == 3'b111 || (MCycle == 3'b110 && Mode == 1 && ISet != 2'b01)) begin
								MCycle <= Pre_XY_F_M + 3'd1;
							end else if (MCycle == MCycles || No_BTR || (MCycle == 3'b010 && I_DJNZ && IncDecZ)) begin
								M1_n <= 1'b0;
								MCycle <= 3'b001;
								IntCycle <= 1'b0;
								NMICycle <= 1'b0;
								if (NMI_s && Prefix == 2'b00) begin
									NMI_s <= 1'b0;
									NMICycle <= 1'b1;
									IntE_FF1 <= 1'b0;
								end else if (IntE_FF1 && !INT_n && Prefix == 2'b00 && !SetEI) begin
									IntCycle <= 1'b1;
									IntE_FF1 <= 1'b0;
									IntE_FF2 <= 1'b0;
								end else if (Halt_FF && !INT_n && Mode == 3) begin
									Halt_FF <= 1'b0;
								end
							end else begin
								MCycle <= MCycle + 3'd1;
							end
						end
					end else begin
						if (!(Auto_Wait && !Auto_Wait_t2 || IOWait == 1 && IORQ_i && !Auto_Wait_t1)) begin
							TState <= TState + 3'd1;
						end
					end
				end
				if (TState == 3'd0) begin
					M1_n <= 1'b0;
				end
			end
		end
	end
end

assign Auto_Wait = IntCycle && MCycle == 3'b001;
endmodule
