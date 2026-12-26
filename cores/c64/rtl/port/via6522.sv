// via6522, ported to SystemVerilog by tools/vhdl2sv from
// C64Nano (MiSTle-Dev), commit ab2c993d92298a59f233bfb4d396ca83ab4baac2, GPL-3.0
//-----------------------------------------------------------------------------
// Title      : VIA 6522
//-----------------------------------------------------------------------------
// Author     : Gideon Zweijtzer  <gideon.zweijtzer@gmail.com>
//-----------------------------------------------------------------------------
// Description: This module implements the 6522 VIA chip.
//              A LOT OF REVERSE ENGINEERING has been done to make this module
//              as accurate as it is now. Thanks to gyurco for ironing out some
//              differences that were left unnoticed.
//-----------------------------------------------------------------------------
// License:     GPL 3.0 - Free to use, distribute and change to your own needs.
//              Leaving a reference to the author will be highly appreciated.
//-----------------------------------------------------------------------------

module via6522 (
	input  logic clock,
	input  logic rising,
	input  logic falling,
	input  logic reset,

	input  logic [3:0] addr,
	input  logic wen,
	input  logic ren,
	input  logic [7:0] data_in,
	output logic [7:0] data_out,

	output logic phi2_ref,

	// pio --
	output logic [7:0] port_a_o,
	output logic [7:0] port_a_t,
	input  logic [7:0] port_a_i,

	output logic [7:0] port_b_o,
	output logic [7:0] port_b_t,
	input  logic [7:0] port_b_i,

	// handshake pins
	input  logic ca1_i,

	output logic ca2_o,
	input  logic ca2_i,
	output logic ca2_t,

	output logic cb1_o,
	input  logic cb1_i,
	output logic cb1_t,

	output logic cb2_o,
	input  logic cb2_i,
	output logic cb2_t,

	output logic irq
);

typedef struct packed {
	logic [7:0] pra;
	logic [7:0] ddra;
	logic [7:0] prb;
	logic [7:0] ddrb;
} pio_t;

localparam pio_t pio_default = '0;
localparam logic [15:0] latch_reset_pattern = 16'h5550;

logic [7:0] last_data = 8'h55;

pio_t pio_i;
logic [7:0] port_a_c = '0;
logic [7:0] port_b_c = '0;

logic [6:0] irq_mask = '0;
logic [6:0] irq_flags = '0;
logic [6:0] irq_events;
logic irq_out;

logic [15:0] timer_a_latch = latch_reset_pattern;
logic [15:0] timer_b_latch = latch_reset_pattern;
logic [15:0] timer_a_count = latch_reset_pattern;
logic [15:0] timer_b_count = latch_reset_pattern;
logic timer_a_out;
logic timer_b_tick;

logic [7:0] acr = 8'h00;
logic [7:0] pcr = 8'h00;
logic [7:0] shift_reg = 8'h00;
logic serport_en;
logic ser_cb2_o;
logic hs_cb2_o;
logic cb1_t_int;
logic cb1_o_int;
logic cb2_t_int;
logic cb2_o_int;

logic ca2_event;
assign ca2_event = irq_events[0];
logic ca1_event;
assign ca1_event = irq_events[1];
logic serial_event;
assign serial_event = irq_events[2];
logic cb2_event;
assign cb2_event = irq_events[3];
logic cb1_event;
assign cb1_event = irq_events[4];
logic timer_b_event;
assign timer_b_event = irq_events[5];
logic timer_a_event;
assign timer_a_event = irq_events[6];

logic ca2_flag;
assign ca2_flag = irq_flags[0];
logic ca1_flag;
assign ca1_flag = irq_flags[1];
logic serial_flag;
assign serial_flag = irq_flags[2];
logic cb2_flag;
assign cb2_flag = irq_flags[3];
logic cb1_flag;
assign cb1_flag = irq_flags[4];
logic timer_b_flag;
assign timer_b_flag = irq_flags[5];
logic timer_a_flag;
assign timer_a_flag = irq_flags[6];

logic tmr_a_output_en;
assign tmr_a_output_en = acr[7];
logic tmr_a_freerun;
assign tmr_a_freerun = acr[6];
logic tmr_b_count_mode;
assign tmr_b_count_mode = acr[5];
logic shift_dir;
assign shift_dir = acr[4];
logic [1:0] shift_clk_sel;
assign shift_clk_sel = acr[3:2];
logic [2:0] shift_mode_control;
assign shift_mode_control = acr[4:2];
logic pb_latch_en;
assign pb_latch_en = acr[1];
logic pa_latch_en;
assign pa_latch_en = acr[0];

