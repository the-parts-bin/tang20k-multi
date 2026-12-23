#!/usr/bin/env python3
"""One SD card for two machines: this PC's DOS disk, made bigger, and the
m20's files (a RISC-V computer for the same board) in an exFAT partition.

    mkcard.py OUT.img --backup DOS.img --m20 DIR --sdimg PROGRAM
              [--dos-mb 500] [--heads 255] [--card-sectors N]

--backup: what `sdwrite.py --backup` read off the card: its files, their
dates and attributes, the boot sector's code and the MBR's go into the new
DOS partition. --m20: the card's file tree (m20-system's sdcard/out/card);
--sdimg: its core/tools/sdimg/build/sdimg, which makes the exFAT volume.
The card's size comes from DOS.img.sectors, which sdwrite.py wrote.

The layout:

  sector 0    the MBR. Slot 1: the m20's partition, type 07. Slot 2: the
              DOS partition, type 06, active. The m20 mounts the first FAT
              or exFAT volume the table lists, so its own must come first;
              the MBR here boots the active entry in any slot, and DOS
              passes over type 07.
  sector 63   the DOS partition, first on the card for the BIOS's CHS
              addressing, up to a cylinder's end (--dos-mb rounded up)
  4 MB on     the m20's partition, from the next multiple of 4 MB to the
              end of the card

OUT.img is as big as the card but sparse; OUT.img.map lists the sectors
that matter, and sdwrite.py writes only those. Everything is read back from
the image and compared with its source before OUT.img gets its name.
"""

import argparse
import hashlib
import os
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "dosimg"))
import mkdosimg  # noqa: E402

SECTOR, SPT = 512, 63
ALIGN = 8192              # sectors: 4 MB, an SD card's erase block
SDIMG_START = 8192        # where sdimg puts its partition


class Error(Exception):
    pass


class Fat16:
    """A FAT16 volume's files, read from an image"""

    def __init__(self, f, first):
        self.f, self.first = f, first
        b = self.boot = self.sectors(0, 1)
        (size, self.spc, self.reserved, self.nfats, self.root_entries, small, self.media,
         self.fat_secs, self.spt, self.heads, self.hidden, big) = struct.unpack("<HBHBHHBHHHII", b[11:36])
        if b[510:512] != b"\x55\xaa" or size != SECTOR or not self.spc or not self.fat_secs:
            raise Error("the DOS partition has no FAT16 boot sector")
        self.total = small or big
        self.root = self.reserved + self.nfats * self.fat_secs
        self.data = self.root + self.root_entries * 32 // SECTOR
        self.clusters = (self.total - self.data) // self.spc
        if not 4085 <= self.clusters <= 65524:
            raise Error(f"{self.clusters} clusters: not a FAT16 volume")
        fats = [self.sectors(self.reserved + k * self.fat_secs, self.fat_secs) for k in range(self.nfats)]
        if any(x != fats[0] for x in fats):
            raise Error("the two copies of the FAT differ: run CHKDSK or SCANDISK in DOS first")
        self.fat = struct.unpack(f"<{self.fat_secs * 256}H", fats[0])
        self.used = {}

    def sectors(self, lba, n):
        self.f.seek((self.first + lba) * SECTOR)
        d = self.f.read(n * SECTOR)
        if len(d) != n * SECTOR:
            raise Error("the image ends inside the DOS partition")
        return d

    def chain(self, first, path):
        d, c = [], first
        while c < 0xFFF8:
            if not 2 <= c < self.clusters + 2:
                raise Error(f"{path}: its cluster chain is broken: run SCANDISK in DOS first")
            if c in self.used:
                raise Error(f"{path}: shares a cluster with {self.used[c]}: run SCANDISK in DOS first")
            self.used[c] = path
            d.append(self.sectors(self.data + (c - 2) * self.spc, self.spc))
            c = self.fat[c]
        return b"".join(d)

    def nodes(self, raw=None, path=""):
        """mkdosimg's nodes of a directory, with the entries' own dates and
        attributes"""
        if raw is None:
            raw = self.sectors(self.root, self.data - self.root)
        out = []
        for i in range(0, len(raw), 32):
            e = raw[i:i + 32]
            if e[0] == 0:
                break
            name, attr = e[:11], e[11]
            if e[0] == 0xE5 or name[:1] == b".":
                continue
            tm, dt, first, size = struct.unpack("<HHHI", e[22:32])
            p = path + "\\" + name[:8].decode("cp437").strip() + (
                "." + name[8:].decode("cp437").strip() if name[8:].strip() else "")
            if attr & 0x3F == 0x0F:         # a long name's part (Windows, Linux): DOS has the short one
                continue
            if attr & 0x10:
                out.append(("dir", name, self.nodes(self.chain(first, p), p), (dt, tm), attr))
            else:
                d = self.chain(first, p) if first else b""
                if len(d) < size:
                    raise Error(f"{p}: shorter than its directory entry says: run SCANDISK in DOS first")
                out.append(("file", name, d[:size], (dt, tm), attr))
        return out


def flat(nodes, path=""):
    """{path: (kind, sha256, size, date and time, attributes)}"""
    out = {}
    for kind, name, content, when, attr in nodes:
        p = path + "\\" + name.decode("cp437")
        if kind == "dir":
            out[p] = ("dir", None, 0, when, attr)
            out.update(flat(content, p))
        else:
            out[p] = ("file", hashlib.sha256(content).hexdigest(), len(content), when, attr)
    return out


def entry(active, kind, first, count):
    last = first + count - 1
    return (bytes([0x80 if active else 0]) + mkdosimg.chs(first) + bytes([kind]) + mkdosimg.chs(last)
            + struct.pack("<II", first, count))


