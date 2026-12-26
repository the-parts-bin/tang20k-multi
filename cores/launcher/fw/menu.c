#include <string.h>
#include "menu.h"

#define WHITE   0xffff
#define TEXT    RGB(214, 220, 230)
#define DIM     RGB(138, 148, 168)

#define TABS_Y  20
#define TAB_H   34
#define ROW_Y   112
#define PITCH   168
#define NAME_Y  334
#define HINT_Y  450

// The screen in bands, each drawn anew only when something in it changed:
// the tabs, the covers, the name below
static const struct { int y0, y1; } s_band[] = { { 0, 88 }, { 88, 326 }, { 326, 440 }, { 440, 480 } };
#define BANDS 4

static system_t *s_sys;
static int s_n, s_cur;
static pic_t s_screen[2], s_back, s_blank;
static int s_next;                  // the buffer to draw in
static uint8_t s_dirty[BANDS];      // in so many buffers still
static int s_pos;                   // the covers' position, 1/256 of one
static int s_glow;                  // 0..256: the chosen one's frame, fading in
static bool s_ok;
static const char *s_status, *s_say;
static bool s_say_error;

static void dirty(int from, int to)
{
    for (int i = from; i <= to; i++) s_dirty[i] = 2;
}

static int mix(int a, int b, int t) { return a + ((b - a) * t >> 8); }

// A dark gradient with a glow of the system's colour behind the covers
static void backdrop(uint16_t c)
{
    static const uint8_t bayer[4][4] = { { 0, 8, 2, 10 }, { 12, 4, 14, 6 }, { 3, 11, 1, 9 }, { 15, 7, 13, 5 } };
    int r = (c >> 11) << 3, g = (c >> 5 & 63) << 2, b = (c & 31) << 3;
    gfx_wait();
    for (int y = 0; y < SCREEN_H; y++) {
        uint16_t *p = (uint16_t *)gfx_mem(s_back.at + (uint32_t)(y * s_back.stride));
        int d = y < 230 ? 230 - y : y - 230, t = d < 200 ? (200 - d) * (200 - d) * 78 / 40000 : 0;
        // (16 times the colour, so that the dither has something to work with)
        int cr = mix(16 * 12 + y / 6, 16 * r, t), cg = mix(16 * 14 + y / 5, 16 * g, t), cb = mix(16 * 22 + y / 3, 16 * b, t);
        uint16_t row[4];
        for (int x = 0; x < 4; x++) {
            int k = bayer[y & 3][x];
            row[x] = RGB((cr + 8 * k) >> 4, (cg + 4 * k) >> 4, (cb + 8 * k) >> 4);
        }
        for (int x = 0; x < SCREEN_W; x += 4) memcpy(p + x, row, 8);
    }
    gfx_flush(gfx_mem(s_back.at), SCREEN_BYTES);
}

void menu_init(const uint32_t screen[2], uint32_t back, uint32_t work)
{
    for (int i = 0; i < 2; i++) s_screen[i] = (pic_t){ screen[i], 2 * SCREEN_W, SCREEN_W, SCREEN_H };
    s_back = (pic_t){ back, 2 * SCREEN_W, SCREEN_W, SCREEN_H };
    gfx_init(work);
    s_blank = (pic_t){ work + GFX_ROOM, 2 * COVER_W, COVER_W, COVER_H };
    s_next = 0;
    menu_systems(0, 0);
}

void menu_systems(system_t *systems, int n)
{
    s_sys = systems;
    s_n = n;
    s_cur = 0;
    s_pos = n ? s_sys[0].sel * 256 : 0;
    s_glow = 256;
    s_ok = false;
    backdrop(n ? s_sys[0].colour : RGB(70, 90, 140));
    dirty(0, BANDS - 1);
}

void menu_status(const char *s)
{
    if (s == s_status) return;
    s_status = s;
    dirty(1, 1);
}

void menu_say(const char *s, bool error)
{
    if (s == s_say) return;
    s_say = s;
    s_say_error = error;
    dirty(3, 3);
}

