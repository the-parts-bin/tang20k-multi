#!/usr/bin/env python3
"""Black-box probes of the Tang Nano 20K stock BL616 firmware (FT2232D emulation).

Talks raw FTDI/MPSSE over pyusb on interface A (JTAG) only. The TAP is kept in
Test-Logic-Reset while clocking data, so nothing is shifted into the FPGA.

Tests:
  baseline  sync (0xAA -> FA AA) + read IDCODE
  stale     queue ~4 KB of replies, "reopen" (reset/purge/bitmode), check for stale bytes
  desync    send a write command header with a partial payload, reopen, check sync
  overflow  queue 12 KB of replies with a slow reader, count bytes received
  assert    SET_LATENCY with wIndex=0 (expected to kill the device; needs replug)
"""
import sys, time
import usb.core, usb.util

VID, PID = 0x0403, 0x6010
EP_OUT, EP_IN, IFACE, IDX = 0x02, 0x81, 0, 1
PKT = 512

SIO_RESET, SIO_SET_LATENCY, SIO_SET_BITMODE = 0x00, 0x09, 0x0B
TLR = bytes([0x4B, 0x04, 0x1F])          # 5x TMS=1 -> Test-Logic-Reset, TMS left high


def rd(n):
    """Clock n bytes (TDI=0) and read TDO. 0x39 = LSB, write -ve / read +ve.
    (0x28 read-only is rejected by the stock firmware with 0xFA.)"""
    return bytes([0x39, (n - 1) & 0xFF, (n - 1) >> 8]) + bytes(n)


class Dev:
    def __init__(self):
        self.d = usb.core.find(idVendor=VID, idProduct=PID)
        if self.d is None:
            sys.exit("device not found")
        self.reattach = False
        if self.d.is_kernel_driver_active(IFACE):
            self.d.detach_kernel_driver(IFACE)
            self.reattach = True
        usb.util.claim_interface(self.d, IFACE)

    def close(self):
        try:
            usb.util.release_interface(self.d, IFACE)
            if self.reattach:
                self.d.attach_kernel_driver(IFACE)
        except usb.core.USBError as e:
            print("  (cleanup:", e, ")")

    def ctrl(self, req, val, idx=IDX, timeout=1000):
        return self.d.ctrl_transfer(0x40, req, val, idx, None, timeout)

    def open_session(self, latency=2):
        """What libftdi/openFPGALoader do on open."""
        self.ctrl(SIO_RESET, 0)
        self.ctrl(SIO_RESET, 1)           # purge RX
        self.ctrl(SIO_RESET, 2)           # purge TX
        self.ctrl(SIO_SET_LATENCY, latency)
        self.ctrl(SIO_SET_BITMODE, 0x0000)
        self.ctrl(SIO_SET_BITMODE, 0x0200)  # MPSSE
        # Pin directions, as JTAG tools do on open: TCK/TDI/TMS out, TMS high.
        # (The stock firmware drove them always; the replacement keeps them Hi-Z.)
        self.write(bytes([0x80, 0x08, 0x0b]))

    def write(self, data, timeout=5000):
        return self.d.write(EP_OUT, bytes(data), timeout)

    def read(self, n, timeout=1.0):
        """Read up to n payload bytes (status bytes stripped) within timeout seconds."""
        out = bytearray()
        end = time.time() + timeout
        while len(out) < n and time.time() < end:
            try:
                pkt = bytes(self.d.read(EP_IN, PKT, 100))
            except usb.core.USBTimeoutError:
                continue
            for i in range(0, len(pkt), PKT):
                out += pkt[i + 2:i + PKT]
        return bytes(out)

    def drain(self, t=0.3):
        return self.read(1 << 20, t)

    def sync(self):
        self.write([0xAA, 0x87])
        r = self.read(2, 0.5)
        return r


def idcode(dev):
    dev.write(TLR + bytes([0x4B, 0x03, 0x02,      # TLR -> Shift-DR (0,1,0,0)
                           ]) + rd(4) + bytes([0x87]) + TLR)
    r = dev.read(4, 1.0)
    return int.from_bytes(r, "little") if len(r) == 4 else r


