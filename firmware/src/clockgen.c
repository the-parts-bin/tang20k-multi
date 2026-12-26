/* MS5351 clock generator: frequency planning, register programming,
 * persistence, and the USB vendor clock API.
 *
 * Planning: outputs are served in order O0, O1, O2. Each takes a free PLL if
 * one is left and uses an even integer MultiSynth divider (lowest jitter),
 * with the PLL tuned fractionally. When both PLLs are taken, the output shares
 * a PLL through a fractional MultiSynth divider.
 *
 * I2C programming and flash writes run in the main loop only; the USB control
 * handler just validates, plans and flags the work.
 */
#include <stddef.h>
#include <string.h>
#include "bflb_i2c.h"
#include "bflb_gpio.h"
#include "bflb_flash.h"
#include "bflb_irq.h"
#include "board_pins.h"
#include "clockgen.h"
#include "usb_ftdi.h"
#include "version.h"

#define XTAL_HZ        25000000u
#define VCO_MIN        600000000u
#define VCO_MAX        900000000u
#define MAX_DENOM      1048575u
#define MS5351_ADDR    0x60

#define STOCK_CFG_ADDR 0x200000u /* stock firmware's saved state (read only) */
#define OUR_CFG_ADDR   0x201000u /* this firmware's saved state */
#define CFG_MAGIC      0x4b433254u /* "T2CK" */

typedef struct {
    uint32_t a, b, c; /* a + b/c */
} frac_t;

typedef struct {
    bool en;
    uint32_t hz;
    uint8_t pll;
    uint8_t rlog2;
    bool ms_int;
    frac_t ms;
    double actual;
} out_plan_t;

typedef struct {
    bool used;
    frac_t mult;
} pll_plan_t;

typedef struct {
    out_plan_t o[CLK_OUTPUTS];
    pll_plan_t p[2];
} plan_t;

typedef struct {
    uint32_t magic;
    uint16_t version;
    uint16_t length;
    uint32_t hz[CLK_OUTPUTS];
    uint8_t en[CLK_OUTPUTS];
    uint8_t reserved;
    uint32_t crc;
} saved_cfg_t;

static struct bflb_device_s *i2c0;

static plan_t s_cur;               /* what is (being) programmed */
static plan_t s_pending;           /* written from IRQ context */
static volatile uint32_t s_pending_seq, s_applied_seq;
static volatile bool s_save_req;
static volatile int s_last_result;

static uint8_t s_shadow[256];
static bool s_shadow_valid;

/* --- small math helpers ---------------------------------------------------- */

static uint64_t gcd64(uint64_t a, uint64_t b)
{
    while (b) {
        uint64_t t = a % b;
        a = b;
        b = t;
    }
    return a;
}

/* Best rational approximation of rem/den (0 <= rem < den) with denominator
 * <= MAX_DENOM, via continued fractions (with semiconvergent check). */
static void approx_frac(uint64_t rem, uint64_t den, uint32_t *pb, uint32_t *pc)
{
    uint64_t g;
    if (rem == 0) {
        *pb = 0;
        *pc = 1;
        return;
    }
    g = gcd64(rem, den);
    rem /= g;
    den /= g;
    if (den <= MAX_DENOM) {
        *pb = (uint32_t)rem;
        *pc = (uint32_t)den;
        return;
    }
    uint64_t p0 = 0, q0 = 1, p1 = 1, q1 = 0; /* convergents */
    uint64_t x = rem, y = den;
    while (y) {
        uint64_t a = x / y;
        uint64_t q2 = q0 + a * q1;
        if (q2 > MAX_DENOM) {
            /* semiconvergent */
            uint64_t k = (MAX_DENOM - q0) / q1;
            uint64_t ps = p0 + k * p1, qs = q0 + k * q1;
            /* choose closer of p1/q1 and ps/qs (compare via doubles) */
            double v = (double)rem / (double)den;
            double e1 = (double)p1 / (double)q1 - v;
            double e2 = (double)ps / (double)qs - v;
            if (e1 < 0) {
                e1 = -e1;
            }
            if (e2 < 0) {
                e2 = -e2;
            }
            if (e2 < e1) {
                p1 = ps;
                q1 = qs;
            }
            break;
        }
        uint64_t p2 = p0 + a * p1;
        p0 = p1;
        q0 = q1;
        p1 = p2;
        q1 = q2;
        uint64_t t = x % y;
        x = y;
        y = t;
    }
    if (p1 >= q1) { /* rounding reached 1: clamp just below */
        p1 = q1 - 1;
    }
    *pb = (uint32_t)p1;
    *pc = (uint32_t)q1;
}

