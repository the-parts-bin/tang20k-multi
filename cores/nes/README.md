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

| | Player 1's keyboard | Gamepad | Xbox pad |
|---|---|---|---|
| directions | arrows, or W A S D | stick or D-pad | left stick or D-pad |
| A | X or K | A, X | A, Y |
| B | Z or J | B, Y | B, X |
| Start | Enter | Start | Menu |
| Select | right shift, backspace or space | Select | View |

A gamepad in either port is player 1's; with two of them, the one in the second
port is player 2's. The keyboard of the PC cores' `tools/remote` works too.
Button S1 is the console's reset; S2, held for a second and let go, leads back
to the menu.

## Saves

For a game with a battery, the menu makes `saves/nes/NAME.sav` on the card when it
starts it for the first time: 8 KB, as other emulators have them, so a `.sav`
from there can be copied to the same place and the other way round. The game's
name is the link: rename both.

What a game saves is on the card a second after it has stopped writing, or
within ten if it never stops, and at once when S2 goes down on the way to
the menu. LED 3 lights up while it is written. Give it that second before you
switch off.

If the card was last pulled out of a computer without being ejected, the menu
refuses to make new files on it until a computer has checked it.

## Limits

- Of battery-backed RAM the 8 KB at $6000 are saved. A few games (Koei's, on MMC5)
  have more, and their saves aren't whole.
- Konami's VRC mappers (21-26, 73, 75, 85) are missing: NESTang has them
  commented out. No Famicom Disk System, no NSF, no PAL, no files with a
  trainer.
- Gamepads: see [rtl/usb8](../../rtl/usb8/README.md). USB needs the BL616 firmware
  from here, which sets the clock generator for it; with `make sram` there is none.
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

`rtl/nes_save.sv` keeps two copies of the cartridge's RAM in a bank of the SDRAM
that the NES doesn't use, what the game has and what the card has, and writes the
sectors that differ.

`scripts/patches/nestang` has three changes: the SDRAM controller is told that it
is on the Nano 20K, a wire that was declared twice is declared once, and the
SDRAM's model for the simulation can write single bytes.

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches NESTang on first use
    make core           # build/nes.t20
    make -j3 sim        # Verilator: a game (NES15, which comes with NESTang) from
                        # a model of the SD card, a bad file and a short one, and
                        # the saves, with sim/mksave.py's cartridges

GPL-3.0, as NESTang is ([LICENSE](LICENSE)).
