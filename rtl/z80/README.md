# Z80

T80, a Z80 by Daniel Wallner with the changes of MikeJ, Sorgelig and others, in the version of
MiSTer's ZX Spectrum core, translated from VHDL by [tools/vhdl2sv](../../tools/vhdl2sv/). It
keeps its own licence, at the top of each file. `T80pa` is the CPU with a Z80's bus.

Changed after the translation:

- the ports to read and set all registers at once are gone, and with them the
  need for flip-flops: the registers are in LUT RAM
- the R800's instructions can't be switched on
- `T80pa` begins with a plain opcode fetch after a reset; the original had IORQ active in
  the first one, which looks like an interrupt being acknowledged

How it was checked: original and translation side by side on random programs, all
outputs in each clock and, for 1.5 million clocks, all registers: 10 million clocks,
no difference. The change to the reset was made after that.
