/* FT2232D-compatible USB device: two vendor interfaces (A = MPSSE/JTAG,
 * B = UART), FTDI control requests, and the Tang Nano 20K clock API. */
#pragma once
#include <stdint.h>
#include <stdbool.h>
#include "ring.h"

#define PORT_A 0 /* MPSSE / JTAG, EP 0x81 / 0x02 */
#define PORT_B 1 /* UART,         EP 0x83 / 0x04 */

#define FTDI_STATUS0 0x02 /* modem status byte the stock firmware sends */
#define FTDI_STATUS1 0x60 /* line status: THRE | TEMT */

typedef struct {
    /* static configuration */
    uint8_t in_ep, out_ep;
    uint8_t in_fifo, out_fifo;
    uint8_t *rxbuf[2];
    uint8_t *txpkt;
    ring_t tx; /* device -> host payload, filled by the main loop */

    /* OUT (host -> device) ping-pong; written by IRQ and main loop */
    volatile uint8_t rx_state[2]; /* RX_FREE / RX_ARMED / RX_FULL */
    volatile uint16_t rx_len[2];
    volatile uint32_t rx_tag[2]; /* rx_gen at completion */
    volatile uint32_t rx_seq[2]; /* completion order */
    volatile uint32_t rx_seq_ctr;
    uint16_t rx_off;             /* consumed bytes of the oldest full buffer */

    /* IN (device -> host) */
    volatile bool in_busy;
    uint64_t last_in_us;
    bool flush_req;

    /* generations: bumped from IRQ context on purge / reset events */
    volatile uint32_t rx_gen; /* host->device data before this is discarded */
    volatile uint32_t tx_gen; /* device->host data before this is discarded */
    uint32_t seen_rx_gen, seen_tx_gen;

    volatile uint8_t latency_ms;
    volatile uint8_t bitmode;
    volatile uint8_t bitmask;
} ftdi_port_t;

extern ftdi_port_t g_port[2];

/* UART line settings requested by the host for port B */
typedef struct {
    volatile uint32_t baud;
    volatile uint8_t data_bits; /* 7 or 8 */
    volatile uint8_t parity;    /* 0 none, 1 odd, 2 even, 3 mark, 4 space */
    volatile uint8_t stop_bits; /* 0 = 1, 1 = 1.5, 2 = 2 */
    volatile uint32_t change_seq;
} uart_line_t;

extern uart_line_t g_uart_line;

void usb_ftdi_init(void);
const char *usb_serial_string(void);
void usb_ftdi_start(void);
void usb_ftdi_stop(void);
bool usb_ftdi_configured(void);
uint16_t usb_ftdi_mps(void);

/* Main-loop side. port_poll() returns true if host->device data was purged
 * (or the port was reset) since the last call, i.e. parsers must restart. */
bool port_poll(ftdi_port_t *p, uint64_t now_us);
uint32_t port_rx_avail(ftdi_port_t *p, const uint8_t **data);
void port_rx_consume(ftdi_port_t *p, uint32_t n);
void port_request_flush(ftdi_port_t *p);

/* Hooks implemented elsewhere, called from USB IRQ context. They must be quick
 * and must not touch I2C or flash. Return 0 if handled, <0 to STALL. */
struct usb_setup_packet;
int usb_common_vendor_request(uint8_t busid, struct usb_setup_packet *setup, uint8_t **data, uint32_t *len);
int clkapi_vendor_request(uint8_t req, bool dir_in, uint8_t **data, uint32_t *len);
