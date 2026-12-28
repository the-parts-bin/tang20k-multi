#include <string.h>
#include "../../../firmware/src/core_image.h"
#include "lib.h"

#define DOT " \u00b7 "

system_t lib_systems[LIB_SYSTEMS];
int lib_n;

static const struct { const char *stem, *name, *full; uint16_t colour; } s_known[] = {
    { "nes", "NES", "Nintendo Entertainment System", RGB(214, 52, 60) },
    { "snes", "SNES", "Super Nintendo Entertainment System", RGB(124, 98, 196) },
    { "gb", "Game Boy", "Nintendo Game Boy and Game Boy Color", RGB(122, 142, 44) },
    { "sms", "Master System", "Sega Master System", RGB(36, 84, 196) },
    { "gg", "Game Gear", "Sega Game Gear", RGB(28, 150, 160) },
    { "md", "Mega Drive", "Sega Mega Drive / Genesis", RGB(70, 76, 92) },
    { "pce", "PC Engine", "NEC PC Engine / TurboGrafx-16", RGB(236, 104, 36) },
    { "a2600", "Atari 2600", "Atari 2600 Video Computer System", RGB(168, 92, 48) },
    { "videopac", "Videopac", "Philips Videopac+ G7400 / Odyssey 2", RGB(190, 60, 140) },
    { "zx", "ZX Spectrum", "Sinclair ZX Spectrum 48K and 128K", RGB(198, 40, 88) },
    { "zx81", "ZX81", "Sinclair ZX81", RGB(96, 96, 104) },
    { "msx", "MSX", "MSX home computer", RGB(48, 104, 168) },
    { "c64", "C64", "Commodore 64", RGB(112, 92, 180) },
    { "vic20", "VIC-20", "Commodore VIC-20", RGB(60, 150, 170) },
    { "atarist", "Atari ST", "Atari ST", RGB(80, 150, 90) },
    { "amiga", "Amiga", "Commodore Amiga 500", RGB(210, 80, 60) },
    { "cpc", "Amstrad CPC", "Amstrad CPC 464 and 6128", RGB(44, 140, 90) },
    { "pcat", "PC/AT", "386 with VGA and Sound Blaster", RGB(46, 118, 220) },
    { "pcxt", "PC/XT", "80186 with VGA", RGB(222, 146, 40) },
};
#define KNOWN ((int)(sizeof(s_known) / sizeof(*s_known)))
static const uint16_t s_colours[] = { RGB(70, 170, 90), RGB(150, 80, 200), RGB(40, 170, 180), RGB(210, 90, 150) };

// The items from below, the text from above
static uint8_t *s_low, *s_high;
static xf_t s_xf;
static xf_read_t s_read;

// ---- Reading ahead: a directory comes sector by sector

#define AHEAD 16
static _Alignas(64) uint8_t s_ahead[512 * AHEAD];
static uint32_t s_ahead_at;

static int ahead(uint32_t lba, uint8_t *buf, uint32_t count)
{
    if (count != 1) return s_read(lba, buf, count);
    if (lba - s_ahead_at >= AHEAD) {
        s_ahead_at = 0xffffffff - AHEAD;
        uint32_t at = lba & ~(AHEAD - 1u);
        int r = s_read(at, s_ahead, AHEAD);
        if (r) return s_read(lba, buf, 1);      // (the card may end there)
        s_ahead_at = at;
    }
    memcpy(buf, s_ahead + 512 * (lba - s_ahead_at), 512);
    return 0;
}

// ---- Text

static int low(int c) { return c >= 'A' && c <= 'Z' ? c + 32 : c; }

static int order(const char *a, const char *b)
{
    while (*a && low((uint8_t)*a) == low((uint8_t)*b)) a++, b++;
    return low((uint8_t)*a) - low((uint8_t)*b);
}

static bool ends(const char *s, const char *with)
{
    size_t n = strlen(s), k = strlen(with);
    return n > k && !order(s + n - k, with);
}

static const char *keep(const char *s, int n)
{
    if (s_high - s_low < n + 1 + (int)sizeof(item_t)) return 0;
    s_high -= n + 1;
    memcpy(s_high, s, (size_t)n);
    s_high[n] = 0;
    return (const char *)s_high;
}

static char *add(char *p, char *end, const char *s)
{
    while (*s && p < end - 1) *p++ = *s++;
    *p = 0;
    return p;
}

static char *add_size(char *p, char *end, uint64_t size)
{
    static const char *const unit[] = { " KB", " MB", " GB", " TB" };
    uint32_t k = (uint32_t)(size >> 10);
    int u = 0, tenth = 0;
    for (; k >= 1024; k >>= 10, u++) tenth = (int)((k & 1023) * 10 >> 10);
    char t[12];
    int n = sizeof(t) - 1;
    t[n] = 0;
    if (k < 10 && tenth) t[--n] = (char)('0' + tenth), t[--n] = '.';
    do t[--n] = (char)('0' + k % 10); while (k /= 10);
    return add(add(p, end, t + n), end, unit[u]);
}

