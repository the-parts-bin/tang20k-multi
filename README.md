# tang20k-multi

Several systems on one Sipeed Tang Nano 20K: a menu picks a core and a disk or
cartridge image from the SD card, and the board's BL616 loads the core into the
FPGA. So far there are a PC/XT, a PC/AT, an NES, a SNES, a Mega Drive, a
Master System, a Game Gear, a Game Boy (Color), an Atari 2600, a Videopac+, a PC Engine, a ZX Spectrum, a ZX81, an MSX,
a Commodore 64, a VIC-20, an Atari ST and an Amiga.

## Using it

The card needs an exFAT partition with the cores in `cores/` and each system's
images in a folder of `images/` (both PCs': `images/pc/`, the consoles': `images/nes/`,
`snes/`, `md/`, `sms/`, `gg/`, `gb/`, `a2600/`, `videopac/`, `pce/`; `zx/`, `zx81/`, `msx/`, `c64/`, `vic20/`, `atarist/`,
`amiga/`). An image has to be in
one piece on the card. A plain copy may land in the gaps that deleted files left, and then the menu says "file in
several pieces". `tools/cardcopy.py copy images/md GAMES...` copies through the board and avoids that, `cardcopy.py mend`
repairs the card (`--help` tells the rest, also for a card reader). "The SD
card itself" makes the whole card a PC's disk instead. What games save goes to
`saves/` (SNES games can't yet).

The menu comes up at power-on. It takes a USB keyboard (Up, Down, Enter, Esc, F5
to read the card again, a letter to jump), the keyboard of the PC cores'
`tools/remote`, a USB gamepad (Xbox-type wired ones and
most others; the PCs take none), or the board's
buttons: S1 moves on, S2 chooses. In a core, hold S2 for a second and let go to
come back to the menu.

The board must have the BL616 firmware from here, which only runs on early boards
([firmware/README.md](firmware/README.md)).

| Directory | Contents |
|---|---|
| [firmware/](firmware/) | the BL616's firmware (from tang20k-fw): debugger, FPGA loader, SD card drive |
| [rtl/](rtl/) | RTL the cores share: `hdmi`, `usb8` (USB host for keyboards, mice and gamepads on both ports), `storage` (SD card), `launch` (launch parameters), `pc` (for the PCs), `console` (for the newer consoles: SDRAM, saves, sound, their simulation), `home` (for the home computers: keyboard, picture, sound chip), `z80`, and `tests` |
| [cores/sdbridge/](cores/sdbridge/) | the SD card bridge that the BL616 loads when the menu isn't there |
| [cores/ui/](cores/ui/) | the menu's core: a text screen, USB keys and the SD card bridge; the menu itself is `firmware/src/menu*.c` |
| [cores/launcher/](cores/launcher/) | the graphical menu with covers; takes the place of `ui` in the flash |
| [tools/](tools/) | building, flashing, bitstream tools, host tools for the firmware; [vhdl2sv](tools/vhdl2sv/) ports VHDL to SystemVerilog, [netcheck](tools/netcheck/netcheck.py) compares what Gowin made of a module with its source |
| [docs/](docs/) | [launch.md](docs/launch.md): how a core is loaded, learns where its image is, and is left again |
| [flash_map.toml](flash_map.toml) | who has what in the FPGA's SPI flash (`tools/flashmap.py show`) |

The cores, and what each takes of the chip's 20,736 LUTs and 46 block RAMs (Gowin's report, with USB, HDMI and card reader):

