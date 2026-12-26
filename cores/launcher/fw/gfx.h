// Drawing with the 2D engine (rtl/blit.sv). Everything is queued: what is
// drawn from must stay as it is until gfx_wait().
//
// Pictures are byte offsets in SDRAM with a stride. Nothing but the engine
// writes to them, or gfx_flush() has to follow what the CPU wrote.
#pragma once
#include <stdint.h>

#define SCREEN_W 640
#define SCREEN_H 480

typedef struct {
    uint32_t at;        // byte offset in SDRAM
    int      stride;    // bytes
    int      w, h;
} pic_t;

typedef struct {
    const uint8_t *a8;  // the glyphs' coverage, in rows of width bytes
    int      width;
    uint8_t  height, ascent;
    struct { uint16_t x, y; uint8_t w, h, advance; int8_t left, top; } g[256];
} font_t;               // tools/mkfont.py; Latin-1

extern const font_t font_small, font_medium, font_large;

#define RGB(r, g, b) ((uint16_t)((r) >> 3 << 11 | (g) >> 2 << 5 | (b) >> 3))
#define OPAQUE 256

// To the engine, or to its model on a PC (host/)
void gfx_put(int reg, uint32_t v);
void gfx_wait(void);
int  gfx_busy(void);
void gfx_flush(const void *p, uint32_t n);
uint32_t gfx_offset(const void *p);
uint8_t *gfx_mem(uint32_t offset);

void gfx_init(uint32_t at);     // GFX_ROOM bytes of SDRAM for corners and shadows
#define GFX_ROOM 0x2000u

void gfx_target(const pic_t *p);
void gfx_clip(int x0, int y0, int x1, int y1);
void gfx_fill(int x, int y, int w, int h, uint16_t colour, int alpha);
void gfx_copy(int x, int y, const pic_t *src, int sx, int sy, int w, int h, int alpha);
void gfx_round(int x, int y, int w, int h, uint16_t colour, int alpha);  // corners of GFX_R pixels
#define GFX_R 8
void gfx_frame(int x, int y, int w, int h, int t, uint16_t colour, int alpha);   // only its edge, t wide
void gfx_shadow(int x, int y, int w, int h, int alpha);                 // around that rectangle
int  gfx_text(const font_t *f, int x, int y, const char *s, uint16_t colour, int alpha);  // to the next x
int  gfx_width(const font_t *f, const char *s);
// At most w wide, else cut off with dots; out has n bytes
void gfx_fit(const font_t *f, const char *s, int w, char *out, int n);
