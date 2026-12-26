# ZX81 and ZX80

A ZX81 with a 16 KB RAM pack, and a ZX80 with its first ROM, for tang20k-multi, written for
it. The Z80 is MiSTer's T80 as SystemVerilog ([rtl/z80](../../rtl/z80/README.md)); the
picture's circuit follows Grant Searle's description of the machine and MiSTer's ZX81 core.

## Using it

`make core`, copy `build/zx81.t20` to the card's `cores/` and the programs, not zipped,
to `images/zx81/`: `.p` and `.p81` for the ZX81, `.o` for the ZX80, which the core
becomes then. The core types `LOAD ""` itself; a ZX80's program needs `RUN` (R, Enter)
after that. "The SD card itself" starts plain ZX81 BASIC.

| | |
|---|---|
| letters, digits, Enter, Space | themselves; Space is also BREAK |
| Shift | SHIFT |
| arrows, Backspace | SHIFT 5 to 8, RUBOUT |
| `.` `,` `;` `-` `=` `/`, `'` | themselves, and `"` |
| gamepad | 5 6 7 8, A is 0; Start is NEWLINE, Select Space |

F5 or button S1 starts the program again. The keyboard of the PC cores' `tools/remote` works
too. S2, held for a second and let go, leads back to the menu.

## What is there

- 16 KB of RAM, another 8 KB at 2000 for character sets, 128 characters, high
  resolution pictures by way of the I register (WRX)
- a sound chip as the ZON X-81 has it
- 50 Hz, shown at 60 Hz without tearing; the picture is what the CPU makes, so FAST mode
  leaves the last one standing where a television would flicker

Not there: colour (Chroma 81), larger RAM packs, `SAVE`, real tapes.

## How it works

One clock of 26 MHz, eight for one of the CPU's. All of the memory is block RAM, the file
too: when the ROM's `LOAD` starts to listen, the CPU finds a waiting loop there until the
file has been copied (`rtl/machine.sv`). The SDRAM is only for the pictures
(`rtl/home/frame_store.sv`).

| LUTs | block RAM | packed |
|---|---|---|
| 31% | 35 of 46 | 195 KB |

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches the ROMs on first use
    make core
    make -j sim         # Verilator: test programs for both machines
    make play GAME=... MS=6000      # any program: its picture and sound, sim/out/game.*

The simulation compares the picture of all characters with the ROM's, dot by dot.

The ROMs are fetched, not in the repository: they are Amstrad's, who allow their
distribution with emulators but keep the copyright.

GPL-3.0, see LICENSE.
