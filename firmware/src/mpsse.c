/* FT2232D MPSSE command engine, bit-banged on the BL616 GPIOs.
 *
 * Commands are parsed as a byte stream from port A. Execution stalls (and the
 * OUT endpoint stays NAKed) whenever the reply ring lacks space for the next
 * reply byte, so replies are never dropped. Any purge, reset or bitmode change
 * restarts the parser (see port_poll()).
 *
 * Low byte pins: bit0 TCK, bit1 TDI, bit2 TDO, bit3 TMS, bits 4..7 GPIOL0..3
 * (not connected; values are latched and read back).
 */
#include <stdbool.h>
#include "menu.h"
#include "bflb_gpio.h"
#include "bflb_clock.h"
#include "board_pins.h"
#include "usb_ftdi.h"
#include "mpsse.h"
#include "core_load.h"

#define BASE_HZ       6000000u /* FT2232D: 12 MHz / ((1 + div) * 2) */
#define WORK_BUDGET   4096     /* bits clocked per service call */

enum { K_BAD, K_SIMPLE, K_PARAM2, K_SHIFT_BYTES, K_SHIFT_BITS, K_TMS };
enum { P_OP, P_HDR, P_WDATA, P_RDATA, P_BITDATA, P_RBITS, P_TMSDATA };

static struct {
    uint8_t phase;
    uint8_t op;
    uint8_t kind;
    uint8_t hdr[2];
    uint8_t hdr_have, hdr_need;
    uint32_t count; /* bytes left (byte shifts) */

    uint8_t low_val, low_dir;
    uint8_t high_val, high_dir;
    bool loopback;
    uint32_t half_cycles;
    uint32_t cpu_hz;
} s;

static struct bflb_device_s *gpio;

static inline uint32_t rdcycle(void)
{
    uint32_t c;
    __asm__ volatile("csrr %0, mcycle" : "=r"(c));
    return c;
}

static inline void wait_until(uint32_t *t)
{
    if (s.half_cycles) {
        while ((uint32_t)(rdcycle() - *t) < s.half_cycles) {
        }
        *t = rdcycle();
    }
}

static void set_freq(uint32_t div)
{
    uint32_t hz = BASE_HZ / (div + 1);
    uint32_t c = s.cpu_hz / (2 * hz);
    s.half_cycles = c > 8 ? c - 8 : 0; /* rough allowance for loop overhead */
}

static void apply_low(uint8_t val, uint8_t dir)
{
    static const struct {
        uint8_t bit, pin;
    } outs[] = { { 0x01, PIN_TCK }, { 0x02, PIN_TDI }, { 0x08, PIN_TMS } };

    uint8_t changed_dir = dir ^ s.low_dir;
    if (dir & 0x0b) {
        attn_disarm(); /* the FPGA is the debugger's now */
    }
    s.low_val = val;
    s.low_dir = dir;

    uint32_t set = 0, clr = 0;
    for (unsigned i = 0; i < 3; i++) {
        uint32_t m = 1u << outs[i].pin;
        if (val & outs[i].bit) {
            set |= m;
        } else {
            clr |= m;
        }
    }
    GPIO_SET_REG = set;
    GPIO_CLR_REG = clr;

    /* Pins whose direction changed: output when the bit is set, Hi-Z input
     * (like a real FT2232D) when cleared. */
    for (unsigned i = 0; i < 3; i++) {
        if (changed_dir & outs[i].bit) {
            if (dir & outs[i].bit) {
                bflb_gpio_init(gpio, outs[i].pin, GPIO_OUTPUT | GPIO_FLOAT | GPIO_SMT_EN | GPIO_DRV_1);
                if (val & outs[i].bit) {
                    GPIO_SET_REG = 1u << outs[i].pin;
                } else {
                    GPIO_CLR_REG = 1u << outs[i].pin;
                }
            } else {
                bflb_gpio_init(gpio, outs[i].pin, GPIO_INPUT | GPIO_PULLUP | GPIO_SMT_EN);
            }
        }
    }
}

/* The Gowin SRAM loader takes TCK/TDI/TMS as outputs for the duration of a
 * load, whatever the host last set. */
