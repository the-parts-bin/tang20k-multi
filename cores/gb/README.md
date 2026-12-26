# Game Boy and Game Boy Color

[Open Pocket GBC](https://github.com/LakoMoor/open-pocket-gbc) as a core of tang20k-multi.
The machine itself is from there, which has it from MiSTer's Gameboy core, fetched
at a pinned commit; so are the boot ROMs (SameBoy's, MIT). The game from the SD card, the
SDRAM, saves, picture, sound output, controllers and board are this repository's.

## Using it

`make core`, copy `build/gb.t20` to the card's `cores/` and the games (`.gb` and `.gbc`, not
zipped) to `images/gb/`. A game for the Color runs on one, any other on the grey Game Boy.

- A dark red screen: the file isn't a game, or is larger than 4 MB.
- A dark blue one: the cartridge has a chip that isn't here (the camera, MBC6, MBC7, HuC3,
  TAMA5, MMM01). MBC1, 2, 3 with its clock, 5 and HuC1 are.

| | Keyboard | Gamepad |
|---|---|---|
| directions | arrows, or W A S D | stick or D-pad |
| B | Z or J | B, Y |
| A | X or K | A, X |
| Start | Enter | Start |
| Select | right shift, backspace or space | Select |
| other colours for the grey games | Q, E | L, R |

Button S1 is the machine's reset; S2, held for a second and let go, leads back to the menu.

**Saves.** Games with a battery save to `saves/gb/`, a second after their last write, at the
latest ten seconds after the first, and when S2 is pressed. The file is the RAM as other
emulators have it, with 128 KB of room, and the clock of an MBC3 in the sector behind the game's
RAM. That clock stands still while the game isn't running: the board has nothing that would
know how long that was.

## Limits

- No link cable, no Super Game Boy borders or colours.
- The machine runs 0.6% fast (33.75 MHz). The picture goes through three frame buffers in
  the SDRAM, 480x432 in the middle of 640x480; the output drops a line now and then
  (524 instead of 525) to stay with the machine.

## How it works

`rtl/gb_sys.sv` puts the machine between the shared parts of `rtl/console` (SDRAM controller,
saves, sound) and has the clock's way to the card; `rtl/gb_video.sv` shows the pictures that the
project's `fb_writer.sv` leaves in the SDRAM; `rtl/gb_rams.sv` has the memories.

The CPU and the sound are VHDL in the project. `rtl/port` has them as SystemVerilog, translated by
[tools/vhdl2sv](../../tools/vhdl2sv/) and compared with GHDL's reading of the original in lockstep, with random
inputs: no difference in millions of clocks. Bitstream and simulation are both made from that.

`scripts/patches/pocketgbc` has two changes: the RAMs' enables are connected, and
`cart.v` declares its nets before it uses them. Without that GowinSynthesis only warns, and
leaves the mappers' selection without a driver.

It takes 53% of the LUTs and 39 of the 46 block RAMs, 279 KB packed. The timing is met by a
little only: 34.5 MHz.

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches the sources on first use
    make core           # build/gb.t20
    make -j sim         # Verilator, with test cartridges that rtl/console/sim/cart.py makes
    make play GAME=... MS=3000      # any game: its picture and sound, sim/out/game.*

The simulation leaves out the boot ROM's logo, compares what the CPU reads from the cartridge
with the file and with what was written, and checks the SDRAM's timing. A second takes about half
a minute. The test cartridges check the colours, double speed, the banks, the buttons, and the
saves with the clock.

GPL-3.0 ([LICENSE](LICENSE)).
