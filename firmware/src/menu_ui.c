#include <stdio.h>
#include <string.h>
#include "core_image.h"
#include "menu_ui.h"

#define ROWS 30
#define COLS 80
#define TOP  5  /* the list */
#define PAGE 20

/* colours (cores/ui/rtl/term.sv): background << 4 | foreground */
#define C_TITLE 0x1f
#define C_HINT  0x18
#define C_TEXT  0x07
#define C_DIM   0x08
#define C_HEAD  0x09
#define C_FRAME 0x03
#define C_SEL   0x2f
#define C_ERROR 0x4f
#define C_BUSY  0x06

/* characters (cores/ui/scripts/mkfont.py) */
#define G_H    0x81
#define G_UP   0x8a
#define G_DOWN 0x8b

typedef struct {
    char name[XF_NAME_MAX + 1];
    uint32_t kb;
} item_t;

static item_t *s_list;
static uint32_t s_room, s_n;
static bool s_more;             /* than there is room for */
static uint32_t s_sel, s_first; /* the first one on the screen */

static char s_core[XF_NAME_MAX + 1]; /* chosen; "": choosing it */
static char s_folder[40];
static uint32_t s_whole; /* 1: the list starts with the whole card */
static char s_last_core[XF_NAME_MAX + 1], s_last_image[XF_NAME_MAX + 1];

/* --- Drawing --------------------------------------------------------------- */

static void at(uint32_t row, uint32_t col, uint8_t colours)
{
    uint8_t b[5] = { 0x01, row, col, 0x02, colours };
    menu_send(b, 5);
}

/* A name in exactly width characters; the font has no others than ASCII. */
static void text(const char *s, uint32_t width)
{
    uint8_t b[COLS];
    uint32_t n = 0;
    const uint8_t *p = (const uint8_t *)s;
    for (; *p && n < width; p++) {
        if (*p < 0x80) {
            b[n++] = *p >= 0x20 && *p != 0x7f ? *p : '?';
        } else if (*p >= 0xc0) {
            b[n++] = '?';
        }
    }
    if (*p && width > 3) {
        memcpy(b + width - 3, "...", 3);
    }
    memset(b + n, ' ', width - n);
    menu_send(b, width);
}

static void fill(uint8_t c, uint32_t n)
{
    uint8_t b[COLS];
    memset(b, c, n);
    menu_send(b, n);
}

static void bar(uint32_t row, uint8_t colours, const char *s)
{
    at(row, 0, colours);
    text("", 2);
    text(s, COLS - 2);
}

static void draw_row(uint32_t k)
{
    uint32_t i = s_first + k;
    bool sel = i == s_sel && i < s_n;
    at(TOP + k, 0, C_TEXT);
    text("", 2);
    at(TOP + k, 2, sel ? C_SEL : C_TEXT);
    if (i >= s_n) {
        text("", 76);
    } else {
        const item_t *t = &s_list[i];
        char name[XF_NAME_MAX + 1], size[16] = "";
        strcpy(name, t->name);
        if (!s_core[0]) {
            name[strlen(name) - 4] = 0; /* .t20 */
        }
        if (s_core[0] && t->kb) {
            snprintf(size, sizeof(size), t->kb < 10240 ? "%7lu KB" : "%7lu MB",
                     (unsigned long)(t->kb < 10240 ? t->kb : t->kb >> 10));
        }
        text("", 1);
        text(name, 63);
        if (!sel) {
            at(TOP + k, 66, C_DIM);
        }
        text(size, 11);
        text("", 1);
    }
    uint8_t mark = k == 0 && s_first ? G_UP : k == PAGE - 1 && s_first + PAGE < s_n ? G_DOWN : ' ';
    at(TOP + k, 78, C_DIM);
    menu_send(&mark, 1);
    text("", 1);
}

static void draw_list(void)
{
    if (s_sel < s_first) {
        s_first = s_sel;
    } else if (s_sel >= s_first + PAGE) {
        s_first = s_sel - PAGE + 1;
    }
    for (uint32_t k = 0; k < PAGE; k++) {
        draw_row(k);
    }
}

static void status(uint8_t colours, const char *s)
{
    bar(26, colours, s);
}

