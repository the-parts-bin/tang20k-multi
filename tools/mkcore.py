#!/usr/bin/env python3
"""Packs a core's bitstream for the SD card: mkcore.py CORE.fs OUT.t20 [--name NAME] [--attn] [--images FOLDER] [--need-image]

The bytes the BL616 shifts into the FPGA (as tools/fs2slot.py makes them), the
launch parameters set to 0, packed with LZMA for the decoder in
firmware/src/core_image.c, after a header that says how to patch the
parameters in (docs/launch.md; the layout is core_hdr_t's). --attn: the core
passes button S2 on to the BL616 at pin 86. --images: the menu
offers the images in images/FOLDER for it (default: images/NAME). --need-image: and not the whole card.
"""
import argparse
import lzma
import os
import struct
import sys
import tempfile
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fs2slot  # noqa: E402
import launchpatch as lp  # noqa: E402

HDR = 1024
FILTER = {"id": lzma.FILTER_LZMA1, "dict_size": 4096, "lc": 0, "lp": 0, "pb": 0, "mode": lzma.MODE_NORMAL,
          "nice_len": 273, "mf": lzma.MF_BT4, "depth": 1000}
ROOM = 400 * 1024       # firmware/src/core_load.h's CORE_BUF_SIZE


def raw(bs):
    with tempfile.TemporaryDirectory() as d:
        f = os.path.join(d, "x.fs")
        bs.write(f)
        idcode, data, checksum, compressed = fs2slot.parse(f)
    if compressed:
        sys.exit("compressed by Gowin (-bit_compress): build it without")
    return idcode, data, checksum


def pack(path, name, attn, images="", need=False):
    bs = lp.Bitstream(path)
    lp.check(bs, path)
    bs.put(0)
    idcode, data, checksum = raw(bs)
    # where each configuration line starts in data
    at, starts = 0, {}
    for i, l in enumerate(bs.lines):
        if not l:
            break
        if l[0] != "/":
            starts[i] = at
            at += len(l) // 8
    table = b""
    for n in range(64):
        r, c = lp.position(n)
        row = starts[bs.first + r]
        crc = lp.crc16((1 << (lp.ROW_BITS - 1 - c)).to_bytes(lp.ROW_BITS // 8, "big")[:lp.DATA_BITS // 8])
        rev = [int(f"{b:08b}"[::-1], 2) for b in (crc & 0xFF, crc >> 8)]
        table += struct.pack("<IIBBBB", row + c // 8, row + lp.DATA_BITS // 8, 1 << c % 8, 15 - c % 16, *rev)
    packed = lzma.compress(data, format=lzma.FORMAT_RAW, filters=[FILTER])
    hdr = struct.pack("<4sHHIIIIIIIII24s", b"T20C", 1, HDR, idcode, len(data), len(packed), zlib.crc32(data),
                      zlib.crc32(packed), checksum, starts[bs.sum_at] + 6, 1 | attn << 1 | need << 2,
                      int(bs.lines[bs.sum_at], 2) & 0xFFFF, name.encode()[:23])
    out = (hdr + table + images.encode()[:23]).ljust(HDR, b"\0") + packed
    if len(out) > ROOM:
        sys.exit(f"{path}: {len(out)} bytes packed, more than the BL616's {ROOM}")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("fs")
    ap.add_argument("out")
    ap.add_argument("--name")
    ap.add_argument("--attn", action="store_true")
    ap.add_argument("--images", default="")
    ap.add_argument("--need-image", action="store_true")
    a = ap.parse_args()
    out = pack(a.fs, a.name or os.path.basename(a.fs).split(".")[0], a.attn, a.images, a.need_image)
    open(a.out, "wb").write(out)
    print(f"{a.out}: {len(out)} bytes, {len(out) * 100 // ROOM}% of the BL616's room")


if __name__ == "__main__":
    main()
