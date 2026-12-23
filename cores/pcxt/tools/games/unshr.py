#!/usr/bin/env python3
"""Extracts an id Software installer archive (.SHR, as in the Wolfenstein
3D shareware's W3DSW14.SHR): after a 3Ah-byte header, entries of a file
name (in an 80h-byte field), the compressed size (32 bits at +88h) and the
data from +A8h, compressed with the PKWARE Data Compression Library's
"implode" (the installer says so), which explode() below undoes.

    unshr.py ARCHIVE.SHR OUTDIR
"""
import os
import struct
import sys


def _expand(compact):
    """A Huffman code's lengths from PKWARE's compact form: each byte is
    (repeat - 1) << 4 | length."""
    lengths = []
    for b in compact:
        lengths += [b & 15] * ((b >> 4) + 1)
    return lengths


class Huffman:
    def __init__(self, lengths):
        self.count = [0] * 16
        for n in lengths:
            self.count[n] += 1
        # a complete code: the lengths fill the code space exactly
        left = 1
        for n in range(1, 16):
            left = (left << 1) - self.count[n]
            if left < 0:
                raise ValueError("over-subscribed code")
        if left:
            raise ValueError("incomplete code")
        offs = [0] * 16
        for n in range(1, 15):
            offs[n + 1] = offs[n] + self.count[n]
        self.symbol = [0] * len(lengths)
        for sym, n in enumerate(lengths):
            if n:
                self.symbol[offs[n]] = sym
                offs[n] += 1


# The fixed codes (PKWARE DCL)
LIT = Huffman(_expand([
    11, 124, 8, 7, 28, 7, 188, 13, 76, 4, 10, 8, 12, 10, 12, 10, 8, 23, 8,
    9, 7, 6, 7, 8, 7, 6, 55, 8, 23, 24, 12, 11, 7, 9, 11, 12, 6, 7, 22, 5,
    7, 24, 6, 11, 9, 6, 7, 22, 7, 11, 38, 7, 9, 8, 25, 11, 8, 11, 9, 12,
    8, 12, 5, 38, 5, 38, 5, 11, 7, 5, 6, 21, 6, 10, 53, 8, 7, 24, 10, 27,
    44, 253, 253, 253, 252, 252, 252, 13, 12, 45, 12, 45, 12, 61, 12, 45,
    44, 173]))
LEN = Huffman(_expand([2, 35, 36, 53, 38, 23]))
DIST = Huffman(_expand([2, 20, 53, 230, 247, 151, 248]))
BASE = [3, 2, 4, 5, 6, 7, 8, 9, 10, 12, 16, 24, 40, 72, 136, 264]
EXTRA = [0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8]


def explode(data):
    pos = 2
    bitbuf = 0
    bitcnt = 0

    def bits(n):
        nonlocal pos, bitbuf, bitcnt
        while bitcnt < n:
            if pos >= len(data):
                raise ValueError("ran out of input")
            bitbuf |= data[pos] << bitcnt
            pos += 1
            bitcnt += 8
        v = bitbuf & ((1 << n) - 1)
        bitbuf >>= n
        bitcnt -= n
        return v

    def decode(h):
        # codes are stored bit-reversed and inverted
        code = first = index = 0
        for n in range(1, 16):
            code |= bits(1) ^ 1
            count = h.count[n]
            if code - first < count:
                return h.symbol[index + code - first]
            index += count
            first = (first + count) << 1
            code <<= 1
        raise ValueError("bad code")

    lit, dictbits = data[0], data[1]
    if lit > 1 or not 4 <= dictbits <= 6:
        raise ValueError("not PKWARE DCL data")
    out = bytearray()
    while True:
        if bits(1):
            sym = decode(LEN)
            length = BASE[sym] + bits(EXTRA[sym])
            if length == 519:
                return bytes(out)
            sym = decode(DIST)
            dist = ((sym << 2) + bits(2) if length == 2 else (sym << dictbits) + bits(dictbits)) + 1
            if dist > len(out):
                raise ValueError("distance too far back")
            for _ in range(length):
                out.append(out[-dist])
        else:
            out.append(decode(LIT) if lit else bits(8))


def main():
    src, outdir = sys.argv[1], sys.argv[2]
    d = open(src, "rb").read()
    os.makedirs(outdir, exist_ok=True)
    pos = 0x3A
    while pos + 0xA8 < len(d):
        name = d[pos:pos + 0x80].split(b"\0")[0].decode("ascii")
        if not name or "/" in name or "\\" in name or name.startswith("."):
            raise SystemExit(f"bad entry name at {pos:#x}")
        size = struct.unpack_from("<I", d, pos + 0x88)[0]
        data = explode(d[pos + 0xA8:pos + 0xA8 + size])
        with open(os.path.join(outdir, name), "wb") as f:
            f.write(data)
        print(f"{name:14s} {size:8d} -> {len(data):8d}")
        pos += 0xA8 + size
    if pos != len(d):
        raise SystemExit(f"{len(d) - pos} bytes left over at the end")


if __name__ == "__main__":
    main()
