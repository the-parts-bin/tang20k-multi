# NES

nand2mario's [NESTang](https://github.com/nand2mario/nestang) as a core of
tang20k-multi. The NES itself, the cartridges' mappers, the parser of `.nes`
files and the SDRAM controller are NESTang's, fetched at a pinned commit; the
game from the SD card, the picture, sound, controllers and board are this
repository's.

## Using it

`make core`, copy `build/nes.t20` to the card's `cores/` and the games (`.nes`)
to `images/nes/`. The menu does the rest. A dark red screen means that the file
isn't an NES game, or is cut short.

| | Player 1's keyboard | Gamepad |
|---|---|---|
| directions | arrows, or W A S D | stick or D-pad |
| A | X or K | A, X |
| B | Z or J | B, Y |
| Start | Enter | Start |
| Select | right shift, backspace or space | Select |

A gamepad in either port is player 1's; with two of them, the one in the second
port is player 2's. The keyboard of the PC cores' `tools/remote` works too.
Button S1 is the console's reset; S2, held for a second and let go, leads back
to the menu.

## Limits

- Battery saves are lost at power-off or on leaving the game.
- Konami's VRC mappers (21-26, 73, 75, 85) are missing: NESTang has them
  commented out. No Famicom Disk System, no NSF, no PAL, no files with a
  trainer.
- The gamepads understood are the common low-speed USB ones.
- The machine runs 0.6% fast (21.6 MHz), and the output with it, at 60.4 Hz: the
  picture never tears or skips, but a display has to accept frames of 521 and
  522 lines.

## How it works

`rtl/rom_reader.sv` reads the file through the shared `sd_card.sv`, which has
its place on the card from the launch parameters ([docs/launch.md](../../docs/launch.md)),
and streams it to NESTang's `GameLoader`, which writes it to the SDRAM.
`rtl/nes_video.sv` makes 640x480 from the NES's 256x240, two dots to five pixels
and each line twice, from a ring of eight lines in one block RAM; the output's
frame follows the NES's.

`scripts/patches/nestang` has two changes: the SDRAM controller is told that it
is on the Nano 20K, and a wire that was declared twice is declared once.

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches NESTang on first use
    make core           # build/nes.t20
    make -j3 sim        # Verilator: a game (NES15, which comes with NESTang) from
                        # a model of the SD card, a bad file and a short one

GPL-3.0, as NESTang is ([LICENSE](LICENSE)).
