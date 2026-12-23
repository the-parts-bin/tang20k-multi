#include <string.h>
#include "exfat.h"

#define END_OF_CHAIN 0xFFFFFFFFu
#define MAX_DIR      (256u << 20) /* bytes, by the specification */
#define MAX_NAME     255

static uint32_t le16(const uint8_t *p) { return p[0] | p[1] << 8; }
static uint32_t le32(const uint8_t *p) { return le16(p) | le16(p + 2) << 16; }
static uint64_t le64(const uint8_t *p) { return le32(p) | (uint64_t)le32(p + 4) << 32; }

static int cache(xf_t *x, uint32_t lba)
{
    if (x->cached == lba) {
        return 0;
    }
    x->cached = 0xFFFFFFFFu;
    int r = x->read(lba, x->sec, 1);
    if (r == 0) {
        x->cached = lba;
    }
    return r;
}

/* --- The volume ------------------------------------------------------------ */

static int try_volume(xf_t *x, uint32_t start)
{
    int r = cache(x, start);
    if (r) {
        return r;
    }
    const uint8_t *b = x->sec;
    if (memcmp(b + 3, "EXFAT   ", 8) || b[510] != 0x55 || b[511] != 0xAA) {
        return XF_ERR_NO_FS;
    }
    uint64_t sectors = le64(b + 72);
    uint32_t fat = le32(b + 80), fat_len = le32(b + 84), heap = le32(b + 88);
    x->clusters = le32(b + 92);
    x->root = le32(b + 96);
    x->shift = b[109];
    /* 512-byte sectors, one FAT, and everything inside what 32 bits reach */
    if (b[108] != 9 || x->shift > 16 || b[110] != 1 || sectors > 0xFFFFFFFFu - start ||
        x->clusters > 0xFFFFFFF5u || fat < 24 || (uint64_t)fat + fat_len > heap ||
        ((uint64_t)x->clusters + 2) * 4 > (uint64_t)fat_len * 512 ||
        heap + ((uint64_t)x->clusters << x->shift) > sectors) {
        return XF_ERR_DAMAGED;
    }
    x->start = start;
    x->sectors = (uint32_t)sectors;
    x->fat = start + fat;
    x->heap = start + heap;
    return 0;
}

int xf_mount(xf_t *x, xf_read_t read)
{
    x->read = read;
    x->cached = 0xFFFFFFFFu;
    int r = try_volume(x, 0);
    if (r != XF_ERR_NO_FS) {
        return r;
    }
    if (x->sec[510] != 0x55 || x->sec[511] != 0xAA) {
        return XF_ERR_NO_FS;
    }
    uint32_t start[4];
    for (int i = 0; i < 4; i++) {
        const uint8_t *e = x->sec + 446 + 16 * i;
        start[i] = e[4] == 0x07 ? le32(e + 8) : 0;
    }
    for (int i = 0; i < 4; i++) {
        if (start[i]) {
            r = try_volume(x, start[i]);
            if (r != XF_ERR_NO_FS) {
                return r;
            }
        }
    }
    return XF_ERR_NO_FS;
}

/* --- Clusters -------------------------------------------------------------- */

static bool valid(const xf_t *x, uint32_t c)
{
    return c >= 2 && c - 2 < x->clusters;
}

static uint32_t lba_of(const xf_t *x, uint32_t c)
{
    return x->heap + ((c - 2) << x->shift);
}

/* The cluster after c; END_OF_CHAIN after the last one. */
static int next(xf_t *x, const xf_file_t *f, uint32_t c, uint32_t *n)
{
    if (!f->chained) {
        *n = c + 1;
        return 0;
    }
    int r = cache(x, x->fat + c / 128);
    if (r) {
        return r;
    }
    *n = le32(x->sec + c % 128 * 4);
    return *n == END_OF_CHAIN || valid(x, *n) ? 0 : XF_ERR_DAMAGED;
}

/* --- Directories ----------------------------------------------------------- */

/* One character of UTF-8 as one or two UTF-16 units in u; how many bytes it
 * took, 0 if it isn't one. */
static int utf16(const uint8_t *s, uint16_t u[2])
{
    uint32_t c = s[0];
    int n = c < 0x80 ? 1 : c >> 5 == 6 ? 2 : c >> 4 == 14 ? 3 : c >> 3 == 30 ? 4 : 0;
    u[1] = 0;
    if (n > 1) {
        c &= 0x7F >> n;
        for (int i = 1; i < n; i++) {
            if (s[i] >> 6 != 2) {
                return 0;
            }
            c = c << 6 | (s[i] & 0x3F);
        }
    }
    if (c >= 0x10000) {
        c -= 0x10000;
        u[0] = 0xD800 | (c >> 10 & 0x3FF);
        u[1] = 0xDC00 | (c & 0x3FF);
    } else {
        u[0] = c;
    }
    return n;
}

static uint32_t upper(uint32_t c)
{
    return c >= 'a' && c <= 'z' ? c - 32 : c;
}