static void to_system(int k)
{
    if (k < 0 || k >= s_n || k == s_cur) return;
    s_cur = k;
    s_pos = s_sys[k].sel * 256;
    s_glow = 0;
    backdrop(s_sys[k].colour);
    dirty(0, BANDS - 1);
}

// What an item is sorted under; all but letters are one
static int letter(const item_t *it)
{
    int c = (uint8_t)(it->file && it->file[0] ? it->file : it->title)[0];
    c &= c >= 'a' && c <= 'z' ? 0xdf : 0xff;
    return c >= 'A' && c <= 'Z' ? c : '#';
}

static void to_item(int sel);

void menu_move(int by) { if (s_n) to_item(s_sys[s_cur].sel + by); }

void menu_letter(int c)
{
    if (!s_n) return;
    system_t *s = &s_sys[s_cur];
    c = c >= 'a' && c <= 'z' ? c - 32 : c >= 'A' && c <= 'Z' ? c : '#';
    for (int i = 1; i < s->n; i++) {
        int k = (s->sel + i) % s->n;
        if (letter(&s->items[k]) == c) { to_item(k); return; }
    }
}

void menu_select(int system, int item)
{
    to_system(system);
    s_sys[system].sel = item;
    s_pos = item * 256;
    dirty(1, 2);
}

void menu_key(int key)
{
    if (!s_n) return;
    system_t *s = &s_sys[s_cur];
    int sel = s->sel, c = s->n ? letter(&s->items[sel]) : 0;
    switch (key) {
        case KEY_LEFT: sel--; break;
        case KEY_RIGHT: sel++; break;
        case KEY_PREV: sel -= 5; break;
        case KEY_NEXT: sel += 5; break;
        case KEY_HOME: sel = 0; break;
        case KEY_END: sel = s->n - 1; break;
        case KEY_NEXT_LETTER:
            while (sel < s->n && letter(&s->items[sel]) == c) sel++;
            break;
        case KEY_PREV_LETTER:   // to the first of this one, or of the one before
            if (sel > 0) c = letter(&s->items[--sel]);
            while (sel > 0 && letter(&s->items[sel - 1]) == c) sel--;
            break;
        case KEY_UP: to_system(s_cur - 1); return;
        case KEY_DOWN: to_system(s_cur + 1); return;
        case KEY_OK: s_ok = s->n > 0; return;
        default: return;
    }
    to_item(sel);
}

static void to_item(int sel)
{
    system_t *s = &s_sys[s_cur];
    if (sel >= s->n) sel = s->n - 1;
    if (sel < 0) sel = 0;
    if (sel != s->sel) {
        s->sel = sel;
        s_glow = 0;
        dirty(1, 2);
    }
}

void menu_at(int *system, int *item)
{
    *system = s_cur;
    *item = s_sys[s_cur].sel;
}

bool menu_chosen(void)
{
    bool ok = s_ok;
    s_ok = false;
    return ok;
}

static void centred(const font_t *f, int y, const char *s, uint16_t c, int alpha)
{
    char t[96];
    gfx_fit(f, s, SCREEN_W - 48, t, sizeof(t));
    gfx_text(f, (SCREEN_W - gfx_width(f, t)) / 2, y, t, c, alpha);
}

static void tabs(void)
{
    if (!s_n) {
        centred(&font_medium, TABS_Y + 7, "Tang 20K", WHITE, OPAQUE);
        return;
    }
    int w = 0, x, mid = 0;
    for (int i = 0; i < s_n; i++) {
        int tw = gfx_width(&font_medium, s_sys[i].name) + 36;
        if (i == s_cur) mid = w + tw / 2;
        w += tw;
    }
    x = (SCREEN_W - w) / 2;
    if (x < 0) {                // more than fit: the current one in the middle, as far as there are others
        x = SCREEN_W / 2 - mid;
        if (x > 0) x = 0;
        if (x < SCREEN_W - w) x = SCREEN_W - w;
    }
    for (int i = 0; i < s_n; i++) {
        int tw = gfx_width(&font_medium, s_sys[i].name) + 28;
        if (i == s_cur) gfx_round(x + 4, TABS_Y, tw, TAB_H, s_sys[i].colour, OPAQUE);
        gfx_text(&font_medium, x + 18, TABS_Y + 7, s_sys[i].name, i == s_cur ? WHITE : DIM, OPAQUE);
        x += tw + 8;
    }
    centred(&font_small, TABS_Y + TAB_H + 9, s_sys[s_cur].full, DIM, OPAQUE);
}

