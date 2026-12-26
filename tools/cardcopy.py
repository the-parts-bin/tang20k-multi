#!/usr/bin/env python3
"""Copies files to the SD card so that each is in one piece, which is what the cores need.

    cardcopy.py copy images/md ~/games/*.md      through the board, which is
                                                 switched to drive mode and back
    cardcopy.py check                            lists the files in several pieces
    cardcopy.py mend                             writes those anew

A directory among the sources stands for the files in it. Files that are
already on the card, with the same size and date, are left alone, so a copy that
was interrupted can be started again.

With a card reader: --card DIR is where the card is mounted, for copy, and for
mend with the files' names. Seeing where files lie takes the right to read the
device, which on most systems only root has: "sudo cardcopy.py check /dev/sdX"
(an image file works too). Without that right, copy guesses, says so and doesn't check.

Linux fills the gaps that deleted files left before it uses the free space
behind them. So while this copies, a file without contents occupies the gaps."""
import argparse
import contextlib
import os
import re
import shutil
import signal
import struct
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
GAPS, PART = ".cardcopy-gaps", ".cardcopy-part"
GAPS_SIZE = 4 << 30
NAME_MAX = 100  # bytes; the menu leaves longer ones out (XF_NAME_MAX)


# --- Where files are: exFAT, read from the raw card -------------------------

class Damaged(Exception):
    pass


