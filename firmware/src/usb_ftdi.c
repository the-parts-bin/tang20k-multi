/* FT2232D-compatible USB device for the Tang Nano 20K BL616.
 *
 * Differences from the stock firmware, all deliberate:
 *  - Purge / reset / bitmode requests take effect: queued data on both sides is
 *    discarded (including the packet sitting in the hardware FIFO), so a new
 *    host session always starts clean.
 *  - Control requests never start endpoint transfers themselves; only the main
 *    loop does, inside a critical section.
 *  - Host->device data is only accepted when there is room to process it
 *    (OUT is NAKed otherwise), and IN packets are only queued when the hardware
 *    FIFO is empty, so a purge can always discard them.
 *  - No asserts reachable from the host: bad requests are STALLed.
 */
#include <string.h>
#include "usbd_core.h"
#include "bflb_core.h"
#include "bflb_irq.h"
#include "bflb_efuse.h"
#include "bl616.h"
#include "hardware/usb_v2_reg.h"
#include "usb_ftdi.h"
#include "ops.h"
#include "core_load.h"

#define BUSID    0
#define HS_MPS   512
#define FS_MPS   64
#define A_TX_RING 65536 /* = largest single MPSSE read; host may batch freely */
#define B_TX_RING 4096

enum { RX_FREE = 0, RX_ARMED = 1, RX_FULL = 2 };

/* FTDI SIO requests */
#define SIO_RESET          0x00
#define SIO_MODEM_CTRL     0x01
#define SIO_SET_FLOW_CTRL  0x02
#define SIO_SET_BAUDRATE   0x03
#define SIO_SET_DATA       0x04
#define SIO_POLL_MODEM     0x05
#define SIO_SET_EVENT_CHAR 0x06
#define SIO_SET_ERROR_CHAR 0x07
#define SIO_SET_LATENCY    0x09
#define SIO_GET_LATENCY    0x0A
#define SIO_SET_BITMODE    0x0B
#define SIO_READ_PINS      0x0C
#define SIO_READ_EEPROM    0x90

#define SIO_RESET_SIO      0
#define SIO_RESET_PURGE_RX 1 /* chip receive buffer = device -> host data */
#define SIO_RESET_PURGE_TX 2 /* chip transmit buffer = host -> device data */

/* ------------------------------------------------------------------------ */
/* Descriptors: byte-identical to the stock firmware (HS); FS variant added. */

static const uint8_t device_desc[] = {
    0x12, 0x01, 0x00, 0x02, 0x00, 0x00, 0x00, 0x40,
    0x03, 0x04, 0x10, 0x60, 0x00, 0x05, 0x01, 0x02,
    0x03, 0x01
};

#define CFG_DESC(type, mps)                                                   \
    {                                                                         \
        0x09, type, 0x37, 0x00, 0x02, 0x01, 0x00, 0x80, 0x32,                 \
        0x09, 0x04, 0x00, 0x00, 0x02, 0xff, 0xff, 0xff, 0x02,                 \
        0x07, 0x05, 0x81, 0x02, (mps) & 0xff, (mps) >> 8, 0x01,               \
        0x07, 0x05, 0x02, 0x02, (mps) & 0xff, (mps) >> 8, 0x01,               \
        0x09, 0x04, 0x01, 0x00, 0x02, 0xff, 0xff, 0xff, 0x02,                 \
        0x07, 0x05, 0x83, 0x02, (mps) & 0xff, (mps) >> 8, 0x01,               \
        0x07, 0x05, 0x04, 0x02, (mps) & 0xff, (mps) >> 8, 0x01,               \
    }

static const uint8_t config_hs[] = CFG_DESC(0x02, HS_MPS);
static const uint8_t config_fs[] = CFG_DESC(0x02, FS_MPS);
static const uint8_t other_hs[] = CFG_DESC(0x07, HS_MPS);
static const uint8_t other_fs[] = CFG_DESC(0x07, FS_MPS);

static const uint8_t qualifier_desc[] = {
    0x0a, 0x06, 0x00, 0x02, 0x00, 0x00, 0x00, 0x40, 0x01, 0x00
};

/* The stock firmware uses the fixed serial "2023030621" on every board; this
 * one uses the chip's eFuse MAC so several boards can be told apart. */
static char s_serial[13] = "2023030621";

