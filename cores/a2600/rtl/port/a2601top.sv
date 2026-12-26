// Ported from A2600Nano's VHDL (cores/a2600/README.md says how it was checked).

// A2601 Top Level Entity (ROM stored in on-chip RAM)
// Copyright 2006, 2010 Retromaster
//
//  This file is part of A2601.
//
//  A2601 is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License,
//  or any later version.
//
//  A2601 is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with A2601.  If not, see <http://www.gnu.org/licenses/>.
//

// This top level entity supports a single cartridge ROM stored in FPGA built-in
// memory (such as Xilinx Spartan BlockRAM). To generate the required cart_rom
// entity, use bin2vhdl.py found in the util directory.
//
// For more information, see the A2601 Rev B Board Schematics and project
// website at <http://retromaster.wordpress.org/a2601>.

module A2601top (
	input  logic reset,
	input  logic clk,

	output logic [3:0] aud0,
	output logic [3:0] aud1,

	output logic O_VSYNC,
	output logic O_HSYNC,
	output logic O_HBLANK,
	output logic O_VBLANK,
	output logic [6:0] O_COLU,

	input  logic p1_l,
	input  logic p1_r,
	input  logic p1_u,
	input  logic p1_d,
	input  logic p1_f,
	input  logic p1_f2,

	input  logic p2_l,
	input  logic p2_r,
	input  logic p2_u,
	input  logic p2_d,
	input  logic p2_f,
	input  logic p2_f2,

	input  logic f_paddle_ena12,
	input  logic f_paddle_ena34,

	input  logic p_1,
	input  logic [7:0] paddle_1,

	input  logic p_2,
	input  logic [7:0] paddle_2,

	input  logic p_3,
	input  logic [7:0] paddle_3,

	input  logic p_4,
	input  logic [7:0] paddle_4,

	input  logic [1:0] p_type,

	input  logic p_start,
	input  logic p_select,
	input  logic p_color,

	input  logic sc,  //SuperChip enable
	input  logic [4:0] force_bs,  // forced bank switch type
	output logic [15:0] rom_a,
	input  logic [7:0] rom_do,
	input  logic [16:0] rom_size,

	input  logic pause,

	input  logic pal,
	input  logic [1:0] p_dif,
	input  logic decomb
);

logic [14:0] a_ram;
logic [7:0] pa;
logic [7:0] pb;
logic inpt4;
logic inpt5;
logic au0;
logic au1;
logic [3:0] av0;
logic [3:0] av1;

logic rst = 1'b1;
logic old_rst = 1'b1;
logic [4:0] sys_clk_dvdr = 5'b0_0000;

logic ph0_en;

logic hsyn;
logic vsyn;

logic [3:0] ctrl_cntr;
logic p_fn;

logic [12:0] rst_cntr = 13'd0;
logic sc_clk;
logic sc_r;
logic [7:0] sc_d_out;
logic [10:0] sc_a;
logic [10:0] clr_a;

logic [3:0] bank = 4'b0000;
logic [4:0] banks32 = 5'b0_0000;
logic last_1FF0;
logic [1:0] tf_bank;
logic [2:0] e0_bank;
logic [2:0] e0_bank0 = 3'b000;
logic [2:0] e0_bank1 = 3'b000;
logic [2:0] e0_bank2 = 3'b000;

logic FE_latch = 1'b0;

logic [2:0] e7_bank0;  // 1000-17ff
logic [1:0] e7_rambank;  // 1800-19ff

logic [12:0] cpu_a;
logic [7:0] cpu_d;  // the data bus
logic [7:0] cart_d;  // what the cartridge puts on it

