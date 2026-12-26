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

module lfsr6 (
	input  logic clk,
	input  logic prst,
	input  logic cnt,
	output logic [5:0] o
);

logic [5:0] d;
logic prst_l = 1'b1;

assign o = d;

always_ff @(posedge clk) begin
	if (prst && !prst_l) begin
		prst_l <= 1'b1;
	end else if (cnt) begin
		prst_l <= 1'b0;
	end
	if (cnt) begin
		if (prst_l) begin
			d <= 6'b00_0000;
		end else begin
			d <= {~(d[0] ^ d[1]), d[5:1]};
		end
	end
end

endmodule

module cntr2 (
	input  logic clk,
	input  logic rst,
	input  logic en,
	output logic [1:0] o
);

logic [1:0] d = 2'b00;

assign o = d;

always_ff @(posedge clk) begin
	//      if (rst = '1') then
	//          d <= "00";
	if (rst) begin
		d <= 2'b00;
	end else if (en) begin
		case (d)
			2'b00: d <= 2'b10;
			2'b10: d <= 2'b11;
			2'b11: d <= 2'b01;
			2'b01: d <= 2'b00;
			default: ;
		endcase
	end
end

endmodule

module cntr3 (
	input  logic clk,
	input  logic rst,
	input  logic en,
	output logic [2:0] o
);

logic [2:0] d = 3'b000;

assign o = d;

always_ff @(posedge clk) begin
	if (rst) begin
		d <= 3'b000;
	end else if (en) begin
		d <= d + 3'd1;
	end
end

endmodule

module audio
	import TIA_common_pkg::*;
(
	input  logic clk,
	input  logic cnt,
	input  logic [4:0] freq,
	input  logic [3:0] ctrl,
	output logic ao
);

logic [4:0] dvdr = 5'b0_0000;
logic [3:0] sr4 = 4'b0000;
logic [4:0] sr5 = 5'b0_0000;
logic sr5_tap;
logic sr4_in;
logic sr5_in;
logic sr4_cnt;
logic sr5_cnt;

always_ff @(posedge clk) begin
	if (cnt) begin
		if (sr4_cnt) begin
			sr4 <= {sr4_in, sr4[3:1]};
		end
		if (sr5_cnt) begin
			sr5 <= {sr5_in, sr5[4:1]};
		end
		if (dvdr == freq) begin
			dvdr <= 5'b0_0000;
		end else begin
			dvdr <= dvdr + 5'd1;
		end
	end
end

