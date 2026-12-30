# Licences

tang20k-multi is GPL-3.0-or-later ([LICENSE](LICENSE)), except where this page or a file itself says
something else. Copyright (C) 2026 ThePartsBin and the authors named below, in the cores' READMEs and
in the files.

## Not GPL

| What | Licence |
|---|---|
| [firmware/](firmware/), [cores/sdbridge/](cores/sdbridge/), and in [tools/](tools/) `60-tang20k.rules`, `bflb.py`, `flash.sh`, `fs2slot.py`, `gw_sh.sh`, `setup_deps.sh`, `tang20k_clk.py`, `tang20k_ops.py`: from our [tang20k-fw](https://github.com/the-parts-bin/tang20k-fw) | Apache-2.0 ([firmware/LICENSE](firmware/LICENSE)) |
| in [cores/launcher/](cores/launcher/) `bootrom/`, `rtl/psram_bridge.v`, `sdram_ctrl.v`, `spi.v`, `uart.v`: from our [m20-system](https://github.com/the-parts-bin/m20-system) | Apache-2.0 (the same text) |
| `cores/launcher/rtl/VexiiRiscv.v`, generated from [VexiiRiscv](https://github.com/SpinalHDL/VexiiRiscv) | MIT ([VexiiRiscv.LICENSE](cores/launcher/rtl/VexiiRiscv.LICENSE)) |
| [rtl/hdmi/](rtl/hdmi/) but for `hdmi_out.sv`: Sameer Puri's [hdl-util/hdmi](https://github.com/hdl-util/hdmi), changed | MIT or Apache-2.0 (its LICENSE files) |
| [rtl/z80/](rtl/z80/), and the T80 in `cores/gb/rtl/port/`: Daniel Wallner, MikeJ, Sorgelig and others | BSD-like, in the files |
| T65 and `audio_argh2600.sv` in `cores/a2600/rtl/port/` | BSD-like, in the files |
| `cores/ui/rtl/gowin/pll_usb48.v`, from nand2mario's [usb_hid_host](https://github.com/nand2mario/usb_hid_host) | Apache-2.0 |
| the fonts: `cores/ui/rtl/font.hex`, `cores/launcher/fw/font_data.c` | [cores/ui/rtl/FONT-LICENSE](cores/ui/rtl/FONT-LICENSE), [cores/launcher/fw/FONT-LICENSE](cores/launcher/fw/FONT-LICENSE) |

All of these may be used in a GPL-3.0 work, so the cores as a whole are GPL-3.0.

## Copied in, GPL-3.0

What `cores/a2600/rtl/port/`, `cores/c64/rtl/port/` and `cores/gb/rtl/port/` have besides the above is from
[A2600Nano](https://github.com/MiSTle-Dev/A2600Nano), [C64Nano](https://github.com/MiSTle-Dev/C64Nano) and
[open-pocket-gbc](https://github.com/LakoMoor/open-pocket-gbc), GPL-3.0 projects all three. Each core's README
names the authors and what we changed.

## Fetched, not in this repository

Many cores download sources or free ROMs when they are first built, each at a pinned commit or checksum:
`scripts/fetch.manifest` in the core's directory lists them. They keep their own licences, and our changes to them
(`scripts/patches/`) are under the licence of the file that they change.

For three cores that is on purpose, because the terms of what they fetch leave a question open:

| Core | What | The question |
|---|---|---|
| [amiga](cores/amiga/) | [NanoMig](https://github.com/MiSTle-Dev/NanoMig) | The repository states no licence. Minimig's main files are GPL-3.0-or-later and fx68k is GPL-3.0; `nanomig.v` and about thirty of Minimig's smaller files say nothing. Minimig itself was published under the GPL ([minimig-mist](https://github.com/rkrajnc/minimig-mist) is GPL-3.0). |
| [atarist](cores/atarist/) | [MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano) | The same: most of the larger files are GPL-3.0-or-later (`gstmcu.v` GPL-2.0-or-later), fx68k GPL-3.0; `atarist.v`, `acia.v`, `lmc1992.v`, most of the GSTMCU's parts and a few more say nothing. |
| [c64](cores/c64/) | the SID's DAC and filter, by Dag Lem and Alexey Melnikov, from C64Nano | They are under the CERN-OHL-S v2, which [isn't compatible with the GPL](https://lists.opensource.org/pipermail/license-review_lists.opensource.org/2020-November/004961.html) of the rest. |

You can build these cores for yourself. **Don't pass on their bitstreams (`.t20`, `.fs`)** unless you have settled that
with the authors: a bitstream has everything in it.

## Bitstreams of the other cores

Passing one on means passing on a GPL work: its source has to be available, the fetched parts and patches included.
Some have ROMs in them. By default those are free ones; if you built a core with the original machine's ROMs
(`make roms ...`), that bitstream isn't yours to give away. The Spectrum's and the ZX81's are Amstrad's, who allow their
distribution with emulators; the VIC-20 and the Videopac have no free ones, so their bitstreams always contain
somebody's.
