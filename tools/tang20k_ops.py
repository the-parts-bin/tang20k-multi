#!/usr/bin/env python3
"""Drive the firmware's long-running operations (vendor requests 0xA5..0xA7).

  tang20k_ops.py upload cores/sdbridge/sdbridge.slot   write the bridge slot (BL616 flash 0x210000)
  tang20k_ops.py load                                  load the slot into FPGA SRAM
  tang20k_ops.py reload                                FPGA reconfigures from its own SPI flash
  tang20k_ops.py launch CORE.t20 [--image LBA,SECTORS] load a core (tools/mkcore.py) into FPGA SRAM; its disk is the
                                                       image at LBA of the SD card, or the whole card
  tang20k_ops.py launch-sd LBA,BYTES [--image ...]     the same, the core's file on the card itself, at LBA
  tang20k_ops.py launch-file PATH [--image ...]        the same, by its name on the card's exFAT partition
                                                       (cores/pcxt.t20); here the image can be a name, too
  tang20k_ops.py key KEY...                            keys for the menu: up down pgup pgdn home end enter esc
                                                       f5 next left right, or a letter; without any, look whether it is there
  tang20k_ops.py idcode
  tang20k_ops.py sd-init [MHZ]                         needs the bridge loaded; data clock (default 10)
  tang20k_ops.py sd-read LBA [--out FILE]              read one 512-byte sector
  tang20k_ops.py mbr                                   read sector 0 and list partitions
  tang20k_ops.py sd-close
  tang20k_ops.py write-test LBA                        write/verify/restore one sector (needs sd-init)
  tang20k_ops.py drive                                 become a USB drive for the SD card (eject to leave)
  tang20k_ops.py undrive                               back to the debugger, FPGA reloaded from its flash
"""
import argparse
import struct
import sys
import time

import usb.core

VID, PID = 0x0403, 0x6010
DRIVE_VID, DRIVE_PID = 0x1209, 0x0001  # drive mode
OP_START, OP_STATUS, OP_DATA = 0xA5, 0xA6, 0xA7
CHUNK = 3584  # (Linux takes 4096 bytes at most in a control transfer, arguments included)
OPS = {"load": 1, "reload": 2, "sd-init": 3, "sd-read": 4, "sd-close": 5, "erase": 6, "write": 7, "idcode": 8,
       "drive": 9, "undrive": 10, "sd-write": 11, "core-begin": 12, "core-write": 13, "core-launch": 14, "launch-sd": 15, "launch-file": 16, "key": 17}
KEYS = ["up", "down", "pgup", "pgdn", "home", "end", "enter", "esc", "f5", "next", "left", "right"]
ERR = {
    -1: "error / flash read", -2: "no bitstream slot", -3: "slot CRC mismatch", -4: "FPGA IDCODE mismatch",
    -5: "FPGA timeout", -6: "FPGA not DONE",
    -21: "not a core file, or not all of it", -22: "core file CRC mismatch", -23: "core file damaged",
    -24: "this core takes no image", -25: "stopped", -27: "the clock generator can't be set to what the core needs",
    -26: "the game's file in saves/ is too short, or in several pieces",
    -31: "no exFAT partition", -32: "not found", -33: "exFAT damaged, or an empty image", -34: "file too big",
    -35: "file in several pieces", -36: "not a file",
    -37: "the card wasn't ejected properly: check it on a computer", -38: "no room on the card",
    -11: "SD link not open", -12: "no SD card answer", -13: "SD protocol error", -14: "SD init timeout",
    -15: "SD not ready", -16: "SD I/O error",
}


def dev():
    d = usb.core.find(idVendor=VID, idProduct=PID) or usb.core.find(idVendor=DRIVE_VID, idProduct=DRIVE_PID)
    if d is None:
        sys.exit("board not found")
    return d


def wait_for(vid, pid, timeout=10.0):
    end = time.time() + timeout
    while time.time() < end:
        d = usb.core.find(idVendor=vid, idProduct=pid)
        if d is not None:
            return d
        time.sleep(0.1)
    sys.exit(f"{vid:04x}:{pid:04x} did not appear")


def status(d):
    b = bytes(d.ctrl_transfer(0xC0, OP_STATUS, 0, 0, 64, 1000))
    busy, last, result, value, ready, sdhc, r1, _, ocr, blocks = struct.unpack_from("<BBhIBBBBII", b)
    return dict(busy=busy, last=last, result=result, value=value, sd_ready=ready, sdhc=sdhc,
                r1=r1, ocr=ocr, blocks=blocks, csd=b[20:36])


