#pragma once
#include <stdint.h>

void mpsse_init(void);
void mpsse_reset(void);
/* Process queued commands from port A. Returns after a bounded amount of work. */
void mpsse_service(void);
uint8_t mpsse_read_pins(void);
void mpsse_claim_pins(void);
void mpsse_release_pins(void);