// "Legend of Zelda, The (U) [!].nes": The Legend of Zelda; 128 KB · (U)
static bool describe(item_t *it, uint64_t size)
{
    char t[XF_NAME_MAX + 8], note[XF_NAME_MAX + 24], *p;
    int n = (int)strlen(it->file), dot = n;
    while (dot > 0 && it->file[dot] != '.') dot--;
    if (dot > 0 && n - dot <= 5) n = dot;
    int cut = n;
    for (;;) {
        while (cut > 0 && it->file[cut - 1] == ' ') cut--;
        char c = cut ? it->file[cut - 1] : 0, open = c == ')' ? '(' : c == ']' ? '[' : 0;
        int k = cut - 1;
        while (open && k > 0 && it->file[k] != open) k--;
        if (!open || k <= 0) break;
        cut = k;
    }
    p = t;
    bool spaces = false;
    int the = 0;
    for (int i = 0; i < cut; i++) spaces |= it->file[i] == ' ';
    for (int i = 0; i + 5 <= cut && !the; i++) {
        if (!memcmp(it->file + i, ", The", 5) && (i + 5 == cut || it->file[i + 5] == ' ')) the = i;
    }
    if (the) p = add(p, t + sizeof(t), "The ");
    for (int i = 0; i < cut; i++) {
        if (the && i == the) i += 5;
        if (i < cut) *p++ = !spaces && it->file[i] == '_' ? ' ' : it->file[i];
    }
    it->title = keep(t, (int)(p - t));
    char *e = note + sizeof(note);
    p = add_size(note, e, size);
    while (cut < n && it->file[cut] == ' ') cut++;
    if (n - cut > 3 || (n > cut && memcmp(it->file + cut, "[!]", 3))) {
        p = add(p, e, DOT);
        for (; cut < n && p < e - 1; cut++) *p++ = it->file[cut];
        if (p - note > 4 && !memcmp(p - 4, " [!]", 4)) p -= 4;      // (a good dump: nothing to say)
    }
    it->note = keep(note, (int)(p - note));
    return it->title && it->note;
}

// ---- The covers' file (tools/covers.py)

typedef struct {
    char magic[4];
    uint16_t version, n, w, h;
    uint32_t index, data;       // sectors from the start
} cov_t;
#define COVER_SECTORS (COVER_W * COVER_H * 2 / 512)

// It may lie on the card in a few pieces
#define PIECES 32
static struct { xf_piece_t p[PIECES]; int n; } s_cov[LIB_SYSTEMS];

static int cov_read(const system_t *s, xf_read_t read, uint32_t at, uint8_t *buf, uint32_t count)
{
    const xf_piece_t *p = s_cov[s->cov].p, *e = p + s_cov[s->cov].n;
    for (; count && p < e; p++) {
        if (at >= p->sectors) {
            at -= p->sectors;
            continue;
        }
        uint32_t n = p->sectors - at < count ? p->sectors - at : count;
        int r = read(p->lba + at, buf, n);
        if (r) return r;
        buf += 512 * n;
        count -= n;
        at = 0;
    }
    return count ? XF_ERR_DAMAGED : 0;
}

static void cover_numbers(system_t *s)
{
    char path[40], *e = path + sizeof(path);
    xf_file_t f;
    cov_t h;
    add(add(add(path, e, "menu/"), e, s->folder + 7), e, ".cov");
    if (xf_open(&s_xf, path, &f) || f.dir) return;
    int pieces = xf_pieces(&s_xf, &f, s_cov[s->cov].p, PIECES);
    if (pieces < 0) return;
    s_cov[s->cov].n = pieces;
    uint32_t sectors = (uint32_t)((f.size + 511) / 512);
    uint32_t *idx = (uint32_t *)(((uintptr_t)s_low + 63) & ~(uintptr_t)63);
    if ((uint8_t *)idx + 512 > s_high || cov_read(s, s_read, 0, (uint8_t *)idx, 1)) return;
    memcpy(&h, idx, sizeof(h));
    uint32_t n = (h.n * 8u + 511) / 512;
    if (memcmp(h.magic, "T2CV", 4) || h.version != 1 || h.w != COVER_W || h.h != COVER_H || !h.n ||
        h.index > 64 || h.data > 1024 || h.index + n > h.data || h.data + (uint32_t)h.n * COVER_SECTORS > sectors ||
        (uint8_t *)idx + 512 * n > s_high || cov_read(s, s_read, h.index, (uint8_t *)idx, n)) return;
    for (int i = 0; i < s->n; i++) {
        uint32_t k = 2166136261u;
        for (const char *p = s->items[i].file; *p; p++) k = (k ^ (uint8_t)low((uint8_t)*p)) * 16777619u;
        uint32_t a = 0, b = h.n;
        while (a < b) {
            uint32_t m = (a + b) / 2;
            if (idx[2 * m] < k) a = m + 1;
            else b = m;
        }
        if (a < h.n && idx[2 * a] == k && idx[2 * a + 1] < h.n) s->items[i].cover_no = (uint16_t)idx[2 * a + 1];
    }
    s->cov_at = h.data;
}

