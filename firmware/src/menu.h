/* The menu's core (cores/ui) is the FPGA's power-on bitstream: a screen, USB
 * keys and the way to the SD card. This finds out that it is there, runs the
 * menu (menu_ui.c) on it, and launches what is chosen.
 *
 * It is known by its heartbeat on the UART (cores/ui/rtl/link.sv). The UART is
 * port B's otherwise, so it is only listened for at MENU_LISTEN_US at a time:
 * after power-on, after the FPGA was told to load its flash, after a debugger
 * let go of it, and when asked for. */
#pragma once
#include <stdint.h>
#include <stdbool.h>

void menu_listen(void);
void menu_stop(void);     /* the FPGA gets something else now */
bool menu_on(void);
void menu_buf_taken(void); /* g_core_buf: the menu's list was in it */
void menu_host(const uint8_t *d, uint32_t n); /* what the PC sends to the UART */
int menu_key(int key);    /* from the PC; KEY_* or a character */
void menu_service(uint64_t now_us);