logic cb2_is_output;
assign cb2_is_output = pcr[7];
logic cb2_edge_select;
assign cb2_edge_select = pcr[6];  // for when CB2 is input
logic cb2_no_irq_clr;
assign cb2_no_irq_clr = pcr[5];  // for when CB2 is input
logic [1:0] cb2_out_mode;
assign cb2_out_mode = pcr[6:5];
logic cb1_edge_select;
assign cb1_edge_select = pcr[4];

logic ca2_is_output;
assign ca2_is_output = pcr[3];
logic ca2_edge_select;
assign ca2_edge_select = pcr[2];  // for when CA2 is input
logic ca2_no_irq_clr;
assign ca2_no_irq_clr = pcr[1];  // for when CA2 is input
logic [1:0] ca2_out_mode;
assign ca2_out_mode = pcr[2:1];
logic ca1_edge_select;
assign ca1_edge_select = pcr[0];

logic [7:0] ira = '0;
logic [7:0] irb = '0;

logic write_t1c_l;
logic write_t1c_h;
logic write_t2c_h;

logic ca1_c;
logic ca2_c;
logic cb1_c;
logic cb2_c;
logic ca1_d;
logic ca2_d;
logic cb1_d;
logic cb2_d;

logic ca2_handshake_o;
logic ca2_pulse_o;
logic cb2_handshake_o;
logic cb2_pulse_o;
logic shift_active;
logic timer_a_reload;
logic timer_a_toggle;
logic timer_a_may_interrupt;
logic timer_b_reload_lo;
logic timer_b_oneshot_trig;
logic timer_b_timeout;
logic pb6_c;
logic pb6_d;
logic trigger_serial;
logic shift_clock_d;
logic shift_clock;
logic shift_tick_r;
logic shift_tick_f;
logic shift_timer_tick;
logic ser_cb2_c = 1'b0;
logic [2:0] bit_cnt;
logic shift_pulse;
assign irq = irq_out;

assign write_t1c_l = (addr == 4'h4 || addr == 4'h6) && wen && falling;
assign write_t1c_h = addr == 4'h5 && wen && falling;
assign write_t2c_h = addr == 4'h9 && wen && falling;

assign irq_events[1] = (ca1_c ^ ca1_d) & (ca1_d ^ ca1_edge_select);
assign irq_events[0] = (ca2_c ^ ca2_d) & (ca2_d ^ ca2_edge_select) & ~ca2_is_output;
assign irq_events[4] = (cb1_c ^ cb1_d) & (cb1_d ^ cb1_edge_select);
assign irq_events[3] = (cb2_c ^ cb2_d) & (cb2_d ^ cb2_edge_select);

assign ca2_t = ca2_is_output;
assign cb2_t_int = !serport_en ? cb2_is_output : shift_dir;
assign cb2_o_int = !serport_en ? hs_cb2_o : ser_cb2_o;

assign cb1_t = cb1_t_int;
assign cb1_o = cb1_o_int;
assign cb2_t = cb2_t_int;
assign cb2_o = cb2_o_int;

always_comb
	case (ca2_out_mode)
		2'b00: ca2_o = ca2_handshake_o;
		2'b01: ca2_o = ca2_pulse_o;
		2'b10: ca2_o = 1'b0;
		default: ca2_o = 1'b1;
	endcase

always_comb
	case (cb2_out_mode)
		2'b00: hs_cb2_o = cb2_handshake_o;
		2'b01: hs_cb2_o = cb2_pulse_o;
		2'b10: hs_cb2_o = 1'b0;
		default: hs_cb2_o = 1'b1;
	endcase

