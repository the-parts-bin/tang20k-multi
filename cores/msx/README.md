# MSX

An MSX of the first generation with 64 KB of RAM, for cartridges, written for tang20k-multi:
the VDP (TMS9918A), the sound chip, Konami's SCC, the cartridges' mappers, the keyboard. The
Z80 is MiSTer's T80 as SystemVerilog ([rtl/z80](../../rtl/z80/README.md)), the BIOS
[C-BIOS](https://cbios.github.io), a free one.

## Using it

`make core`, copy `build/msx.t20` to the card's `cores/` and the cartridges (`.rom`,
not zipped, up to 4 MB) to `images/msx/`.

| | |
|---|---|
| letters, digits, signs | the international keyboard's, by their place |
| left Alt, right Alt | GRAPH, CODE |
| Page Up or Pause, Page Down | STOP, SELECT |
| F1 to F5, F6 to F10 | themselves, the shifted ones |
| F12, button S1 | reset |
| F11 | reset, and the cartridge gets another mapper: if a game doesn't start |
| gamepads | the two joysticks: A or X, B or Y; Start is Space, Select RETURN |

The keyboard of the PC cores' `tools/remote` works too. S2, held for a second and let go, leads
back to the menu.

The mapper isn't in a file, so it is guessed from the program, as openMSX does it: none up to
64 KB, Konami with and without SCC, ASCII 8 and 16 KB, a plain one with 8 KB. F11 goes
through these.

## Limits

- C-BIOS has no BASIC: only cartridges run, and not those few that are written in BASIC. With the
  ROM of a real MSX1 (32 KB) there is one: `make roms BIOS=FILE bitstream core`.
- No disks, no cassettes, and cartridges don't save.
- 60 Hz only; games made for 50 Hz run faster.
- An MSX1: no MSX2 games.

## How it works

One clock of 21.477 MHz, six for one of the CPU's and four for a dot. The cartridge and the RAM
are in the SDRAM, the BIOS and the VDP's 16 KB in block RAM. `rtl/home/frame_store.sv` puts the
59.9 Hz picture out at 60 Hz.

| LUTs | block RAM | packed |
|---|---|---|
| 39% | 35 of 46 | 244 KB |

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches C-BIOS on first use
    make core
    make -j sim         # Verilator, with test cartridges that sim/files.py makes
    make play GAME=... MS=5000      # any cartridge: its picture and sound, sim/out/game.*

The test cartridges fill the VDP with random contents in each mode, with sprites of all
sizes; its picture and status are compared with a second model of the chip, in Python, dot by dot.
Others switch the banks of each mapper. All that the CPU reads from the SDRAM is compared
with what it should be.

GPL-3.0, see LICENSE. C-BIOS (2-clause BSD) is fetched, not in the repository.
