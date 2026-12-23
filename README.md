# tang20k-multi

Several systems on one Sipeed Tang Nano 20K: a menu picks a core and a disk or
cartridge image from the SD card, and the board's BL616 loads the core into the
FPGA. **Work in progress**: the cores run on their own, and the BL616's loader for
whole cores works, from the PC or by name from the SD card; the menu isn't written yet.

| Directory | Contents |
|---|---|
| [firmware/](firmware/) | the BL616's firmware (from tang20k-fw): debugger, FPGA loader, SD card drive |
| [rtl/](rtl/) | RTL the cores share: `hdmi`, `usb` (host), `storage` (SD card), `launch` (launch parameters), `pc` (for the PCs), and `tests` |
| [cores/ui/](cores/ui/) | the menu's core; for now the SD card bridge |
| [cores/pcxt/](cores/pcxt/) | an 80186 PC/XT (from tang20k-pcxt) |
| [cores/pcat/](cores/pcat/) | a 386 PC/AT (from tang20k-pcat) |
| [tools/](tools/) | building, flashing, bitstream tools, host tools for the firmware |
| [docs/](docs/) | [launch.md](docs/launch.md): how a core is loaded, learns where its image is, and is left again |
| [flash_map.toml](flash_map.toml) | who has what in the FPGA's SPI flash (`tools/flashmap.py show`) |

## Building

    tools/setup_deps.sh             # the BL616 SDK and toolchain, into third_party/
    make -C firmware
    cores/ui/build.sh               # needs the Gowin IDE, see tools/gw_sh.sh
    make -C cores/pcxt bitstream    # fetches its sources on first use
    make -C cores/pcat bitstream
    make -C rtl/tests               # tests of the shared RTL (Verilator)

Each core keeps its own README, Makefile, simulation and licence; paths in
those are relative to the core, but `rtl/hdmi`, `rtl/usb`, `rtl/pc`,
`rtl/launch` and `rtl/storage/sd_card.sv` are the shared ones.

## Licences

The firmware is Apache-2.0 ([firmware/LICENSE](firmware/LICENSE)), the PC cores
and the RTL taken from them GPL-3.0 (their LICENSE files), `rtl/hdmi` and
`rtl/usb` as their own LICENSE files say.
