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