void mpsse_claim_pins(void)
{
    bflb_gpio_init(gpio, PIN_TCK, GPIO_OUTPUT | GPIO_FLOAT | GPIO_SMT_EN | GPIO_DRV_1);
    bflb_gpio_init(gpio, PIN_TDI, GPIO_OUTPUT | GPIO_FLOAT | GPIO_SMT_EN | GPIO_DRV_1);
    bflb_gpio_init(gpio, PIN_TMS, GPIO_OUTPUT | GPIO_FLOAT | GPIO_SMT_EN | GPIO_DRV_1);
}

/* Hi-Z (weak pull-up, like an FT2232 with MPSSE off) on TCK/TDI/TMS. A
 * configured FPGA may use its JTAG pins as outputs, so the BL616 only drives
 * them while a host has set them as outputs with MPSSE 0x80. */
void mpsse_release_pins(void)
{
    bflb_gpio_init(gpio, PIN_TCK, GPIO_INPUT | GPIO_PULLUP | GPIO_SMT_EN);
    bflb_gpio_init(gpio, PIN_TDI, GPIO_INPUT | GPIO_PULLUP | GPIO_SMT_EN);
    bflb_gpio_init(gpio, PIN_TMS, GPIO_INPUT | GPIO_PULLUP | GPIO_SMT_EN);
    s.low_dir &= (uint8_t)~0x0b;
}

uint8_t mpsse_read_pins(void)
{
    uint8_t v = s.low_val & s.low_dir;
    v |= (uint8_t)~s.low_dir & 0xf0; /* unconnected GPIOL inputs read high */
    if ((GPIO_IN_REG >> PIN_TDO) & 1) {
        v |= 0x04;
    } else {
        v &= ~0x04;
    }
    return v;
}

void mpsse_reset(void)
{
    s.phase = P_OP;
    s.loopback = false;
    /* MPSSE switched off (bitmode reset) or USB reset: let go of the pins */
    if (g_port[PORT_A].bitmode != 0x02) {
        if ((s.low_dir & 0x0b) && !menu_on()) {
            menu_listen(); /* it may have loaded the menu's core */
        }
        mpsse_release_pins();
    }
}

void mpsse_init(void)
{
    gpio = bflb_device_get_by_name("gpio");
    s.cpu_hz = bflb_clk_get_system_clock(BFLB_SYSTEM_CPU_CLK);
    if (!s.cpu_hz) {
        s.cpu_hz = 320000000;
    }
    bflb_gpio_init(gpio, PIN_TDO, GPIO_INPUT | GPIO_PULLUP | GPIO_SMT_EN);
    /* Pins stay Hi-Z until the host sets directions (MPSSE 0x80); the latched
     * values are what they will drive then. */
    s.low_val = 0x08; /* TCK low, TDI low, TMS high */
    mpsse_release_pins();
    s.high_val = 0;
    s.high_dir = 0;
    set_freq(0);
    mpsse_reset();
}

/* --- bit clocking ---------------------------------------------------------- */

/* One TCK cycle starting from the idle level. TDI/TMS are set up first, TDO is
 * sampled in the middle of the cycle, just before the clock returns to idle,
 * which is correct for JTAG (TDO changes on the falling edge). */
static inline uint32_t clock_one(uint32_t tdi, int tms, uint32_t *t)
{
    uint32_t set = 0, clr = 0;
    if (tdi) {
        set |= M_TDI;
    } else {
        clr |= M_TDI;
    }
    if (tms >= 0) {
        if (tms) {
            set |= M_TMS;
        } else {
            clr |= M_TMS;
        }
    }
    GPIO_SET_REG = set;
    GPIO_CLR_REG = clr;
    wait_until(t);
    if (s.low_val & 0x01) {
        GPIO_CLR_REG = M_TCK;
    } else {
        GPIO_SET_REG = M_TCK;
    }
    wait_until(t);
    uint32_t tdo = s.loopback ? tdi : ((GPIO_IN_REG >> PIN_TDO) & 1);
    if (s.low_val & 0x01) {
        GPIO_SET_REG = M_TCK;
    } else {
        GPIO_CLR_REG = M_TCK;
    }
    return tdo;
}

