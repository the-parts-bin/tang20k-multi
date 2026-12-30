# The text menu

The core that the FPGA starts with, from the board's SPI flash. It is a screen of characters, the USB
keyboard or gamepad, and the way to the SD card; the menu itself is in the BL616's firmware
([firmware/src/menu.c](../../firmware/src/menu.c), `menu_ui.c`), which reads the card through this core and
loads what is chosen. [cores/launcher](../launcher/) is the graphical one that can take its place.

The [README of the whole](../../README.md#using-it) says how the menu is used.

| File | |
|---|---|
| [top.sv](rtl/top.sv) | clocks, pins, buttons, the card's lines to the BL616 |
| [term.sv](rtl/term.sv) | the screen: characters with colours, 640 x 480 |
| [link.sv](rtl/link.sv) | the serial link to the BL616: a heartbeat and the USB reports out, characters in |

`font.hex` and `screen.hex` are made by [mkfont.py](scripts/mkfont.py).

## Building

    make bitstream   # Gowin IDE, see tools/gw_sh.sh
    make flash       # into the SPI flash, at 0 (openFPGALoader)
    make sim         # the screen and the link in Verilator

GPL-3.0-or-later ([LICENSE](LICENSE)); the font has [its own licence](rtl/FONT-LICENSE).
