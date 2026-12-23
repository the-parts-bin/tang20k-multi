#pragma once
#include <stdint.h>
#include <stdbool.h>

#define BRIDGE_MODE_CONSOLE 0
#define BRIDGE_MODE_UART    1
#define BRIDGE_MODE_SPI     2 /* stock "choose spi": host data is discarded */

void uart_bridge_init(void);
void uart_bridge_service(bool restarted);
uint8_t uart_bridge_mode(void);
void uart_bridge_set_mode(uint8_t mode);

/* The UART for the menu (menu.c) at its own speed. What the host sends to it
 * meanwhile waits, or with drop goes to menu_host(). */
void uart_bridge_borrow(uint32_t baud, bool drop);
void uart_bridge_return(void);
uint32_t uart_borrowed_read(uint8_t *d, uint32_t n);
uint32_t uart_borrowed_write(const uint8_t *d, uint32_t n); /* what fits */
