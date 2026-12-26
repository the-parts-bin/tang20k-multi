#include <string.h>
#include "../../../firmware/src/error_text.h"
#include "app.h"
#include "lib.h"
#include "link.h"
#include "sd.h"

// SDRAM, from its start: two screens, the background, the menu's bits, what is
// on the card, covers; the program from PROGRAM on (link.ld)
#define SCREEN0  0x000000u
#define SCREEN1  0x100000u
#define BACK     0x200000u
#define WORK     0x2A0000u
#define LIB      0x2B0000u
#define COVERS   0x3B0000u
#define PROGRAM  0x700000u

#define RETRY_MS   1500
#define ANSWER_MS  2000
#define SAY_MS     7000
#define LENT       (-100)       // the BL616 wants the card: stop reading

static const uint32_t s_screens[2] = { SCREEN0, SCREEN1 };
static bool s_loaded, s_lent;   // the card's contents are here; the BL616 has it
static bool s_load;             // read it, as soon as the screen says so
static int  s_wait;             // ms until the next try
static bool s_starting, s_answered;
static int  s_ms;               // of that, or of what is being said
static bool s_saying;
static uint32_t s_again;        // link_hash of what was chosen before reading the card again
static uint32_t s_greeted;      // the link_last that was looked at
static int  s_fails;

static int card_read(uint32_t lba, uint8_t *buf, uint32_t count)
{
    link_poll();
    return link_card_wanted ? LENT : sd_read(lba, buf, count);
}

static void say(const char *s, bool error)
{
    menu_say(s, error);
    s_saying = s != 0;
    s_ms = SAY_MS;
}

static uint32_t hash(const system_t *s, const item_t *it)
{
    char image[XF_NAME_MAX + 34];
    lib_image(s, it, image, sizeof(image));
    return link_hash(link_hash(LINK_HASH0, s->core), image);
}

static void find(uint32_t h)
{
    for (int i = 0; h && i < lib_n; i++) {
        for (int k = 0; k < lib_systems[i].n; k++) {
            if (hash(&lib_systems[i], &lib_systems[i].items[k]) != h) continue;
            menu_select(i, k);
            return;
        }
    }
}

static void unload(void)
{
    int a, b;
    if (s_loaded) {
        menu_at(&a, &b);
        if (lib_systems[a].n) s_again = hash(&lib_systems[a], &lib_systems[a].items[b]);
    }
    s_loaded = false;
    covers_forget();
    menu_systems(0, 0);
}

static void reload(void)
{
    unload();
    menu_status("Reading the SD card...");
    s_load = true;
    s_wait = 0;
}

static void load(void)
{
    int r = sd_open();
    if (!r) r = lib_load(card_read, LIB, COVERS - LIB);
    if (link_card_wanted) return;       // later
    if (!r && lib_n) {
        s_load = false;
        s_loaded = true;
        menu_systems(lib_systems, lib_n);
        find(s_again);
        return;
    }
    sd_close();
    s_wait = RETRY_MS;
    const char *s = r == XF_ERR_NOT_FOUND || !r ? "There are no cores in the card's folder cores." : error_text(r);
    menu_status(s ? s : "The SD card could not be read.");
}

void app_init(void)
{
    menu_init(s_screens, BACK, WORK);
    covers_init(COVERS, PROGRAM - COVERS);
    reload();
}

static void start(void)
{
    int a, b;
    char image[XF_NAME_MAX + 34];
    if (s_lent) return;
    menu_at(&a, &b);
    lib_image(&lib_systems[a], &lib_systems[a].items[b], image, sizeof(image));
    link_start(lib_systems[a].core, image);
    say("Starting...", false);
    s_starting = true;
    s_answered = false;
    s_ms = ANSWER_MS;
}

void app_key(int key)
{
    if (s_starting) return;
    if (key == KEY_RESCAN) {
        if (s_loaded && !s_lent) reload();
        return;
    }
    if (!s_lent) say(0, false);
    menu_key(key);
    if (menu_chosen()) start();
}

void app_move(int by) { if (!s_starting) menu_move(by); }
void app_letter(int c) { if (!s_starting) menu_letter(c); }

int app_frame(int dt)
{
    uint32_t t = app_us();
    link_poll();
    if (link_card_wanted) {
        link_card_wanted = false;
        sd_close();
        link_card_free();
        s_lent = s_answered = true;
        if (!s_loaded) menu_status("The computer has the SD card.");
        else if (!s_starting) say("The computer has the SD card.", false);
    }
    if (link_card_back) {
        link_card_back = s_lent = false;
        if (!s_starting || !s_loaded || sd_open()) reload();
        s_starting = false;
        say(0, false);
    }
    if (link_error) {
        const char *s = error_text(link_error);
        say(s ? s : "The core could not be loaded.", true);
        link_error = 0;
        s_starting = false;
    }
    if ((s_starting ? !s_answered : s_saying && !s_lent) && (s_ms -= dt) <= 0) {
        if (s_starting) say("The board's BL616 doesn't answer. Is its firmware the right one?", true);
        else say(0, false);
        s_starting = false;
    }
    if (s_loaded && link_last != s_greeted) {
        s_greeted = link_last;
        if (!s_again) find(link_last);
    }

    int s = menu_frame(dt);
    if (s_load && !s_lent && s < 0) {
        if ((s_wait -= dt) <= 0) load();
    } else if (s_loaded && !s_lent && !s_starting) {
        // While the engine draws, or most of a frame if it has nothing to
        int r;
        do r = covers_step(card_read); while (r > 0 && (gfx_busy() || app_us() - t < 12000));
        if (r < 0 && r != LENT && ++s_fails < 4) reload();
    }
    return s < 0 ? -1 : (int)s_screens[s];
}
