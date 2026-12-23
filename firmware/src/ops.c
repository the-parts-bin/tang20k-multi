/* Long-running operations requested over USB (vendor requests 0xA5..0xA7):
 * FPGA SRAM load from the BL616 flash slot, FPGA reload from its own flash,
 * SD card access through the FPGA bridge, and bitstream-slot upload.
 *
 * The USB IRQ only queues one operation at a time; the main loop runs it.
 * The host polls OP_STATUS until busy clears.
 *
 *   0xA5 OP_START  OUT  u8 op, args...    (STALL if busy or invalid)
 *   0xA6 OP_STATUS IN   status block (see ops_status_t)
 *   0xA7 OP_DATA   IN   512-byte result buffer (SD_READ)
 */
#include <string.h>
#include "bflb_flash.h"
#include "bflb_irq.h"
#include "ops.h"
#include "gowin_jtag.h"
#include "sd_spi.h"
#include "clockgen.h"
#include "usb_ftdi.h"
#include "drive.h"
#include "core_load.h"
#include "menu.h"

#define OP_START  0xA5
#define OP_STATUS 0xA6
#define OP_DATA   0xA7

#define MAX_PAYLOAD 4096

typedef struct __attribute__((packed)) {
    uint8_t busy;
    uint8_t last_op;
    int16_t result;
    uint32_t value;
    uint8_t sd_ready;
    uint8_t sd_sdhc;
    uint8_t sd_r1;
    uint8_t reserved;
    uint32_t sd_ocr;
    uint32_t sd_blocks;
    uint8_t sd_csd[16];
} ops_status_t;

static volatile bool s_busy;
static volatile uint8_t s_op;
static uint32_t s_arg;
static uint32_t s_args[3]; /* those after s_arg */
static uint32_t s_len;
static uint8_t s_payload[MAX_PAYLOAD];
static uint8_t s_block[512];
static ops_status_t s_st;

static void finish(int result, uint32_t value)
{
    const sd_info_t *i = sd_info();
    s_st.result = (int16_t)result;
    s_st.value = value;
    s_st.sd_ready = i->ready;
    s_st.sd_sdhc = i->block_addressing;
    s_st.sd_r1 = i->r1_cmd0;
    s_st.sd_ocr = i->ocr;
    s_st.sd_blocks = i->blocks;
    memcpy(s_st.sd_csd, i->csd, 16);
    s_st.last_op = s_op;
    s_busy = false;
}

int ops_enter_bridge(uint32_t *status)
{
    clockgen_release_clk2(); /* MS5351 CLK2 shares the SPI clock net */
    return gowin_load_slot(GOWIN_SLOT_ADDR, status);
}

void ops_leave_bridge(void)
{
    sd_link_close();
    gowin_reload();
}

void ops_service(void)
{
    if (!s_busy) {
        return;
    }
    uint32_t v = 0;
    int r = 0;

    switch (s_op) {
        case OPS_FPGA_LOAD:
            r = ops_enter_bridge(&v);
            break;
        case OPS_FPGA_RELOAD:
            ops_leave_bridge();
            break;
        case OPS_IDCODE:
            v = gowin_idcode();
            break;
        case OPS_SD_WRITE:
            r = sd_write(s_arg, s_payload, s_len / 512);
            v = r ? (sd_info()->last_r1 | (sd_info()->last_token << 8)) : s_arg;
            break;
        case OPS_DRIVE_ENTER:
            r = drive_enter(s_arg != 0);
            v = sd_info()->blocks;
            break;
        case OPS_DRIVE_EXIT:
            r = drive_exit();
            break;
        case OPS_SD_INIT:
            clockgen_release_clk2();
            sd_link_open();
            r = sd_init(s_arg);
            v = sd_info()->blocks;
            break;
        case OPS_SD_READ:
            r = sd_read(s_arg, s_block, 1);
            v = r ? (sd_info()->last_r1 | (sd_info()->last_token << 8)) : s_arg;
            break;
        case OPS_SD_CLOSE:
            sd_link_close();
            break;
        case OPS_SLOT_ERASE: {
            uint32_t len = (s_arg + 4095) & ~4095u;
            if (len == 0 || len > GOWIN_SLOT_MAX) {
                r = -1;
                break;
            }
            for (uint32_t off = 0; off < len && !r; off += 65536) {
                uint32_t n = len - off < 65536 ? len - off : 65536;
                r = bflb_flash_erase(GOWIN_SLOT_ADDR + off, n);
                extern void app_kick_watchdog(void);
                app_kick_watchdog();
            }
            v = len;
            break;
        }
        case OPS_SLOT_WRITE:
            if (s_arg + s_len > GOWIN_SLOT_MAX) {
                r = -1;
                break;
            }
            r = bflb_flash_write(GOWIN_SLOT_ADDR + s_arg, s_payload, s_len);
            v = s_arg + s_len;
            break;
        case OPS_CORE_BEGIN:
            r = core_begin(s_arg);
            break;
        case OPS_CORE_WRITE:
            r = core_write(s_arg, s_payload, s_len);
            v = s_arg + s_len;
            break;
        case OPS_CORE_LAUNCH:
            r = drive_active() ? -1 : core_launch(s_arg, s_args[0], &v);
            break;
        case OPS_CORE_SD:
            r = drive_active() ? -1 : core_launch_sd(s_arg, s_args[0], s_args[1], s_args[2], &v);
            break;
        case OPS_MENU_KEY:
            if (s_arg) {
                r = menu_key(s_arg);
            } else if (!menu_on() && !drive_active()) {
                menu_listen();
            }
            v = menu_on();
            break;
        case OPS_CORE_FILE: {
            const char *core = (const char *)s_payload, *image = core + strlen(core) + 1;
            r = drive_active() ? -1 : core_launch_file(core, image, s_arg, s_args[0], &v);
            break;
        }
        default:
            r = -1;
            break;
    }
    finish(r, v);
}