localparam logic [4:0] BANK00 = 5'b0_0000;
localparam logic [4:0] BANKF8 = 5'b0_0001;
localparam logic [4:0] BANKF6 = 5'b0_0010;
localparam logic [4:0] BANKFE = 5'b0_0011;
localparam logic [4:0] BANKE0 = 5'b0_0100;
localparam logic [4:0] BANK3F = 5'b0_0101;
localparam logic [4:0] BANKF4 = 5'b0_0110;
localparam logic [4:0] BANKP2 = 5'b0_0111;
localparam logic [4:0] BANKFA = 5'b0_1000;  // CBS RAM Plus 12k
localparam logic [4:0] BANKCV = 5'b0_1001;
localparam logic [4:0] BANK2K = 5'b0_1010;
localparam logic [4:0] BANKUA = 5'b0_1011;
localparam logic [4:0] BANKE7 = 5'b0_1100;  // M-network 16k
localparam logic [4:0] BANKF0 = 5'b0_1101;  // Megaboy 64K
localparam logic [4:0] BANK32 = 5'b0_1110;  // Multicart
localparam logic [4:0] BANKAR = 5'b0_1111;  // Aracdia Super charger
localparam logic [4:0] BANK3E = 5'b1_0000;  // 512K ROM 256k RAM
localparam logic [4:0] BANKSB = 5'b1_0001;  // Super Banking
localparam logic [4:0] BANKWD = 5'b1_0010;
localparam logic [4:0] BANKEF = 5'b1_0011;  // 16k
localparam logic [4:0] BANKDPCP = 5'b1_0100;  // Harmony DPC+
localparam logic [4:0] BANKCTY = 5'b1_0101;
localparam logic [4:0] BANKCDF = 5'b1_0110;

logic [4:0] bss;  //bank switching method

logic paddle_ena12 = 1'b0;
logic paddle_ena34 = 1'b0;

logic inpt03_chg;
logic inpt0;
logic pd0;
logic inpt1;
logic pd1;
logic inpt2;
logic pd2;
logic inpt3;
logic pd3;

//- DPC signals

logic [7:0] soundAmplitudes [0:7] = '{8'h00, 8'h04, 8'h05, 8'h09, 8'h06, 8'h0a, 8'h0b, 8'h0f};

logic [7:0] DpcMusicModes [2:0] = '{default: '0};
logic [7:0] DpcMusicFlags [2:0] = '{default: '0};
logic [7:0] DpcTops [0:7] = '{default: '0};
logic [7:0] DpcBottoms [0:7] = '{default: '0};
logic [7:0] DpcFlags [0:7] = '{default: '0};
logic [10:0] DpcCounters [7:0] = '{default: '0};
logic [7:0] DpcRandom = 8'h01;
logic DpcWrite = 1'b0;
logic [15:0] DpcClocks = '0;
logic [3:0] clk_music = '0;  // 3 e o melhor
logic [9:0] DpcClockDivider;

A2601 ms_A2601 (
	.clk       (clk),
	.rst       (rst),
	.pause     (pause),
	.din       (cart_d),
	.dout      (cpu_d),
	.a         (cpu_a),
	.pa        (pa),
	.pb        (pb),
	.inpt03_chg(inpt03_chg),
	.inpt0     (inpt0),
	.inpt1     (inpt1),
	.inpt2     (inpt2),
	.inpt3     (inpt3),
	.inpt4     (inpt4),
	.inpt5     (inpt5),
	.colu      (O_COLU),
	.vsyn      (vsyn),
	.hsyn      (hsyn),
	.hblank    (O_HBLANK),
	.vblank    (O_VBLANK),
	.au0       (au0),
	.au1       (au1),
	.av0       (av0),
	.av1       (av1),
	.ph0_en_out(ph0_en),
	.pal       (pal),
	.decomb    (decomb),
	.r         (),
	.csyn      (),
	.ph0_out   (),
	.ph2_out   (),
	.ph2_en_out()
);

assign O_HSYNC = hsyn;
assign O_VSYNC = vsyn;

always_ff @(posedge clk) begin
	if (ph0_en) begin
		rst <= reset;
	end
end

always_ff @(posedge clk) begin
	if (!p1_f || !f_paddle_ena12) begin
		paddle_ena12 <= 1'b0;
	end
	if (!p_1 || !p_2 || f_paddle_ena12) begin
		paddle_ena12 <= 1'b1;
	end
	if (!p2_f || !f_paddle_ena34) begin
		paddle_ena34 <= 1'b0;
	end
	if (!p_3 || !p_4 || f_paddle_ena34) begin
		paddle_ena34 <= 1'b1;
	end