// ---- The lists

static item_t *add_item(system_t *s, const char *file)
{
    item_t *it = &s->items[s->n];
    if ((uint8_t *)(it + 1) > s_high) return 0;
    *it = (item_t){ .file = file, .cover_no = NO_COVER };
    s->n++;
    s_low = (uint8_t *)(it + 1);
    return it;
}

static int an_image(void *ctx, const char *name, uint64_t size, bool dir)
{
    system_t *s = ctx;
    if (dir || name[0] == '.' || ends(name, ".jpg") || ends(name, ".jpeg") || ends(name, ".png") || ends(name, ".webp")) return 0;
    const char *file = keep(name, (int)strlen(name));
    if (!file || s->n >= NO_COVER) return XF_ERR_TOO_BIG;
    item_t *it = add_item(s, file);
    return it && describe(it, size) ? 0 : XF_ERR_TOO_BIG;
}

static void sort(item_t *a, int n)
{
    int gap = 1;
    while (gap < n / 3) gap = 3 * gap + 1;
    for (; gap; gap /= 3) {
        for (int i = gap; i < n; i++) {
            item_t x = a[i];
            int k = i;
            for (; k >= gap && order(x.file, a[k - gap].file) < 0; k -= gap) a[k] = a[k - gap];
            a[k] = x;
        }
    }
}

static int a_core(void *ctx, const char *name, uint64_t size, bool dir)
{
    (void)ctx; (void)size;
    if (dir || name[0] == '.' || !ends(name, ".t20") || lib_n == LIB_SYSTEMS) return 0;
    char path[XF_NAME_MAX + 8], *e = path + sizeof(path), *p = add(add(path, e, "cores/"), e, name);
    system_t *s = &lib_systems[lib_n];
    memset(s, 0, sizeof(*s));
    s->core = keep(path, (int)(p - path));
    s->name = keep(name, (int)strlen(name) - 4);
    if (!s->core || !s->name) return XF_ERR_TOO_BIG;
    s->full = "";
    lib_n++;
    return 0;
}

static int rank(const system_t *s)
{
    for (int i = 0; i < KNOWN; i++) if (!order(s->name, s_known[i].stem)) return i;
    return KNOWN;
}

static int system_items(system_t *s)
{
    static union { core_hdr_t h; uint8_t sec[1536]; } u;
    const core_hdr_t *h = &u.h;
    xf_file_t f;
    int r = xf_open(&s_xf, s->core, &f);
    if (r) return r;
    s->items = (item_t *)(((uintptr_t)s_low + 7) & ~(uintptr_t)7);
    if (f.dir || f.size < CORE_HDR_SIZE) return CORE_ERR_FORMAT;
    if ((r = s_read(s_xf.heap + ((f.first - 2) << s_xf.shift), u.sec, 2))) return r;
    if (memcmp(h->magic, "T20C", 4) || h->version != 1) return CORE_ERR_FORMAT;
    if (!(h->flags & CORE_FLAG_LAUNCH)) {
        item_t *it = add_item(s, "");
        if (!it) return XF_ERR_TOO_BIG;
        it->title = "Start";
        return 0;
    }
    char folder[32], *e = folder + sizeof(folder), *p = add(folder, e, "images/");
    const char *from = h->images[0] ? h->images : h->name;
    for (int i = 0; i < 23 && from[i]; i++) *p++ = from[i];
    if (!(s->folder = keep(folder, (int)(p - folder)))) return XF_ERR_TOO_BIG;
    r = xf_list(&s_xf, s->folder, an_image, s);
    if (r && r != XF_ERR_NOT_FOUND && r != XF_ERR_NAME) return r;
    sort(s->items, s->n);
    cover_numbers(s);
    if (!(h->flags & CORE_FLAG_NEED_IMAGE)) {
        item_t *it = add_item(s, "");
        if (!it) return XF_ERR_TOO_BIG;
        it->title = "The whole SD card";
        it->note = "Starts from the card itself";
    }
    return 0;
}

