#!/usr/bin/env python3
"""Puts the PC's ROMs together as the image the board's flash holds at
pcxt_roms in flash_map.toml (rtl/rom_loader.sv): the eight bytes "PCXTROM2", then 48K
for C0000-CBFFF and 64K for F0000-FFFFF, FFh where no ROM is. (The loader
fills what is between with FFh.)

    mkrom.py OUT ROM@ADDRESS...

ADDRESS is hex; a ROM has to be in one of the two (the system BIOS goes at
100000 minus its size).
"""

import sys

PARTS = (0xC0000, 0xCC000), (0xF0000, 0x100000)


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    image = bytearray(b"\xff" * 0x40000)
    used = []
    for spec in argv[1:]:
        path, _, at = spec.rpartition("@")
        addr = int(at, 16)
        data = open(path, "rb").read()
        if not any(lo <= addr and addr + len(data) <= hi for lo, hi in PARTS):
            print(f"{path}: {len(data)} bytes at {addr:05X} are not within C0000-CBFFF or F0000-FFFFF", file=sys.stderr)
            return 1
        for a, n, p in used:
            if addr < a + n and a < addr + len(data):
                print(f"{path} at {addr:05X} overlaps {p} at {a:05X}", file=sys.stderr)
                return 1
        used.append((addr, len(data), path))
        image[addr - 0xC0000:addr - 0xC0000 + len(data)] = data
    open(argv[0], "wb").write(b"PCXTROM2" + b"".join(image[lo - 0xC0000:hi - 0xC0000] for lo, hi in PARTS))
    for a, n, p in sorted(used):
        print(f"{a:05X}-{a + n - 1:05X}  {p}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
