#!/usr/bin/env python3
"""Shareware games for the disk image, from the original archives (fetched
by scripts/fetch.sh into cache/games): unpacked into OUTDIR/<GAME>/, ready
to run, for tools/dosimg (make GAMES=1).

    mkgames.py CACHE/games OUTDIR [--extra SRC=NAME ...]

--extra copies a directory of your own (a game you have) into OUTDIR/NAME,
with what is below it, leaving out names that are not DOS 8.3 ones (with a
warning) and directories named FLOPPY (installation disks' images).

- WOLF3D: Wolfenstein 3D v1.4 shareware. WOLF3D.EXE is unpacked (LZEXE)
  and its startup's 286 check (id's C0.ASM: a PUSHF/POPF test of flag bit
  15, which an 8086 or 186 fails) is skipped: the JNS that jumps past
  "Sorry, this program requires a 286 or better." becomes a JMP. The rest
  of the game runs on a 186 (its 386 code only runs where it finds a 386).
- KEEN4, DUKE1, COSMO, BASH, JILL, SCORCH: Commander Keen 4, Duke Nukem
  (1991), Cosmo's Cosmic Adventure, Monster Bash, Jill of the Jungle,
  Scorched Earth, as they come.

id's and Apogee's installers (INSTALL.EXE with a .SHR archive) are not
run: unshr.py unpacks the .SHR (Monster Bash's is a self-extracting ZIP).
"""
import io
import os
import subprocess
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import unlzexe  # noqa: E402
import unshr    # noqa: E402

# (directory, archive, how)
GAMES = [
    ("WOLF3D", "1wolf14.zip", "shr"),
    ("KEEN4", "4keen14.zip", "shr"),
    ("DUKE1", "1duke20.zip", "shr"),
    ("COSMO", "1cosmo12.zip", "shr"),
    ("BASH", "1bash21.zip", "shrzip"),
    ("JILL", "jill12.zip", "zip"),
    ("SCORCH", "scorch15.zip", "zip"),
]
SKIP = {"INSTALL.EXE", "FILE_ID.DIZ"}

# Wolfenstein 3D's 286 check, in the unpacked WOLF3D.EXE: PUSHF, XOR AX,AX,
# PUSH AX, POPF, PUSHF, POP AX, POPF, OR AX,AX, JNS
WOLF_CHECK = bytes.fromhex("9c33c0509d9c589d0bc079")


def dos_name(n):
    base, _, ext = n.upper().rpartition(".") if "." in n else (n.upper(), "", "")
    ok = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-!#$%&'()@^`{}~")
    return 1 <= len(base) <= 8 and len(ext) <= 3 and set(base) <= ok and set(ext) <= ok


def zip_members(z):
    """The archive's files, each a plain 8.3 name (no directories)."""
    for info in z.infolist():
        if info.is_dir():
            continue
        name = info.filename
        if "/" in name or "\\" in name or not dos_name(name):
            raise SystemExit(f"unexpected member {name!r}")
        yield info, name.upper()


def unzip_into(path_or_file, dest):
    with zipfile.ZipFile(path_or_file) as z:
        members = [(info, name) for info, name in zip_members(z) if name not in SKIP]
        if isinstance(path_or_file, str) and any(i.compress_type not in (0, 8) for i, _ in members):
            # PKZIP 1's shrink and implode (Python's zipfile has neither): Info-ZIP's
            # unzip, for the names checked above
            subprocess.run(["unzip", "-qq", "-o", "-C", "-LL", path_or_file]
                           + [i.filename for i, _ in members] + ["-d", dest], check=True)
            for _, name in members:
                low = os.path.join(dest, name.lower())
                if os.path.exists(low):
                    os.rename(low, os.path.join(dest, name))
            return
        for info, name in members:
            with open(os.path.join(dest, name), "wb") as f:
                f.write(z.read(info))


def unshr_into(data, dest):
    pos = 0x3A
    while pos + 0xA8 < len(data):
        name = data[pos:pos + 0x80].split(b"\0")[0].decode("ascii")
        if not dos_name(name):
            raise SystemExit(f"unexpected entry {name!r}")
        size = int.from_bytes(data[pos + 0x88:pos + 0x8C], "little")
        with open(os.path.join(dest, name.upper()), "wb") as f:
            f.write(unshr.explode(data[pos + 0xA8:pos + 0xA8 + size]))
        pos += 0xA8 + size
    if pos != len(data):
        raise SystemExit("the .SHR archive does not end where its last entry does")


def patch_wolf3d(dest):
    exe = os.path.join(dest, "WOLF3D.EXE")
    plain, _ = unlzexe.unpack(open(exe, "rb").read())
    if plain.count(WOLF_CHECK) != 1:
        raise SystemExit("WOLF3D.EXE: the 286 check is not where it should be")
    i = plain.index(WOLF_CHECK) + len(WOLF_CHECK) - 1
    plain = plain[:i] + b"\xeb" + plain[i + 1:]      # JNS -> JMP SHORT
    open(exe, "wb").write(plain)


def copy_extra(src, dest):
    """A local directory into dest, 8.3 names only (upper case)."""
    os.makedirs(dest, exist_ok=True)
    for name in sorted(os.listdir(src)):
        path = os.path.join(src, name)
        if not dos_name(name):
            print(f"  left out (not an 8.3 name): {path}")
            continue
        if os.path.isdir(path):
            if name.upper() == "FLOPPY":
                print(f"  left out (installation disks): {path}")
                continue
            copy_extra(path, os.path.join(dest, name.upper()))
        elif os.path.isfile(path):
            with open(path, "rb") as f, open(os.path.join(dest, name.upper()), "wb") as o:
                o.write(f.read())


def main():
    args = sys.argv[1:]
    extras = []
    while "--extra" in args:
        i = args.index("--extra")
        extras.append(args[i + 1])
        del args[i:i + 2]
    src, out = args
    for e in extras:
        path, _, name = e.rpartition("=")
        if not path or not dos_name(name) or "." in name:
            raise SystemExit(f"--extra {e}: give SRC=NAME, NAME a DOS directory name")
        copy_extra(path, os.path.join(out, name.upper()))
        size = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(os.path.join(out, name.upper())) for f in fs)
        print(f"{name.upper():7s} (yours) {size // 1024:5d} KB")
    for game, archive, how in GAMES:
        dest = os.path.join(out, game)
        os.makedirs(dest, exist_ok=True)
        path = os.path.join(src, archive)
        if how == "zip":
            unzip_into(path, dest)
        else:
            with zipfile.ZipFile(path) as z:
                shrs = [(i, n) for i, n in zip_members(z) if n.endswith(".SHR")]
                if len(shrs) != 1:
                    raise SystemExit(f"{archive}: expected one .SHR")
                data = z.read(shrs[0][0])
            if how == "shr":
                unshr_into(data, dest)
            else:
                unzip_into(io.BytesIO(data), dest)
        if game == "WOLF3D":
            patch_wolf3d(dest)
        n = len(os.listdir(dest))
        size = sum(os.path.getsize(os.path.join(dest, f)) for f in os.listdir(dest))
        print(f"{game:7s} {n:3d} files, {size // 1024:5d} KB")


if __name__ == "__main__":
    main()