const char *usb_serial_string(void)
{
    return s_serial;
}

static void serial_init(void)
{
    uint8_t mac[8];
    if (bflb_efuse_get_chipid(mac) == 0) {
        static const char hex[] = "0123456789abcdef";
        for (int i = 0; i < 6; i++) {
            s_serial[2 * i] = hex[mac[i] >> 4];
            s_serial[2 * i + 1] = hex[mac[i] & 15];
        }
        s_serial[12] = '\0';
    }
}

#define STR_MANUFACTURER "SIPEED"
#define STR_PRODUCT      "20K's FRIEND"

static const char *const strings[] = {
    (const char[]){ 0x09, 0x04 },
    STR_MANUFACTURER,
    STR_PRODUCT,
};

/* FT2232D 93C46 EEPROM image (64 words) for FTDI READ_EEPROM, generated from
 * the same values as the USB descriptors so EEPROM readers see a consistent,
 * checksummed configuration. Layout as written by libftdi for the FT2232C/D. */
static uint8_t s_eeprom[128];

static uint8_t eeprom_put_string(uint8_t off, const char *s, uint8_t *ptr)
{
    uint8_t len = (uint8_t)(2 + 2 * strlen(s));
    if (off + len > 126) {
        ptr[0] = ptr[1] = 0;
        return off;
    }
    ptr[0] = 0x80 | off; /* word-addressed in the chip, byte offset | 0x80 here */
    ptr[1] = len;
    s_eeprom[off] = len;
    s_eeprom[off + 1] = 0x03; /* string descriptor */
    for (uint8_t i = 0; s[i]; i++) {
        s_eeprom[off + 2 + 2 * i] = (uint8_t)s[i];
        s_eeprom[off + 3 + 2 * i] = 0;
    }
    return (uint8_t)(off + len);
}

static void eeprom_build(void)
{
    uint8_t *e = s_eeprom;
    memset(e, 0, sizeof(s_eeprom));
    e[0] = 0x00;  /* channel A (JTAG/MPSSE): D2XX driver */
    e[1] = 0x08;  /* channel B (UART): VCP driver */
    e[2] = 0x03;  /* VID 0x0403 */
    e[3] = 0x04;
    e[4] = 0x10;  /* PID 0x6010 */
    e[5] = 0x60;
    e[6] = 0x00;  /* bcdDevice 0x0500 (FT2232D) */
    e[7] = 0x05;
    e[8] = 0x80;  /* bus powered */
    e[9] = 0x32;  /* 100 mA */
    e[10] = 0x08; /* serial number enabled */
    e[12] = 0x00; /* USB 2.00 */
    e[13] = 0x02;
    e[0x14] = 0x46; /* 93C46 */
    uint8_t off = 0x16;
    off = eeprom_put_string(off, STR_MANUFACTURER, &e[14]);
    off = eeprom_put_string(off, STR_PRODUCT, &e[16]);
    eeprom_put_string(off, s_serial, &e[18]);

    uint16_t c = 0xaaaa; /* FTDI checksum over words 0..62, stored in word 63 */
    for (int i = 0; i < 63; i++) {
        c ^= (uint16_t)(e[2 * i] | (e[2 * i + 1] << 8));
        c = (uint16_t)((c << 1) | (c >> 15));
    }
    e[126] = c & 0xff;
    e[127] = c >> 8;
}

static const uint8_t *dev_cb(uint8_t speed)
{
    (void)speed;
    return device_desc;
}

static const uint8_t *cfg_cb(uint8_t speed)
{
    return speed == USB_SPEED_HIGH ? config_hs : config_fs;
}

static const uint8_t *qual_cb(uint8_t speed)
{
    (void)speed;
    return qualifier_desc;
}

static const uint8_t *other_cb(uint8_t speed)
{
    return speed == USB_SPEED_HIGH ? other_fs : other_hs;
}

static const char *str_cb(uint8_t speed, uint8_t index)
{
    (void)speed;
    if (index == 3) {
        return s_serial;
    }
    if (index >= sizeof(strings) / sizeof(strings[0])) {
        return NULL;
    }
    return strings[index];
}

static const struct usb_descriptor ftdi_descriptor = {
    .device_descriptor_callback = dev_cb,
    .config_descriptor_callback = cfg_cb,
    .device_quality_descriptor_callback = qual_cb,
    .other_speed_descriptor_callback = other_cb,
    .string_descriptor_callback = str_cb,
};

