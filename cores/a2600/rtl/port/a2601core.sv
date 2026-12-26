// Ported from A2600Nano's VHDL (cores/a2600/README.md says how it was checked).

// A2601 Main Core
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

module A2601 (
	input  logic clk,
	input  logic rst,
	input  logic pause,
	input  logic [7:0] din,  // from the cartridge
	output logic [7:0] dout,  // the bus as it stands
	output logic [12:0] a,
	output logic r,
	input  logic [7:0] pa,
	input  logic [7:0] pb,
	output logic inpt03_chg,
	input  logic inpt0,
	input  logic inpt1,
	input  logic inpt2,
	input  logic inpt3,
	input  logic inpt4,
	input  logic inpt5,
	output logic [6:0] colu,
	output logic csyn,
	output logic vsyn,
	output logic hsyn,
	output logic hblank,
	output logic vblank,
	output logic au0,
	output logic au1,
	output logic [3:0] av0,
	output logic [3:0] av1,
	output logic ph0_out,
	output logic ph0_en_out,
	output logic ph2_out,
	output logic ph2_en_out,
	input  logic pal,
	input  logic decomb
);

logic rdy;
logic [12:0] cpu_a;
logic read;
logic riot_rs;
logic riot_cs;
logic [6:0] riot_a;
logic tia_cs;
logic [5:0] tia_a;
logic ph0;
logic ph0_en;
logic ph2;
logic ph2_en;

logic [7:0] cpu_do;
logic [7:0] riot_do;
logic [7:0] tia_do;
logic [7:0] d;

// who drives the data bus
assign d = 
	!read ? cpu_do :
	tia_cs ? tia_do :
	riot_cs ? riot_do :
	din;
assign dout = d;

assign ph0_out = ph0;
assign ph0_en_out = ph0_en;
assign ph2_out = ph2;
assign ph2_en_out = ph2_en;

assign r = read;

A6507 cpu_A6507 (
	.clk   (clk),
	.clk_en(ph0_en),
	.rst   (rst),
	.rdy   (rdy & ~pause),
	.din   (d),
	.dout  (cpu_do),
	.ad    (cpu_a),
	.r     (read)
);

A6532 riot_A6532 (
	.clk   (clk),
	.ph2_en(ph2_en),
	.r     (read),
	.rs    (riot_rs),
	.cs    (riot_cs),
	.irq   (),
	.din   (d),
	.dout  (riot_do),
	.pa    (pa),
	.pb    (pb),
	.a     (riot_a)
);

TIA TIA (
	.clk       (clk),
	.cs        (tia_cs),
	.r         (read),
	.a         (tia_a),
	.din       (d),
	.dout      (tia_do),
	.bus_d     (d),
	.colu      (colu),
	.csyn      (csyn),
	.hsyn      (hsyn),
	.vsyn      (vsyn),
	.ohblank   (hblank),
	.ovblank   (vblank),
	.rdy       (rdy),
	.ph0       (ph0),
	.ph0_en    (ph0_en),
	.ph2       (ph2),
	.ph2_en    (ph2_en),
	.au0       (au0),
	.au1       (au1),
	.av0       (av0),
	.av1       (av1),
	.inpt03_chg(inpt03_chg),
	.inpt0     (inpt0),
	.inpt1     (inpt1),
	.inpt2     (inpt2),
	.inpt3     (inpt3),
	.inpt4     (inpt4),
	.inpt5     (inpt5),
	.pal       (pal),
	.decomb    (decomb)
);

assign tia_cs = !cpu_a[12] && !cpu_a[7];
assign riot_cs = !cpu_a[12] && cpu_a[7];
assign riot_rs = cpu_a[9];

assign tia_a = cpu_a[5:0];
assign riot_a = cpu_a[6:0];

assign a = cpu_a;

endmodule
