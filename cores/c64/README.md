# Commodore 64

A C64 (PAL) with a joystick in each port, a 1541, a cassette recorder and cartridges, for
tang20k-multi.

## Using it

`make core`, copy `build/c64.t20` to the card's `cores/` and the files, not zipped, to
`images/c64/`. The core finds out what a file is, and starts it:

| | |
|---|---|
| `.prg`, `.t64` | copied into the memory, then `RUN`, or `SYS` and its address; of a `.t64` the first program |
| `.d64` | in the drive: `LOAD"*",8,1`, then `RUN` |
| `.tap` | in the recorder: `LOAD"",1`, then `RUN` |
| `.crt` | plain ones (8 KB, 16 KB, Ultimax), Simons' BASIC, Ocean, Fun Play, System 3, Dinamic, Magic Desk, EasyFlash |

"The SD card itself" starts plain BASIC.

| | |
|---|---|
| gamepad | the joystick in port 2: A, B or X fires. Y is Space, Start F1, Select RUN/STOP. A second pad is in port 1 |
| number block | the same: 8 2 4 6, 0 fires (Num Lock doesn't matter) |
| F11 | the joysticks change ports |
| F12, button S1 | reset, and start the file again |
| Esc, Page Up | RUN/STOP, RESTORE |
| Tab, left Ctrl or Alt | CTRL, C= |
| `-` `=` | `+` `-` |
| `[` `]` `;` `'` `\` | `@` `*` `:` `;` `=` |
| `` ` ``, Delete, Insert | arrow left, arrow up, pound |

The other keys are themselves, with the C64's own signs on Shift: Shift 2 is `"`. The keyboard
of the PC cores' `tools/remote` works too. S2, held for a second and let go, leads back to
the menu.

## The ROMs

A C64's ROMs are still somebody's, so the core is built with free ones:

- the [Open ROMs](https://github.com/MEGA65/open-roms) of the MEGA65 project for KERNAL, BASIC
  and characters. What only uses the KERNAL's official entries works with them, a game that
  jumps into the middle of the original may not
- a small DOS for the drive, [dos/](dos/), made for this core: `LOAD` by name, `*` and `?`, the
  directory (`LOAD"$",8`), the status on channel 15, files read one at a time. Fast loaders
  need the original

With files of the original ROMs, `make roms KERNAL=... BASIC=... CHARS=... DOS=...` puts those
in instead (KERNAL and BASIC may be one file of 16 KB; `DOS` is the 1541's 16 KB); then `make core`
again.

## What is there

- the VIC-II with all its modes, sprites, collisions and the CPU's lost cycles; 50 Hz, shown
  at 60 Hz without tearing: the text's 320 dots and 20 lines of border above and below
- a 6581 SID with its filter; both CIAs
- the 1541 as a computer of its own, reading the disk's code bit by bit

Not there: writing to disks (the tab is over the notch) and tapes, changing disks, `.g64`,
freezer cartridges, NTSC, paddles, a mouse, a RAM expansion.

A file's length is only known in sectors of 512 bytes, so up to 511 bytes of whatever
follows it on the card are copied behind a program.

## How it works

One clock of 31.528 MHz, 32 for one of the machine's cycles: the VIC-II has the SDRAM in
the first half, the CPU in the second (`rtl/machine.sv`). The whole file is in the SDRAM too;
drive, recorder and the pictures for the output (`rtl/home/frame_store.sv`) read and write in between.
`rtl/starter.sv` stops the CPU when the KERNAL first waits for a key, puts the program into the memory
and the command into the keyboard's buffer.

| LUTs | block RAM | packed |
|---|---|---|
| 64% | 32 of 46 | 353 KB |

## What is whose

| | |
|---|---|
| `rtl/port/video_vicii_656x.sv`, `via6522.sv` | FPGA64's VIC-II (Peter Wendrich, MiSTer) and Gideon Zweijtzer's 6522, from [C64Nano](https://github.com/MiSTle-Dev/C64Nano), translated by [tools/vhdl2sv](../../tools/vhdl2sv/) (`prepare_c64.py`) and compared with the originals in lockstep: no difference |
| `rtl/port/mos6526.v` | the CIA by Rayne and slingshot, from there |
| `rtl/port/sid_*` | the SID by Alexey Melnikov, from there |
| `sid_dac.sv`, `sid_filter.sv` | the SID's DAC and filter, by Dag Lem (reDIP SID) and Alexey Melnikov, under the CERN-OHL-S v2. That isn't compatible with the GPL of the rest, so `scripts/fetch.sh` gets them from C64Nano and they aren't in this repository; don't pass on bitstreams of this core ([LICENSES.md](../../LICENSES.md)) |
| T65 | the CPUs, [a2600's](../a2600/) |
| the rest | written for this core; the machine's timing follows FPGA64 |

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches the ROMs on first use
    make core
    make -j sim         # Verilator: test programs, cartridges, a disk and a tape; the tape takes about 20 minutes, the rest seven
    make play GAME=... MS=6000      # any file: its picture and sound, sim/out/game.*
    dos/make.sh         # dos/dos.hex again, after a change (sdcc 4.5)

GPL-3.0, see LICENSE.
