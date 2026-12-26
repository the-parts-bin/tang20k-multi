// Ported from Open Pocket GBC's VHDL (cores/gb/README.md says how it was checked).

// ****
// T80(b) core. In an effort to merge and maintain bug fixes ....
//
//
// Ver 303 add undocumented DDCB and FDCB opcodes by TobiFlex 20.04.2010
// Ver 302 fixed IO cycle timing, tested thanks to Alessandro.
// Ver 301 parity flag is just parity for 8080, also overflow for Z80, by Sean Riddle
// Ver 300 started tidyup. Rmoved some auto_wait bits from 0247 which caused problems
//
// MikeJ March 2005
// Latest version from www.fpgaarcade.com (original www.opencores.org)
//
// ****
//
// Z80 compatible microprocessor core
//
// Version : 0247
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
//      0208 : First complete release
//
//      0210 : Fixed wait and halt
//
//      0211 : Fixed Refresh addition and IM 1
//
//      0214 : Fixed mostly flags, only the block instructions now fail the zex regression test
//
//      0232 : Removed refresh address output for Mode > 1 and added DJNZ M1_n fix by Mike Johnson
//
//      0235 : Added clock enable and IM 2 fix by Mike Johnson
//
//      0237 : Changed 8080 I/O address output, added IntE output
//
//      0238 : Fixed (IX/IY+d) timing and 16 bit ADC and SBC zero flag
//
//      0240 : Added interrupt ack fix by Mike Johnson, changed (IX/IY+d) timing and changed flags in GB mode
//
//      0242 : Added I/O wait, fixed refresh address, moved some registers to RAM
//
//      0247 : Fixed bus req/ack cycle
//

module T80
	import T80_Pack::*;
	import pBus_savestates_pkg::*;
	import pReg_savestates_pkg::*;
#(
	parameter int Mode = 0,  // 0 => Z80, 1 => Fast Z80, 2 => 8080, 3 => GB
	parameter int IOWait = 0,  // 1 => Single cycle I/O, 1 => Std I/O cycle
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
	input  logic isGBC,  // Gameboy Color
	// savestates
	input  logic [BUS_buswidth - 1:0] SaveStateBus_Din,
	input  logic [BUS_busadr - 1:0] SaveStateBus_Adr,
	input  logic SaveStateBus_wren,
	input  logic SaveStateBus_rst,
	output logic [BUS_buswidth - 1:0] SaveStateBus_Dout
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
logic [15:0] TmpAddr;  // Temporary address register
logic [15:0] TmpAddr2;  // Temporary address register
logic [7:0] IR;  // Instruction register
logic [1:0] ISet;  // Instruction set selector
logic [15:0] RegBusA_r;

logic signed [15:0] ID16;
logic [7:0] Save_Mux;

logic [2:0] TState;
logic [2:0] MCycle;
logic IntE_FF1;
logic IntE_FF2;
logic Halt_FF;
logic BusReq_s;
logic BusAck;
logic ClkEn;
logic NMI_s;
logic OldNMI_n;
logic INT_s;
logic [1:0] IStatus;

logic [7:0] DI_Reg;
logic T_Res;
logic [1:0] XY_State;
logic [2:0] Pre_XY_F_M;
logic NextIs_XY_Fetch;
logic XY_Ind;
logic No_BTR;
logic BTR_r;
logic Auto_Wait;
logic Auto_Wait_t1;
logic Auto_Wait_t2;
logic IncDecZ;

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
logic I_INRC;
logic SetDI;
logic SetEI;
logic [1:0] IMode;
logic Halt;
logic XYbit_undoc;

// savestates
logic [63:0] reg_wired_or [0:4];

logic [61:0] SS_1;
logic [61:0] SS_1_BACK;
logic [50:0] SS_2;
logic [50:0] SS_2_BACK;
logic [57:0] SS_3;
logic [57:0] SS_3_BACK;
logic [52:0] SS_4;
logic [52:0] SS_4_BACK;