def data_extents(f):
    """The (offset, length) of a sparse file's written parts, in bytes (moves
    the descriptor: os.pread for the data, not f.read)"""
    end = os.fstat(f.fileno()).st_size
    pos = 0
    while pos < end:
        try:
            a = os.lseek(f.fileno(), pos, os.SEEK_DATA)
        except OSError:                     # ENXIO: only a hole is left
            return
        b = os.lseek(f.fileno(), a, os.SEEK_HOLE)
        yield a, b - a
        pos = b


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("out")
    ap.add_argument("--backup", required=True)
    ap.add_argument("--m20", required=True, metavar="DIR")
    ap.add_argument("--sdimg", required=True)
    ap.add_argument("--dos-mb", type=int, default=500)
    ap.add_argument("--heads", type=int, default=255, help="the BIOS's heads for this card")
    ap.add_argument("--card-sectors", type=int)
    a = ap.parse_args()

    if os.path.exists(a.out):
        raise Error(f"{a.out} is there already")
    card = a.card_sectors or int(open(a.backup + ".sectors").read())
    mkdosimg.HEADS = a.heads

    # The DOS partition: its files from the backup
    with open(a.backup, "rb") as f:
        mbr = f.read(SECTOR)
        dos = [struct.unpack("<II", mbr[454 + 16 * i:462 + 16 * i]) for i in range(4)
               if mbr[450 + 16 * i] in (4, 6, 0xE)]
        if mbr[510:512] != b"\x55\xaa" or len(dos) != 1:
            raise Error(f"{a.backup}: not one DOS partition in its table")
        old = Fat16(f, dos[0][0])
        nodes = old.nodes()
    # The boot files keep their places at the front; a volume label goes
    # after the files (MS-DOS's boot sector wants IO.SYS first)
    nodes.sort(key=lambda n: bool(n[4] & 0x08))
    source = flat(nodes)

    cylinder = a.heads * SPT
    end = -(-a.dos_mb * 2048 // cylinder) * cylinder
    if end > 1024 * cylinder:
        raise Error(f"{a.dos_mb} MB is past the BIOS's 1024 cylinders")
    size = end - SPT
    start = -(-end // ALIGN) * ALIGN
    m20_mb = (card - start + SDIMG_START) // 2048
    if m20_mb < 64:
        raise Error("no room for the m20's partition")
    for spc in (4, 8, 16, 32, 64):
        try:
            vol, desc = mkdosimg.fat_volume(size, spc, old.root_entries, 0xF8, SPT, a.heads, SPT, 0x80,
                                            False, old.boot, nodes)
            break
        except ValueError as e:
            if "cluster count" not in str(e):
                raise Error(str(e))
    else:
        raise Error(f"{a.dos_mb} MB is out of FAT16's range")

    tmp, part = a.out + ".m20", a.out + ".part"
    try:
        # The m20's partition, made by the m20's own FatFs
        subprocess.run([a.sdimg, tmp, str(m20_mb), a.m20, "M20"], check=True, stdout=subprocess.DEVNULL)
        with open(tmp, "rb") as m, open(part, "w+b") as f:
            m.seek(454)
            first, count = struct.unpack("<II", m.read(8))
            if first != SDIMG_START or start + count > card:
                raise Error("sdimg made another layout than expected")
            f.truncate(card * SECTOR)
            f.write(mbr[:446] + entry(False, 7, start, count) + entry(True, 6, SPT, size)
                    + bytes(32) + b"\x55\xaa")
            extents = [(0, 1)]

            f.seek(SPT * SECTOR)
            f.write(vol)
            f.flush()
            new = Fat16(f, SPT)
            if flat(new.nodes()) != source:
                raise Error("the new DOS partition's files differ from the backup's")
            extents.append((SPT, new.data + (max(new.used) - 1) * new.spc))

            shift = (start - SDIMG_START) * SECTOR
            for pos, n in data_extents(m):
                n += pos - max(pos, first * SECTOR)
                pos = max(pos, first * SECTOR)
                if n <= 0:
                    continue
                lo, hi = pos // SECTOR, -(-(pos + n) // SECTOR)
                extents.append((lo + (start - SDIMG_START), hi - lo))
                while n:
                    d = os.pread(m.fileno(), min(n, 1 << 22), pos)
                    if os.pwrite(f.fileno(), d, pos + shift) != len(d):
                        raise Error("couldn't write the image")
                    if os.pread(f.fileno(), len(d), pos + shift) != d:
                        raise Error("the m20's partition reads back differently")
                    pos += len(d)
                    n -= len(d)
        with open(a.out + ".map", "w") as f:
            f.write("# The sectors of the image that matter (first, count): mkcard.py, for sdwrite.py\n")
            f.writelines(f"{lo} {n}\n" for lo, n in extents)
        os.rename(part, a.out)
    finally:
        for p in (tmp, part):
            if os.path.exists(p):
                os.remove(p)

    files = sum(1 for v in source.values() if v[0] == "file")
    print(f"{a.out}: {card} sectors, {sum(n for _, n in extents) / 2048:.0f} MB of them to write\n"
          f"  slot 1: exFAT, the m20's, sectors {start}-{start + count - 1} ({count / 2048:.0f} MB)\n"
          f"  slot 2: DOS, active, sectors {SPT}-{end - 1} ({size / 2048:.0f} MB, "
          f"{end // cylinder} cylinders of {a.heads} x {SPT})\n"
          f"    {desc}; {files} files, the same as the backup's")


if __name__ == "__main__":
    try:
        main()
    except (Error, OSError, subprocess.CalledProcessError) as e:
        print(f"mkcard: {e}", file=sys.stderr)
        sys.exit(1)
