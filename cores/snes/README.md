# SNES

nand2mario's [SNESTang](https://github.com/nand2mario/snestang) as a core of
tang20k-multi. The SNES itself, the DSP chips, the parser of the games' headers and the
SDRAM controller are SNESTang's (which come from the SNES of srg320 and gyurco for
MiSTer and MiST), fetched at a pinned commit; the game from the SD card, the
picture, sound, controllers and board are this repository's.

## Using it

`make core`, copy `build/snes.t20` to the card's `cores/` and the games (`.sfc` or
`.smc`, with or without a copier's header) to `images/snes/`. The menu does the
rest. A game takes about a second per megabyte to load.

- A dark red screen: the file isn't a SNES game, or is larger than 4 MB.
- A dark blue one: the game needs a chip that isn't here (Super FX, SA-1, S-DD1, CX4,
  SPC7110). DSP-1 to DSP-4, ST010 and OBC-1 are.

| | Player 1's keyboard | Gamepad | Xbox pad |
|---|---|---|---|
| directions | arrows, or W A S D | stick or D-pad | left stick or D-pad |
| Y, B, A, X | J K L I, or Z X C V | buttons 4, 3, 2, 1 | X, A, B, Y (by their places) |
| L, R | Q E, or U O | buttons 5, 6 | LB, RB |
| Start | Enter | Start | Menu |
| Select | right shift, backspace or space | Select | View |

A gamepad in either port is player 1's; with two of them, the one in the second
port is player 2's. The keyboard of the PC cores' `tools/remote` works too.
Button S1 is the console's reset; S2, held for a second and let go, leads back
to the menu.

## Limits

- **Games don't save yet.** The cartridge's RAM works, but is lost with the power.
- No PAL: such games run at 60 Hz, or refuse to.
- In the modes with 512 dots a line every other dot is left out.
- The machine runs 0.6% fast (21.6 MHz), and the output with it, at 60.4 Hz: the
  picture never tears or skips, but a display has to accept frames of 519 and
  520 lines.
- The FPGA is full: all of its block RAM and 85% of its LUTs.

## How it works

`rtl/snes_loader.sv` reads the file through the shared `sd_card.sv`, which has its
place on the card from the launch parameters ([docs/launch.md](../../docs/launch.md)).
It looks at both places where the game's header can be, gives the better one to
SNESTang's `smc_parser`, and writes the game to the SDRAM.

`rtl/snes_video.sv` makes 640x480 from 256x224 (or 239), two dots to five pixels and
each line twice, from a ring of eight lines in two block RAMs; the output's frame
follows the SNES's. `rtl/snes_audio.sv` takes the sound from 32 to 48 kHz.

`scripts/patches/snestang` has four changes:

- **Games of 4 MB.** SNESTang has the SNES's 128 KB of RAM and the cartridge's at the
  end of the 4 MB that the game is in, so the largest ones overwrote themselves.
  They now have both in the sound chip's bank of the SDRAM. The CPU can't wait for
  its data, so when both want the bank the sound chip does: its next step comes a
  little later, the one after that on time. Smaller games run as before.
- The sound chip runs at its own rate. SNESTang's is 0.6% faster, for the time
  that the machine stands still in every frame, which here it doesn't.
- The SDRAM's refresh keeps clear of a write to the video RAM just before it: a clock
  was missing there.
- Two things that no game here can use are left out, so that the packed core fits the
  BL616 (it takes 400 KB, this is 99% of that): the program of the first DSP-1, for which
  SNESTang always gives the later 1B, and the S-RTC, whose only game has 5 MB.
  `scripts/dsproms.py` cuts the program out.

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches SNESTang on first use
    make core           # build/snes.t20
    make -j4 sim        # Verilator: SNESTang's test program from a model of the SD
                        # card, one that isn't a game, one with a Super FX, and one
                        # of 4 MB
    make play GAME=... MS=3000      # any game: its last frame and sound, sim/out/game.*

The simulation has a model of the SDRAM chip, which complains when its timing
isn't kept, and compares what the CPU and the sound chip read with what was written
there. A second of the SNES takes about a minute.

GPL-3.0, as SNESTang is ([LICENSE](LICENSE)).
