#pragma once
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    bool ready;
    bool block_addressing; /* SDHC/SDXC */
    uint8_t r1_cmd0;
    uint32_t ocr;
    uint32_t blocks; /* 512-byte blocks */
    uint8_t csd[16];
    uint8_t last_r1;    /* diagnostics of the last read/write */
    uint8_t last_token;
    uint32_t fast_hz;
} sd_info_t;

enum {
    /* distinct from the GOWIN_ERR_* codes (-1..-6) */
    SD_ERR_LINK = -11,
    SD_ERR_NO_CARD = -12,
    SD_ERR_PROTOCOL = -13,
    SD_ERR_TIMEOUT = -14,
    SD_ERR_NOT_READY = -15,
    SD_ERR_IO = -16,
};

void sd_link_open(void);
void sd_link_close(void);
int sd_init(uint32_t fast_hz);
const sd_info_t *sd_info(void);
int sd_read(uint32_t lba, uint8_t *buf, uint32_t count);
int sd_write(uint32_t lba, const uint8_t *buf, uint32_t count);
