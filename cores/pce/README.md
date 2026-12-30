# PC Engine

A PC Engine (TurboGrafx-16) for HuCards, written from scratch for tang20k-multi from the published
descriptions of its chips. Nothing in it comes from another PC Engine core.

## Using it

`make core`, copy `build/pce.t20` to the card's `cores/` and the games (`.pce`, not zipped, up to 2.5 MB) to
`images/pce/`. Files with a header of 512 bytes work, and so do American cards whose bits are the other
way round.

| | Keyboard | Gamepad |
|---|---|---|
| directions | arrows, W A S D | D-pad or stick |
| I | X, K | A, X |
| II | Z, J | B, Y |
| RUN | Enter | Start |
| SELECT | Backspace, space, right Shift | Select |

There is always a multitap, with two pads on it. Button S1 is a reset; S2, held for a second and let
go, leads back to the menu. The keyboard of the PC cores' `tools/remote` works too.

Many HuCards save into the 2 KB of RAM that a CD-ROM drive brings. Here each game has its own, in
`saves/pce/` on the card, written a second after the game has stopped writing (ten at the latest): wait
for that before switching off.

## What is where

| File | |
|---|---|
| [huc6280.sv](rtl/huc6280.sv) | the processor, a 65C02 with more instructions, mapping registers and two speeds |
| [huc6270.sv](rtl/huc6270.sv) | the video display controller: background, sprites, DMA, interrupts |
| [huc6260.sv](rtl/huc6260.sv) | the colour encoder: dot clocks, lines and frames, palette |
| [huc_psg.sv](rtl/huc_psg.sv) | the sound: six channels |
| [pce_mem.sv](rtl/pce_mem.sv) | the SDRAM: the HuCard and the video memory |
| [pce_video.sv](rtl/pce_video.sv) | the picture for HDMI, any line width in 640 pixels, without a frame buffer |
| [machine.sv](rtl/machine.sv) | the rest: RAM, timer, interrupts, pads, the HuCard's mapping, saves |

The machine runs at 21.477 MHz. The SDRAM, at twice that, gives the processor a byte and the video
controller 32 bits in every cycle of 7.16 MHz.

## Tests

`make cpu` runs [Klaus Dormann's functional test](https://github.com/Klaus2m5/6502_65C02_functional_tests) of the 6502 and single
instructions with random registers and memory against a model: results, every write and the number of
cycles.

`make play GAME=FILE` is the whole machine with a game. It checks each byte read from the HuCard and
the video memory, the SDRAM's rules, and that every tile of the background is there in time.

## Not there

CD-ROM games, the SuperGrafx, the Arcade Card, and cards with RAM of their own (Populous). The colour
encoder's black and white mode is ignored. The video memory's accesses don't happen at the dots where the
chip did them, and the processor waits for it less than on the real machine.

## Licence

GPL-3.0-or-later ([LICENSE](LICENSE)).
