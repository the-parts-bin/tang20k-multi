// Ported from A2600Nano's VHDL (cores/a2600/README.md says how it was checked).

// A6500 - 6502 CPU and variants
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

//use work.types.all;

module A6507 (
	input  logic clk,
	input  logic clk_en,
	input  logic rst,
	input  logic rdy,
	input  logic [7:0] din,
	output logic [7:0] dout,
	output logic [12:0] ad,
	output logic r
);

logic [23:0] ad_full;
logic [7:0] cpuDi;
logic [7:0] cpuDo;
logic cpuWe;
logic cpuWe_n;

assign ad = ad_full[12:0];
assign r = ~cpuWe;
assign cpuWe = ~cpuWe_n;

assign cpuDi = !cpuWe ? din : cpuDo;
assign dout = cpuDo;

T65 cpu (
	.Mode   (2'b00),
	.Res_n  (~rst),
	.Enable (clk_en),  // and (rdy or cpuWe),
	.Clk    (clk),
	.Rdy    (rdy),  //'1',
	.Abort_n(1'b1),
	.IRQ_n  (1'b1),
	.NMI_n  (1'b1),
	.SO_n   (1'b1),
	.R_W_n  (cpuWe_n),
	.A      (ad_full),
	.DI     (cpuDi),
	.DO     (cpuDo),
	.BCD_en (1'b1),
	.Sync   (),
	.EF     (),
	.MF     (),
	.XF     (),
	.ML_n   (),
	.VP_n   (),
	.VDA    (),
	.VPA    (),
	.Regs   (),
	.DEBUG  (),
	.NMI_ack()
);

endmodule
