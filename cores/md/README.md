# Mega Drive (Genesis)

[Gen Thang](https://github.com/shawnchivers/genthang)'s machine as a core of tang20k-multi:
its version of MiSTer's Mega Drive, with the fx68k, T80, jt12 and jt89, fetched at a pinned
commit. The game from the SD card, the SDRAM's map, saves, picture, sound output, controllers and
board are this repository's.

## Using it

`make core`, copy `build/md.t20` to the card's `cores/` and the games (`.md`, `.gen` or `.bin`: plain
files, not zipped and not `.smd`) to `images/md/`. A dark red screen means that the file isn't a
game, or is larger than 5.5 MB.

| | Keyboard | Gamepad |
|---|---|---|
| directions | arrows, or W A S D | stick or D-pad |
| A | Z or J | Y |
| B | X or K | B |
| C | C or L | A |
| X, Y, Z | Q or U, V or I, E or O | L, X, R |
| Start | Enter | Start |
| Mode | right shift, backspace or space | Select |

The buttons are named as on a SNES pad. The first gamepad is player 1's, a second one
player 2's. The controllers have six buttons; a few old games can't cope with those: hold Mode
while such a game starts, and they have three.

Button S1 is the console's reset; S2, held for a second and let go, leads back to the menu.

**Saves.** A game whose header says that its cartridge has a battery gets 64 KB in `saves/md/`,
written a second after its last write to that RAM, at the latest ten seconds after the
first, and when S2 is pressed.

## Limits

- No PAL: such games run at 60 Hz. The console is an American one, or a Japanese one
  if the header names only Japan.
- Cartridges that save to an EEPROM (some sports games, Wonder Boy in Monster World) don't
  save. Nor does one that is locked on to Sonic & Knuckles, whose header is in the middle of the file.
- No Virtua Racing (its SVP chip), Mega CD, 32X, light gun, mouse or adapters for more than two players.
- An interlaced picture is shown field by field.

## How it works

`rtl/md_sys.sv` puts the machine between the shared parts. `rtl/md_machine.sv` is Gen Thang's
`system.sv` without save states, pausing, faster CPUs, filters and the SVP; the bus timing is
unchanged. ROM, work RAM, the cartridge's RAM and the VDP's memory are all in the SDRAM
(`rtl/md_sdram.sv`, 54 MHz). `rtl/md_video.sv` makes 640x480 without a frame buffer: every line twice, a
dot 2 pixels wide, or 2.5 in the modes with 256. `rtl/md_header.sv` reads the game's header as it is loaded.
A few games, such as Populous and Budokan, choose a dot clock that makes the frames 2% shorter,
which a TV takes but HDMI doesn't: here all lines are equally long.

`scripts/patches/genthang` makes it fit: the 68000's registers are in block RAM and the Z80's in LUT
RAM. Both CPUs were compared with the originals in lockstep on random instructions, 1.2 million bus
cycles of the 68000 and 4 million fetches of the Z80, without a difference in any output or 68000 register.

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches the sources on first use
    make core           # build/md.t20
    make -j sim         # Verilator, with test cartridges that sim/cart.py makes
    make play GAME=... MS=3000      # any game: its picture and sound, sim/out/game.*

The simulation compares what the machine reads from the SDRAM with the file and with what was written,
and has a model of the SDRAM chip that complains when its timing isn't kept. The test
cartridges, for both widths, check arithmetic, the Z80, a picture of 61 colours, the buttons and the
saves: a first start, a second one, a card that is slow or away for a while, button S2.
The test cartridges run on the board too, as do about thirty games, from Golden Axe to Super Street Fighter II (5 MB).

GPL-3.0 ([LICENSE](LICENSE)); some of the machine's files have a BSD-like licence, in them.
