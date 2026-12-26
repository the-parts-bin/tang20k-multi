// What blit.sv does, for its test and for the menu on a PC.
#pragma once
#include <stdint.h>

static inline uint16_t blit_mix(uint16_t s, uint16_t d, int a)
{
    int r = (d >> 11) + ((((s >> 11) - (d >> 11)) * a + 128) >> 8);
    int g = (d >> 5 & 63) + ((((s >> 5 & 63) - (d >> 5 & 63)) * a + 128) >> 8);
    int b = (d & 31) + ((((s & 31) - (d & 31)) * a + 128) >> 8);
    return (uint16_t)(r << 11 | g << 5 | b);
}

typedef struct { uint32_t reg[8]; } blit_model_t;

static inline void blit_model(blit_model_t *m, uint8_t *mem, int sel, uint32_t v)
{
    m->reg[sel] = v;
    if (sel != 4) {
        return;
    }
    uint32_t src = m->reg[0], dst = m->reg[3];
    int w = v & 2047, h = v >> 16 & 2047, kind = v >> 29 & 3, alpha = m->reg[2] >> 24 & 1 ? 256 : m->reg[2] >> 16 & 511;
    uint16_t color = (uint16_t)m->reg[2];
    for (; h--; src += (int16_t)(m->reg[1] >> 16), dst += (int16_t)m->reg[1]) {
        for (int x = 0; x < w; x++) {
            uint16_t *d = (uint16_t *)(mem + ((dst + 2 * x) & 0x7ffffe)), c = color;
            int a = 255;
            if (kind == 2) {
                a = mem[(src + x) & 0x7fffff];
            } else if (kind) {
                c = *(uint16_t *)(mem + ((src + 2 * x) & 0x7ffffe));
            }
            if (kind == 3) {
                a = (c >> 12) * 17;
                int r = c >> 8 & 15, g = c >> 4 & 15, b = c & 15;
                c = (uint16_t)((r << 1 | r >> 3) << 11 | (g << 2 | g >> 2) << 5 | (b << 1 | b >> 3));
            }
            a = (a + (a >> 7)) * alpha >> 8;
            *d = blit_mix(c, *d, a);
        }
    }
}
