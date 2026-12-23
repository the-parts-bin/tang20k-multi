/* Drive mode: the board re-enumerates as a USB mass-storage device exposing
 * the micro SD card, reached through the FPGA SD bridge bitstream.
 *
 * Enter (OPS_DRIVE_ENTER): load the bridge from the BL616 flash slot into
 * FPGA SRAM, initialise the card, then swap the USB personality.
 * Exit (OPS_DRIVE_EXIT, or the host ejecting the drive): detach, release the
 * link, reload the FPGA from its own SPI flash, and come back as the FT2232
 * debugger.
 */
#include <string.h>
#include "usbd_core.h"
#include "usbd_msc.h"
#include "bflb_mtimer.h"
#include "bl616.h"
#include "drive.h"
#include "ops.h"
#include "sd_spi.h"
#include "usb_ftdi.h"

#define BUSID    0
#define SD_HZ    12000000u
#define MSC_IN   0x81
#define MSC_OUT  0x02

static bool s_active;
static uint64_t s_exit_at;

static const uint8_t dev_desc[] = {
    0x12, 0x01, 0x00, 0x02, 0x00, 0x00, 0x00, 0x40,
    0x09, 0x12, 0x01, 0x00, /* 1209:0001 (pid.codes test PID, personal use) */
    0x00, 0x01, 0x01, 0x02, 0x03, 0x01
};

#define MSC_CFG(type, mps)                                                   \
    {                                                                        \
        0x09, type, 0x20, 0x00, 0x01, 0x01, 0x00, 0x80, 0x32,                \
        0x09, 0x04, 0x00, 0x00, 0x02, 0x08, 0x06, 0x50, 0x02,                \
        0x07, 0x05, MSC_IN, 0x02, (mps) & 0xff, (mps) >> 8, 0x00,            \
        0x07, 0x05, MSC_OUT, 0x02, (mps) & 0xff, (mps) >> 8, 0x00,           \
    }

static const uint8_t cfg_hs[] = MSC_CFG(0x02, 512);
static const uint8_t cfg_fs[] = MSC_CFG(0x02, 64);
static const uint8_t oth_hs[] = MSC_CFG(0x07, 512);
static const uint8_t oth_fs[] = MSC_CFG(0x07, 64);
static const uint8_t qual[] = { 0x0a, 0x06, 0x00, 0x02, 0x00, 0x00, 0x00, 0x40, 0x01, 0x00 };

static const char *const strs[] = {
    (const char[]){ 0x09, 0x04 },
    "SIPEED",
    "Tang Nano 20K SD card",
};

static const uint8_t *d_dev(uint8_t speed) { return dev_desc; }
static const uint8_t *d_cfg(uint8_t speed) { return speed == USB_SPEED_HIGH ? cfg_hs : cfg_fs; }
static const uint8_t *d_qual(uint8_t speed) { return qual; }
static const uint8_t *d_oth(uint8_t speed) { return speed == USB_SPEED_HIGH ? oth_fs : oth_hs; }
static const char *d_str(uint8_t speed, uint8_t i)
{
    if (i == 3) {
        return usb_serial_string();
    }
    return i < sizeof(strs) / sizeof(strs[0]) ? strs[i] : NULL;
}

static const struct usb_descriptor msc_descriptor = {
    .device_descriptor_callback = d_dev,
    .config_descriptor_callback = d_cfg,
    .device_quality_descriptor_callback = d_qual,
    .other_speed_descriptor_callback = d_oth,
    .string_descriptor_callback = d_str,
};

static struct usbd_interface msc_intf;

/* --- CherryUSB MSC callbacks (main loop, polling mode) -------------------- */

void usbd_msc_get_cap(uint8_t busid, uint8_t lun, uint32_t *block_num, uint32_t *block_size)
{
    *block_num = sd_info()->blocks;
    *block_size = 512;
}

int usbd_msc_sector_read(uint8_t busid, uint8_t lun, uint32_t sector, uint8_t *buffer, uint32_t length)
{
    return sd_read(sector, buffer, length / 512) == 0 ? 0 : -1;
}

int usbd_msc_sector_write(uint8_t busid, uint8_t lun, uint32_t sector, uint8_t *buffer, uint32_t length)
{
    return sd_write(sector, buffer, length / 512) == 0 ? 0 : -1;
}

static void msc_event(uint8_t busid, uint8_t event)
{
}

/* ------------------------------------------------------------------------- */

bool drive_active(void)
{
    return s_active;
}

int drive_enter(bool writable)
{
    uint32_t st;
    int r;

    if (s_active) {
        return 0;
    }
    r = ops_enter_bridge(&st);
    if (r == 0) {
        sd_link_open();
        r = sd_init(SD_HZ);
    }
    if (r != 0) {
        ops_leave_bridge();
        return r;
    }

    usb_ftdi_stop();
    bflb_mtimer_delay_ms(200); /* let the host see the disconnect */

    usbd_desc_register(BUSID, &msc_descriptor);
    usbd_add_interface(BUSID, usbd_msc_init_intf(BUSID, &msc_intf, MSC_OUT, MSC_IN));
    msc_intf.vendor_handler = usb_common_vendor_request; /* INFO, ops (exit) */
    usbd_msc_set_readonly(BUSID, !writable);
    usbd_initialize(BUSID, USB_BASE, msc_event);
    s_active = true;
    s_exit_at = 0;
    return 0;
}

int drive_exit(void)
{
    if (!s_active) {
        return 0;
    }
    usbd_deinitialize(BUSID);
    s_active = false;
    ops_leave_bridge(); /* close the link, FPGA reloads from its SPI flash */
    bflb_mtimer_delay_ms(200);
    usb_ftdi_start();
    return 0;
}

void drive_service(void)
{
    if (!s_active) {
        return;
    }
    usbd_msc_polling(BUSID);
    if (usbd_msc_get_popup(BUSID)) {
        /* host ejected the drive: give it a moment to finish, then leave */
        uint64_t now = bflb_mtimer_get_time_ms();
        if (!s_exit_at) {
            s_exit_at = now + 300;
        } else if (now >= s_exit_at) {
            drive_exit();
        }
    }
}