end

assign pb[3] = p_color;  //b/w / colour
assign pb[6] = p_dif[0];  // p1/left difficulty
assign pb[7] = p_dif[1];  // p2/right difficulty
assign pb[5] = 1'b1;  //nc ?
assign pb[4] = 1'b1;  //nc
assign pb[2] = 1'b1;  //nc
assign pb[1] = p_select;
assign pb[0] = p_start;

assign pa[7:4] = !paddle_ena12 ? {p1_r, p1_l, p1_d, p1_u} : {p_1, p_2, 2'b11};
assign pa[3:0] = !paddle_ena34 ? {p2_r, p2_l, p2_d, p2_u} : {p_3, p_4, 2'b11};

paddle paddle0 (
	.clk  (clk),
	.hsync(hsyn),
	.inp  (paddle_1),
	.rst  (inpt03_chg),
	.o    (pd0)
);
paddle paddle1 (
	.clk  (clk),
	.hsync(hsyn),
	.inp  (paddle_2),
	.rst  (inpt03_chg),
	.o    (pd1)
);
paddle paddle2 (
	.clk  (clk),
	.hsync(hsyn),
	.inp  (paddle_3),
	.rst  (inpt03_chg),
	.o    (pd2)
);
paddle paddle3 (
	.clk  (clk),
	.hsync(hsyn),
	.inp  (paddle_4),
	.rst  (inpt03_chg),
	.o    (pd3)
);

assign inpt0 = paddle_ena12 ? pd0 : 1'b1;
assign inpt1 = paddle_ena12 ? pd1 : p1_f2;
assign inpt2 = paddle_ena34 ? pd2 : 1'b1;
assign inpt3 = paddle_ena34 ? pd3 : p2_f2;
assign inpt4 = p1_f | paddle_ena12;
assign inpt5 = p2_f | paddle_ena34;

assign aud0 = au0 ? av0 : 4'b0000;
assign aud1 = au1 ? av1 : 4'b0000;

ramx8 #(.addr_width(11)) ram (
	.clk  (clk),
	.r    (sc_r),
	.d_in (cpu_d),
	.d_out(sc_d_out),
	.a    (sc_a)
);

assign sc_r = 
	rst ? 1'b0 :
	bss == BANKCV && cpu_a[12:10] == 3'b100 ? 1'b1 :
	bss == BANKCV && cpu_a[12:10] == 3'b101 ? 1'b0 :
	bss == BANKFA && cpu_a[12:8] == 5'b1_0001 ? 1'b1 :
	bss == BANKFA && cpu_a[12:8] == 5'b1_0000 ? 1'b0 :
	bss == BANKE7 && cpu_a[12:11] == 2'b10 && (cpu_a[10] || e7_bank0 != 3'b111) ? 1'b1 :
	bss == BANKE7 && cpu_a[12:10] == 3'b100 && e7_bank0 == 3'b111 ? 1'b0 :
	bss == BANKE7 && cpu_a[12:8] == 5'b1_1001 ? 1'b1 :
	bss == BANKE7 && cpu_a[12:8] == 5'b1_1000 ? 1'b0 :
	(cpu_a[12:7] == 6'b10_0000 && sc) || reset ? 1'b0 :
	1'b1;
// 1400 - 17ff
// 1000-13ff

assign sc_a = 
	rst ? clr_a :
	bss == BANKCV ? {1'b0, cpu_a[9:0]} :
	bss == BANKFA ? {3'b000, cpu_a[7:0]} :
	bss == BANKE7 && cpu_a[12:11] == 2'b10 ? {1'b0, cpu_a[9:0]} :
	bss == BANKE7 && cpu_a[12:9] == 4'b1100 ? {1'b1, e7_rambank, cpu_a[7:0]} :
	{4'b0000, cpu_a[6:0]};

// ROM and SC output
always_comb begin : p3
	logic [2:0] ampI_v;
	logic [7:0] masked0_v;
	logic [7:0] masked1_v;
	logic [7:0] masked2_v;
	int newlow_v;
	ampI_v = '0;
	masked0_v = '0;
	masked1_v = '0;
	masked2_v = '0;
	newlow_v = 0;

	cart_d = 8'hFF;

	if (bss == BANKP2 && cpu_a >= 13'b1_0000_0000_1000 && cpu_a <= 13'b1_0000_0000_1111) begin  // DPC READ - 0x1008 to 0x100f (read graphics from extra 2kb)
		cart_d = rom_do;
	end else if (bss == BANKP2 && cpu_a >= 13'b1_0000_0001_0000 && cpu_a <= 13'b1_0000_0001_0111) begin  // DPC READ - 0x1010 to 0x1017 (read graphics from extra 2kb ANDed)
		cart_d = rom_do & DpcFlags[cpu_a[2:0]];
	end else if (bss == BANKP2 && cpu_a >= 13'b1_0000_0000_0000 && cpu_a <= 13'b1_0000_0000_0011) begin  // DPC READ - 0x1000 to 0x1003 (random number)
		cart_d = DpcRandom;
	end else if (bss == BANKP2 && cpu_a >= 13'b1_0000_0000_0100 && cpu_a <= 13'b1_0000_0000_0111) begin  // DPC READ - 0x1004 to 0x1007 (Sound)
		ampI_v = 3'b000;

		if (DpcMusicModes[0][4] && DpcMusicFlags[0][4]) begin
			ampI_v[0] = 1'b1;
		end
		if (DpcMusicModes[1][4] && DpcMusicFlags[1][4]) begin
			ampI_v[1] = 1'b1;
		end
		if (DpcMusicModes[2][4] && DpcMusicFlags[2][4]) begin
			ampI_v[2] = 1'b1;
		end

		cart_d = soundAmplitudes[ampI_v];

	end else if (bss == BANKP2 && cpu_a >= 13'b1_0000_0011_1000 && cpu_a <= 13'b1_0000_0011_1111) begin  // DPC READ -  0x1038 to 0x103f (Flags)
		cart_d = DpcFlags[cpu_a[2:0]];
	end else if (bss == BANKP2 && cpu_a >= 13'b1_0000_0100_0000 && cpu_a <= 13'b1_0000_0111_1111) begin
		cart_d = 8'hFF;

	end else if (bss == BANKCV && cpu_a[12:10] == 3'b100) begin
		cart_d = sc_d_out;
	end else if (bss == BANKCV && cpu_a[12:10] == 3'b101) begin
		cart_d = 8'hFF;
	end else if (bss == BANKFA && cpu_a[12:8] == 5'b1_0001) begin
		cart_d = sc_d_out;
	end else if (bss == BANKFA && cpu_a[12:8] == 5'b1_0000) begin
		cart_d = 8'hFF;

	end else if (bss == BANKE7 && cpu_a[12:10] == 3'b101 && e7_bank0 == 3'b111) begin
		cart_d = sc_d_out;
	end else if (bss == BANKE7 && cpu_a[12:10] == 3'b100 && e7_bank0 == 3'b111) begin
		cart_d = 8'hFF;
	end else if (bss == BANKE7 && cpu_a[12:8] == 5'b1_1001) begin
		cart_d = sc_d_out;
	end else if (bss == BANKE7 && cpu_a[12:8] == 5'b1_1000) begin
		cart_d = 8'hFF;

	end else if (cpu_a[12:7] == 6'b10_0001 && sc) begin
		cart_d = sc_d_out;
	end else if (cpu_a[12:7] == 6'b10_0000 && sc) begin
		cart_d = 8'hFF;
	end else if (cpu_a[12]) begin
		cart_d = rom_do;
	end else begin
		cart_d = 8'hFF;
	end
end

always_comb
	case (cpu_a[11:10])
		2'b00: e0_bank = e0_bank0;
		2'b01: e0_bank = e0_bank1;
		2'b10: e0_bank = e0_bank2;
		2'b11: e0_bank = 3'b111;
		default: e0_bank = 3'bx;
	endcase

assign tf_bank = !cpu_a[11] ? bank[1:0] : 2'b11;

assign rom_a = 
	bss == BANKE0 ? {3'b000, e0_bank, cpu_a[9:0]} :
	bss == BANK3F ? {3'b000, tf_bank, cpu_a[10:0]} :
	bss == BANKP2 && cpu_a >= 13'b1_0000_0000_1000 && cpu_a <= 13'b1_0000_0001_0111 ? {5'b0_0100, ~DpcCounters[cpu_a[2:0]][10:0]} :
	bss == BANKCV ? {5'b0_0000, cpu_a[10:0]} :
	bss == BANK2K ? {5'b0_0000, cpu_a[10:0]} :
	bss == BANKE7 && cpu_a[12:11] == 2'b10 ? {2'b00, e7_bank0, cpu_a[10:0]} :
	bss == BANKE7 && (cpu_a[12:11] == 2'b11 || cpu_a[12:10] == 3'b101) ? {5'b0_0111, cpu_a[10:0]} :
	bss == BANK32 ? {banks32, cpu_a[10:0]} :
	{bank[3:0], cpu_a[11:0]};

always_ff @(posedge clk) begin : bankswch
	int w_index_v;
	logic [12:0] addr_v;
	logic [10:0] DpcCounterNext;
	if (ph0_en) begin
		old_rst <= rst;
		clr_a <= clr_a + 11'd1;
		if (rst) begin
			bank <= bss == BANKF8 ? 4'b0001 : 4'b0000;	// (Congo Bongo can't start in the first)
			last_1FF0 <= 1'b0;
			e0_bank0 <= 3'b000;
			e0_bank1 <= 3'b000;
			e0_bank2 <= 3'b000;
			if (!old_rst) begin
				banks32 <= banks32 + 5'd1;
			end
			if (bss != BANK32) begin
				banks32 <= 5'b0_0000;
			end
		end else begin
			case (bss)
				BANKFA: begin
					if (cpu_a == 13'b1_1111_1111_1000) begin
						bank <= 4'b0000;
					end else if (cpu_a == 13'b1_1111_1111_1001) begin
						bank <= 4'b0001;
					end else if (cpu_a == 13'b1_1111_1111_1010) begin
						bank <= 4'b0010;
					end
				end
				BANKF8: begin
					if (cpu_a == 13'b1_1111_1111_1000) begin
						bank <= 4'b0000;
					end else if (cpu_a == 13'b1_1111_1111_1001) begin
						bank <= 4'b0001;
					end
				end
				BANKF6: begin
					if (cpu_a == 13'b1_1111_1111_0110) begin
						bank <= 4'b0000;
					end else if (cpu_a == 13'b1_1111_1111_0111) begin
						bank <= 4'b0001;
					end else if (cpu_a == 13'b1_1111_1111_1000) begin
						bank <= 4'b0010;
					end else if (cpu_a == 13'b1_1111_1111_1001) begin
						bank <= 4'b0011;
					end
				end
				BANKF4: begin
					if (cpu_a == 13'b1_1111_1111_0100) begin
						bank <= 4'b0000;
					end else if (cpu_a == 13'b1_1111_1111_0101) begin
						bank <= 4'b0001;
					end else if (cpu_a == 13'b1_1111_1111_0110) begin
						bank <= 4'b0010;
					end else if (cpu_a == 13'b1_1111_1111_0111) begin
						bank <= 4'b0011;
					end else if (cpu_a == 13'b1_1111_1111_1000) begin
						bank <= 4'b0100;
					end else if (cpu_a == 13'b1_1111_1111_1001) begin
						bank <= 4'b0101;
					end else if (cpu_a == 13'b1_1111_1111_1010) begin
						bank <= 4'b0110;
					end else if (cpu_a == 13'b1_1111_1111_1011) begin
						bank <= 4'b0111;
					end
				end
				BANKP2: begin  // DPC - included by Victor Trucco - 25/05/2018
					if (cpu_a != addr_v) begin  // single execution for each cpu address
						addr_v = cpu_a;

						if (cpu_a[12]) begin  // A12 - HIGH
							w_index_v = cpu_a[2:0];
							if (cpu_a[12:6] == 7'b100_0000) begin  // DPC READ - 0x1000 to 0x103F (1 0000 0000 0000 to 1 0000 0011 1111)

								case (cpu_a[5:3])
									3'b000: begin  // 0x1000 to 0x1007 - random number and music fetcher
										if (!cpu_a[2]) begin  // 0x1000 to 0x1003
											// random number read
											DpcRandom <= {DpcRandom[6:0], ~(DpcRandom[7] ^ DpcRandom[5] ^ DpcRandom[4] ^ DpcRandom[3])};
										end
									end
									default: ;
								endcase

								// Clock the selected data fetcher's counter if needed
								DpcCounterNext = DpcCounters[w_index_v];
								if (w_index_v < 5 || (w_index_v >= 5 && DpcMusicModes[w_index_v - 5][4])) begin
									DpcCounterNext = DpcCounters[w_index_v] - 11'd1;
								end

								DpcCounters[w_index_v] <= DpcCounterNext;
								// Update flag register for selected data fetcher
								if (DpcCounterNext[7:0] == DpcTops[w_index_v]) begin
									DpcFlags[w_index_v] <= 8'hff;
								end else if (DpcCounterNext[7:0] == DpcBottoms[w_index_v]) begin
									DpcFlags[w_index_v] <= 8'h00;
								end

							end else if (cpu_a[12:6] == 7'b100_0001) begin  // DPC WRITE - 0x1040 to 0x107F (1 0000 0100 0000 to 1 0000 0111 1111)
								case (cpu_a[5:3])
									3'b000: begin  //0x1040 to 0x1047
										// DFx top count
										DpcTops[w_index_v] <= cpu_d;
										if (DpcCounters[w_index_v][7:0] == cpu_d) begin
											DpcFlags[w_index_v] <= 8'hff;
										end else begin
											DpcFlags[w_index_v] <= 8'h00;
										end
									end
									3'b001: begin  // 0x1048 to 0x104F
										// DFx bottom count
										DpcBottoms[w_index_v] <= cpu_d;
									end
									3'b010: begin  // 0x1050 to 0x1057
										// DFx counter low
										DpcCounters[w_index_v][7:0] <= cpu_d;
									end
									3'b011: begin  // 0x1058 to 105F
										// DFx counter high
										DpcCounters[w_index_v][10:8] <= cpu_d[2:0];
										if (w_index_v >= 5) begin  // 0x105D to 0x105F
											DpcMusicModes[w_index_v - 5] <= {3'b000, cpu_d[4], 4'b0000};  // Music On or Off
										end
									end
									3'b110: begin  // 0x1070 to 0x1077
										DpcRandom <= 8'h01;
									end
									default: ;
								endcase
							end else begin
								// bank switch F8 style
								if (cpu_a == 13'b1_1111_1111_1000) begin
									bank <= 4'b0000;
								end else if (cpu_a == 13'b1_1111_1111_1001) begin
									bank <= 4'b0001;
								end
							end
						end
					end
				end
				BANKFE: begin  // BANK FE fixed by Victor Trucco - 24/05/2018
					// Decathlon, Robot Tank, Thwocke
					// If was latched, check the 5th bit of the data bus for the bank-switch
					if (FE_latch) begin
						bank <= {3'b000, ~cpu_d[5]};
					end

					// Access at 0x01fe trigger the latch, but on the next cpu cycle
					if (cpu_a[12:0] == 13'b0_0001_1111_1110) begin  // 0x01FE
						FE_latch <= 1'b1;
					end else begin
						FE_latch <= 1'b0;
					end
				end
				BANKE0: begin
					if (cpu_a[12:4] == 9'b1_1111_1110 && !cpu_a[3]) begin
						e0_bank0 <= cpu_a[2:0];
					end else if (cpu_a[12:4] == 9'b1_1111_1110 && cpu_a[3]) begin
						e0_bank1 <= cpu_a[2:0];
					end else if (cpu_a[12:4] == 9'b1_1111_1111 && !cpu_a[3]) begin
						e0_bank2 <= cpu_a[2:0];
					end
				end
				BANK3F: begin
					if (cpu_a == 13'b0_0000_0011_1111) begin
						bank[1:0] <= cpu_d[1:0];
					end
				end
				BANKUA: begin
					if (cpu_a == 13'b0_0010_0010_0000) begin
						bank <= 4'b0000;
					end else if (cpu_a == 13'b0_0010_0100_0000) begin
						bank <= 4'b0001;
					end
				end
				BANKE7: begin
					if (cpu_a[12:4] == 9'b1_1111_1110) begin
						if (!cpu_a[3]) begin
							e7_bank0 <= cpu_a[2:0];  // FE0-FE7
						end else if (!cpu_a[2]) begin
							e7_rambank <= cpu_a[1:0];  // FE8-FEB
						end
					end
				end
				BANKF0: begin
					if (cpu_a == 13'b1_1111_1111_0000) begin
						if (!last_1FF0) begin
							bank <= bank + 4'd1;
						end
						last_1FF0 <= 1'b1;
					end else begin
						last_1FF0 <= 1'b0;
					end
				end
				BANKAR: ;
				BANK3E: ;
				BANKSB: ;
				BANKWD: ;
				BANKEF: ;
				BANKDPCP: ;
				BANKCTY: ;
				BANKCDF: ;
				default: ;
			endcase
		end
	end
end

// derive banking scheme from cartridge size
always_comb begin
	if (force_bs != 5'b0_0000) begin
		bss = force_bs;
	end else if (rom_size == 17'd0) begin
		bss = BANK00;
	end else if (rom_size <= 17'b0_0000_1000_0000_0000) begin  // 2k and less
		bss = BANK2K;
	end else if (rom_size <= 17'b0_0001_0000_0000_0000) begin  // 4k and less
		bss = BANK00;
	end else if (rom_size <= 17'b0_0010_0000_0000_0000) begin  // 8k and less
		bss = BANKF8;
	end else if (rom_size <= 17'b0_0011_0000_0000_0000) begin  // 12k and less
		bss = BANKFA;
	end else if (rom_size <= 17'b0_0100_0000_0000_0000) begin  // 16k and less
		bss = BANKF6;
	end else if (rom_size <= 17'b0_1000_0000_0000_0000) begin  // 32k and less
		bss = BANKF4;
	end else if (rom_size <= 17'b1_0000_0000_0000_0000) begin  // 64k and less
		bss = BANK32;
	end else begin
		bss = BANK00;
	end
end

always_ff @(posedge clk) begin
	DpcClockDivider <= DpcClockDivider + 10'd1;
	if (DpcClockDivider == 10'd342) begin  //(~ 10.5 kHz)
		DpcClockDivider <= '0;
	end
	if (DpcClockDivider == 10'd0) begin
		DpcClocks <= DpcClocks + 16'd1;
		if (8'(DpcClocks % (DpcTops[5] + 8'd1)) > DpcBottoms[5]) begin
			DpcMusicFlags[0] <= 8'hff;
		end else begin
			DpcMusicFlags[0] <= 8'h00;
		end
		if (8'(DpcClocks % (DpcTops[6] + 8'd1)) > DpcBottoms[6]) begin
			DpcMusicFlags[1] <= 8'hff;
		end else begin
			DpcMusicFlags[1] <= 8'h00;
		end
		if (8'(DpcClocks % (DpcTops[7] + 8'd1)) > DpcBottoms[7]) begin
			DpcMusicFlags[2] <= 8'hff;
		end else begin
			DpcMusicFlags[2] <= 8'h00;
		end
	end
end

endmodule