typedef struct {
    const uint8_t *name; /* what is looked for, up to name_end */
    const uint8_t *name_end;
    /* the entry set being read */
    uint32_t left;       /* secondary entries still to come */
    uint16_t sum, want_sum;
    bool dir, stream, match;
    const uint8_t *at;   /* how far the name is compared */
    uint16_t half;       /* the second half of a surrogate pair */
    uint32_t units;      /* of its name, not compared yet */
    xf_file_t f;
} find_t;

static uint16_t sum_entry(uint16_t s, const uint8_t *e, bool primary)
{
    for (int i = 0; i < 32; i++) {
        if (!primary || (i != 2 && i != 3)) {
            s = (uint16_t)((s << 15 | s >> 1) + e[i]);
        }
    }
    return s;
}

static void compare(find_t *d, uint32_t unit)
{
    uint16_t u[2] = { d->half, 0 };
    if (d->half) {
        d->half = 0;
    } else {
        int n = d->at < d->name_end ? utf16(d->at, u) : 0;
        if (n == 0) {
            d->match = false;
            return;
        }
        d->at += n;
        d->half = u[1];
    }
    if (upper(u[0]) != upper(unit)) {
        d->match = false;
    }
}

/* One directory entry: 1 if it completes the one looked for. */
static int entry(void *ctx, const uint8_t *e)
{
    find_t *d = ctx;
    if (e[0] == 0x85) {
        d->left = e[1];
        d->want_sum = le16(e + 2);
        d->sum = sum_entry(0, e, true);
        d->dir = e[4] & 0x10;
        d->stream = false;
        d->match = true;
        d->at = d->name;
        d->half = 0;
        d->units = 0;
        return 0;
    }
    if (!d->left || !(e[0] & 0x80) || !(e[0] & 0x40)) {
        d->left = 0; /* deleted, or something else (bitmap, label...) */
        return 0;
    }
    d->sum = sum_entry(d->sum, e, false);
    d->left--;
    if (e[0] == 0xC0 && !d->stream) {
        d->stream = true;
        d->units = e[3];
        d->f.dir = d->dir;
        d->f.chained = !(e[1] & 2);
        d->f.first = le32(e + 20);
        d->f.size = le64(e + 24);
    } else if (e[0] == 0xC1) {
        for (int i = 0; i < 15 && d->units && d->match; i++, d->units--) {
            compare(d, le16(e + 2 + 2 * i));
        }
    }
    return d->left == 0 && d->stream && d->match && !d->units && !d->half && d->at == d->name_end &&
           d->sum == d->want_sum;
}

/* Every entry of a directory to fn, until it returns nonzero (that is the
 * result, too) or there are no more (0). */
static int walk(xf_t *x, const xf_file_t *dir, int (*fn)(void *ctx, const uint8_t *e), void *ctx)
{
    uint32_t c = dir->first;
    uint32_t left = (uint32_t)(dir->size / 512); /* also ends a chain that is a loop */

    while (c != END_OF_CHAIN && left) {
        if (!valid(x, c)) {
            return XF_ERR_DAMAGED;
        }
        for (uint32_t s = 0; s < 1u << x->shift && left; s++, left--) {
            int r = cache(x, lba_of(x, c) + s);
            if (r) {
                return r;
            }
            for (int i = 0; i < 512; i += 32) {
                if (x->sec[i] == 0) {
                    return 0; /* nothing after this */
                }
                r = fn(ctx, x->sec + i);
                if (r) {
                    return r;
                }
            }
        }
        int r = left ? next(x, dir, c, &c) : 0;
        if (r) {
            return r;
        }
    }
    return 0;
}

/* What path names, a directory or a file. */
static int lookup(xf_t *x, const char *path, xf_file_t *f)
{
    const uint8_t *p = (const uint8_t *)path;
    *f = (xf_file_t){ .first = x->root, .size = MAX_DIR, .dir = true, .chained = true };
    for (;;) {
        while (*p == '/') {
            p++;
        }
        if (!*p) {
            break;
        }
        const uint8_t *end = p;
        while (*end && *end != '/') {
            end++;
        }
        if (!f->dir) {
            return XF_ERR_NOT_FOUND;
        }
        if (f->size > MAX_DIR) {
            return XF_ERR_DAMAGED;
        }
        find_t d = { .name = p, .name_end = end };
        int r = walk(x, f, entry, &d);
        if (r != 1) {
            return r ? r : XF_ERR_NOT_FOUND;
        }
        *f = d.f;
        p = end;
    }
    return 0;
}

int xf_open(xf_t *x, const char *path, xf_file_t *f)
{
    int r = lookup(x, path, f);
    return r ? r : f->dir ? XF_ERR_NAME : 0;
}

typedef struct {
    uint32_t left, units, high; /* high: the first half of a surrogate pair */
    uint16_t sum, want_sum;
    bool dir, hidden, stream;
    uint64_t size;
    uint32_t len;
    char name[XF_NAME_MAX + 1];
    xf_list_t fn;
    void *ctx;
} list_t;

