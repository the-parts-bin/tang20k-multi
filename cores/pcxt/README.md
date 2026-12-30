# tang20k-pcxt

An IBM PC/XT-class machine with a VGA in the FPGA of a Sipeed Tang Nano 20K
(Gowin GW2AR-18), for running classic DOS software: an 80186-class CPU with
three speeds (25 MHz, a Turbo XT's 8 MHz, an XT's 4.77 MHz), 640K and
upper memory, 4 MB of EMS memory, VGA straight to an HDMI monitor, an SD
card as the hard disk, a USB keyboard and mouse, Sound Blaster (with its
AdLib part) and PC speaker sound over HDMI.

It is roughly the XT of [kr260-pc](https://github.com/the-parts-bin/kr260-pc)
moved to a small board that has no Linux next to the FPGA: what Linux did there
(disks, keyboard, picture) is logic here. The CPU is new, written for
correct results rather than an 8088's timing; the chipset is the simpler
one of kr260-pc's XT, the display a VGA. It is for running software, not
for the demos that count an XT's bus cycles (kr260-pc's cycle-exact XT is
for those).

**Status: runs on the board.** It boots FreeDOS from the SD card to the
prompt on an HDMI monitor, or MS-DOS 6.22, and plays games with keyboard,
mouse and sound. In simulation the system also loads its ROMs from the
flash model, runs the POST, and reads and writes files at full speed and at
an XT's, with the SDRAM's protocol and the HDMI signal checked throughout.

## The machine

| | |
|---|---|
| CPU | 80186-class, real mode, 25.2 MHz; full speed, about a Turbo XT's (8 MHz) or an XT's (Ctrl+Alt+plus / minus) |
| Memory | 640K, 88K of upper memory at CA000-DFFFF (`UMB.SYS` gives it to DOS); 4 MB of EMS memory (LIM 4.0 with its driver, which gives 4080K of it) in a page frame at E0000, as on a Lo-tech 2 MB EMS board but for twice the pages (page registers at 260h) |
| Video | VGA (256K): text, CGA, EGA and VGA modes including mode 13h and Mode X; register-level, from kr260-pc |
| Disk | the SD card, as an ATA disk on an XT-IDE (XT-CF) adapter at 300h; XTIDE Universal BIOS |
| Sound | PC speaker; Sound Blaster 2.0 at 220h (DSP 2.01: 8-bit mono DMA playback, IRQ 7, DMA 1; its OPL2 at 228h and, as the AdLib, 388h) |
| Input | USB keyboard (as the 83-key XT keyboard) and USB mouse (as a Microsoft serial mouse on COM1) |
| Ports | COM1 (8250 at 3F8h, IRQ 4): the mouse; 2E0h: a link to the computer at the board's USB serial port (up to 3 Mbaud), for files; E9h: debug bytes out of that link |
| BIOS | GLaBIOS, the Bochs VGABIOS |

