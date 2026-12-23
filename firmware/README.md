# Tang Nano 20K BL616 replacement firmware

Drop-in replacement for the onboard debugger firmware ("20K's FRIEND") on early,
unencrypted Tang Nano 20K boards. It keeps the stock USB identity and behaviour,
and fixes the causes of the "wedged until replugged" failures found in
`analysis/NOTES.md`.

## Compatibility with the stock firmware

- Same USB identity: `0403:6010`, bcdDevice 0x0500 (FT2232D), "SIPEED" /
  "20K's FRIEND" / serial "2023030621", same descriptors, 512-byte HS endpoints.
- Interface A: MPSSE JTAG on GPIO10 TCK, GPIO12 TDI, GPIO14 TDO, GPIO16 TMS
  (FT2232D command set; opcodes above 0x89 answer `FA xx` like a real D).
- Interface B: UART1 (GPIO11 TX, GPIO13 RX) at the host-selected rate,
  including the stock 10001–11999 baud → (rate − 10000) × 10000 quirk.
- Console: Ctrl-X then Ctrl-C (each sent alone) on interface B; commands
  `pll_clk`, `pll` (read only), `choose uart|spi`, `reboot`, `help`.
- FTDI READ_EEPROM returns a checksummed FT2232D 93C46 image generated from
  the USB descriptor values (the stock firmware returned an unrelated
  "Open-EC USB Debugger" image).
- Clock settings saved by the stock firmware (flash 0x200000) are imported at
  first boot; the stock block itself is never modified.

## What is fixed

| Stock behaviour | Here |
|---|---|
| Purge/reset requests ignored; parser state and queued replies survive across sessions | Purge/reset/bitmode discard queued data (including the packet in the USB FIFO) and restart the parser |
| Replies dropped silently when the 8 KB reply buffer fills | Commands only run when their reply fits; OUT is NAKed meanwhile |
| Control requests re-arm endpoints from the interrupt, racing the main loop | Only the main loop starts transfers, in a critical section |
| `assert()` reachable from the host hangs the chip forever | No asserts on host input; bad requests are STALLed; 2 s watchdog |
| UART bytes written with a blocking put-char inside the USB interrupt | Non-blocking, from the main loop |
| Read-only MPSSE shifts (e.g. `0x28`) rejected with `FA` | Supported |

## Clock API (vendor requests on endpoint 0)

All parameters are in the data stage (wValue = wIndex = 0), so FTDI's D2XX
`FT_VendorCmdGet/Set` can send them too.

| bRequest | Dir | Data | Meaning |
|---|---|---|---|
| 0xA0 INFO | IN | 16 B: `"T20K"`, api, fw maj/min/patch, outputs, flags (bit0 busy, bit1 error), u32 max Hz @12 | Detect the firmware |
| 0xA1 GET | IN | 3 × 16 B: u8 enabled, 3 pad, u32 requested Hz, u32 actual Hz, u32 actual milli-Hz | Read outputs |
| 0xA2 SET | OUT | u8 output, u32 Hz (0 = off) | Set an output (4 kHz–133 MHz); STALL if impossible |
| 0xA3 SAVE | OUT | – | Make the current setup the power-on default |
| 0xA4 REBOOT | OUT | – | Reset the BL616 |

Host tool: `../tools/tang20k_clk.py` (`get`, `set 0 27M --save`, `off 1`, …).

## SD card drive mode

With the SD bridge bitstream in the BL616 flash slot (0x210000, see
`../cores/sdbridge`), the board can turn into a USB drive for the micro SD card:

```sh
../tools/tang20k_ops.py upload ../cores/sdbridge/sdbridge.slot   # once (or written in BOOT mode)
../tools/tang20k_ops.py drive          # read-only; add --rw for writable
# ... use the drive; eject it (or tang20k_ops.py undrive) to return
```

Entering loads the bridge into FPGA SRAM over JTAG (~1.7 s), initialises the
card over the BL616<->FPGA SPI link (12 MHz; 15 MHz max on this board), and
re-enumerates as `1209:0001` (pid.codes test ID, personal use). Ejecting the
drive or `undrive` reloads the FPGA from its own SPI flash and restores the
FT2232 debugger. Clock output O2 is switched off for the SPI link (it shares the
SPI clock net). Reads run at about 1 MB/s, writes at about 0.8 MB/s. Install `../tools/60-tang20k.rules`
so `undrive` works without root.

The BL616 can also load any bitstream from its flash slot into the FPGA
(`tang20k_ops.py load`) and trigger a reload (`reload`).

