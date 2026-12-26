// Ported from A2600Nano's VHDL (cores/a2600/README.md says how it was checked).

// TV Interface Adapter (TIA)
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

package TIA_common_pkg;

	localparam logic [5:0] A_VSYNC = 6'b00_0000;
	localparam logic [5:0] A_VBLANK = 6'b00_0001;
	localparam logic [5:0] A_WSYNC = 6'b00_0010;
	localparam logic [5:0] A_RSYNC = 6'b00_0011;
	localparam logic [5:0] A_NUSIZ0 = 6'b00_0100;
	localparam logic [5:0] A_NUSIZ1 = 6'b00_0101;
	localparam logic [5:0] A_COLUP0 = 6'b00_0110;
	localparam logic [5:0] A_COLUP1 = 6'b00_0111;
	localparam logic [5:0] A_COLUPF = 6'b00_1000;
	localparam logic [5:0] A_COLUBK = 6'b00_1001;
	localparam logic [5:0] A_CTRLPF = 6'b00_1010;
	localparam logic [5:0] A_REFP0 = 6'b00_1011;
	localparam logic [5:0] A_REFP1 = 6'b00_1100;
	localparam logic [5:0] A_PF0 = 6'b00_1101;
	localparam logic [5:0] A_PF1 = 6'b00_1110;
	localparam logic [5:0] A_PF2 = 6'b00_1111;
	localparam logic [5:0] A_RESP0 = 6'b01_0000;
	localparam logic [5:0] A_RESP1 = 6'b01_0001;
	localparam logic [5:0] A_RESM0 = 6'b01_0010;
	localparam logic [5:0] A_RESM1 = 6'b01_0011;
	localparam logic [5:0] A_RESBL = 6'b01_0100;
	localparam logic [5:0] A_AUDC0 = 6'b01_0101;
	localparam logic [5:0] A_AUDC1 = 6'b01_0110;
	localparam logic [5:0] A_AUDF0 = 6'b01_0111;
	localparam logic [5:0] A_AUDF1 = 6'b01_1000;
	localparam logic [5:0] A_AUDV0 = 6'b01_1001;
	localparam logic [5:0] A_AUDV1 = 6'b01_1010;
	localparam logic [5:0] A_GRP0 = 6'b01_1011;
	localparam logic [5:0] A_GRP1 = 6'b01_1100;
	localparam logic [5:0] A_ENAM0 = 6'b01_1101;
	localparam logic [5:0] A_ENAM1 = 6'b01_1110;
	localparam logic [5:0] A_ENABL = 6'b01_1111;
	localparam logic [5:0] A_HMP0 = 6'b10_0000;
	localparam logic [5:0] A_HMP1 = 6'b10_0001;
	localparam logic [5:0] A_HMM0 = 6'b10_0010;
	localparam logic [5:0] A_HMM1 = 6'b10_0011;
	localparam logic [5:0] A_HMBL = 6'b10_0100;
	localparam logic [5:0] A_VDELP0 = 6'b10_0101;
	localparam logic [5:0] A_VDELP1 = 6'b10_0110;
	localparam logic [5:0] A_VDELBL = 6'b10_0111;
	localparam logic [5:0] A_RESMP0 = 6'b10_1000;
	localparam logic [5:0] A_RESMP1 = 6'b10_1001;
	localparam logic [5:0] A_HMOVE = 6'b10_1010;
	localparam logic [5:0] A_HMCLR = 6'b10_1011;
	localparam logic [5:0] A_CXCLR = 6'b10_1100;

	localparam logic [3:0] A_CXM0P = 4'b0000;
	localparam logic [3:0] A_CXM1P = 4'b0001;
	localparam logic [3:0] A_CXP0FB = 4'b0010;
	localparam logic [3:0] A_CXP1FB = 4'b0011;
	localparam logic [3:0] A_CXM0FB = 4'b0100;
	localparam logic [3:0] A_CXM1FB = 4'b0101;
	localparam logic [3:0] A_CXBLPF = 4'b0110;
	localparam logic [3:0] A_CXPPMM = 4'b0111;
	localparam logic [3:0] A_INPT0 = 4'b1000;
	localparam logic [3:0] A_INPT1 = 4'b1001;
	localparam logic [3:0] A_INPT2 = 4'b1010;
	localparam logic [3:0] A_INPT3 = 4'b1011;
	localparam logic [3:0] A_INPT4 = 4'b1100;
	localparam logic [3:0] A_INPT5 = 4'b1101;

endpackage
