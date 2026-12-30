# ZX Spectrum

A ZX Spectrum 48K and 128K for tang20k-multi, written for it: ULA, sound chip, keyboard,
the loader for snapshots and tapes. Only the Z80 is from elsewhere, MiSTer's T80 as
SystemVerilog ([rtl/z80](../../rtl/z80/README.md)).

## Using it

`make core`, copy `build/zx.t20` to the card's `cores/` and the programs, not zipped,
to `images/zx/`. "The SD card itself" starts plain BASIC.

| File | |
|---|---|
| `.sna` | 48K and 128K snapshots |
| `.z80` | versions 1 to 3, packed or not |
| `.tap` | loads by itself: the core types `LOAD ""` |
| `.tzx` | the same, if its blocks are for the ROM's loader (standard and turbo blocks) |

A tape starts as a 48K's; F6 starts it again as a 128K's (or back), F5 as the same.
At its end the tape begins anew.

| | |
|---|---|
| letters, digits, Enter, Space | themselves |
| Shift | CAPS SHIFT |
| Ctrl, Alt | SYMBOL SHIFT |
| arrows, Backspace, Caps Lock, Esc, Tab | cursor keys, DELETE, CAPS LOCK, BREAK, extended mode |
| `, . ; ' - = /` | themselves |
| gamepad | a Kempston joystick; Start is Enter, Select is Space |

The keyboard of the PC cores' `tools/remote` works too. Button S1 is the reset; S2, held for
a second and let go, leads back to the menu.

## Limits

- No tapes with a loader of their own (the pulses aren't played, only the ROM's routine is
  served), so no Speedlock and the like: take a snapshot of those.
- Nothing is saved: no `SAVE`, no disks (+3, TR-DOS).
- 128K only as the first model, not +2A/+3. The 48K has the 128K's sound chip too, but not
  its memory: what needs that on a tape wants F6.
- Files up to 4 MB.

## How it works

One clock of 28 MHz, eight for one of the CPU's. `rtl/zx_video.sv` is the ULA with
its contention, for which the CPU's clock stops as in the original; `rtl/home/frame_store.sv`
shows its 50 Hz at 60 Hz, without tearing, from three frames in the SDRAM. The memory is in the
SDRAM; the two screens are in block RAM as well.

The loader (`loader/loader.asm`, 2 KB that take the ROM's place) runs at the start and
again when the ROM's tape routine is called: the whole file is in the SDRAM, and it
reads that through ports of its own.

| | LUTs | block RAM | packed |
|---|---|---|---|
| | 35% | 33 of 46 | 249 KB |

## Building

    make bitstream      # Gowin IDE, see tools/gw_sh.sh; fetches the ROMs on first use
    make core
    make -j sim         # Verilator: a test program in all formats
    make play GAME=... MS=3000      # any program: its picture and sound, sim/out/game.*
    make loader         # after changes to loader.asm; needs sdcc's assembler

The simulation compares each byte that the CPU reads with what was written there or is in the
file, all of the memory and the registers once a snapshot runs, and the picture dot by dot.

The ROMs are fetched, not in the repository: they are Amstrad's, who allow their
distribution with emulators but keep the copyright.

GPL-3.0, see LICENSE.
