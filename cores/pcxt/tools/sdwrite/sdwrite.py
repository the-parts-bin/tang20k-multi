#!/usr/bin/env python3
"""The board's SD card from the computer, without a card reader: loads the
writer's bitstream (impl/pnr/sdwrite.fs, built by build.sh) into the FPGA,
reads or writes the card through the board's USB serial port, then loads the
PC's bitstream again.

    sdwrite.py [IMAGE]          write IMAGE (default ../dosimg/out/freedos.img)
    sdwrite.py --info           the card's size and partition table
    sdwrite.py --backup OUT [--like IMAGE]
                                the card from its first sector to the end of
                                its DOS partition, into OUT

Writing: the image goes to the card from its first sector, as dd would write
it. In pieces of 4 KB: the card's piece is read first and only written if it
differs (a new card is mostly empty, as most of the image is), and each
piece written is read back and compared (CRC-32). So an interrupted run
carries on when started again. The first sector, with the partition table,
goes last. With IMAGE.map beside it (mkcard.py makes both), only the sectors
the map lists are written: the rest is free space. If the card has a
partition the image's table doesn't (the m20's, or a DOS partition of
another size), nothing is written without --replace-table.

Backup: pieces that --like's image (the one the card was written from) has
already are only compared, not sent. OUT.part until it is complete; started
again, it carries on from there. OUT.sectors gets the card's size.

options: --port (default $XFER_PORT or /dev/ttyUSB1), --rate 0-6 (the
transfer rate: 0 115200 ... 3 921600 (default) ... 6 3000000 baud),
--no-load (the writer is running already: the simulation, or a second
run), --no-restore (leave the writer running), --timeout seconds.
"""

import argparse
import os
import struct
import subprocess
import sys
import termios
import time
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
RATES = [115200, 230400, 460800, 921600, 1500000, 2000000, 3000000]
PIECE = 8                     # sectors
TRIES = 5


class Error(Exception):
    pass