eReg_Savestate #(.Reg(REG_SAVESTATE_T80_1)) iREG_SAVESTATE_T80_1 (
	.clk     (CLK_n),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[1]),
	.Din     (SS_1_BACK),
	.Dout    (SS_1)
);
eReg_Savestate #(.Reg(REG_SAVESTATE_T80_2)) iREG_SAVESTATE_T80_2 (
	.clk     (CLK_n),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[2]),
	.Din     (SS_2_BACK),
	.Dout    (SS_2)
);
eReg_Savestate #(.Reg(REG_SAVESTATE_T80_3)) iREG_SAVESTATE_T80_3 (
	.clk     (CLK_n),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[3]),
	.Din     (SS_3_BACK),
	.Dout    (SS_3)
);
eReg_Savestate #(.Reg(REG_SAVESTATE_T80_4)) iREG_SAVESTATE_T80_4 (
	.clk     (CLK_n),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[4]),
	.Din     (SS_4_BACK),
	.Dout    (SS_4)
);

always_comb begin : p1
	logic [63:0] wired_or;
	wired_or = reg_wired_or[0];
	for (int i = 1; i <= 4; i++) begin
		wired_or = wired_or | reg_wired_or[i];
	end
	SaveStateBus_Dout = wired_or;
end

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
	.SetDI      (SetDI),
	.SetEI      (SetEI),
	.IMode      (IMode),
	.Halt       (Halt),
	.NoRead     (NoRead),
	.Write      (Write),
	.XYbit_undoc(XYbit_undoc)
);