def run(d, op, args=b"", timeout=10.0):
    d.ctrl_transfer(0x40, OP_START, 0, 0, bytes([op]) + args, 2000)
    end = time.time() + timeout
    while time.time() < end:
        s = status(d)
        if not s["busy"]:
            return s
        time.sleep(0.005)
    sys.exit("operation timed out")


def check(s, what):
    if s["result"] != 0:
        sys.exit(f"{what} failed: {s['result']} ({ERR.get(s['result'], '?')}), value {s['value']:#x}")
    return s


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["upload", "load", "reload", "idcode", "sd-init", "sd-read", "mbr", "sd-close",
                                    "drive", "undrive", "write-test", "launch", "launch-sd",
                                    "launch-file", "key"])
    ap.add_argument("arg", nargs="?")
    ap.add_argument("more", nargs="*", help=argparse.SUPPRESS)
    ap.add_argument("--out")
    ap.add_argument("--count", type=int, default=1, help="write-test: sectors per write (1..7, >1 = multi-block)")
    ap.add_argument("--rw", action="store_true", help="drive: make the drive writable (default read-only)")
    ap.add_argument("--image", default="0,0", metavar="LBA,SECTORS|PATH",
                    help="launch: the disk image on the SD card")
    a = ap.parse_args()
    if a.cmd.startswith("launch"):
        image = ""
        try:
            base, sectors = (int(x, 0) for x in a.image.split(","))
        except ValueError:
            if a.cmd != "launch-file":
                sys.exit("--image: LBA,SECTORS")
            image, base, sectors = a.image, 0, 0
        if not (0 <= base < 1 << 32 and 0 <= sectors < 1 << 28) or (base and not sectors):
            sys.exit("--image: LBA,SECTORS, with at least one sector")
    d = dev()

    if a.cmd == "upload":
        img = open(a.arg, "rb").read()
        if img[:4] != b"T2BS":
            sys.exit("not a slot image (use tools/fs2slot.py)")
        t = time.time()
        check(run(d, OPS["erase"], struct.pack("<I", len(img)), 30), "erase")
        chunk = CHUNK
        for off in range(0, len(img), chunk):
            check(run(d, OPS["write"], struct.pack("<I", off) + img[off:off + chunk]), f"write @{off:#x}")
        print(f"uploaded {len(img)} bytes in {time.time() - t:.1f}s")
    elif a.cmd == "load":
        t = time.time()
        s = check(run(d, OPS["load"], timeout=20), "load")
        print(f"FPGA SRAM loaded in {time.time() - t:.2f}s, status register {s['value']:#010x}")
    elif a.cmd == "launch":
        core = open(a.arg, "rb").read()
        if core[:4] != b"T20C":
            sys.exit("not a core file (use tools/mkcore.py)")
        t = time.time()
        check(run(d, OPS["core-begin"], struct.pack("<I", len(core))), "launch")
        for off in range(0, len(core), CHUNK):
            check(run(d, OPS["core-write"], struct.pack("<I", off) + core[off:off + CHUNK]), f"sending @{off:#x}")
        sent = time.time()
        s = check(run(d, OPS["core-launch"], struct.pack("<II", base, sectors), 30), "launch")
        print(f"sent in {sent - t:.2f}s, launched in {time.time() - sent:.2f}s, status register {s['value']:#010x}")
    elif a.cmd == "launch-sd":
        lba, size = (int(x, 0) for x in a.arg.split(","))
        t = time.time()
        s = check(run(d, OPS["launch-sd"], struct.pack("<IIII", lba, size, base, sectors), 40), "launch")
        print(f"launched in {time.time() - t:.2f}s, status register {s['value']:#010x}")
    elif a.cmd == "launch-file":
        t = time.time()
        s = run(d, OPS["launch-file"], struct.pack("<II", base, sectors) + f"{a.arg}\0{image}\0".encode(), 40)
        if -38 <= s["result"] <= -32:
            sys.exit(f"{(a.arg, image, 'the file for saves')[min(s['value'], 2)]}: {ERR[s['result']]}")
        check(s, "launch")
        print(f"launched in {time.time() - t:.2f}s, status register {s['value']:#010x}")
    elif a.cmd == "key":
        for k in [a.arg, *a.more] if a.arg else []:
            if k not in KEYS and len(k) != 1:
                sys.exit(f"no key {k}")
            s = run(d, OPS["key"], struct.pack("<I", KEYS.index(k) + 1 if k in KEYS else ord(k)), 40)
            if s["result"]:
                sys.exit("the menu isn't there")
        if not a.arg:
            run(d, OPS["key"], bytes(4))
            time.sleep(0.5)
            print("the menu is" + ("" if run(d, OPS["key"], bytes(4))["value"] else " not") + " there")
    elif a.cmd == "reload":
        check(run(d, OPS["reload"]), "reload")
        print("FPGA reloading from its SPI flash")
    elif a.cmd == "idcode":
        s = check(run(d, OPS["idcode"]), "idcode")
        print(f"IDCODE {s['value']:#010x}")
    elif a.cmd == "sd-init":
        t = time.time()
        s = run(d, OPS["sd-init"], struct.pack("<I", int(float(a.arg) * 1e6)) if a.arg else b"")
        print(f"result {s['result']} ({ERR.get(s['result'], 'ok') if s['result'] else 'ok'}) in {time.time() - t:.2f}s")
        print(f"CMD0 R1 {s['r1']:#04x}, OCR {s['ocr']:#010x}, {'SDHC/SDXC' if s['sdhc'] else 'SDSC'}, "
              f"{s['blocks']} blocks = {s['blocks'] * 512 / 1e9:.2f} GB, CSD {s['csd'].hex()}")
    elif a.cmd in ("sd-read", "mbr"):
        lba = 0 if a.cmd == "mbr" else int(a.arg, 0)
        check(run(d, OPS["sd-read"], struct.pack("<I", lba)), "read")
        data = bytes(d.ctrl_transfer(0xC0, OP_DATA, 0, 0, 512, 1000))
        if a.out:
            open(a.out, "wb").write(data)
        if a.cmd == "mbr":
            print("signature", data[510:512].hex())
            for i in range(4):
                e = data[446 + 16 * i:462 + 16 * i]
                typ = e[4]
                start, count = struct.unpack_from("<II", e, 8)
                if typ:
                    print(f"  part {i + 1}: type {typ:#04x}, start {start}, {count} sectors ({count * 512 / 1e6:.1f} MB)")
        else:
            for off in range(0, 512, 16):
                print(f"{off:03x}: {data[off:off + 16].hex(' ')}")
    elif a.cmd == "write-test":
        # Read a sector, write a pattern, read it back, restore, verify.
        lba, n = int(a.arg, 0), a.count
        def rd():
            out = b""
            for k in range(n):
                check(run(d, OPS["sd-read"], struct.pack("<I", lba + k)), "read")
                out += bytes(d.ctrl_transfer(0xC0, OP_DATA, 0, 0, 512, 1000))
            return out
        def wr(b):
            check(run(d, OPS["sd-write"], struct.pack("<I", lba) + b), "write")
        orig = rd()
        pattern = bytes((i * 7 + lba + i // 512) & 0xFF for i in range(512 * n))
        wr(pattern)
        ok = rd() == pattern
        wr(orig)
        restored = rd() == orig
        print(f"sectors {lba}..{lba + n - 1} ({'multi' if n > 1 else 'single'}-block): pattern "
              f"{'OK' if ok else 'MISMATCH'}, original {'restored' if restored else 'NOT RESTORED'}")
        if not restored:
            open(f"sectors_{lba}_orig.bin", "wb").write(orig)
            sys.exit(f"saved original to sectors_{lba}_orig.bin")
    elif a.cmd in ("drive", "undrive"):
        # The board disconnects and comes back with the other identity.
        target = (DRIVE_VID, DRIVE_PID) if a.cmd == "drive" else (VID, PID)
        t = time.time()
        args = bytes([1]) if (a.cmd == "drive" and a.rw) else b""
        d.ctrl_transfer(0x40, OP_START, 0, 0, bytes([OPS[a.cmd]]) + args, 2000)
        try:
            while True:
                s = status(d)
                if not s["busy"]:
                    check(s, a.cmd)  # failed before switching
                    break
                time.sleep(0.02)
        except usb.core.USBError:
            pass  # disconnected: switching
        n = wait_for(*target)
        try:
            s = status(n)
        except usb.core.USBError as e:
            if e.errno == 13:
                print("switched; no permission to query the new device "
                      "(install tools/60-tang20k.rules for undrive/status as a user)")
                return
            raise
        print(f"{'drive mode' if a.cmd == 'drive' else 'debugger mode'} after {time.time() - t:.1f}s"
              + (f": {s['blocks']} blocks ({s['blocks'] * 512 / 1e9:.1f} GB)" if a.cmd == "drive" else ""))
    elif a.cmd == "sd-close":
        check(run(d, OPS["sd-close"]), "close")


if __name__ == "__main__":
    main()
