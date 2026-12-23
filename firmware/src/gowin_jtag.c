/* Load a bitstream from the BL616 flash slot into the GW2AR-18's SRAM over
 * JTAG, and trigger a reload from the FPGA's own SPI flash.
 *
 * The sequence follows openFPGALoader's Gowin::eraseSRAM / writeSRAM for the
 * GW2A family (Apache-2.0); the slot holds the exact shift data (see
 * tools/fs2slot.py). Runs in the main loop and blocks for about a second.
 */
#pragma GCC optimize("O2") /* (the rest is built for size) */
#include <string.h>
#include "bflb_flash.h"
#include "bflb_clock.h"
#include "board_pins.h"
#include "core_load.h"
#include "menu.h"
#include "gowin_jtag.h"
#include "mpsse.h"

#define NOOP            0x02
#define ERASE_SRAM      0x05
#define XFER_DONE       0x09
#define READ_IDCODE     0x11
#define INIT_ADDR       0x12
#define CONFIG_ENABLE   0x15
#define XFER_WRITE      0x17
#define CONFIG_DISABLE  0x3A
#define RELOAD          0x3C
#define STATUS_REGISTER 0x41

#define ST_CRC_ERROR    (1u << 0)
#define ST_MEMORY_ERASE (1u << 5)
#define ST_EDIT_MODE    (1u << 7)
#define ST_DONE_FINAL   (1u << 13)

#define TCK_HZ          10000000u
#define POLL_LIMIT      200000

extern void app_kick_watchdog(void);

static uint32_t s_half;

static inline uint32_t rdcycle(void)
{
    uint32_t c;
    __asm__ volatile("csrr %0, mcycle" : "=r"(c));
    return c;
}

static inline void delay_half(void)
{
    uint32_t t = rdcycle();
    while ((uint32_t)(rdcycle() - t) < s_half) {
    }
}

/* One TCK cycle; returns TDO as seen before the rising edge. */
static inline uint32_t tck(uint32_t tms, uint32_t tdi)
{
    GPIO_SET_REG = (tms ? M_TMS : 0) | (tdi ? M_TDI : 0);
    GPIO_CLR_REG = (tms ? 0 : M_TMS) | (tdi ? 0 : M_TDI);
    delay_half();
    uint32_t tdo = (GPIO_IN_REG >> PIN_TDO) & 1;
    GPIO_SET_REG = M_TCK;
    delay_half();
    GPIO_CLR_REG = M_TCK;
    return tdo;
}

static void tap_reset_to_idle(void)
{
    for (int i = 0; i < 6; i++) {
        tck(1, 0);
    }
    tck(0, 0);
}

static void idle_clocks(uint32_t n)
{
    while (n--) {
        tck(0, 0);
    }
}

/* From Run-Test/Idle: shift an 8-bit instruction, back to Run-Test/Idle. */
static void shift_ir8(uint8_t ir)
{
    tck(1, 0); /* Select-DR */
    tck(1, 0); /* Select-IR */
    tck(0, 0); /* Capture-IR */
    tck(0, 0); /* Shift-IR */
    for (int i = 0; i < 8; i++) {
        tck(i == 7, (ir >> i) & 1);
    }
    tck(1, 0); /* Update-IR */
    tck(0, 0); /* Idle */
}

static void send_command(uint8_t cmd)
{
    shift_ir8(cmd);
    idle_clocks(6);
}

static void dr_enter(void)
{
    tck(1, 0); /* Select-DR */
    tck(0, 0); /* Capture-DR */
    tck(0, 0); /* Shift-DR */
}

/* Shift bytes LSB first. If last, the final bit exits to Run-Test/Idle. */
static void dr_bytes(const uint8_t *tdi, uint8_t *tdo, uint32_t n, bool last)
{
    for (uint32_t k = 0; k < n; k++) {
        uint8_t o = tdi ? tdi[k] : 0xff, in = 0;
        for (int i = 0; i < 8; i++) {
            bool exit = last && k == n - 1 && i == 7;
            in |= (uint8_t)(tck(exit, (o >> i) & 1) << i);
        }
        if (tdo) {
            tdo[k] = in;
        }
    }
    if (last) {
        tck(1, 0); /* Update-DR */
        tck(0, 0); /* Idle */
    }
}