Not there: floppy drives (and with them booter games: files reach the
disk through the serial link instead, see [Files](#files-onto-the-card-while-the-pc-runs)),
a second serial port, a parallel port, a joystick.

### What differs from a real one

- **The picture is the VGA's own**, a dot a pixel clock, at 25.2 MHz for
  every mode. A VGA makes its 720-dot text modes with a second, 28.3 MHz
  clock; here those come out 640 dots wide (characters of 8 dots instead
  of 9) at the same 31.5 kHz and 70 Hz. So the monitor gets 640 × 400 at
  70 Hz for text and the 200- and 350-line modes, 640 × 480 at 60 Hz for
  the 480-line ones, over HDMI. Monitors generally show both; a TV may
  refuse 70 Hz.
- **The CPU** has the 80186's instructions (PUSHA, POPA, ENTER, LEAVE,
  BOUND, PUSH and IMUL with immediates, shifts by an immediate, INS, OUTS),
  and otherwise behaves as an 8088, undocumented corners included (it
  passes SingleStepTests' 8088 suite but for the 8088's bug that negates
  IDIV's result after a REP prefix). Shift counts are masked to five bits,
  as on a 186. No coprocessor, no invalid-opcode trap.
- **Speed.** At full speed (the start) the CPU runs as fast as it can: on
  the BIOS's start six times an XT. Ctrl+Alt+minus steps down to about a
  Turbo XT's speed (an 8088 at 8 MHz), then to an XT's (4.77 MHz), for the
  programs that count on that; Ctrl+Alt+plus steps back up. Held to one of
  those, the CPU estimates what each instruction (and each iteration of a
  string instruction) takes an 8088 and waits for that much of that 8088's
  clock. The estimate is rough (multiplications, divisions and code that
  an 8088's prefetching speeds up are the least exact): within a few
  percent on the BIOS's start, not cycle by cycle. The timer is an XT's at
  every speed (1.193182 MHz).
- **The Sound Blaster** is a 2.0's DSP (the first card's, with auto-init
  and high-speed transfers) at register level: no ADPCM sound (those
  transfers run, silently), recording gives silence, no MIDI port, no
  game port. `BLASTER=A220 I7 D1 T3`, which the disk's AUTOEXEC.BAT sets.
- **EMS** needs its driver, `DEVICE=LTEMM.EXE`, on the disk `make disk`
  builds and loaded by its CONFIG.SYS: Lo-tech's, assembled from its source
  with the page limit raised from 128 to 255 (`tools/dosimg/ltemm.py`). The
  256th page is out of its reach, since it counts pages in bytes. Lo-tech's
  own LTEMM.EXE works too, with 2 MB. The buzz as it loads is the driver's:
  it clicks the speaker as it tests the pages (`/n` skips the test).
  Without the driver E0000-EFFFF is plain RAM.

## How it is built

One clock, 25.2 MHz, for everything but the HDMI serialisers and the USB
host.

- `rtl/pcxt.sv`: the machine. The CPU, an 8 KiB cache in front of the
  SDRAM for it, the throttle, the KFPC-XT chipset (the 8237's channel 1
  reading and writing the SDRAM for the Sound Blaster), the EMS board's
  page registers, the VGA, the XT-IDE and its disk, the OPL2, the Sound
  Blaster's DSP (`rtl/pc/sb_dsp.sv`), COM1.
- `rtl/cpu/cpu186.sv`: the CPU. A state machine that takes an instruction
  a step a clock, on a byte-wide request/acknowledge bus, with one ALU, a
  multiplier (a DSP block) and a divider that does a bit a clock.
- `rtl/mem/sdram.sv`: all memory is in the embedded SDRAM (8 MB, 32 bits
  wide): the PC's megabyte in bank 0, the VGA's 64K words of four planes
  in bank 1, the EMS memory in banks 2 and 3. The cache's tags are SDRAM
  addresses, so an EMS page stays cached across remapping. The display
  reads a word a character at fixed times; the CPU gets the gap between two
  characters. The SDRAM's clock is the system's
  inverted, which at this speed leaves about 20 ns of margin on every pin
  with nothing to calibrate.
- `rtl/video/vga.sv`: kr260-pc's VGA with its memory outside and the text
  modes' glyphs from two block RAMs that follow the fonts in plane 2.
- `rtl/rom_loader.sv`: copies the ROMs (C0000-CBFFF and F0000-FFFFF) from the
  board's flash into SDRAM at reset.
- `rtl/storage/sd_card.sv`: the SD card in SPI mode, serving the ATA
  disk's sectors. The whole card is the disk.
- `rtl/pc/hid_input.sv`: USB keyboard and mouse reports to XT scan
  codes and serial mouse bytes; the USB host is
  `rtl/usb8`.
- `rtl/hdmi/hdmi_out.sv`: HDMI from the VGA's own timing, with the sound
  in a data island a line; Sameer Puri's HDMI modules underneath.
- `rtl/debug_dump.sv`: button S2's dump of the CPU's state to the serial
  port (see [Using it](#using-it)).
- `rtl/pc_sys.sv` joins these; `rtl/top.sv` has the board's clocks and
  pins.

In the FPGA (GW2AR-18C), placed: 18.1k of 20.7k logic cells, 88% (the
CPU is 5.4k of them), 27 of 46 block RAMs, timing met at 38.7 MHz for
25.2. `build.sh` prints the
placed design's figures and fails if it misses timing.

## What you need

- A Tang Nano 20K, an HDMI monitor, a microSD card.
- A USB keyboard (and mouse), and a USB socket wired to the board: the
  board's own USB-C port is its programmer, not the FPGA's. Port 0: D-
  pin 41, D+ pin 42; port 1: D- pin 54, D+ pin 56; plus 5 V and ground.
  (The pins nestang uses.) No hubs.
- On the PC that builds: Gowin EDA (the free Education edition, V1.9.11.03
  here) in `~/gowin/IDE` or `$GOWIN_HOME`, openFPGALoader, Python 3, nasm,
  git; Verilator 5 for the simulation.

## Building and installing

    make fetch        # third-party sources and ROMs, pinned, into cache/
    make roms         # build/roms.bin
    make bitstream    # impl/pnr/pcxt.fs: about five minutes
    make flash        # the bitstream, and the ROMs (../../flash_map.toml), into the board's flash
    make disk         # tools/dosimg/out/freedos.img: 32 MB, bootable FreeDOS

The disk image goes onto the card itself, not into a partition of it:

    sudo dd if=tools/dosimg/out/freedos.img of=/dev/sdX bs=1M conv=fsync

Without a card reader, the board writes it: `tools/sdwrite/sdwrite.py`
loads a bitstream of its own into the FPGA (not the flash), sends the
image over the board's USB serial port, writes it from the card's first
sector, and loads the PC's bitstream again. In 4 KB pieces, each read
first and written only if it differs (an empty card needs little more than
the image's 170 KB of data), and read back and checked (CRC-32) after:

    tools/sdwrite/build.sh            # once: tools/sdwrite/impl/pnr/sdwrite.fs
    tools/sdwrite/sdwrite.py [IMAGE]  # default tools/dosimg/out/freedos.img; about a minute

`--port` if the board's serial port is not `/dev/ttyUSB1` (with other
FTDI devices plugged in, `/dev/serial/by-id/usb-SIPEED_20K_s_FRIEND_*-if01-port0`
names it for certain). If openFPGALoader finds no device, unplug the board
and plug it in again.

`sdwrite.py --info` shows the card's size and partitions, and
`sdwrite.py --backup OUT.img --like tools/dosimg/out/freedos.img` reads the
card up to the end of its DOS partition into a file (only what differs from
the image it was written from is sent; interrupted, it carries on).

**A card shared with the m20** (another computer for this board, its files
in an exFAT partition): `tools/sdwrite/mkcard.py` makes an image of the
whole card from such a backup, with the DOS partition enlarged and the
m20's behind it:

    tools/sdwrite/sdwrite.py --backup card-dos.img --like tools/dosimg/out/freedos.img
    tools/sdwrite/mkcard.py card.img --backup card-dos.img --dos-mb 500 \
        --m20 ../m20-system/sdcard/out/card --sdimg ../m20-system/core/tools/sdimg/build/sdimg
    tools/sdwrite/sdwrite.py card.img --replace-table

The DOS partition stays first on the card but second in the table, as the
m20 mounts the first FAT or exFAT partition listed; DOS boots from the
active one and passes over the other. `card.img` is sparse, and only the
sectors listed in `card.img.map` are written, the partition table last.
From then on `sdwrite.py` refuses an image whose table would drop one of
the card's partitions, unless it gets `--replace-table`. (`dd` and FDISK
don't ask.)

`make -C tools/dosimg SIZE=500` makes a bigger disk (up to 2047 MB). The
image has one FAT16 partition, which any computer reads and writes, so
programs can be copied onto the card there (or into the image with mtools,
see `tools/dosimg/Makefile`).

The flash holds the bitstream (0.9 MB) and, at `pcxt_roms` in `flash_map.toml`, `build/roms.bin`:
the eight bytes `PCXTROM2`, then the VGA BIOS at C0000, the XTIDE
Universal BIOS at C8000 and GLaBIOS at FE000. `scripts/mkrom.py` puts
other ROMs there the same way; `make flash-roms` writes just them.

## Using it

Button S1 resets. The LEDs are dark but for these, from the first: a short
pulse every 1.3 s while all is well (quick blinking instead if the SDRAM
isn't ready, the flash has no ROMs or there is no SD card); full speed; a
Turbo XT's speed (neither of those two: an XT's); the fourth stays dark; the
fifth lights for a second when a USB keyboard or mouse is found; the last
shows the disk busy.

Ctrl+Alt+minus slows the CPU a step (full speed, about a Turbo XT's at 8
MHz, about an XT's), Ctrl+Alt+plus (the main keyboard's =/+ key, no Shift
needed, or the keypad's) speeds it up a step; a reset brings back full
speed. The keys are taken by their place on a US keyboard: on others, the
two keys right of 0.

The card is looked for at reset (and again every quarter second until
one is found), but the BIOS looks for its disk once: put the card in
before power or press S1 after.

The keyboard is an 83-key XT's. Keys it does not have send the code of
the XT key that does the same: the arrows and Insert, Delete, Home, End,
Page Up and Page Down those of the numeric keypad (Num Lock off, the
BIOS's start), right Ctrl and Alt the left ones'.

The mouse is a Microsoft serial mouse on COM1: load a driver for that
(CuteMouse: `CTMOUSE /S1`, which the disk image's AUTOEXEC.BAT runs).

The disk image boots to a menu (`tools/dosimg/config.sys`, or with
MS-DOS `msdos-config.sys`):

1. EMS, the mouse, and what can go there in upper memory (LTEMM,
   CuteMouse; with FreeDOS its shell and tables too).
2. No EMS: the EMS page frame becomes upper memory too (152K in all),
   for games that want the most memory and do without EMS.
3. Nothing loaded.

The upper memory is CA000-DFFFF (and E0000-EFFFF without EMS), given
to DOS by `UMB.SYS` (`tools/dosimg/umb.asm`): an XMS driver with only an
upper memory block to give, which DOS takes with DOS=UMB (as MS-DOS took
USE!UMBS's on XTs). `MEM /C` shows where everything is.

With MS-DOS 6.22 (below) the first choice leaves 582K free (in the
simulator): its COMMAND.COM keeps 5K. FreeDOS's shell (FreeCOM) stays
whole in memory without XMS memory to swap itself to (71K), so with
FreeDOS it goes into upper memory with SHELLHIGH, and choice 3 leaves
about 505K.

The image can also carry games (`tools/dosimg/Makefile` has the details):

    make -C tools/dosimg GAMES=1 SIZE=64          # shareware, from the original archives
    make -C tools/dosimg GAMES=1 SIZE=64 EXTRA="/path/SimCityC=SIMCITY"   # and your own
    make -C tools/dosimg MSDOS=/path/to/msdos622  # MS-DOS 6.22, from your copy

`GAMES=1` puts Wolfenstein 3D, Commander Keen 4, Duke Nukem, Cosmo,
Monster Bash, Jill of the Jungle and Scorched Earth in `C:\GAMES`,
unpacked from their shareware archives (`scripts/fetch.manifest`) by
`tools/games/mkgames.py`, which does what their installers would. It also
removes Wolfenstein 3D's check for a 286 (one jump, in its unpacked EXE;
the game itself runs on a 186). `EXTRA` copies directories of yours into
`C:\GAMES`. `MSDOS` takes MS-DOS 6.22 from the upgrade as the MSDN CD has
it (`msdos622/upgrade` and `disks`; `tools/dosimg/msdos.py`), with all of
its tools, expanded, in `C:\DOS`. Neither is in this repository, and
neither goes anywhere but the image.

Port E9h's bytes come out of the board's USB serial port at 115200 baud
(at XFER's rate while it runs).

Button S2 sends the CPU's state out of the same port as text
(`rtl/debug_dump.sv`): the registers, the instructions done since reset,
the last 256 memory accesses below A0000 (reads marked as from the cache
or from the SDRAM) and the last 512 jumps, calls, returns and interrupts.
The two logs freeze at the first instruction executed in the interrupt
vectors (below 400h), where a program that has jumped into garbage
usually lands, so S2 pressed any time afterwards shows the way there.

### The board from the computer: picture, sound, keyboard, mouse

With the board's HDMI going into a UVC capture device (a Hagibis, say),
`tools/remote` shows its picture and plays its sound in a window, and
sends the window's keys and mouse to the board over its USB serial port.
They arrive as USB boot reports, so the board treats them as it treats a
USB keyboard and mouse (the same bitstream; both kinds work, even at
once). It is C++, built with CMake against vcpkg's SDL3 and ffmpeg
(`VCPKG_ROOT` set to a vcpkg checkout; the first build compiles them, a
few minutes):

    cd tools/remote && cmake --preset release && cmake --build build
    tools/remote/build/remote --save-dir local/videos

Keys go to the PC while the window has the focus. Click to capture the
mouse, and Ctrl+Alt+G lets it go. Ctrl+Alt+End sends Ctrl+Alt+Del.
Ctrl+Alt+R starts and stops recording (H.264 and AAC in a `.mkv`, the
picture at 60 frames a second with the sound), Ctrl+Alt+S saves a
screenshot (`.png`); `--record` records from the start. The port, the
capture device and its sound are found by their names (`--port`,
`--video`, `--audio` to choose; `--help` lists the rest). The window takes
the picture's shape, 4:3 for the PC and 16:9 for the m20 (m20-system;
`--size` fixes it). On USB 3 it takes the device's raw picture straight
from v4l2, drawn as it comes (full range, BT.709): the Hagibis's MJPEG
(`--format mjpeg`, the default on USB 2) darkens the dark tones. What the
PC writes to port E9h is printed in the terminal.

On the link, F5h starts an escape: F5h `K` with six bytes is a keyboard
report, F5h `M` with three a mouse report, and F5h F5h is a single F5h for
the PC. `xfer.py` doubles its F5h bytes. The keys of a computer that stops
sending come up after 1.5 s. Quit `remote` before using `xfer.py`,
since only one of them can hold the port.

### Files onto the card while the PC runs

`XFER.COM` (on the disk `make disk` builds; `tools/xfer/xfer.asm`) takes
files from the computer at the board's USB serial port (the BL616's
second interface, usually `/dev/ttyUSB1`) and writes them to the PC's
disk through DOS. Start it on the PC, then on the computer:

    tools/xfer/xfer.py put GAMES/KEEN4 TOOLS/PKUNZIP.EXE --to C:\
    tools/xfer/xfer.py quit         # or Esc on the PC

`put` copies files and directories (with everything below them, the
directories made as needed); names have to be DOS 8.3 ones, and files keep
their times. The default rate is 3 Mbaud (`XFER 6`, `--rate 6`); if the
bridge misbehaves at that, try a lower one on both sides (`XFER 3` with
`--rate 3`: 921600). Frames of up to 4 KB, each checked and acknowledged
and sent again when damaged or lost. Only the computer-to-PC direction:
the bridge drops bytes from long streams the other way.

## Simulation

`sim/tb.cpp` runs the whole system (`rtl/pc_sys.sv`) in Verilator with
models of the SDRAM (which checks the protocol and its timing rules), the
flash, an SD card with a disk image and a USB keyboard, keeps the frames
the VGA makes, and decodes the HDMI characters as a sink would: preambles,
guard bands, every pixel against the VGA's, the packets' error correction
codes, the sound's samples.

    make sim                                  # the BIOS's start, sim/out/boot/*.ppm
    make -C sim dos DISK=../tools/dosimg/out/freedos.img MS=20000 ARGS="--warm"

About 25 seconds of computer time for one of the machine's; FreeDOS's
prompt comes after 16 (most of them the BIOS's timeouts for the floppy
drive DOS asks for, which this machine does not have). `--slow` runs it at
an XT's speed.

The CPU alone:

    make -C sim cpu       # SingleStepTests' 8088 suite (SST_N tests an opcode, 500 by default)
    make -C sim cpu186    # the 186's own instructions: tools/cputest/t186.asm

Where the CPU's time goes: `--profile DIR` writes, for each second of the
machine's time, its clocks by opcode (count, clocks, memory accesses,
clocks waiting for memory) and by address; `tools/cpuprof.py DIR FROM TO`
adds seconds up. `--keys` takes `|` for half a second's pause, to answer a
program's questions as they come.

The Sound Blaster and EMS: `SBEMS.COM` (on the disk; `tools/systest/sbems.asm`)
checks the EMS driver's pages (mapping, remapping, one page in two
windows), the DSP's reset, version and interrupt, a DMA playback and a DMA
recording into memory the cache holds:

    make -C sim dos DISK=../tools/dosimg/out/freedos.img MS=27000 ARGS='--warm --keys "SBEMS\n" --keys-at 21000'

It prints its results on E9h; the summary's `dma:` line has the sum of the
bytes the DSP got, which should be the `SB sum` it printed.
`EMSPAGES.COM` (`tools/systest/emspages.asm`) writes and reads every EMS
page through the driver, moves a region, and cuts and grows handles of more
than 128 pages.

`--pty` makes the board's serial port a pseudo-terminal at the link's
rate (`--pty-link PATH` puts a symbolic link to it there), so that
`xfer.py --port PATH --timeout 90` can talk to XFER in the simulation (it
runs about 25 times slower than the board).

`--dump-at MS` presses S2 (see the dump with `--pty`); `--watch LO HI`
prints the memory accesses at addresses LO-HI (hex), and `--dump-on-watch`
presses S2 at the first read among them; `--sd-access N` makes the card
model take N bytes before a read's data (3 by default).

`make -C sim sdwrite` builds the card writer with the SD card and serial
models (`sim/sdw_tb.cpp`, sharing `sim/models.h` with `tb.cpp`), for
`sdwrite.py --no-load --port` its pseudo-terminal.

`make -C sim cpu` reads the suite's files from `cache/singlestep/8088`
(`python3 sim/cpu/singlestep.py fetch 8088` downloads them, about 1 GB, or
point `PC_CACHE` at a cache that has them).

## Sources and licence

GPL-3.0-or-later (LICENSE). THIRD_PARTY.md lists what is fetched (the
chipset, the OPL2, the BIOSes, FreeDOS, the CPU tests), what is copied in
(the HDMI modules) with their licences, and what comes from our own
[kr260-pc](https://github.com/the-parts-bin/kr260-pc) and
[m20-system](https://github.com/the-parts-bin/m20-system).
