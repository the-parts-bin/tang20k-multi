// The SD card over the SPI master, once the BL616 leaves it to us.
#pragma once
#include <stdint.h>
int  sd_open(void);     // takes the card and wakes it up; 0 or an error as the BL616's
void sd_close(void);    // the BL616 may have it
int  sd_read(uint32_t lba, uint8_t *buf, uint32_t count);   // buf 4-aligned
