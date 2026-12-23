#!/usr/bin/env python3
"""Thin wrapper around bflb_mcu_tool's eflash loader (flash read/write/erase,
efuse read) for the BL616 boot ROM. The mcu-tool CLI doesn't expose reads.

Usage: python tools/bflb.py --chipname bl616 --port /dev/ttyACM0 --interface uart \
           --config tools/bl616_eflash_cfg.ini <--read|--write> --flash ...
"""
import os
import sys
import bflb_mcu_tool

# The tool runs from its own directory: make file arguments absolute first.
args = sys.argv[1:]
for i, a in enumerate(args):
    for opt in ("--config", "--file"):
        if a == opt and i + 1 < len(args):
            args[i + 1] = ",".join(os.path.abspath(f) for f in args[i + 1].split(","))
        elif a.startswith(opt + "="):
            args[i] = opt + "=" + ",".join(os.path.abspath(f) for f in a.split("=", 1)[1].split(","))

PKG = os.path.dirname(bflb_mcu_tool.__file__)

# The eflash loader config comes from the installed tool package; make a local
# copy with verify-after-write enabled the first time it is needed.
for i, a in enumerate(args):
    if a == "--config" and i + 1 < len(args) and not os.path.exists(args[i + 1]):
        src = os.path.join(PKG, "chips", "bl616", "eflash_loader", "eflash_loader_cfg.conf")
        text = open(src).read().replace("\nverify = 0", "\nverify = 1")
        open(args[i + 1], "w").write(text)
sys.path.insert(0, PKG)
os.chdir(PKG)  # the tool resolves its chip data relative to its own directory

from libs import bflb_eflash_loader  # noqa: E402

sys.argv = ["eflash"] + args
bflb_eflash_loader.run()