## Build

```sh
make            # uses ../third_party/bouffalo_sdk and ../third_party/toolchain
```

Output: `build/build_out/tang20k_bl616_bl616.bin` (app image with boot header).

## Flash / restore

Hold BOOT while plugging in (enumerates as `349b:6160`), then:

```sh
../tools/flash.sh new     # SDK boot2 + partition table (partition_cfg_4M.toml) + app
../tools/flash.sh app     # app only, for updates
../tools/flash.sh stock BACKUP.bin   # back to the stock firmware (0x0-0x30000)
```

Flash layout (`partition_cfg_4M.toml`): boot2 0x0, partition table 0xE000 and
0xF000, app 0x10000 (second slot 0x100000), stock clock settings 0x200000 (read
only), this firmware's settings 0x201000, FPGA bitstream slot 0x210000. The
boot ROM loader is in mask ROM, so the board can always be recovered this way.

## Test status (2026-12-14, firmware 0.1.0 on hardware)

| Test | Result |
|---|---|
| Boots from 0x10000 via stock boot2, enumerates HS with stock identity | pass |
| Stock clock config imported (O0 = 74.25 MHz) | pass |
| `tests/stock_fw_probe.py` baseline / stale / desync | pass (stale and desync failed on stock) |
| Host-triggerable assert (SET_LATENCY wIndex 0) | no hang (stock: dead until power-cycle) |
| openFPGALoader `--detect`, 30× plus 10 runs killed mid-session | 30/30, still works after kills |
| Console escape, help, pll_clk, pll, choose uart | pass |
| Clock API info/get/set/off/range rejection | pass |
| 12 KB of reads queued before reading | stalled (no loss) with 4 KB ring; ring now 64 KB, not yet re-tested |
| Planner: 74.25M + 27M + 133M | rejected in 0.1.0; fixed (tries all PLL orders), not yet on hardware |
| UART passthrough data | not tested (needs an FPGA design that echoes) |
| FPGA programming (SRAM/flash) | not tested |

## Test status (2026-12-14, drive-mode build)

| Test | Result |
|---|---|
| IDCODE read by the firmware's own JTAG code | pass |
| Bridge loaded into FPGA SRAM from the BL616 slot | pass, 1.7 s, status DONE |
| SD init through the bridge (64 GB SDXC) | pass |
| Sector reads | pass up to 15 MHz, fail at 20 MHz; default 12 MHz |
| Raw writes (2 sectors in the unused gap between partitions, restored) | pass |
| Drive mode read-only: enumerates, both partitions detected (exFAT "M20", FAT16) | pass |
| Mount FAT16 and read files | pass, ~1.0 MB/s |
| Eject from the host -> back to debugger, FPGA reloaded, JTAG/UART/probes OK | pass |
| Drive mode writable (--rw) through a filesystem | not tested |
| `undrive` request from user space | needs the udev rule (1209:0001 is root-only otherwise); eject works without it |
| JTAG pins Hi-Z at boot, after loads, on MPSSE off / USB reset | pass (openFPGALoader -> load -> drive -> eject -> openFPGALoader) |
| Load/reload requests (plain 1-byte requests, fixed build) | pass |

## Test status (2026-12-14, firmware 0.2.0, board 2)

| Test | Result |
|---|---|
| USB serial = the board's 12-hex-digit chip ID, same in debugger and drive mode | pass |
| SD init straight after bridge load (CMD0 retries) | pass |
| Raw writes in the MBR gap: single, 4- and 7-sector multi-block, restored | pass |
| Drive mode `--rw`: 17.7 MB written through exFAT, verified after eject/re-enter, deleted | pass, write 0.77 MB/s (0.24 MB/s in 0.1.0) |
| Eject -> debugger, FPGA back to its SPI-flash design (LEDs), JTAG OK | pass |

## Test status (2026-12-14, firmware 0.2.0, full SDK image, board 1)

| Test | Result |
|---|---|
| `flash.sh new`: SDK boot2 v8.1.8 + `partition_cfg_4M.toml` + app, boots | pass |
| Device and configuration descriptors vs. stock (73 bytes) | identical; strings SIPEED / 20K's FRIEND / chip-ID serial |
| Generated FTDI EEPROM (VID/PID/bcd, strings, checksum) | pass |
| Clock API, openFPGALoader detect, purge/desync probes | pass |
| Bridge load, SD init, 7-sector write test in the partition gap, reload | pass |
