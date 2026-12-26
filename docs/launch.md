# Launch parameters

A core's disk image is a file on the SD card, in one piece. The core needs
the file's first block and its size. The loader writes both into the bitstream
as it loads it, so nothing has to be sent to the running core.

## In the core

[rtl/launch/launch_rom.sv](../rtl/launch/launch_rom.sv) holds 64 bits in four
LUTs (ROM16), without block RAM:

| Bits | Meaning |
|---|---|
| 31-0 | the image's first block on the card |
| 59-32 | its size in 512-byte sectors, rounded up |
| 63 | valid; when 0, the disk is the whole card |

`sd_card.sv` reads them once after reset, adds the first block to every
request, reports the image's size as the disk's, and fails requests past its
end without touching the card. An unpatched bitstream therefore behaves as
before.

A core's `.cst` must place the four LUTs, whose path depends on the core:

    INS_LOC "sys/card/launch/r0" R20C20[0][A];
    INS_LOC "sys/card/launch/r1" R20C20[0][B];
    INS_LOC "sys/card/launch/r2" R20C20[1][A];
    INS_LOC "sys/card/launch/r3" R20C20[1][B];

The bitstream must not be compressed by Gowin (`-bit_compress`).

## Saves

A core can have 32 bits more, in two LUTs (`launch_save_rom`, at `R20C20[2][A]`
and `[2][B]`): the first block of a second file, for what a game saves; 0 means that
there is none. `sd_card.sv` leads requests with bit 31 of the block number set
to it.

`mkcore.py --save SIZE` says that the core wants one. When a core is started
with an image by name, the BL616 looks for `saves/FOLDER/NAME.sav`, FOLDER being
the images', and makes it, SIZE bytes of zeros in one piece, if it isn't there.
`--save-if BYTE:MASK` limits that to images with one of those bits set in their first block
(for the NES `6:2`, the header's battery).

That is all the BL616 ever writes to the filesystem (`xf_create` in
[firmware/src/exfat.c](../firmware/src/exfat.c)): a new file, and directories for
it. It writes nothing to a filesystem that is marked as not unmounted, and the
directory's entry last. `firmware/tests/host/exfat_new.py` checks the results with
Linux and fsck.exfat, also with the power going off after each write.

## The way back

Button S2 is on the FPGA, so the core passes it on: `attn_n`, pin 86, goes to
the BL616's GPIO0, and is low while S2 is held, else not driven (`1'bz`, pull-up
in the `.cst`). When S2 is let go of after a second or more, the BL616 has the
FPGA configure itself from its SPI flash, where the menu is. (Not while it is
held: S2 is on one of the pins that tell the FPGA where to load from.) The BL616
only watches the pin after it has launched a core whose file says that it does
this (`mkcore.py --attn`), and until the SD bridge is loaded or a debugger drives
the JTAG pins.

## The core's file

`make core` (tools/mkcore.py) packs a bitstream as `.t20`: a 1 KB header with
the patch table, checksums and name (1.5 KB for a core with saves; `core_hdr_t` in
[firmware/src/core_image.h](../firmware/src/core_image.h)), then the bitstream
in LZMA with a 4 KB window. The BL616 holds the whole file in RAM, at most 400 KB,
unpacks it once to check it before it touches the FPGA, and again into the FPGA
with the parameters patched in. `mkcore.py --images` names the folder that
the menu lists for the core; `--clock HZ` and `--clock0 HZ` have the BL616 set outputs 1 and 0 of the board's
clock generator (FPGA pins 11 and 10) before it loads the core, else that is as it was at power-up; with `--need-image` it doesn't offer the whole card.

    tools/tang20k_ops.py launch CORE.t20 --image BASE,SECTORS
    tools/tang20k_ops.py launch-file cores/pcxt.t20 --image images/dos.img
    tools/tang20k_ops.py launch-sd LBA,BYTES --image BASE,SECTORS

The last two have the BL616 read the core's file from the card as well: by name
from the first exFAT partition ([firmware/src/exfat.c](../firmware/src/exfat.c),
which only writes for saves), or from where it is told. `launch-file` takes the image by name too;
it must be in one piece, because all the core gets is where it starts and how
long it is. While a core
is being sent, the debugger port (JTAG) waits: its reply buffer is in use.

`firmware/tests/host/test.py CORE.fs...` runs the firmware's unpacking and
patching on a PC and compares the results with Gowin's file as
`launchpatch.py` patches it. `firmware/tests/host/exfat.py` tests the exFAT reader against
a filesystem that Linux wrote and against damaged ones.

## In the bitstream

Each bit is one bit of the bitstream, stored inverted, in configuration rows
486-489 of 1342. Changing it changes two more things: its row's CRC
(CRC-16/ARC, low byte first), and the 16-bit sum of all rows' data, near the
end of the file and also sent by the JTAG loader. A CRC is linear, so each
parameter bit always flips the same CRC bits, and a loader needs only a small
table (`tools/launchpatch.py table`).

    tools/launchpatch.py check CORE.fs
    tools/launchpatch.py set CORE.fs OUT.fs BASE SECTORS

`check` relies on markers in the unpatched LUTs: it fails if they aren't at the
expected place or the router has reordered their inputs.
