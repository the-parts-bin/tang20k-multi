// The launcher's menu: a row of systems, the chosen one's images as covers.
// Only what is on the screen and what a key does; host/ runs it on a PC.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include "gfx.h"

#define COVER_W 144
#define COVER_H 192

typedef struct {
    const char *title;
    const char *note;       // a line below it
    const char *file;       // its name in the folder; "": none
    const pic_t *cover;     // COVER_W x COVER_H, or 0
    uint16_t cover_no;      // in the folder's file of them (covers.c)
    uint16_t fade;          // 0..256: the cover, once there is one
} item_t;
#define NO_COVER 0xffff

typedef struct {
    const char *name;       // on its tab
    const char *full;
    uint16_t colour;        // its own
    item_t *items;
    int n;
    int sel;                // kept
    const char *core;       // "cores/nes.t20"
    const char *folder;     // "images/nes"
    int cov;                // where lib.c knows the covers' file from
    uint32_t cov_at;        // the first cover's sector in their file; 0: there are none
} system_t;

enum { KEY_LEFT = 1, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_PREV, KEY_NEXT, KEY_OK, KEY_BACK,
       KEY_HOME, KEY_END, KEY_PREV_LETTER, KEY_NEXT_LETTER, KEY_RESCAN };

// Two buffers of a screen each, a third for the background, GFX_ROOM and the
// covers' room at work
#define SCREEN_BYTES (SCREEN_W * SCREEN_H * 2)
void menu_init(const uint32_t screen[2], uint32_t back, uint32_t work);
void menu_systems(system_t *systems, int n);
void menu_status(const char *s);    // in place of the covers while there are no systems
void menu_say(const char *s, bool error);   // in place of the hints below; 0: those
void menu_key(int key);
void menu_move(int by);
void menu_letter(int c);            // to the next that starts with it
void menu_select(int system, int item);
// Draws the next frame if anything changed, into the buffer that isn't shown;
// returns which one to show then, or -1. dt: milliseconds since the last call.
int  menu_frame(int dt);
void menu_at(int *system, int *item);
bool menu_chosen(void);     // once after KEY_OK