static char *number(char *p, int v)
{
    char d[10];
    int n = 0;
    do d[n++] = (char)('0' + v % 10); while (v /= 10);
    while (n) *p++ = d[--n];
    *p = 0;
    return p;
}

// In place of a cover: the system's colour and the name
static void no_cover(int x, int y, const item_t *it, uint16_t c)
{
    gfx_fill(x, y, COVER_W, COVER_H, RGB(24, 28, 40), OPAQUE);
    for (int i = 0; i < 8; i++) gfx_fill(x, y + i * 12, COVER_W, 12, c, 176 - 22 * i);
    gfx_fill(x, y, COVER_W, 4, c, OPAQUE);
    const char *s = it->title;
    for (int row = 0; *s && row < 6; row++) {
        // As many words as fit
        char t[40];
        int n = 0, cut = 0;
        while (s[n] && n < 38) {
            t[n] = s[n];
            t[++n] = 0;
            if ((s[n] == ' ' || !s[n]) && gfx_width(&font_medium, t) <= COVER_W - 20) cut = n;
            else if (gfx_width(&font_medium, t) > COVER_W - 20) break;
        }
        if (!cut) cut = n > 1 && s[n] ? n - 1 : n;
        t[cut] = 0;
        gfx_text(&font_medium, x + 10, y + 16 + 23 * row, t, WHITE, OPAQUE);
        s += cut;
        while (*s == ' ') s++;
    }
}

// Three quarters of the way to white
static uint16_t pale(uint16_t c)
{
    return (uint16_t)(((c >> 11) + 93) >> 2 << 11 | ((c >> 5 & 63) + 189) >> 2 << 5 | ((c & 31) + 93) >> 2);
}

static void covers(void)
{
    if (!s_n) {
        if (s_status) centred(&font_medium, ROW_Y + 80, s_status, TEXT, OPAQUE);
        return;
    }
    system_t *s = &s_sys[s_cur];
    if (!s->n) {
        centred(&font_medium, ROW_Y + 64, "Nothing here yet. Its images go into", DIM, OPAQUE);
        centred(&font_medium, ROW_Y + 92, s->folder, TEXT, OPAQUE);
        return;
    }
    int first = (s_pos >> 8) - 2, last = first + 5;
    for (int pass = 0; pass < 2; pass++) {
        for (int i = first < 0 ? 0 : first; i <= last && i < s->n; i++) {
            if ((i == s->sel) != pass) continue;
            int off = i * 256 - s_pos, x = (SCREEN_W - COVER_W) / 2 + (off * PITCH >> 8);
            if (x + COVER_W + 12 <= 0 || x - 12 >= SCREEN_W) continue;
            int near = off < 0 ? 256 + off : 256 - off, y;
            if (near < 0) near = 0;
            y = ROW_Y + 8 - (near * 8 >> 8);
            gfx_shadow(x, y + 6, COVER_W, COVER_H, 150);
            if (pass) {
                gfx_frame(x - 5, y - 5, COVER_W + 10, COVER_H + 10, 5, pale(s->colour), s_glow);
            }
            const item_t *it = &s->items[i];
            if (!it->cover || it->fade < OPAQUE) no_cover(x, y, it, s->colour);
            if (it->cover) gfx_copy(x, y, it->cover, 0, 0, COVER_W, COVER_H, it->fade);
            if (near < 256) gfx_fill(x, y, COVER_W, COVER_H, RGB(10, 12, 18), (256 - near) * 7 / 16);
        }
    }
}