/* ------------------------------------------------------------------------ */

USB_NOCACHE_RAM_SECTION USB_MEM_ALIGNX static uint8_t a_rx[2][HS_MPS];
USB_NOCACHE_RAM_SECTION USB_MEM_ALIGNX static uint8_t b_rx[2][HS_MPS];
USB_NOCACHE_RAM_SECTION USB_MEM_ALIGNX static uint8_t a_txpkt[HS_MPS];
USB_NOCACHE_RAM_SECTION USB_MEM_ALIGNX static uint8_t b_txpkt[HS_MPS];
#define a_txring (g_core_buf + CORE_BUF_SIZE - A_TX_RING) /* see core_load.h */
static uint8_t b_txring[B_TX_RING];

ftdi_port_t g_port[2];
uart_line_t g_uart_line = { .baud = 115200, .data_bits = 8 };

static volatile bool s_configured;
static volatile uint8_t s_speed = USB_SPEED_HIGH;

uint16_t usb_ftdi_mps(void)
{
    return s_speed == USB_SPEED_HIGH ? HS_MPS : FS_MPS;
}

bool usb_ftdi_configured(void)
{
    return s_configured;
}

/* --- low-level FIFO helpers (registers of the BL616 USB v2 controller) --- */

static inline bool fifo_empty(uint8_t fifo)
{
    return (getreg32(USB_BASE + USB_DEV_CXCFE_OFFSET) & (USB_F0_EMP << fifo)) != 0;
}

static void fifo_reset(uint8_t fifo)
{
    uint32_t reg = USB_BASE + USB_DEV_FIBC0_OFFSET + 4 * fifo;
    putreg32(getreg32(reg) | USB_FFRST0_HOV, reg);
}

static void fifo_wait_vdma_idle(uint8_t fifo)
{
    uint32_t reg = USB_BASE + USB_VDMA_F0PS1_OFFSET + 8 * fifo;
    for (int i = 0; i < 100000 && (getreg32(reg) & USB_VDMA_START_CXF); i++) {
    }
}

/* --- port state ----------------------------------------------------------- */

static ftdi_port_t *port_from_index(uint16_t windex)
{
    switch (windex & 0xff) {
        case 0: /* some hosts use 0 for the first port */
        case 1:
            return &g_port[PORT_A];
        case 2:
            return &g_port[PORT_B];
        default:
            return NULL;
    }
}

/* IRQ context: forget everything the device still holds for the host. */
static void purge_to_host(ftdi_port_t *p)
{
    if (p->in_busy) {
        fifo_wait_vdma_idle(p->in_fifo);
    }
    fifo_reset(p->in_fifo);
    p->tx_gen++;
}

/* IRQ context: forget host data not yet processed. */
static void purge_from_host(ftdi_port_t *p)
{
    bool armed = p->rx_state[0] == RX_ARMED || p->rx_state[1] == RX_ARMED;
    if (!armed) {
        /* A packet may be sitting in the FIFO waiting for a buffer. */
        fifo_reset(p->out_fifo);
    }
    p->rx_gen++;
}

static void port_reset_hw_state(ftdi_port_t *p)
{
    p->bitmode = 0; /* like a chip reset: MPSSE off, so pins are released */
    p->in_busy = false;
    for (int i = 0; i < 2; i++) {
        p->rx_state[i] = RX_FREE;
    }
    p->rx_gen++;
    p->tx_gen++;
}

/* --- endpoint callbacks (IRQ context) ------------------------------------- */

static void out_done(ftdi_port_t *p, uint32_t nbytes)
{
    for (int i = 0; i < 2; i++) {
        if (p->rx_state[i] == RX_ARMED) {
            p->rx_len[i] = (uint16_t)nbytes;
            p->rx_tag[i] = p->rx_gen;
            p->rx_seq[i] = ++p->rx_seq_ctr;
            p->rx_state[i] = RX_FULL;
            return;
        }
    }
}

static void a_out_cb(uint8_t busid, uint8_t ep, uint32_t nbytes) { out_done(&g_port[PORT_A], nbytes); }
static void b_out_cb(uint8_t busid, uint8_t ep, uint32_t nbytes) { out_done(&g_port[PORT_B], nbytes); }
static void a_in_cb(uint8_t busid, uint8_t ep, uint32_t nbytes) { g_port[PORT_A].in_busy = false; }
static void b_in_cb(uint8_t busid, uint8_t ep, uint32_t nbytes) { g_port[PORT_B].in_busy = false; }

