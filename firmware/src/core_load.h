/* Whole cores (.t20, tools/mkcore.py) from RAM into the FPGA, and button S2 as
 * the way back from them. */
#pragma once
#include <stdint.h>
#include <stdbool.h>
#include "core_image.h"
#include "exfat.h"

#define CORE_BUF_SIZE (400u * 1024) /* tools/mkcore.py's ROOM */

/* The core file's place. Its end is also port A's reply ring, so the debugger
 * port rests while a core is held; it is let go of after a launch, or when the
 * host has stopped sending for 5 s. */
extern uint8_t g_core_buf[CORE_BUF_SIZE];
bool core_held(void);
xf_t *core_xf(void); /* the card's filesystem, between two launches the menu's */

int core_begin(uint32_t len);
int core_write(uint32_t off, const uint8_t *data, uint32_t len);
/* The file held into the FPGA, with the image's first block and size on the
 * card (0 sectors: the whole card is the disk). */
int core_launch(uint32_t base, uint32_t sectors, uint32_t *status);
/* The same, the file read from the card first, at lba. */
int core_launch_sd(uint32_t lba, uint32_t len, uint32_t base, uint32_t sectors, uint32_t *status);
/* The same by name, from the card's exFAT partition ("cores/pcxt.t20"). image,
 * unless it is "", is a file there too, in one piece, and replaces base and
 * sectors; what it saves goes to "saves/...", if the core has that. If a file
 * was the trouble, *status is 0 for the core, 1 for the image, 2 for the save. */
int core_launch_file(const char *core, const char *image, uint32_t base, uint32_t sectors, uint32_t *status);
void core_service(uint64_t now_us);

/* S2: a core with CORE_FLAG_ATTN pulls GPIO0 low while it is held; released
 * after a second of that, the FPGA goes back to what its SPI flash holds. Only watched
 * between a launch and the next time anyone else uses the pin or the FPGA. */
void attn_disarm(void);
