# Commodore VIC-20

A VIC-20 (PAL) with a joystick, a 1541, a cassette recorder, cartridges and memory expansion,
for tang20k-multi.

## Using it

It needs a VIC-20's ROMs, of which there are no free ones, once:

    make roms KERNAL=kernal.901486-07.bin BASIC=basic.901486-01.bin CHARS=characters.901460-03.bin

Then `make core`, copy `build/vic20.t20` to the card's `cores/` and the files, not zipped, to
`images/vic20/`. The core finds out what a file is, and starts it:

| | |
|---|---|
| `.prg`, `.t64` | copied into the memory, then `RUN`, or `SYS` and its address; of a `.t64` the first program |
| `.d64` | in the drive: `LOAD"*",8,1`, then `RUN` |
| `.tap` | in the recorder: `LOAD`, then `RUN` |
| cartridges | `.crt` (plain ones), or the bare contents: with their address in front, as most `.prg` ones, or without, of 8 KB for A000 |

"The SD card itself" starts plain BASIC.

A program's address says which memory expansion it was made for, and it gets that: none for 1001,
3 KB for 0401, all (3 KB, 24 KB and the 8 KB at A000) for 1201 or from 2000 on; so does the first program on a
disk. **F10** changes it, with a reset: none, 3 KB, all, for tapes, or where that was wrong.

A cartridge of 16 KB that comes as two files (`...-6000.prg` and `...-a000.prg`) has to be one:

    (cat game-6000.prg; tail -c +3 game-a000.prg) > game.prg

| | |
|---|---|
| gamepad | the joystick: A, B or X fires. Y is Space, Start F1, Select RUN/STOP |
| number block | the same: 8 2 4 6, 0 fires (Num Lock doesn't matter) |
| F10 | the next memory expansion |
| F12, button S1 | reset, and start the file again |
| Esc, Page Up | RUN/STOP, RESTORE |
| Tab, left Ctrl or Alt | CTRL, C= |
| `-` `=` | `+` `-` |
| `[` `]` `;` `'` `\` | `@` `*` `:` `;` `=` |
| `` ` ``, Delete, Insert | arrow left, arrow up, pound |

The other keys are themselves, with the VIC's own signs on Shift: Shift 2 is `"`. The keyboard
of the PC cores' `tools/remote` works too. S2, held for a second and let go, leads back to
the menu.

## What is there

- the VIC (6561), cycle by cycle, with changes of its registers inside a line; 50 Hz, shown
  at 60 Hz without tearing: 213 dots, each three wide, and 240 lines, the text in the middle. Where a program puts its picture
  as on an American machine, further up and to the left, the view follows
- its three voices and the noise, with the steps of the real output and its low pass
- the 1541 as a computer of its own with the C64 core's small DOS (`LOAD` by name, the
  directory, the status); `DOS=FILE` for `make roms` takes the original's 16 KB, which fast loaders need

Not there: writing to disks and tapes, an NTSC machine (its programs run, a little faster than there), paddles, a light
pen, cartridges with banks (Mega-Cart, Final Expansion), a cartridge and memory expansion together.

A file's length is only known in sectors of 512 bytes, so up to 511 bytes of whatever
follows it on the card are copied behind a program.

## How it works

One clock of 31.035 MHz, 28 for one of the machine's cycles: the VIC reads in the first
11, the CPU in the last 12 (`rtl/machine.sv`). The 5 KB that the VIC can see and the ROMs are
block RAM; the expansion port, the file and the pictures for the output are in the SDRAM.
`rtl/insert.sv` puts a cartridge to its places before the start, `rtl/starter.sv`
a program into the memory as soon as BASIC waits, and types the command.

| LUTs | block RAM | packed |
|---|---|---|
| 46% | 33 of 46 | 291 KB |

## What is whose

| | |
|---|---|
| `rtl/vic6561.sv` | written for this core; the chip's behaviour and the voltages of its sound are what the [VICE](https://vice-emu.sourceforge.io) project found out |
| T65 | the CPUs, [a2600's](../a2600/) |
| `via6522.sv`, `drive.sv`, `tape.sv` | the [C64 core's](../c64/) |
| the rest | written for this core |

## Building

    make roms ...       # see above, first
    make bitstream      # Gowin IDE, see tools/gw_sh.sh
    make core
    make -j sim         # Verilator: test programs, cartridges, a disk and a tape; the tape takes about seven minutes, the rest three
    make play GAME=... MS=6000      # any file: its picture and sound, sim/out/game.*

GPL-3.0, see LICENSE.
