// Ported from Open Pocket GBC's VHDL (cores/gb/README.md says how it was checked).

//---------------------------------------------------------------
//------------- Bus Package --------------------------------
//---------------------------------------------------------------

package pBus_savestates_pkg;

	localparam int BUS_buswidth = 64;
	localparam int BUS_busadr = 10;

	typedef struct packed {
		logic [9:0] Adr;
		logic [5:0] upper;
		logic [5:0] lower;
		logic [9:0] size;
		logic [BUS_buswidth - 1:0] def;
	} regmap_type;

endpackage

// (eReg_SavestateV itself, the verbose one, is in Open Pocket GBC's gb_stubs.v: without save states
// it gives the default values)

//---------------------------------------------------------------
//------------- Reg Interface, nonverbose -----------------------
//---------------------------------------------------------------

module eReg_Savestate
	import pBus_savestates_pkg::*;
#(
	parameter regmap_type Reg,
	parameter int index = 0
) (
	input  logic clk,
	input  logic [BUS_buswidth - 1:0] BUS_Din,
	input  logic [BUS_busadr - 1:0] BUS_Adr,
	input  logic BUS_wren,
	input  logic BUS_rst,
	output logic [BUS_buswidth - 1:0] BUS_Dout,
	input  logic [Reg.upper:Reg.lower] Din,
	output logic [Reg.upper:Reg.lower] Dout
);

eReg_SavestateV #(.index(index), .Adr(Reg.Adr), .upper(Reg.upper), .lower(Reg.lower), .def(Reg.def)) iReg_SavestateV (
	.clk     (clk),
	.BUS_Din (BUS_Din),
	.BUS_Adr (BUS_Adr),
	.BUS_wren(BUS_wren),
	.BUS_rst (BUS_rst),
	.BUS_Dout(BUS_Dout),
	.Din     (Din),
	.Dout    (Dout)
);

endmodule
