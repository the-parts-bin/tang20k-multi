#pragma once
#include <stdbool.h>
#include <stdint.h>

void console_enter(void);
bool console_can_accept(void);
void console_input(uint8_t c);
int console_printf(const char *fmt, ...);
