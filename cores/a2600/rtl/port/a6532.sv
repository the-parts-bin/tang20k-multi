// Ported from A2600Nano's VHDL (cores/a2600/README.md says how it was checked).

// A6532 RAM-I/O-Timer (RIOT)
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

module ramx8 #(
	parameter int addr_width = 7
) (
	input  logic clk,
	input  logic r,
	input  logic [7:0] d_in,
	output logic [7:0] d_out,
	input  logic [addr_width - 1:0] a
);
logic [7:0] ram [0:(1 << addr_width) - 1];

always_ff @(posedge clk) begin
	if (r) begin
		d_out <= ram[a];
	end else begin
		ram[a] <= d_in;
	end
end

endmodule

module A6532 (
	input  logic clk,
	input  logic ph2_en,
	input  logic r,
	input  logic rs,
	input  logic cs,
	output logic irq,
	input  logic [7:0] din,
	output logic [7:0] dout,
	input  logic [7:0] pa,
	input  logic [7:0] pb,
	input  logic [6:0] a
);

logic [7:0] pa_reg = 8'b0000_0000;
logic [7:0] pb_reg = 8'b0000_0000;
logic [7:0] pa_ddr = 8'b0000_0000;
logic [7:0] pb_ddr = 8'b0000_0000;
logic [7:0] pa_in;
logic [7:0] pb_in;

logic [7:0] timer = 8'b0000_0000;
logic timer_write;
logic timer_read;
logic timer_intr = 1'b0;
logic [1:0] timer_intvl = 2'b11;
logic [10:0] timer_dvdr = 11'b000_0000_0001;
logic timer_inc;
logic timer_irq_en = 1'b0;

logic edge_pol = 1'b0;
logic edge_irq_en = 1'b0;
logic edge_intr;

logic [7:0] ram_d_out;
logic ram_r;

for (genvar i = 0; i <= 7; i++) begin : io
	// TEMPORARY FIX
	//pa(i) <= pa_reg(i) when pa_ddr(i) = '1' else 'Z';
	//pb(i) <= pb_reg(i) when pb_ddr(i) = '1' else 'Z';
	assign pa_in[i] = pa[i];
	assign pb_in[i] = !pb_ddr[i] ? pb[i] : pb_reg[i];
end

ramx8 ram (
	.clk  (clk),
	.r    (ram_r),
	.d_in (din),
	.d_out(ram_d_out),
	.a    (a)
);

assign ram_r = (~rs & r) | rs | ~cs;

assign timer_write = ~r & rs & a[2] & a[4] & cs;
assign timer_read = r & rs & a[2] & ~a[0] & cs;

assign irq = ~((timer_intr & timer_irq_en) | (edge_intr & edge_irq_en));
// the console wires PA7's edge detector to nothing: it never fires
assign edge_intr = 1'b0;

always_comb begin
	if (r) begin
		if (!cs) begin
			dout = 8'b0000_0000;
		end else if (!rs) begin
			dout = ram_d_out;
		end else if (!a[2]) begin
			case (a[1:0])
				2'b00: begin
					dout = pa_in;
				end
				2'b01: begin
					dout = pa_ddr;
				end
				2'b10: begin
					dout = pb_in;
				end
				2'b11: begin
					dout = pb_ddr;
				end
				default: ;
			endcase
		end else if (!a[0]) begin
			dout = timer;
		end else if (a[0]) begin
			dout = {timer_intr, edge_intr, 6'b00_0000};
		end else begin
			dout = 8'bx;
		end
	end else begin
		dout = 8'b0000_0000;
	end
end

always_ff @(posedge clk) begin
	if (!r && cs && ph2_en) begin
		if (rs) begin
			if (!a[2]) begin
				case (a[1:0])
					2'b00: ;
					//pa_reg <= din;
					2'b01: begin
						pa_ddr <= din;
					end
					2'b10: begin
						pb_reg <= din;
					end
					2'b11: begin
						pb_ddr <= din;
					end
					default: ;
				endcase
			end else if (!a[4]) begin
				edge_pol <= a[0];
				edge_irq_en <= a[1];
			end
		end
	end
end

always_comb
	case (timer_intvl)
		2'b00: timer_inc = timer_dvdr[0];
		2'b01: timer_inc = timer_dvdr[3];
		2'b10: timer_inc = timer_dvdr[6];
		2'b11: timer_inc = timer_dvdr[10];
		default: timer_inc = 1'bx;
	endcase

always_ff @(posedge clk) begin
	if (ph2_en) begin
		if (timer_inc) begin
			timer_dvdr <= 11'b000_0000_0001;
		end else begin
			timer_dvdr <= timer_dvdr + 11'd1;
		end

		if (timer_write) begin
			timer <= din - 8'd1;
			timer_intvl <= a[1:0];
			timer_irq_en <= a[3];
			timer_dvdr <= 11'b000_0000_0001;
		end else if (!timer_intr) begin
			timer <= timer - timer_inc;
		end else if (!(timer == 8'h00)) begin
			timer <= timer - 8'd1;
		end

		if (timer == 8'h00 && timer_inc && !timer_intr && !timer_write) begin
			timer_intr <= 1'b1;
		end else if (timer_read || timer_write) begin
			timer_intr <= 1'b0;
		end
	end
end

endmodule
