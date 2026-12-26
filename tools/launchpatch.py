#!/usr/bin/env python3
"""Sets the launch parameters (rtl/launch/launch_rom.sv) in a built GW2AR-18
bitstream: where on the SD card a core's disk image starts, and its size.

  launchpatch.py check CORE.fs              are they where they should be?
  launchpatch.py set CORE.fs OUT.fs BASE SECTORS
                                            a disk image in one piece at block BASE
  launchpatch.py table CORE.fs              what each parameter bit changes

Cores with a place for a save file have 32 bits more; set leaves it empty.

Each of the bits is one bit of a LUT's contents, so one bit of the
bitstream (stored inverted). Changing it also changes its row's CRC
(CRC-16/ARC, low byte first) and the 16-bit sum of all rows near the end. A
CRC is linear, so each parameter bit flips a fixed set of bits, whatever the
others are: a loader needs only that table, not the CRC.

Uncompressed bitstreams only (no -bit_compress).
"""
import sys

ROWS, ROW_BITS, DATA_BITS = 1342, 3440, 3376
MARK = (0x1CE5, 0x2D72, 0x4B39, 0x5A1D)     # launch_rom.sv's contents
SAVE_MARK = 0x39A572C6                      # launch_save_rom's, bits 64-95
VALID = 1 << 63


def position(n):
    """Row and column, among the configuration rows, of parameter bit n, for
    LUTs at R20C20[0][A], [0][B], [1][A], [1][B], and, for cores with saves,
    [2][A], [2][B] (found by comparing builds)."""
    lut, bit = n >> 4, n & 15
    row = 489 - (bit & 1) if lut & 1 else 486 + (bit & 1)
    col = 2212 + (bit >> 1) if lut < 2 else 2211 - (bit >> 1) if lut < 4 else 2180 + (bit >> 1)
    return row, col


def crc16(data):
    c = 0
    for b in data:
        c ^= b
        for _ in range(8):
            c = (c >> 1) ^ (0xA001 if c & 1 else 0)
    return c


class Bitstream:
    bits = 64       # 96 once check() has found those for saves

    def __init__(self, path):
        self.lines = open(path).read().splitlines()
        data = [i for i, l in enumerate(self.lines) if l and l[0] != "/"]
        self.head = next((i for i in data if len(self.lines[i]) == 32 and
                          int(self.lines[i][:8], 2) & 0x7F == 0x3B), None)
        if self.head is None:
            sys.exit(f"{path}: not a Gowin .fs file")
        self.first = self.head + 1
        for l in self.lines[data[0]:self.head]:
            if l[:8] == "00000110" and int(l, 2) & 0xFFFFFFFF != 0x81B:
                sys.exit(f"{path}: not for the GW2AR-18")
        if any(len(l) != ROW_BITS for l in self.lines[self.first:self.first + ROWS]):
            sys.exit(f"{path}: compressed, or not a GW2AR-18 bitstream")
        self.sum_at = next(i for i in range(self.first + ROWS, len(self.lines))
                           if len(self.lines[i]) == 64 and self.lines[i].startswith("00001010"))

    def get(self, first=0, end=64):
        v = 0
        for n in range(first, end):
            r, c = position(n)
            v |= (self.lines[self.first + r][c] == "0") << (n - first)
        return v

    def put(self, value):
        change = self.get(0, self.bits) ^ value
        rows = {}
        for n in range(self.bits):
            if change >> n & 1:
                r, c = position(n)
                rows[r] = rows.get(r, 0) | 1 << (ROW_BITS - 1 - c)
        total = 0
        for r, flip in rows.items():
            i = self.first + r
            crc = crc16(flip.to_bytes(ROW_BITS // 8, "big")[:DATA_BITS // 8])
            flip |= ((crc & 0xFF) << 8 | crc >> 8) << (ROW_BITS - DATA_BITS - 16)
            old = int(self.lines[i], 2)
            new = old ^ flip
            total += words(new) - words(old)
            self.lines[i] = f"{new:0{ROW_BITS}b}"
        old = int(self.lines[self.sum_at], 2)
        was = old & 0xFFFF
        now = (was + total) & 0xFFFF
        self.lines[self.sum_at] = f"{old ^ was ^ now:064b}"
        for i, l in enumerate(self.lines):      # the comments' copies
            for name, width in (("//CheckSum: 0x", 4), ("//UserCode: 0x", 8)):
                if l.startswith(name) and int(l[len(name):], 16) == was:
                    self.lines[i] = f"{name}{now:0{width}X}"

    def write(self, path):
        open(path, "w").write("\n".join(self.lines) + "\n")


def words(row):
    """The sum of a row's 16-bit words, without its CRC and trailer."""
    row >>= ROW_BITS - DATA_BITS
    s = 0
    while row:
        s += row & 0xFFFF
        row >>= 16
    return s


def pack(base, sectors):
    if not 0 <= base < 1 << 32 or not 0 < sectors < 1 << 28:
        sys.exit("BASE must fit 32 bits, SECTORS 28 and not be 0")
    return base | sectors << 32 | VALID


def check(bs, path):
    v = bs.get()
    if v == sum(m << 16 * i for i, m in enumerate(MARK)):
        if bs.get(64, 96) == SAVE_MARK:
            bs.bits = 96
        return "unpatched: the whole card" + (", and has a place for saves" if bs.bits > 64 else "")
    if v & VALID:
        return f"image at block {v & 0xFFFFFFFF}, {v >> 32 & 0xFFFFFFF} sectors"
    sys.exit(f"{path}: the launch parameters aren't at R20C20 (found {v:016x}): "
             "does the core have launch_rom and its INS_LOC lines?")


def main():
    a = sys.argv[1:]
    if len(a) == 2 and a[0] == "check":
        print(check(Bitstream(a[1]), a[1]))
    elif len(a) == 5 and a[0] == "set":
        bs = Bitstream(a[1])
        check(bs, a[1])
        bs.put(pack(int(a[3], 0), int(a[4], 0)))
        bs.write(a[2])
        print(f"{a[2]}: {check(bs, a[2])}")
    elif len(a) == 2 and a[0] == "table":
        bs = Bitstream(a[1])
        check(bs, a[1])
        print("bit  row  column  CRC flips")
        for n in range(64):
            r, c = position(n)
            crc = crc16((1 << (ROW_BITS - 1 - c)).to_bytes(ROW_BITS // 8, "big")[:DATA_BITS // 8])
            print(f"{n:3d} {r:4d} {c:7d}  {(crc & 0xFF) << 8 | crc >> 8:04x}")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
