// The BL616 on the serial port: firmware/src/menu.h has the frames.
#pragma once
#include <stdbool.h>
#include <stdint.h>
void link_init(void);
void link_poll(void);           // every 100 ms at least
bool link_there(void);          // the BL616 knows us
void link_start(const char *core, const char *image);
void link_card_free(void);      // the answer to link_card_wanted
extern bool link_card_wanted, link_card_back;   // whoever reacts clears them
extern int  link_error, link_error_what;        // of the start asked for; 0 none
extern uint32_t link_last;                      // what was started last, link_hash()
int  link_key(void);            // of the firmware's KEY_*; 0 none
uint32_t link_hash(uint32_t h, const char *s);  // with its 0; from LINK_HASH0
#define LINK_HASH0 2166136261u