bool ops_busy(void)
{
    return s_busy;
}

static uint32_t get32(const uint8_t *p)
{
    return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24);
}

int ops_vendor_request(uint8_t req, bool dir_in, uint8_t **data, uint32_t *len)
{
    uint8_t *d = *data;

    switch (req) {
        case OP_START: {
            if (dir_in || *len < 1 || s_busy) {
                return -1;
            }
            uint8_t op = d[0];
            switch (op) {
                case OPS_SD_INIT:
                    s_arg = *len == 5 ? get32(d + 1) : 0; /* optional data clock in Hz */
                    if (*len != 1 && *len != 5) {
                        return -1;
                    }
                    break;
                case OPS_SD_READ:
                case OPS_SLOT_ERASE:
                case OPS_CORE_BEGIN:
                case OPS_MENU_KEY:
                    if (*len != 5) {
                        return -1;
                    }
                    s_arg = get32(d + 1);
                    break;
                case OPS_SLOT_WRITE:
                case OPS_CORE_WRITE:
                    if (*len < 6 || *len - 5 > MAX_PAYLOAD) {
                        return -1;
                    }
                    s_arg = get32(d + 1);
                    s_len = *len - 5;
                    memcpy(s_payload, d + 5, s_len);
                    break;
                case OPS_SD_WRITE: /* u32 lba + 1..7 sectors */
                    if (*len < 5 + 512 || (*len - 5) % 512 || *len - 5 > MAX_PAYLOAD) {
                        return -1;
                    }
                    s_arg = get32(d + 1);
                    s_len = *len - 5;
                    memcpy(s_payload, d + 5, s_len);
                    break;
                case OPS_CORE_LAUNCH:
                case OPS_CORE_SD: {
                    uint32_t n = op == OPS_CORE_SD ? 4 : 2;
                    if (*len != 1 + 4 * n) {
                        return -1;
                    }
                    s_arg = get32(d + 1);
                    for (uint32_t i = 1; i < n; i++) {
                        s_args[i - 1] = get32(d + 1 + 4 * i);
                    }
                    break;
                }
                case OPS_CORE_FILE: {
                    uint32_t n = *len - 9; /* two strings, no more and no less */
                    if (*len < 9 + 3 || n > MAX_PAYLOAD || d[9] == 0 || d[*len - 1] != 0 ||
                        memchr(d + 9, 0, n - 1) == NULL) {
                        return -1;
                    }
                    s_arg = get32(d + 1);
                    s_args[0] = get32(d + 5);
                    memcpy(s_payload, d + 9, n);
                    break;
                }
                case OPS_DRIVE_ENTER:
                    s_arg = *len == 2 ? d[1] : 0; /* 1 = writable; default read-only */
                    if (*len != 1 && *len != 2) {
                        return -1;
                    }
                    break;
                case OPS_FPGA_LOAD:
                case OPS_FPGA_RELOAD:
                case OPS_IDCODE:
                case OPS_SD_CLOSE:
                case OPS_DRIVE_EXIT:
                    if (*len != 1) {
                        return -1;
                    }
                    break;
                default:
                    return -1;
            }
            s_op = op;
            s_st.busy = 1;
            s_busy = true;
            *len = 0;
            return 0;
        }
        case OP_STATUS:
            if (!dir_in) {
                return -1;
            }
            s_st.busy = s_busy;
            memcpy(d, &s_st, sizeof(s_st));
            *len = sizeof(s_st);
            return 0;
        case OP_DATA:
            if (!dir_in || s_busy) {
                return -1;
            }
            memcpy(d, s_block, sizeof(s_block));
            *len = sizeof(s_block);
            return 0;
        default:
            return -1;
    }
}
