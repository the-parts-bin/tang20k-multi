#pragma GCC optimize("O2") /* (the rest of the firmware is built for size) */
#include <stddef.h>
#include <string.h>
#include "core_image.h"

uint32_t core_crc32(uint32_t c, const uint8_t *d, uint32_t n)
{
    static const uint32_t t[16] = {
        0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac, 0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
        0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c, 0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c,
    };
    c = ~c;
    while (n--) {
        c ^= *d++;
        c = (c >> 4) ^ t[c & 15];
        c = (c >> 4) ^ t[c & 15];
    }
    return ~c;
}

/* --- LZMA, with lc = lp = pb = 0 and a window of CORE_CHUNK bytes ---------- */

#define STATES     12
#define PROB_INIT  1024

typedef struct {
    uint16_t choice[2], low[8], mid[8], high[256];
} len_probs_t;

static struct {
    /* all of it probabilities */
    struct {
        uint16_t match[STATES], rep[STATES], rep0[STATES], rep1[STATES], rep2[STATES], rep0_long[STATES];
        uint16_t slot[4][64], special[128], align[16];
        uint16_t literal[0x300];
        len_probs_t len, rep_len;
    } p;
    const uint8_t *in, *end;
    uint32_t range, code;
    bool overrun;
} z;
static uint8_t s_win[CORE_CHUNK];

static inline uint32_t rc_bit(uint16_t *p)
{
    if (z.range < (1u << 24)) {
        if (z.in >= z.end) {
            z.overrun = true;
        } else {
            z.code = z.code << 8 | *z.in++;
        }
        z.range <<= 8;
    }
    uint32_t bound = (z.range >> 11) * *p;
    if (z.code < bound) {
        z.range = bound;
        *p += (2048 - *p) >> 5;
        return 0;
    }
    z.range -= bound;
    z.code -= bound;
    *p -= *p >> 5;
    return 1;
}

static uint32_t rc_direct(uint32_t n)
{
    uint32_t v = 0;
    while (n--) {
        if (z.range < (1u << 24)) {
            if (z.in >= z.end) {
                z.overrun = true;
            } else {
                z.code = z.code << 8 | *z.in++;
            }
            z.range <<= 8;
        }
        z.range >>= 1;
        uint32_t b = z.code >= z.range;
        if (b) {
            z.code -= z.range;
        }
        v = v << 1 | b;
    }
    return v;
}

static uint32_t tree(uint16_t *p, uint32_t bits)
{
    uint32_t m = 1;
    for (uint32_t i = 0; i < bits; i++) {
        m = m << 1 | rc_bit(&p[m]);
    }
    return m - (1u << bits);
}

static uint32_t tree_reverse(uint16_t *p, uint32_t bits)
{
    uint32_t m = 1, v = 0;
    for (uint32_t i = 0; i < bits; i++) {
        uint32_t b = rc_bit(&p[m]);
        m = m << 1 | b;
        v |= b << i;
    }
    return v;
}

static uint32_t length(len_probs_t *l)
{
    /* (trees are indexed from 1: entry 0 of each array is unused) */
    if (!rc_bit(&l->choice[0])) {
        return 2 + tree(l->low, 3);
    }
    if (!rc_bit(&l->choice[1])) {
        return 10 + tree(l->mid, 3);
    }
    return 18 + tree(l->high, 8);
}

