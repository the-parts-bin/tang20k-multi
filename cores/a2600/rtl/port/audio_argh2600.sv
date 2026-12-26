// Ported from A2600Nano's VHDL (cores/a2600/README.md says how it was checked).

// Copyright (c) 2014, Juha Turunen
// All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are met:
//
// 1. Redistributions of source code must retain the above copyright notice, this
//    list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright notice,
//    this list of conditions and the following disclaimer in the documentation
//    and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
// ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
// ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
// ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
// SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

module audio_argh2600 (
	input  logic clk,
	input  logic clk_audio,
	input  logic [4:0] freq,  // AUDF
	input  logic [3:0] ctrl,  // AUDC
	output logic o
);

logic w;
logic [4:0] f_counter = '0;
logic toggled;
logic toggled_next;

logic [1:0] cnt3;
logic [1:0] cnt3_next;
logic cnt3_ena;

logic [3:0] lfsr4;
logic [3:0] lfsr4_next;
logic [4:0] lfsr5;
logic [4:0] lfsr5_next;
logic [8:0] lfsr9;
logic [8:0] lfsr9_next;
logic lfsr4_clk_audio;
logic lfsr4_out;
logic lfsr5_out;
logic lfsr9_out;
logic lfsr5_edge;

logic div31_edge;
logic div6_edge;
always_ff @(posedge clk) begin

	// prescalers
	if (clk_audio) begin

		if (f_counter == freq) begin

			f_counter <= 5'b0_0000;

			if (lfsr4_clk_audio) begin
				lfsr4 <= lfsr4_next;
			end

			lfsr5 <= lfsr5_next;
			lfsr9 <= lfsr9_next;
			toggled <= toggled_next;

			if (cnt3_ena) begin
				cnt3 <= cnt3_next;
			end

		end else begin

			f_counter <= f_counter + 5'd1;

		end

	end
end

assign lfsr5_edge = lfsr5[4:1] == 4'b0110;
//(lfsr5(1 downto 0) = "10" or lfsr5(1 downto 0) = "01") -- original
//lfsr5(4 downto 2) = "100"

assign div31_edge = lfsr5 == 5'b1_1111 || lfsr5 == 5'b1_0000;
assign div6_edge = cnt3_ena && cnt3_next == 2'b10;

// The Audio Control register generates and manipulates a pulse wave to create complex pulses or noise. The following table (with designed duplicates) explains how its tones are generated:
//
// HEX	D7	D6	D5	D4	D3	D2	D1	D0	Type of noise or division
// 0					0	0	0	0	Set to 1 (volume only)
// 1					0	0	0	1	4 bit poly
// 2					0	0	1	0	ÃÂ· 15 Ã¢ÂÂ 4 bit poly
// 3					0	0	1	1	5 bit poly Ã¢ÂÂ 4 bit poly
// 4					0	1	0	0	ÃÂ· 2
// 5					0	1	0	1	ÃÂ· 2
// 6					0	1	1	0	ÃÂ· 31
// 7					0	1	1	1	5 bit poly Ã¢ÂÂ ÃÂ· 2
// 8					1	0	0	0	9-bit poly (white noise)
// 9					1	0	0	1	5-bit poly
// A					1	0	1	0	ÃÂ· 31
// B					1	0	1	1	Set last 4 bits to 1
// C					1	1	0	0	ÃÂ· 6
// D					1	1	0	1	ÃÂ· 6
// E					1	1	1	0	ÃÂ· 93
// F					1	1	1	1	5-bit poly ÃÂ· 6

always_comb begin

	lfsr4_clk_audio = 1'b1;
	toggled_next = toggled;
	cnt3_ena = 1'b1;

	case (ctrl)

		4'b0000: begin  // 0
			w = 1'b1;
		end

		4'b0001: begin  // 1            	-- 1, 2, 3, queda, corda, morte no pitfall
			w = lfsr4_out;
		end

		4'b0010: begin  // 2
			w = lfsr4_out;
			lfsr4_clk_audio = div31_edge;
		end

		4'b0011: begin  // 3
			w = lfsr4_out;
			lfsr4_clk_audio = lfsr5_out;
		end

		4'b0100: begin  // 4     			-- 4, 5, 6, nada no sequest
			w = toggled;
			toggled_next = ~toggled;
		end

		4'b0101: begin  // 5
			w = toggled;
			toggled_next = ~toggled;
		end

		4'b0110: begin  // 6
			w = toggled;
			if (div31_edge) begin
				toggled_next = ~toggled;
			end
		end

		4'b0111: begin  // 7              -- 7, 8, 9, tronco no pitfall, ar e explosao no sequest
			w = lfsr5_out;
		end

		4'b1000: begin  // 8
			w = lfsr9_out;
		end

		4'b1001: begin  // 9
			w = lfsr5_out;
		end

		4'b1010: begin  // A     			-- a, b, c, morte do peixe no seaquest
			w = toggled;
			if (div31_edge) begin
				toggled_next = ~toggled;
			end
		end

		4'b1011: begin  // B
			w = 1'b1;
		end

		4'b1100: begin  // C
			w = toggled;
			if (div6_edge) begin
				toggled_next = ~toggled;
			end
		end

		4'b1101: begin  // D
			w = toggled;
			if (div6_edge) begin
				toggled_next = ~toggled;
			end
		end

		4'b1110: begin  // E
			w = toggled;
			cnt3_ena = div31_edge;
			if (div6_edge) begin
				toggled_next = ~toggled;
			end
		end

		4'b1111: begin  // F         		-- F, tiro e morte no sequest
			w = toggled;
			if (lfsr5_edge) begin
				toggled_next = ~toggled;
			end
		end

		default: ;

	endcase
end

assign cnt3_next = cnt3 == 2'b10 ? 2'b00 : cnt3 + 2'd1;

assign lfsr4_next = lfsr4 == 4'b0000 ? 4'b1111 : {lfsr4[0] ^ lfsr4[1], lfsr4[3:1]};

assign lfsr5_next = lfsr5 == 5'b0_0000 ? 5'b1_1111 : {lfsr5[0] ^ lfsr5[2], lfsr5[4:1]};

assign lfsr9_next = lfsr9 == 9'd0 ? 9'b1_1111_1111 : {lfsr9[0] ^ lfsr9[4], lfsr9[8:1]};

assign lfsr4_out = lfsr4[0];
assign lfsr5_out = lfsr5[0];
assign lfsr9_out = lfsr9[0];

assign o = w;

endmodule
