#pragma once
#include <stdint.h>
#include <stdbool.h>

enum {
    OPS_FPGA_LOAD = 1,   /* load the bridge slot into FPGA SRAM */
    OPS_FPGA_RELOAD = 2, /* FPGA reconfigures from its own SPI flash */
    OPS_SD_INIT = 3,     /* open the SPI link and initialise the card */
    OPS_SD_READ = 4,     /* u32 lba -> 512 bytes via OP_DATA */
    OPS_SD_CLOSE = 5,
    OPS_SLOT_ERASE = 6,  /* u32 length */
    OPS_SLOT_WRITE = 7,  /* u32 offset, data */
    OPS_IDCODE = 8,
    OPS_DRIVE_ENTER = 9, /* become a USB mass-storage device for the SD card */
    OPS_DRIVE_EXIT = 10, /* back to the FT2232 debugger, FPGA reloaded */
    OPS_SD_WRITE = 11,   /* u32 lba, 512 bytes */
    OPS_CORE_BEGIN = 12, /* u32 length: a core file (.t20) follows, in order */
    OPS_CORE_WRITE = 13, /* u32 offset, data */
    OPS_CORE_LAUNCH = 14, /* u32 image's first block, u32 its sectors (0: none) */
    OPS_CORE_SD = 15,    /* u32 core file's lba, u32 length, then as CORE_LAUNCH */
    OPS_CORE_FILE = 16,  /* as CORE_LAUNCH, then the core file's name and the image's
                          * (or none), each with its 0 */
    OPS_MENU_KEY = 17,   /* u32: a key for the menu (menu_ui.h); 0: look whether it is there */
};

void ops_service(void);
bool ops_busy(void);
int ops_vendor_request(uint8_t req, bool dir_in, uint8_t **data, uint32_t *len);
int ops_enter_bridge(uint32_t *status);
void ops_leave_bridge(void);