static frac_t make_frac(uint64_t num, uint64_t den)
{
    frac_t f;
    f.a = (uint32_t)(num / den);
    approx_frac(num % den, den, &f.b, &f.c);
    return f;
}

static double frac_val(frac_t f)
{
    return (double)f.a + (double)f.b / (double)f.c;
}

/* --- planning --------------------------------------------------------------- */

static int plan_order(const bool en[CLK_OUTPUTS], const uint32_t hz[CLK_OUTPUTS], const uint8_t order[CLK_OUTPUTS],
                      plan_t *pl)
{
    memset(pl, 0, sizeof(*pl));

    for (int k = 0; k < CLK_OUTPUTS; k++) {
        int i = order[k];
        out_plan_t *o = &pl->o[i];
        o->en = en[i];
        o->hz = hz[i];
        if (!en[i]) {
            continue;
        }
        if (hz[i] < CLK_MIN_HZ || hz[i] > CLK_MAX_HZ) {
            return -1;
        }
        uint32_t r = 1;
        o->rlog2 = 0;
        while ((uint64_t)hz[i] * r < 500000 && o->rlog2 < 7) {
            r <<= 1;
            o->rlog2++;
        }
        uint64_t f = (uint64_t)hz[i] * r; /* MultiSynth output frequency */

        int pll = -1;
        for (int p = 0; p < 2; p++) {
            if (!pl->p[p].used) {
                pll = p;
                break;
            }
        }
        if (pll >= 0) {
            /* own PLL: even integer divider, PLL fractional */
            uint64_t d = VCO_MAX / f;
            if (d > 1800) {
                d = 1800;
            }
            d &= ~1ull;
            if (d < 6 || f * d < VCO_MIN) {
                return -2;
            }
            uint64_t vco = f * d;
            pl->p[pll].used = true;
            pl->p[pll].mult = make_frac(vco, XTAL_HZ);
            o->pll = (uint8_t)pll;
            o->ms.a = (uint32_t)d;
            o->ms.b = 0;
            o->ms.c = 1;
            o->ms_int = true;
        } else {
            /* share a PLL with a fractional divider */
            int best = -1;
            for (int p = 0; p < 2; p++) {
                double div = XTAL_HZ * frac_val(pl->p[p].mult) / (double)f;
                if (div >= 8.0 && div <= 1800.0) {
                    best = p;
                    break;
                }
            }
            if (best < 0) {
                return -3;
            }
            frac_t m = pl->p[best].mult;
            uint64_t num = (uint64_t)XTAL_HZ * ((uint64_t)m.a * m.c + m.b);
            uint64_t den = (uint64_t)m.c * f;
            o->pll = (uint8_t)best;
            o->ms = make_frac(num, den);
            o->ms_int = (o->ms.b == 0 && (o->ms.a & 1) == 0);
        }
        o->actual = XTAL_HZ * frac_val(pl->p[o->pll].mult) / frac_val(o->ms) / (double)r;
    }
    return 0;
}

/* Outputs are given PLLs in priority order O0, O1, O2. If that order can't
 * serve every output (e.g. a high frequency needing a divider below 8 would
 * have to share), try the other orders before giving up. */
