#!/usr/bin/env python3
"""covers.py [--fetch] CARD [FOLDER...]: the graphical menu's covers (cores/launcher).

For every folder in CARD/images (or only those named) makes CARD/menu/FOLDER.cov
out of the pictures beside the images: NAME.cover.jpg (or .png, .webp; also
NAME.jpg ...) for NAME.nes and so on. Needs PIL. The originals stay, but the
menu doesn't need them.

With --fetch, images without a picture get one from libretro-thumbnails
(https://github.com/libretro-thumbnails), found by the title in the image's name; of
several regions' the one the name says, or else the American. They stay on this
computer (~/.cache/tang20k-covers) and only go into the .cov file. The games' names go out
as addresses of pictures, nothing else.

The file: 512 bytes of header ("T2CV", version 1, count, width, height, the index's
and the pictures' first sector), the index (FNV-1a of the image's name, ASCII
in lower case, and the picture's number, sorted), then the pictures, RGB565,
rows from the top. All in whole sectors; the menu takes it in up to 32 pieces.
"""
import argparse
import difflib
import hashlib
import json
import os
import re
import struct
import sys
import threading
import time
import unicodedata
import urllib.parse
import urllib.request
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor

W, H = 144, 192
PICTURES = (".jpg", ".jpeg", ".png", ".webp")

# What libretro calls the systems of our folders
LIBRETRO = {
    "nes": "Nintendo_-_Nintendo_Entertainment_System",
    "snes": "Nintendo_-_Super_Nintendo_Entertainment_System",
    "sms": "Sega_-_Master_System_-_Mark_III",
    "gg": "Sega_-_Game_Gear",
    "md": "Sega_-_Mega_Drive_-_Genesis",
    "gb": "Nintendo_-_Game_Boy",
    "gbc": "Nintendo_-_Game_Boy_Color",
    "pce": "NEC_-_PC_Engine_-_TurboGrafx_16",
    "a2600": "Atari_-_2600",
    "videopac": "Philips_-_Videopac",
    "zx": "Sinclair_-_ZX_Spectrum",
    "zx81": "Sinclair_-_ZX_81",
    "msx": "Microsoft_-_MSX",
    "c64": "Commodore_-_64",
    "vic20": "Commodore_-_VIC-20",
    "atarist": "Atari_-_ST",
    "amiga": "Commodore_-_Amiga",
    "cpc": "Amstrad_-_CPC",
}
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "tang20k-covers")
FRONTS = "Named_Boxarts/"


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "covers.py"}), timeout=30) as f:
        return f.read()


def title(name, short=False):
    """What is left of a name to compare: no tags, articles, punctuation; roman numbers as digits."""
    s = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode().lower()
    s = re.sub(r"[(\[].*?[)\]]", "", s).strip()
    if short:
        s = s.split(" - ")[0]
    if m := re.match(r"(.*?), (the|a|an)\b(.*)", s):
        s = m[1] + m[3]
    s = re.sub(r"\b(the|a|an|and)\b", " ", s.replace("&", " "))
    for a, b in (("viii", 8), ("vii", 7), ("vi", 6), ("iv", 4), ("iii", 3), ("ii", 2)):
        s = re.sub(rf"\b{a}\b", str(b), s)
    return re.sub(r"[^a-z0-9]", "", s)


def guess(t, titles):
    """The likeliest other spelling, or a name with something before or after it. Never
    another number: that would be another game."""
    def digits(x):
        return re.findall(r"\d+", x)
    best = max((x for x in titles if digits(x) == digits(t)), default="",
               key=lambda x: (score(t, x), x))
    return best if score(t, best) >= 0.87 else None


def score(a, b):
    a, b = sorted((a, b), key=len)
    if len(a) >= max(6, 0.35 * len(b)) and (b.startswith(a) or b.endswith(a)):
        return 0.87 + 0.13 * len(a) / len(b)
    if 2 * len(a) < 0.87 * (len(a) + len(b)):
        return 0
    return difflib.SequenceMatcher(None, a, b, autojunk=False).ratio()


REGIONS = {"U": "USA", "E": "Europe", "J": "Japan", "W": "World"}


