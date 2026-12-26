// The launcher on the board: the picture, the keys, the menu's loop.
#include <string.h>
#include "app.h"
#include "gfx.h"
#include "hw.h"
#include "link.h"
#include "menu.h"

// ---- For gfx.c

void gfx_put(int reg, uint32_t v) { BLIT(reg) = v; }
int gfx_busy(void) { return (int)BLIT_BUSY; }
void gfx_wait(void) { while (BLIT_BUSY) { } }
uint8_t *gfx_mem(uint32_t o) { return (uint8_t *)(SDRAM_BASE + o); }
uint32_t gfx_offset(const void *p) { return (uint32_t)p - SDRAM_BASE; }

// Out of the data cache, and nothing left there to be written back later
void gfx_flush(const void *p, uint32_t n)
{
    for (uint32_t a = (uint32_t)p & ~63u; a < (uint32_t)p + n; a += 64)
        __asm__ volatile("cbo.flush (%0)" :: "r"(a) : "memory");
    __asm__ volatile("fence" ::: "memory");
}

// ---- The compiler's

void *memcpy(void *d, const void *s, size_t n)
{
    uint8_t *a = d;
    const uint8_t *b = s;
    if (!(((uintptr_t)a | (uintptr_t)b) & 3)) {
        for (; n >= 4; n -= 4, a += 4, b += 4) *(uint32_t *)a = *(const uint32_t *)b;
    }
    while (n--) *a++ = *b++;
    return d;
}

void *memset(void *d, int c, size_t n)
{
    uint8_t *a = d;
    while (n--) *a++ = (uint8_t)c;
    return d;
}

static void puts_(const char *s)
{
    for (; *s; s++) {
        while (UART_STATUS & 1) { }
        UART_DATA = (uint8_t)*s;
    }
}

size_t strlen(const char *s)
{
    const char *p = s;
    while (*p) p++;
    return (size_t)(p - s);
}

int memcmp(const void *a, const void *b, size_t n)
{
    const uint8_t *p = a, *q = b;
    for (; n--; p++, q++) if (*p != *q) return *p - *q;
    return 0;
}

// Milliseconds and a bit since the start; CLOCK_CNT wraps after 89 s
uint32_t app_us(void) { return CLOCK_CNT / (CLOCK_HZ / 1000000u); }

// ---- Keys: a keyboard's, a pad's (rtl/usb8's reports), the board's buttons,
// and what the BL616 sends (tools/remote's keyboard)

#define REPEAT1_MS 400
#define LETTERS 0x100               // a letter, not one of KEY_*

static int s_held;                  // the key held down, 0: none
static int s_held_ms, s_held_n;

static void press(int key)
{
    if (key & LETTERS) app_letter(key & 0xff);
    else app_key(key);
    s_held = key <= KEY_NEXT || key == KEY_PREV_LETTER || key == KEY_NEXT_LETTER ? key : 0;
    s_held_ms = REPEAT1_MS;
    s_held_n = 0;
}

// Faster and faster along the covers
static void repeat(int dt)
{
    if (!s_held || (s_held_ms -= dt) > 0) return;
    s_held_n++;
    if (s_held == KEY_LEFT || s_held == KEY_RIGHT) {
        int by = s_held_n < 25 ? 1 : s_held_n < 60 ? 2 : 4;
        app_move(s_held == KEY_LEFT ? -by : by);
        s_held_ms = s_held_n < 8 ? 110 : 66;
    } else {
        app_key(s_held);
        s_held_ms = 220;
    }
}

static int hid_key(uint8_t u)
{
    if (u >= 0x04 && u <= 0x1d) return LETTERS | ('A' + u - 0x04);
    if (u >= 0x1e && u <= 0x27) return LETTERS | '#';
    switch (u) {
        case 0x50: return KEY_LEFT;
        case 0x4f: return KEY_RIGHT;
        case 0x52: return KEY_UP;
        case 0x51: return KEY_DOWN;
        case 0x4b: return KEY_PREV;     // Page Up, Page Down
        case 0x4e: return KEY_NEXT;
        case 0x4a: return KEY_HOME;
        case 0x4d: return KEY_END;
        case 0x3e: return KEY_RESCAN;   // F5
        case 0x28: case 0x58: case 0x2c: return KEY_OK;
        case 0x29: case 0x2a: return KEY_BACK;
        default: return 0;
    }
}

