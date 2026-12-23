#include <string.h>
#include "bflb_mtimer.h"
#include "clockgen.h"
#include "core_load.h"
#include "drive.h"
#include "menu.h"
#include "menu_ui.h"
#include "sd_spi.h"
#include "uart_bridge.h"

#define BAUD       1008000u /* 25.2 MHz / 25 */
#define LISTEN_US  2500000u
#define LOST_US    500000u
#define REPEAT1_US 400000u
#define REPEAT_US  60000u
#define BOUNCE_US  60000u
#define SD_HZ      12000000u
#define LIST_SIZE  (300u * 1024) /* the end of the buffer is port A's */

#define FRAME 9

static enum { OFF, LISTEN, ON } s_state;
static uint64_t s_since;  /* listening */
static uint64_t s_heard;  /* the last frame */
static uint8_t s_f[FRAME];
static uint32_t s_n, s_good;
static bool s_draw;       /* the menu has to be drawn (again) */
static int s_error;       /* to show then */

#define HOST 2
static uint8_t s_keys[3][4]; /* a keyboard's, per port; HOST: tools/remote's */
static uint8_t s_pad[2];     /* a gamepad's directions and buttons */
static uint8_t s_btn;        /* the board's */
static uint64_t s_btn_at;
static int s_repeat;         /* the key held down, 0: none */
static uint64_t s_repeat_at;
static bool s_repeat_host;   /* it is tools/remote's */

static uint8_t s_esc[8];     /* an escape from the host */
static uint32_t s_esc_n;
static uint8_t s_reports[8][6]; /* its keyboard reports, still to be looked at */
static uint32_t s_rep_in, s_rep_out;

extern void app_kick_watchdog(void);

/* --- For menu_ui.c --------------------------------------------------------- */

void menu_send(const uint8_t *d, uint32_t n)
{
    uint64_t end = bflb_mtimer_get_time_us() + 100000;
    while (n && bflb_mtimer_get_time_us() < end) {
        uint32_t k = uart_borrowed_write(d, n);
        d += k;
        n -= k;
    }
}

static int card_read(uint32_t lba, uint8_t *buf, uint32_t count)
{
    app_kick_watchdog();
    return sd_read(lba, buf, count);
}

int menu_card_open(xf_t **x)
{
    *x = core_xf();
    clockgen_release_clk2(); /* it shares the SD card's clock net */
    sd_link_open();
    app_kick_watchdog();
    int r = sd_init(SD_HZ);
    app_kick_watchdog();
    return r ? r : xf_mount(*x, card_read);
}

void menu_card_close(void)
{
    sd_link_close();
}

void menu_launch(const char *core, const char *image)
{
    uint32_t v;
    s_error = core_launch_file(core, image, 0, 0, &v);
}

/* --- Coming and going ------------------------------------------------------ */

bool menu_on(void)
{
    return s_state == ON;
}

void menu_listen(void)
{
    uart_bridge_borrow(BAUD, false);
    s_state = LISTEN;
    s_since = bflb_mtimer_get_time_us();
    s_n = s_good = 0;
}

void menu_stop(void)
{
    if (s_state != OFF) {
        s_state = OFF;
        uart_bridge_return();
    }
}

void menu_buf_taken(void)
{
    s_draw = true;
}

static void begin(void)
{
    uart_bridge_borrow(BAUD, true);
    s_state = ON;
    s_draw = true;
    memset(s_keys, 0, sizeof(s_keys));
    s_pad[0] = s_pad[1] = 0xff; /* held, until seen released: */
    s_btn = 3;                  /* S2 may still be what led here */
    s_repeat = 0;
    s_esc_n = s_rep_in = s_rep_out = 0;
}

/* --- Keys ------------------------------------------------------------------ */

int menu_key(int key)
{
    if (s_state != ON || s_draw) {
        return -1;
    }
    ui_key(key);
    return 0;
}

static void pressed(int key, uint64_t now)
{
    menu_key(key);
    s_repeat = key == KEY_UP || key == KEY_DOWN || key == KEY_PGUP || key == KEY_PGDN ? key : 0;
    s_repeat_at = now + REPEAT1_US;
}

/* USB HID keyboard usages */
static int hid_key(uint8_t u)
{
    static const uint8_t nav[] = { KEY_HOME, KEY_PGUP, 0, KEY_END, KEY_PGDN, 0, 0, KEY_DOWN, KEY_UP };
    if (u >= 0x04 && u <= 0x1d) {
        return 'a' + u - 0x04;
    }
    if (u >= 0x1e && u <= 0x26) {
        return '1' + u - 0x1e;
    }
    if (u >= 0x4a && u <= 0x52) {
        return nav[u - 0x4a];
    }
    switch (u) {
        case 0x27: return '0';
        case 0x28: /* Enter */
        case 0x58: /* on the keypad */
        case 0x2c: /* space */
            return KEY_ENTER;
        case 0x29: /* Esc */
        case 0x2a: /* backspace */
            return KEY_BACK;
        case 0x3e: return KEY_RESCAN; /* F5 */
        case 0x5a: return KEY_DOWN;   /* the keypad's */
        case 0x60: return KEY_UP;
        default: return 0;
    }
}

