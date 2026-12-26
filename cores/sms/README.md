# Master System and Game Gear

[SMSTangNano20k](https://github.com/Schmiddty/SMSTangNano20k) as two cores of
tang20k-multi. The machine itself (CPU, VDP, sound, mappers) is from there, which has it
from MiSTer's SMS core, fetched at a pinned commit; the game from the SD card, the
SDRAM, saves, picture, sound output, controllers and board are this repository's.

## Using it

`make cores`, copy `build/sms.t20` and `../gg/build/gg.t20` to the card's `cores/`, the
games (`.sms`, `.gg`, not zipped) to `images/sms/` and `images/gg/`. A dark red screen
means that the file isn't a game, or is larger than 4 MB.

| | Keyboard | Gamepad |
|---|---|---|
| directions | arrows, or W A S D | stick or D-pad |
| 1 | Z or J | B, Y |
| 2 | X or K | A, X |
| Pause; the Game Gear's Start | Enter | Start |

The first gamepad is player 1's, a second one player 2's. The keyboard of the PC cores'
`tools/remote` works too. Button S1 is the console's reset; S2, held for a second and let go,
leads back to the menu.

**Saves.** A file doesn't say whether its cartridge had a battery, so each game gets
32 KB in `saves/sms/` or `saves/gg/`, written a second after the game's last write to
its RAM, at the latest ten seconds after the first, and when S2 is pressed.

## Limits

- No PAL: such games run at 60 Hz.
- No light gun, paddle or 3D glasses.
- The machine runs 0.6% fast (21.6 MHz), and the output with it, at 60.3 Hz: the picture
  never tears or skips, but a display has to accept frames of 522 and 523 lines.

## How it works

One source, two bitstreams: `rtl/config.sv` here or in `../gg` says which. `rtl/sms_sys.sv`
puts the machine between the shared parts; `rtl/sms_video.sv` makes 640x480 without a
frame buffer, 2.5 x 2 pixels a dot on the Master System with its border, 4 x 3 on the Game
Gear. The SDRAM controller, the saves and the sound output are `rtl/console`, which
the Game Boy has too.

`scripts/patches/smstang` has one change: the cartridge's RAM is chosen by the address
alone, not only once the CPU reads, so that the SDRAM has the byte in time.

| | LUTs | block RAM | packed |
|---|---|---|---|
| Master System | 58% | 26 of 46 | 320 KB |
| Game Gear | 40% | 30 of 46 | 222 KB |

## Building

    make bitstreams     # Gowin IDE, see tools/gw_sh.sh; fetches the sources on first use
    make cores
    make -j sim         # Verilator, with test cartridges that rtl/console/sim/cart.py makes
    make play GAME=... MS=3000 [SYS=gg]     # any game: its picture and sound, sim/out/game.*

The simulation compares what the CPU reads from the cartridge with the file and with what was
written, and has a model of the SDRAM chip that complains when its timing isn't kept.
The test cartridges check all colours, the mapper, the buttons, and the saves: a first
start, a second one, a card that is away for a while, button S2.

GPL-3.0 ([LICENSE](LICENSE)).