static uint8_t shift_byte(uint8_t out, bool lsb)
{
    uint32_t t = rdcycle();
    uint8_t in = 0;
    for (int i = 0; i < 8; i++) {
        uint32_t bit = lsb ? (out >> i) & 1 : (out >> (7 - i)) & 1;
        uint32_t v = clock_one(bit, -1, &t);
        if (lsb) {
            in = (uint8_t)((in >> 1) | (v << 7));
        } else {
            in = (uint8_t)((in << 1) | v);
        }
    }
    s.low_val = (s.low_val & ~0x02) | (uint8_t)(((lsb ? out >> 7 : out) & 1) << 1);
    return in;
}

static uint8_t shift_bits(uint8_t out, unsigned n, bool lsb)
{
    uint32_t t = rdcycle();
    uint8_t in = 0;
    uint32_t last = 0;
    for (unsigned i = 0; i < n; i++) {
        uint32_t bit = lsb ? (out >> i) & 1 : (out >> (7 - i)) & 1;
        uint32_t v = clock_one(bit, -1, &t);
        last = bit;
        if (lsb) {
            in = (uint8_t)((in >> 1) | (v << 7));
        } else {
            in = (uint8_t)((in << 1) | v);
        }
    }
    s.low_val = (s.low_val & ~0x02) | (uint8_t)(last << 1);
    return in;
}

static uint8_t shift_tms(uint8_t data, unsigned n)
{
    uint32_t t = rdcycle();
    uint32_t tdi = data >> 7;
    uint8_t in = 0;
    uint32_t last = 0;
    for (unsigned i = 0; i < n; i++) {
        last = (data >> i) & 1;
        uint32_t v = clock_one(tdi, (int)last, &t);
        in = (uint8_t)((in >> 1) | (v << 7));
    }
    s.low_val = (s.low_val & ~0x0a) | (uint8_t)(tdi << 1) | (uint8_t)(last << 3);
    return in;
}

/* --- parser ----------------------------------------------------------------- */

static uint8_t classify(uint8_t op, uint8_t *hdr_need)
{
    *hdr_need = 0;
    if (op >= 0x10 && op <= 0x3f && (op & 0x30)) {
        if (op & 0x02) {
            *hdr_need = 1;
            return K_SHIFT_BITS;
        }
        *hdr_need = 2;
        return K_SHIFT_BYTES;
    }
    if ((op & 0xda) == 0x4a) {
        *hdr_need = 1;
        return K_TMS;
    }
    switch (op) {
        case 0x80:
        case 0x82:
        case 0x86:
            *hdr_need = 2;
            return K_PARAM2;
        case 0x81:
        case 0x83:
        case 0x84:
        case 0x85:
        case 0x87:
        case 0x88:
        case 0x89:
            return K_SIMPLE;
        default:
            return K_BAD;
    }
}

static void exec_simple(ftdi_port_t *p, uint8_t op)
{
    switch (op) {
        case 0x81:
            ring_put(&p->tx, mpsse_read_pins());
            break;
        case 0x83:
            ring_put(&p->tx, (uint8_t)((s.high_val & s.high_dir) | (~s.high_dir & 0xff)));
            break;
        case 0x84:
            s.loopback = true;
            break;
        case 0x85:
            s.loopback = false;
            break;
        case 0x87:
            port_request_flush(p);
            break;
        default: /* 0x88/0x89 wait-on-GPIOL1: not connected, don't hang */
            break;
    }
}

static void exec_param2(uint8_t op, uint8_t a, uint8_t b)
{
    switch (op) {
        case 0x80:
            apply_low(a, b);
            break;
        case 0x82:
            s.high_val = a;
            s.high_dir = b;
            break;
        case 0x86:
            set_freq(a | ((uint32_t)b << 8));
            break;
    }
}