static int plan_outputs(const bool en[CLK_OUTPUTS], const uint32_t hz[CLK_OUTPUTS], plan_t *pl)
{
    static const uint8_t orders[6][CLK_OUTPUTS] = {
        { 0, 1, 2 }, { 0, 2, 1 }, { 1, 0, 2 }, { 1, 2, 0 }, { 2, 0, 1 }, { 2, 1, 0 },
    };
    int ret = -1;
    for (int n = 0; n < 6; n++) {
        ret = plan_order(en, hz, orders[n], pl);
        if (ret == 0 || ret == -1) { /* -1: frequency out of range, no order helps */
            return ret;
        }
    }
    return ret;
}

/* --- register image ---------------------------------------------------------- */

static void encode_p(frac_t f, uint32_t *p1, uint32_t *p2, uint32_t *p3)
{
    uint32_t fl = (uint32_t)(((uint64_t)128 * f.b) / f.c);
    *p1 = 128 * f.a + fl - 512;
    *p2 = 128 * f.b - f.c * fl;
    *p3 = f.c;
}

static void build_image(const plan_t *pl, uint8_t img[256])
{
    memset(img, 0, 256);
    uint8_t oe = 0xff;

    for (int p = 0; p < 2; p++) {
        frac_t m = pl->p[p].used ? pl->p[p].mult : (frac_t){ 32, 0, 1 };
        uint32_t p1, p2, p3;
        encode_p(m, &p1, &p2, &p3);
        uint8_t *r = &img[26 + 8 * p];
        r[0] = (p3 >> 8) & 0xff;
        r[1] = p3 & 0xff;
        r[2] = (p1 >> 16) & 0x03;
        r[3] = (p1 >> 8) & 0xff;
        r[4] = p1 & 0xff;
        r[5] = (uint8_t)(((p3 >> 12) & 0xf0) | ((p2 >> 16) & 0x0f));
        r[6] = (p2 >> 8) & 0xff;
        r[7] = p2 & 0xff;
    }
    for (int i = 0; i < CLK_OUTPUTS; i++) {
        const out_plan_t *o = &pl->o[i];
        frac_t ms = o->en ? o->ms : (frac_t){ 8, 0, 1 };
        uint32_t p1, p2, p3;
        encode_p(ms, &p1, &p2, &p3);
        uint8_t *r = &img[42 + 8 * i];
        r[0] = (p3 >> 8) & 0xff;
        r[1] = p3 & 0xff;
        r[2] = (uint8_t)(((o->en ? o->rlog2 : 0) << 4) | ((p1 >> 16) & 0x03));
        r[3] = (p1 >> 8) & 0xff;
        r[4] = p1 & 0xff;
        r[5] = (uint8_t)(((p3 >> 12) & 0xf0) | ((p2 >> 16) & 0x0f));
        r[6] = (p2 >> 8) & 0xff;
        r[7] = p2 & 0xff;

        uint8_t ctrl = 0x0c | 0x01; /* source = MultiSynth, 4 mA drive */
        if (o->en) {
            if (o->ms_int) {
                ctrl |= 0x40;
            }
            if (o->pll) {
                ctrl |= 0x20;
            }
            oe &= (uint8_t)~(1u << i);
        } else {
            ctrl |= 0x80; /* powered down */
        }
        img[16 + i] = ctrl;
    }
    for (int i = 19; i <= 23; i++) {
        img[i] = 0x80;
    }
    img[3] = oe;
    img[24] = 0x20; /* CLK2 Hi-Z when disabled: it shares the BL616 SPI clock net */
    img[183] = 0xd2; /* crystal load, as written by the stock firmware */
}

/* --- I2C ------------------------------------------------------------------------ */

