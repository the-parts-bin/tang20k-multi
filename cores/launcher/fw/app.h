// The menu's doings but for the hardware: host/ runs this on a PC, too.
#pragma once
#include <stdint.h>
void app_init(void);
void app_key(int key);          // menu.h's
void app_move(int by);
void app_letter(int c);
int  app_frame(int dt);         // the screen to show from now on, as an offset in SDRAM, or -1
uint32_t app_us(void);          // from outside: a clock