static uint32_t read_reg32(uint8_t cmd)
{
    uint8_t in[4];
    send_command(cmd);
    dr_enter();
    dr_bytes(NULL, in, 4, true);
    return in[0] | (in[1] << 8) | (in[2] << 16) | ((uint32_t)in[3] << 24);
}

static bool poll_flag(uint32_t mask, uint32_t value)
{
    for (int i = 0; i < POLL_LIMIT; i++) {
        if ((read_reg32(STATUS_REGISTER) & mask) == value) {
            return true;
        }
        if ((i & 255) == 0) {
            app_kick_watchdog();
        }
    }
    return false;
}

static void jtag_begin(void)
{
    uint32_t cpu = bflb_clk_get_system_clock(BFLB_SYSTEM_CPU_CLK);
    if (!cpu) {
        cpu = 320000000;
    }
    s_half = cpu / (2 * TCK_HZ);
    mpsse_claim_pins();
    GPIO_CLR_REG = M_TCK;
    tap_reset_to_idle();
}

static void jtag_end(void)
{
    tap_reset_to_idle();
    mpsse_release_pins();
}

uint32_t gowin_idcode(void)
{
    jtag_begin();
    uint32_t id = read_reg32(READ_IDCODE);
    jtag_end();
    return id;
}

/* openFPGALoader's gw2a_force_state(): needed when the status shows a CRC
 * error (e.g. after a failed flash boot). */
static void gw2a_force_state(void)
{
    if (!(read_reg32(STATUS_REGISTER) & ST_CRC_ERROR)) {
        return;
    }
    send_command(CONFIG_DISABLE);
    send_command(0);
    read_reg32(READ_IDCODE);
    read_reg32(STATUS_REGISTER);
    send_command(CONFIG_DISABLE);
    send_command(0);
    read_reg32(STATUS_REGISTER);
    read_reg32(READ_IDCODE);
    send_command(CONFIG_ENABLE);
    send_command(RELOAD);
    send_command(NOOP);
    send_command(CONFIG_DISABLE);
    send_command(NOOP);
    read_reg32(READ_IDCODE);
    send_command(NOOP);
    read_reg32(READ_IDCODE);
}

int gowin_slot_read_header(uint32_t addr, gowin_slot_hdr_t *h)
{
    if (bflb_flash_read(addr, (uint8_t *)h, sizeof(*h)) != 0) {
        return GOWIN_ERR_FLASH;
    }
    if (memcmp(h->magic, "T2BS", 4) || h->version != 1 || h->hdr_size != sizeof(*h) || h->length == 0 ||
        h->length > GOWIN_SLOT_MAX - sizeof(*h)) {
        return GOWIN_ERR_NO_SLOT;
    }
    return 0;
}

static int fail(int r)
{
    jtag_end();
    return r;
}

/* Up to shifting the data in: erases the SRAM. After an error the pins are
 * released already. */
int gowin_sram_begin(uint32_t idcode)
{
    attn_disarm();
    menu_stop();
    jtag_begin();
    if ((read_reg32(READ_IDCODE) & 0x0fffffff) != (idcode & 0x0fffffff)) {
        return fail(GOWIN_ERR_IDCODE);
    }

    /* erase SRAM */
    gw2a_force_state();
    send_command(CONFIG_ENABLE);
    if (!poll_flag(ST_EDIT_MODE, ST_EDIT_MODE)) {
        return fail(GOWIN_ERR_TIMEOUT);
    }
    send_command(ERASE_SRAM);
    send_command(NOOP);
    if (!poll_flag(ST_MEMORY_ERASE, ST_MEMORY_ERASE)) {
        return fail(GOWIN_ERR_TIMEOUT);
    }
    send_command(XFER_DONE);
    send_command(NOOP);
    send_command(CONFIG_DISABLE);
    send_command(NOOP);
    if (!poll_flag(ST_EDIT_MODE, 0)) {
        return fail(GOWIN_ERR_TIMEOUT);
    }

    /* write SRAM */
    send_command(CONFIG_ENABLE);
    send_command(INIT_ADDR);
    send_command(XFER_WRITE);
    dr_enter();
    return 0;
}

