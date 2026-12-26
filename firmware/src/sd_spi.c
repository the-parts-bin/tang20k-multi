/* SD card in SPI mode, reached through the FPGA SD bridge bitstream over the
 * BL616's half-duplex link: GPIO0 CS, GPIO1 SCLK, GPIO3 DAT, GPIO2 DIR.
 *
 * BL616 SPI pin roles are fixed by pin number mod 4 (CS, CLK, MISO, MOSI), so
 * GPIO3 is MOSI; the GLB MOSI/MISO swap turns it into MISO for receiving.
 *   send:    DIR = 0 (FPGA forwards DAT to card CMD), swap off
 *   receive: swap on (GPIO3 becomes an input), DIR = 1 (FPGA drives DAT0)
 * GPIO2 is also the BOOT strap; it is only driven while the link is open.
 */
#include <string.h>
#include "bflb_gpio.h"
#include "bflb_spi.h"
#include "bflb_mtimer.h"
#include "bl616_glb.h"
#include "sd_spi.h"
#include "menu.h"
#include "core_load.h"

#define PIN_CS  0
#define PIN_CLK 1
#define PIN_DIR 2
#define PIN_DAT 3

#define FREQ_INIT 400000u
#define FREQ_FAST 12000000u

static struct bflb_device_s *gpio, *spi;
static bool s_open, s_rx;
static sd_info_t s_info;

extern void app_kick_watchdog(void);

static void dir_send(void)
{
    if (s_rx) {
        bflb_gpio_reset(gpio, PIN_DIR); /* FPGA releases DAT */
        GLB_Swap_MCU_SPI_0_MOSI_With_MISO(DISABLE);
        s_rx = false;
    }
}

static void dir_recv(void)
{
    if (!s_rx) {
        GLB_Swap_MCU_SPI_0_MOSI_With_MISO(ENABLE); /* GPIO3 becomes MISO */
        bflb_gpio_set(gpio, PIN_DIR);              /* FPGA drives DAT0 */
        s_rx = true;
    }
}

static void tx(const uint8_t *d, uint32_t n)
{
    dir_send();
    bflb_spi_poll_exchange(spi, d, NULL, n);
}

static void rx(uint8_t *d, uint32_t n)
{
    dir_recv();
    bflb_spi_poll_exchange(spi, NULL, d, n);
}

static uint8_t rx1(void)
{
    uint8_t b;
    rx(&b, 1);
    return b;
}

static void cs(bool active)
{
    if (active) {
        bflb_gpio_reset(gpio, PIN_CS);
    } else {
        bflb_gpio_set(gpio, PIN_CS);
        static const uint8_t ff = 0xff;
        tx(&ff, 1); /* 8 clocks so the card releases DAT0 */
    }
}

static void set_freq(uint32_t hz)
{
    struct bflb_spi_config_s cfg = {
        .freq = hz,
        .role = SPI_ROLE_MASTER,
        .mode = SPI_MODE0,
        .data_width = SPI_DATA_WIDTH_8BIT,
        .bit_order = SPI_BIT_MSB,
        .byte_order = SPI_BYTE_LSB,
        .tx_fifo_threshold = 0,
        .rx_fifo_threshold = 0,
    };
    bflb_spi_init(spi, &cfg);
}

static bool wait_ready(uint32_t ms)
{
    uint64_t end = bflb_mtimer_get_time_ms() + ms;
    do {
        if (rx1() == 0xff) {
            return true;
        }
    } while (bflb_mtimer_get_time_ms() < end);
    return false;
}

/* Send a command (CS already low); returns R1, or 0xff on timeout. */
static uint8_t cmd(uint8_t c, uint32_t arg)
{
    uint8_t crc = 0x01;
    if (c == 0) {
        crc = 0x95;
    } else if (c == 8) {
        crc = 0x87;
    }
    if (c != 0 && !wait_ready(500)) {
        return 0xff;
    }
    uint8_t f[6] = { (uint8_t)(0x40 | c), arg >> 24, arg >> 16, arg >> 8, arg, crc };
    tx(f, 6);
    if (c == 12) {
        rx1(); /* stuff byte */
    }
    for (int i = 0; i < 10; i++) {
        uint8_t r = rx1();
        if (!(r & 0x80)) {
            return r;
        }
    }
    return 0xff;
}