static struct usbd_endpoint a_in_ep = { .ep_addr = 0x81, .ep_cb = a_in_cb };
static struct usbd_endpoint a_out_ep = { .ep_addr = 0x02, .ep_cb = a_out_cb };
static struct usbd_endpoint b_in_ep = { .ep_addr = 0x83, .ep_cb = b_in_cb };
static struct usbd_endpoint b_out_ep = { .ep_addr = 0x04, .ep_cb = b_out_cb };

/* --- FTDI baud rate decoding (FT2232D encoding, plus the Sipeed quirk) ----- */

static uint32_t decode_baud(uint16_t wvalue, uint16_t windex)
{
    static const uint8_t frac16[8] = { 0, 8, 4, 2, 6, 10, 12, 14 };
    uint32_t enc = wvalue | ((uint32_t)(windex >> 8) << 16);
    uint32_t baud;

    if (enc == 0) {
        baud = 3000000;
    } else if (enc == 1) {
        baud = 2000000;
    } else {
        uint32_t div16 = ((enc & 0x3fff) << 4) | frac16[(enc >> 14) & 7];
        baud = 48000000 / div16;
    }
    /* Stock-firmware quirk kept for compatibility: a requested rate of
     * 10001..11999 baud selects (rate - 10000) * 10000, i.e. 10 kbaud..19.99
     * Mbaud in 10 kbaud steps, for host software limited to standard rates. */
    if (baud >= 10001 && baud <= 11999) {
        baud = (baud - 10000) * 10000;
    }
    return baud;
}

/* --- vendor requests (IRQ context) ----------------------------------------- */

static int vendor_handler(uint8_t busid, struct usb_setup_packet *setup, uint8_t **data, uint32_t *len)
{
    ftdi_port_t *p;

    if (setup->bRequest >= 0xA0 && setup->bRequest <= 0xAF) {
        return usb_common_vendor_request(busid, setup, data, len);
    }

    if (setup->bRequest == SIO_READ_EEPROM) {
        uint32_t word = (setup->wIndex & 0x3f) * 2; /* 93C46: 64 words, wraps */
        (*data)[0] = s_eeprom[word];
        (*data)[1] = s_eeprom[word + 1];
        *len = 2;
        return 0;
    }

    p = port_from_index(setup->wIndex);
    if (!p) {
        return -1;
    }

    switch (setup->bRequest) {
        case SIO_RESET:
            switch (setup->wValue) {
                case SIO_RESET_SIO:
                    purge_to_host(p);
                    purge_from_host(p);
                    break;
                case SIO_RESET_PURGE_RX:
                    purge_to_host(p);
                    break;
                case SIO_RESET_PURGE_TX:
                    purge_from_host(p);
                    break;
                default:
                    return -1;
            }
            *len = 0;
            return 0;

        case SIO_MODEM_CTRL:
        case SIO_SET_FLOW_CTRL:
        case SIO_SET_EVENT_CHAR:
        case SIO_SET_ERROR_CHAR:
            *len = 0;
            return 0;

        case SIO_SET_BAUDRATE:
            if (p == &g_port[PORT_B]) {
                g_uart_line.baud = decode_baud(setup->wValue, setup->wIndex);
                g_uart_line.change_seq++;
            }
            *len = 0;
            return 0;

        case SIO_SET_DATA:
            if (p == &g_port[PORT_B]) {
                g_uart_line.data_bits = setup->wValue & 0xff;
                g_uart_line.parity = (setup->wValue >> 8) & 0x7;
                g_uart_line.stop_bits = (setup->wValue >> 11) & 0x3;
                g_uart_line.change_seq++;
            }
            *len = 0;
            return 0;

        case SIO_POLL_MODEM:
            (*data)[0] = FTDI_STATUS0;
            (*data)[1] = FTDI_STATUS1;
            *len = 2;
            return 0;

        case SIO_SET_LATENCY:
            p->latency_ms = (setup->wValue & 0xff) ? (setup->wValue & 0xff) : 1;
            *len = 0;
            return 0;

        case SIO_GET_LATENCY:
            (*data)[0] = p->latency_ms;
            *len = 1;
            return 0;

        case SIO_SET_BITMODE:
            p->bitmask = setup->wValue & 0xff;
            p->bitmode = setup->wValue >> 8;
            if (p == &g_port[PORT_A]) {
                /* A mode change restarts the MPSSE engine. */
                purge_from_host(p);
            }
            *len = 0;
            return 0;

        case SIO_READ_PINS: {
            extern uint8_t mpsse_read_pins(void);
            (*data)[0] = (p == &g_port[PORT_A]) ? mpsse_read_pins() : 0xff;
            *len = 1;
            return 0;
        }

        default:
            return -1;
    }
}