static int unlzma(const uint8_t *in, uint32_t in_len, uint32_t out_len, core_sink_t sink, void *ctx)
{
    uint32_t state = 0, rep[4] = { 0, 0, 0, 0 }, pos = 0, n;
    uint16_t *p = (uint16_t *)&z.p;

    for (uint32_t i = 0; i < sizeof(z.p) / 2; i++) {
        p[i] = PROB_INIT;
    }
    if (in_len < 5 || in[0] != 0) {
        return CORE_ERR_DATA;
    }
    z.code = (uint32_t)in[1] << 24 | in[2] << 16 | in[3] << 8 | in[4];
    z.range = 0xffffffff;
    z.in = in + 5;
    z.end = in + in_len;
    z.overrun = false;

#define PUT(b)                                                              \
    do {                                                                    \
        s_win[pos & (CORE_CHUNK - 1)] = (b);                                \
        pos++;                                                              \
        if (!(pos & (CORE_CHUNK - 1)) && sink(ctx, s_win, CORE_CHUNK)) {    \
            return CORE_ERR_SINK;                                           \
        }                                                                   \
    } while (0)

    while (pos < out_len) {
        if (z.overrun) {
            return CORE_ERR_DATA;
        }
        if (!rc_bit(&z.p.match[state])) {
            uint32_t s = 1;
            if (state >= 7) {
                uint32_t m = s_win[(pos - rep[0] - 1) & (CORE_CHUNK - 1)];
                do {
                    uint32_t mb = m >> 7 & 1;
                    m <<= 1;
                    uint32_t b = rc_bit(&z.p.literal[((1 + mb) << 8) + s]);
                    s = s << 1 | b;
                    if (mb != b) {
                        break;
                    }
                } while (s < 0x100);
            }
            while (s < 0x100) {
                s = s << 1 | rc_bit(&z.p.literal[s]);
            }
            PUT((uint8_t)s);
            state = state < 4 ? 0 : state < 10 ? state - 3 : state - 6;
            continue;
        }
        if (!rc_bit(&z.p.rep[state])) {
            rep[3] = rep[2];
            rep[2] = rep[1];
            rep[1] = rep[0];
            n = length(&z.p.len);
            state = state < 7 ? 7 : 10;
            uint32_t slot = tree(z.p.slot[n < 6 ? n - 2 : 3], 6);
            uint32_t d = slot;
            if (slot >= 4) {
                uint32_t bits = (slot >> 1) - 1;
                d = (2 | (slot & 1)) << bits;
                if (slot < 14) {
                    d += tree_reverse(&z.p.special[d - slot], bits);
                } else {
                    d += rc_direct(bits - 4) << 4;
                    d += tree_reverse(z.p.align, 4);
                }
            }
            rep[0] = d;
        } else {
            if (!rc_bit(&z.p.rep0[state])) {
                if (!rc_bit(&z.p.rep0_long[state])) {
                    if (rep[0] >= pos || rep[0] >= CORE_CHUNK) {
                        return CORE_ERR_DATA;
                    }
                    state = state < 7 ? 9 : 11;
                    PUT(s_win[(pos - rep[0] - 1) & (CORE_CHUNK - 1)]);
                    continue;
                }
            } else {
                uint32_t d;
                if (!rc_bit(&z.p.rep1[state])) {
                    d = rep[1];
                } else {
                    if (!rc_bit(&z.p.rep2[state])) {
                        d = rep[2];
                    } else {
                        d = rep[3];
                        rep[3] = rep[2];
                    }
                    rep[2] = rep[1];
                }
                rep[1] = rep[0];
                rep[0] = d;
            }
            n = length(&z.p.rep_len);
            state = state < 7 ? 8 : 11;
        }
        if (rep[0] >= pos || rep[0] >= CORE_CHUNK || n > out_len - pos) {
            return CORE_ERR_DATA;
        }
        while (n--) {
            PUT(s_win[(pos - rep[0] - 1) & (CORE_CHUNK - 1)]);
        }
    }
    if (z.overrun) {
        return CORE_ERR_DATA;
    }
    if ((pos & (CORE_CHUNK - 1)) && sink(ctx, s_win, pos & (CORE_CHUNK - 1))) {
        return CORE_ERR_SINK;
    }
    return 0;
}

/* --- Core files ------------------------------------------------------------ */

_Static_assert(offsetof(core_hdr_t, images) == 836 && offsetof(core_hdr_t, save_patch) == CORE_HDR_SIZE, "mkcore.py's layout");

int core_check(const uint8_t *file, uint32_t len)
{
    const core_hdr_t *h = (const core_hdr_t *)file;
    if (len < CORE_HDR_SIZE || memcmp(h->magic, "T20C", 4) || h->version != 1 ||
        h->hdr_size != (h->flags & CORE_FLAG_SAVE ? CORE_HDR_SAVE : CORE_HDR_SIZE) || len < h->hdr_size ||
        h->packed_len > len - h->hdr_size || h->raw_len == 0 || h->sum_off + 2 > h->raw_len) {
        return CORE_ERR_FORMAT;
    }
    if (core_crc32(0, file + h->hdr_size, h->packed_len) != h->packed_crc32) {
        return CORE_ERR_CRC;
    }
    return 0;
}