static void name(void)
{
    if (!s_n) return;
    system_t *s = &s_sys[s_cur];
    if (!s->n) return;
    const item_t *it = &s->items[s->sel];
    centred(&font_large, NAME_Y, it->title, WHITE, 64 + s_glow * 3 / 4);
    if (it->note) centred(&font_medium, NAME_Y + 38, it->note, TEXT, 64 + s_glow * 3 / 4);
    // Where in the list
    int w = 200, k = s->n > 1 ? (w - 24) * s->sel / (s->n - 1) : 0;
    if (s->n > 1) {
        gfx_fill((SCREEN_W - w) / 2, NAME_Y + 78, w, 3, WHITE, 40);
        gfx_fill((SCREEN_W - w) / 2 + k, NAME_Y + 78, 24, 3, s->colour, OPAQUE);
        char t[24], *p = number(t, s->sel + 1);
        memcpy(p, " / ", 3);
        number(p + 3, s->n);
        centred(&font_small, NAME_Y + 85, t, DIM, OPAQUE);
    }
}

static int hint(int x, const char *key, const char *what)
{
    int w = gfx_width(&font_small, key) + 14;
    gfx_round(x, HINT_Y - 2, w, 21, RGB(60, 68, 88), OPAQUE);
    gfx_text(&font_small, x + 7, HINT_Y, key, WHITE, OPAQUE);
    return gfx_text(&font_small, x + w + 7, HINT_Y, what, DIM, OPAQUE) + 22;
}

int menu_frame(int dt)
{
    // Three quarters of the way every 75 ms or so
    int to = s_n ? s_sys[s_cur].sel * 256 : s_pos, step = dt;
    while (dt > 0 && s_pos != to) {
        int d = to - s_pos;
        s_pos += d > 4 || d < -4 ? d * 8 / 32 + (d > 0 ? 1 : -1) : d;
        dt -= 16;
        dirty(1, 1);
    }
    if (s_pos - to < 64 && to - s_pos < 64 && s_glow < 256) {
        s_glow = s_glow + 32 > 256 ? 256 : s_glow + 32;
        dirty(1, 2);
    }
    for (int i = (s_pos >> 8) - 2; s_n && i <= (s_pos >> 8) + 3; i++) {
        item_t *it = &s_sys[s_cur].items[i];
        if (i < 0 || i >= s_sys[s_cur].n || !it->cover || it->fade >= OPAQUE) continue;
        it->fade = (uint16_t)(it->fade + 2 * step > OPAQUE ? OPAQUE : it->fade + 2 * step);
        dirty(1, 1);
    }

    static void (*const draw[BANDS])(void) = { tabs, covers, name, 0 };
    int any = 0;
    gfx_target(&s_screen[s_next]);
    for (int i = 0; i < BANDS; i++) {
        if (!s_dirty[i]) continue;
        s_dirty[i]--;
        any = 1;
        int y = s_band[i].y0, h = s_band[i].y1 - y;
        gfx_clip(0, y, SCREEN_W, y + h);
        gfx_copy(0, y, &s_back, 0, y, SCREEN_W, h, OPAQUE);
        if (draw[i]) {
            draw[i]();
        } else if (s_say) {
            char t[120];
            gfx_fit(&font_small, s_say, SCREEN_W - 72, t, sizeof(t));
            int w = gfx_width(&font_small, t) + 24;
            gfx_round((SCREEN_W - w) / 2, HINT_Y - 4, w, 25, s_say_error ? RGB(150, 40, 44) : RGB(60, 68, 88), OPAQUE);
            gfx_text(&font_small, (SCREEN_W - w) / 2 + 12, HINT_Y, t, WHITE, OPAQUE);
        } else if (s_n) {
            int x = hint(24, "A", "Start");
            x = hint(x, "\u00ab \u00bb", "Choose");
            hint(x, "Up Down", "System");
            const char *who = "Tang 20K";
            gfx_text(&font_small, SCREEN_W - 24 - gfx_width(&font_small, who), HINT_Y, who, DIM, OPAQUE);
        }
    }
    if (!any) return -1;
    int shown = s_next;
    s_next ^= 1;
    return shown;
}