class Link:
    def __init__(self, port, timeout):
        self.fd = os.open(port, os.O_RDWR | os.O_NOCTTY)
        self.timeout = timeout
        self.speed(0)

    def speed(self, rate):
        attr = termios.tcgetattr(self.fd)
        attr[0] = 0
        attr[1] = 0
        attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
        attr[3] = 0
        attr[4] = attr[5] = getattr(termios, f"B{RATES[rate]}")
        attr[6][termios.VMIN] = 0
        attr[6][termios.VTIME] = 1
        termios.tcsetattr(self.fd, termios.TCSANOW, attr)

    def flush(self):
        termios.tcflush(self.fd, termios.TCIOFLUSH)

    def send(self, data):
        # (F5h starts serial_link's escapes: doubled, it is one F5h)
        data = data.replace(b"\xf5", b"\xf5\xf5")
        while data:
            n = os.write(self.fd, data)
            data = data[n:]

    def read(self, n):
        got = b""
        end = time.monotonic() + self.timeout
        while len(got) < n:
            more = os.read(self.fd, n - len(got))
            if more:
                got += more
            elif time.monotonic() > end:
                raise Error(f"no answer (got {got.hex() or 'nothing'})")
        return got

    def reply(self):
        """'K' or an error"""
        c = self.read(1)
        if c == b"K":
            return
        if c == b"E":
            code = self.read(1)[0]
            raise Error({1: "the data arrived damaged", 2: "the card failed",
                         3: "bad sector count"}.get(code, f"error {code}"))
        raise Error(f"unexpected answer {c.hex()}")

    # The writer's commands (sd_writer.sv)
    def info(self):
        self.send(b"I")
        r = self.read(6)
        if r[0:1] != b"I":
            raise Error(f"unexpected answer {r.hex()}")
        return r[1] != 0, struct.unpack("<I", r[2:6])[0]

    def rate(self, rate):
        self.send(b"B" + bytes([rate]))
        if self.read(1) != b"B":
            raise Error("the rate wasn't taken")
        time.sleep(0.05)
        self.speed(rate)
        time.sleep(0.05)

    def crc(self, lba, n):
        self.send(b"R" + struct.pack("<IB", lba, n))
        self.reply()
        return struct.unpack("<I", self.read(4))[0]

    def data(self, lba, n):
        self.send(b"D" + struct.pack("<IB", lba, n))
        self.reply()
        d = self.read(n * 512)
        if struct.unpack("<I", self.read(4))[0] != zlib.crc32(d):
            raise Error("the data arrived damaged")
        return d

    def write(self, lba, data):
        self.send(b"W" + struct.pack("<IB", lba, len(data) // 512) + data
                  + struct.pack("<I", zlib.crc32(data)))
        self.reply()


def resync(link):
    """After a lost byte: let the writer drop its command and go back to
    115200 baud (it does after 3 s without a command), then start again."""
    time.sleep(3.5)
    link.speed(0)
    link.flush()
    link.send(bytes(8))         # (the end of an escape cut short; else ignored)


def loader(fs):
    r = subprocess.run(["openFPGALoader", "-b", "tangnano20k", fs])
    if r.returncode:
        raise Error(f"openFPGALoader couldn't load {fs}")


def start(link, rate):
    for attempt in range(3):
        try:
            link.speed(0)
            link.flush()
            ok, sectors = link.info()
            if rate:
                link.rate(rate)
                ok, sectors = link.info()
            return ok, sectors
        except Error as e:
            print(f"  ({e}; trying again)")
            resync(link)
    raise Error("the writer doesn't answer")


def retry(link, rate, lba, n, f):
    """f(), again from a fresh start after an error"""
    for attempt in range(TRIES):
        try:
            return f()
        except Error as e:
            print(f"\n  sectors {lba}-{lba + n - 1}: {e}; again")
            resync(link)
            start(link, rate)
    raise Error(f"sectors {lba}-{lba + n - 1}: given up after {TRIES} tries")


def table(sector):
    """[(slot, active, type, first sector, sectors)] of a partition table"""
    if sector[510:512] != b"\x55\xaa":
        return []
    t = []
    for i in range(4):
        e = sector[446 + 16 * i:462 + 16 * i]
        first, count = struct.unpack("<II", e[8:])
        if e[4] and count:
            t.append((i + 1, bool(e[0] & 0x80), e[4], first, count))
    return t


def describe(t):
    names = {1: "FAT12", 4: "FAT16", 6: "FAT16", 0xE: "FAT16 (LBA)", 7: "exFAT/NTFS",
             0xB: "FAT32", 0xC: "FAT32 (LBA)"}
    if not t:
        print("  no partition table")
    for slot, active, kind, first, count in t:
        print(f"  slot {slot}: type {kind:02x} {names.get(kind, '?'):12} sectors {first}-{first + count - 1} "
              f"({count / 2048:.0f} MB){', active' if active else ''}")


def progress(i, total, t0, text):
    if i % 64 == 0 or i == total:
        t = time.monotonic() - t0
        left = f", {t / i * (total - i) / 60:.0f} min left" if i and t > 5 else ""
        print(f"\r  {i * 100 // max(total, 1):3d}%  {text}{left}    ", end="", flush=True)


def backup(link, rate, sectors, out, like):
    if os.path.exists(out):
        raise Error(f"{out} is there already")
    t = table(retry(link, rate, 0, 1, lambda: link.data(0, 1)))
    describe(t)
    dos = [p for p in t if p[2] in (1, 4, 6, 0xE)]
    if len(dos) != 1:
        raise Error(f"{len(dos)} DOS partitions on the card, not one")
    end = dos[0][3] + dos[0][4]
    if end > sectors:
        raise Error("the DOS partition ends past the card")
    part = out + ".part"
    known = [open(p, "rb") for p in (part, like) if p and os.path.exists(p)]
    if like and not os.path.exists(like):
        raise Error(f"{like}: not found")
    print(f"reading {end} sectors ({end / 2048:.0f} MB) at {RATES[rate]} baud")
    t0 = time.monotonic()
    sent = same = 0
    pieces = range(0, end, PIECE)
    with open(part, "r+b" if os.path.exists(part) else "w+b") as f:
        for i, lba in enumerate(pieces):
            n = min(PIECE, end - lba)
            crc = retry(link, rate, lba, n, lambda: link.crc(lba, n))
            d = None
            for k in known:
                k.seek(lba * 512)
                c = k.read(n * 512)
                if len(c) == n * 512 and zlib.crc32(c) == crc:
                    d = c
                    break
            if d is None and zlib.crc32(bytes(n * 512)) == crc:
                d = bytes(n * 512)
            if d is None:
                d = retry(link, rate, lba, n, lambda: link.data(lba, n))
                if zlib.crc32(d) != crc:
                    raise Error(f"sectors {lba}-{lba + n - 1} read differently twice")
                sent += 1
            else:
                same += 1
            f.seek(lba * 512)
            f.write(d)
            progress(i + 1, len(pieces), t0, f"{sent} pieces sent, {same} known")
        f.truncate(end * 512)
        f.flush()
        os.fsync(f.fileno())
    with open(out + ".sectors", "w") as f:
        f.write(f"{sectors}\n")
    os.rename(part, out)
    print(f"\n{out}: done in {time.monotonic() - t0:.0f} s, every piece checked (CRC-32)")


def read_map(path, sectors):
    """The extents [(first sector, count)] of IMAGE.map, or the whole image"""
    if not os.path.exists(path):
        return [(0, sectors)]
    ext = []
    for line in open(path):
        line = line.split("#")[0].split()
        if line:
            ext.append((int(line[0]), int(line[1])))
    if any(a < 0 or n <= 0 or a + n > sectors for a, n in ext):
        raise Error(f"{path} doesn't fit its image")
    return ext


def write_image(link, rate, sectors, image, replace):
    size = os.path.getsize(image)
    total = (size + 511) // 512
    if total > sectors:
        raise Error("the image is bigger than the card")
    extents = read_map(image + ".map", total)
    with open(image, "rb") as f:
        def piece(lba, n):
            f.seek(lba * 512)
            return f.read(n * 512).ljust(n * 512, b"\0")

        first = any(a == 0 for a, n in extents)
        if first:
            have = table(retry(link, rate, 0, 1, lambda: link.data(0, 1)))
            new = table(piece(0, 1))
            print("the card's partitions:")
            describe(have)
            print("the image's:")
            describe(new)
            lost = [p for p in have if p[2:] not in [q[2:] for q in new]]
            if lost and not replace:
                raise Error("the image's table would drop partitions the card has "
                            f"(slot {', '.join(str(p[0]) for p in lost)}); nothing written. "
                            "--replace-table if that is what you want")
        # The first sector last: until then the card keeps its old table
        pieces = [(lba, min(PIECE, a + n - lba)) for a, n in extents for lba in range(a, a + n, PIECE)]
        if first:
            pieces = ([(1, n - 1) if lba == 0 else (lba, n) for lba, n in pieces if (lba, n) != (0, 1)]
                      + [(0, 1)])
        mb = sum(n for _, n in pieces) / 2048
        print(f"writing {mb:.0f} MB at {RATES[rate]} baud")
        t0 = time.monotonic()
        written = same = 0
        for i, (lba, n) in enumerate(pieces):
            d = piece(lba, n)
            want = zlib.crc32(d)

            def put():
                nonlocal written, same
                if link.crc(lba, n) == want:
                    same += 1
                    return
                link.write(lba, d)
                if link.crc(lba, n) != want:
                    raise Error("read back differently")
                written += 1
            retry(link, rate, lba, n, put)
            progress(i + 1, len(pieces), t0, f"{written} pieces written, {same} already right")
    print(f"\ndone in {time.monotonic() - t0:.0f} s: every piece reads back as the image has it")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("image", nargs="?", default=os.path.join(HERE, "..", "dosimg", "out", "freedos.img"))
    ap.add_argument("--info", action="store_true")
    ap.add_argument("--backup", metavar="OUT")
    ap.add_argument("--like", metavar="IMAGE")
    ap.add_argument("--replace-table", action="store_true")
    ap.add_argument("--port", default=os.environ.get("XFER_PORT", "/dev/ttyUSB1"))
    ap.add_argument("--rate", type=int, default=3, choices=range(7))
    ap.add_argument("--no-load", action="store_true")
    ap.add_argument("--no-restore", action="store_true")
    ap.add_argument("--timeout", type=float, default=2)
    a = ap.parse_args()

    if not (a.info or a.backup) and not os.path.exists(a.image):
        raise Error(f"{a.image}: not found")
    if not a.no_load:
        loader(os.path.join(HERE, "impl", "pnr", "sdwrite.fs"))
        time.sleep(0.5)
    try:
        link = Link(a.port, a.timeout)
        ok, sectors = start(link, a.rate)
        if not ok:
            raise Error("no card, or the card didn't initialise (is it in the slot?)")
        print(f"card: {sectors} sectors ({sectors / 2048:.0f} MB)")
        if a.info:
            describe(table(retry(link, a.rate, 0, 1, lambda: link.data(0, 1))))
        elif a.backup:
            backup(link, a.rate, sectors, a.backup, a.like)
        else:
            write_image(link, a.rate, sectors, a.image, a.replace_table)
    finally:
        if not a.no_load and not a.no_restore:
            print("loading the PC's bitstream again")
            loader(os.path.join(ROOT, "impl", "pnr", "pcxt.fs"))


if __name__ == "__main__":
    try:
        main()
    except (Error, OSError) as e:
        print(f"\nsdwrite: {e}", file=sys.stderr)
        sys.exit(1)