static void keyboard(int port, const uint8_t *r, uint64_t now)
{
    uint8_t old[4];
    if (r[2] == 0x01) {
        return; /* too many keys at once: it doesn't say which */
    }
    memcpy(old, s_keys[port], 4);
    memcpy(s_keys[port], r + 2, 4);
    s_repeat = memcmp(old, r + 2, 4) ? 0 : s_repeat;
    s_repeat_host = port == HOST;
    for (int i = 0; i < 4; i++) {
        int k = r[2 + i] && !memchr(old, r[2 + i], 4) ? hid_key(r[2 + i]) : 0;
        if (k) {
            pressed(k, now);
        }
    }
}

/* The usual low-speed pads: X and Y (0, 0x7f, 0xff) in bytes 0 and 1 or, when
 * byte 0 is 1, in bytes 3 and 4; the four buttons in byte 5's high half. As
 * cores/nes/rtl/pads.sv has it. */
static void gamepad(int port, const uint8_t *r, uint64_t now)
{
    if ((r[0] & 3) == 2) {
        return; /* not the buttons */
    }
    uint8_t x = r[0] == 1 ? r[3] : r[0], y = r[0] == 1 ? r[4] : r[1];
    uint8_t b = (y < 0x40) | (y > 0xc0) << 1 | (x < 0x40) << 2 | (x > 0xc0) << 3 | (r[5] & 0xf0);
    uint8_t new = b & ~s_pad[port];
    if (b == s_pad[port]) {
        return;
    }
    s_pad[port] = b;
    s_repeat = 0;
    s_repeat_host = false;
    int k = new & 1 ? KEY_UP : new & 2 ? KEY_DOWN : new & 4 ? KEY_PGUP : new & 8 ? KEY_PGDN
            : new & 0x20 ? KEY_ENTER : new & 0x40 ? KEY_BACK : 0;
    if (k) {
        pressed(k, now);
    }
}

static void frame(const uint8_t *f, uint64_t now)
{
    uint8_t btn = f[1] >> 4 & 3, new = btn & ~s_btn;
    if (btn != s_btn && now - s_btn_at > BOUNCE_US) {
        s_btn = btn;
        s_btn_at = now;
        s_repeat_host = false;
        if (new) {
            pressed(new & 2 ? KEY_ENTER : KEY_NEXT, now);
        }
    }
    int port = f[1] >> 6 & 1;
    if (f[1] & 0x80) {
        uint8_t type = f[1] >> 2 * port & 3;
        if (type == 1) {
            keyboard(port, f + 2, now);
        } else if (type == 3) {
            gamepad(port, f + 2, now);
        }
    } else if (!(f[1] & 0x0f) && !s_repeat_host) {
        s_repeat = 0; /* unplugged */
    }
}

/* tools/remote's escapes, as the PCs take them (cores/pcxt/rtl/serial/
 * serial_link.sv): 0xF5 'K' and a keyboard report's six bytes, 0xF5 'M' and
 * three of a mouse's. The rest is for programs that aren't there. This only
 * collects them: it is called while the port's buffer is in use, and a key
 * may start a core. */
void menu_host(const uint8_t *d, uint32_t n)
{
    for (; n--; d++) {
        if (s_esc_n == 0 && *d != 0xf5) {
            continue;
        }
        s_esc[s_esc_n++] = *d;
        if (s_esc_n == 1) {
            continue;
        }
        uint32_t len = s_esc[1] == 'K' ? 8 : s_esc[1] == 'M' ? 5 : 2;
        if (s_esc_n < len) {
            continue;
        }
        s_esc_n = 0;
        if (len == 8 && s_rep_in - s_rep_out < 8) {
            memcpy(s_reports[s_rep_in++ % 8], s_esc + 2, 6);
        }
    }
}

/* --- The main loop's ------------------------------------------------------- */

static void receive(uint64_t now)
{
    uint8_t c;
    while (s_state != OFF && uart_borrowed_read(&c, 1)) {
        if (s_n == 0 && c != 0xa5) {
            continue;
        }
        s_f[s_n++] = c;
        if (s_n < FRAME) {
            continue;
        }
        uint8_t sum = 0;
        for (int i = 0; i < FRAME - 1; i++) {
            sum += s_f[i];
        }
        s_n = 0;
        if (sum != s_f[FRAME - 1]) {
            s_good = 0;
            continue;
        }
        s_heard = now;
        if (s_state == ON) {
            frame(s_f, now);
        } else if (++s_good == 3) {
            begin();
        }
    }
}

void menu_service(uint64_t now)
{
    if (s_state == OFF) {
        return;
    }
    receive(now);
    if (s_state == LISTEN && now > s_since && now - s_since > LISTEN_US) {
        menu_stop();
    } else if (s_state == ON && now > s_heard && now - s_heard > LOST_US) {
        menu_listen(); /* someone reconfigured the FPGA */
    }
    if (s_state != ON || core_held() || drive_active()) {
        return;
    }
    if (s_rep_out != s_rep_in && !s_draw) {
        keyboard(HOST, s_reports[s_rep_out++ % 8], now);
        return;
    }
    if (s_draw) {
        int e = s_error;
        s_error = 0;
        ui_start(g_core_buf, LIST_SIZE, e);
        s_draw = false;
    } else if (s_repeat && now >= s_repeat_at) {
        int k = s_repeat;
        menu_key(k);
        s_repeat_at = now + REPEAT_US;
    }
}