def rank(name, image):
    """The smaller, the better a cover for the image, among those with its title."""
    tags = re.findall(r"\(([^)]*)\)", name)
    want = [REGIONS.get(t.strip(), t.strip()) for g in re.findall(r"\(([^)]*)\)", image) for t in g.split(",")]
    order = [w for w in want if w in REGIONS.values()] + ["USA", "World", "Europe", "Japan"]
    regions = {t.strip() for g in tags for t in g.split(",")}
    at = next((i for i, x in enumerate(order) if x in regions), len(order))
    odd = "[" in name or any(re.search(r"beta|proto|hack|demo|sample|aftermarket|pirate|unl", t, re.I) for t in tags)
    return odd, at, len(tags), len(name)


def listing(repo):
    """Every front cover there is: {name: (git's hash of the file, whether it is a link)}"""
    path = os.path.join(CACHE, repo + ".json")
    if not os.path.exists(path) or time.time() - os.path.getmtime(path) > 30 * 86400:
        d = get(f"https://api.github.com/repos/libretro-thumbnails/{repo}/git/trees/HEAD?recursive=1")
        if json.loads(d).get("truncated"):
            print(f"{repo}: the list of covers isn't complete", file=sys.stderr)
        save(path, d)
    with open(path, "rb") as f:
        tree = json.load(f)["tree"]
    return {t["path"][len(FRONTS):-4]: (t["sha"], t.get("mode") == "120000")
            for t in tree if t["path"].startswith(FRONTS) and t["path"].endswith(".png") and t["type"] == "blob"}


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.{os.getpid()}.{threading.get_ident()}.new"
    with open(tmp, "wb") as f:
        f.write(data)
    os.replace(tmp, path)


def download(repo, names, name):
    """The file's path in the cache, or None. Links lead to another name."""
    for _ in range(4):
        sha, link = names[name]
        path = os.path.join(CACHE, repo, sha + (".link" if link else ".png"))
        if not os.path.exists(path):
            q = urllib.parse.quote(FRONTS + name + ".png")
            try:
                d = get(f"https://raw.githubusercontent.com/libretro-thumbnails/{repo}/HEAD/{q}")
            except OSError as e:
                print(f"{name}: {e}", file=sys.stderr)
                return None
            if hashlib.sha1(b"blob %d\0" % len(d) + d).hexdigest() != sha:
                print(f"{name}: not what the list says", file=sys.stderr)
                return None
            save(path, d)
        if not link:
            return path
        with open(path, encoding="utf-8") as f:
            name = os.path.basename(f.read().strip())[:-4]
        if name not in names:
            return None
    return None


def fetch(system, images):
    """{image: a picture's path} for those that libretro has."""
    repo = LIBRETRO.get(system)
    if not repo:
        print(f"{system}: libretro's name for it isn't known here", file=sys.stderr)
        return {}
    names = listing(repo)
    full, short = {}, {}
    for n in names:
        full.setdefault(title(n), []).append(n)
        short.setdefault(title(n, True), set()).add(title(n))
    found, missing, guesses = {}, [], []
    for f in images:
        stem = os.path.splitext(f)[0]
        t = title(stem)
        if t not in full:       # a subtitle that only one of the two has, if it can only be that game
            for c in (short.get(t, set()), short.get(title(stem, True), set()) & {title(stem, True)}):
                if len(c) == 1:
                    t = next(iter(c))
                    break
        if t not in full and (g := guess(t, full)):
            guesses.append(f"{f} = {min(full[g], key=lambda n: rank(n, stem))}")
            t = g
        if t in full and t:
            found[f] = min(full[t], key=lambda n: rank(n, stem))
        else:
            missing.append(f)
    with ThreadPoolExecutor(8) as pool:
        once = sorted(set(found.values()))
        got = dict(zip(once, pool.map(lambda n: download(repo, names, n), once)))
    paths = {f: got[n] for f, n in found.items()}
    missing += [f for f, p in paths.items() if not p]
    if guesses:
        print(f"{system}: guessed\n  " + "\n  ".join(guesses))
    if missing:
        print(f"{system}: none for " + ", ".join(sorted(missing)))
    return {f: p for f, p in paths.items() if p}


def fnv(name):
    h = 2166136261
    for c in name.encode():
        h = ((h ^ (c + 32 if 65 <= c <= 90 else c)) * 16777619) & 0xFFFFFFFF
    return h


