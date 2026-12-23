# Third-party components

## Fetched by scripts/fetch.sh

Not in this repository: `scripts/fetch.sh` downloads each from its own
source, at the commit or checksum pinned in `scripts/fetch.manifest`, into
`cache/`, and the build uses it from there. Our changes are patch series in
`scripts/patches/<name>/`, applied after the download; they carry the
component's licence.

| Component | Source | Licence | Used for |
|---|---|---|---|
| KFPC-XT (kitune-san) | [PCXT_MiSTer](https://github.com/MiSTer-devel/PCXT_MiSTer) `efce7775a2ed`, `rtl/KFPC-XT/HDL` | MIT | 8259, 8253, 8255, 8237; our changes: `scripts/patches/pcxt/` (3 patches) |
| jtopl (Jose Tejada) | [jotego/jtopl](https://github.com/jotego/jtopl) `7ac0c819ad27`, `hdl` | GPL-3.0 | the AdLib's OPL2 |
| GLaBIOS 0.4.2, 8088 5160 build | [640-KB/GLaBIOS](https://github.com/640-KB/GLaBIOS) release v0.4.2 | GPL-3.0 | the system BIOS |
| XTIDE Universal BIOS r638, XT build | <https://www.xtideuniversalbios.org/binaries/r638/ide_xt.bin> | GPL-2.0 | the disk BIOS |
| Bochs VGABIOS, the build MartyPC carries (it runs on an 8088) | [dbalsom/martypc](https://github.com/dbalsom/martypc) `05c0d088e84a`, `install/media/roms/VGA` | LGPL-2.1 | the VGA BIOS |
| FreeDOS kernel 2046 (8086, FAT16), FreeCOM, the kernel's boot sector | [FDOS/kernel](https://github.com/FDOS/kernel), [FDOS/freecom](https://github.com/FDOS/freecom) | GPL-2.0 | the test disk image (`tools/dosimg`) |
| CuteMouse 2.1b4, MEM 1.12 (FreeDOS 1.4 packages) | <https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files/repositories/1.4/base/> | GPL-2.0 | the mouse driver and MEM on the disk image (`tools/dosimg`) |
| Shareware games: Wolfenstein 3D 1.4, Commander Keen 4 1.4, Duke Nukem 2.0, Cosmo's Cosmic Adventure 1.2, Monster Bash 2.1, Jill of the Jungle 1.2, Scorched Earth 1.5 | <https://classicdosgames.com/> (the original archives) | their authors' shareware terms (free to copy unmodified) | the disk image's `GAMES` (`make -C tools/dosimg GAMES=1`): unpacked into the image, Wolfenstein 3D's 286 check removed there, on your machine |
| LTEMM r01, the Lo-tech 2 MB EMS board's driver, with its source | <https://www.lo-tech.co.uk/downloads/2MB-EMS-Board/LTEMM-r01.zip> | Alex Tsourikov's BSD-3-Clause driver as Lo-tech modified it, under Lo-tech's terms of use (the zip's README.TXT) | the EMS driver on the disk image: assembled on your machine, changed for 255 pages (`tools/dosimg/ltemm.py`) |
| JWasm 2.21 | [Baron-von-Riedesel/JWasm](https://github.com/Baron-von-Riedesel/JWasm) `77ccfcd8bd8d` | Sybase Open Watcom Public License 1.0 | assembling LTEMM |
| SingleStepTests 8088 (v2), hardware-generated CPU tests | [SingleStepTests/8088](https://github.com/SingleStepTests/8088) `aea84484abc7`; downloaded by `sim/cpu/singlestep.py`, not by fetch.sh | MIT | testing the CPU (`make -C sim cpu`) |

The ROMs go into the image the board's flash holds (`build/roms.bin`),
which is built on your machine and is not in this repository.


## Built by vcpkg for tools/remote

Not in this repository: vcpkg downloads and builds them, from the manifest
`tools/remote/vcpkg.json`, when the tool is built, and they are linked into
it statically. With x264 in it the tool's binary is under the GPL.

| Component | Licence | Used for |
|---|---|---|
| SDL3 | zlib | the window, keyboard and mouse, sound in and out |
| FFmpeg (libavcodec, libavformat, libswscale, libavutil), built with `gpl` | GPL-2.0-or-later as built | recording, screenshots, MJPEG decoding |
| x264 | GPL-2.0-or-later | the recordings' H.264 |
| zlib | zlib | PNG screenshots |

## Copied into this repository

| Files | From | Licence |
|---|---|---|
| `rtl/hdmi/` except `hdmi_out.sv` | Sameer Puri's HDMI encoder, [hdl-util/hdmi](https://github.com/hdl-util/hdmi), as the m20 core carries it (the TMDS encoder in pipeline stages, the serialisers Gowin's), with the packets' constants for this picture and the clock regeneration packet's rate changed | MIT or Apache-2.0 (`rtl/hdmi/LICENSE-*`) |
| `rtl/usb/` | nand2mario's [usb_hid_host](https://github.com/nand2mario/usb_hid_host) `678b013`, with the m9b/m20 core's changes (two ports, raw reports; listed at the top of `usb_hid_host.v`) | Apache-2.0 (`rtl/usb/LICENSE`) |
| `tools/gw_sh.sh` | the m20 core | this project's |

## From our own projects

`rtl/video/vga.sv`, `rtl/storage/ata_disk.sv` and `xtide.sv`,
`rtl/serial/`, `rtl/pc/pcm_sampler.sv`, `rtl/pc/sb_dsp.sv` (from its
`sb_pro.sv`), `rtl/chipset/xt_kbd.sv`,
`scripts/fetch.sh`, `scripts/mkoptrom.py`, `sim/cpu/singlestep.py` and
`tools/dosimg/` are from
[kr260-pc](https://github.com/the-parts-bin/kr260-pc) (GPL-3.0-or-later),
whose XT machine this one started from; the VGA with the changes its
header describes. The SDRAM, SD card, HDMI and USB arrangements follow the
[m20 core](https://github.com/the-parts-bin/m20-system)'s experience with
this board.
