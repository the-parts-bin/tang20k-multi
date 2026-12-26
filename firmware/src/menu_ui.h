/* The menu: lists the cores in the card's cores/, then the images in
 * images/FOLDER for the one chosen, and launches them. Only what is on the
 * screen and what a key does; firmware/tests/host runs it on a PC. */
#pragma once
#include <stdint.h>
#include <stdbool.h>
#include "exfat.h"

enum { /* keys; a printable character jumps to a name that starts with it */
    KEY_UP = 1,
    KEY_DOWN,
    KEY_PGUP,
    KEY_PGDN,
    KEY_HOME,
    KEY_END,
    KEY_ENTER,
    KEY_BACK,
    KEY_RESCAN,
    KEY_NEXT, /* down, and round to the top: button S1 */
    KEY_LEFT,
    KEY_RIGHT,
};

/* Draws everything anew, reading the card. mem is for the list until the next
 * time. The place it was at is kept. error (0: none) is an operation's. */
void ui_start(void *mem, uint32_t size, int error);
void ui_key(int key);

/* --- What it needs, from menu.c --- */

void menu_send(const uint8_t *d, uint32_t n);
/* The card, with its filesystem mounted; closed after use. */
int menu_card_open(xf_t **x);
void menu_card_close(void);
/* Leaves the menu, or fails and calls ui_start with the error. image "": the
 * whole card. The names are copied first. */
void menu_launch(const char *core, const char *image);