static int reg_write(uint8_t reg, const uint8_t *data, uint16_t n)
{
    struct bflb_i2c_msg_s msgs[2];
    msgs[0].addr = MS5351_ADDR;
    msgs[0].flags = I2C_M_NOSTOP;
    msgs[0].buffer = &reg;
    msgs[0].length = 1;
    msgs[1].addr = MS5351_ADDR;
    msgs[1].flags = 0;
    msgs[1].buffer = (uint8_t *)data;
    msgs[1].length = n;
    return bflb_i2c_transfer(i2c0, msgs, 2);
}

static int reg_write1(uint8_t reg, uint8_t v)
{
    return reg_write(reg, &v, 1);
}

/* Write registers lo..hi of img that differ from the shadow, in bursts. */
static int write_range(const uint8_t img[256], int lo, int hi)
{
    int i = lo;
    while (i <= hi) {
        if (s_shadow_valid && s_shadow[i] == img[i]) {
            i++;
            continue;
        }
        int j = i;
        while (j + 1 <= hi && !(s_shadow_valid && s_shadow[j + 1] == img[j + 1])) {
            j++;
        }
        int ret = reg_write((uint8_t)i, &img[i], (uint16_t)(j - i + 1));
        if (ret < 0) {
            return ret;
        }
        i = j + 1;
    }
    return 0;
}

static int apply_plan(const plan_t *pl)
{
    uint8_t img[256];
    int ret;
    uint8_t reset = 0;

    build_image(pl, img);

    if (!s_shadow_valid) {
        /* same bring-up as the stock firmware */
        static const uint8_t pd[8] = { 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80 };
        if ((ret = reg_write1(3, 0xff)) < 0 || (ret = reg_write(16, pd, 8)) < 0 ||
            (ret = reg_write1(183, img[183])) < 0) {
            return ret;
        }
        reset = 0xa0;
    } else {
        if (memcmp(&s_shadow[26], &img[26], 8)) {
            reset |= 0x20;
        }
        if (memcmp(&s_shadow[34], &img[34], 8)) {
            reset |= 0x80;
        }
    }
    if ((ret = write_range(img, 26, 65)) < 0 || (ret = write_range(img, 16, 24)) < 0) {
        s_shadow_valid = false;
        return ret;
    }
    if (reset && (ret = reg_write1(177, reset)) < 0) {
        s_shadow_valid = false;
        return ret;
    }
    if ((ret = reg_write1(3, img[3])) < 0) {
        s_shadow_valid = false;
        return ret;
    }
    memcpy(s_shadow, img, sizeof(s_shadow));
    s_shadow_valid = true;
    return 0;
}

/* --- persistence -------------------------------------------------------------- */

static uint32_t crc32(const uint8_t *d, uint32_t n)
{
    uint32_t c = 0xffffffff;
    while (n--) {
        c ^= *d++;
        for (int k = 0; k < 8; k++) {
            c = (c >> 1) ^ (0xedb88320 & -(c & 1));
        }
    }
    return ~c;
}

static bool load_ours(bool en[CLK_OUTPUTS], uint32_t hz[CLK_OUTPUTS])
{
    saved_cfg_t c;
    if (bflb_flash_read(OUR_CFG_ADDR, (uint8_t *)&c, sizeof(c)) != 0) {
        return false;
    }
    if (c.magic != CFG_MAGIC || c.version != 1 || c.length != sizeof(c) ||
        c.crc != crc32((const uint8_t *)&c, offsetof(saved_cfg_t, crc))) {
        return false;
    }
    for (int i = 0; i < CLK_OUTPUTS; i++) {
        en[i] = c.en[i] != 0;
        hz[i] = c.hz[i];
    }
    return true;
}