assign sr5_in = ctrl == 4'b0000 || sr5_tap || (sr5 == 5'b0_0000 && (ctrl[0] || ctrl[1] || sr4 == 4'b1111));

assign sr4_in = ctrl == 4'b0000 || (ctrl[3:2] == 2'b00 && (sr4 == 4'b1111 || ~(sr4[1] ^ sr4[0]))) ||
	(ctrl[3:2] == 2'b11 && (sr4[3:1] == 3'b101 || !sr4[1])) || (ctrl[3:2] == 2'b01 && !sr4[3]) ||
	(ctrl[3:2] == 2'b10 && sr5[0]);

assign sr5_tap = ctrl[1:0] == 2'b00 ? sr5[0] ^ sr4[0] : sr5[0] ^ sr5[3];

assign sr5_cnt = dvdr == freq;  // CHECKME

assign sr4_cnt = dvdr == freq && ((ctrl[1:0] == 2'b10 && sr5[4:1] == 4'b0001) || (ctrl[1:0] == 2'b11 && sr5[0]) || !ctrl[1]);

assign ao = sr4[0];

endmodule

module player (
	input  logic clk,
	input  logic prst,
	input  logic count,
	input  logic [2:0] nusiz,
	input  logic reflect,
	input  logic [7:0] grpnew,
	input  logic [7:0] grpold,
	input  logic vdel,
	output logic mrst,
	output logic pix
);

logic [5:0] lfsr_out;
logic lfsr_rst;
logic lfsr_cnt;

logic [1:0] cntr_out;
logic cntr_rst;
logic cntr_en;

logic [2:0] scan_out;
logic scan_clk = 1'b0;
logic scan_en = 1'b0;
logic scan_cnt;

logic start = 1'b0;

logic [2:0] scan_adr;

logic [1:0] pix_sel;

logic ph0;
logic ph1;
logic ph1_edge;
logic fstob;

lfsr6 lfsr (
	.clk (clk),
	.prst(lfsr_rst),
	.cnt (lfsr_cnt),
	.o   (lfsr_out)
);
cntr2 cntr (
	.clk(clk),
	.rst(cntr_rst),
	.en (cntr_en),
	.o  (cntr_out)
);
cntr3 scan (
	.clk(clk),
	.rst(1'b0),
	.en (scan_cnt),
	.o  (scan_out)
);

assign ph0 = cntr_out == 2'b00;
assign ph1_edge = cntr_out == 2'b10;
assign ph1 = cntr_out == 2'b11;

assign cntr_rst = prst;
assign cntr_en = count;

assign lfsr_rst = lfsr_out == 6'b10_1101 || lfsr_out == 6'b11_1111 || prst;
assign lfsr_cnt = ph1_edge && count;

assign mrst = fstob && scan_out == 3'b001;

always_ff @(posedge clk) begin
	if (count) begin
		if (ph1_edge) begin
			if (lfsr_out == 6'b10_1101 || (lfsr_out == 6'b11_1000 && (nusiz == 3'b001 || nusiz == 3'b011)) ||
				(lfsr_out == 6'b10_1111 && (nusiz == 3'b011 || nusiz == 3'b010 || nusiz == 3'b110)) ||
				(lfsr_out == 6'b11_1001 && (nusiz == 3'b100 || nusiz == 3'b110))) begin
				start <= 1'b1;
				if (lfsr_out == 6'b10_1101) begin
					fstob <= 1'b1;
				end else begin
					fstob <= 1'b0;
				end
			end else begin
				start <= 1'b0;
			end
		end
	end
end

always_ff @(posedge clk) begin
	if (count) begin
		if (scan_clk) begin
			if (start) begin
				scan_en <= 1'b1;
			end else if (scan_out == 3'b111) begin
				scan_en <= 1'b0;
			end
		end
	end
end

always_ff @(posedge clk) begin
	if (count) begin
		if (nusiz == 3'b111) begin
			scan_clk <= ph1;
		end else if (nusiz == 3'b101) begin
			scan_clk <= ph0 | ph1;
		end else begin
			scan_clk <= 1'b1;
		end
	end
end

assign scan_adr = reflect ? scan_out : ~scan_out;

assign scan_cnt = scan_en & scan_clk & count;

assign pix_sel = {scan_en, vdel};
always_comb
	case (pix_sel)
		2'b10: pix = grpnew[scan_adr];
		2'b11: pix = grpold[scan_adr];
		default: pix = 1'b0;
	endcase

endmodule

module missile (
	input  logic clk,
	input  logic prst,
	input  logic count,
	input  logic enable,
	input  logic [2:0] nusiz,
	input  logic [1:0] size,
	output logic pix
);

logic [5:0] lfsr_out;
logic lfsr_rst;
logic lfsr_cnt;

logic [1:0] cntr_out;
logic cntr_rst;
logic cntr_en;

logic start1 = 1'b0;
logic start2 = 1'b0;

logic ph1;
logic ph1_edge;

lfsr6 lfsr (
	.clk (clk),
	.prst(lfsr_rst),
	.cnt (lfsr_cnt),
	.o   (lfsr_out)
);
cntr2 cntr (
	.clk(clk),
	.rst(cntr_rst),
	.en (cntr_en),
	.o  (cntr_out)
);

assign ph1_edge = cntr_out == 2'b10;
assign ph1 = cntr_out == 2'b11;

assign cntr_rst = prst;
assign cntr_en = count;

assign lfsr_rst = lfsr_out == 6'b10_1101 || lfsr_out == 6'b11_1111 || prst;
assign lfsr_cnt = ph1_edge && count;

always_ff @(posedge clk) begin
	if (ph1_edge) begin
		if (lfsr_out == 6'b10_1101 || (lfsr_out == 6'b11_1000 && (nusiz == 3'b001 || nusiz == 3'b011)) ||
			(lfsr_out == 6'b10_1111 && (nusiz == 3'b011 || nusiz == 3'b010 || nusiz == 3'b110)) ||
			(lfsr_out == 6'b11_1001 && (nusiz == 3'b100 || nusiz == 3'b110))) begin
			start1 <= 1'b1;
		end else begin
			start1 <= 1'b0;
		end

		start2 <= start1;
	end
end

assign pix = enable && ((start1 && (size[1] || ph1 || (cntr_out[0] && size[0]))) || (start2 && size == 2'b11));

endmodule

module paddle (
	input  logic clk,
	input  logic hsync,
	input  logic [7:0] inp,
	input  logic rst,
	output logic o
);
logic hsync_d;
logic [7:0] uinp;
logic [7:0] cnt;
assign uinp = {~inp[7], inp[6:0]};

always_ff @(posedge clk) begin
	hsync_d <= hsync;
	if (rst) begin
		cnt <= {1'b0, uinp[7:1]} + {2'b00, uinp[7:2]};
	end else if (!hsync_d && hsync && cnt < 8'd255) begin
		cnt <= cnt + 8'd1;
	end
end

// return 1 if counter has "discharged"
assign o = cnt >= 8'd196;
endmodule

module ball (
	input  logic clk,
	input  logic prst,
	input  logic count,
	input  logic ennew,
	input  logic enold,
	input  logic vdel,
	input  logic [1:0] size,
	output logic pix
);

logic [5:0] lfsr_out;
logic lfsr_rst;
logic lfsr_cnt;

logic [1:0] cntr_out;
logic cntr_rst;
logic cntr_en;

logic start1 = 1'b0;
logic start2 = 1'b0;

logic ph1;
logic ph1_edge;

lfsr6 lfsr (
	.clk (clk),
	.prst(lfsr_rst),
	.cnt (lfsr_cnt),
	.o   (lfsr_out)
);
cntr2 cntr (
	.clk(clk),
	.rst(cntr_rst),
	.en (cntr_en),
	.o  (cntr_out)
);

assign ph1_edge = cntr_out == 2'b10;
assign ph1 = cntr_out == 2'b11;

assign cntr_rst = prst;
assign cntr_en = count;

assign lfsr_rst = lfsr_out == 6'b10_1101 || lfsr_out == 6'b11_1111 || prst;
assign lfsr_cnt = ph1_edge && count;

always_ff @(posedge clk) begin
	if (ph1_edge) begin
		if (lfsr_out == 6'b10_1101 || prst) begin
			start1 <= 1'b1;
		end else begin
			start1 <= 1'b0;
		end

		start2 <= start1;
	end
end

assign pix = ((ennew && !vdel) || (enold && vdel)) && ((start1 && (size[1] || ph1 || (cntr_out[0] &&
	size[0]))) || (start2 && size == 2'b11));

endmodule

module mux20 (
	input  logic [19:0] i,
	input  logic [4:0] a,
	input  logic rev,
	output logic o
);
logic out_fwd;
logic out_rev;
assign o = !rev ? out_fwd : out_rev;

always_comb
	case (a)
		5'b0_0000: out_rev = i[19];
		5'b0_0001: out_rev = i[18];
		5'b0_0010: out_rev = i[17];
		5'b0_0011: out_rev = i[16];
		5'b0_0100: out_rev = i[15];
		5'b0_0101: out_rev = i[14];
		5'b0_0110: out_rev = i[13];
		5'b0_0111: out_rev = i[12];
		5'b0_1000: out_rev = i[4];
		5'b0_1001: out_rev = i[5];
		5'b0_1010: out_rev = i[6];
		5'b0_1011: out_rev = i[7];
		5'b0_1100: out_rev = i[8];
		5'b0_1101: out_rev = i[9];
		5'b0_1110: out_rev = i[10];
		5'b0_1111: out_rev = i[11];
		5'b1_0000: out_rev = i[3];
		5'b1_0001: out_rev = i[2];
		5'b1_0010: out_rev = i[1];
		5'b1_0011: out_rev = i[0];
		default: out_rev = 1'bx;
	endcase

always_comb
	case (a)
		5'b0_0000: out_fwd = i[0];
		5'b0_0001: out_fwd = i[1];
		5'b0_0010: out_fwd = i[2];
		5'b0_0011: out_fwd = i[3];
		5'b0_0100: out_fwd = i[11];
		5'b0_0101: out_fwd = i[10];
		5'b0_0110: out_fwd = i[9];
		5'b0_0111: out_fwd = i[8];
		5'b0_1000: out_fwd = i[7];
		5'b0_1001: out_fwd = i[6];
		5'b0_1010: out_fwd = i[5];
		5'b0_1011: out_fwd = i[4];
		5'b0_1100: out_fwd = i[12];
		5'b0_1101: out_fwd = i[13];
		5'b0_1110: out_fwd = i[14];
		5'b0_1111: out_fwd = i[15];
		5'b1_0000: out_fwd = i[16];
		5'b1_0001: out_fwd = i[17];
		5'b1_0010: out_fwd = i[18];
		5'b1_0011: out_fwd = i[19];
		default: out_fwd = 1'bx;
	endcase

endmodule

module TIA
	import TIA_common_pkg::*;
(
	input  logic clk,
	input  logic cs,
	input  logic r,
	input  logic [5:0] a,
	input  logic [7:0] din,
	output logic [7:0] dout,
	input  logic [7:0] bus_d,
	output logic [6:0] colu,
	output logic csyn,
	output logic hsyn,
	output logic vsyn,
	output logic ohblank,
	output logic ovblank,
	output logic rdy,
	output logic ph0,
	output logic ph0_en,
	output logic ph2,
	output logic ph2_en,
	output logic au0,
	output logic au1,
	output logic [3:0] av0,
	output logic [3:0] av1,
	output logic inpt03_chg,
	input  logic inpt0,
	input  logic inpt1,
	input  logic inpt2,
	input  logic inpt3,
	input  logic inpt4,
	input  logic inpt5,
	input  logic pal,
	input  logic decomb
);

logic [5:0] h_lfsr_out;
logic h_lfsr_rst;
logic h_lfsr_cnt;

logic [1:0] h_cntr_out;
logic h_cntr_rst;

logic hsync = 1'b0;
logic cburst = 1'b0;
logic hblank = 1'b1;
logic hblank_out = 1'b1;
logic hmove = 1'b0;
logic hmove_set;
logic [3:0] hmove_cntr = 4'b1111;
logic [3:0] hmove_cntr_sl;

logic p0_rst;
logic [2:0] p0_nusiz = 3'b000;
logic p0_reflect;
logic [7:0] p0_grpnew;
logic [7:0] p0_grpold;
logic p0_vdel = 1'b0;
logic p0_pix;
logic [6:0] p0_colu;
logic [6:0] p0_colu_reg = 7'b000_0000;
logic [3:0] p0_hmove;
logic p0_count;
logic p0_ec = 1'b0;
logic p0_mrst;

logic p1_rst;
logic [2:0] p1_nusiz = 3'b000;
logic p1_reflect;
logic [7:0] p1_grpnew;
logic [7:0] p1_grpold;
logic p1_vdel = 1'b0;
logic p1_pix;
logic [6:0] p1_colu;
logic [6:0] p1_colu_reg = 7'b000_0000;
logic [3:0] p1_hmove;
logic p1_count;
logic p1_ec = 1'b0;
logic p1_mrst;

logic m0_rst;
logic m0_enable;
logic [1:0] m0_size = 2'b00;
logic m0_pix;
logic [3:0] m0_hmove;
logic m0_count;
logic m0_ec = 1'b0;
logic m0_resp0 = 1'b0;

logic m1_rst;
logic m1_enable;
logic [1:0] m1_size = 2'b00;
logic m1_pix;
logic [3:0] m1_hmove;
logic m1_count;
logic m1_ec = 1'b0;
logic m1_resp1 = 1'b0;

logic bl_rst;
logic bl_ennew;
logic bl_enold;
logic bl_vdel = 1'b0;
logic [1:0] bl_size;
logic bl_pix;
logic [3:0] bl_hmove;
logic bl_count;
logic bl_ec = 1'b0;

logic [19:0] pf_gr;
logic [4:0] pf_adr = 5'b0_0000;
logic pf_pix;
logic pf_mux_out;
logic pf_reflect;
logic pf_reverse;
logic pf_score;
logic pf_priority = 1'b0;
logic [6:0] pf_colu;
logic [6:0] pf_colu_reg = 7'b000_0000;

logic [6:0] bk_colu;
logic [6:0] bk_colu_reg = 7'b000_0000;

logic [4:0] a0_freq;
logic [3:0] a0_ctrl;
logic [3:0] a0_vol = 4'b0000;

logic [4:0] a1_freq;
logic [3:0] a1_ctrl;
logic [3:0] a1_vol = 4'b0000;

logic wsync = 1'b0;

logic vsync = 1'b0;
logic vblank = 1'b0;
logic center = 1'b0;
logic pf_cnt = 1'b0;

logic [14:0] cx = 15'd0;
logic cx_clr;

logic [1:0] clk_dvdr = 2'b01;
logic phi0 = 1'b0;
logic phi0_en = 1'b0;
logic phi2 = 1'b1;
logic phi2_d;
logic phi2_en;

logic inpt45_len = 1'b0;
logic inpt45_rst;
logic inpt4_l = 1'b1;
logic inpt5_l = 1'b1;

logic au_cnt;

logic [1:0] sec_dl = 2'b00;
logic sec;

logic hh0;
logic hh0_edge;
logic hh1;
logic hh1_edge;

//signal clk, clkx2: std_logic;

logic sync;
logic blank;

logic [6:0] int_colu = 7'b000_0000;


logic [7:0] floating_bus;

cntr2 h_cntr (
	.clk(clk),
	.rst(h_cntr_rst),
	.en (1'b1),
	.o  (h_cntr_out)
);
lfsr6 lfsr (
	.clk (clk),
	.prst(h_lfsr_rst),
	.cnt (h_lfsr_cnt),
	.o   (h_lfsr_out)
);
mux20 pf_mux (
	.i  (pf_gr),
	.a  (pf_adr),
	.rev(pf_reverse),
	.o  (pf_mux_out)
);

assign hh0_edge = h_cntr_out == 2'b01;
assign hh0 = h_cntr_out == 2'b00;
assign hh1_edge = h_cntr_out == 2'b10;
//hh1 <= '1' when (h_cntr_out = "11") else '0';

audio_argh2600 aud0 (
	.clk      (clk),
	.clk_audio(au_cnt),
	.freq     (a0_freq),
	.ctrl     (a0_ctrl),
	.o        (au0)
);
audio_argh2600 aud1 (
	.clk      (clk),
	.clk_audio(au_cnt),
	.freq     (a1_freq),
	.ctrl     (a1_ctrl),
	.o        (au1)
);

assign av0 = a0_vol;
assign av1 = a1_vol;

assign au_cnt = (h_lfsr_out == 6'b11_0111 || h_lfsr_out == 6'b10_1100) && h_lfsr_cnt;

assign h_lfsr_rst = h_lfsr_out == 6'b01_0100;
assign h_lfsr_cnt = hh1_edge;
assign h_cntr_rst = !r && cs && a == A_RSYNC;

always_ff @(posedge clk) begin : h_decode
	if (hh1_edge) begin
		case (h_lfsr_out)
			6'b11_1100: begin
				hsync <= 1'b1;
			end
			6'b11_0111: begin
				hsync <= 1'b0;
			end
			//cburst <= '1';
			6'b00_1111: ;
			//cburst <= '0';
			6'b11_1001: begin
				pf_cnt <= 1'b1;
			end
			6'b01_1100: begin
				hblank <= hmove;
				ovblank <= vblank;
				hblank_out <= 1'b0;
			end
			6'b01_0111: begin
				hblank <= 1'b0;
			end
			6'b10_1001: begin
				center <= 1'b0;
			end
			6'b01_0100: begin
				hblank_out <= 1'b1;
				hblank <= 1'b1;
				pf_cnt <= 1'b0;
			end
			6'b01_1000: begin
				center <= 1'b1;
			end
			default: ;
		endcase
	end else if (hh0_edge) begin
		ohblank <= hblank_out;
	end
end

always_ff @(posedge clk) begin
	if (h_lfsr_out == 6'b10_1001 && hh1_edge) begin
		hmove <= 1'b0;
	end else if (hmove_set) begin
		hmove <= 1'b1;
	end
end

always_ff @(posedge clk) begin
	if (h_lfsr_out == 6'b00_0000 && hh1_edge) begin
		wsync <= 1'b0;
	end else if (!r && cs && a == A_WSYNC) begin
		wsync <= 1'b1;
	end
end

assign csyn = ~(vsync & hsync) & (vsync | hsync);
assign vsyn = vsync;
assign hsyn = hsync;

assign rdy = !wsync;

player p0 (
	.clk    (clk),
	.prst   (p0_rst),
	.count  (p0_count),
	.nusiz  (p0_nusiz),
	.reflect(p0_reflect),
	.grpnew (p0_grpnew),
	.grpold (p0_grpold),
	.vdel   (p0_vdel),
	.mrst   (p0_mrst),
	.pix    (p0_pix)
);

player p1 (
	.clk    (clk),
	.prst   (p1_rst),
	.count  (p1_count),
	.nusiz  (p1_nusiz),
	.reflect(p1_reflect),
	.grpnew (p1_grpnew),
	.grpold (p1_grpold),
	.vdel   (p1_vdel),
	.mrst   (p1_mrst),
	.pix    (p1_pix)
);

missile m0 (
	.clk   (clk),
	.prst  (m0_rst | (m0_resp0 & p0_mrst)),
	.count (m0_count),
	.enable(m0_enable & ~m0_resp0),
	.nusiz (p0_nusiz),
	.size  (m0_size),
	.pix   (m0_pix)
);

missile m1 (
	.clk   (clk),
	.prst  (m1_rst | (m1_resp1 & p1_mrst)),
	.count (m1_count),
	.enable(m1_enable & ~m1_resp1),
	.nusiz (p1_nusiz),
	.size  (m1_size),
	.pix   (m1_pix)
);

ball bl (
	.clk  (clk),
	.prst (bl_rst),
	.count(bl_count),
	.ennew(bl_ennew),
	.enold(bl_enold),
	.vdel (bl_vdel),
	.size (bl_size),
	.pix  (bl_pix)
);

always_ff @(posedge clk) begin : pf_output
	if (h_lfsr_cnt) begin
		if (pf_cnt) begin
			if (pf_adr == 5'b1_0011) begin
				pf_adr <= 5'b0_0000;
				pf_reverse <= pf_reflect;
			end else if (!(pf_adr == 5'b1_0011)) begin
				pf_adr <= pf_adr + 5'd1;
			end
		end else begin
			pf_adr <= 5'b0_0000;
			pf_reverse <= 1'b0;
		end

		pf_pix <= pf_mux_out;
	end
end

assign p0_rst = !r && cs && a == A_RESP0 && !phi0;
assign p1_rst = !r && cs && a == A_RESP1 && !phi0;
assign m0_rst = !r && cs && a == A_RESM0 && !phi0;
assign m1_rst = !r && cs && a == A_RESM1 && !phi0;
assign bl_rst = !r && cs && a == A_RESBL && !phi0;

assign p0_count = !hblank || (p0_ec && hh0);
assign p1_count = !hblank || (p1_ec && hh0);
assign m0_count = !hblank || (m0_ec && hh0);
assign m1_count = !hblank || (m1_ec && hh0);
assign bl_count = !hblank || (bl_ec && hh0);

assign hmove_set = a == A_HMOVE && !r && cs;
assign cx_clr = a == A_CXCLR && !r && cs;

assign inpt45_rst = a == A_VBLANK && !r && cs;

always_comb begin
	if (r && cs) begin
		dout[5:0] = floating_bus[5:0];

		case (a[3:0])
			A_CXM0P: begin
				dout[7:6] = cx[1:0];
			end
			A_CXM1P: begin
				dout[7:6] = cx[3:2];
			end
			A_CXP0FB: begin
				dout[7:6] = cx[5:4];
			end
			A_CXP1FB: begin
				dout[7:6] = cx[7:6];
			end
			A_CXM0FB: begin
				dout[7:6] = cx[9:8];
			end
			A_CXM1FB: begin
				dout[7:6] = cx[11:10];
			end
			A_CXBLPF: begin
				dout[7] = cx[12];
				dout[6] = floating_bus[6];
			end
			A_CXPPMM: begin
				dout[7:6] = cx[14:13];
			end
			A_INPT0: begin
				dout[7] = inpt0;
				dout[6] = 1'b0;
			end
			A_INPT1: begin
				dout[7] = inpt1;
				dout[6] = 1'b0;
			end
			A_INPT2: begin
				dout[7] = inpt2;
				dout[6] = 1'b0;
			end
			A_INPT3: begin
				dout[7] = inpt3;
				dout[6] = 1'b0;
			end
			A_INPT4: begin
				if (inpt45_len) begin
					dout[7] = inpt4_l;
				end else begin
					dout[7] = inpt4;
				end
				//dout(6) <= 'Z';
				dout[6] = 1'b0;
			end
			A_INPT5: begin
				if (inpt45_len) begin
					dout[7] = inpt5_l;
				end else begin
					dout[7] = inpt5;
				end
				//dout(6) <= 'Z';
				dout[6] = 1'b0;
			end
			default: begin
				dout[7:6] = 2'bx;
			end
		endcase
	end else begin
		dout = 8'b0000_0000;
	end
end

always_comb begin
	// latch the color registers immediately
	p0_colu = p0_colu_reg;
	p1_colu = p1_colu_reg;
	pf_colu = pf_colu_reg;
	bk_colu = bk_colu_reg;
	if (!r && cs && phi2) begin
		case (a)
			A_COLUP0: begin
				p0_colu = din[7:1];
			end
			A_COLUP1: begin
				p1_colu = din[7:1];
			end
			A_COLUPF: begin
				pf_colu = din[7:1];
			end
			A_COLUBK: begin
				bk_colu = din[7:1];
			end
			default: ;
		endcase
	end
end

always_ff @(posedge clk) begin
	p0_colu_reg <= p0_colu;
	p1_colu_reg <= p1_colu;
	pf_colu_reg <= pf_colu;
	bk_colu_reg <= bk_colu;

	if (!cs) begin
		floating_bus <= bus_d;
	end

	phi2_d <= phi2;
	// latch when phi2 is high
	if (!r && cs && !phi2_d && phi2) begin
		case (a)
			A_VSYNC: begin
				vsync <= din[1];
			end
			A_VBLANK: begin
				inpt03_chg <= din[7];
				inpt45_len <= din[6];
				vblank <= din[1];
			end
			A_PF0: begin
				pf_gr[3:0] <= din[7:4];
			end
			A_PF1: begin
				pf_gr[11:4] <= din;
			end
			A_PF2: begin
				pf_gr[19:12] <= din;
			end
			A_CTRLPF: begin
				pf_reflect <= din[0];
				pf_score <= din[1];
				pf_priority <= din[2];
				bl_size <= din[5:4];
			end
			A_NUSIZ0: begin
				p0_nusiz <= din[2:0];
				m0_size <= din[5:4];
			end
			A_NUSIZ1: begin
				p1_nusiz <= din[2:0];
				m1_size <= din[5:4];
			end
			A_HMCLR: begin
				p0_hmove <= 4'b0000;
				p1_hmove <= 4'b0000;
				m0_hmove <= 4'b0000;
				m1_hmove <= 4'b0000;
				bl_hmove <= 4'b0000;
			end
			A_HMP0: begin
				p0_hmove <= din[7:4];
			end
			A_HMP1: begin
				p1_hmove <= din[7:4];
			end
			A_HMM0: begin
				m0_hmove <= din[7:4];
			end
			A_HMM1: begin
				m1_hmove <= din[7:4];
			end
			A_HMBL: begin
				bl_hmove <= din[7:4];
			end
			A_ENAM0: begin
				m0_enable <= din[1];
			end
			A_ENAM1: begin
				m1_enable <= din[1];
			end
			A_ENABL: begin
				bl_ennew <= din[1];
			end
			A_GRP0: begin
				p1_grpold <= p1_grpnew;
				p0_grpnew <= din;
			end
			A_GRP1: begin
				bl_enold <= bl_ennew;
				p0_grpold <= p0_grpnew;
				p1_grpnew <= din;
			end
			A_REFP0: begin
				p0_reflect <= din[3];
			end
			A_REFP1: begin
				p1_reflect <= din[3];
			end
			A_VDELP0: begin
				p0_vdel <= din[0];
			end
			A_VDELP1: begin
				p1_vdel <= din[0];
			end
			A_VDELBL: begin
				bl_vdel <= din[0];
			end
			A_AUDF0: begin
				a0_freq <= din[4:0];
			end
			A_AUDF1: begin
				a1_freq <= din[4:0];
			end
			A_AUDC0: begin
				a0_ctrl <= din[3:0];
			end
			A_AUDC1: begin
				a1_ctrl <= din[3:0];
			end
			A_AUDV0: begin
				a0_vol <= din[3:0];
			end
			A_AUDV1: begin
				a1_vol <= din[3:0];
			end
			A_RESMP0: begin
				m0_resp0 <= din[1];
			end
			A_RESMP1: begin
				m1_resp1 <= din[1];
			end
			default: ;
		endcase
	end
end

always_ff @(posedge clk) begin : output_
	if (vblank) begin
		int_colu <= 7'b000_0000;
	end else if (hblank && !(!hblank_out && decomb)) begin
		int_colu <= 7'b000_0000;
	end else if (pf_priority && (pf_pix || (bl_pix && !hblank))) begin
		int_colu <= pf_colu;
	end else if (pf_score && pf_pix && !hblank) begin
		if (!center) begin
			int_colu <= p0_colu;
		end else begin
			int_colu <= p1_colu;
		end
	end else if ((p0_pix || m0_pix) && !hblank) begin
		int_colu <= p0_colu;
	end else if ((p1_pix || m1_pix) && !hblank) begin
		int_colu <= p1_colu;
	end else if (pf_pix || (bl_pix && !hblank)) begin
		int_colu <= pf_colu;
	end else begin
		int_colu <= bk_colu;
	end
end

assign colu = int_colu;

always_ff @(posedge clk) begin : sec_delay
	if (hmove_set) begin
		sec_dl[1] <= 1'b1;
	end else if (sec) begin
		sec_dl[1] <= 1'b0;
	end

	if (hh0_edge) begin
		sec_dl[0] <= sec_dl[1];
	end else if (hh1_edge) begin
		sec <= sec_dl[0];
	end
end

assign hmove_cntr_sl = hmove_cntr;

always_ff @(posedge clk) begin : motion
	if (hh0) begin
		if (sec) begin
			hmove_cntr <= hmove_cntr + 4'd1;
		end

		if (p0_hmove[3] != hmove_cntr[3] && p0_hmove[2:0] == hmove_cntr_sl[2:0]) begin
			p0_ec <= 1'b0;
		end else if (sec) begin
			p0_ec <= 1'b1;
		end

		if (p1_hmove[3] != hmove_cntr[3] && p1_hmove[2:0] == hmove_cntr_sl[2:0]) begin
			p1_ec <= 1'b0;
		end else if (sec) begin
			p1_ec <= 1'b1;
		end

		if (m0_hmove[3] != hmove_cntr[3] && m0_hmove[2:0] == hmove_cntr_sl[2:0]) begin
			m0_ec <= 1'b0;
		end else if (sec) begin
			m0_ec <= 1'b1;
		end

		if (m1_hmove[3] != hmove_cntr[3] && m1_hmove[2:0] == hmove_cntr_sl[2:0]) begin
			m1_ec <= 1'b0;
		end else if (sec) begin
			m1_ec <= 1'b1;
		end

		if (bl_hmove[3] != hmove_cntr[3] && bl_hmove[2:0] == hmove_cntr_sl[2:0]) begin
			bl_ec <= 1'b0;
		end else if (sec) begin
			bl_ec <= 1'b1;
		end

		if (!(hmove_cntr == 4'b0000)) begin
			hmove_cntr <= hmove_cntr + 4'd1;
		end
	end
end

always_ff @(posedge clk) begin : collision
	if (cx_clr) begin
		cx <= 15'd0;
	end else if (!hblank && !vblank) begin
		if (m0_pix && p0_pix) begin
			cx[0] <= 1'b1;
		end
		if (m0_pix && p1_pix) begin
			cx[1] <= 1'b1;
		end
		if (m1_pix && p1_pix) begin
			cx[2] <= 1'b1;
		end
		if (m1_pix && p0_pix) begin
			cx[3] <= 1'b1;
		end
		if (bl_pix && p0_pix) begin
			cx[4] <= 1'b1;
		end
		if (pf_pix && p0_pix) begin
			cx[5] <= 1'b1;
		end
		if (bl_pix && p1_pix) begin
			cx[6] <= 1'b1;
		end
		if (pf_pix && p1_pix) begin
			cx[7] <= 1'b1;
		end
		if (bl_pix && m0_pix) begin
			cx[8] <= 1'b1;
		end
		if (pf_pix && m0_pix) begin
			cx[9] <= 1'b1;
		end
		if (bl_pix && m1_pix) begin
			cx[10] <= 1'b1;
		end
		if (pf_pix && m1_pix) begin
			cx[11] <= 1'b1;
		end
		if (pf_pix && bl_pix) begin
			cx[12] <= 1'b1;
		end
		if (m0_pix && m1_pix) begin
			cx[13] <= 1'b1;
		end
		if (p0_pix && p1_pix) begin
			cx[14] <= 1'b1;
		end
	end
end

assign ph0 = phi0;
assign ph2 = phi2;
assign ph0_en = phi0_en;
assign ph2_en = phi2_en;

always_ff @(posedge clk) begin
	phi2 <= phi0;
	phi0_en <= 1'b0;
	phi2_en <= phi0_en;
	if (h_lfsr_out == 6'b01_0100 && hh1_edge) begin
		clk_dvdr <= 2'b01;
		phi0 <= 1'b0;
	end else begin
		case (clk_dvdr)
			2'b00: begin
				clk_dvdr <= 2'b01;
				phi0 <= 1'b0;
			end
			2'b01: begin
				clk_dvdr <= 2'b11;
				phi0_en <= 1'b1;
				phi0 <= 1'b0;
			end
			2'b11: begin
				clk_dvdr <= 2'b00;
				phi0 <= 1'b1;
			end
			default: ;
		endcase
	end
end

always_ff @(posedge clk) begin
	if (inpt45_rst) begin
		inpt4_l <= 1'b1;
		inpt5_l <= 1'b1;
	end else if (inpt45_len) begin
		if (!inpt4) begin
			inpt4_l <= 1'b0;
		end
		if (!inpt5) begin
			inpt5_l <= 1'b0;
		end
	end
end

//sync <= hsync xor vsync;
//blank <= hblank or vblank;


endmodule