/* --- bus events (IRQ context) --------------------------------------------- */

static void event_handler(uint8_t busid, uint8_t event)
{
    switch (event) {
        case USBD_EVENT_RESET:
            s_configured = false;
            port_reset_hw_state(&g_port[PORT_A]);
            port_reset_hw_state(&g_port[PORT_B]);
            break;
        case USBD_EVENT_CONFIGURED:
            s_speed = usbd_get_port_speed(busid);
            port_reset_hw_state(&g_port[PORT_A]);
            port_reset_hw_state(&g_port[PORT_B]);
            s_configured = true;
            break;
        case USBD_EVENT_DISCONNECTED:
            s_configured = false;
            break;
        default:
            break;
    }
}

static struct usbd_interface intf0 = { .vendor_handler = vendor_handler, .intf_num = 0 };
static struct usbd_interface intf1 = { .intf_num = 1 };

static void port_setup(ftdi_port_t *p, uint8_t in_ep, uint8_t out_ep, uint8_t (*rx)[HS_MPS],
                       uint8_t *txpkt, uint8_t *txring, uint32_t txring_size)
{
    memset(p, 0, sizeof(*p));
    p->in_ep = in_ep;
    p->out_ep = out_ep;
    p->in_fifo = (in_ep & 0x0f) - 1;
    p->out_fifo = (out_ep & 0x0f) - 1;
    p->rxbuf[0] = rx[0];
    p->rxbuf[1] = rx[1];
    p->txpkt = txpkt;
    ring_init(&p->tx, txring, txring_size);
    p->latency_ms = 16;
}

void usb_ftdi_init(void)
{
    port_setup(&g_port[PORT_A], 0x81, 0x02, a_rx, a_txpkt, a_txring, A_TX_RING);
    port_setup(&g_port[PORT_B], 0x83, 0x04, b_rx, b_txpkt, b_txring, B_TX_RING);
    serial_init();
    eeprom_build();
    usb_ftdi_start();
}

/* (Re)attach the FTDI personality, e.g. after leaving drive mode. */
void usb_ftdi_start(void)
{
    s_configured = false;
    port_reset_hw_state(&g_port[PORT_A]);
    port_reset_hw_state(&g_port[PORT_B]);
    usbd_desc_register(BUSID, &ftdi_descriptor);
    usbd_add_interface(BUSID, &intf0);
    usbd_add_interface(BUSID, &intf1);
    usbd_add_endpoint(BUSID, &a_in_ep);
    usbd_add_endpoint(BUSID, &a_out_ep);
    usbd_add_endpoint(BUSID, &b_in_ep);
    usbd_add_endpoint(BUSID, &b_out_ep);
    usbd_initialize(BUSID, USB_BASE, event_handler);
}

/* Detach from the bus (soft disconnect) so another personality can attach. */
void usb_ftdi_stop(void)
{
    usbd_deinitialize(BUSID);
    s_configured = false;
    port_reset_hw_state(&g_port[PORT_A]);
    port_reset_hw_state(&g_port[PORT_B]);
}

/* Vendor requests shared by all USB personalities. */
int usb_common_vendor_request(uint8_t busid, struct usb_setup_packet *setup, uint8_t **data, uint32_t *len)
{
    bool dir_in = (setup->bmRequestType & USB_REQUEST_DIR_MASK) == USB_REQUEST_DIR_IN;
    if (setup->bRequest >= 0xA0 && setup->bRequest <= 0xA4) {
        return clkapi_vendor_request(setup->bRequest, dir_in, data, len);
    }
    if (setup->bRequest >= 0xA5 && setup->bRequest <= 0xA7) {
        return ops_vendor_request(setup->bRequest, dir_in, data, len);
    }
    return -1;
}

