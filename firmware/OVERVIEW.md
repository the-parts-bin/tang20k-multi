# Replacement BL616 firmware for the Tang Nano 20K

From our [tang20k-fw](https://github.com/the-parts-bin/tang20k-fw), which has the debugger alone. The firmware here also
loads cores from the SD card and runs the menu. Commands are relative to this repository's root.

The Tang Nano 20K's onboard debugger is a BL616 microcontroller running Sipeed's
firmware, which emulates an FTDI FT2232D: JTAG for the FPGA, plus a UART to it.
The stock firmware frequently **wedges until the board is replugged**. This
project is a drop-in replacement that keeps the same USB identity and
behaviour, fixes the causes of those hangs, and adds a few features:

- **Reliable FT2232D emulation**: purge/reset requests actually reset the
  engine, replies are never dropped, and nothing the host sends can hang the
  chip. A watchdog covers the rest.
- **Clock generator API**: set the MS5351's three clock outputs from the PC
  over USB control requests, without touching the serial port.
- **FPGA SRAM loading from the BL616**: a bitstream stored in the BL616's flash
  can be loaded into the FPGA over JTAG, and the FPGA can be told to reload its
  own SPI flash.
- **SD card drive mode**: with a tiny pass-through bitstream, the board turns
  into a USB mass-storage device for its micro SD card. Eject it and the board
  goes back to being the debugger, with the FPGA's normal design reloaded.

> **Only for early Tang Nano 20K boards with unencrypted debugger firmware.**
> Newer boards have secure boot enabled in the BL616's eFuses and run an
> encrypted image at flash 0x0. This firmware is unsigned and will not run on
> them, and the flashing script here would damage their layout. See
> [Is my board supported?](#is-my-board-supported).

## Why the stock firmware wedges

The stock firmware was disassembled and the causes confirmed on hardware
(details in [analysis/NOTES.md](analysis/NOTES.md)):

| Stock behaviour | Effect |
|---|---|
| FTDI purge/reset requests are ignored | an aborted tool run leaves the MPSSE parser mid-command and stale replies queued; the next session gets garbage |
| Replies dropped silently when the 8 KB buffer fills | the host waits forever for bytes that never come |
| Control requests re-arm USB endpoints from the interrupt, racing the main loop | IN transfers lost, "busy" flag stuck |
| `assert()` reachable from a host request | the chip stops until power-cycled |
| UART bytes written with a blocking put-char inside the USB interrupt | all USB servicing stalls for tens of ms |

## What stays compatible

- USB identity `0403:6010`, bcdDevice 0x0500 (FT2232D), "SIPEED" / "20K's FRIEND",
  identical descriptors. The serial number is the board's chip ID instead of
  the stock firmware's fixed `2023030621`, so several boards can be told apart.
- Interface A: MPSSE JTAG (FT2232D command set; also supports the read-only
  shifts the stock firmware rejected). Works with openFPGALoader (`-b tangnano20k`
  or `-c ft2232`).
- Interface B: UART to the FPGA at the host's baud rate, including Sipeed's
  10001–11999 baud → high-speed quirk.
- Console: Ctrl-X then Ctrl-C on the UART switches to the stock console
  (`pll_clk`, `pll`, `choose uart`, `help`, `reboot`).
- Clock settings saved by the stock firmware are imported on first boot.
- FTDI EEPROM reads return a valid FT2232D 93C46 image generated from the same
  values as the USB descriptors. (The stock firmware returned an unrelated
  "Open-EC USB Debugger" image.)

One deliberate difference: the JTAG pins stay high-impedance until a host sets
them as outputs (MPSSE `0x80`), as on a real FT2232, instead of being driven
from power-up. FPGA designs that reuse the JTAG pins as outputs don't fight the
BL616.

## Hardware notes

From the board schematic and the stock firmware:

| BL616 | Connected to |
|---|---|
| GPIO10 / 12 / 14 / 16 | FPGA JTAG TCK / TDI / TDO / TMS |
| GPIO11 / 13 | FPGA UART (BL616 TX → FPGA pin 70, FPGA pin 69 → BL616 RX) |
| GPIO21 / 22 | I2C to the MS5351 clock generator (address 0x60) |
| GPIO0 / 1 / 3 | SPI link to the FPGA: CS (pin 86), SCLK (pin 13), DAT (pin 76) |
| GPIO2 | SPI direction (FPGA pin 75), **also the BL616 BOOT strap** |

The SPI clock net (FPGA pin 13) is shared with the MS5351's CLK2 output, so
clock output O2 is switched off (and set high-impedance) whenever the link is
in use. The FPGA must never drive pin 75 high while the BL616 resets, or the
BL616 starts its boot ROM instead of the firmware. The BL616's antenna pin is
not connected, so the radio is unusable.

## Getting started

### Dependencies

```sh
tools/setup_deps.sh
```

This fetches the Bouffalo SDK (pinned revision) and Bouffalo's GCC 14.3
toolchain into `third_party/` (about 2.8 GB), and creates `.venv` with
`bflb-mcu-tool` and `pyusb`. Building the SD bridge bitstream also needs the
Gowin IDE (set `GOWIN_HOME`; see [tools/gw_sh.sh](../tools/gw_sh.sh)).

### Build

```sh
make -C firmware                 # firmware/build/build_out/tang20k_bl616_bl616.bin
cores/sdbridge/build.sh           # cores/sdbridge/sdbridge.slot (optional, for drive mode)
```

### Flash

Hold the BOOT button (next to the HDMI connector) while plugging the board in.
It enumerates as `349b:6160 Bouffalo CDC DEMO` (the BL616 boot ROM, in mask
ROM, so the board can always be recovered this way). Then:

```sh
tools/flash.sh backup            # recommended: keep a full 4 MB backup of the stock flash
tools/flash.sh new               # SDK boot2 (0x0), partition table (0xE000/0xF000), app (0x10000)
tools/flash.sh slot              # optional: SD bridge bitstream slot (0x210000)
```

Replug normally to start it. Everything written comes from this build and the
Bouffalo SDK; nothing has to be copied from an existing board. Later updates
only need `tools/flash.sh app`. Clock settings saved by the stock firmware
(0x200000) are left in place and imported. To go back to the stock firmware:

```sh
tools/flash.sh stock dump/your-backup.bin
```

Optional: `sudo cp tools/60-tang20k.rules /etc/udev/rules.d/` so the host tools
can reach the board in drive mode without root.

### Is my board supported?

Read the flash in BOOT mode (`tools/flash.sh backup`) and check:

- the boot2 image at 0x0 starts with `BFNP`, there is a `BFPT` partition table
  at 0xE000, and the app image at 0x10000 starts with `BFNP` and contains
  readable strings such as `bl616_ft2232d_emulator` (i.e. it is not encrypted);
- the stock debugger enumerated with serial `2023030621`.

Boards whose debugger firmware is from 2025 or later (Sipeed "partner" firmware
with secondary boot) have an encrypted image at 0x0 and are not supported.

## Host tools

```sh
tools/tang20k_clk.py get                   # clock outputs, requested and actual
tools/tang20k_clk.py set 0 27M --save      # 4 kHz .. 133 MHz; --save = power-on default
tools/tang20k_clk.py off 1

tools/tang20k_ops.py drive                 # SD card as a read-only USB drive
tools/tang20k_ops.py drive --rw            # writable
tools/tang20k_ops.py undrive               # (or eject the drive on the PC)
tools/tang20k_ops.py load | reload | idcode | mbr | ...
```

Run them with `.venv/bin/python`. The USB protocol (vendor requests 0xA0–0xA7)
is documented in [firmware/README.md](README.md).

Drive mode reads at about 1 MB/s and writes at about 0.8 MB/s, limited by the
single-data-line SPI link between the BL616 and the FPGA. Entering it replaces
whatever design the FPGA is running; leaving it reloads the design from the
FPGA's SPI flash.

## Repository layout

| Path | Contents |
|---|---|
| [firmware/](.) | BL616 firmware (Bouffalo SDK + CherryUSB, bare metal) |
| [cores/sdbridge/](../cores/sdbridge/) | SD pass-through bitstream for drive mode (Gowin GW2AR-18) |
| [tools/](../tools/) | flashing, clock and drive-mode tools, `.fs` → slot converter, udev rules |
| [tests/](tests/) | hardware probes for the FT2232 emulation (purge, desync, overflow, …) |
| [analysis/](analysis/) | notes and scripts from reverse-engineering the stock firmware |

## Status

Tested on two early Tang Nano 20K boards: openFPGALoader detection (including
runs killed mid-session), purge/desync probes, console, clock API, FPGA SRAM
loading, SD drive mode read and write through exFAT and FAT16, eject back to the
debugger. Not yet tested: Gowin Programmer, FPGA flash programming through the
new firmware, sustained UART passthrough. Detailed results are in
[firmware/README.md](README.md).

## Acknowledgements

- [Bouffalo SDK](https://github.com/bouffalolab/bouffalo_sdk) and
  [CherryUSB](https://github.com/cherry-embedded/CherryUSB)
- [openFPGALoader](https://github.com/trabucayre/openFPGALoader): the Gowin
  SRAM programming sequence and `.fs` handling follow its implementation
- [bl616_dirtyjtag](https://github.com/pepijndevos/bl616_dirtyjtag): BL616 pin
  assignments on this board

## License

Apache License 2.0, see [LICENSE](LICENSE). The Tang Nano 20K and Sipeed's
firmware belong to their respective owners. Nothing from the stock firmware is
included or needed: the bootloader and partition table come from the Bouffalo
SDK and this build, and the USB descriptors, FTDI EEPROM image and console are
generated by this firmware's own code to behave like the original.