| Core | System | Variants | LUTs | Block RAMs |
|---|---|---|---:|---:|
| [cores/nes/](cores/nes/) | an NES (NESTang's, with our card reader, HDMI and USB) |  | 11,748 (57%) | 11 (24%) |
| [cores/snes/](cores/snes/) | a SNES (SNESTang's, likewise) |  | 17,580 (85%) | 46 (100%) |
| [cores/md/](cores/md/) | a Mega Drive (Gen Thang's) | American or Japanese, by the game's header; no PAL | 15,348 (75%) | 40 (87%) |
| [cores/sms/](cores/sms/) | a Master System (SMSTang's) |  | 11,851 (58%) | 26 (57%) |
| [cores/gg/](cores/gg/) | a Game Gear, from the Master System's source |  | 8,200 (40%) | 30 (66%) |
| [cores/gb/](cores/gb/) | a Game Boy (Open Pocket GBC's) | Game Boy, Game Boy Color | 10,888 (53%) | 39 (85%) |
| [cores/a2600/](cores/a2600/) | an Atari 2600 (A2600Nano's, ported from VHDL) |  | 7,855 (38%) | 30 (66%) |
| [cores/videopac/](cores/videopac/) | a Philips Videopac+ G7400 (MiSTer's) | PAL | 8,286 (40%) | 24 (53%) |
| [cores/pce/](cores/pce/) | a PC Engine, for HuCards (our own) | Japanese and American cards | 8,364 (40%) | 17 (37%) |
| [cores/zx/](cores/zx/) | a ZX Spectrum | 48K, 128K | 7,132 (35%) | 33 (72%) |
| [cores/zx81/](cores/zx81/) | a ZX81 | ZX81 with 16 KB, ZX80 | 6,315 (31%) | 35 (77%) |
| [cores/msx/](cores/msx/) | an MSX, for cartridges | MSX1 with 64 KB | 7,895 (39%) | 35 (77%) |
| [cores/c64/](cores/c64/) | a Commodore 64 with a 1541, tapes and cartridges | PAL | 13,199 (64%) | 32 (70%) |
| [cores/vic20/](cores/vic20/) | a VIC-20, likewise | PAL; unexpanded, 3 KB more or fully expanded | 9,382 (46%) | 33 (72%) |
| [cores/atarist/](cores/atarist/) | an Atari ST with floppies and hard disks | ST or STE, by its TOS | 17,735 (86%) | 17 (37%) |
| [cores/amiga/](cores/amiga/) | an Amiga with floppies and hard disks | 500 or, with a newer Kickstart, nearly a 600 | 16,452 (80%) | 26 (57%) |
| [cores/pcxt/](cores/pcxt/) | a PC/XT (from tang20k-pcxt) | 80186, VGA | 19,385 (94%) | 30 (66%) |
| [cores/pcat/](cores/pcat/) | a PC/AT (from tang20k-pcat) | 386, VGA, Sound Blaster | 19,052 (92%) | 36 (79%) |
| [cores/launcher/](cores/launcher/) | the graphical menu, for comparison |  | 9,727 (47%) | 27 (59%) |

## Building

    tools/setup_deps.sh             # the BL616 SDK and toolchain, into third_party/
    make -C firmware
    cores/sdbridge/build.sh         # needs the Gowin IDE, see tools/gw_sh.sh
    make -C cores/pcxt bitstream    # fetches its sources on first use
    make -C cores/pcat bitstream
    make -C cores/nes bitstream
    make -C cores/snes bitstream
    make -C cores/md bitstream
    make -C cores/sms bitstreams    # both
    make -C cores/gb bitstream
    make -C cores/a2600 bitstream
    make -C cores/videopac roms BIOS=...    # its BIOS, first
    make -C cores/videopac bitstream
    make -C cores/pce bitstream
    make -C cores/zx bitstream
    make -C cores/zx81 bitstream
    make -C cores/msx bitstream
    make -C cores/c64 bitstream
    make -C cores/vic20 roms KERNAL=... BASIC=... CHARS=...     # its ROMs, first: there are no free ones
    make -C cores/vic20 bitstream
    make -C cores/atarist rom bitstream     # rom: its system, into the SPI flash
    make -C cores/amiga rom bitstream       # the same
    make -C cores/ui bitstream flash   # the menu, into the FPGA's SPI flash
    make -C cores/pcxt core         # build/pcxt.t20, for the card; the others likewise
    make -C rtl/tests               # tests of the shared RTL (Verilator)

Each core keeps its own README, Makefile, simulation and licence; paths in
those are relative to the core, but `rtl/hdmi`, `rtl/usb8`, `rtl/pc`,
`rtl/launch` and `rtl/storage/sd_card.sv` are the shared ones.

## Licences

The firmware is Apache-2.0 ([firmware/LICENSE](firmware/LICENSE)), the PC cores
and the RTL taken from them GPL-3.0 (their LICENSE files), `rtl/hdmi`
as its own LICENSE files say. The menu's core has parts of the XT's
and is GPL-3.0 too; its font has [its own licence](cores/ui/rtl/FONT-LICENSE).
The consoles' and home computers' cores are GPL-3.0, as what they come from is.