int lib_load(xf_read_t read, uint32_t at, uint32_t room)
{
    s_read = read;
    s_low = gfx_mem(at);
    s_high = s_low + room;
    s_ahead_at = 0xffffffff - AHEAD;
    lib_n = 0;
    int r = xf_mount(&s_xf, ahead);
    if (!r) r = xf_list(&s_xf, "cores", a_core, 0);
    if (r) {
        lib_n = 0;
        return r;
    }
    for (int i = 1; i < lib_n; i++) {
        system_t x = lib_systems[i];
        int k = i;
        for (; k > 0; k--) {
            const system_t *b = &lib_systems[k - 1];
            int d = rank(&x) - rank(b);
            if (d > 0 || (!d && order(x.name, b->name) >= 0)) break;
            lib_systems[k] = *b;
        }
        lib_systems[k] = x;
    }
    int out = 0;
    for (int i = 0; i < lib_n; i++) {
        system_t s = lib_systems[i];
        s.cov = i;
        int k = rank(&s);
        if (k < KNOWN) {
            s.name = s_known[k].name;
            s.full = s_known[k].full;
            s.colour = s_known[k].colour;
        } else {
            s.colour = s_colours[i % 4];
        }
        r = system_items(&s);
        if (r == CORE_ERR_FORMAT) continue;     // not a core
        if (r) {
            lib_n = 0;
            return r;
        }
        lib_systems[out++] = s;
    }
    lib_n = out;
    return 0;
}

void lib_image(const system_t *s, const item_t *it, char *out, int n)
{
    char *p = out, *e = out + n;
    *p = 0;
    if (it->file[0]) add(add(add(p, e, s->folder), e, "/"), e, it->file);
}

// ---- The covers

#define SLOTS 64
#define NEAR  26                // of the chosen one, to both sides
#define STEP  12                // sectors at once
static struct { pic_t pic; item_t *it; int system, no; } s_slot[SLOTS];
static int s_slots, s_job, s_done;      // the slot being filled, or -1; its sectors so far

void covers_init(uint32_t at, uint32_t room)
{
    uint32_t n = room / (COVER_W * COVER_H * 2);
    s_slots = n > SLOTS ? SLOTS : (int)n;
    for (int i = 0; i < s_slots; i++) {
        s_slot[i].pic = (pic_t){ at + (uint32_t)i * COVER_W * COVER_H * 2, COVER_W * 2, COVER_W, COVER_H };
        s_slot[i].it = 0;
    }
    s_job = -1;
}

void covers_forget(void)
{
    for (int i = 0; i < s_slots; i++) s_slot[i].it = 0;
    s_job = -1;
}

static int away(int slot, int system, int item)
{
    if (!s_slot[slot].it) return 1 << 30;
    int d = s_slot[slot].no - item;
    return s_slot[slot].system != system ? 1 << 29 : d < 0 ? -d : d;
}

int covers_step(xf_read_t read)
{
    int system, sel;
    if (!lib_n) return 0;
    menu_at(&system, &sel);
    system_t *s = &lib_systems[system];
    if (s_job >= 0 && away(s_job, system, sel) > NEAR) {
        s_slot[s_job].it = 0;
        s_job = -1;
    }
    if (s_job < 0) {
        if (!s->cov_at) return 0;
        int want = -1, d = 0;
        for (; d <= NEAR && want < 0; d++) {
            for (int k = sel + d; k >= sel - d; k -= d ? 2 * d : 1) {
                if (k >= 0 && k < s->n && s->items[k].cover_no != NO_COVER && !s->items[k].cover) {
                    want = k;
                    break;
                }
            }
        }
        if (want < 0) return 0;
        int far = 0;
        for (int i = 1; i < s_slots; i++) if (away(i, system, sel) > away(far, system, sel)) far = i;
        if (away(far, system, sel) < d) return 0;
        if (s_slot[far].it) {
            gfx_wait();     // it may be in the picture that is being drawn
            s_slot[far].it->cover = 0;
            s_slot[far].it->fade = 0;
        }
        s_slot[far].it = &s->items[want];
        s_slot[far].system = system;
        s_slot[far].no = want;
        s_job = far;
        s_done = 0;
    }
    uint8_t *p = gfx_mem(s_slot[s_job].pic.at);
    item_t *it = s_slot[s_job].it;
    int n = COVER_SECTORS - s_done < STEP ? COVER_SECTORS - s_done : STEP;
    int r = cov_read(s, read, s->cov_at + (uint32_t)it->cover_no * COVER_SECTORS + (uint32_t)s_done, p + 512 * s_done, (uint32_t)n);
    if (r) {
        s_slot[s_job].it = 0;
        s_job = -1;
        return r;
    }
    s_done += n;
    if (s_done == COVER_SECTORS) {
        gfx_flush(p, COVER_W * COVER_H * 2);
        it->cover = &s_slot[s_job].pic;
        s_job = -1;
    }
    return 1;
}