static int save_ours(void)
{
    saved_cfg_t c;
    memset(&c, 0, sizeof(c));
    c.magic = CFG_MAGIC;
    c.version = 1;
    c.length = sizeof(c);
    for (int i = 0; i < CLK_OUTPUTS; i++) {
        c.en[i] = s_cur.o[i].en;
        c.hz[i] = s_cur.o[i].hz;
    }
    c.crc = crc32((const uint8_t *)&c, offsetof(saved_cfg_t, crc));
    if (bflb_flash_erase(OUR_CFG_ADDR, 4096) != 0) {
        return -1;
    }
    return bflb_flash_write(OUR_CFG_ADDR, (uint8_t *)&c, sizeof(c));
}

/* Import the stock firmware's saved MS5351 state (100-byte driver struct):
 *   0 xtal, 12+12p PLLp {u8 mult; u32 num @+4; u32 denom @+8},
 *   36+16d DIVd {u32 int; u32 num; u32 denom; u8 pll},
 *   84+3i OUTi {u8 rdiv; u8 inv; u8 div}, 93+i out enable, 96+d div enable. */
static bool load_stock(bool en[CLK_OUTPUTS], uint32_t hz[CLK_OUTPUTS])
{
    uint8_t b[100];
    if (bflb_flash_read(STOCK_CFG_ADDR, b, sizeof(b)) != 0) {
        return false;
    }
#define U32(o) ((uint32_t)b[o] | ((uint32_t)b[(o) + 1] << 8) | ((uint32_t)b[(o) + 2] << 16) | ((uint32_t)b[(o) + 3] << 24))
    if (U32(0) != XTAL_HZ) {
        return false;
    }
    bool any = false;
    for (int i = 0; i < CLK_OUTPUTS; i++) {
        en[i] = false;
        hz[i] = 0;
        if (b[93 + i] != 1) {
            continue;
        }
        uint8_t rdiv = b[84 + 3 * i], d = b[86 + 3 * i];
        if (d > 2 || b[96 + d] != 1 || rdiv > 7) {
            return false;
        }
        uint32_t di = U32(36 + 16 * d), dn = U32(40 + 16 * d), dd = U32(44 + 16 * d);
        uint8_t p = b[48 + 16 * d];
        if (p > 1 || di < 4 || di > 1800 || dd == 0 || dd > 0xfffff || dn > 0xfffff) {
            return false;
        }
        uint8_t m = b[12 + 12 * p];
        uint32_t pn = U32(16 + 12 * p), pd = U32(20 + 12 * p);
        if (m < 24 || m > 36 || pd == 0 || pd > 0xfffff || pn > 0xfffff) {
            return false;
        }
        double f = XTAL_HZ * (m + (double)pn / pd) / (di + (double)dn / dd) / (double)(1u << rdiv);
        /* The stock firmware approximates fractions coarsely (74.25 MHz came
         * out as 74.250005 MHz): snap to the nearest kHz within 10 ppm. */
        double k = (double)(uint32_t)(f / 1000.0 + 0.5) * 1000.0;
        if ((f > k ? f - k : k - f) <= f * 10e-6) {
            f = k;
        }
        en[i] = true;
        hz[i] = (uint32_t)(f + 0.5);
        any = true;
    }
#undef U32
    return any;
}

/* --- public API ---------------------------------------------------------------- */

static uint32_t s_boot[2]; /* outputs 0 and 1 as saved, 0: off */

void clockgen_init(void)
{
    bool en[CLK_OUTPUTS] = { false, false, false };
    uint32_t hz[CLK_OUTPUTS] = { 0, 0, 0 };
    struct bflb_device_s *gpio = bflb_device_get_by_name("gpio");

    bflb_gpio_init(gpio, PIN_I2C_0, GPIO_FUNC_I2C0 | GPIO_ALTERNATE | GPIO_PULLUP | GPIO_SMT_EN | GPIO_DRV_1);
    bflb_gpio_init(gpio, PIN_I2C_1, GPIO_FUNC_I2C0 | GPIO_ALTERNATE | GPIO_PULLUP | GPIO_SMT_EN | GPIO_DRV_1);
    i2c0 = bflb_device_get_by_name("i2c0");
    bflb_i2c_init(i2c0, 400000);

    if (!load_ours(en, hz)) {
        if (!load_stock(en, hz)) {
            for (int i = 0; i < CLK_OUTPUTS; i++) {
                en[i] = false;
            }
        }
    }
    if (plan_outputs(en, hz, &s_cur) != 0) {
        bool off[CLK_OUTPUTS] = { false, false, false };
        plan_outputs(off, hz, &s_cur);
    }
    s_pending = s_cur;
    for (int i = 0; i < 2; i++) {
        s_boot[i] = s_cur.o[i].en ? s_cur.o[i].hz : 0;
    }
    s_last_result = apply_plan(&s_cur);
}

