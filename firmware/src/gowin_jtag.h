#pragma once
#include <stdint.h>
#include <stdbool.h>

/* BL616 flash slot holding the SD bridge bitstream (see tools/fs2slot.py) */
#define GOWIN_SLOT_ADDR 0x210000u
#define GOWIN_SLOT_MAX  0x1f0000u /* up to the end of the 4 MB flash */

typedef struct {
    char magic[4]; /* "T2BS" */
    uint16_t version;
    uint16_t hdr_size; /* 64 */
    uint32_t idcode;
    uint32_t length;   /* data bytes */
    uint32_t checksum; /* Gowin configuration checksum */
    uint32_t crc32;    /* of the data */
    char name[40];
} gowin_slot_hdr_t;

enum {
    GOWIN_ERR_FLASH = -1,
    GOWIN_ERR_NO_SLOT = -2,
    GOWIN_ERR_CRC = -3,
    GOWIN_ERR_IDCODE = -4,
    GOWIN_ERR_TIMEOUT = -5,
    GOWIN_ERR_NOT_DONE = -6,
};

uint32_t gowin_idcode(void);
int gowin_slot_read_header(uint32_t addr, gowin_slot_hdr_t *h);
int gowin_load_slot(uint32_t addr, uint32_t *status_out);
/* A bitstream from RAM: begin, write until last, finish (or abort). */
int gowin_sram_begin(uint32_t idcode);
void gowin_sram_write(const uint8_t *data, uint32_t n, bool last);
void gowin_sram_abort(void);
int gowin_sram_finish(uint32_t checksum, uint32_t *status);
void gowin_reload(void);
