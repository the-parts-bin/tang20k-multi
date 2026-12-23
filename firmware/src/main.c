/* Tang Nano 20K BL616 replacement firmware: FT2232D-compatible JTAG + UART,
 * MS5351 clock control. Single cooperative main loop; interrupts only move
 * data and flag work. A watchdog resets the chip if the loop ever stalls. */
#include "board.h"
#include "bflb_mtimer.h"
#include "bflb_wdg.h"
#include "bl616_glb.h"
#include "usb_ftdi.h"
#include "mpsse.h"
#include "uart_bridge.h"
#include "clockgen.h"
#include "ops.h"
#include "drive.h"
#include "core_load.h"
#include "menu.h"

#define WDG_TIMEOUT_MS 2000

static volatile bool s_reboot_req;
static struct bflb_device_s *s_wdg;

void app_kick_watchdog(void)
{
    if (s_wdg) {
        bflb_wdg_reset_countervalue(s_wdg);
    }
}

void app_request_reboot(void)
{
    s_reboot_req = true;
}

static struct bflb_device_s *wdg_start(void)
{
    struct bflb_device_s *wdg = bflb_device_get_by_name(BFLB_NAME_WDT);
    if (!wdg) {
        return NULL;
    }
    struct bflb_wdg_config_s cfg = {
        .clock_source = WDG_CLKSRC_32K,
        .clock_div = 31, /* ~1 kHz */
        .comp_val = WDG_TIMEOUT_MS,
        .mode = WDG_MODE_RESET,
    };
    bflb_wdg_init(wdg, &cfg);
    bflb_wdg_start(wdg);
    return wdg;
}

int main(void)
{
    uint64_t reboot_at = 0;

    mpsse_init();
    uart_bridge_init();
    clockgen_init(); /* takes GPIO21/22 from the SDK debug console for I2C */
    usb_ftdi_init();

    s_wdg = wdg_start();
    menu_listen();

    for (;;) {
        uint64_t now = bflb_mtimer_get_time_us();

        if (!core_held()) { /* (the core is where port A's replies go) */
            if (port_poll(&g_port[PORT_A], now)) {
                mpsse_reset();
            }
            mpsse_service();
        }

        bool b_restarted = port_poll(&g_port[PORT_B], now);
        uart_bridge_service(b_restarted);

        clockgen_service();
        ops_service();
        drive_service();
        core_service(bflb_mtimer_get_time_us());
        menu_service(bflb_mtimer_get_time_us());

        if (s_reboot_req) {
            if (!reboot_at) {
                reboot_at = now + 50000; /* let the control transfer finish */
            } else if (now >= reboot_at && !clockgen_busy()) {
                GLB_SW_System_Reset();
            }
        }
        app_kick_watchdog();
    }
}
