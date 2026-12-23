#!/usr/bin/env python3
"""MS-DOS 6.22 for the disk image, from your own copy (the upgrade's files,
as on the MSDN CD: msdos622/upgrade and msdos622/disks), in place of
FreeDOS: nothing of it is in this repository.

    msdos.py MSDOS622 OUTDIR

OUTDIR gets BOOT.BIN (the boot sector of the upgrade's first 1.44 MB disk:
its code reads any FAT volume from the BPB, which mkdosimg.py fills in),
IO.SYS, MSDOS.SYS, COMMAND.COM, and DOS/ with the rest, as Setup would
have them, expanded (the upgrade has most of them compressed, in Microsoft's KWAJ
format: libmspack expands them).
"""
import ctypes
import os
import sys

# Not for DOS/: Setup's own files, the system files (in the root), and the
# upgrade's stand-in for DoubleSpace (which 6.22 left out)
SKIP = {"setup.exe", "setup.msg", "dossetup.ini", "uninstal.exe", "deloldos.ex_",
        "spatch.bat", "io.sys", "msdos.sys", "dblspace.bi#"}

# A compressed file's extension (its last letter replaced by _)
EXT = {"38_": "386", "bi_": "bin", "co_": "com", "cp_": "cpi", "dl_": "dll",
       "ex_": "exe", "gr_": "grp", "hl_": "hlp", "in_": "inf", "ls_": "lst",
       "ov_": "ovl", "pr_": "pro", "sy_": "sys", "tx_": "txt"}


def kwaj_expander():
    """Microsoft's KWAJ format (the upgrade's compressed files, its LZ+Huffman
    method): libmspack's decompressor, through ctypes."""
    try:
        lib = ctypes.CDLL("libmspack.so.0")
    except OSError:
        raise SystemExit("libmspack is needed for the compressed files (libmspack0)")
    lib.mspack_create_kwaj_decompressor.restype = ctypes.c_void_p
    d = lib.mspack_create_kwaj_decompressor(None)
    if not d:
        raise SystemExit("libmspack: no KWAJ decompressor")
    # struct mskwaj_decompressor: open, close, extract, decompress, last_error
    fn = ctypes.cast(d, ctypes.POINTER(ctypes.c_void_p))
    decompress = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_char_p)(fn[3])

    def expand(src, dst):
        if decompress(d, src.encode(), dst.encode()) != 0:
            raise SystemExit(f"{src}: libmspack could not expand it")
    return expand


def main():
    src, out = sys.argv[1], sys.argv[2]
    up = os.path.join(src, "upgrade")
    os.makedirs(os.path.join(out, "DOS"), exist_ok=True)

    with open(os.path.join(src, "disks", "144upg1.img"), "rb") as f:
        boot = f.read(512)
    if boot[3:11] != b"MSDOS5.0" or boot[510:] != b"\x55\xaa" or b"IO      SYSMSDOS   SYS" not in boot:
        raise SystemExit("144upg1.img: not the MS-DOS boot sector expected")
    open(os.path.join(out, "BOOT.BIN"), "wb").write(boot)

    for name in ("io.sys", "msdos.sys", "command.com"):
        data = open(os.path.join(up, name), "rb").read()
        open(os.path.join(out, name.upper()), "wb").write(data)

    expand = kwaj_expander()
    names = sorted(n for n in os.listdir(up) if n.lower() not in SKIP)
    for name in names:
        name = name.lower()
        base, ext = name.rsplit(".", 1)
        if ext.endswith("_") and ext not in EXT:
            raise SystemExit(f"{name}: what is it expanded to?")
        dst = os.path.join(out, "DOS", f"{base}.{EXT.get(ext, ext)}".upper())
        if ext in EXT:
            expand(os.path.join(up, name), dst)
        else:
            open(dst, "wb").write(open(os.path.join(up, name), "rb").read())
    print(f"MS-DOS 6.22: IO.SYS, MSDOS.SYS, COMMAND.COM, {len(names)} files in DOS")


if __name__ == "__main__":
    main()
