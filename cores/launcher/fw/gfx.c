#include <string.h>
#include "gfx.h"

enum { SRC, STRIDE, COLOR, DST, GO };
enum { SOLID = 0, RGB565 = 1, A8 = 2 };

static pic_t s_t;
static int s_x0, s_y0, s_x1, s_y1;
static uint32_t s_corner, s_shade;      // GFX_R square; 2 SH square

#define SH 24                           // how far a shadow reaches

static void rect(int kind, uint32_t src, int sstride, int bytes, int x, int y, int w, int h, uint32_t colour)
{
    int cx = x < s_x0 ? s_x0 - x : 0, cy = y < s_y0 ? s_y0 - y : 0;
    x += cx; y += cy; w -= cx; h -= cy;
    if (x + w > s_x1) w = s_x1 - x;
    if (y + h > s_y1) h = s_y1 - y;
    if (w <= 0 || h <= 0 || !(colour >> 16)) return;
    gfx_put(SRC, src + (uint32_t)(cy * sstride + cx * bytes));
    gfx_put(STRIDE, (uint32_t)sstride << 16 | (s_t.stride & 0xffff));
    gfx_put(COLOR, colour);
    gfx_put(DST, s_t.at + (uint32_t)(y * s_t.stride + 2 * x));
    gfx_put(GO, (uint32_t)kind << 29 | (uint32_t)h << 16 | (uint32_t)w);
}

void gfx_target(const pic_t *p)
{
    s_t = *p;
    gfx_clip(0, 0, p->w, p->h);
}

void gfx_clip(int x0, int y0, int x1, int y1)
{
    s_x0 = x0; s_y0 = y0; s_x1 = x1; s_y1 = y1;
}

void gfx_fill(int x, int y, int w, int h, uint16_t colour, int alpha)
{
    rect(SOLID, 0, 0, 0, x, y, w, h, (uint32_t)alpha << 16 | colour);
}

void gfx_copy(int x, int y, const pic_t *p, int sx, int sy, int w, int h, int alpha)
{
    rect(RGB565, p->at + (uint32_t)(sy * p->stride + 2 * sx), p->stride, 2, x, y, w, h, (uint32_t)alpha << 16);
}

void gfx_init(uint32_t at)
{
    // A corner: 8 x 8 samples a pixel
    uint8_t *c = gfx_mem(at);
    s_corner = at;
    for (int k = 0; k < 4; k++) {       // top left, top right, bottom left, bottom right
        for (int y = 0; y < GFX_R; y++) {
            for (int x = 0; x < GFX_R; x++) {
                int n = 0;
                for (int s = 0; s < 64; s++) {
                    int dx = 16 * GFX_R - 16 * x - 2 * (s & 7) - 1, dy = 16 * GFX_R - 16 * y - 2 * (s >> 3) - 1;
                    n += dx * dx + dy * dy <= 256 * GFX_R * GFX_R;
                }
                c[k * GFX_R * GFX_R + (k & 2 ? GFX_R - 1 - y : y) * GFX_R + (k & 1 ? GFX_R - 1 - x : x)] = (uint8_t)(n * 255 / 64);
            }
        }
    }
    // A shadow's: the profile of a blurred edge, multiplied for the corners
    uint8_t *s = c + 4 * GFX_R * GFX_R;
    s_shade = at + 4 * GFX_R * GFX_R;
    for (int y = 0; y < 2 * SH; y++) {
        for (int x = 0; x < 2 * SH; x++) {
            int a = x < SH ? x : 2 * SH - 1 - x, b = y < SH ? y : 2 * SH - 1 - y;
            a = a * a * (3 * SH - 2 * a) * 256 / (SH * SH * SH);        // 0..256
            b = b * b * (3 * SH - 2 * b) * 256 / (SH * SH * SH);
            s[y * 2 * SH + x] = (uint8_t)(a * b * 255 / 65536);
        }
    }
    // and one row of that for its sides
    for (int x = 0; x < 2 * SH; x++) {
        int a = x < SH ? x : 2 * SH - 1 - x;
        s[4 * SH * SH + x] = (uint8_t)(a * a * (3 * SH - 2 * a) * 255 / (SH * SH * SH));
    }
    gfx_flush(c, 4 * GFX_R * GFX_R + 4 * SH * SH + 2 * SH);
}

