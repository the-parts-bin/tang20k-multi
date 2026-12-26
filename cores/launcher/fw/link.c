#include <string.h>
#include "hw.h"
#include "link.h"

#define BEAT_MS 30

bool link_card_wanted, link_card_back;
int link_error, link_error_what;
uint32_t link_last;
static bool s_there;
static uint8_t s_keys[8], s_in, s_out;
static uint32_t s_beat;

static void put(uint8_t c)
{
    while (UART_STATUS & 1) { }
    UART_DATA = c;
}

static void send(char kind, const char *a, const char *b)
{
    uint32_t na = a ? strlen(a) + 1 : 0, nb = b ? strlen(b) + 1 : 0;
    uint8_t sum = 0;
#define P(c) do { uint8_t c_ = (uint8_t)(c); sum = (uint8_t)(sum + c_); put(c_); } while (0)
    if (na + nb > 255) return;
    P(0xa6);
    P(kind);
    P(na + nb);
    for (uint32_t i = 0; i < na; i++) P(a[i]);
    for (uint32_t i = 0; i < nb; i++) P(b[i]);
    put(sum);
    s_beat = CLOCK_CNT;
}

void link_init(void)
{
    while (UART_STATUS & 1) { }
    for (uint32_t t = CLOCK_CNT; CLOCK_CNT - t < CLOCK_PER_MS; ) { }
    UART_DIV = 48;      // 1 Mbaud
    link_card_wanted = link_card_back = s_there = false;
}

static void got(const uint8_t *f)
{
    switch (f[1]) {
        case 'S':
            s_there = true;
            memcpy(&link_last, f + 3, 4);
            break;
        case 'K':
            if ((uint8_t)(s_in - s_out) < 8) s_keys[s_in++ & 7] = f[3];
            break;
        case 'P': link_card_wanted = true; link_card_back = false; break;
        case 'R': link_card_back = true; link_card_wanted = false; break;
        case 'E':
            link_error = (int8_t)f[3];
            link_error_what = f[4];
            break;
    }
}

void link_poll(void)
{
    static uint8_t f[16];
    static uint32_t n;
    while (UART_STATUS & 2) {
        uint8_t c = (uint8_t)UART_DATA;
        if (n == 0 && c != 0xa6) continue;
        f[n++] = c;
        if (n == 3 && c > 8) n = 0;
        if (n < 4 || n < f[2] + 4u) continue;
        uint8_t sum = 0;
        for (uint32_t i = 0; i < n - 1; i++) sum = (uint8_t)(sum + f[i]);
        if (sum == c) got(f);
        n = 0;
    }
    if (CLOCK_CNT - s_beat > BEAT_MS * CLOCK_PER_MS) send('H', 0, 0);
}

bool link_there(void) { return s_there; }
void link_start(const char *core, const char *image) { link_error = 0; send('L', core, image); }
void link_card_free(void) { send('F', 0, 0); }
int link_key(void) { return s_in == s_out ? 0 : s_keys[s_out++ & 7]; }

uint32_t link_hash(uint32_t h, const char *s)
{
    do h = (h ^ (uint8_t)*s) * 16777619u; while (*s++);
    return h;
}