int clockgen_set(uint8_t out, uint32_t hz)
{
    bool en[CLK_OUTPUTS];
    uint32_t f[CLK_OUTPUTS];
    plan_t pl;
    int ret;

    if (out >= CLK_OUTPUTS) {
        return -1;
    }
    uintptr_t flags = bflb_irq_save();
    for (int i = 0; i < CLK_OUTPUTS; i++) {
        en[i] = s_pending.o[i].en;
        f[i] = s_pending.o[i].hz;
    }
    en[out] = hz != 0;
    f[out] = hz;
    ret = plan_outputs(en, f, &pl);
    if (ret == 0) {
        s_pending = pl;
        s_pending_seq++;
    }
    bflb_irq_restore(flags);
    return ret;
}

/* Main loop: make sure CLK2 is off (Hi-Z) before the SPI link uses its net. */
void clockgen_release_clk2(void)
{
    if (s_pending.o[2].en) {
        clockgen_set(2, 0);
    }
    clockgen_service();
}

int clockgen_core(uint32_t hz0, uint32_t hz1)
{
    uint32_t hz[2] = { hz0 ? hz0 : s_boot[0], hz1 ? hz1 : s_boot[1] };
    bool change = false;

    for (int i = 0; i < 2; i++) {
        if (hz[i] != (s_pending.o[i].en ? s_pending.o[i].hz : 0)) {
            int r = clockgen_set((uint8_t)i, hz[i]);
            if (r) {
                return r;
            }
            change = true;
        }
    }
    if (change) {
        clockgen_service();
        return s_last_result;
    }
    return 0;
}

int clockgen_request_save(void)
{
    s_save_req = true;
    return 0;
}

bool clockgen_busy(void)
{
    return s_save_req || s_applied_seq != s_pending_seq;
}

int clockgen_last_result(void)
{
    return s_last_result;
}

void clockgen_get(uint8_t out, clk_status_t *st)
{
    uintptr_t flags = bflb_irq_save();
    const out_plan_t *o = &s_pending.o[out];
    st->enabled = o->en;
    st->requested_hz = o->hz;
    double a = o->en ? o->actual : 0.0;
    bflb_irq_restore(flags);
    st->actual_hz = (uint32_t)a;
    st->actual_mhz_frac = (uint32_t)((a - (double)st->actual_hz) * 1000.0 + 0.5);
    if (st->actual_mhz_frac >= 1000) {
        st->actual_mhz_frac = 999;
    }
}

void clockgen_service(void)
{
    if (s_applied_seq != s_pending_seq) {
        plan_t pl;
        uintptr_t flags = bflb_irq_save();
        uint32_t seq = s_pending_seq;
        pl = s_pending;
        bflb_irq_restore(flags);
        s_last_result = apply_plan(&pl);
        s_cur = pl;
        s_applied_seq = seq;
    }
    if (s_save_req && s_applied_seq == s_pending_seq) {
        s_save_req = false;
        int r = save_ours();
        if (r < 0) {
            s_last_result = r;
        }
    }
}