static const char *error_text(int e)
{
    switch (e) {
        case -12:
        case -14:
            return "No SD card found.";
        case -11:
        case -13:
        case -15:
        case -16:
            return "The SD card could not be read.";
        case XF_ERR_NO_FS:
            return "The SD card has no exFAT partition.";
        case XF_ERR_NOT_FOUND:
            return "The file is not there any more.";
        case XF_ERR_DAMAGED:
            return "The filesystem is damaged, or the image is empty.";
        case XF_ERR_TOO_BIG:
            return "The file is too big.";
        case XF_ERR_FRAGMENTED:
            return "The image is in several pieces on the card: delete it and copy it there again.";
        case CORE_ERR_FORMAT:
        case CORE_ERR_CRC:
        case CORE_ERR_DATA:
            return "The core's file is damaged, or not a core.";
        case CORE_ERR_NO_LAUNCH:
            return "This core takes no image.";
        default:
            return NULL;
    }
}

static void show_error(int e)
{
    char b[48];
    const char *s = error_text(e);
    if (!s) {
        snprintf(b, sizeof(b), "The core could not be loaded (error %d).", e);
        s = b;
    }
    status(C_ERROR, s);
}

static void draw_frame(void)
{
    char b[COLS + 1];
    static const uint8_t end[2] = { 0, 0 };
    menu_send(end, 2); /* whatever was left unfinished */
    bar(0, C_TITLE, "Tang Nano 20K");
    bar(1, C_TEXT, "");
    if (s_core[0]) {
        snprintf(b, sizeof(b), "%.*s: choose a disk or cartridge", (int)strlen(s_core) - 4 < 40 ? (int)strlen(s_core) - 4 : 40,
                 s_core);
        bar(2, C_HEAD, b);
    } else {
        bar(2, C_HEAD, "Choose a system");
    }
    at(3, 0, C_FRAME);
    text("", 2);
    fill(G_H, 76);
    text("", 2);
    bar(4, C_TEXT, "");
    at(25, 0, C_FRAME);
    text("", 2);
    fill(G_H, 76);
    text("", 2);
    status(C_TEXT, "");
    bar(27, C_TEXT, "");
    bar(28, C_TEXT, "");
    bar(29, C_HINT, s_core[0] ? "Up/Down  Enter: start   Esc: back  F5: reread   Buttons S1: next S2: start"
                              : "Up/Down  Enter: choose  F5: reread             Buttons S1: next S2: choose");
}

/* --- Lists ----------------------------------------------------------------- */

static int lower(int c)
{
    return c >= 'A' && c <= 'Z' ? c + 32 : c;
}

static int compare(const char *a, const char *b)
{
    while (*a && lower(*a) == lower(*b)) {
        a++;
        b++;
    }
    return lower((uint8_t)*a) - lower((uint8_t)*b);
}

static int add(void *ctx, const char *name, uint64_t size, bool dir)
{
    bool cores = *(bool *)ctx;
    uint32_t n = strlen(name);
    if (dir || name[0] == '.' || (cores && (n < 5 || compare(name + n - 4, ".t20")))) {
        return 0;
    }
    if (s_n == s_room) {
        s_more = true;
        return 0;
    }
    /* in order; the whole card stays first */
    uint32_t lo = s_whole, hi = s_n;
    while (lo < hi) {
        uint32_t m = (lo + hi) / 2;
        if (compare(s_list[m].name, name) < 0) {
            lo = m + 1;
        } else {
            hi = m;
        }
    }
    memmove(&s_list[lo + 1], &s_list[lo], (s_n - lo) * sizeof(item_t));
    strcpy(s_list[lo].name, name);
    s_list[lo].kb = size >> 42 ? 0xffffffffu : (uint32_t)((size + 1023) >> 10);
    s_n++;
    return 0;
}

static void read_list(void)
{
    xf_t *x;
    bool cores = !s_core[0];

    draw_frame();
    s_n = s_sel = s_first = 0;
    s_more = false;
    status(C_BUSY, "Reading the SD card...");
    if (cores) {
        s_whole = 0;
    }
    if (s_whole) {
        strcpy(s_list[0].name, "The SD card itself");
        s_list[0].kb = 0;
        s_n = 1;
    }
    int r = menu_card_open(&x);
    if (r == 0) {
        r = xf_list(x, cores ? "cores" : s_folder, add, &cores);
    }
    menu_card_close();
    if (r == XF_ERR_NOT_FOUND) {
        r = 0; /* no such folder: nothing in it */
    }
    const char *last = cores ? s_last_core : s_last_image;
    for (uint32_t i = 0; i < s_n; i++) {
        if (!strcmp(s_list[i].name, last)) {
            s_sel = i;
        }
    }
    draw_list();
    char b[COLS + 1];
    if (r) {
        show_error(r);
    } else if (s_n == s_whole) {
        snprintf(b, sizeof(b), "No %s on the card: they go into %.30s/.",
                 cores ? "cores (.t20)" : "images", cores ? "cores" : s_folder);
        status(C_BUSY, b);
    } else if (s_more) {
        status(C_BUSY, "There are more files than the menu has room for.");
    } else {
        status(C_TEXT, "");
    }
}