T80_ALU #(.Mode(Mode), .Flag_C(Flag_C), .Flag_N(Flag_N), .Flag_P(Flag_P), .Flag_X(Flag_X), .Flag_H(Flag_H),
	.Flag_Y(Flag_Y), .Flag_Z(Flag_Z), .Flag_S(Flag_S)) alu (
	.Arith16 (Arith16_r),
	.Z16     (Z16_r),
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

assign SS_1_BACK[15:0] = PC;
assign SS_1_BACK[31:16] = A;
assign SS_1_BACK[47:32] = TmpAddr;
assign SS_1_BACK[55:48] = IR;
assign SS_1_BACK[57:56] = ISet;
assign SS_1_BACK[59:58] = XY_State;
assign SS_1_BACK[61:60] = IStatus;

assign SS_2_BACK[7:0] = DO;
assign SS_2_BACK[15:8] = ACC;
assign SS_2_BACK[23:16] = Ap;
assign SS_2_BACK[31:24] = Fp;
assign SS_2_BACK[39:32] = I;
assign SS_2_BACK[47:40] = R;
assign SS_2_BACK[50:48] = MCycles;

assign SS_3_BACK[15:0] = SP;
assign SS_3_BACK[20:16] = Read_To_Reg_r;
assign SS_3_BACK[28:21] = F;
assign SS_3_BACK[29] = Arith16_r;
assign SS_3_BACK[30] = BTR_r;
assign SS_3_BACK[31] = Z16_r;
assign SS_3_BACK[35:32] = ALU_Op_r;
assign SS_3_BACK[36] = Save_ALU_r;
assign SS_3_BACK[37] = PreserveC_r;
assign SS_3_BACK[38] = XY_Ind;

always_ff @(posedge CLK_n) begin : p2
	logic [8:0] temp_c;
	logic [4:0] temp_h;
	if (!RESET_n) begin

		PC <= SS_1[15:0];  // (others => '0');  -- Program Counter
		A <= SS_1[31:16];  // (others => '0');
		TmpAddr <= SS_1[47:32];  // (others => '0');
		IR <= SS_1[55:48];  // "00000000";
		ISet <= SS_1[57:56];  // "00";
		XY_State <= SS_1[59:58];  // "00";
		IStatus <= SS_1[61:60];  // "00";
		MCycles <= SS_2[50:48];  // "000";
		DO <= SS_2[7:0];  // "00000000";

		ACC <= SS_2[15:8];  // (others => '0');
		if (Mode == 3) begin  // this is what Gameboy should be using, but it's ignored because overwritten down below, why?
			F <= 8'b1111_0000;
		end else begin
			F <= '1;
		end
		Ap <= SS_2[23:16];  // (others => '1');
		Fp <= SS_2[31:24];  // (others => '1');
		I <= SS_2[39:32];  // (others => '0');
		R <= SS_2[47:40];  // (others => '0');
		SP <= SS_3[15:0];  // (others => '1');
		Alternate <= 1'b0;  // unused in gameboy

		Read_To_Reg_r <= SS_3[20:16];  // "00000";
		F <= SS_3[28:21];  // (others => '1');
		Arith16_r <= SS_3[29];  // '0';
		BTR_r <= SS_3[30];  // '0';
		Z16_r <= SS_3[31];  // '0';
		ALU_Op_r <= SS_3[35:32];  // "0000";
		Save_ALU_r <= SS_3[36];  // '0';
		PreserveC_r <= SS_3[37];  // '0';
		XY_Ind <= SS_3[38];  // '0';

	end else if (ClkEn) begin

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

		if ((MCycle != 3'b001 && TState == 3'd2 && WAIT_n) || (MCycle == 3'b001 && ((Mode == 3 && TState == 3'd3) ||
			(Mode != 3 && TState == 3'd4)))) begin
			if (IncDec_16[2:0] == 3'b111) begin
				if (IncDec_16[3]) begin
					SP <= SP - 16'd1;
				end else begin
					SP <= SP + 16'd1;
				end
			end
		end

		if (MCycle == 3'b001 && !TState[2]) begin
			// MCycle = 1 and TState = 1, 2, or 3

			if (TState == 3'd2 && WAIT_n) begin
				if (Mode < 2) begin
					A[7:0] <= R;
					A[15:8] <= I;
					R[6:0] <= R[6:0] + 7'd1;
				end

				if (!Jump && !Call && !NMICycle && !IntCycle && !(Halt_FF || Halt) && !(Mode == 3 && IntE_FF1 && INT_s && Prefix == 2'b00)) begin
					//GB: Run NOP instead of instruction if INT_s is active here
					PC <= PC + 16'd1;
				end

				if (IntCycle && IStatus == 2'b01) begin
					IR <= 8'b1111_1111;
				end else if (Halt_FF || (IntCycle && IStatus == 2'b10) || NMICycle || (Mode == 3 && IntE_FF1 && INT_s && Prefix == 2'b00)) begin
					//GB: Run NOP instead of instruction if INT_s is active here
					IR <= 8'b0000_0000;
				end else begin
					IR <= DInst;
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
				if (Jump) begin
					A[15:8] <= DI_Reg;
					A[7:0] <= TmpAddr[7:0];
					PC[15:8] <= DI_Reg;
					PC[7:0] <= TmpAddr[7:0];
				end else if (JumpXY) begin
					A <= RegBusC;
					PC <= RegBusC;
				end else if (Call || RstP) begin
					A <= TmpAddr;
					PC <= TmpAddr;
				end else if (MCycle == MCycles && NMICycle) begin
					A <= 16'b0000_0000_0110_0110;
					PC <= 16'b0000_0000_0110_0110;
				end else if (((Mode != 3 && MCycle == 3'b011) || (Mode == 3 && MCycle == 3'b100)) && IntCycle && IStatus == 2'b10) begin
					A[15:8] <= I;
					A[7:0] <= TmpAddr[7:0];
					PC[15:8] <= I;
					PC[7:0] <= TmpAddr[7:0];
				end else begin
					case (Set_Addr_To)
						aXY: begin
							if (XY_State == 2'b00) begin
								A <= RegBusC;
							end else begin
								if (NextIs_XY_Fetch) begin
									A <= PC;
								end else begin
									A <= TmpAddr;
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
							end
						end
						aDE: begin
							A <= RegBusC;
						end
						aZI: begin
							if (Inc_WZ) begin
								A <= TmpAddr + 16'd1;
							end else begin
								A[15:8] <= DI_Reg;
								A[7:0] <= TmpAddr[7:0];
							end
						end
						default: begin
							A <= PC;
						end
					endcase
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
						// CCF
						F[Flag_C] <= ~F[Flag_C];
						F[Flag_Y] <= ACC[5];
						F[Flag_H] <= F[Flag_C];
						F[Flag_X] <= ACC[3];
						F[Flag_N] <= 1'b0;
					end
					if (I_SCF) begin
						// SCF
						F[Flag_C] <= 1'b1;
						F[Flag_Y] <= ACC[5];
						F[Flag_H] <= 1'b0;
						F[Flag_X] <= ACC[3];
						F[Flag_N] <= 1'b0;
					end
				end

			end

			if (TState == 3'd2 && WAIT_n) begin
				if (ISet == 2'b01 && MCycle == 3'b111) begin
					IR <= DInst;
				end
				if (JumpE) begin
					PC <= $unsigned($signed(PC) + $signed(DI_Reg));
				end else if (Inc_PC) begin
					PC <= PC + 16'd1;
				end
				if (BTR_r) begin
					PC <= PC - 16'd2;
				end
				if (RstP) begin
					TmpAddr <= '0;
					TmpAddr[5:3] <= IR[5:3];
				end
			end
			if (TState == 3'd3 && MCycle == 3'b110) begin
				if (Mode == 3) begin
					TmpAddr <= $unsigned($signed(RegBusC) + $signed(DInst));
				end else begin
					TmpAddr <= $unsigned($signed(RegBusC) + $signed(DI_Reg));
				end
			end

			if (ADDSPdd && TState == 3'd2) begin
				TmpAddr <= SP;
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
				if (Mode == 3) begin
					TmpAddr[7:0] <= DInst;
				end else begin
					TmpAddr[7:0] <= DI_Reg;
				end
			end
			if (LDW) begin
				if (Mode == 3) begin
					TmpAddr[15:8] <= DInst;
				end else begin
					TmpAddr[15:8] <= DI_Reg;
				end
			end

			if (Special_LD[2]) begin
				case (Special_LD[1:0])
					2'b00: begin
						ACC <= I;
						F[Flag_P] <= IntE_FF2;
					end
					2'b01: begin
						ACC <= R;
						F[Flag_P] <= IntE_FF2;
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
			if (DI_Reg[7:0] == 8'b0000_0000) begin
				F[Flag_Z] <= 1'b1;
			end else begin
				F[Flag_Z] <= 1'b0;
			end
			F[Flag_S] <= DI_Reg[7];
			F[Flag_P] <= ~(DI_Reg[0] ^ DI_Reg[1] ^ DI_Reg[2] ^ DI_Reg[3] ^ DI_Reg[4] ^ DI_Reg[5] ^ DI_Reg[6] ^ DI_Reg[7]);
		end

		if (TState == 3'd1) begin
			DO <= BusB;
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
		if (I_BC || I_BT) begin
			F[Flag_P] <= IncDecZ;
		end

		if ((TState == 3'd1 && !Save_ALU_r) || (Save_ALU_r && ALU_Op_r != 4'b0111)) begin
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

	end
end

//-------------------------------------------------------------------------
//
// BC('), DE('), HL('), IX and IY
//
//-------------------------------------------------------------------------

assign SS_4_BACK[15:0] = RegBusA_r;
assign SS_4_BACK[18:16] = 3'b000;  // unused now
assign SS_4_BACK[21:19] = RegAddrA_r;
assign SS_4_BACK[24:22] = 3'b000;  // unused now
assign SS_4_BACK[27:25] = RegAddrB_r;
assign SS_4_BACK[30:28] = RegAddrC;
assign SS_4_BACK[31] = IncDecZ;

always_ff @(posedge CLK_n) begin
	if (!RESET_n) begin

		RegBusA_r <= SS_4[15:0];  // (others => '0');
		RegAddrA_r <= SS_4[21:19];  // (others => '0');
		RegAddrB_r <= SS_4[27:25];  // (others => '0');
		RegAddrC <= SS_4[30:28];  // (others => '0');
		IncDecZ <= SS_4[31];  // '0';

	end else if (ClkEn) begin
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
	ExchangeDH && TState == 3'd4 ? {Alternate, 2'b01} :
	LDHLSP && TState == 3'd4 ? 3'b010 :
	RegAddrA_r;
// 16 bit increment/decrement
// EX HL,DL
// LDHLSP
// Bus A / Write

assign RegAddrB = ExchangeDH && TState == 3'd3 ? {Alternate, 2'b01} : RegAddrB_r;
// EX HL,DL
// Bus B

assign ID16 = IncDec_16[3] ? $signed(RegBusA) - 16'sd1 : $signed(RegBusA) + 16'sd1;

always_comb begin
	RegWEH = 1'b0;
	RegWEL = 1'b0;
	if ((TState == 3'd1 && !Save_ALU_r) || (Save_ALU_r && ALU_Op_r != 4'b0111)) begin
		case (Read_To_Reg_r)
			5'b1_0000, 5'b1_0001, 5'b1_0010, 5'b1_0011, 5'b1_0100, 5'b1_0101: begin
				RegWEH = ~Read_To_Reg_r[0];
				RegWEL = Read_To_Reg_r[0];
			end
			default: ;
		endcase
	end

	if (ExchangeDH && (TState == 3'd3 || TState == 3'd4)) begin
		RegWEH = 1'b1;
		RegWEL = 1'b1;
	end

	if (LDHLSP && MCycle == 3'b010 && TState == 3'd4) begin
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

	if (IncDec_16[2] && ((TState == 3'd2 && MCycle != 3'b001) || (TState == 3'd3 && MCycle == 3'b001))) begin
		RegDIH = ID16[15:8];
		RegDIL = ID16[7:0];
	end
end

T80_Reg Regs (
	.RESET_n          (RESET_n),
	.Clk              (CLK_n),
	.CEN              (ClkEn),
	.WEH              (RegWEH),
	.WEL              (RegWEL),
	.AddrA            (RegAddrA),
	.AddrB            (RegAddrB),
	.AddrC            (RegAddrC),
	.DIH              (RegDIH),
	.DIL              (RegDIL),
	.DOAH             (RegBusA[15:8]),
	.DOAL             (RegBusA[7:0]),
	.DOBH             (RegBusB[15:8]),
	.DOBL             (RegBusB[7:0]),
	.DOCH             (RegBusC[15:8]),
	.DOCL             (RegBusC[7:0]),
	// savestates
	.SaveStateBus_Din (SaveStateBus_Din),
	.SaveStateBus_Adr (SaveStateBus_Adr),
	.SaveStateBus_wren(SaveStateBus_wren),
	.SaveStateBus_rst (SaveStateBus_rst),
	.SaveStateBus_Dout(reg_wired_or[0])
);

//-------------------------------------------------------------------------
//
// Buses
//
//-------------------------------------------------------------------------

assign SS_4_BACK[39:32] = BusA;
assign SS_4_BACK[47:40] = BusB;

always_ff @(posedge CLK_n) begin

	if (!RESET_n) begin

		BusA <= SS_4[39:32];  //(others => '0');
		BusB <= SS_4[47:40];  //(others => '0');

	end else if (ClkEn) begin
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
				BusB <= 8'b0000_0000;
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

assign SS_4_BACK[48] = RFSH_n;

always_ff @(posedge CLK_n) begin
	if (!RESET_n) begin
		RFSH_n <= SS_4[48];  //'1';
	end else if (CEN) begin
		if (MCycle == 3'b001 && ((TState == 3'd2 && WAIT_n) || TState == 3'd3)) begin
			RFSH_n <= 1'b0;
		end else begin
			RFSH_n <= 1'b1;
		end
	end
end

assign MC = MCycle;
assign TS = TState;
assign DI_Reg = DI;
assign HALT_n = ~Halt_FF;
assign BUSAK_n = ~BusAck;
assign IntCycle_n = ~IntCycle;
assign IntE = IntE_FF1;
assign IORQ = IORQ_i;
assign Stop = I_DJNZ;

//-----------------------------------------------------------------------
//
// Syncronise inputs
//
//-----------------------------------------------------------------------

assign SS_4_BACK[49] = BusReq_s;
assign SS_4_BACK[50] = INT_s;
assign SS_4_BACK[51] = NMI_s;
assign SS_4_BACK[52] = OldNMI_n;

always_ff @(posedge CLK_n) begin
	if (!RESET_n) begin
		BusReq_s <= SS_4[49];  // '0';
		INT_s <= SS_4[50];  // '0';
		NMI_s <= SS_4[51];  // '0';
		OldNMI_n <= SS_4[52];  // '0';
	end else if (CEN) begin
		BusReq_s <= ~BUSRQ_n;
		INT_s <= ~INT_n;
		if (NMICycle) begin
			NMI_s <= 1'b0;
		end else if (!NMI_n && OldNMI_n) begin
			NMI_s <= 1'b1;
		end
		OldNMI_n <= NMI_n;
	end
end

//-----------------------------------------------------------------------
//
// Main state machine
//
//-----------------------------------------------------------------------

assign SS_3_BACK[41:39] = MCycle;
assign SS_3_BACK[44:42] = TState;
assign SS_3_BACK[47:45] = Pre_XY_F_M;
assign SS_3_BACK[48] = Halt_FF;
assign SS_3_BACK[49] = BusAck;
assign SS_3_BACK[50] = NMICycle;
assign SS_3_BACK[51] = IntCycle;
assign SS_3_BACK[52] = IntE_FF1;
assign SS_3_BACK[53] = IntE_FF2;
assign SS_3_BACK[54] = No_BTR;
assign SS_3_BACK[55] = Auto_Wait_t1;
assign SS_3_BACK[56] = Auto_Wait_t2;
assign SS_3_BACK[57] = M1_n;

always_ff @(posedge CLK_n) begin
	if (!RESET_n) begin
		MCycle <= SS_3[41:39];  // "001";
		TState <= SS_3[44:42];  // "000";
		Pre_XY_F_M <= SS_3[47:45];  // "000";
		Halt_FF <= SS_3[48];  // '0';
		BusAck <= SS_3[49];  // '0';
		NMICycle <= SS_3[50];  // '0';
		IntCycle <= SS_3[51];  // '0';
		IntE_FF1 <= SS_3[52];  // '0';
		IntE_FF2 <= SS_3[53];  // '0';
		No_BTR <= SS_3[54];  // '0';
		Auto_Wait_t1 <= SS_3[55];  // '0';
		Auto_Wait_t2 <= SS_3[56];  // '0';
		M1_n <= SS_3[57];  // '1';
	end else if (CEN) begin
		Auto_Wait_t1 <= Auto_Wait;
		Auto_Wait_t2 <= Auto_Wait_t1;
		No_BTR <= (I_BT & (~IR[4] | ~F[Flag_P])) | (I_BC & (~IR[4] | F[Flag_Z] | ~F[Flag_P])) | (I_BTR & (~IR[4] | F[Flag_Z]));
		if (TState == 3'd1) begin
			if (Mode == 3 && !INT_n && !isGBC) begin
				Halt_FF <= 1'b0;  //GB: Exit Halt here so interrupt or next instruction starts earlier
			end
		end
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
							NMICycle <= 1'b1;
							IntE_FF1 <= 1'b0;
						end else if (IntE_FF1 && INT_s && Prefix == 2'b00 && !SetEI && ((MCycle == 3'b001 && !Halt_FF) || Mode != 3)) begin
							// GB: Interrupt only on single cycle instructions and not Halted
							IntCycle <= 1'b1;
							IntE_FF1 <= 1'b0;
							IntE_FF2 <= 1'b0;
						end else if (Halt_FF && INT_s && Mode == 3) begin
							Halt_FF <= 1'b0;
						end
					end else begin
						MCycle <= MCycle + 3'd1;
					end
				end
			end else begin
				if (!(Auto_Wait && !Auto_Wait_t2)) begin

					TState <= TState + 3'd1;
				end
			end
		end
		if (TState == 3'd0) begin
			M1_n <= 1'b0;
		end
	end
end

always_comb begin
	Auto_Wait = 1'b0;
	if (Mode != 3 && (IntCycle || NMICycle)) begin
		if (MCycle == 3'b001) begin
			Auto_Wait = 1'b1;
		end
	end
end

endmodule
