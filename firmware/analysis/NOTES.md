# Tang Nano 20K BL616 stock firmware — analysis notes

Source of truth: a full flash dump (`tools/flash.sh backup`, kept in `../../dump/`, not committed), SHA-256 `3d4f0fa0…93acce` on two boards. The binaries, disassembly and cross-reference files the tooling below produces are derived from Sipeed's firmware and are not committed either: regenerate them from your own dump.
Board: USB serial `2023030621`, product "20K's FRIEND" (an early, unencrypted Tang Nano 20K).

Sipeed's source (`bl616_ft2232d_emulator`, author path `/home/taorye/workspace/bl_mcu_sdk/sipeed/solutions/…`)
is not public (checked sipeed/bl_mcu_sdk all branches, taorye's repos). Analysis is from disassembly.

## Tooling

Run `analysis/regen.sh [path/to/flash_dump.bin]` to (re)create the files below from a dump.

- `fw_a0000000.bin` — FW partition code (flash 0x11000, len 0x12d30), runs XIP at 0xA0000000.
- `fw.S` → `fw_s.elf` → `fw.dis`: wrapped as ELF32 with a T-Head arch attribute so objdump decodes
  RV32 compressed ops and `th.*` instructions correctly. (Plain `-b binary -m riscv:rv32` decodes
  compressed ops as RV64 — e.g. `c.jal` shows as `addiw` — don't use it.)
- `xref.py` → `strings_xref.txt` (string → code refs), `refs.txt` (all resolved addresses).
- `funcs.py LO HI` — direct-call targets and callers in a range. `r.py LO HI` — print a range.
- gp = 0x62fe0800 (RAM). Buffers live in 0x22fcxxxx (alias of RAM).

## Flash layout

| Flash | Content |
|---|---|
| 0x000000 | Boot2 bootheader (BFNP), boot cfg: no sign, no encrypt |
| 0x002000–0x00c000 | Boot2 code |
| 0x00e000 / 0x00f000 | Partition table (BFPT) ×2: Boot2, FW, mfg, media, PSM, KEY, DATA |
| 0x010000 | FW bootheader (BFNP), entry 0xA0000000, img len 0x12d30, no sign/encrypt |
| 0x011000–0x023d30 | FW code |
| 0x200000 | 4 KB data block, probably saved MS5351 config (`pll_clk … -s`) |

eFuse (`../../dump/bl616_efuse.bin`): no AES keys, no public-key hash, sboot not enabled. Word0 = 0x400
(bit 10, meaning not decoded). **This board runs any unsigned, unencrypted image.**

## Hardware use (from main @ 0xa0005bbc)

GPIO10 TCK, GPIO12 TDI, GPIO16 TMS (outputs), GPIO14 TDO (input) — matches pepijndevos/bl616_dirtyjtag.
UART1 TX/RX on GPIO11/13. GPIO21/22 likely I2C to MS5351. GPIO0,1,2,3 configured too (purpose TBD).

## Architecture

- USB stack: CherryUSB (2022/23 era). Two FTDI interfaces:
  - A = JTAG: EP 0x81 IN / 0x02 OUT, 512-byte buffers (HS), advertised as FT2232D (bcdDevice 0x0500).
  - B = UART: EP 0x83 IN / 0x04 OUT.
- Main loop `0xa000cffc`: `jtag_engine()` (0xa000d6d8) then UART-IN path (0xa000d1fe), forever.
- Time base: SOF counter (64-bit @ 0x62fe12c0) incremented in the interface notify handler (event 2 = SOF).

### FTDI vendor request handler @ 0xa000df1a (runs in USB IRQ context)

| bRequest | Behaviour |
|---|---|
| 0 RESET (incl. purge RX/TX) | **returns OK, does nothing** |
| 1 MODEM_CTRL | ignored |
| 2 SET_FLOW_CTRL | sets IN-busy, `ep_start_write(0x81, status, 2)`, `ep_start_read(0x02, 512)`, and same for 0x83/0x04 — regardless of wIndex |
| 3 SET_BAUDRATE | decodes FTDI divisor, reconfigures UART1 (0xa000d15c) |
| 4 SET_DATA | stores bits/parity/stop, reconfigures UART1 |
| 5 GET_MODEM_STAT | returns constant 2 bytes |
| 6, 7 | ignored |
| 9 SET_LATENCY | `assert(1 <= LO(wIndex) <= 2)` then store |
| 10 GET_LATENCY | same assert |
| 11 SET_BITMODE | only if wIndex==1 && mode==2 (MPSSE): sets IN-busy, `ep_start_write(0x81,2)`, `ep_start_read(0x02,512)`. Other modes ignored. |
| 0x90 READ_EEPROM | memcpy from RAM table at gp-1128 + 2*LO(wIndex) (no bounds check, read-only) |
| other | prints "[unsupport]…", returns -1 (STALL) |

### JTAG engine @ 0xa000d6d8 (main loop, IRQs disabled around each step via 0x62fc0884/088c)

State:
- `0x62fe1280` last command byte, `0x62fe1284` RX index, `0x62fe1290` parser state (0..12),
  `0x62fe128c/128e` length counters, `0x62fe12d0` RX length (set by OUT callback),
  `0x62fe12d4` IN-busy flag, `0x62fe1288` time of last IN flush, `0x62fe12bc` latency timers[2].
- RX buffer 0x22fcab40 (512). Reply ring `chry_ringbuffer` @ 0x62fe12d8, **8 KB**, storage 0x22fc8940.
- IN packet buffer 0x22fca940 (2 status bytes + 510 data).

Per call: if !IN-busy and (last cmd was 0x87 or latency expired) → flush up to 510 ring bytes on 0x81.
Then process **one** input byte / one data byte of a shift command; when RX index reaches RX length,
re-arm OUT 0x02 unconditionally.
Command bytes > 0x87 → bad-command reply (0xFA, cmd) — consistent with a genuine FT2232D.

EP callbacks: IN 0x81 done → clear IN-busy (0xa000d626). OUT 0x02 done → store length; ZLP re-armed
immediately (0xa000d65e).

### UART path

OUT 0x04 callback @ 0xa000d044 (**USB IRQ context**): per byte, blocking UART put-char
(0x62fc020c) in passthrough mode (mode flag 0x62fe12cf = 1, default), or feed to the shell
(0xa0008cd4) in console mode (0). Ctrl-X followed by Ctrl-C (each as a 1-byte packet) switches to the
console.

## Assert / fault behaviour

`__assert_func` (0xa000e27a) → `abort` (0xa000efd2) → `_exit` (0xa0005de8) = `j .` — **infinite loop**.
Assert text goes to the debug UART, not USB. Device stays enumerated but dead until power-cycle.
No watchdog seen so far (TODO: confirm no WDT init anywhere).

## Wedge candidates (ranked)

1. **No resync on purge/reset.** SIO_RESET (purge RX/TX) is a no-op. Parser state, RX index,
   pending reply ring (8 KB) and IN-busy flag survive across host sessions. A host that aborts
   mid-command (Ctrl-C, timeout, crash) leaves the parser expecting payload bytes or leaves stale
   reply bytes queued. The next session's commands are eaten as payload / answers are shifted, so
   the host sees garbage or timeouts. Nothing resets this except completing the phantom command;
   in practice users replug. Also no handling of USB bus reset (no event handler for RESET).
2. **No back-pressure on the reply path.** OUT is re-armed after every packet regardless of reply
   ring fill; `ringbuffer_put` silently drops when the 8 KB ring is full and the return value is
   ignored. Any host that writes >8 KB worth of read-producing MPSSE commands before reading
   (or reads slowly) loses reply bytes; the host then waits forever for bytes that never come.
   A real FT2232 NAKs OUT instead.
3. **Endpoint re-arm races from the control handler.** SET_BITMODE(MPSSE) and SET_FLOW_CTRL call
   `usbd_ep_start_write/read` from IRQ context. The BL616 driver (0xa000bcd4) has no busy check: it
   overwrites the xfer state and reprograms the endpoint even if a transfer is in flight, while the
   main-loop engine may be using the same endpoint, flag and buffer concurrently (no locking against
   the IRQ). This can drop or duplicate an IN packet or lose the IN-done callback, leaving IN-busy
   stuck = 1, which means no replies are ever sent again until another SET_BITMODE.
4. **Asserts reachable from the host.** SET/GET_LATENCY with LO(wIndex) ∉ {1,2} → assert → dead
   forever. Standard tools use wIndex 1/2, so this is probably rare but is a guaranteed permanent wedge.
5. **Long blocking work in USB IRQ.** UART OUT callback writes up to 512 bytes with a blocking
   put-char inside the IRQ (≈45 ms at 115200, seconds at low baud). Stalls all USB servicing
   including JTAG and control requests; can trip host timeouts.

## Verified on hardware (2026-12-14, `tests/stock_fw_probe.py`)

| Test | Result |
|---|---|
| baseline | sync `FA AA` OK; IDCODE `0x0000081B` (GW2A(R)-18) |
| stale | Queued 4 KB of replies, then reset+purge RX/TX+bitmode reset+MPSSE. Next read returned **~3.6 KB of stale 0xFF** before the sync reply (~480 bytes vanished, consistent with SET_BITMODE clobbering the in-flight IN transfer). **Candidate 1 confirmed.** |
| desync | Sent `0x19` header for 4096 bytes + 10 payload bytes, reopened as above: sync **got no reply** (eaten as payload). Sync returned only after feeding the remaining 4084 bytes. **Candidate 1 confirmed.** |
| overflow | 12 KB of read replies with a delayed reader (latency 2 ms, 8 s read window): got **9212 bytes** = 8192 ring + 2×510 packets; **3076 bytes silently lost**. **Candidate 2 confirmed.** |
| assert | SET_LATENCY wIndex=0 → control transfer times out; afterwards **all** control and bulk traffic times out, device still enumerated. Needs power-cycle. **Candidate 4 confirmed**; assert runs in USB IRQ so the whole USB stack dies. |

Extra finding: MPSSE read-only byte command `0x28` is rejected with `FA 28` (a real FT2232D supports
`0x20/0x24/0x28/0x2C`). Tools that use read-only clocking will misbehave. Full opcode table still TODO.

## Next steps

- Black-box confirm 1 and 2 with a pyusb/libftdi script (abort mid-command and reopen; issue >8 KB
  of reads before reading).
- Decode remaining engine states (0xa000db5c–0xa000de2a) to list supported MPSSE opcodes exactly.
- Look for watchdog init; decode the UART-IN path (0xa000d1fe) and the shell/console handling.
- Grab the stock USB descriptors (device/config/strings) for the replacement firmware.