void mpsse_service(void)
{
    ftdi_port_t *p = &g_port[PORT_A];
    uint32_t budget = WORK_BUDGET;
    const uint8_t *in;
    uint32_t avail;

    while (budget) {
        if (s.phase == P_RDATA) {
            /* read-only byte shift: driven by reply space, not input */
            bool lsb = s.op & 0x08;
            uint32_t n = ring_free(&p->tx);
            if (n > s.count) {
                n = s.count;
            }
            if (n > budget / 8 + 1) {
                n = budget / 8 + 1;
            }
            if (!n) {
                return;
            }
            uint8_t tdi = (s.low_val & 0x02) ? 0xff : 0x00;
            for (uint32_t i = 0; i < n; i++) {
                ring_put(&p->tx, shift_byte(tdi, lsb));
            }
            s.count -= n;
            budget = budget > n * 8 ? budget - n * 8 : 0;
            if (!s.count) {
                s.phase = P_OP;
            }
            continue;
        }

        if (s.phase == P_RBITS) {
            if (ring_free(&p->tx) < 1) {
                return;
            }
            unsigned n = (s.hdr[0] & 7) + 1;
            uint8_t tdi = (s.low_val & 0x02) ? 0xff : 0x00;
            ring_put(&p->tx, shift_bits(tdi, n, s.op & 0x08));
            budget = budget > n ? budget - n : 0;
            s.phase = P_OP;
            continue;
        }

        avail = port_rx_avail(p, &in);
        if (!avail) {
            return;
        }

        uint32_t used = 0;
        while (used < avail && budget) {
            uint8_t b = in[used];
            bool rd = s.op & 0x20;

            if (s.phase == P_OP) {
                uint8_t need;
                uint8_t kind = classify(b, &need);
                if (kind == K_BAD) {
                    if (ring_free(&p->tx) < 2) {
                        break;
                    }
                    ring_put(&p->tx, 0xfa);
                    ring_put(&p->tx, b);
                    used++;
                    continue;
                }
                if (kind == K_SIMPLE) {
                    if (ring_free(&p->tx) < 1) {
                        break;
                    }
                    exec_simple(p, b);
                    used++;
                    continue;
                }
                s.op = b;
                s.kind = kind;
                s.hdr_need = need;
                s.hdr_have = 0;
                s.phase = P_HDR;
                used++;
                continue;
            }

            if (s.phase == P_HDR) {
                s.hdr[s.hdr_have++] = b;
                used++;
                if (s.hdr_have < s.hdr_need) {
                    continue;
                }
                switch (s.kind) {
                    case K_PARAM2:
                        exec_param2(s.op, s.hdr[0], s.hdr[1]);
                        s.phase = P_OP;
                        break;
                    case K_SHIFT_BYTES:
                        s.count = (uint32_t)(s.hdr[0] | (s.hdr[1] << 8)) + 1;
                        s.phase = (s.op & 0x10) ? P_WDATA : P_RDATA;
                        break;
                    case K_SHIFT_BITS:
                        /* read-only bits need no data byte: run from the top */
                        s.phase = (s.op & 0x10) ? P_BITDATA : P_RBITS;
                        break;
                    case K_TMS:
                        s.phase = P_TMSDATA;
                        break;
                }
                if (s.phase == P_RDATA || s.phase == P_RBITS) {
                    break;
                }
                continue;
            }

            if (s.phase == P_WDATA) {
                if (rd && ring_free(&p->tx) < 1) {
                    break;
                }
                uint8_t r = shift_byte(b, s.op & 0x08);
                if (rd) {
                    ring_put(&p->tx, r);
                }
                used++;
                budget = budget > 8 ? budget - 8 : 0;
                if (--s.count == 0) {
                    s.phase = P_OP;
                }
                continue;
            }

            if (s.phase == P_BITDATA) {
                if (rd && ring_free(&p->tx) < 1) {
                    break;
                }
                unsigned n = (s.hdr[0] & 7) + 1;
                uint8_t r = shift_bits(b, n, s.op & 0x08);
                used++;
                if (rd) {
                    ring_put(&p->tx, r);
                }
                budget = budget > n ? budget - n : 0;
                s.phase = P_OP;
                continue;
            }

            if (s.phase == P_TMSDATA) {
                if (rd && ring_free(&p->tx) < 1) {
                    break;
                }
                unsigned n = (s.hdr[0] & 7) + 1;
                if (n > 7) {
                    n = 7;
                }
                uint8_t r = shift_tms(b, n);
                if (rd) {
                    ring_put(&p->tx, r);
                }
                used++;
                budget = budget > n ? budget - n : 0;
                s.phase = P_OP;
                continue;
            }

            break; /* P_RDATA / P_RBITS: handled at the top of the outer loop */
        }
        port_rx_consume(p, used);
        if (used < avail && s.phase != P_RDATA && s.phase != P_RBITS) {
            return; /* stalled on reply space, or budget exhausted */
        }
    }
}
