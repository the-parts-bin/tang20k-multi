#include <stdio.h>
#include <string.h>
#include "bflb_gpio.h"
#include "bflb_mtimer.h"
#include "board_pins.h"
#include "clockgen.h"
#include "core_load.h"
#include "exfat.h"
#include "menu.h"
#include "gowin_jtag.h"
#include "ops.h"
#include "ring.h"
#include "sd_spi.h"
#include "usb_ftdi.h"

#define PIN_ATTN    0
#define ATTN_US     1000000u
#define ATTN_UP_US  50000u
#define HOLD_US     5000000u
#define SD_HZ       12000000u

uint8_t g_core_buf[CORE_BUF_SIZE] __attribute__((aligned(4)));

static bool s_held;
static uint32_t s_len;  /* the file's */
static uint32_t s_have; /* its bytes so far, in order */
static uint64_t s_last; /* when the host last sent some */

static bool s_touched; /* the FPGA has lost what it had */

static bool s_armed;
static uint64_t s_low_since; /* 0: high */
static uint64_t s_high_since; /* released after long enough; 0: not */

extern void app_kick_watchdog(void);

/* --- The buffer ------------------------------------------------------------ */

bool core_held(void)
{
    return s_held;
}

static void hold(uint32_t len)
{
    s_held = true;
    menu_buf_taken();
    s_len = len;
    s_have = 0;
    s_last = bflb_mtimer_get_time_us();
}

static void let_go(void)
{
    if (s_held) {
        s_held = false;
        ring_clear(&g_port[PORT_A].tx); /* its bytes are the core's now */
    }
}

int core_begin(uint32_t len)
{
    if (len < CORE_HDR_SIZE || len > CORE_BUF_SIZE) {
        return CORE_ERR_FORMAT;
    }
    hold(len);
    return 0;
}

int core_write(uint32_t off, const uint8_t *data, uint32_t len)
{
    if (!s_held || off != s_have || len > s_len - s_have) {
        return CORE_ERR_FORMAT;
    }
    memcpy(g_core_buf + off, data, len);
    s_have += len;
    s_last = bflb_mtimer_get_time_us();
    return 0;
}

/* --- Launching ------------------------------------------------------------- */

static int kick(void *ctx, uint8_t *data, uint32_t len)
{
    app_kick_watchdog();
    return 0;
}

static int shift(void *ctx, uint8_t *data, uint32_t len)
{
    uint32_t *left = ctx;
    *left -= len;
    gowin_sram_write(data, len, *left == 0);
    app_kick_watchdog();
    return 0;
}

static void attn_arm(void)
{
    bflb_gpio_init(bflb_device_get_by_name("gpio"), PIN_ATTN, GPIO_INPUT | GPIO_PULLUP | GPIO_SMT_EN);
    s_low_since = s_high_since = 0;
    s_armed = true;
}

static int launch(uint32_t base, uint32_t sectors, uint32_t save, uint32_t *status)
{
    const core_hdr_t *h = (const core_hdr_t *)g_core_buf;
    uint64_t params = core_params(base, sectors);

    /* all that can be wrong with the file, before the FPGA is touched */
    if (!s_held || s_have != s_len) {
        return CORE_ERR_FORMAT;
    }
    int r = core_check(g_core_buf, s_len);
    app_kick_watchdog();
    if (r == 0 && params && !(h->flags & CORE_FLAG_LAUNCH)) {
        r = CORE_ERR_NO_LAUNCH;
    }
    if (r == 0) {
        r = core_unpack(g_core_buf, 0, 0, kick, NULL);
    }
    if (r) {
        return r;
    }

    clockgen_release_clk2(); /* it shares the SD card's clock net */
    if (clockgen_core(h->clock0, h->clock1)) {
        return CORE_ERR_CLOCK;
    }
    s_touched = true;
    r = gowin_sram_begin(h->idcode);
    if (r) {
        return r;
    }
    uint32_t left = h->raw_len;
    r = core_unpack(g_core_buf, params, save, shift, &left);
    if (r) {
        gowin_sram_abort();
        return r;
    }
    r = gowin_sram_finish(core_checksum(g_core_buf, params, save), status);
    if (r == 0 && (h->flags & CORE_FLAG_ATTN)) {
        attn_arm();
    }
    return r;
}

int core_launch(uint32_t base, uint32_t sectors, uint32_t *status)
{
    int r = launch(base, sectors, 0, status);
    let_go();
    return r;
}

/* --- From the SD card ------------------------------------------------------- */

static xf_t s_xf;

xf_t *core_xf(void)
{
    return &s_xf;
}

static int card_read(uint32_t lba, uint8_t *buf, uint32_t count)
{
    int r = 0;
    for (uint32_t n; r == 0 && count; lba += n, buf += 512 * n, count -= n) {
        n = count < 32 ? count : 32;
        r = sd_read(lba, buf, n);
        app_kick_watchdog();
    }
    return r;
}

static int card_write(uint32_t lba, const uint8_t *buf, uint32_t count)
{
    int r = sd_write(lba, buf, count);
    app_kick_watchdog();
    return r;
}

/* The file for what the image's game saves, "saves/FOLDER/NAME.sav", made if
 * it isn't there. *lba stays 0 if the core or the image has no use for one. */