always_comb begin
	if ((irq_flags & irq_mask) == 7'b000_0000) begin
		irq_out = 1'b0;
	end else begin
		irq_out = 1'b1;
	end
end

always_ff @(posedge clock) begin
	if (rising) begin
		phi2_ref <= 1'b1;
	end else if (falling) begin
		phi2_ref <= 1'b0;
	end
end

always_ff @(posedge clock) begin
	// CA1/CA2/CB1/CB2 edge detect flipflops
	ca1_c <= ca1_i;
	ca2_c <= ca2_i;
	if (!cb1_t_int) begin
		cb1_c <= cb1_i;
	end else begin
		cb1_c <= cb1_o_int;
	end
	if (!cb2_t_int) begin
		cb2_c <= cb2_i;
	end else begin
		cb2_c <= cb2_o_int;
	end

	ca1_d <= ca1_c;
	ca2_d <= ca2_c;
	cb1_d <= cb1_c;
	cb2_d <= cb2_c;

	// input registers
	port_a_c <= port_a_i;
	port_b_c <= port_b_i;

	// input latch emulation
	if (!pa_latch_en || ca1_d ^ ca1_edge_select) begin
		ira <= port_a_c;
	end

	if (!pb_latch_en || cb1_d ^ cb1_edge_select) begin
		irb <= port_b_c;
	end

	// CA2 logic
	if (ca1_event) begin
		ca2_handshake_o <= 1'b1;
	end else if ((ren || wen) && addr == 4'h1 && falling) begin
		ca2_handshake_o <= 1'b0;
	end

	if (falling) begin
		if ((ren || wen) && addr == 4'h1) begin
			ca2_pulse_o <= 1'b0;
		end else begin
			ca2_pulse_o <= 1'b1;
		end
	end

	// CB2 logic
	if (cb1_event) begin
		cb2_handshake_o <= 1'b1;
	end else if ((ren || wen) && addr == 4'h0 && falling) begin
		cb2_handshake_o <= 1'b0;
	end

	if (falling) begin
		if ((ren || wen) && addr == 4'h0) begin
			cb2_pulse_o <= 1'b0;
		end else begin
			cb2_pulse_o <= 1'b1;
		end
	end

	// Interrupt logic
	irq_flags <= irq_flags | irq_events;

	// Writes --
	if (wen && falling) begin
		last_data <= data_in;
		case (addr)
			4'h0: begin  // ORB
				pio_i.prb <= data_in;
				if (!cb2_no_irq_clr) begin
					irq_flags[3] <= 1'b0;
				end
				irq_flags[4] <= 1'b0;
			end

			4'h1: begin  // ORA
				pio_i.pra <= data_in;
				if (!ca2_no_irq_clr) begin
					irq_flags[0] <= 1'b0;
				end
				irq_flags[1] <= 1'b0;
			end

			4'h2: begin  // DDRB
				pio_i.ddrb <= data_in;
			end

			4'h3: begin  // DDRA
				pio_i.ddra <= data_in;
			end

			4'h4: begin  // TA LO counter (write=latch)
				timer_a_latch[7:0] <= data_in;
			end

			4'h5: begin  // TA HI counter
				timer_a_latch[15:8] <= data_in;
				irq_flags[6] <= 1'b0;
			end

			4'h6: begin  // TA LO latch
				timer_a_latch[7:0] <= data_in;
			end

			4'h7: begin  // TA HI latch
				timer_a_latch[15:8] <= data_in;
				irq_flags[6] <= 1'b0;
			end

			4'h8: begin  // TB LO latch
				timer_b_latch[7:0] <= data_in;
			end

			4'h9: begin  // TB HI counter
				irq_flags[5] <= 1'b0;
			end

			4'hA: begin  // Serial port
				irq_flags[2] <= 1'b0;
			end

			4'hB: begin  // ACR (Auxiliary Control Register)
				acr <= data_in;
			end

			4'hC: begin  // PCR (Peripheral Control Register)
				pcr <= data_in;
			end

			4'hD: begin  // IFR
				irq_flags <= irq_flags & ~data_in[6:0];
			end

			4'hE: begin  // IER
				if (data_in[7]) begin  // set
					irq_mask <= irq_mask | data_in[6:0];
				end else begin  // clear
					irq_mask <= irq_mask & ~data_in[6:0];
				end
			end

			4'hF: begin  // ORA no handshake
				pio_i.pra <= data_in;
			end

			default: ;
		endcase
	end

	// Reads - Output only --
	data_out <= 8'h00;
	case (addr)
		4'h0: begin  // ORB
			//Port B reads its own output register for pins set to output.
			data_out <= (pio_i.prb & pio_i.ddrb) | (irb & ~pio_i.ddrb);
			if (tmr_a_output_en) begin
				data_out[7] <= timer_a_out;
			end
		end
		4'h1: begin  // ORA
			data_out <= ira;
		end
		4'h2: begin  // DDRB
			data_out <= pio_i.ddrb;
		end
		4'h3: begin  // DDRA
			data_out <= pio_i.ddra;
		end
		4'h4: begin  // TA LO counter
			data_out <= timer_a_count[7:0];
		end
		4'h5: begin  // TA HI counter
			data_out <= timer_a_count[15:8];
		end
		4'h6: begin  // TA LO latch
			data_out <= timer_a_latch[7:0];
		end
		4'h7: begin  // TA HI latch
			data_out <= timer_a_latch[15:8];
		end
		4'h8: begin  // TA LO counter
			data_out <= timer_b_count[7:0];
		end
		4'h9: begin  // TA HI counter
			data_out <= timer_b_count[15:8];
		end
		4'hA: begin  // SR
			data_out <= shift_reg;
		end
		4'hB: begin  // ACR
			data_out <= acr;
		end
		4'hC: begin  // PCR
			data_out <= pcr;
		end
		4'hD: begin  // IFR
			data_out <= {irq_out, irq_flags};
		end
		4'hE: begin  // IER
			data_out <= {1'b1, irq_mask};
		end
		4'hF: begin  // ORA
			data_out <= ira;
		end
		default: ;
	endcase

	// Read actions --
	if (ren && falling) begin
		case (addr)
			4'h0: begin  // ORB
				if (!cb2_no_irq_clr) begin
					irq_flags[3] <= 1'b0;
				end
				irq_flags[4] <= 1'b0;
			end

			4'h1: begin  // ORA
				if (!ca2_no_irq_clr) begin
					irq_flags[0] <= 1'b0;
				end
				irq_flags[1] <= 1'b0;
			end

			4'h4: begin  // TA LO counter
				irq_flags[6] <= 1'b0;
			end

			4'h8: begin  // TB LO counter
				irq_flags[5] <= 1'b0;
			end

			4'hA: begin  // SR
				irq_flags[2] <= 1'b0;
			end

			default: ;
		endcase
	end

	if (reset) begin
		pio_i <= pio_default;
		irq_mask <= '0;
		irq_flags <= '0;
		acr <= '0;
		pcr <= '0;
		ca2_handshake_o <= 1'b1;
		ca2_pulse_o <= 1'b1;
		cb2_handshake_o <= 1'b1;
		cb2_pulse_o <= 1'b1;
		timer_a_latch <= latch_reset_pattern;
		timer_b_latch <= latch_reset_pattern;
	end
end

// PIO Out select --
assign port_a_o = pio_i.pra;
assign port_b_o[6:0] = pio_i.prb[6:0];
assign port_b_o[7] = !tmr_a_output_en ? pio_i.prb[7] : timer_a_out;

assign port_a_t = pio_i.ddra;
assign port_b_t[6:0] = pio_i.ddrb[6:0];
assign port_b_t[7] = pio_i.ddrb[7] | tmr_a_output_en;

// Timer A
always_ff @(posedge clock) begin
	if (falling) begin
		// always count, or load

		if (timer_a_reload) begin
			timer_a_count <= timer_a_latch;
			if (write_t1c_l) begin
				timer_a_count[7:0] <= data_in;
			end
			timer_a_reload <= 1'b0;
			timer_a_may_interrupt <= timer_a_may_interrupt & tmr_a_freerun;
		end else begin
			if (timer_a_count == 16'h0000) begin
				// generate an event if we were triggered
				timer_a_reload <= 1'b1;
			end
			//Timer coutinues to count in both free run and one shot.
			timer_a_count <= timer_a_count - 16'd1;
		end
	end

	if (rising) begin
		if (timer_a_event && tmr_a_output_en) begin
			timer_a_toggle <= ~timer_a_toggle;
		end
	end

	if (write_t1c_h) begin
		timer_a_may_interrupt <= 1'b1;
		timer_a_toggle <= ~tmr_a_output_en;
		timer_a_count <= {data_in, timer_a_latch[7:0]};
		timer_a_reload <= 1'b0;
	end

	if (reset) begin
		timer_a_may_interrupt <= 1'b0;
		timer_a_toggle <= 1'b1;
		timer_a_count <= latch_reset_pattern;
		timer_a_reload <= 1'b0;
	end
end

assign timer_a_out = timer_a_toggle;
assign irq_events[6] = rising & timer_a_reload & timer_a_may_interrupt;

// Timer B
always_ff @(posedge clock) begin : p5
	logic timer_b_decrement;
	timer_b_decrement = 1'b0;

	if (rising) begin
		pb6_c <= port_b_i[6];
		pb6_d <= pb6_c;
	end

	if (falling) begin
		timer_b_timeout <= 1'b0;
		timer_b_tick <= 1'b0;

		if (tmr_b_count_mode) begin
			if (pb6_d && !pb6_c) begin
				timer_b_decrement = 1'b1;
			end
		end else begin  // one shot or used for shift register
			timer_b_decrement = 1'b1;
		end

		if (timer_b_decrement) begin
			if (timer_b_count == 16'h0000) begin
				if (timer_b_oneshot_trig) begin
					timer_b_oneshot_trig <= 1'b0;
					timer_b_timeout <= 1'b1;
				end
			end
			if (timer_b_count[7:0] == 8'h00) begin
				case (shift_mode_control)
					3'b001, 3'b101, 3'b100: begin
						timer_b_reload_lo <= 1'b1;
						timer_b_tick <= 1'b1;
					end
					default: ;
				endcase
			end
			timer_b_count <= timer_b_count - 16'd1;
		end
		if (timer_b_reload_lo) begin
			timer_b_count[7:0] <= timer_b_latch[7:0];
			timer_b_reload_lo <= 1'b0;
		end
	end

	if (write_t2c_h) begin
		timer_b_count <= {data_in, timer_b_latch[7:0]};
		timer_b_oneshot_trig <= 1'b1;
	end

	if (reset) begin
		timer_b_count <= latch_reset_pattern;
		timer_b_reload_lo <= 1'b0;
		timer_b_oneshot_trig <= 1'b0;
	end
end

assign irq_events[5] = rising & timer_b_timeout;

always_comb begin
	case (shift_clk_sel)
		2'b10: begin
			shift_pulse = 1'b1;
		end

		2'b00, 2'b01: begin
			shift_pulse = shift_timer_tick;
		end

		default: begin
			shift_pulse = shift_clock & ~shift_clock_d;
		end

	endcase

	if (!shift_active) begin
		// Mode 0 still loads the shift register to external pulse (MMBEEB SD-Card interface uses this)
		if (shift_mode_control == 3'b000) begin
			shift_pulse = shift_clock & ~shift_clock_d;
		end else begin
			shift_pulse = 1'b0;
		end
	end
end

always_ff @(posedge clock) begin

	ser_cb2_c <= cb2_i;

	if (rising) begin

		if (!shift_active) begin
			if (shift_mode_control == 3'b000) begin
				shift_clock <= cb1_i;
			end else begin
				shift_clock <= 1'b1;
			end
		end else if (shift_clk_sel == 2'b11) begin
			shift_clock <= cb1_i;
		end else if (shift_pulse) begin
			shift_clock <= ~shift_clock;
		end

		shift_clock_d <= shift_clock;

	end

	if (falling) begin
		shift_timer_tick <= timer_b_tick;
	end

	if (reset) begin
		shift_clock <= 1'b1;
		shift_clock_d <= 1'b1;
	end
end

assign cb1_t_int = shift_clk_sel == 2'b11 ? 1'b0 : serport_en;
assign cb1_o_int = shift_clock_d;
assign ser_cb2_o = shift_reg[7];

assign serport_en = shift_dir | shift_clk_sel[1] | shift_clk_sel[0];
assign trigger_serial = (ren || wen) && addr == 4'hA;
assign shift_tick_r = ~shift_clock_d & shift_clock;
assign shift_tick_f = shift_clock_d & ~shift_clock;

always_ff @(posedge clock) begin
	if (reset) begin
		shift_reg <= 8'hFF;
	end else if (falling) begin
		if (wen && addr == 4'hA) begin
			shift_reg <= data_in;
		end else if (shift_dir && shift_tick_f) begin  // output
			shift_reg <= {shift_reg[6:0], shift_reg[7]};
		end else if (!shift_dir && shift_tick_r) begin  // input
			shift_reg <= {shift_reg[6:0], ser_cb2_c};
		end
	end
end

// tell people that we're ready!
assign irq_events[2] = shift_tick_r & ~shift_active & rising & serport_en;

always_ff @(posedge clock) begin
	if (falling) begin
		if (!shift_active && shift_mode_control != 3'b000) begin
			if (trigger_serial) begin
				bit_cnt <= 3'd7;
				shift_active <= 1'b1;
			end
		end else begin  // we're active
			if (shift_clk_sel == 2'b00) begin
				shift_active <= shift_dir;  // when '1' we're active, but for mode 000 we go inactive.
			end else if (shift_pulse && shift_clock) begin
				if (bit_cnt == 0) begin
					shift_active <= 1'b0;
				end else begin
					bit_cnt <= 3'(bit_cnt - 1);
				end
			end
		end
	end

	if (reset) begin
		shift_active <= 1'b0;
		bit_cnt <= 3'd0;
	end
end
endmodule
