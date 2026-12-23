#!/usr/bin/env python3
"""The SPI flash's map (flash_map.toml).

  flashmap.py show               the map, and what is free
  flashmap.py check              no overlaps, and rtl/launch/flash_map.svh is current
  flashmap.py update             writes rtl/launch/flash_map.svh
  flashmap.py get NAME [FILE]    NAME's address; fails if FILE is too big for it
"""
import os
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAP, SVH = ROOT / "flash_map.toml", ROOT / "rtl/launch/flash_map.svh"
BLOCK = 0x10000


def parse(text):
    d = tomllib.loads(text)
    total = d.pop("flash_size")
    end, last = 0, None
    for name, r in sorted(d.items(), key=lambda x: x[1]["at"]):
        if r["at"] % BLOCK or r["size"] % BLOCK or r["size"] <= 0:
            sys.exit(f"flash map: {name} isn't whole 64 KB blocks")
        if r["at"] < end:
            sys.exit(f"flash map: {name} overlaps {last}")
        end, last = r["at"] + r["size"], name
        if end > total:
            sys.exit(f"flash map: {name} goes past the flash's end")
    return total, dict(sorted(d.items(), key=lambda x: x[1]["at"]))


def svh(regions):
    s = "// Written by tools/flashmap.py update from flash_map.toml: don't edit.\n"
    s += "`ifndef FLASH_MAP_SVH\n`define FLASH_MAP_SVH\n"
    for name, r in regions.items():
        s += f"`define FLASH_{name.upper()} 24'h{r['at']:06x}\n"
    return s + "`endif\n"


def main():
    a = sys.argv[1:]
    total, regions = parse(MAP.read_text())
    if a == ["show"]:
        end = 0
        for name, r in [*regions.items(), (None, {"at": total, "size": 0})]:
            if r["at"] > end:
                print(f"{end:06x}-{r['at'] - 1:06x} {(r['at'] - end) >> 10:5d} KB  (free)")
            if name:
                print(f"{r['at']:06x}-{r['at'] + r['size'] - 1:06x} {r['size'] >> 10:5d} KB  {name}: {r['what']}")
            end = r["at"] + r["size"]
    elif a == ["check"]:
        if not SVH.exists() or SVH.read_text() != svh(regions):
            sys.exit("rtl/launch/flash_map.svh isn't current: run tools/flashmap.py update")
    elif a == ["update"]:
        SVH.write_text(svh(regions))
    elif len(a) in (2, 3) and a[0] == "get":
        if a[1] not in regions:
            sys.exit(f"flash map: no {a[1]}")
        r = regions[a[1]]
        if len(a) == 3 and os.path.getsize(a[2]) > r["size"]:
            sys.exit(f"{a[2]} doesn't fit {a[1]} ({r['size']} bytes)")
        print(f"{r['at']:#x}")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