/* Stock-style "pll" listing of the programmed PLLs, dividers and outputs. */
void clockgen_print_details(int (*pr)(const char *fmt, ...))
{
    plan_t pl;
    uintptr_t flags = bflb_irq_save();
    pl = s_pending;
    bflb_irq_restore(flags);

    for (int p = 0; p < 2; p++) {
        frac_t m = pl.p[p].used ? pl.p[p].mult : (frac_t){ 0, 0, 1 };
        pr("\tP%c: %u,%u,%u\r\n", '0' + p, (unsigned)m.a, (unsigned)m.b, (unsigned)m.c);
    }
    for (int i = 0; i < CLK_OUTPUTS; i++) {
        const out_plan_t *o = &pl.o[i];
        pr("\t[%s]D%c@P%c: %u,%u,%u\r\n", o->en ? " EN" : "DIS", '0' + i, '0' + o->pll,
           (unsigned)o->ms.a, (unsigned)o->ms.b, (unsigned)o->ms.c);
    }
    for (int i = 0; i < CLK_OUTPUTS; i++) {
        const out_plan_t *o = &pl.o[i];
        pr("\t[%s]O%c@D%c: %u,%u\r\n", o->en ? " EN" : "DIS", '0' + i, '0' + i, (unsigned)o->rlog2, 0u);
    }
}

/* --- USB vendor clock API (IRQ context) ---------------------------------------- */

#define CLKAPI_INFO   0xA0
#define CLKAPI_GET    0xA1
#define CLKAPI_SET    0xA2
#define CLKAPI_SAVE   0xA3
#define CLKAPI_REBOOT 0xA4
#define CLKAPI_VER    1

extern void app_request_reboot(void);

static void put32(uint8_t *p, uint32_t v)
{
    p[0] = v & 0xff;
    p[1] = (v >> 8) & 0xff;
    p[2] = (v >> 16) & 0xff;
    p[3] = (v >> 24) & 0xff;
}

int clkapi_vendor_request(uint8_t req, bool dir_in, uint8_t **data, uint32_t *len)
{
    uint8_t *d = *data;

    switch (req) {
        case CLKAPI_INFO:
            if (!dir_in) {
                return -1;
            }
            memset(d, 0, 16);
            d[0] = 'T';
            d[1] = '2';
            d[2] = '0';
            d[3] = 'K';
            d[4] = CLKAPI_VER;
            d[5] = FW_VERSION_MAJOR;
            d[6] = FW_VERSION_MINOR;
            d[7] = FW_VERSION_PATCH;
            d[8] = CLK_OUTPUTS;
            d[9] = (clockgen_busy() ? 0x01 : 0) | (s_last_result < 0 ? 0x02 : 0);
            put32(&d[12], CLK_MAX_HZ);
            *len = 16;
            return 0;

        case CLKAPI_GET:
            if (!dir_in) {
                return -1;
            }
            for (int i = 0; i < CLK_OUTPUTS; i++) {
                clk_status_t st;
                clockgen_get((uint8_t)i, &st);
                uint8_t *e = d + 16 * i;
                memset(e, 0, 16);
                e[0] = st.enabled;
                put32(e + 4, st.requested_hz);
                put32(e + 8, st.actual_hz);
                put32(e + 12, st.actual_mhz_frac);
            }
            *len = 16 * CLK_OUTPUTS;
            return 0;

        case CLKAPI_SET: {
            if (dir_in || *len != 5) {
                return -1;
            }
            uint32_t hz = d[1] | (d[2] << 8) | (d[3] << 16) | ((uint32_t)d[4] << 24);
            if (clockgen_set(d[0], hz) != 0) {
                return -1;
            }
            *len = 0;
            return 0;
        }

        case CLKAPI_SAVE:
            if (dir_in) {
                return -1;
            }
            clockgen_request_save();
            *len = 0;
            return 0;

        case CLKAPI_REBOOT:
            if (dir_in) {
                return -1;
            }
            app_request_reboot();
            *len = 0;
            return 0;

        default:
            return -1;
    }
}
