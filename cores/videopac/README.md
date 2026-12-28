# Philips Videopac+

[MiSTer's Odyssey 2 / Videopac core](https://github.com/MiSTer-devel/Odyssey2_MiSTer) by Jamie Blanks as a core
of tang20k-multi: the G7400 (Videopac+), chip by chip after its circuit diagram. It plays the games of
the G7000 too. The game from the SD card, the keys, picture, sound output and board are this
repository's.

## Using it

The BIOS isn't in the repository, nor used from MiSTer's: build the core with your own
(below). `make core`, copy `build/videopac.t20` to the card's `cores/` and the games (`.bin`, not zipped, up to
16 KB) to `images/videopac/`.

Most games begin with "SELECT GAME" and wait for a digit.

| | Keyboard | Gamepad |
|---|---|---|
| joystick | arrows | stick or D-pad |
| action | either Ctrl | A, B |
| 0 to 9 | themselves, on the number block too | 0: L, 1: Start, 2: X, 3: Y |
| letters, space, `.` `?` `-` `=` | themselves (`?` without Shift) | |
| `+` `×` `÷` | those of the number block | |
| YES, NO | Y, N | |
| CLEAR, ENTER | Backspace, Enter | ENTER: R |
| RESET | F5 | Select |
| the G7400's further keys: SHIFT, CTRL, BREAK, LOCK, RET, ESC | Shift, left Windows key, End, Caps Lock, Enter of the number block, Esc | |

One gamepad (or the arrows) is both joysticks, as games differ in which one they want. Two gamepads
are the right one and the left one.

Button S1 switches the console off and on; S2, held for a second and let go, leads back to the menu.
The keyboard of the PC cores' `tools/remote` works too.

## Cartridges

The kind of cartridge is found by its size and a table of checksums (MiSTer's): 2, 4 and 8 KB, those of 3 KB
banks, Videopac 31 and 40, and the Videopac+ ones of 12 and 16 KB with a latch (Air Battle, Neutron
Star, Helicopter Rescue, Trans American Rally).

Not there: The Voice, the chess module (C7010), the home computer module (C7420), and the G7000 and the
Odyssey 2 as machines of their own; the latter's NTSC games run at the G7400's 50 Hz.

## How it works

One clock of 35.47 MHz, four of the G7400's crystal. All of the machine's memory and the cartridge are block RAM.
The SDRAM only has the pictures (`rtl/home/frame_store.sv`), which turns 50 Hz into 60 without tearing. Of the 368 x 242
dots 320 x 240 are shown, where the EF9340 has its 40 x 24 characters.

`scripts/patches` has the changes to MiSTer's files, which are for the Gowin tools only.

| LUTs | block RAM | packed |
|---|---|---|
| 40% | 24 of 46 | 238 KB |

## Building

    make roms BIOS=FILE     # the G7400's (1024 bytes, not zipped), or the Jopac's; fetches the sources
    make bitstream          # Gowin IDE, see tools/gw_sh.sh
    make core
    make -j sim             # Verilator: two test cartridges, their pictures compared dot by dot
    make play GAME=... MS=3000 KEYS="1e 1500:150 last"     # any game: its last picture and sound, sim/out/game.*

GPL-3.0, see LICENSE.
