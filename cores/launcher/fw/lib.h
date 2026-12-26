// What is on the card: the cores, their images, and the images' covers.
#pragma once
#include "../../../firmware/src/exfat.h"
#include "menu.h"

#define LIB_SYSTEMS 32

// Everything goes into room bytes of SDRAM at the offset at
int lib_load(xf_read_t read, uint32_t at, uint32_t room);   // 0 or an error, as the BL616's
extern system_t lib_systems[LIB_SYSTEMS];
extern int lib_n;
void lib_image(const system_t *s, const item_t *it, char *out, int n);  // "images/nes/a.nes", or ""

// The covers near the chosen one, in room bytes of SDRAM
void covers_init(uint32_t at, uint32_t room);
void covers_forget(void);       // all: the systems go
// Reads a bit of the next one: 1 more to do, 0 nothing, negative an error
int  covers_step(xf_read_t read);
