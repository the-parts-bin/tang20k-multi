# Amiga

An Amiga with a 68000 for tang20k-multi: floppies or a hard disk, mouse, two joysticks, stereo sound.
Which one depends on the ROM:

| | |
|---|---|
| Kickstart 1.x | an A500: OCS, 512 KB of chip RAM and 512 KB of slow RAM, no hard disk. What most games want |
| any newer one, AROS | nearly an A600: ECS, 2 MB of chip RAM, 1 MB of slow RAM, IDE. (Kickstart 2.05 37.299 has a hard disk driver, but switched off; later ones and AROS use theirs) |

## Using it

The Kickstart goes into the board's SPI flash, once: `make rom` (see below). Then `make core`, copy
`build/amiga.t20` to the card's `cores/` and disk images, not zipped, to `images/amiga/`:

| | |
|---|---|
| `.adf`, 901,120 bytes | the floppy in DF0 |
| 2 to 8 of them in one file: `cat "Game 1.adf" "Game 2.adf" > Game.adf` | the first is in DF0, the second in DF1. F11 goes on by one: the second in DF0, the third in DF1, and round again |
| any other size, below 4 GB | a hard disk with a partition table of the Amiga's (RDB), as emulators and amitools' `rdbtool` make them |

All can be written to, and that goes straight to the image on the card. "The SD card itself"
starts without a disk.

| | |
|---|---|
| USB mouse | the mouse |
| gamepad | the joystick in port 2, that of most games: A fires. A second pad is in port 1 if there is no mouse |
| F12, button S1 | reset, as do Ctrl and both Windows keys |
| F11 | the next disks |
| Scroll Lock | 240 of the 256 lines, each twice, instead of all of them squeezed |
| Windows keys; Page Down too | the Amiga keys |
| Insert or End; Home, Page Up | Help; `(` and `)` of the number block |

The keyboard of the PC cores' `tools/remote` works too. S2, held for a second and let go, leads
back to the menu. Don't do that, nor switch off, while something is saved: the image would keep half
of it, and AROS doesn't start from a hard disk that this has happened to.

## The ROM

Commodore's Kickstart is still somebody's, so `make roms` fetches the free replacement
[AROS](https://www.aros.org) that FS-UAE comes with. It starts disks and has a shell, but many games
need the original. `make roms KICK=FILE` takes a Kickstart of 256 KB, 512 KB or 1 MB
instead (1.3 for games), not an encrypted one; then `make rom` again. The core stays the same.

With AROS, F12 after F11 when it waits for a disk: it doesn't always look again by itself.

## What is there

- the 68000, cycle by cycle, Agnus, Denise and Paula with OCS or ECS, both CIAs, the blitter at
  the original's speed, Gayle's IDE port
- PAL, shown at 60 Hz without tearing: 320 or 640 dots, 256 lines, any overscan beyond that is cut.
  Colours may change at any dot

Not there: AGA, a 68020, fast RAM, NTSC, superhires, interlace as one picture (its two halves alternate), copy
protected disks (`.ipf`, extended `.adf`), `.adz` and `.dms`, serial and parallel port, a clock.

## How it works

The chipset runs at 28.375 MHz, the SDRAM at twice that: of the eight clocks of each 7 MHz cycle the
chips have the first, the picture for the output or refresh the rest (`rtl/ami_mem.sv`).
`rtl/ami_frame.sv` keeps three pictures of 640 x 256 dots in the SDRAM; `rtl/ami_rom.sv` copies the
ROM there at the start and sees what it is. `rtl/ami_disk.sv` reads and writes the card's sectors when
a drive asks, `rtl/ami_input.sv` is the keyboard and the mouse.

| LUTs | block RAM | packed |
|---|---|---|
| 80% | 26 of 46 | 346 KB |

## What is whose

Fetched by `scripts/fetch.sh`, not in this repository; `scripts/patches/` has what is changed: the
picture without scan doubler, when the 68000 takes its data, 1 MB of ROM, Gayle's
identification, the IDE port's alternate status where Kickstart looks for it, and three things of the drive that AROS
stumbles over (the self-test command, no interrupt before the first block written, the second byte of each).

| | |
|---|---|
| chipset | [NanoMig](https://github.com/MiSTle-Dev/NanoMig) by Till Harbaum, from Minimig: Dennis van Weeren, Jakub Bednarski, Tobias Gubener, Rok Krajnc, Alexey Melnikov, Mateusz Nalewajski and others. The repository has no licence of its own; Minimig's main files are GPL-3.0-or-later, `nanomig.v` and many smaller files say nothing |
| fx68k | Jorge Cwik, GPL-3.0 |
| AROS' ROM | the AROS Development Team, AROS Public License |
| `rtl/` | written for this core |

## Building

    make rom            # fetches AROS and writes it into the board's SPI flash
    make bitstream      # Gowin IDE, see tools/gw_sh.sh
    make core
    make -j3 sim        # Verilator: a floppy, two, a hard disk; with AROS, which takes a while
    make play GAME=... MS=6000 KEYS="28 5000"    # any disk: its picture and sound, sim/out/game.*

Our part is GPL-3.0-or-later, see [LICENSE](LICENSE). As the terms of the chipset aren't clear for every file, build the
core for yourself, but don't pass its bitstream on ([LICENSES.md](../../LICENSES.md)).