def t_baseline(dev):
    dev.open_session()
    dev.drain()
    s = dev.sync()
    print(f"  sync reply: {s.hex()}  ({'OK' if s == b'\xfa\xaa' else 'BAD'})")
    ic = idcode(dev)
    print(f"  IDCODE: {ic:#010x}" if isinstance(ic, int) else f"  IDCODE read failed: {ic.hex()}")
    return s == b"\xfa\xaa"


def t_stale(dev):
    dev.open_session()
    dev.drain()
    n = 4 * 1024
    dev.write(TLR + rd(n))   # queue n reply bytes, never read
    time.sleep(0.5)
    dev.open_session()                                # host "reopens": reset + purge + bitmode
    time.sleep(0.1)
    s = dev.sync()
    extra = dev.drain(0.5)
    print(f"  after reopen, sync read: {len(s)} bytes, first {s[:8].hex()}  + {len(extra)} more bytes")
    ok = s == b"\xfa\xaa" and not extra
    print("  ->", "purge works" if ok else "STALE DATA survives purge/reopen")
    return ok


def t_desync(dev):
    dev.open_session()
    dev.drain()
    dev.write(TLR)
    total = 4096
    dev.write(bytes([0x19, (total - 1) & 0xFF, (total - 1) >> 8]) + bytes(10))  # header + 10/4096 payload
    time.sleep(0.2)
    dev.open_session()
    s = dev.sync()
    print(f"  after reopen, sync reply: {s.hex() or '(none)'}")
    ok = s == b"\xfa\xaa"
    if not ok:
        print("  -> PARSER STILL INSIDE OLD COMMAND (0xAA 0x87 eaten as payload)")
        # recover: feed the rest of the phantom payload (TAP held in TLR, harmless)
        rest = total - 10 - 2
        dev.write(bytes(rest))
        time.sleep(0.3)
        dev.drain()
        s2 = dev.sync()
        print(f"  after feeding remaining {rest} bytes, sync reply: {s2.hex() or '(none)'}")
    return ok


def t_overflow(dev):
    dev.open_session(latency=2)
    dev.drain()
    chunks, sz = 12, 1024
    cmd = bytearray(TLR)
    for _ in range(chunks):
        cmd += rd(sz)
    cmd += b"\x87"
    dev.write(cmd)
    time.sleep(2.0)                   # slow reader
    r = dev.read(chunks * sz, 8.0)
    print(f"  expected {chunks * sz} bytes, got {len(r)}")
    ok = len(r) == chunks * sz
    print("  ->", "no loss" if ok else f"LOST {chunks * sz - len(r)} reply bytes")
    dev.drain()
    return ok


def t_assert(dev):
    print("  sending SET_LATENCY with wIndex=0 ...")
    try:
        dev.ctrl(SIO_SET_LATENCY, 16, idx=0)
        print("  control request accepted")
    except usb.core.USBError as e:
        print("  control request failed:", e)
    time.sleep(0.2)
    try:
        s = dev.sync()
        print(f"  sync reply: {s.hex() or '(none)'}")
    except usb.core.USBError as e:
        print("  bulk failed:", e)
        s = b""
    try:
        dev.ctrl(SIO_SET_LATENCY, 16, idx=1, timeout=500)
        print("  follow-up control request: OK")
    except usb.core.USBError as e:
        print("  follow-up control request failed:", e)
    return s == b"\xfa\xaa"


TESTS = {"baseline": t_baseline, "stale": t_stale, "desync": t_desync,
         "overflow": t_overflow, "assert": t_assert}

if __name__ == "__main__":
    names = sys.argv[1:] or ["baseline", "stale", "desync", "overflow"]
    dev = Dev()
    try:
        for n in names:
            print(f"[{n}]")
            try:
                ok = TESTS[n](dev)
            except usb.core.USBError as e:
                ok = False
                print("  USB error:", e)
            print(f"  result: {'PASS' if ok else 'FAIL'}\n")
    finally:
        dev.close()