void ui_start(void *mem, uint32_t size, int error)
{
    s_list = mem;
    s_room = size / sizeof(item_t);
    read_list();
    if (error) {
        show_error(error);
    }
}

/* --- Keys ------------------------------------------------------------------ */

static void path_of(char *b, uint32_t size, const char *folder, const char *name)
{
    snprintf(b, size, "%s/%s", folder, name);
}

static void choose(void)
{
    char core[XF_NAME_MAX + 8], image[sizeof(s_folder) + XF_NAME_MAX + 2] = "";
    static uint32_t sector[2 * 512 / 4]; /* the core's header */
    const core_hdr_t *h = (const core_hdr_t *)sector;

    if (s_sel >= s_n) {
        return;
    }
    if (s_core[0]) {
        path_of(core, sizeof(core), "cores", s_core);
        strcpy(s_last_image, s_list[s_sel].name);
        if (s_sel >= s_whole) {
            path_of(image, sizeof(image), s_folder, s_last_image);
        }
        status(C_BUSY, "Starting...");
        menu_launch(core, image);
        return;
    }

    strcpy(s_last_core, s_list[s_sel].name);
    path_of(core, sizeof(core), "cores", s_last_core);
    xf_t *x;
    xf_file_t f;
    int r = menu_card_open(&x);
    if (r == 0) {
        r = xf_open(x, core, &f);
    }
    if (r == 0) {
        if (f.size < sizeof(sector)) {
            r = CORE_ERR_FORMAT;
        } else {
            f.size = sizeof(sector);
            r = xf_load(x, &f, (uint8_t *)sector, sizeof(sector));
        }
    }
    menu_card_close();
    if (r == 0 && (memcmp(h->magic, "T20C", 4) || h->version != 1)) {
        r = CORE_ERR_FORMAT;
    }
    if (r) {
        show_error(r);
        return;
    }
    if (!(h->flags & CORE_FLAG_LAUNCH)) {
        status(C_BUSY, "Starting...");
        menu_launch(core, "");
        return;
    }
    strcpy(s_core, s_last_core);
    s_whole = !(h->flags & CORE_FLAG_NEED_IMAGE);
    snprintf(s_folder, sizeof(s_folder), "images/%.23s", h->images[0] ? h->images : h->name);
    read_list();
}

static void select(uint32_t i)
{
    uint32_t old = s_sel, first = s_first;
    if (!s_n) {
        return;
    }
    s_sel = i < s_n ? i : s_n - 1;
    if (s_sel < first || s_sel >= first + PAGE) {
        draw_list();
    } else if (s_sel != old) {
        draw_row(old - first);
        draw_row(s_sel - first);
    }
}

void ui_key(int key)
{
    switch (key) {
        case KEY_UP:
            select(s_sel ? s_sel - 1 : 0);
            break;
        case KEY_DOWN:
            select(s_sel + 1);
            break;
        case KEY_NEXT:
            select(s_sel + 1 < s_n ? s_sel + 1 : 0);
            break;
        case KEY_PGUP:
            select(s_sel > PAGE ? s_sel - PAGE : 0);
            break;
        case KEY_PGDN:
            select(s_sel + PAGE);
            break;
        case KEY_HOME:
            select(0);
            break;
        case KEY_END:
            select(s_n);
            break;
        case KEY_ENTER:
            choose();
            break;
        case KEY_BACK:
            if (s_core[0]) {
                s_core[0] = 0;
                read_list();
            }
            break;
        case KEY_RESCAN:
            read_list();
            break;
        default:
            if (key >= 0x20 && key < 0x7f) {
                for (uint32_t k = 1; k <= s_n; k++) {
                    uint32_t i = (s_sel + k) % s_n;
                    if (lower((uint8_t)s_list[i].name[0]) == lower(key)) {
                        select(i);
                        break;
                    }
                }
            }
            break;
    }
}
