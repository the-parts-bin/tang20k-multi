#!/usr/bin/env python3
"""Files onto the PC's disk (the SD card) while it runs: the computer's side
of XFER.COM (tools/xfer/xfer.asm), through the board's USB serial port.

Start XFER on the PC (it waits), then:

    xfer.py put FILE_OR_DIR... [--to DOSDIR]    copy (directories with all
                                                 below them)
    xfer.py mkdir DOSDIR...
    xfer.py quit                                 end XFER on the PC
options: --port (default $XFER_PORT or /dev/ttyUSB1), --rate 0-6 (as
XFER's: 6, 3000000 baud, by default; give XFER the same), --timeout
seconds to wait for an answer (default 2; the simulation needs more).

Names on the PC are DOS's: each part of a path 8.3, upper case (others
are refused before anything is sent). Files keep their modification time.
"""

import argparse
import os
import random
import sys
import termios
import time

RATES = [115200, 230400, 460800, 921600, 1500000, 2000000, 3000000]
CHUNK = 4096
TRIES = 10


def dos_part(name):
    """name as a DOS 8.3 name (upper case), or None"""
    base, dot, ext = name.upper().partition(".")
    ok = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-!#$%&'()@^`{}~")
    if not 1 <= len(base) <= 8 or len(ext) > 3 or "." in ext:
        return None
    if not set(base) <= ok or not set(ext) <= ok:
        return None
    return base + (dot + ext if ext else "")


def dos_time(t):
    lt = time.localtime(t)
    tm = (lt.tm_hour << 11) | (lt.tm_min << 5) | (lt.tm_sec // 2)
    dt = (max(lt.tm_year - 1980, 0) << 9) | (lt.tm_mon << 5) | lt.tm_mday
    return tm.to_bytes(2, "little") + dt.to_bytes(2, "little")


class Link:
    def __init__(self, port, rate, timeout):
        self.fd = os.open(port, os.O_RDWR | os.O_NOCTTY)
        attr = termios.tcgetattr(self.fd)
        attr[0] = 0                                 # iflag
        attr[1] = 0                                 # oflag
        attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
        attr[3] = 0                                 # lflag
        speed = getattr(termios, f"B{RATES[rate]}")
        attr[4] = attr[5] = speed
        attr[6][termios.VMIN] = 0
        attr[6][termios.VTIME] = 0
        termios.tcsetattr(self.fd, termios.TCSANOW, attr)
        self.timeout = timeout
        self.seq = random.randrange(256)
        self.drain()

    def drain(self):
        while self.read_some(0.05):
            pass

    def read_some(self, wait):
        import select
        r, _, _ = select.select([self.fd], [], [], wait)
        return os.read(self.fd, 4096) if r else b""

    def frame(self, kind, payload=b""):
        """Sends a frame until it is done; returns the DOS error code if it
        failed there, else None"""
        self.seq = (self.seq + 1) & 0xFF
        body = bytes([self.seq, ord(kind)]) + len(payload).to_bytes(2, "little") + payload
        s = 0
        for b in body:
            s = ((s << 1) | (s >> 15)) & 0xFFFF
            s = (s + b) & 0xFFFF
        data = b"\x55\xaa" + body + s.to_bytes(2, "little")
        # (F5h starts the link's escapes, for tools/remote: doubled, it is
        # one F5h for the PC)
        data = data.replace(b"\xf5", b"\xf5\xf5")
        for _ in range(TRIES):
            os.write(self.fd, data)
            ans = self.answer()
            if ans is None or ans[0] == ord("N"):
                continue
            if ans[0] == ord("K"):
                return None
            return ans[1]                           # 'E', the DOS error
        raise SystemExit(f"xfer: no answer from XFER (is it running at {kind!r}?)")

    def answer(self):
        """The answer to the frame just sent, or None (none came in time)"""
        buf = b""
        end = time.monotonic() + self.timeout
        while time.monotonic() < end:
            buf += self.read_some(min(0.1, max(0.0, end - time.monotonic())))
            # (other bytes, port E9h's, may come before it)
            for i in range(len(buf) - 1):
                c, v = buf[i], buf[i + 1]
                if c in b"KN" and v == self.seq or c == ord("E"):
                    return bytes([c, v])
        return None


def error(code):
    names = {2: "file not found", 3: "path not found", 4: "too many open files",
             5: "access denied", 0x27: "disk full"}
    return f"DOS error {code}" + (f" ({names[code]})" if code in names else "")


def plan(srcs, to):
    """(local file, DOS path) for each file to send"""
    out = []
    bad = []

    def add(local, parts):
        dparts = [dos_part(p) for p in parts]
        if None in dparts:
            bad.append(local)
        else:
            out.append((local, "\\".join(([to] if to else []) + dparts)))

    for src in srcs:
        src = src.rstrip("/")
        if os.path.isdir(src):
            top = os.path.basename(src)
            for root, dirs, files in os.walk(src):
                dirs.sort()
                rel = os.path.relpath(root, src)
                rparts = [] if rel == "." else rel.split(os.sep)
                for f in sorted(files):
                    add(os.path.join(root, f), [top] + rparts + [f])
        else:
            add(src, [os.path.basename(src)])
    if bad:
        raise SystemExit("xfer: not DOS 8.3 names (rename them first):\n  " + "\n  ".join(bad))
    return out


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("cmd", choices=["put", "mkdir", "quit"])
    ap.add_argument("args", nargs="*")
    ap.add_argument("--to", default="")
    ap.add_argument("--port", default=os.environ.get("XFER_PORT", "/dev/ttyUSB1"))
    ap.add_argument("--rate", type=int, default=6, choices=range(7))
    ap.add_argument("--timeout", type=float, default=2.0)
    a = ap.parse_args(argv)
    to = a.to.strip("\\/").replace("/", "\\").upper()

    files = plan(a.args, to) if a.cmd == "put" else []
    link = Link(a.port, a.rate, a.timeout)
    if link.frame("P") is not None:
        raise SystemExit("xfer: XFER answered the ping with an error")

    if a.cmd == "quit":
        link.frame("Q")
        return 0
    if a.cmd == "mkdir":
        for d in a.args:
            link.frame("M", d.replace("/", "\\").upper().encode())
        return 0

    total = 0
    t0 = time.monotonic()
    for local, dos in files:
        size = os.path.getsize(local)
        print(f"{local} -> {dos} ({size} bytes)", flush=True)
        e = link.frame("O", dos.encode())
        if e is not None:
            raise SystemExit(f"xfer: {dos}: {error(e)}")
        with open(local, "rb") as f:
            while True:
                chunk = f.read(CHUNK)
                if not chunk:
                    break
                e = link.frame("D", chunk)
                if e is not None:
                    raise SystemExit(f"xfer: {dos}: {error(e)}")
                total += len(chunk)
        link.frame("C", dos_time(os.path.getmtime(local)))
    dt = time.monotonic() - t0
    if files:
        print(f"{len(files)} files, {total} bytes in {dt:.1f} s ({total / max(dt, 1e-6) / 1024:.0f} KB/s)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
