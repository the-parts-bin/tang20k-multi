# The graphical menu

A small computer in the FPGA that shows the systems and their images as
covers, at 640 × 480. It is the computer of our [m20-system](https://github.com/the-parts-bin/m20-system) without the FPU and the
span engine, with a 2D engine, a VGA picture and this repository's USB host and
HDMI output instead. It takes the place of `cores/ui`, the plain text menu.

It reads the card itself: `cores/*.t20`, the images in the folder that each core
names, and their covers. To start one it sends the names to the BL616 over the
serial port; `P` and `F` between the two say whose the card is
([menu.h](../../firmware/src/menu.h) has the frames).

| | Pad | Keyboard |
|---|---|---|
| choose | left, right (faster when held) | the same; Page Up, Page Down, Home, End |
| to a letter | X, Y: the one before, the next | the letter |
| system | up, down | the same |
| start | A, Start | Enter |
| read the card again | | F5 |

The board's buttons do, too: S1 is right, S2 starts.

## Covers

    tools/covers.py /run/media/$USER/M20            # from the pictures beside the images
    tools/covers.py --fetch /run/media/$USER/M20    # and libretro-thumbnails' for the rest

makes `menu/FOLDER.cov` on the card from the pictures beside the images
(`images/nes/NAME.cover.jpg` for `NAME.nes`), 144 × 192 each. Run it again after adding
some. The file may be in up to 32 pieces; without it, or without a picture, the
menu draws a plain card with the name.

| | |
|---|---|
| CPU | VexiiRiscv, RV32IM + Zba + cache instructions, 48 MHz, 8 KB + 16 KB of caches |
| SDRAM | 8 MB at 96 MHz, for the CPU, the picture and the 2D engine |
| Picture | 640 × 480 at 60 Hz, RGB565, each line from anywhere in SDRAM ([scan.sv](rtl/scan.sv)); 48 kHz sound |
| 2D engine | fills, copies, text and pictures with alpha, a pixel a clock at best ([blit.sv](rtl/blit.sv)): a full screen filled in 8 ms, copied in 15, blended in 18 |
| Size | 47% of the logic, 27 of 46 block RAMs, 4 of 24 DSPs |

[soc.sv](rtl/soc.sv) has the registers. All clocks come from the oscillator:
the menu starts before the BL616 has set the board's clock generator.

The boot ROM ([bootrom/](bootrom/)) finds where to sample the SDRAM's data, then
copies the program ([fw/](fw/)) from the flash (`launcher` in
[flash_map.toml](../../flash_map.toml)).

    make fw          # the program
    make bitstream
    make flash       # both into the FPGA's SPI flash, in place of the text menu
    make preview     # the menu on this PC with a made-up card: build/preview.ppm
    make test

`build/preview OUT.ppm KEYS CARD.img` presses keys ([preview.c](fw/host/preview.c) lists them).
The drawing goes through [sim/blit_model.h](sim/blit_model.h), which `make test`
holds the 2D engine to.

`rtl/VexiiRiscv.v` is generated: in the fork [m9b-VexiiRiscv](https://github.com/the-parts-bin/m9b-VexiiRiscv), branch
m20 at `3151703`, `./gen.sh nofpu`, then `tools/vexii_safe_ram.py rtl/VexiiRiscv.v`
(see there why). It is MIT-licensed (`rtl/VexiiRiscv.LICENSE`); the font is
DejaVu Sans (`fw/FONT-LICENSE`). The files from m20-system are Apache-2.0, the rest is GPL-3.0-or-later
([LICENSE](LICENSE); [LICENSES.md](../../LICENSES.md) says which).
