/* The menu's core (cores/ui) is the FPGA's power-on bitstream: a screen, USB
 * keys and the way to the SD card. This finds out that it is there, runs the
 * menu (menu_ui.c) on it, and launches what is chosen.
 *
 * It is known by its heartbeat on the UART (cores/ui/rtl/link.sv). The UART is
 * port B's otherwise, so it is only listened for at MENU_LISTEN_US at a time:
 * after power-on, after the FPGA was told to load its flash, after a debugger
 * let go of it, and when asked for.
 *
 * The graphical menu (cores/launcher) does all that itself and reads the card,
 * too; it is known by a heartbeat of its own, and from here only gets what comes
 * over USB. Both ways frames of 0xA6, kind, length, that many bytes, and the
 * sum of all before. From it:
 *   H                heartbeat
 *   L core\0image\0  start that
 *   F                the card is yours (asked for with P)
 * To it:
 *   S hash           it is known; the FNV-1a of the last L's bytes, or 0
 *   K key            KEY_* or a character
 *   P                the card, please; answered with F
 *   R                the card is free again
 *   E error what     nothing came of L: core_launch_file's */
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
/* sd_spi.c, before and after it uses the card */
void menu_card_take(void);
void menu_card_free(void);