static void corners(int x, int y, int w, int h, uint32_t c)
{
    for (int k = 0; k < 4; k++) {
        rect(A8, s_corner + (uint32_t)(k * GFX_R * GFX_R), GFX_R, 1, k & 1 ? x + w - GFX_R : x,
             k & 2 ? y + h - GFX_R : y, GFX_R, GFX_R, c);
    }
}

void gfx_frame(int x, int y, int w, int h, int t, uint16_t colour, int alpha)
{
    corners(x, y, w, h, (uint32_t)alpha << 16 | colour);
    gfx_fill(x + GFX_R, y, w - 2 * GFX_R, t, colour, alpha);
    gfx_fill(x + GFX_R, y + h - t, w - 2 * GFX_R, t, colour, alpha);
    gfx_fill(x, y + GFX_R, t, h - 2 * GFX_R, colour, alpha);
    gfx_fill(x + w - t, y + GFX_R, t, h - 2 * GFX_R, colour, alpha);
}

void gfx_round(int x, int y, int w, int h, uint16_t colour, int alpha)
{
    corners(x, y, w, h, (uint32_t)alpha << 16 | colour);
    gfx_fill(x + GFX_R, y, w - 2 * GFX_R, GFX_R, colour, alpha);
    gfx_fill(x, y + GFX_R, w, h - 2 * GFX_R, colour, alpha);
    gfx_fill(x + GFX_R, y + h - GFX_R, w - 2 * GFX_R, GFX_R, colour, alpha);
}

// Reaches SH / 2 out of the rectangle; its middle, which that covers, isn't drawn
void gfx_shadow(int x, int y, int w, int h, int alpha)
{
    uint32_t c = (uint32_t)alpha << 16;
    int o = SH / 2, xr = x + w + o - SH, yb = y + h + o - SH;
    x -= o; y -= o;
    for (int k = 0; k < 4; k++) {
        rect(A8, s_shade + (uint32_t)((k & 1 ? SH : 0) + (k & 2 ? 2 * SH * SH : 0)), 2 * SH, 1,
             k & 1 ? xr : x, k & 2 ? yb : y, SH, SH, c);
    }
    for (int j = 0; j < SH; j++) {
        int a = j * j * (3 * SH - 2 * j) * 255 / (SH * SH * SH) * alpha >> 8;
        gfx_fill(x + SH, y + j, xr - x - SH, 1, 0, a);
        gfx_fill(x + SH, yb + SH - 1 - j, xr - x - SH, 1, 0, a);
    }
    rect(A8, s_shade + 4 * SH * SH, 0, 1, x, y + SH, SH, yb - y - SH, c);       // (that row again and again)
    rect(A8, s_shade + 4 * SH * SH + SH, 0, 1, xr, y + SH, SH, yb - y - SH, c);
}

// UTF-8 to Latin-1; what that doesn't have is a question mark
static int next(const char **s)
{
    const uint8_t *p = (const uint8_t *)*s;
    int c = *p++;
    if (c >= 0x80) {
        int n = c >= 0xf0 ? 3 : c >= 0xe0 ? 2 : 1;
        c = c >= 0xc2 && c <= 0xc3 && (*p & 0xc0) == 0x80 ? (c & 3) << 6 | (*p & 63) : '?';
        while (n-- && (*p & 0xc0) == 0x80) p++;
    }
    *s = (const char *)p;
    return c;
}

int gfx_text(const font_t *f, int x, int y, const char *s, uint16_t colour, int alpha)
{
    while (*s) {
        int c = next(&s);
        if (f->g[c].w) {
            rect(A8, gfx_offset(f->a8) + (uint32_t)(f->g[c].y * f->width + f->g[c].x), f->width, 1,
                 x + f->g[c].left, y + f->g[c].top, f->g[c].w, f->g[c].h, (uint32_t)alpha << 16 | colour);
        }
        x += f->g[c].advance;
    }
    return x;
}

int gfx_width(const font_t *f, const char *s)
{
    int w = 0;
    while (*s) w += f->g[next(&s)].advance;
    return w;
}

void gfx_fit(const font_t *f, const char *s, int w, char *out, int n)
{
    const char *p = s, *cut = s;
    int x = 0, dots = 3 * f->g['.'].advance;
    while (*p) {
        x += f->g[next(&p)].advance;
        if (x + dots <= w && p - s < n - 4) cut = p;
        if (x > w || p - s >= n) {
            memcpy(out, s, (size_t)(cut - s));
            memcpy(out + (cut - s), "...", 4);
            return;
        }
    }
    memcpy(out, s, (size_t)(p - s) + 1);
}