/* --- main-loop side --------------------------------------------------------- */

/* Index of the oldest full OUT buffer, or -1. */
static int rx_oldest(ftdi_port_t *p)
{
    bool f0 = p->rx_state[0] == RX_FULL, f1 = p->rx_state[1] == RX_FULL;
    if (f0 && f1) {
        return (int32_t)(p->rx_seq[0] - p->rx_seq[1]) < 0 ? 0 : 1;
    }
    return f0 ? 0 : (f1 ? 1 : -1);
}

static void rx_drop_stale(ftdi_port_t *p)
{
    int i;
    while ((i = rx_oldest(p)) >= 0 && p->rx_tag[i] != p->rx_gen) {
        p->rx_state[i] = RX_FREE;
        p->rx_off = 0;
    }
}

static void rx_arm(ftdi_port_t *p)
{
    uintptr_t flags = bflb_irq_save();
    bool armed = p->rx_state[0] == RX_ARMED || p->rx_state[1] == RX_ARMED;
    int i = p->rx_state[0] == RX_FREE ? 0 : (p->rx_state[1] == RX_FREE ? 1 : -1);
    if (s_configured && !armed && i >= 0) {
        p->rx_state[i] = RX_ARMED;
        /* one packet per transfer: completes on every packet, at HS or FS */
        if (usbd_ep_start_read(BUSID, p->out_ep, p->rxbuf[i], usb_ftdi_mps()) != 0) {
            p->rx_state[i] = RX_FREE;
        }
    }
    bflb_irq_restore(flags);
}

static void tx_service(ftdi_port_t *p, uint64_t now_us)
{
    uint16_t mps = usb_ftdi_mps();
    uint32_t used, n;
    bool due;

    if (!s_configured || p->in_busy || !fifo_empty(p->in_fifo)) {
        return;
    }
    used = ring_used(&p->tx);
    due = used >= (uint32_t)(mps - 2) || (p->flush_req && used) ||
          (now_us - p->last_in_us) >= (uint64_t)p->latency_ms * 1000;
    if (!due) {
        return;
    }
    n = used < (uint32_t)(mps - 2) ? used : (uint32_t)(mps - 2);

    uintptr_t flags = bflb_irq_save();
    if (p->seen_tx_gen == p->tx_gen) {
        p->txpkt[0] = FTDI_STATUS0;
        p->txpkt[1] = FTDI_STATUS1;
        ring_read(&p->tx, p->txpkt + 2, n);
        p->in_busy = true;
        if (usbd_ep_start_write(BUSID, p->in_ep, p->txpkt, n + 2) != 0) {
            p->in_busy = false;
        }
        p->last_in_us = now_us;
        if (ring_used(&p->tx) == 0) {
            p->flush_req = false;
        }
    }
    bflb_irq_restore(flags);
}

bool port_poll(ftdi_port_t *p, uint64_t now_us)
{
    bool restarted = false;

    if (p->seen_tx_gen != p->tx_gen) {
        p->seen_tx_gen = p->tx_gen;
        ring_clear(&p->tx);
        p->flush_req = false;
    }
    if (p->seen_rx_gen != p->rx_gen) {
        p->seen_rx_gen = p->rx_gen;
        restarted = true;
        p->rx_off = 0;
    }
    rx_drop_stale(p);
    rx_arm(p);
    tx_service(p, now_us);
    return restarted;
}

uint32_t port_rx_avail(ftdi_port_t *p, const uint8_t **data)
{
    int i;
    while ((i = rx_oldest(p)) >= 0) {
        if (p->rx_tag[i] != p->rx_gen) {
            return 0; /* stale, dropped by the next port_poll() */
        }
        if (p->rx_off < p->rx_len[i]) {
            *data = p->rxbuf[i] + p->rx_off;
            return p->rx_len[i] - p->rx_off;
        }
        /* fully consumed (or zero-length packet): release and re-arm */
        p->rx_state[i] = RX_FREE;
        p->rx_off = 0;
        rx_arm(p);
    }
    return 0;
}

void port_rx_consume(ftdi_port_t *p, uint32_t n)
{
    p->rx_off += n;
}

void port_request_flush(ftdi_port_t *p)
{
    p->flush_req = true;
}
