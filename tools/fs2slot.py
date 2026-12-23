#!/usr/bin/env python3
"""Convert a Gowin .fs bitstream into a BL616 bitstream-slot image.

The slot holds exactly the bytes the firmware shifts into the FPGA's SRAM over
JTAG, in the same order and with the same checksum as openFPGALoader's
FsParser/Gowin::writeSRAM (SRAM mode):

  - every non-comment line of the .fs, in order, header lines included,
    each 8 bits taken MSB-first from the text and bit-reversed so a
    LSB-first JTAG shift sends them in file order;
  - checksum: 16-bit sum over the configuration-data lines (after the 0x3B
    header line, at most nb_line of them, minus 6 bytes or 8 with CRC on,
    decompressed when the bitstream is compressed).

Slot layout (little endian):
  0  magic "T2BS"     4  u16 version (1)   6  u16 header size (64)
  8  u32 idcode       12 u32 data length (bytes)
  16 u32 checksum     20 u32 crc32 of data
  24 char[40] name, NUL padded
  64 data
"""
import struct
import sys
import zlib

NB_LINE = {0x0000081B: 1342}  # GW2A(R)-18


def bits(s):
    return int(s, 2)


def parse(path):
    lines = []
    for raw in open(path, "r", newline=""):
        line = raw.rstrip("\r\n")
        if not line:
            break
        if line[0] == "/":
            continue
        lines.append(line)

    idcode = None
    compressed = False
    crc_on = False
    zeros = {8: 0xFF, 4: 0xFF, 2: 0xFF}
    conf_len = None
    end_header = None
    for i, line in enumerate(lines):
        key = bits(line[:8]) & 0x7F
        val = bits(line)
        if key == 0x06:
            idcode = val & 0xFFFFFFFF
        elif key == 0x10:
            compressed = bool((val >> 13) & 1)
        elif key == 0x51:
            zeros = {8: (val >> 16) & 0xFF, 4: (val >> 8) & 0xFF, 2: val & 0xFF}
        elif key == 0x3B:
            crc_on = bool((val >> 23) & 1)
            conf_len = val & 0xFFFF
            end_header = i
            break
    if idcode is None or end_header is None:
        sys.exit("not a Gowin .fs file (no idcode / 0x3B header)")

    data = bytearray()
    for line in lines:
        if len(line) % 8:
            sys.exit("truncated line in bitstream")
        for k in range(0, len(line), 8):
            b = bits(line[k:k + 8])
            data.append(int(f"{b:08b}"[::-1], 2))  # reverse bit order

    nb = NB_LINE.get(idcode)
    if nb is None:
        sys.exit(f"unsupported idcode {idcode:#010x}")
    nb = min(nb, conf_len)
    cfg = lines[end_header + 1:end_header + 1 + nb]
    drop = 6 * 8 + (2 * 8 if crc_on else 0)
    stream = []
    for line in cfg:
        payload = line[:len(line) - drop]
        if compressed:
            out = []
            for k in range(0, len(payload), 8):
                c = bits(payload[k:k + 8])
                if c == 0:
                    out.append(payload[k:k + 8])
                elif c == zeros[8]:
                    out.append("0" * 64)
                elif c == zeros[4]:
                    out.append("0" * 32)
                elif c == zeros[2]:
                    out.append("0" * 16)
                else:
                    out.append(payload[k:k + 8])
            payload = "".join(out)
        stream.append(payload)
    s = "".join(stream)
    if len(s) % 16:
        sys.exit("checksum data truncated")
    checksum = sum(bits(s[k:k + 16]) for k in range(0, len(s), 16)) & 0xFFFFFFFF
    return idcode, bytes(data), checksum, compressed


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: fs2slot.py input.fs output.slot")
    src, dst = sys.argv[1], sys.argv[2]
    idcode, data, checksum, compressed = parse(src)
    name = src.rsplit("/", 1)[-1].encode()[:39]
    hdr = struct.pack("<4sHHIIII40s", b"T2BS", 1, 64, idcode, len(data), checksum,
                      zlib.crc32(data) & 0xFFFFFFFF, name)
    assert len(hdr) == 64
    open(dst, "wb").write(hdr + data)
    print(f"{dst}: idcode {idcode:#010x}, {len(data)} bytes, checksum {checksum:#06x}, "
          f"compressed {'yes' if compressed else 'no'}")


if __name__ == "__main__":
    main()
