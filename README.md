# tang20k-multi

Eighteen computers and consoles on one [Sipeed Tang Nano 20K](https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html).
The board starts with a menu; you pick a system and a game or disk image from the SD card, and the board's
own BL616 microcontroller loads that system into the FPGA. Holding a button leads back to the menu. There is no
other computer involved once it is set up.

- **Computers:** PC/XT, PC/AT (386), ZX Spectrum, ZX81, MSX, Commodore 64, VIC-20, Atari ST, Amiga
- **Consoles:** NES, SNES, Mega Drive, Master System, Game Gear, Game Boy (Color), Atari 2600, Videopac+, PC Engine

All of them have picture and sound over HDMI, USB keyboards, gamepads (but for the two PCs), and images straight from
the SD card.

> **This only works on early Tang Nano 20K boards.** It replaces the BL616's firmware, and newer boards
> only run Sipeed's own, encrypted firmware. Flashing this one there would damage it.
> [Check yours first](firmware/OVERVIEW.md#is-my-board-supported).

No games, disks or commercial system ROMs are included. Some cores come with free ROMs, the others need
yours; each core's README says which.

## What you need

- A Tang Nano 20K with the early firmware (see above).
- An HDMI monitor that takes 640 x 480 at 60 Hz. The two PCs also use 640 x 400 at 70 Hz, for text and most
  games, which some screens refuse.
- A microSD card with an exFAT partition.
- A USB keyboard or gamepad, and one or two USB sockets wired to the board, as its own USB-C port isn't the
  FPGA's: port 0 is D- on pin 41 and D+ on pin 42, port 1 D- on pin 54 and D+ on pin 56, plus 5 V and ground.
  Hubs don't work.
- To build: Linux, the [Gowin EDA](https://www.gowinsemi.com/en/support/home/) (the free Education edition;
  V1.9.11.03 is what we use) in `~/gowin/IDE` or `$GOWIN_HOME`, openFPGALoader, Python 3 and git; nasm for the
  PCs, Verilator 5 for the simulations.

## Setting it up

1. The BL616's firmware. Hold the BOOT button while plugging the board in, then:

       tools/setup_deps.sh             # its SDK and toolchain, 2.8 GB, into third_party/
       make -C firmware
       cores/sdbridge/build.sh         # the way to the SD card, for drive mode
       tools/flash.sh backup           # keep this: it is the way back
       tools/flash.sh new
       tools/flash.sh slot

   Plug the board in again, without the button. `tools/flash.sh stock dump/BACKUP.bin` restores Sipeed's
   firmware; the BOOT button always works, so the board can't be lost this way.

2. The menu, into the FPGA's flash:

       make -C cores/ui bitstream flash

   or the one with covers, which needs a riscv64-unknown-elf-gcc: `make -C cores/launcher fw bitstream flash`.

3. The cores you want, for instance the NES:

       make -C cores/nes bitstream core

   [Building](#building) lists the others, and those that want a ROM first.

4. The SD card, in the board or in a card reader:

   | Folder | Contents |
   |---|---|
   | `cores/` | the cores, `cores/*/build/*.t20` |
   | `images/pc/` | hard disk images for both PCs |
   | `images/nes/`, `snes/`, `md/`, `sms/`, `gg/`, `gb/`, `a2600/`, `videopac/`, `pce/` | cartridges |
   | `images/zx/`, `zx81/`, `msx/`, `c64/`, `vic20/`, `atarist/`, `amiga/` | disks, tapes, cartridges |
   | `saves/` | what games save; the board makes these files |

   Files have to be in one piece on the card, or the menu says "file in several pieces". This copies through
   the board and sees to it:

       .venv/bin/python tools/cardcopy.py copy cores cores/nes/build/nes.t20
       .venv/bin/python tools/cardcopy.py copy images/nes GAMES...

   `cardcopy.py mend` repairs a card, and `--help` tells the rest, also for a card reader.

## Using it

The menu comes up at power-on.

| | Keyboard | Gamepad | Board |
|---|---|---|---|
| choose | Up, Down; a letter jumps | D-pad or stick | S1 moves on |
| start | Enter | A, Start | S2 |
| back | Esc | | |
| read the card again | F5 | | |

In a core, **hold S2 for a second and let go** to come back to the menu.

Gamepads can be wired Xbox-type ones and most that are ordinary USB gamepads; the PCs take none. The keyboard of the
PC cores' [remote](cores/pcxt/README.md) viewer works in the menu and the cores, too. "The SD card itself" makes the whole card a
PC's disk instead of an image. SNES games can't save yet.

## The cores

What each takes of the chip's 20,736 LUTs and 46 block RAMs (Gowin's report, with USB, HDMI and card reader):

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
| [cores/pcxt/](cores/pcxt/) | a PC/XT (from [tang20k-pcxt](https://github.com/the-parts-bin/tang20k-pcxt)) | 80186, VGA | 19,385 (94%) | 30 (66%) |
| [cores/pcat/](cores/pcat/) | a PC/AT (from [tang20k-pcat](https://github.com/the-parts-bin/tang20k-pcat)) | 386, VGA, Sound Blaster | 19,052 (92%) | 36 (79%) |
| [cores/launcher/](cores/launcher/) | the graphical menu, for comparison |  | 9,727 (47%) | 27 (59%) |

## Building

`make -C cores/NAME bitstream core` makes `cores/NAME/build/NAME.t20`, for the card. The sources and free ROMs that a
core takes from elsewhere are fetched the first time. These want something else, too:

    make -C cores/sms bitstreams cores              # the Master System and the Game Gear
    make -C cores/pcxt flash-roms                   # the PCs' BIOSes, into the FPGA's flash, once
    make -C cores/pcat flash-roms
    make -C cores/atarist rom                       # EmuTOS, likewise
    make -C cores/amiga rom                         # AROS, likewise
    make -C cores/videopac roms BIOS=...            # before its bitstream: there is no free one
    make -C cores/vic20 roms KERNAL=... BASIC=... CHARS=...     # the same

Most cores have a simulation (`make -C cores/NAME sim`, or `play` for a game); `make -C rtl/tests` tests the
shared parts.

## What is where

| Directory | Contents |
|---|---|
| [firmware/](firmware/) | the BL616's firmware (from [tang20k-fw](https://github.com/the-parts-bin/tang20k-fw)): debugger, FPGA loader, SD card drive, the menu |
| [cores/](cores/) | the systems, the menus [ui](cores/ui/) and [launcher](cores/launcher/), and [sdbridge](cores/sdbridge/), the way to the SD card when the menu isn't there |
| [rtl/](rtl/) | what the cores share: `hdmi`, [usb8](rtl/usb8/) (USB host), `storage` (SD card), `launch` (launch parameters), `pc` (for the PCs), `console` (SDRAM, saves, sound, their simulation), `home` (for the home computers: keyboard, picture, sound chip), [z80](rtl/z80/), and `tests` |
| [tools/](tools/) | building, flashing, the card, covers; [vhdl2sv](tools/vhdl2sv/) ports VHDL to SystemVerilog, [netcheck](tools/netcheck/netcheck.py) compares what Gowin made of a module with its source |
| [docs/launch.md](docs/launch.md) | how a core is loaded, learns where its image is, and is left again |
| [flash_map.toml](flash_map.toml) | who has what in the FPGA's SPI flash (`tools/flashmap.py show`) |

Each core has its own README, Makefile and licence; paths in those are relative to the core, but `rtl/hdmi`,
`rtl/usb8`, `rtl/pc`, `rtl/launch` and `rtl/storage/sd_card.sv` are the shared ones.

Related projects of ours: [tang20k-fw](https://github.com/the-parts-bin/tang20k-fw),
[tang20k-pcxt](https://github.com/the-parts-bin/tang20k-pcxt), [tang20k-pcat](https://github.com/the-parts-bin/tang20k-pcat),
[m20-system](https://github.com/the-parts-bin/m20-system), [kr260-pc](https://github.com/the-parts-bin/kr260-pc).

## Licence

GPL-3.0-or-later ([LICENSE](LICENSE)); the firmware is Apache-2.0, and some parts have licences of their own.
[LICENSES.md](LICENSES.md) lists them. It also says why the bitstreams of the Amiga, Atari ST and Commodore 64
cores shouldn't be passed on, though you can build them for yourself.

## Credits

The projects whose code, ROMs or tests are in this repository, or are fetched when something is built. Many of them stand
on others' work in turn; the cores' READMEs and the files themselves name more of the authors. Thank you, all of you.

The machines:

| Project | What we have from it |
|---|---|
| [nand2mario/nestang](https://github.com/nand2mario/nestang) | the NES, which began as Ludvig Strigeus's fpganes |
| [nand2mario/snestang](https://github.com/nand2mario/snestang) | the SNES, from srg320's and gyurco's for MiSTer and MiST |
| [shawnchivers/genthang](https://github.com/shawnchivers/genthang) | the Mega Drive, from nand2mario's MDTang and MiSTer's, with Jorge Cwik's fx68k and Jose Tejada's jt12 and jt89 |
| [Schmiddty/SMSTangNano20k](https://github.com/Schmiddty/SMSTangNano20k) | the Master System and Game Gear, from nand2mario's SMSTang and MiSTer's |
| [LakoMoor/open-pocket-gbc](https://github.com/LakoMoor/open-pocket-gbc) | the Game Boy, from MiSTer's |
| [MiSTle-Dev/A2600Nano](https://github.com/MiSTle-Dev/A2600Nano) | the Atari 2600, Retromaster's A2601; the T65, also the CPU of the C64, the VIC-20 and their disk drives |
| [MiSTer-devel/Odyssey2_MiSTer](https://github.com/MiSTer-devel/Odyssey2_MiSTer) | the Videopac, by Jamie Blanks |
| [MiSTle-Dev/C64Nano](https://github.com/MiSTle-Dev/C64Nano) | the C64's VIC-II, CIA and SID, and the 6522 that the VIC-20 has, too |
| [MiSTle-Dev/MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano) | the Atari ST, by Till Harbaum from MiST's and MiSTer's, with fx68k and Jose Tejada's JT49 |
| [MiSTle-Dev/NanoMig](https://github.com/MiSTle-Dev/NanoMig) | the Amiga, by Till Harbaum from Minimig, with fx68k |
| [MiSTang-FPGA/mistang-core-zxspectrum](https://github.com/MiSTang-FPGA/mistang-core-zxspectrum) | MiSTer's T80, the Z80 of the Spectrum, ZX81 and MSX, and the Spectrum's ROMs |
| [MiSTer-devel/ZX81_MiSTer](https://github.com/MiSTer-devel/ZX81_MiSTer) | the ZX81's and ZX80's ROMs |
| [MiSTer-devel/PCXT_MiSTer](https://github.com/MiSTer-devel/PCXT_MiSTer) | the PC/XT's support chips, kitune-san's KFPC-XT |
| [jotego/jtopl](https://github.com/jotego/jtopl) | the PCs' AdLib, by Jose Tejada |

What the cores share, the menus and the firmware:

| Project | What we have from it |
|---|---|
| [hdl-util/hdmi](https://github.com/hdl-util/hdmi) | HDMI with sound, by Sameer Puri |
| [nand2mario/usb_hid_host](https://github.com/nand2mario/usb_hid_host) | the text menu's PLL for USB |
| [SpinalHDL/VexiiRiscv](https://github.com/SpinalHDL/VexiiRiscv) | the graphical menu's CPU |
| [DejaVu fonts](https://github.com/dejavu-fonts/dejavu-fonts) | the graphical menu's font; the text menu's is Dmitry Bolkhovityanov's u_vga16 |
| [bouffalolab/bouffalo_sdk](https://github.com/bouffalolab/bouffalo_sdk), [CherryUSB](https://github.com/cherry-embedded/CherryUSB) | what the firmware is built on |
| [trabucayre/openFPGALoader](https://github.com/trabucayre/openFPGALoader) | the way to load a Gowin FPGA, which the firmware follows |
| [pepijndevos/bl616_dirtyjtag](https://github.com/pepijndevos/bl616_dirtyjtag) | the BL616's pins on this board |

Free ROMs:

| Project | What we have from it |
|---|---|
| [MEGA65/open-roms](https://github.com/MEGA65/open-roms) | the C64's KERNAL, BASIC and characters |
| [cbios/cbios](https://github.com/cbios/cbios) | the MSX's BIOS |
| [EmuTOS](https://github.com/emutos/emutos) | the Atari ST's system |
| [FrodeSolheim/fs-uae](https://github.com/FrodeSolheim/fs-uae) | the Amiga's Kickstart replacement, by the AROS Development Team |
| [640-KB/GLaBIOS](https://github.com/640-KB/GLaBIOS), [XTIDE Universal BIOS](https://www.xtideuniversalbios.org) | the PC/XT's BIOSes |
| [bochs-emu/Bochs](https://github.com/bochs-emu/Bochs) | the PC/AT's BIOS |
| [dbalsom/martypc](https://github.com/dbalsom/martypc) | the PCs' VGA BIOS, Bochs' as MartyPC carries it |

Tests and tools:

| Project | What we have from it |
|---|---|
| [SingleStepTests/8088](https://github.com/SingleStepTests/8088), [SingleStepTests/80386](https://github.com/SingleStepTests/80386) | the tests of the PCs' CPUs |
| [Klaus2m5/6502_65C02_functional_tests](https://github.com/Klaus2m5/6502_65C02_functional_tests) | a test of the PC Engine's CPU |
| [FDOS/kernel](https://github.com/FDOS/kernel), [FDOS/freecom](https://github.com/FDOS/freecom) and other parts of FreeDOS | the PC/XT's test disk |
| [Baron-von-Riedesel/JWasm](https://github.com/Baron-von-Riedesel/JWasm), [Lo-tech](https://www.lo-tech.co.uk)'s LTEMM | that disk's EMS driver and its assembler |
| [libretro-thumbnails](https://github.com/libretro-thumbnails) | the covers that `tools/covers.py --fetch` gets |