class Exfat:
    """read(lba, count) gives sectors of the card, or of the partition alone."""

    def __init__(self, read):
        self.read, start = read, 0
        b = read(0, 1)
        if b[3:11] != b"EXFAT   ":
            for i in range(4):
                e = b[446 + 16 * i:462 + 16 * i]
                if b[510:] == b"\x55\xaa" and e[4] == 7:
                    start = struct.unpack_from("<I", e, 8)[0]
                    b = read(start, 1)
                    if b[3:11] == b"EXFAT   ":
                        break
            else:
                raise Damaged("no exFAT partition")
        fat, _, heap, self.clusters, self.root = struct.unpack_from("<5I", b, 80)
        if b[108] != 9 or b[109] > 16 or not self.clusters:
            raise Damaged("not an exFAT filesystem of 512-byte sectors")
        self.fat, self.heap, self.per = start + fat, start + heap, 1 << b[109]
        self.cluster = 512 * self.per
        self.fats = {}
        self.bitmap = None

    def next(self, c):
        s = c // 128
        if s not in self.fats:
            self.fats[s] = struct.unpack("<128I", self.read(self.fat + s, 1))
        return self.fats[s][c % 128]

    def chain(self, first, size, contiguous):
        """[(first cluster, clusters)...]; size None: as far as the FAT says."""
        n = None if size is None else -(-size // self.cluster)
        if n == 0:
            return []
        if contiguous:
            if not 2 <= first <= first + n <= self.clusters + 2:
                raise Damaged("a file outside the card")
            return [(first, n)]
        out, c, seen = [], first, 0
        while seen != n and not (n is None and c >= 0xFFFFFFF8):
            if not 2 <= c < self.clusters + 2 or seen > self.clusters:
                raise Damaged("a broken cluster chain")
            if out and sum(out[-1]) == c:
                out[-1] = out[-1][0], out[-1][1] + 1
            else:
                out.append((c, 1))
            seen += 1
            c = self.next(c)
        return out

    def sectors(self, pieces):
        for c, n in pieces:
            for s in range((c - 2) * self.per, (c - 2 + n) * self.per):
                yield self.read(self.heap + s, 1)

    def entries(self, pieces):
        """(name, directory?, first cluster, size, contiguous?)"""
        group, left = b"", 0
        for sec in self.sectors(pieces):
            for i in range(0, 512, 32):
                e = sec[i:i + 32]
                if left:
                    group += e
                    left -= 1
                    if not left and group[32] == 0xC0:
                        flags, length = group[33], group[35]
                        first, size = struct.unpack_from("<IQ", group, 52)
                        name = b"".join(group[k + 2:k + 32] for k in range(64, len(group), 32) if group[k] == 0xC1)
                        yield (name[:2 * length].decode("utf-16-le", "replace"), bool(group[4] & 16), first, size,
                               bool(flags & 2))
                elif e[0] == 0:
                    return
                elif e[0] == 0x85:
                    group, left = e, e[1]
                elif e[0] == 0x81 and not e[1] & 1:
                    self.bitmap = struct.unpack_from("<IQ", e, 20)

    def walk(self, pieces=None, path=""):
        """(path, size, pieces) of every file."""
        subs = []
        for name, is_dir, first, size, contiguous in self.entries(pieces or self.chain(self.root, None, False)):
            p = self.chain(first, size, contiguous)
            if not is_dir:
                yield path + name, size, p
            elif p:
                subs.append((p, path + name + "/"))
        for p, name in subs:
            yield from self.walk(p, name)

    def free(self):
        """The lengths of the free areas, in clusters, in order; the last one ends the card."""
        for _ in self.entries(self.chain(self.root, None, False)):
            pass
        if not self.bitmap:
            raise Damaged("no list of free clusters")
        first, size = self.bitmap
        data = b"".join(self.sectors(self.chain(first, size, False)))[:size]
        bits = "".join(f"{b:08b}"[::-1] for b in data)[:self.clusters]
        return [len(x) for x in bits.split("1") if x] + ([] if bits.endswith("0") else [0])


def file_reader(path):
    fd = os.open(path, os.O_RDONLY)

    def read(lba, count):
        b = os.pread(fd, 512 * count, 512 * lba)
        if len(b) != 512 * count:
            raise Damaged(f"{path} ends before sector {lba + count}")
        return b
    return read


@contextlib.contextmanager
def board_reader():
    sys.path.insert(0, HERE)
    import tang20k_ops as ops
    d = ops.dev()

    def read(lba, count):
        out = b""
        for s in range(lba, lba + count):
            ops.check(ops.run(d, ops.OPS["sd-read"], struct.pack("<I", s)), "read")
            out += bytes(d.ctrl_transfer(0xC0, ops.OP_DATA, 0, 0, 512, 1000))
        return out
    # Given back at the end: until then the menu can't have the card
    try:
        ops.check(ops.run(d, ops.OPS["sd-init"]), "the SD card")
        yield read
    finally:
        ops.run(d, ops.OPS["sd-close"])


def split_files(read, talk=True):
    fs = Exfat(read)
    files = [f for f in fs.walk() if f[0] not in (GAPS, PART)]
    split = [(p, len(x)) for p, _, x in files if len(x) > 1]
    if talk:
        for p, n in split:
            print(f"{n:5d} pieces  {p}")
        for p, _, _ in files:
            if p.startswith("images/") and len(p.split("/")[-1].encode()) > NAME_MAX:
                print(f"name too long for the menu  {p}")
        print(f"{len(files)} files, {len(split)} in several pieces; "
              f"gaps of {sum(fs.free()[:-1]) * fs.cluster / 1e6:.0f} MB in all between the files")
    return [p for p, _ in split]


# --- Copying ----------------------------------------------------------------

def sources(args):
    """[(source, name below the destination)...]"""
    out = []
    for a in args:
        if os.path.isdir(a):
            for d, subs, names in os.walk(a):
                subs.sort()
                out += [(p, os.path.relpath(p, a)) for p in (os.path.join(d, n) for n in sorted(names))]
        else:
            out.append((a, os.path.basename(a)))
    names = {}
    for p, n in out:
        if names.setdefault(n.lower(), p) != p:
            sys.exit(f"two files for one name: {names[n.lower()]} and {p}")
        if re.search(r'[\x00-\x1f"*:<>?\\|]', n):
            sys.exit(f"{p}: exFAT has no such names")
        if len(os.path.basename(n).encode()) > NAME_MAX:
            print(f"the menu won't show it, the name is too long: {n}")
    return out


def there(src, dst):
    """Copied already? exFAT's dates are exact to 10 ms, some systems' to 2 s."""
    try:
        a, b = os.stat(src), os.stat(dst)
    except FileNotFoundError:
        return False
    return a.st_size == b.st_size and abs(a.st_mtime - b.st_mtime) <= 2


def same(a, b):
    with open(a, "rb") as f, open(b, "rb") as g:
        for x in f, g:  # what the card has, not what memory has
            os.posix_fadvise(x.fileno(), 0, 0, os.POSIX_FADV_DONTNEED)
        while True:
            x, y = f.read(1 << 20), g.read(1 << 20)
            if x != y:
                return False
            if not x:
                return True


def write(card, jobs, compare, areas):
    """jobs: [(source, destination)...]; a destination may be its own source.
    areas: Exfat.free()'s, or None if nobody may read them."""
    st = os.statvfs(card)
    need = sum(-(-os.path.getsize(s) // st.f_frsize) for s, _ in jobs) * st.f_frsize
    free = st.f_bavail * st.f_frsize - 16 * st.f_frsize - 32 * st.f_frsize * len({os.path.dirname(d) for _, d in jobs})
    if need > free:
        sys.exit(f"the card has {free / 1e6:.0f} MB free, this needs {need / 1e6:.0f}")
    gaps, part = os.path.join(card, GAPS), os.path.join(card, PART)
    size = min(GAPS_SIZE, (free - need) // 2)  # a guess
    if areas:
        # Everything before the first area that has room for all of it
        want = min(max(areas), need // st.f_frsize + 64)
        size = sum(areas[:next(i for i, n in enumerate(areas) if n >= want)]) * st.f_frsize
    done, began, said = 0, time.time(), 0
    old = signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
    try:
        with open(gaps, "wb") as f:
            f.truncate(size)
            os.fsync(f.fileno())
        for k, (src, dst) in enumerate(jobs):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            with open(src, "rb") as f, open(part, "wb") as g:
                shutil.copyfileobj(f, g, 1 << 20)
                g.flush()
                os.fsync(g.fileno())
            shutil.copystat(src, part)
            if compare and not same(src, part):
                sys.exit(f"{dst}: the card doesn't have what was written to it")
            os.replace(part, dst)
            done += os.path.getsize(dst)
            if time.time() - said > 10 or k + 1 == len(jobs):
                said = time.time()
                print(f"{k + 1}/{len(jobs)} files, {done / 1e6:.0f} of {need / 1e6:.0f} MB, "
                      f"{done / 1e6 / (said - began + 1e-9):.2f} MB/s", flush=True)
    finally:
        signal.signal(signal.SIGTERM, old)
        for p in part, gaps:
            if os.path.exists(p):
                os.remove(p)
        os.sync()


def rewrite(card, names, areas):
    for n in names:
        if not os.path.isfile(os.path.join(card, n)):
            sys.exit(f"{n} isn't on the card")
    # Always compared: the first copy is gone afterwards
    write(card, [(os.path.join(card, n), os.path.join(card, n)) for n in names], True, areas)


# --- The board as the card reader -------------------------------------------

def sh(*a, ok=False):
    r = subprocess.run(a, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode and not ok:
        sys.exit(f"{a[0]}: {(r.stderr or r.stdout).strip()}")
    return r.stdout.strip()


def ops(*a):
    return sh(sys.executable, os.path.join(HERE, "tang20k_ops.py"), *a)


class Drive:
    """The board's card, mounted; put away again at the end."""

    def __enter__(self):
        ops("drive", "--rw")
        end = time.time() + 30
        while time.time() < end:
            time.sleep(0.5)
            for line in sh("lsblk", "-rno", "PATH,FSTYPE,TYPE,MODEL,PKNAME").splitlines():
                path, fs, kind, _, parent = (line.split(" ") + [""] * 5)[:5]
                if kind == "part" and fs == "exfat" and "Tang20K" in sh("lsblk", "-dno", "MODEL", "/dev/" + parent):
                    self.part, self.disk = path, parent
                    time.sleep(1)  # (a desktop may be mounting it)
                    m = sh("findmnt", "-no", "TARGET", path, ok=True)
                    if not m:
                        sh("udisksctl", "mount", "--no-user-interaction", "-b", path, ok=True)
                        m = sh("findmnt", "-no", "TARGET", path)
                    return m.splitlines()[0]
        sys.exit("the board's card didn't appear")

    def __exit__(self, *_):
        sh("udisksctl", "unmount", "--no-user-interaction", "-b", self.part)
        at = "/org/freedesktop/UDisks2/"
        drive = sh("busctl", "get-property", "org.freedesktop.UDisks2", at + "block_devices/" + self.disk,
                   "org.freedesktop.UDisks2.Block", "Drive").split('"')[1]
        sh("busctl", "call", "org.freedesktop.UDisks2", drive, "org.freedesktop.UDisks2.Drive", "Eject", "a{sv}", "0")
        end = time.time() + 30
        while "0403:6010" not in sh("lsusb"):
            if time.time() > end:
                sys.exit("the board didn't leave drive mode")
            time.sleep(0.5)
        time.sleep(6)  # the menu starts, and looks at the card


def board_split(talk=False):
    with board_reader() as read:
        return split_files(read, talk)


def board_free():
    with board_reader() as read:
        return Exfat(read).free()


def mend_through_board(names):
    for _ in range(3):
        if not names:
            return
        print(f"{len(names)} in several pieces, writing them anew")
        areas = board_free()
        with Drive() as card:
            rewrite(card, names, areas)
        names = [n for n in board_split() if n in names]
    if names:
        sys.exit("still in several pieces, is the card nearly full?\n" + "\n".join(names))


def device(a):
    """The mounted card's device, if we may read it."""
    dev = a.device or sh("findmnt", "-no", "SOURCE", a.card).splitlines()[0]
    os.sync()
    return dev if os.access(dev, os.R_OK) else None


def areas(a):
    dev = device(a)
    return Exfat(file_reader(dev)).free() if dev else None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("copy", help="copy files into a folder of the card")
    p.add_argument("dest", help="folder on the card, such as images/md")
    p.add_argument("src", nargs="+")
    p.add_argument("--compare", action="store_true", help="read every file back; takes about twice as long")
    p.add_argument("--card", metavar="DIR", help="where the card is mounted (default: use the board)")
    p.add_argument("--device", help="with --card: its device, if not the one that is mounted")
    p = sub.add_parser("check", help="list files in several pieces")
    p.add_argument("device", nargs="?", help="the card's device or an image of it (default: the card in the board)")
    p = sub.add_parser("mend", help="write files in several pieces anew")
    p.add_argument("name", nargs="*", help="as check prints them; default: all")
    p.add_argument("--card", metavar="DIR", help="where the card is mounted (default: use the board)")
    p.add_argument("--device", help="with --card: its device, if not the one that is mounted")
    a = ap.parse_args()

    try:
        if a.cmd == "check":
            sys.exit(bool(split_files(file_reader(a.device)) if a.device else board_split(True)))
        if a.card and not os.path.ismount(a.card):
            sys.exit(f"{a.card}: nothing is mounted there")
        if a.cmd == "mend":
            if a.card:
                if not a.name:
                    sys.exit("which files? check lists them")
                rewrite(a.card, a.name, areas(a))
            else:
                split = board_split(True)
                mend_through_board([n for n in split if not a.name or n in a.name])
            return

        if os.path.isabs(a.dest) or ".." in a.dest.split("/"):
            sys.exit("the folder is one on the card, such as images/md")
        files = sources(a.src)

        def copy(card, free):
            jobs = [(s, os.path.join(card, a.dest, n)) for s, n in files]
            new = [j for j in jobs if not there(*j)]
            print(f"{len(jobs) - len(new)} files are on the card already, {len(new)} to copy")
            if new:
                write(card, new, a.compare, free)
            return {os.path.normpath(os.path.join(a.dest, n)).lower() for _, n in files}
        if not a.card:
            free = board_free()
            with Drive() as card:
                names = copy(card, free)
            mend_through_board([n for n in board_split() if n.lower() in names])
            print("each of them is in one piece")
            return
        names = copy(a.card, areas(a))
        for attempt in range(4):
            if not (dev := device(a)):
                print('not checked whether each is in one piece: "sudo cardcopy.py check DEVICE" would')
                return
            split = [n for n in split_files(file_reader(dev), False) if n.lower() in names]
            if not split:
                print("each of them is in one piece")
                return
            if attempt < 3:
                rewrite(a.card, split, areas(a))
        sys.exit("still in several pieces, is the card nearly full?\n" + "\n".join(split))
    except Damaged as e:
        sys.exit(str(e))


if __name__ == "__main__":
    main()
