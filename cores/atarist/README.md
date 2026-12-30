# Atari ST

An STE, or an ST if its ROM is one's, with 4 MB, colour monitor, blitter, DMA sound, a floppy drive or a hard disk, mouse and
two joysticks, for tang20k-multi.

## Using it

The operating system goes into the board's SPI flash, once: `make rom` (see below). Then `make
core`, copy `build/atarist.t20` to the card's `cores/` and disk images, not zipped, to
`images/atarist/`:

| | |
|---|---|
| `.st`, up to 2.9 MB | the floppy in drive A |
| larger ones, up to 1 GB | a hard disk (ACSI device 0) with a partition table, an Atari's or a PC's with FAT16 |

Both can be written to, and that goes straight to the image on the card. "The SD card itself"
starts without a disk. An `.msa` has to be converted to an `.st` first.

| | |
|---|---|
| USB mouse | the mouse |
| gamepad | the joystick in port 1, that of most games: A fires. A second pad is in port 0 |
| F12, button S1 | reset |
| Page Up; End or Page Down | Help; Undo |
| Num Lock, Scroll Lock | `(` and `)` of the number block |

The other keys are where they are on an ST. The keyboard of the PC cores' `tools/remote` works
too. S2, held for a second and let go, leads back to the menu. Don't do that, nor switch
off, while a program saves something: the image would keep half of it.

## The ROM

Atari's TOS is still somebody's, so `make roms` fetches [EmuTOS](https://emutos.sourceforge.io)
1.4, a free one (GPL-2.0), the 256 KB version for English keyboards. Much works with it, games
that jump into the original's middle do not. `make roms TOS=FILE` takes a TOS of 192 or 256 KB instead
(not zipped); then `make rom` again. The core stays the same, but is what the ROM is made for: with
1.00 to 1.04, which are at FC0000, an ST with a blitter, without the STE's colours, sound and scrolling;
with 1.06 or later an STE.

EmuTOS has a driver for hard disks inside. Atari's TOS doesn't: it starts from one only if a driver is installed on it.

## What is there

- the 68000, cycle by cycle, the STE's GLUE, MMU and shifter, both ACIAs, the MFP, the blitter, the
  YM2149, the DMA sound with its tone and volume control
- 50 and 60 Hz, shown at 60 Hz without tearing: 320 x 200 or 640 x 200 and 20 lines of border
  above and below. Those left and right don't fit. Colours may change at any dot
- `.st` images of any usual format: 9 to 11 sectors, one side or two, HD

Not there: the monochrome monitor (640 x 400), a second drive or changing disks, copy protected
disks (`.stx`), MIDI, printer, serial port, a clock that knows the time, the STE's extra joystick ports,
and programs that run in the keyboard's own processor (a few demos).

## How it works

The chipset runs at 32.085 MHz, the SDRAM at twice that: of the 16 clocks of each quarter of
a microsecond, the RAM has the first, the ROM or the picture for the output the second, refresh the
third (`rtl/st_mem.sv`). `rtl/st_frame.sv` keeps three pictures of 640 x 240 dots in the SDRAM;
`rtl/st_rom.sv` copies the ROM there at the start. `rtl/st_disk.sv` reads and writes
the card's sectors when the floppy controller or the hard disk asks. `rtl/st_ikbd.sv` answers
the commands of the keyboard's processor, without being one.

| LUTs | block RAM | packed |
|---|---|---|
| 86% | 17 of 46 | 349 KB |

## What is whose

Fetched by `scripts/fetch.sh`, not in this repository; `scripts/patches/` has one change, which puts the
keyboard outside:

| | |
|---|---|
| chipset | [MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano) by Till Harbaum, from the MiST and MiSTer cores: GSTMCU and shifter by Gyorgy Szombathelyi after the schematics that Christian Zietz recovered, MFP, ACIA, DMA, ACSI and FDC1772 from MiST. The repository has no licence of its own, most of the larger files are under the GPL, `atarist.v` and many smaller ones say nothing |
| fx68k, blitter | Jorge Cwik, GPL-3.0 |
| JT49 | Jose Tejada, GPL-3.0 |
| `rtl/` | written for this core |

## Building

    make rom            # fetches EmuTOS and writes it into the board's SPI flash
    make bitstream      # Gowin IDE, see tools/gw_sh.sh
    make core
    make -j3 sim        # Verilator: a floppy at 50 and at 60 Hz, a hard disk (needs mtools); ten minutes
    make play GAME=... MS=6000 KEYS="2c 2600"    # any disk: its picture and sound, sim/out/game.*

Our part is GPL-3.0-or-later, see [LICENSE](LICENSE). As the terms of the chipset aren't clear for every file, build the
core for yourself, but don't pass its bitstream on ([LICENSES.md](../../LICENSES.md)).