/* In Shift-DR, TMS low already: only TDI and TCK move, TDI as TCK falls. */
void gowin_sram_write(const uint8_t *data, uint32_t n, bool last)
{
    uint32_t half = s_half, t = rdcycle();
    if (last) {
        n--; /* the last byte's last bit needs TMS */
    }
    GPIO_CLR_REG = M_TMS;
    for (uint32_t k = 0; k < n; k++) {
        uint32_t b = data[k];
        for (int i = 0; i < 8; i++, b >>= 1) {
            GPIO_CLR_REG = b & 1 ? M_TCK : M_TCK | M_TDI;
            GPIO_SET_REG = b & 1 ? M_TDI : 0;
            while ((uint32_t)(rdcycle() - t) < half) {
            }
            GPIO_SET_REG = M_TCK;
            t = rdcycle();
            while ((uint32_t)(rdcycle() - t) < half) {
            }
            t = rdcycle();
        }
    }
    GPIO_CLR_REG = M_TCK;
    if (last) {
        dr_bytes(data + n, NULL, 1, true);
    }
}

void gowin_sram_abort(void)
{
    jtag_end(); /* (resets the TAP from any state) */
}

int gowin_sram_finish(uint32_t checksum, uint32_t *status_out)
{
    uint8_t cs[4] = { checksum & 0xff, (checksum >> 8) & 0xff, (checksum >> 16) & 0xff, checksum >> 24 };
    send_command(0x0a);
    dr_enter();
    dr_bytes(cs, NULL, 4, true);
    send_command(0x08);
    send_command(CONFIG_DISABLE);
    send_command(NOOP);

    uint32_t st = read_reg32(STATUS_REGISTER);
    if (status_out) {
        *status_out = st;
    }
    jtag_end();
    return (st & ST_DONE_FINAL) ? 0 : GOWIN_ERR_NOT_DONE;
}

int gowin_load_slot(uint32_t addr, uint32_t *status_out)
{
    static uint8_t buf[4096];
    gowin_slot_hdr_t h;
    int ret = gowin_slot_read_header(addr, &h);
    if (ret) {
        return ret;
    }

    /* verify the stored image before touching the FPGA */
    uint32_t crc = 0;
    for (uint32_t off = 0; off < h.length; off += sizeof(buf)) {
        uint32_t n = h.length - off < sizeof(buf) ? h.length - off : sizeof(buf);
        if (bflb_flash_read(addr + sizeof(h) + off, buf, n) != 0) {
            return GOWIN_ERR_FLASH;
        }
        crc = core_crc32(crc, buf, n);
        app_kick_watchdog();
    }
    if (crc != h.crc32) {
        return GOWIN_ERR_CRC;
    }

    ret = gowin_sram_begin(h.idcode);
    if (ret) {
        return ret;
    }
    for (uint32_t off = 0; off < h.length; off += sizeof(buf)) {
        uint32_t n = h.length - off < sizeof(buf) ? h.length - off : sizeof(buf);
        if (bflb_flash_read(addr + sizeof(h) + off, buf, n) != 0) {
            gowin_sram_abort();
            return GOWIN_ERR_FLASH;
        }
        gowin_sram_write(buf, n, off + n >= h.length);
        app_kick_watchdog();
    }
    return gowin_sram_finish(h.checksum, status_out);
}

void gowin_reload(void)
{
    attn_disarm();
    jtag_begin();
    send_command(RELOAD);
    send_command(NOOP);
    jtag_end();
    menu_listen();
}
