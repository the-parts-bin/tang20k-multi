// The menu on a PC, through the 2D engine's model: preview OUT.ppm KEYS [CARD]
// CARD: a card's image, or just its exFAT partition's (sim/mkdisk.py).
// KEYS: l r u d; h e to the ends; < > a letter back or on; A to Z to that one;
// a start; f read the card again; . to let 16 ms pass, + a second; 1 the BL616
// takes the card, 2 gives it back, 3 says that the core is damaged. The
// picture is the last one. LAST=hash: what the BL616 says was started last.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../sim/blit_model.h"
#include "../app.h"
#include "../gfx.h"
#include "../lib.h"
#include "../link.h"
#include "../menu.h"
#include "../sd.h"

static _Alignas(64) uint8_t mem[8 << 20];
static blit_model_t s_m;
static long s_pixels, s_cmds;

void gfx_put(int reg, uint32_t v)
{
    if (reg == 4) { s_pixels += (long)(v & 2047) * (v >> 16 & 2047); s_cmds++; }
    blit_model(&s_m, mem, reg, v);
}
void gfx_wait(void) {}
int gfx_busy(void) { return 0; }
void gfx_flush(const void *p, uint32_t n) { (void)p; (void)n; }
uint8_t *gfx_mem(uint32_t o) { return mem + o; }

// The fonts are wherever the compiler put them: copied in on first use
uint32_t gfx_offset(const void *p)
{
    static const void *seen[8];
    for (int i = 0; i < 8; i++) {
        if (seen[i] == p) return 0x700000u + 0x20000u * (uint32_t)i;
        if (!seen[i]) {
            const font_t *f = p == font_small.a8 ? &font_small : p == font_medium.a8 ? &font_medium : &font_large;
            int h = 0;
            for (int c = 0; c < 256; c++) if (f->g[c].y + f->g[c].h > h) h = f->g[c].y + f->g[c].h;
            seen[i] = p;
            memcpy(mem + 0x700000u + 0x20000u * (uint32_t)i, p, (size_t)(h * f->width));
            return 0x700000u + 0x20000u * (uint32_t)i;
        }
    }
    abort();
}

// ---- The card and the BL616

static FILE *s_card;
static bool s_open;
static uint32_t s_us;

uint32_t app_us(void) { return s_us += 5; }

int sd_open(void)
{
    s_open = s_card != 0;
    return s_card ? 0 : -12;
}

void sd_close(void) { s_open = false; }

int sd_read(uint32_t lba, uint8_t *buf, uint32_t count)
{
    s_us += 150 + 180 * count;      // 24 MHz
    if (!s_open || ((uintptr_t)buf & 3)) {
        printf("WRONG: a read %s\n", s_open ? "to an odd address" : "from a card that isn't open");
        return -16;
    }
    return fseek(s_card, (long)lba * 512, SEEK_SET) || fread(buf, 512, count, s_card) != count ? -16 : 0;
}

bool link_card_wanted, link_card_back;
int link_error, link_error_what;
uint32_t link_last;
void link_poll(void) {}
void link_start(const char *core, const char *image) { printf("start [%s] [%s]\n", core, image); }
void link_card_free(void) { printf("%s\n", s_open ? "WRONG: the card is still open" : "the card is free"); }

uint32_t link_hash(uint32_t h, const char *s)
{
    do h = (h ^ (uint8_t)*s) * 16777619u; while (*s++);
    return h;
}

// ----

static int key(char c)
{
    static const struct { char c; int key; } to[] = {
        { 'l', KEY_LEFT }, { 'r', KEY_RIGHT }, { 'u', KEY_UP }, { 'd', KEY_DOWN }, { 'h', KEY_HOME }, { 'e', KEY_END },
        { '<', KEY_PREV_LETTER }, { '>', KEY_NEXT_LETTER }, { 'a', KEY_OK }, { 'f', KEY_RESCAN },
    };
    for (unsigned i = 0; i < sizeof(to) / sizeof(*to); i++) if (c == to[i].c) return to[i].key;
    return 0;
}

int main(int argc, char **argv)
{
    int shown = 0;
    long most = 0, most_cmds = 0;
    if (argc < 3) return 2;
    if (argc > 3 && !(s_card = fopen(argv[3], "rb"))) return perror(argv[3]), 1;
    if (getenv("LAST")) link_last = (uint32_t)strtoul(getenv("LAST"), 0, 0);
    app_init();
    for (const char *k = argv[2]; *k; k++) {
        if (key(*k)) app_key(key(*k));
        if (*k >= 'A' && *k <= 'Z') app_letter(*k);
        if (*k == '1') link_card_wanted = true;
        if (*k == '2') link_card_back = true;
        if (*k == '3') link_error = -22;
        for (int n = *k == '.' ? 1 : *k == '+' ? 62 : 0; n--; ) {
            s_pixels = s_cmds = 0;
            int r = app_frame(16);
            if (r >= 0) shown = r;
            if (s_pixels > most) most = s_pixels;
            if (s_cmds > most_cmds) most_cmds = s_cmds;
        }
    }
    printf("at most %ld pixels, %ld rectangles a frame\n", most, most_cmds);
    if (lib_n) {
        int a, b;
        menu_at(&a, &b);
        printf("at [%s]", lib_systems[a].name);
        if (lib_systems[a].n) {
            const item_t *it = &lib_systems[a].items[b];
            printf(" %d of %d [%s] [%s]%s", b + 1, lib_systems[a].n, it->title, it->note ? it->note : "", it->cover ? " with a cover" : "");
        }
        printf("\n");
    }
    FILE *f = fopen(argv[1], "wb");
    if (!f) return perror(argv[1]), 1;
    fprintf(f, "P6\n640 480\n255\n");
    for (int i = 0; i < 640 * 480; i++) {
        uint16_t c = ((uint16_t *)(mem + shown))[i];
        int r = c >> 11, g = c >> 5 & 63, b = c & 31;
        fputc(r << 3 | r >> 2, f); fputc(g << 2 | g >> 4, f); fputc(b << 3 | b >> 2, f);
    }
    fclose(f);
    printf("the picture is in %s\n", argv[1]);
    return 0;
}