static void utf8(list_t *l, uint32_t c)
{
    uint8_t b[4];
    uint32_t n = 0;
    if (c >> 10 == 0xD800 >> 10) {
        l->high = c;
        return;
    }
    if (c >> 10 == 0xDC00 >> 10 && l->high) {
        c = 0x10000 + ((l->high & 0x3FF) << 10 | (c & 0x3FF));
    }
    l->high = 0;
    if (c < 0x80) {
        b[n++] = c;
    } else {
        int more = c < 0x800 ? 1 : c < 0x10000 ? 2 : 3;
        b[n++] = (0xF00 >> more & 0xFF) | c >> 6 * more;
        while (more--) {
            b[n++] = 0x80 | (c >> 6 * more & 0x3F);
        }
    }
    if (l->len + n > XF_NAME_MAX) {
        l->len = XF_NAME_MAX + 1; /* too long: not listed */
        return;
    }
    memcpy(l->name + l->len, b, n);
    l->len += n;
}

static int list_entry(void *ctx, const uint8_t *e)
{
    list_t *l = ctx;
    if (e[0] == 0x85) {
        l->left = e[1];
        l->want_sum = le16(e + 2);
        l->sum = sum_entry(0, e, true);
        l->dir = e[4] & 0x10;
        l->hidden = e[4] & 0x06; /* or a system file */
        l->stream = false;
        l->units = l->len = l->high = 0;
        return 0;
    }
    if (!l->left || (e[0] & 0xC0) != 0xC0) {
        l->left = 0;
        return 0;
    }
    l->sum = sum_entry(l->sum, e, false);
    l->left--;
    if (e[0] == 0xC0 && !l->stream) {
        l->stream = true;
        l->units = e[3];
        l->size = le64(e + 24);
    } else if (e[0] == 0xC1) {
        for (int i = 0; i < 15 && l->units; i++, l->units--) {
            utf8(l, le16(e + 2 + 2 * i));
        }
    }
    if (l->left || !l->stream || l->units || l->hidden || !l->len || l->len > XF_NAME_MAX ||
        l->sum != l->want_sum) {
        return 0;
    }
    l->name[l->len] = 0;
    return l->fn(l->ctx, l->name, l->size, l->dir);
}

int xf_list(xf_t *x, const char *path, xf_list_t fn, void *ctx)
{
    xf_file_t f;
    int r = lookup(x, path, &f);
    if (r) {
        return r;
    }
    if (!f.dir) {
        return XF_ERR_NAME;
    }
    list_t l = { .fn = fn, .ctx = ctx };
    return walk(x, &f, list_entry, &l);
}

/* --- Files ----------------------------------------------------------------- */

/* The clusters from c on that lie in one piece, at most want of them; *n is
 * the one after (nothing useful when *got is want). */
static int run(xf_t *x, const xf_file_t *f, uint32_t c, uint32_t want, uint32_t *got, uint32_t *n)
{
    if (!valid(x, c)) {
        return XF_ERR_DAMAGED;
    }
    *got = 1;
    if (!f->chained) {
        if (want > x->clusters - (c - 2)) {
            return XF_ERR_DAMAGED;
        }
        *got = want;
        return 0;
    }
    for (; *got < want; ++*got, c = *n) {
        int r = next(x, f, c, n);
        if (r) {
            return r;
        }
        if (*n != c + 1) {
            break;
        }
    }
    return 0;
}

static uint32_t clusters_of(const xf_t *x, uint64_t size)
{
    return (uint32_t)((size + ((uint64_t)512 << x->shift) - 1) >> (9 + x->shift));
}

int xf_load(xf_t *x, const xf_file_t *f, uint8_t *buf, uint32_t max)
{
    if (f->size > max) {
        return XF_ERR_TOO_BIG;
    }
    uint32_t sectors = (uint32_t)(f->size + 511) / 512;
    uint32_t want = clusters_of(x, f->size), c = f->first;
    while (want) {
        uint32_t got, n = END_OF_CHAIN;
        int r = run(x, f, c, want, &got, &n);
        if (r) {
            return r;
        }
        uint32_t s = got << x->shift;
        s = s < sectors ? s : sectors;
        r = x->read(lba_of(x, c), buf, s);
        if (r) {
            return r;
        }
        buf += s * 512;
        sectors -= s;
        want -= got;
        c = n;
    }
    return 0;
}

int xf_extent(xf_t *x, const xf_file_t *f, uint32_t *lba, uint32_t *sectors)
{
    if (!f->size) {
        return XF_ERR_DAMAGED;
    }
    if (f->size > (uint64_t)x->clusters << (9 + x->shift)) {
        return XF_ERR_DAMAGED;
    }
    uint32_t want = clusters_of(x, f->size), got, n;
    int r = run(x, f, f->first, want, &got, &n);
    if (r) {
        return r;
    }
    if (got != want) {
        return XF_ERR_FRAGMENTED;
    }
    *lba = lba_of(x, f->first);
    *sectors = (uint32_t)((f->size + 511) / 512); /* the rest of the last one is the file's too */
    return 0;
}
