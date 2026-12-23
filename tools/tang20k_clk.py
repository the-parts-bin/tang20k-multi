#!/usr/bin/env python3
"""Set and read the Tang Nano 20K's MS5351 clock outputs over USB.

Uses vendor control requests on endpoint 0, so it works while the FTDI serial
driver (/dev/ttyUSB*) and JTAG tools are using the board.

  tang20k_clk.py info
  tang20k_clk.py get
  tang20k_clk.py set 0 27M [--save]
  tang20k_clk.py set 1 74.25M
  tang20k_clk.py off 2 [--save]
  tang20k_clk.py save
  tang20k_clk.py reboot

Requires the replacement firmware; the stock firmware STALLs these requests.
"""
import argparse
import struct
import sys
import time

import usb.core
import usb.util

VID, PID = 0x0403, 0x6010
REQ_INFO, REQ_GET, REQ_SET, REQ_SAVE, REQ_REBOOT = 0xA0, 0xA1, 0xA2, 0xA3, 0xA4
OUT_T = 0x40  # vendor, host->device, recipient device
IN_T = 0xC0


def parse_freq(s):
    s = s.strip()
    mult = 1
    if s[-1] in "mM":
        mult, s = 1_000_000, s[:-1]
    elif s[-1] in "kK":
        mult, s = 1_000, s[:-1]
    elif s.lower().endswith("hz"):
        s = s[:-2]
    return int(round(float(s) * mult))


def open_dev(serial=None):
    devs = list(usb.core.find(find_all=True, idVendor=VID, idProduct=PID))
    if serial:
        devs = [d for d in devs if usb.util.get_string(d, d.iSerialNumber) == serial]
    if not devs:
        sys.exit("no Tang Nano 20K (0403:6010) found")
    return devs[0]


def info(dev):
    try:
        d = bytes(dev.ctrl_transfer(IN_T, REQ_INFO, 0, 0, 16, 1000))
    except usb.core.USBError:
        sys.exit("device does not support the clock API (stock firmware?)")
    if d[:4] != b"T20K":
        sys.exit("unexpected INFO reply: " + d.hex())
    return {
        "api": d[4],
        "fw": f"{d[5]}.{d[6]}.{d[7]}",
        "outputs": d[8],
        "busy": bool(d[9] & 1),
        "error": bool(d[9] & 2),
        "max_hz": struct.unpack_from("<I", d, 12)[0],
    }


def wait_idle(dev, timeout=2.0):
    end = time.time() + timeout
    while time.time() < end:
        i = info(dev)
        if not i["busy"]:
            return i
        time.sleep(0.02)
    sys.exit("device stayed busy")


def get(dev):
    d = bytes(dev.ctrl_transfer(IN_T, REQ_GET, 0, 0, 48, 1000))
    out = []
    for i in range(len(d) // 16):
        en, req, act, frac = struct.unpack_from("<B3xIII", d, 16 * i)
        out.append((bool(en), req, act + frac / 1000.0))
    return out


def show(dev):
    for i, (en, req, act) in enumerate(get(dev)):
        if en:
            print(f"O{i}: on   requested {req} Hz, actual {act:.3f} Hz")
        else:
            print(f"O{i}: off")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--serial", help="select board by USB serial number")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("info")
    sub.add_parser("get")
    s = sub.add_parser("set")
    s.add_argument("output", type=int, choices=[0, 1, 2])
    s.add_argument("freq", help="e.g. 27M, 74.25M, 100k, 32768")
    s.add_argument("--save", action="store_true", help="also make this the power-on default")
    o = sub.add_parser("off")
    o.add_argument("output", type=int, choices=[0, 1, 2])
    o.add_argument("--save", action="store_true")
    sub.add_parser("save")
    sub.add_parser("reboot")
    a = ap.parse_args()

    dev = open_dev(a.serial)
    i = info(dev)

    if a.cmd == "info":
        for k, v in i.items():
            print(f"{k}: {v}")
        return
    if a.cmd == "get":
        show(dev)
        return
    if a.cmd in ("set", "off"):
        hz = parse_freq(a.freq) if a.cmd == "set" else 0
        try:
            dev.ctrl_transfer(OUT_T, REQ_SET, 0, 0, struct.pack("<BI", a.output, hz), 1000)
        except usb.core.USBError:
            sys.exit(f"rejected: {hz} Hz on O{a.output} (range {4000}..{i['max_hz']} Hz)")
        if a.save:
            dev.ctrl_transfer(OUT_T, REQ_SAVE, 0, 0, b"", 1000)
        r = wait_idle(dev)
        if r["error"]:
            print("warning: device reports a clock programming/save error", file=sys.stderr)
        show(dev)
        return
    if a.cmd == "save":
        dev.ctrl_transfer(OUT_T, REQ_SAVE, 0, 0, b"", 1000)
        r = wait_idle(dev)
        print("saved" if not r["error"] else "save failed")
        return
    if a.cmd == "reboot":
        dev.ctrl_transfer(OUT_T, REQ_REBOOT, 0, 0, b"", 1000)
        print("rebooting")


if __name__ == "__main__":
    main()
