#include "hw.h"
#include "sd.h"

enum { NO_CARD = -12, PROTOCOL = -13, TIMEOUT = -15, IO = -16 };
#define SCK_DIV(hz) ((CLOCK_HZ + 2 * (hz) - 1) / (2 * (hz)) - 1)

static int s_blocks;        // addressed by block, not byte
static int s_ready;

static int late(uint32_t since, uint32_t n) { return CLOCK_CNT - since > n * CLOCK_PER_MS; }

static uint8_t xfer(uint8_t b)
{
    SPI_DATA = b;
    while (SPI_CTRL & SPI_BUSY) { }
    return (uint8_t)SPI_DATA;
}

static void select(int on)
{
    SPI_CTRL = on ? SPI_CS_SD : 0;
    if (!on) xfer(0xff);    // the card lets go of its output
}

static int ready(void)
{
    uint32_t t = CLOCK_CNT;
    while (xfer(0xff) != 0xff) if (late(t, 500)) return 0;
    return 1;
}

static uint8_t cmd(uint8_t c, uint32_t arg)
{
    if (c && !ready()) return 0xff;
    xfer(0x40 | c);
    for (int i = 24; i >= 0; i -= 8) xfer((uint8_t)(arg >> i));
    xfer(c == 0 ? 0x95 : c == 8 ? 0x87 : 1);
    if (c == 12) xfer(0xff);
    for (int i = 0; i < 10; i++) {
        uint8_t r = xfer(0xff);
        if (!(r & 0x80)) return r;
    }
    return 0xff;
}

static int start(void)
{
    uint8_t r = 0xff, b[4];
    SPI_DIV = SCK_DIV(400000);
    SPI_CTRL = 0;
    for (int i = 0; i < 10; i++) xfer(0xff);
    for (int i = 0; i < 10; i++) {  // it may have been left in the middle of something
        select(1);
        r = cmd(0, 0);
        if (r == 1) break;
        select(0);
        for (int k = 0; k < 20; k++) xfer(0xff);
    }
    if (r != 1) return NO_CARD;
    int v2 = 0;
    if (cmd(8, 0x1aa) == 1) {
        for (int i = 0; i < 4; i++) b[i] = xfer(0xff);
        if ((b[2] & 15) != 1 || b[3] != 0xaa) return PROTOCOL;
        v2 = 1;
    }
    uint32_t t = CLOCK_CNT;
    do {
        r = cmd(55, 0);
        if (r <= 1) r = cmd(41, v2 ? 0x40000000u : 0);
    } while (r == 1 && !late(t, 1500));
    if (r) return TIMEOUT;
    s_blocks = 0;
    if (v2) {
        if (cmd(58, 0)) return PROTOCOL;
        for (int i = 0; i < 4; i++) b[i] = xfer(0xff);
        s_blocks = b[0] >> 6 & 1;
    }
    if (!s_blocks && cmd(16, 512)) return PROTOCOL;
    return 0;
}

int sd_open(void)
{
    BOARD = 1;
    int r = start();
    select(0);
    SPI_DIV = 0;            // 24 MHz
    s_ready = r == 0;
    if (r) BOARD = 0;
    return r;
}

void sd_close(void)
{
    s_ready = 0;
    SPI_CTRL = 0;
    BOARD = 0;
}

static int block(uint32_t *p)
{
    uint8_t t;
    uint32_t since = CLOCK_CNT;
    while ((t = xfer(0xff)) == 0xff) if (late(since, 200)) return IO;
    if (t != 0xfe) return IO;
    SPI_STREAM = 0;
    for (int i = 0; i < 127; i++) *p++ = SPI_STREAM;
    *p = SPI_LAST;
    xfer(0xff);
    xfer(0xff);
    return 0;
}

int sd_read(uint32_t lba, uint8_t *buf, uint32_t count)
{
    if (!s_ready) return IO;
    select(1);
    int r = cmd(count == 1 ? 17 : 18, s_blocks ? lba : lba * 512) ? IO : 0;
    for (uint32_t i = 0; i < count && !r; i++) r = block((uint32_t *)(buf + 512 * i));
    if (count > 1) {
        cmd(12, 0);
        ready();
    }
    select(0);
    return r;
}