static int save_file(const char *image, uint32_t base, uint32_t *lba)
{
    static char path[7 + 24 + XF_NAME_MAX + 6];
    const core_hdr_t *h = (const core_hdr_t *)g_core_buf;
    int r = core_check(g_core_buf, s_len);
    app_kick_watchdog();
    if (r || !(h->flags & CORE_FLAG_SAVE)) {
        return r;
    }
    if (h->save_mask) {
        static uint8_t sec[512];
        r = card_read(base, sec, 1);
        if (r || !(sec[h->save_off % 512] & h->save_mask)) {
            return r;
        }
    }
    const char *name = strrchr(image, '/');
    name = name ? name + 1 : image;
    const char *dot = strrchr(name, '.');
    int len = dot && dot != name ? (int)(dot - name) : (int)strlen(name);
    if (len > XF_NAME_MAX) {
        return XF_ERR_NAME;
    }
    snprintf(path, sizeof(path), "saves/%.23s/%.*s.sav", h->images[0] ? h->images : h->name, len, name);

    xf_file_t f;
    uint32_t sectors;
    r = xf_open(&s_xf, path, &f);
    if (r == XF_ERR_NOT_FOUND) {
        s_xf.write = card_write;
        r = xf_create(&s_xf, path, h->save_size);
        s_xf.write = NULL;
        if (r == 0) {
            r = xf_open(&s_xf, path, &f);
        }
    }
    if (r == 0) {
        r = f.size < h->save_size ? CORE_ERR_SAVE : xf_extent(&s_xf, &f, lba, &sectors);
        r = r == XF_ERR_FRAGMENTED ? CORE_ERR_SAVE : r;
    }
    return r;
}

/* Everything there may be to say against the image or the file comes before
 * the FPGA gives up the bridge. */
static int fetch(const char *core, const char *image, uint32_t *base, uint32_t *sectors, uint32_t *save,
                 uint32_t *what)
{
    xf_file_t f;
    int r = xf_mount(&s_xf, card_read);
    if (r == 0 && *image) {
        *what = 1;
        r = xf_open(&s_xf, image, &f);
        if (r == 0) {
            r = xf_extent(&s_xf, &f, base, sectors);
        }
        if (r == 0 && *sectors >> 28) {
            r = XF_ERR_TOO_BIG;
        }
    }
    if (r == 0) {
        *what = 0;
        r = xf_open(&s_xf, core, &f);
    }
    if (r == 0) {
        r = xf_load(&s_xf, &f, g_core_buf, CORE_BUF_SIZE);
        s_len = (uint32_t)f.size;
    }
    if (r == 0 && *image) {
        r = save_file(image, *base, save);
        *what = r <= CORE_ERR_SAVE ? 2 : 0;
    }
    return r;
}

/* core NULL: the file is the len bytes at lba. */
static int from_card(const char *core, const char *image, uint32_t lba, uint32_t len, uint32_t base,
                     uint32_t sectors, uint32_t *status)
{
    hold(CORE_BUF_SIZE); /* the buffer is whole sectors */
    bool menu = menu_on(); /* its core is a bridge, too */
    int r = 0;
    uint32_t save = 0;
    s_touched = !menu;
    if (menu) {
        clockgen_release_clk2();
    } else {
        r = ops_enter_bridge(status);
    }
    if (r == 0) {
        sd_link_open();
        r = sd_init(SD_HZ);
        if (r == 0) {
            *status = 0;
            if (core) {
                r = fetch(core, image, &base, &sectors, &save, status);
            } else {
                r = card_read(lba, g_core_buf, (len + 511) / 512);
                s_len = len;
            }
        }
        sd_link_close();
    }
    if (r == 0) {
        s_have = s_len;
        r = launch(base, sectors, save, status);
    }
    let_go();
    if (r && s_touched) {
        gowin_reload(); /* not the bridge, nor half a core */
    }
    return r;
}

int core_launch_sd(uint32_t lba, uint32_t len, uint32_t base, uint32_t sectors, uint32_t *status)
{
    if (len < CORE_HDR_SIZE || len > CORE_BUF_SIZE) {
        return CORE_ERR_FORMAT;
    }
    return from_card(NULL, NULL, lba, len, base, sectors, status);
}

int core_launch_file(const char *core, const char *image, uint32_t base, uint32_t sectors, uint32_t *status)
{
    return from_card(core, image, 0, 0, base, sectors, status);
}

/* --- Button S2 ------------------------------------------------------------- */

void attn_disarm(void)
{
    s_armed = false;
}

void core_service(uint64_t now)
{
    if (s_held && now - s_last > HOLD_US) {
        let_go();
    }
    if (!s_armed) {
        return;
    }
    if (GPIO_IN_REG >> PIN_ATTN & 1) {
        /* Only once it is released: S2 is on one of the FPGA's MODE pins, and
         * while it is held the FPGA doesn't load its flash */
        if (s_low_since && !s_high_since) {
            s_high_since = now - s_low_since >= ATTN_US ? now : 0;
            s_low_since = s_high_since ? s_low_since : 0;
        } else if (s_high_since && now - s_high_since >= ATTN_UP_US) {
            gowin_reload(); /* (which disarms) */
        }
    } else {
        s_high_since = 0;
        if (!s_low_since) {
            s_low_since = now;
        }
    }
}