static uint8_t acmd(uint8_t c, uint32_t arg)
{
    uint8_t r = cmd(55, 0);
    if (r > 1) {
        return r;
    }
    return cmd(c, arg);
}

static bool read_data(uint8_t *buf, uint32_t n, uint32_t timeout_ms)
{
    uint64_t end = bflb_mtimer_get_time_ms() + timeout_ms;
    uint8_t t;
    do {
        t = rx1();
    } while (t == 0xff && bflb_mtimer_get_time_ms() < end);
    s_info.last_token = t;
    if (t != 0xfe) {
        return false;
    }
    rx(buf, n);
    uint8_t crc[2];
    rx(crc, 2);
    return true;
}

void sd_link_open(void)
{
    attn_disarm(); /* its pin is CS here */
    if (s_open) {
        return;
    }
    menu_card_take();
    gpio = bflb_device_get_by_name("gpio");
    spi = bflb_device_get_by_name("spi0");
    GLB_Swap_MCU_SPI_0_MOSI_With_MISO(DISABLE);
    s_rx = false;
    bflb_gpio_init(gpio, PIN_CS, GPIO_OUTPUT | GPIO_PULLUP | GPIO_SMT_EN | GPIO_DRV_1);
    bflb_gpio_set(gpio, PIN_CS);
    bflb_gpio_init(gpio, PIN_DIR, GPIO_OUTPUT | GPIO_PULLDOWN | GPIO_SMT_EN | GPIO_DRV_1);
    bflb_gpio_reset(gpio, PIN_DIR);
    bflb_gpio_init(gpio, PIN_CLK, GPIO_FUNC_SPI0 | GPIO_ALTERNATE | GPIO_PULLDOWN | GPIO_SMT_EN | GPIO_DRV_1);
    bflb_gpio_init(gpio, PIN_DAT, GPIO_FUNC_SPI0 | GPIO_ALTERNATE | GPIO_PULLUP | GPIO_SMT_EN | GPIO_DRV_1);
    set_freq(FREQ_INIT);
    s_open = true;
}

void sd_link_close(void)
{
    if (!s_open) {
        return;
    }
    dir_send();
    bflb_spi_deinit(spi);
    GLB_Swap_MCU_SPI_0_MOSI_With_MISO(DISABLE);
    /* release everything: Hi-Z inputs, DIR (BOOT strap) last */
    bflb_gpio_init(gpio, PIN_CS, GPIO_INPUT | GPIO_FLOAT);
    bflb_gpio_init(gpio, PIN_CLK, GPIO_INPUT | GPIO_FLOAT);
    bflb_gpio_init(gpio, PIN_DAT, GPIO_INPUT | GPIO_FLOAT);
    bflb_gpio_init(gpio, PIN_DIR, GPIO_INPUT | GPIO_PULLDOWN);
    s_open = false;
    memset(&s_info, 0, sizeof(s_info));
    menu_card_free();
}

const sd_info_t *sd_info(void)
{
    return &s_info;
}

