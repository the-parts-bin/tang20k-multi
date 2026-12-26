/* MS5351 (Si5351-compatible, 3 outputs) clock generator on the Tang Nano 20K. */
#pragma once
#include <stdint.h>
#include <stdbool.h>

#define CLK_OUTPUTS 3
#define CLK_MIN_HZ  4000u      /* same limits as the stock firmware */
#define CLK_MAX_HZ  133000000u

typedef struct {
    bool enabled;
    uint32_t requested_hz;
    uint32_t actual_mhz_frac; /* actual frequency, fractional part in milli-Hz */
    uint32_t actual_hz;       /* actual frequency, integer Hz */
} clk_status_t;

void clockgen_init(void);
/* Main loop: performs pending I2C programming and flash saves. */
void clockgen_service(void);

/* Safe to call from IRQ context: validate + plan only, I2C deferred.
 * hz == 0 disables the output. Returns 0 or a negative error. */
int clockgen_set(uint8_t out, uint32_t hz);
int clockgen_request_save(void);
void clockgen_get(uint8_t out, clk_status_t *st);
bool clockgen_busy(void);
void clockgen_release_clk2(void);
/* Main loop: outputs 0 and 1 at these for a core, or, 0, as at power-up. Not saved. */
int clockgen_core(uint32_t hz0, uint32_t hz1);
/* Last I2C apply result: 0 ok, <0 error (e.g. chip not responding). */
int clockgen_last_result(void);
