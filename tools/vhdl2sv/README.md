# VHDL to SystemVerilog

Some of the machines that the cores are made from are VHDL. Here is how they became SystemVerilog
(`cores/a2600/rtl/port`, `cores/gb/rtl/port`, two files in `cores/c64/rtl/port`), and the proof that they still do the same. The
ports are the sources now: nothing here is needed for a build.

- `vhdl2sv.py` translates the synthesisable part of VHDL that these projects use and
  keeps names, structure and comments. It prints a note where somebody should look.
- `prepare_*.py` first rewrites the few things that have no good translation: data buses shared
  through `Z`, procedures with several results, latches that nobody meant.
- `netlist.sh` has GHDL make a Verilog netlist of the original.
- `lockstep.py` runs port and netlist side by side in Verilator with random inputs and
  compares every output in every clock; it also names output bits that never moved.
- `port.sh a2600|gb` does all of that (half a minute) and lists what has been changed by hand in the
  repository since.
- The C64's two, the VIC-II and the drive's 6522, went through `prepare_c64.py` and the same
  steps by hand; `port.sh` doesn't know them.

It needs Verilator, git, and GHDL (5.0.1 was used; `GHDL=` says where it is).

What random inputs don't reach isn't compared: for a CPU they are a good test, for a
whole machine a game is a better one.
