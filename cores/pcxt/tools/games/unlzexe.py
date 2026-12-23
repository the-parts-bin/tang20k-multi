#!/usr/bin/env python3
"""Unpacks a DOS EXE compressed with LZEXE 0.91 into a plain EXE (the
format as UNLZEXE describes it).

    unlzexe.py IN.EXE OUT.EXE

The packed file: the EXE header, the compressed load module, then the
decompressor's segment (the header's CS), which starts with the original
IP, CS, SP, SS, the compressed module's size in paragraphs, the growth in
paragraphs and the decompressor's size, and has the compressed relocation
table at 158h.
"""
import struct
import sys


def unpack(d):
    if d[:2] != b"MZ" or d[0x1C:0x20] != b"LZ91":
        raise SystemExit("not an LZEXE 0.91 file")
    h = struct.unpack_from("<14H", d, 0)
    hdr_paras, minalloc, maxalloc, cs = h[4], h[5], h[6], h[11]
    last, pages = h[1], h[2]
    file_load = pages * 512 - (512 - last if last else 0) - hdr_paras * 16
    stub = (hdr_paras + cs) * 16
    ip0, cs0, sp0, ss0, csize, inc, dsize = struct.unpack_from("<7H", d, stub)

    # The load module: bits in 16-bit words, lowest first, the next word
    # read as soon as the last bit of one is taken
    src = (hdr_paras + cs - csize) * 16
    out = bytearray()
    pos = src

    def word():
        nonlocal pos
        w = d[pos] | d[pos + 1] << 8
        pos += 2
        return w

    def byte():
        nonlocal pos
        b = d[pos]
        pos += 1
        return b

    buf = word()
    cnt = 16

    def bit():
        nonlocal buf, cnt
        b = buf & 1
        cnt -= 1
        if cnt == 0:
            buf = word()
            cnt = 16
        else:
            buf >>= 1
        return b

    while True:
        if bit():
            out.append(byte())
            continue
        if not bit():
            length = (bit() << 1 | bit()) + 2
            span = byte() - 0x100
        else:
            lo = byte()
            hi = byte()
            span = (lo | (hi & 0xF8) << 5 | 0xE000) - 0x10000
            length = (hi & 7) + 2
            if length == 2:
                length = byte()
                if length == 0:
                    break           # the end
                if length == 1:
                    continue        # (a segment boundary)
                length += 1
        if -span > len(out):
            raise SystemExit("a copy reaches before the start")
        for _ in range(length):
            out.append(out[span])

    # The relocations
    relocs = []
    p = stub + 0x158
    seg = off = 0
    while True:
        span = d[p]
        p += 1
        if span == 0:
            span = d[p] | d[p + 1] << 8
            p += 2
            if span == 0:
                seg += 0x0FFF
                continue
            if span == 1:
                break
        off += span
        seg += (off & ~0x0F) >> 4
        off &= 0x0F
        relocs.append((off, seg))

    # The plain EXE: header (relocations from 1Ch), padded to 16 bytes
    hdr_len = 0x1C + 4 * len(relocs)
    hdr_len = (hdr_len + 511) // 512 * 512
    total = hdr_len + len(out)
    # memory: at least what the packed program had in all
    load_paras = (len(out) + 15) // 16
    new_min = max(0, (file_load + 15) // 16 + minalloc - load_paras)
    head = struct.pack("<2s13H", b"MZ", total % 512, (total + 511) // 512, len(relocs),
                       hdr_len // 16, new_min, maxalloc, ss0, sp0, 0, ip0, cs0, 0x1C, 0)
    head += b"".join(struct.pack("<HH", o, s) for o, s in relocs)
    head += bytes(hdr_len - len(head))
    return head + bytes(out), len(relocs)


def main():
    d = open(sys.argv[1], "rb").read()
    exe, n = unpack(d)
    open(sys.argv[2], "wb").write(exe)
    print(f"{sys.argv[1]}: {len(d)} -> {len(exe)} bytes, {n} relocations")


if __name__ == "__main__":
    main()