int sd_init(uint32_t fast_hz)
{
    uint8_t r, b[16];
    memset(&s_info, 0, sizeof(s_info));
    if (!s_open) {
        return SD_ERR_LINK;
    }
    set_freq(FREQ_INIT);
    bflb_gpio_set(gpio, PIN_CS);
    static const uint8_t ff[10] = { 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff };
    tx(ff, sizeof(ff)); /* >= 74 clocks with CS high */

    /* A card left mid-transaction by the previous FPGA design may need a few
     * attempts (and idle clocks) before it answers CMD0. */
    for (int attempt = 0; attempt < 10; attempt++) {
        cs(true);
        r = cmd(0, 0);
        s_info.r1_cmd0 = r;
        if (r == 0x01) {
            break;
        }
        cs(false);
        tx(ff, sizeof(ff));
        bflb_mtimer_delay_ms(5);
    }
    if (r != 0x01) {
        cs(false);
        return SD_ERR_NO_CARD;
    }
    bool v2 = false;
    r = cmd(8, 0x1aa);
    if (r == 0x01) {
        rx(b, 4);
        if ((b[2] & 0x0f) != 0x01 || b[3] != 0xaa) {
            cs(false);
            return SD_ERR_PROTOCOL;
        }
        v2 = true;
    }
    uint64_t end = bflb_mtimer_get_time_ms() + 1500;
    do {
        r = acmd(41, v2 ? 0x40000000 : 0);
        app_kick_watchdog();
    } while (r == 0x01 && bflb_mtimer_get_time_ms() < end);
    if (r != 0x00) {
        cs(false);
        return SD_ERR_TIMEOUT;
    }
    if (v2) {
        if (cmd(58, 0) != 0x00) {
            cs(false);
            return SD_ERR_PROTOCOL;
        }
        rx(b, 4);
        s_info.ocr = ((uint32_t)b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
        s_info.block_addressing = (b[0] & 0x40) != 0;
    }
    if (!s_info.block_addressing && cmd(16, 512) != 0x00) {
        cs(false);
        return SD_ERR_PROTOCOL;
    }
    if (cmd(9, 0) != 0x00 || !read_data(s_info.csd, 16, 200)) {
        cs(false);
        return SD_ERR_PROTOCOL;
    }
    cs(false);

    const uint8_t *c = s_info.csd;
    if ((c[0] >> 6) == 1) { /* CSD v2: C_SIZE 22 bits, (C_SIZE + 1) * 512 KiB */
        uint32_t csize = ((uint32_t)(c[7] & 0x3f) << 16) | (c[8] << 8) | c[9];
        s_info.blocks = (csize + 1) * 1024;
    } else { /* CSD v1 */
        uint32_t read_bl_len = c[5] & 0x0f;
        uint32_t csize = ((uint32_t)(c[6] & 0x03) << 10) | (c[7] << 2) | (c[8] >> 6);
        uint32_t mult = ((c[9] & 0x03) << 1) | (c[10] >> 7);
        s_info.blocks = (csize + 1) << (mult + 2 + read_bl_len - 9);
    }
    s_info.fast_hz = fast_hz ? fast_hz : FREQ_FAST;
    set_freq(s_info.fast_hz);
    s_info.ready = true;
    return 0;
}

int sd_read(uint32_t lba, uint8_t *buf, uint32_t count)
{
    if (!s_info.ready) {
        return SD_ERR_NOT_READY;
    }
    uint32_t addr = s_info.block_addressing ? lba : lba * 512;
    int ret = 0;
    cs(true);
    if (count == 1) {
        s_info.last_r1 = cmd(17, addr);
        if (s_info.last_r1 != 0x00 || !read_data(buf, 512, 200)) {
            ret = SD_ERR_IO;
        }
    } else {
        if (cmd(18, addr) != 0x00) {
            ret = SD_ERR_IO;
        } else {
            for (uint32_t i = 0; i < count; i++) {
                if (!read_data(buf + 512 * i, 512, 200)) {
                    ret = SD_ERR_IO;
                    break;
                }
            }
            cmd(12, 0);
            wait_ready(500);
        }
    }
    cs(false);
    return ret;
}

static int write_block(uint8_t token, const uint8_t *data)
{
    static const uint8_t crc[2] = { 0xff, 0xff };
    uint8_t t[2] = { 0xff, token };
    tx(t, 2);
    tx(data, 512);
    tx(crc, 2);
    uint8_t resp = rx1();
    s_info.last_token = resp;
    if ((resp & 0x1f) != 0x05 || !wait_ready(500)) {
        return SD_ERR_IO;
    }
    return 0;
}

int sd_write(uint32_t lba, const uint8_t *buf, uint32_t count)
{
    if (!s_info.ready) {
        return SD_ERR_NOT_READY;
    }
    uint32_t addr = s_info.block_addressing ? lba : lba * 512;
    int ret = 0;
    cs(true);
    if (count == 1) {
        s_info.last_r1 = cmd(24, addr);
        ret = s_info.last_r1 != 0x00 ? SD_ERR_IO : write_block(0xfe, buf);
    } else {
        /* multi-block: pre-erase hint, then one CMD25 for the whole run */
        acmd(23, count);
        s_info.last_r1 = cmd(25, addr);
        if (s_info.last_r1 != 0x00) {
            ret = SD_ERR_IO;
        } else {
            for (uint32_t i = 0; i < count && !ret; i++) {
                ret = write_block(0xfc, buf + 512 * i);
            }
            static const uint8_t stop[2] = { 0xfd, 0xff };
            tx(stop, 1);
            rx1(); /* one byte before busy */
            if (!wait_ready(1000)) {
                ret = SD_ERR_IO;
            }
            if (ret) {
                cmd(13, 0); /* SEND_STATUS clears the error state */
                rx1();
            }
        }
    }
    cs(false);
    return ret;
}
