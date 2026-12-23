/* Stock-compatible console on port B: help, pll_clk, pll (read-only), choose,
 * reboot. Output goes to the port B IN ring and is dropped, never blocked on,
 * when the host is not reading. */
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "usb_ftdi.h"
#include "console.h"
#include "clockgen.h"
#include "uart_bridge.h"
#include "version.h"

#define LINE_MAX 128
#define PROMPT   "TangNano20K />"

extern void app_request_reboot(void);
void clockgen_print_details(int (*pr)(const char *fmt, ...));

static char s_line[LINE_MAX];
static uint32_t s_len;
static bool s_last_cr;

int console_printf(const char *fmt, ...)
{
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (n > (int)sizeof(buf) - 1) {
        n = sizeof(buf) - 1;
    }
    if (n > 0) {
        ring_write(&g_port[PORT_B].tx, (const uint8_t *)buf, (uint32_t)n);
    }
    return n;
}

bool console_can_accept(void)
{
    /* every command's output fits in 1 KiB */
    return ring_free(&g_port[PORT_B].tx) >= 1024;
}

void console_enter(void)
{
    s_len = 0;
    console_printf("\r\nTang Nano 20K BL616 firmware " FW_VERSION_STR "\r\n" PROMPT);
}

/* --- commands ------------------------------------------------------------- */

static void cmd_help(int argc, char **argv)
{
    console_printf("shell commands list:\r\n");
    console_printf("help\r\npll_clk\r\npll\r\nchoose\r\nreboot\r\n");
}

static void pll_clk_usage(void)
{
    console_printf("pll_clk Ox[=<freq>] [-s]\r\n\r\nWhich:\r\n\tOx: O<0,1,2>\r\n\tfreq: xxx<M,K>\r\n"
                   "\t\tfreq must be integer and in 4K..=133M\r\n\t-s save config\r\n");
}

static void pll_clk_states(void)
{
    console_printf("\r\nCurr States:\r\n");
    for (int i = 0; i < CLK_OUTPUTS; i++) {
        clk_status_t st;
        clockgen_get((uint8_t)i, &st);
        console_printf("\t[%s]O%c: %u\r\n", st.enabled ? " EN" : "DIS", '0' + i,
                       st.enabled ? (unsigned)st.requested_hz : 0u);
    }
}

static bool parse_freq(const char *s, uint32_t *hz)
{
    char *end;
    unsigned long v = strtoul(s, &end, 10);
    if (end == s) {
        return false;
    }
    if (*end == 'M' || *end == 'm') {
        v *= 1000000ul;
        end++;
    } else if (*end == 'K' || *end == 'k') {
        v *= 1000ul;
        end++;
    }
    if (*end != '\0' || v < CLK_MIN_HZ || v > CLK_MAX_HZ) {
        return false;
    }
    *hz = (uint32_t)v;
    return true;
}

static void cmd_pll_clk(int argc, char **argv)
{
    bool save = false;
    bool did = false;

    if (argc < 2) {
        pll_clk_usage();
        pll_clk_states();
        return;
    }
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (!strcmp(a, "-s")) {
            save = true;
            continue;
        }
        if ((a[0] != 'O' && a[0] != 'o') || a[1] < '0' || a[1] > '2') {
            console_printf("unknown target: %c%c\r\n", a[0], a[1] ? a[1] : ' ');
            return;
        }
        uint8_t out = (uint8_t)(a[1] - '0');
        if (a[2] == '\0') {
            clockgen_set(out, 0);
            console_printf("disable out%c\r\n", a[1]);
            did = true;
            continue;
        }
        uint32_t hz;
        if (a[2] != '=' || !parse_freq(a + 3, &hz)) {
            console_printf("invalid value\r\n");
            return;
        }
        if (clockgen_set(out, hz) != 0) {
            console_printf("not support\r\n");
            return;
        }
        clk_status_t st;
        clockgen_get(out, &st);
        console_printf("target_freq = %u, actual %u.%03u\r\n", (unsigned)hz, (unsigned)st.actual_hz,
                       (unsigned)st.actual_mhz_frac);
        did = true;
    }
    if (save) {
        clockgen_request_save();
        console_printf("save success\r\n");
    }
    if (!did && !save) {
        pll_clk_usage();
    }
    pll_clk_states();
}

static void cmd_pll(int argc, char **argv)
{
    if (argc >= 2) {
        console_printf("not support\r\n");
        return;
    }
    console_printf("pll <\r\n\tPx[:mult[,num,denom]]\r\n\tDx[@Px:div[,num,denom]]\r\n\tOx[@Dx:rdiv[,inv]]>\r\n\r\n"
                   "Which:\r\n\tPx: P<0,1>\r\n\tDx: D<0,1,2>\r\n\tOx: O<0,1,2>\r\n");
    console_printf("\r\nCurr States:\r\n");
    clockgen_print_details(console_printf);
}

static void cmd_choose(int argc, char **argv)
{
    if (argc == 2 && !strcmp(argv[1], "uart")) {
        uart_bridge_set_mode(BRIDGE_MODE_UART);
        return;
    }
    if (argc == 2 && !strcmp(argv[1], "spi")) {
        uart_bridge_set_mode(BRIDGE_MODE_SPI);
        return;
    }
    console_printf("choose <uart,spi>\r\n");
}

static void cmd_reboot(int argc, char **argv)
{
    app_request_reboot();
}

static const struct {
    const char *name;
    void (*fn)(int, char **);
} cmds[] = {
    { "help", cmd_help },
    { "pll_clk", cmd_pll_clk },
    { "pll", cmd_pll },
    { "choose", cmd_choose },
    { "reboot", cmd_reboot },
};

static void execute(char *line)
{
    char *argv[8];
    int argc = 0;
    char *t = strtok(line, " \t");
    while (t && argc < 8) {
        argv[argc++] = t;
        t = strtok(NULL, " \t");
    }
    if (!argc) {
        return;
    }
    for (unsigned i = 0; i < sizeof(cmds) / sizeof(cmds[0]); i++) {
        if (!strcmp(argv[0], cmds[i].name)) {
            cmds[i].fn(argc, argv);
            return;
        }
    }
    console_printf("%s: command not found.\r\n", argv[0]);
}

void console_input(uint8_t c)
{
    if (c == '\n' && s_last_cr) {
        s_last_cr = false;
        return;
    }
    s_last_cr = c == '\r';

    if (c == '\r' || c == '\n') {
        console_printf("\r\n");
        s_line[s_len] = '\0';
        execute(s_line);
        s_len = 0;
        if (uart_bridge_mode() == BRIDGE_MODE_CONSOLE) {
            console_printf(PROMPT);
        }
        return;
    }
    if (c == 0x08 || c == 0x7f) {
        if (s_len) {
            s_len--;
            console_printf("\b \b");
        }
        return;
    }
    if (c >= 0x20 && c < 0x7f && s_len < LINE_MAX - 1) {
        s_line[s_len++] = (char)c;
        console_printf("%c", c);
    }
}
