/* Single-producer / single-consumer byte ring. Size must be a power of two.
 * head is only written by the producer, tail only by the consumer, so one side
 * may run in an interrupt without locking. */
#pragma once
#include <stdint.h>
#include <string.h>

typedef struct {
    uint8_t *buf;
    uint32_t size;
    volatile uint32_t head; /* total bytes ever written */
    volatile uint32_t tail; /* total bytes ever read */
} ring_t;

#define RING_BARRIER() __asm__ volatile("" ::: "memory")

static inline void ring_init(ring_t *r, uint8_t *buf, uint32_t size)
{
    r->buf = buf;
    r->size = size;
    r->head = 0;
    r->tail = 0;
}

static inline uint32_t ring_used(const ring_t *r) { return r->head - r->tail; }
static inline uint32_t ring_free(const ring_t *r) { return r->size - (r->head - r->tail); }

/* Producer side. Caller checks ring_free() first. */
static inline void ring_put(ring_t *r, uint8_t c)
{
    r->buf[r->head & (r->size - 1)] = c;
    RING_BARRIER();
    r->head++;
}

static inline uint32_t ring_write(ring_t *r, const uint8_t *src, uint32_t n)
{
    uint32_t f = ring_free(r);
    if (n > f) {
        n = f;
    }
    for (uint32_t i = 0; i < n; i++) {
        r->buf[(r->head + i) & (r->size - 1)] = src[i];
    }
    RING_BARRIER();
    r->head += n;
    return n;
}

/* Consumer side. */
static inline uint32_t ring_read(ring_t *r, uint8_t *dst, uint32_t n)
{
    uint32_t u = ring_used(r);
    if (n > u) {
        n = u;
    }
    for (uint32_t i = 0; i < n; i++) {
        dst[i] = r->buf[(r->tail + i) & (r->size - 1)];
    }
    RING_BARRIER();
    r->tail += n;
    return n;
}

/* Consumer side: drop everything currently queued. */
static inline void ring_clear(ring_t *r)
{
    r->tail = r->head;
}
