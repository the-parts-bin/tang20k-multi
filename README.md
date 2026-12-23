# tang20k-multi

Several systems on one Sipeed Tang Nano 20K: a menu picks a core and a disk or
cartridge image from the SD card, and the board's BL616 loads the core into the
FPGA. So far there are three cores: a PC/XT, a PC/AT and an NES.

## Using it

The card needs an exFAT partition with the cores in `cores/` and each system's
images in a folder of `images/` (both PCs': `images/pc/`, the NES's: `images/nes/`). An image has to be in
one piece on the card, which it is when copied to one with enough room. "The SD
card itself" makes the whole card a PC's disk instead.

The menu comes up at power-on. It takes a USB keyboard (Up, Down, Enter, Esc, F5
to read the card again, a letter to jump), the keyboard of the PC cores'
`tools/remote`, a common low-speed USB gamepad (not tried yet), or the board's
buttons: S1 moves on, S2 chooses. In a core, hold S2 for a second and let go to
come back to the menu.

The board must have the BL616 firmware from here, which only runs on early boards
([firmware/README.md](firmware/README.md)).

| Directory | Contents |
|---|---|
| [firmware/](firmware/) | the BL616's firmware (from tang20k-fw): debugger, FPGA loader, SD card drive |
| [rtl/](rtl/) | RTL the cores share: `hdmi`, `usb` (host), `storage` (SD card), `launch` (launch parameters), `pc` (for the PCs), and `tests` |
| [cores/sdbridge/](cores/sdbridge/) | the SD card bridge that the BL616 loads when the menu isn't there |
| [cores/ui/](cores/ui/) | the menu's core: a text screen, USB keys and the SD card bridge; the menu itself is `firmware/src/menu*.c` |
| [cores/pcxt/](cores/pcxt/) | an 80186 PC/XT (from tang20k-pcxt) |
| [cores/pcat/](cores/pcat/) | a 386 PC/AT (from tang20k-pcat) |
| [cores/nes/](cores/nes/) | an NES (NESTang's, with our card reader, HDMI and USB) |
| [tools/](tools/) | building, flashing, bitstream tools, host tools for the firmware |
| [docs/](docs/) | [launch.md](docs/launch.md): how a core is loaded, learns where its image is, and is left again |
| [flash_map.toml](flash_map.toml) | who has what in the FPGA's SPI flash (`tools/flashmap.py show`) |

## Building

    tools/setup_deps.sh             # the BL616 SDK and toolchain, into third_party/
    make -C firmware
    cores/sdbridge/build.sh         # needs the Gowin IDE, see tools/gw_sh.sh
    make -C cores/pcxt bitstream    # fetches its sources on first use
    make -C cores/pcat bitstream
    make -C cores/nes bitstream
    make -C cores/ui bitstream flash   # the menu, into the FPGA's SPI flash
    make -C cores/pcxt core         # build/pcxt.t20, for the card; pcat, nes likewise
    make -C rtl/tests               # tests of the shared RTL (Verilator)

Each core keeps its own README, Makefile, simulation and licence; paths in
those are relative to the core, but `rtl/hdmi`, `rtl/usb`, `rtl/pc`,
`rtl/launch` and `rtl/storage/sd_card.sv` are the shared ones.

## Licences

The firmware is Apache-2.0 ([firmware/LICENSE](firmware/LICENSE)), the PC cores
and the RTL taken from them GPL-3.0 (their LICENSE files), `rtl/hdmi` and
`rtl/usb` as their own LICENSE files say. The menu's core has parts of the XT's
and is GPL-3.0 too; its font has [its own licence](cores/ui/rtl/FONT-LICENSE).
The NES core is GPL-3.0, as NESTang is.
