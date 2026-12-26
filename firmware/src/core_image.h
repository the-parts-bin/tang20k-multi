/* Core files (.t20, made by tools/mkcore.py): a bitstream packed with LZMA,
 * and how to patch the launch parameters into it (docs/launch.md). Plain C
 * without dependencies: firmware/tests/host runs it on a PC. */
#pragma once
#include <stdint.h>
#include <stdbool.h>

#define CORE_HDR_SIZE 1024
#define CORE_HDR_SAVE 1536 /* with CORE_FLAG_SAVE */
#define CORE_CHUNK    4096 /* the LZMA window; the most the sink gets at once */

typedef struct {
    uint32_t off;     /* the bitstream byte with this parameter bit */
    uint32_t crc_off; /* its row's CRC, two bytes */
    uint8_t mask;
    uint8_t weight;   /* the configuration checksum falls by 1 << weight */
    uint8_t crc[2];
} core_patch_t;

typedef struct {
    char magic[4]; /* "T20C" */
    uint16_t version;
    uint16_t hdr_size;
    uint32_t idcode;
    uint32_t raw_len;
    uint32_t packed_len;
    uint32_t raw_crc32;    /* unpatched, all parameters 0 */
    uint32_t packed_crc32;
    uint32_t checksum;     /* for the FPGA, all parameters 0 */
    uint32_t sum_off;      /* the bitstream's own copy, low 16 bits, two bytes */
    uint32_t flags;
    uint32_t sum;          /* what is there, all parameters 0 */
    char name[24];
    core_patch_t patch[64];
    char images[24]; /* the folder of its images, "images/" before it; "" in older files */
    /* with CORE_FLAG_SAVE: */
    uint32_t save_size;
    uint16_t save_off; /* only if this byte of the image, below 512, */
    uint8_t save_mask; /* has one of these bits; 0: always */
    uint8_t none1;
    uint32_t clock1; /* Hz at the MS5351's output 1 (FPGA pin 11); 0: as the board has it set */
    uint32_t clock0; /* the same for output 0 (pin 10) */
    uint8_t none[148];
    core_patch_t save_patch[32]; /* the place of the save's first block */
} core_hdr_t;

#define CORE_FLAG_LAUNCH 1u /* has launch parameters */
#define CORE_FLAG_ATTN   2u /* pin 86 is button S2 */
#define CORE_FLAG_NEED_IMAGE 4u /* the whole card is no use to it */
#define CORE_FLAG_SAVE   8u /* takes a file for what is saved */

enum {
    CORE_ERR_FORMAT = -21,
    CORE_ERR_CRC = -22,
    CORE_ERR_DATA = -23,
    CORE_ERR_NO_LAUNCH = -24, /* an image for a core without parameters */
    CORE_ERR_SINK = -25,
    CORE_ERR_SAVE = -26, /* the file for saves is there, but no good */
    CORE_ERR_CLOCK = -27, /* the clock generator doesn't do what the core needs */
};

/* Gets the bitstream piece by piece; nonzero stops. */
typedef int (*core_sink_t)(void *ctx, uint8_t *data, uint32_t len);

uint32_t core_crc32(uint32_t crc, const uint8_t *d, uint32_t n);

/* Checks the header and the packed data's CRC. */
int core_check(const uint8_t *file, uint32_t len);

/* The checksum to give the FPGA with these parameters; save is the first block
 * of the file for that, 0 for none. */
uint32_t core_checksum(const uint8_t *file, uint64_t params, uint32_t save);
uint64_t core_params(uint32_t base, uint32_t sectors);

/* Unpacks; patches params and save into it unless they are 0. Ends with
 * CORE_ERR_CRC if what came out (before patching) wasn't right. */
int core_unpack(const uint8_t *file, uint64_t params, uint32_t save, core_sink_t sink, void *ctx);
