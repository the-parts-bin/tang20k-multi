# Atari 2600

[A2600Nano](https://github.com/MiSTle-Dev/A2600Nano)'s machine as a core of tang20k-multi:
Retromaster's A2601 with the T65 CPU, as MiSTer and MiSTle have developed it, ported from VHDL to
SystemVerilog. The game from the SD card, the SDRAM, picture, sound output, controllers and
board are this repository's.

## Using it

`make core`, copy `build/a2600.t20` to the card's `cores/` and the games (`.a26` or `.bin`, not
zipped) to `images/a2600/`.

- A dark red screen: the file isn't a game, or is larger than 64 KB.
- A dark blue one: its cartridge is of a kind that isn't here (below).

| | Keyboard | Gamepad |
|---|---|---|
| joystick | arrows, or W A S D | stick or D-pad |
| fire | X or K | A, X |
| second button | Z or J | B, Y |
| Game Reset | Enter | Start |
| Game Select | right shift, backspace or space | Select |
| both difficulty switches, B (at first) or A | Q | L |
| paddles instead of the joystick, and back | E | R |

Many games only start with Game Reset. For a paddle game (Breakout, Kaboom!, Warlords) press R or E
once: left and right then turn the knob, faster the longer they are held, and a stick that is
only leant turns it slowly. Two gamepads are two joysticks, or paddles 1 and 2.

Button S1 switches the console off and on; S2, held for a second and let go, leads back to the menu.

## Cartridges

The file doesn't say which cartridge it is from; `rtl/cart_type.sv` finds that out by its size and the
instructions that switch banks, with Stella's signatures. There are: 2K, 4K, F8, F6, F4 (each with
or without the Superchip), FA, FE, E0, E7 (8 and 16 KB), 3F (8 KB), CV (2 KB), UA, DPC (Pitfall II), F0 (64 KB), and
collections of 2 KB games of more than 32 and less than 64 KB, of which S1 starts the next.

Not there: the Supercharger's tapes, 3E, 3F above 8 KB, EF, SB, WD, and the cartridges with an ARM
(DPC+, CDF, CTY).

## Limits

- No driving controllers, keypads, light gun, or paddles 3 and 4. The switch for black and white
  is always on colour.
- PAL games run at their own speed and with their colours, but the picture stays at 60 Hz, so
  something that moves can tear. NTSC games don't, if their frames have 259 to 267 lines.
- The machine runs 0.6% fast (3.6 MHz). A display has to accept frames of 517 to 535 lines.

## How it works

`rtl/a2600_sys.sv` puts the machine between the shared parts of `rtl/console`. The cartridge is in the
SDRAM, which has 15 clocks of 18 MHz to find a byte. `rtl/a2600_video.sv` keeps a frame of 160 x 240 dots
in block RAM and shows it as 640 x 480.

`rtl/port` is the machine. It was translated by `tools/vhdl2sv` and compared with the original in
lockstep, with random inputs: no difference in millions of clocks. After that a few things were
changed; `tools/vhdl2sv/port.sh a2600` shows them:

- the machine gives colour numbers, the colour table is on the picture's side;
- the music of DPC cartridges: the original's index was negative and the three voices silent;
- two selections in the CPU have a default, without which GowinSynthesis made latches.

It takes 38% of the LUTs and 30 of the 46 block RAMs, 206 KB packed.

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh
    make core           # build/a2600.t20
    make -j sim         # Verilator, with test cartridges that sim/cart.py makes
    make play GAME=... MS=3000      # any game: its picture and sound, sim/out/game.*

The simulation compares what the CPU reads with the file and checks the SDRAM's timing. The test
cartridges, NTSC and PAL, check all colours, the banks, the Superchip's RAM, joystick, switches, paddle and sound.
`sim-types` has made-up files for the detection. 251 games have been run for a few seconds each: all start but
eight of the Supercharger's, which the core refuses.

GPL-3.0 ([LICENSE](LICENSE)); T65 has a BSD-like licence, in its files.