def picture(path):
    """Fills the cover; one of another shape is shown whole, on itself, blurred."""
    from PIL import Image, ImageEnhance, ImageFilter
    try:
        with Image.open(path) as f:
            f.draft("RGB", (2 * W, 2 * H))
            im = f.convert("RGB")
    except Exception as e:  # noqa: BLE001 (whatever is wrong with it)
        print(f"{path}: {e}", file=sys.stderr)
        return None

    def scaled(k):
        return im.resize((max(1, round(im.width * k)), max(1, round(im.height * k))), Image.Resampling.LANCZOS)
    kx, ky = W / im.width, H / im.height
    fill = scaled(max(kx, ky))
    x, y = (fill.width - W) // 2, (fill.height - H) // 2
    out = fill.crop((x, y, x + W, y + H))
    if max(kx, ky) / min(kx, ky) > 1.12:  # that would cut off too much
        out = ImageEnhance.Brightness(out.filter(ImageFilter.GaussianBlur(10))).enhance(0.5)
        fit = scaled(min(kx, ky))
        out.paste(fit, ((W - fit.width) // 2, (H - fit.height) // 2))
    # To 5, 6, 5 bits with an ordered dither
    bayer = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))
    d = out.tobytes()
    px = bytearray(2 * W * H)
    i = 0
    for yy in range(H):
        row = bayer[yy & 3]
        for xx in range(W):
            t = row[xx & 3]
            r, g, b = d[i], d[i + 1], d[i + 2]
            v = (r * 31 * 16 // 255 + t >> 4) << 11 | (g * 63 * 16 // 255 + t >> 4) << 5 | (b * 31 * 16 // 255 + t >> 4)
            px[i // 3 * 2] = v & 255
            px[i // 3 * 2 + 1] = v >> 8
            i += 3
    return bytes(px)


def pack(folder, out, pool, system=None):
    files = sorted(f for f in os.listdir(folder) if not f.startswith("."))
    low = {f.lower(): f for f in files}
    jobs, bare = [], []
    for f in files:
        stem, ext = os.path.splitext(f)
        if ext.lower() in PICTURES:
            continue
        for e in [m + p for m in (".cover", "") for p in PICTURES]:
            if (stem + e).lower() in low:
                jobs.append((f, os.path.join(folder, low[(stem + e).lower()])))
                break
        else:
            if os.path.isfile(os.path.join(folder, f)):
                bare.append(f)
    if system and bare:
        jobs += fetch(system, bare).items()
    done = [(fnv(f), p) for (f, _), p in zip(jobs, pool.map(picture, [j[1] for j in jobs], chunksize=8)) if p]
    if not done:
        return 0
    if len({h for h, _ in done}) != len(done):
        print(f"{folder}: two names with the same hash, one gets the other's cover", file=sys.stderr)
    index = b"".join(struct.pack("<II", h, i) for h, i in sorted((h, i) for i, (h, _) in enumerate(done)))
    index += bytes(-len(index) % 512)
    head = struct.pack("<4sHHHHII", b"T2CV", 1, len(done), W, H, 1, 1 + len(index) // 512).ljust(512, b"\0")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    tmp = out + ".new"
    with open(tmp, "wb") as o:
        os.posix_fallocate(o.fileno(), 0, 512 + len(index) + 2 * W * H * len(done))  # in few pieces
        o.write(head + index + b"".join(p for _, p in done))
        o.flush()
        os.fsync(o.fileno())
    os.replace(tmp, out)
    return len(done)


def main():
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument("--fetch", action="store_true")
    ap.add_argument("card")
    ap.add_argument("folders", nargs="*")
    o = ap.parse_args()
    try:
        import PIL  # noqa: F401
    except ImportError:
        sys.exit("covers.py needs PIL (python3-pil, or pip install pillow)")
    card = o.card
    if not os.path.isdir(os.path.join(card, "images")):
        sys.exit(f"{card} has no images folder")
    folders = o.folders or sorted(os.listdir(os.path.join(card, "images")))
    with ProcessPoolExecutor() as pool:
        for f in folders:
            d = os.path.join(card, "images", f)
            if os.path.isdir(d):
                n = pack(d, os.path.join(card, "menu", f + ".cov"), pool, f if o.fetch else None)
                print(f"{f}: {n} covers")


if __name__ == "__main__":
    main()