static void from_link(void)
{
    static const uint8_t to[] = { 0, KEY_UP, KEY_DOWN, KEY_PREV, KEY_NEXT, KEY_HOME, KEY_END, KEY_OK, KEY_BACK,
                                  KEY_RESCAN, KEY_RIGHT, KEY_LEFT, KEY_RIGHT };     // firmware/src/menu_ui.h's KEY_*
    for (int k; (k = link_key()); ) {
        if (k < (int)sizeof(to)) app_key(to[k]);
        else app_letter(k);
    }
}

static void keys(int dt)
{
    static uint8_t seen[2], was[2][4], btn = 3;
    static uint16_t pad[2];
    for (int p = 0; p < 2; p++) {
        uint32_t st = USB_STATUS(p);
        if (!(st & 3)) {
            if (was[p][0] || pad[p]) s_held = 0;  // unplugged
            memset(was[p], 0, 4);
            pad[p] = 0;
            continue;
        }
        if ((uint8_t)(st >> 8) == seen[p]) continue;
        seen[p] = (uint8_t)(st >> 8);
        uint32_t w[2] = { USB_RPT0(p), USB_RPT1(p) };
        const uint8_t *r = (const uint8_t *)w;
        if ((st & 3) == 1 && r[2] != 1) {           // (1: too many keys at once)
            if (memcmp(was[p], r + 2, 4)) s_held = 0;
            for (int i = 2; i < 6; i++) {
                int k = r[i] && r[i] != was[p][0] && r[i] != was[p][1] && r[i] != was[p][2] && r[i] != was[p][3] ? hid_key(r[i]) : 0;
                if (k) press(k);
            }
            memcpy(was[p], r + 2, 4);
        } else if ((st & 3) == 3) {
            static const uint8_t to[] = { KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_PREV_LETTER, KEY_OK, KEY_BACK,
                                          KEY_NEXT_LETTER, 0, KEY_OK };     // X, A, B, Y, Select, Start
            uint16_t b = (uint16_t)((r[0] < 0x40) | (r[0] > 0xc0) << 1 | (r[1] < 0x40) << 2 | (r[1] > 0xc0) << 3 |
                                    (r[5] & 0xf0) | (r[6] & 0x30) << 4);
            uint16_t new = b & ~pad[p];
            if (b != pad[p]) s_held = 0;
            pad[p] = b;
            for (int i = 0; i < 10; i++) if ((new >> i & 1) && to[i]) press(to[i]);
        }
    }
    uint8_t b = (uint8_t)(BOARD >> 16 & 3);         // held when the menu starts: S2 led here
    if (b & ~btn & 1) press(KEY_RIGHT);
    if (b & ~btn & 2) press(KEY_OK);
    if (b != btn) s_held = 0;
    btn = b;
    from_link();
    repeat(dt);
}

// ----

static void show(uint32_t screen)
{
    for (uint32_t y = 0; y < SCREEN_H; y++) {
        uint32_t a = screen + 2 * SCREEN_W * y;
        LINES[y] = 1u << 22 | (a >> 1 & 127) << 15 | a >> 8;
    }
}

static void vblank(void)
{
    IRQ_PENDING = IRQ_VBLANK;
    while (!(IRQ_PENDING & IRQ_VBLANK)) { }
}

int main(void)
{
    puts_("launcher\n");
    BOARD = 0;
    link_init();
    app_init();
    uint32_t t = CLOCK_CNT;
    for (;;) {
        uint32_t now = CLOCK_CNT;
        int dt = (int)((now - t) / CLOCK_PER_MS);
        t += (uint32_t)dt * CLOCK_PER_MS;
        keys(dt);
        int s = app_frame(dt);
        gfx_wait();
        vblank();
        if (s >= 0) {
            show((uint32_t)s);
            VIDEO_ON = 1;
        }
    }
}
