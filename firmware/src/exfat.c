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
    x->write = NULL;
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
 * result, too) or there are no more (0). all: those after the last one, too. */
static int walk_all(xf_t *x, const xf_file_t *dir, bool all, int (*fn)(void *ctx, const uint8_t *e), void *ctx)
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
                if (x->sec[i] == 0 && !all) {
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

static int walk(xf_t *x, const xf_file_t *dir, int (*fn)(void *ctx, const uint8_t *e), void *ctx)
{
    return walk_all(x, dir, false, fn, ctx);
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
        b[n++] = (0xFF00 >> (more + 1) & 0xFF) | c >> 6 * more;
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

int xf_pieces(xf_t *x, const xf_file_t *f, xf_piece_t *p, int max)
{
    if (!f->size || f->size > (uint64_t)x->clusters << (9 + x->shift)) {
        return XF_ERR_DAMAGED;
    }
    uint32_t sectors = (uint32_t)((f->size + 511) / 512);
    uint32_t want = clusters_of(x, f->size), c = f->first;
    int k = 0;
    while (want) {
        uint32_t got, n = END_OF_CHAIN;
        if (k == max) {
            return XF_ERR_FRAGMENTED;
        }
        int r = run(x, f, c, want, &got, &n);
        if (r) {
            return r;
        }
        uint32_t s = got << x->shift;
        s = s < sectors ? s : sectors;
        p[k++] = (xf_piece_t){ lba_of(x, c), s };
        sectors -= s;
        want -= got;
        c = n;
    }
    return k;
}

/* --- A new file ------------------------------------------------------------ */

#define FLAG_FAT2  1 /* the volume's flags, in its first sector */
#define FLAG_DIRTY 2
#define FLAG_BAD   4
#define SET_MAX    (2 + (MAX_NAME + 14) / 15) /* entries of a file */
#define NO_DATE    0x00210000u                /* 1 January 1980: there is no clock */

static void put16(uint8_t *p, uint32_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void put32(uint8_t *p, uint32_t v) { put16(p, v); put16(p + 2, v >> 16); }

/* The sector in the cache, changed, to the card. */
static int store(xf_t *x)
{
    int r = x->write(x->cached, x->sec, 1);
    if (r) {
        x->cached = 0xFFFFFFFFu;
    }
    return r;
}

static int mark_dirty(xf_t *x, bool dirty)
{
    int r = cache(x, x->start);
    if (r) {
        return r;
    }
    x->sec[106] = (x->sec[106] & ~FLAG_DIRTY) | (dirty ? FLAG_DIRTY : 0);
    return store(x);
}

/* The root directory's entries for the volume itself. */
typedef struct {
    xf_file_t bitmap, upcase;
} system_t;

static int system_entry(void *ctx, const uint8_t *e)
{
    system_t *s = ctx;
    xf_file_t *f = e[0] == 0x81 && !(e[1] & 1) ? &s->bitmap : e[0] == 0x82 ? &s->upcase : NULL;
    if (f) {
        *f = (xf_file_t){ .first = le32(e + 20), .size = le64(e + 24), .chained = true };
    }
    return 0;
}

/* The next sector of a file read in order; c and s are the place, from
 * first and 0 on. */
static int next_sector(xf_t *x, const xf_file_t *f, uint32_t *c, uint32_t *s)
{
    if (!valid(x, *c)) {
        return XF_ERR_DAMAGED;
    }
    if (*s >> x->shift) {
        int r = next(x, f, *c, c);
        if (r) {
            return r;
        }
        *s = 0;
        if (!valid(x, *c)) {
            return XF_ERR_DAMAGED;
        }
    }
    return cache(x, lba_of(x, *c) + (*s)++);
}

/* The name's hash is that of its upper case, by the volume's own table: a
 * character for each, but 0xFFFF and n for n that have none. */
static int name_hash(xf_t *x, const xf_file_t *table, const uint16_t *name, uint32_t n, uint16_t *hash)
{
    static uint16_t up[MAX_NAME]; /* (the stack is small) */
    uint32_t c = table->first, s = 0, at = 0;
    bool skip = false;

    memcpy(up, name, n * 2);
    if (table->size > 65536 * 2) {
        return XF_ERR_DAMAGED;
    }
    for (uint32_t i = 0; i < table->size / 2; i++) {
        if (i % 256 == 0) {
            int r = next_sector(x, table, &c, &s);
            if (r) {
                return r;
            }
        }
        uint32_t v = le16(x->sec + i % 256 * 2);
        if (skip) {
            at += v;
            skip = false;
        } else if (v == 0xFFFF) {
            skip = true;
        } else {
            for (uint32_t k = 0; k < n; k++) {
                if (name[k] == at) {
                    up[k] = (uint16_t)v;
                }
            }
            at++;
        }
    }
    uint16_t h = 0;
    for (uint32_t k = 0; k < n * 2; k++) {
        h = (uint16_t)((h << 15 | h >> 1) + (up[k / 2] >> (k & 1) * 8 & 0xFF));
    }
    *hash = h;
    return 0;
}

/* Brings the bitmap's sector with cluster c into the cache. */
static int bitmap_at(xf_t *x, const xf_file_t *map, uint32_t c)
{
    uint32_t sector = (c - 2) / 4096, at = map->first;
    for (uint32_t k = sector >> x->shift; k; k--) {
        int r = valid(x, at) ? next(x, map, at, &at) : XF_ERR_DAMAGED;
        if (r) {
            return r;
        }
    }
    return valid(x, at) ? cache(x, lba_of(x, at) + (sector & ((1u << x->shift) - 1))) : XF_ERR_DAMAGED;
}

/* A cluster that is in use without any doubt has to be so in the bitmap, too. */
static int bitmap_knows(xf_t *x, const xf_file_t *map, uint32_t c)
{
    int r = valid(x, c) ? bitmap_at(x, map, c) : XF_ERR_DAMAGED;
    return r ? r : x->sec[(c - 2) / 8 % 512] >> ((c - 2) & 7) & 1 ? 0 : XF_ERR_DAMAGED;
}

/* The first want free clusters in a row. */
static int find_room(xf_t *x, const xf_file_t *map, uint32_t want, uint32_t *first)
{
    uint32_t c = map->first, s = 0, have = 0;
    for (uint32_t i = 0; i < x->clusters; i++) {
        if (i % 4096 == 0) {
            int r = next_sector(x, map, &c, &s);
            if (r) {
                return r;
            }
        }
        have = x->sec[i / 8 % 512] >> (i & 7) & 1 ? 0 : have + 1;
        if (have == want) {
            *first = i + 2 - (want - 1);
            return 0;
        }
    }
    return XF_ERR_FULL;
}

typedef struct {
    xf_t *x;
    uint32_t need, have;
    bool end; /* past the last entry: there must be nothing there */
    uint32_t lba[SET_MAX];
    uint16_t off[SET_MAX];
} slots_t;

static int slot_entry(void *ctx, const uint8_t *e)
{
    slots_t *t = ctx;
    if (t->end && e[0]) {
        return XF_ERR_DAMAGED;
    }
    if (t->have == t->need) {
        return 1; /* and the one after them ends the directory */
    }
    t->end |= !e[0];
    if (e[0] & 0x80) {
        t->have = 0;
        return 0;
    }
    t->lba[t->have] = t->x->cached;
    t->off[t->have++] = (uint16_t)(e - t->x->sec);
    return t->have == t->need && !t->end;
}

static int zero(xf_t *x, uint32_t lba, uint32_t count)
{
    static uint8_t none[2 * 512];
    int r = 0;
    for (uint32_t n; r == 0 && count; lba += n, count -= n) {
        n = count < 2 ? count : 2;
        r = x->write(lba, none, n);
    }
    return r;
}

/* The file or directory called p to end in parent; *f is what it is then. */
static int create(xf_t *x, const xf_file_t *parent, const uint8_t *p, const uint8_t *end, bool dir,
                  uint32_t size, xf_file_t *f)
{
    static uint8_t set[SET_MAX * 32];
    static uint16_t name[MAX_NAME + 1];
    uint16_t hash = 0;
    uint32_t n = 0, first;
    int r;

    while (p < end) {
        uint16_t u[2];
        int k = utf16(p, u);
        if (k == 0 || n + 1 + (u[1] != 0) > MAX_NAME) {
            return XF_ERR_NAME;
        }
        p += k;
        name[n++] = u[0];
        if (u[1]) {
            name[n++] = u[1];
        }
    }

    /* everything is looked up before anything is written */
    system_t sys = { 0 };
    xf_file_t root = { .first = x->root, .size = MAX_DIR, .dir = true, .chained = true };
    r = walk(x, &root, system_entry, &sys);
    if (r == 0 && (!sys.bitmap.first || !sys.upcase.first || sys.bitmap.size < (x->clusters + 7) / 8)) {
        r = XF_ERR_DAMAGED;
    }
    if (r == 0) {
        r = name_hash(x, &sys.upcase, name, n, &hash);
    }
    static slots_t t;
    t = (slots_t){ .x = x, .need = 2 + (n + 14) / 15 };
    if (r == 0) {
        r = walk_all(x, parent, true, slot_entry, &t);
        r = r < 0 ? r : t.have == t.need ? 0 : XF_ERR_FULL;
    }
    const uint32_t used[] = { x->root, sys.bitmap.first, sys.upcase.first, parent->first };
    for (int i = 0; r == 0 && i < 4; i++) {
        r = bitmap_knows(x, &sys.bitmap, used[i]);
    }
    uint32_t want = dir ? 1 : clusters_of(x, size);
    if (r == 0) {
        r = find_room(x, &sys.bitmap, want, &first);
    }
    if (r) {
        return r;
    }
    if (dir) {
        size = 512u << x->shift;
    }

    r = mark_dirty(x, true);
    if (r == 0) {
        r = zero(x, lba_of(x, first), (size + 511) / 512);
    }
    for (uint32_t c = first; r == 0 && c < first + want; c++) {
        r = bitmap_at(x, &sys.bitmap, c);
        if (r == 0) {
            x->sec[(c - 2) / 8 % 512] |= 1 << ((c - 2) & 7);
            if (c == first + want - 1 || (c - 1) % 4096 == 0) {
                r = store(x); /* the last in this sector */
            }
        }
    }
    if (r) {
        return r;
    }

    memset(set, 0, sizeof(set));
    set[0] = 0x85;
    set[1] = (uint8_t)(t.need - 1);
    set[4] = dir ? 0x10 : 0x20;
    put32(set + 8, NO_DATE);
    put32(set + 12, NO_DATE);
    put32(set + 16, NO_DATE);
    uint8_t *e = set + 32;
    e[0] = 0xC0;
    e[1] = 3; /* has clusters, and in one piece */
    e[3] = (uint8_t)n;
    put16(e + 4, hash);
    put32(e + 8, size);
    put32(e + 20, first);
    put32(e + 24, size);
    for (uint32_t i = 0; i < n; i++) {
        e = set + 32 * (2 + i / 15);
        e[0] = 0xC1;
        put16(e + 2 + 2 * (i % 15), name[i]);
    }
    uint16_t sum = 0;
    for (uint32_t i = 0; i < t.need; i++) {
        sum = sum_entry(sum, set + 32 * i, i == 0);
    }
    put16(set + 2, sum);
    /* from its end: until the first entry is there, the others mean nothing */
    for (uint32_t i = t.need; r == 0 && i--;) {
        r = cache(x, t.lba[i]);
        if (r == 0) {
            memcpy(x->sec + t.off[i], set + 32 * i, 32);
            if (i == 0 || t.lba[i - 1] != t.lba[i]) {
                r = store(x);
            }
        }
    }
    *f = (xf_file_t){ .first = first, .size = size, .dir = dir };
    return r ? r : mark_dirty(x, false);
}

int xf_create(xf_t *x, const char *path, uint32_t size)
{
    static char part[300];
    const uint8_t *p = (const uint8_t *)path;
    xf_file_t at = { .first = x->root, .size = MAX_DIR, .dir = true, .chained = true };

    int r = x->write && size ? cache(x, x->start) : XF_ERR_NAME;
    if (r) {
        return r;
    }
    if (x->sec[106] & (FLAG_FAT2 | FLAG_BAD)) {
        return XF_ERR_DAMAGED;
    }
    if (x->sec[106] & FLAG_DIRTY) {
        return XF_ERR_DIRTY;
    }
    for (;;) {
        while (*p == '/') {
            p++;
        }
        const uint8_t *end = p;
        while (*end && *end != '/') {
            end++;
        }
        uint32_t upto = (uint32_t)(end - (const uint8_t *)path);
        if (end == p || upto >= sizeof(part)) {
            return XF_ERR_NAME;
        }
        memcpy(part, path, upto);
        part[upto] = 0;
        xf_file_t f;
        r = lookup(x, part, &f);
        if (r == 0 && (!f.dir || !*end)) {
            return XF_ERR_NAME; /* it exists */
        }
        if (r == XF_ERR_NOT_FOUND) {
            r = create(x, &at, p, end, *end, size, &f);
        }
        if (r || !*end) {
            return r;
        }
        at = f;
        p = end;
    }
}