uint64_t core_params(uint32_t base, uint32_t sectors)
{
    return sectors ? 1ull << 63 | (uint64_t)(sectors & 0x0fffffff) << 32 | base : 0;
}

/* Parameter bit i, of 96: what it changes if it is set, NULL if it isn't. */
static const core_patch_t *patch(const core_hdr_t *h, uint64_t params, uint32_t save, int i)
{
    if (i < 64) {
        return params >> i & 1 ? &h->patch[i] : NULL;
    }
    return save >> (i - 64) & 1 ? &h->save_patch[i - 64] : NULL;
}

uint32_t core_checksum(const uint8_t *file, uint64_t params, uint32_t save)
{
    const core_hdr_t *h = (const core_hdr_t *)file;
    uint32_t c = h->checksum;
    for (int i = 0; i < 96; i++) {
        const core_patch_t *p = patch(h, params, save, i);
        if (p) {
            c -= 1u << p->weight;
        }
    }
    return c;
}

typedef struct {
    const core_hdr_t *h;
    uint64_t params;
    uint32_t save;
    core_sink_t sink;
    void *ctx;
    uint32_t pos, crc;
    uint8_t held[CORE_CHUNK];
} patcher_t;
static patcher_t s_p;

static uint8_t rev8(uint8_t b)
{
    b = (uint8_t)(b >> 4 | b << 4);
    b = (uint8_t)((b & 0xcc) >> 2 | (b & 0x33) << 2);
    return (uint8_t)((b & 0xaa) >> 1 | (b & 0x55) << 1);
}

static int patch_chunk(void *ctx, uint8_t *data, uint32_t len)
{
    patcher_t *p = ctx;
    const core_hdr_t *h = p->h;

    p->crc = core_crc32(p->crc, data, len);
    if (p->params || p->save) {
        /* on a copy: the window has to keep what the packer saw */
        memcpy(p->held, data, len);
        data = p->held;
#define AT(o) if ((o) - p->pos < len) data[(o) - p->pos]
        for (int i = 0; i < 96; i++) {
            const core_patch_t *c = patch(h, p->params, p->save, i);
            if (c) {
                AT(c->off) ^= c->mask;
                AT(c->crc_off) ^= c->crc[0];
                AT(c->crc_off + 1) ^= c->crc[1];
            }
        }
        if (h->sum_off - p->pos < len || h->sum_off + 1 - p->pos < len) {
            uint32_t fall = h->checksum - core_checksum((const uint8_t *)h, p->params, p->save);
            static uint16_t sum; /* (its two bytes may be in different chunks) */
            if (h->sum_off - p->pos < len) {
                uint32_t o = h->sum_off - p->pos;
                sum = (uint16_t)(h->sum - fall);
                data[o] = rev8((uint8_t)(sum >> 8));
            }
            AT(h->sum_off + 1) = rev8((uint8_t)sum);
        }
    }
    p->pos += len;
    return p->sink ? p->sink(p->ctx, data, len) : 0;
}

int core_unpack(const uint8_t *file, uint64_t params, uint32_t save, core_sink_t sink, void *ctx)
{
    const core_hdr_t *h = (const core_hdr_t *)file;
    if ((params && !(h->flags & CORE_FLAG_LAUNCH)) || (save && !(h->flags & CORE_FLAG_SAVE))) {
        return CORE_ERR_NO_LAUNCH;
    }
    s_p.h = h;
    s_p.params = params;
    s_p.save = save;
    s_p.sink = sink;
    s_p.ctx = ctx;
    s_p.pos = 0;
    s_p.crc = 0;
    int r = unlzma(file + h->hdr_size, h->packed_len, h->raw_len, patch_chunk, &s_p);
    if (r == 0 && s_p.crc != h->raw_crc32) {
        r = CORE_ERR_CRC;
    }
    return r;
}
