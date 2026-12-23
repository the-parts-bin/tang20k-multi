/* Port B: UART1 <-> USB bridge, plus the stock-compatible console.
 *
 * Received UART bytes are collected by the UART interrupt into a ring; the main
 * loop moves them to the USB IN ring. Host data is written to the UART TX FIFO
 * only as space allows (never blocking, never in the USB interrupt); the OUT
 * endpoint is NAKed while data is pending.
 *
 * Console: like the stock firmware, Ctrl-X then Ctrl-C (each sent as its own
 * 1-byte USB packet) switches port B to the console; "choose uart" returns to
 * passthrough.
 */
#include "bflb_uart.h"
#include "bflb_gpio.h"
#include "bflb_irq.h"
#include "hardware/uart_reg.h"
#include "board_pins.h"
#include "usb_ftdi.h"
#include "uart_bridge.h"
#include "console.h"
#include "menu.h"

#define RX_RING 8192

static struct bflb_device_s *uart1;
static uint8_t rx_mem[RX_RING];
static ring_t rx_ring;
static volatile uint8_t s_mode = BRIDGE_MODE_UART;
static volatile uint32_t s_overruns;
static bool s_esc;
static uint32_t s_line_seq;
static volatile uint32_t s_borrowed; /* the borrower's baud rate, or 0 */
static bool s_drop;

static void apply_line(void)
{
    struct bflb_uart_config_s cfg = { 0 };
    cfg.baudrate = g_uart_line.baud;
    cfg.data_bits = g_uart_line.data_bits == 7 ? UART_DATA_BITS_7
                    : g_uart_line.data_bits == 6 ? UART_DATA_BITS_6
                    : g_uart_line.data_bits == 5 ? UART_DATA_BITS_5
                                                  : UART_DATA_BITS_8;
    cfg.stop_bits = g_uart_line.stop_bits == 1 ? UART_STOP_BITS_1_5
                    : g_uart_line.stop_bits == 2 ? UART_STOP_BITS_2
                                                  : UART_STOP_BITS_1;
    cfg.parity = g_uart_line.parity <= 4 ? g_uart_line.parity : UART_PARITY_NONE;
    if (s_borrowed) {
        cfg.baudrate = s_borrowed;
        cfg.data_bits = UART_DATA_BITS_8;
        cfg.stop_bits = UART_STOP_BITS_1;
        cfg.parity = UART_PARITY_NONE;
    }
    cfg.direction = UART_DIRECTION_TXRX;
    cfg.flow_ctrl = UART_FLOWCTRL_NONE;
    cfg.bit_order = UART_LSB_FIRST;
    cfg.tx_fifo_threshold = 7;
    cfg.rx_fifo_threshold = 7;

    bflb_irq_disable(uart1->irq_num);
    bflb_uart_init(uart1, &cfg);
    bflb_uart_feature_control(uart1, UART_CMD_SET_RTO_VALUE, 0x40);
    bflb_uart_rxint_mask(uart1, false);
    bflb_irq_enable(uart1->irq_num);
}

static void uart_isr(int irq, void *arg)
{
    (void)irq;
    (void)arg;
    uint32_t base = uart1->reg_base;
    uint32_t st = bflb_uart_get_intstatus(uart1);

    while (getreg32(base + UART_FIFO_CONFIG_1_OFFSET) & UART_RX_FIFO_CNT_MASK) {
        uint8_t c = getreg8(base + UART_FIFO_RDATA_OFFSET);
        if (s_mode == BRIDGE_MODE_UART || s_borrowed) {
            if (ring_free(&rx_ring)) {
                ring_put(&rx_ring, c);
            } else {
                s_overruns++;
            }
        }
    }
    if (st & UART_INTSTS_RTO) {
        bflb_uart_int_clear(uart1, UART_INTCLR_RTO);
    }
}

void uart_bridge_init(void)
{
    struct bflb_device_s *gpio = bflb_device_get_by_name("gpio");
    ring_init(&rx_ring, rx_mem, RX_RING);
    bflb_gpio_uart_init(gpio, PIN_UART_TX, GPIO_UART_FUNC_UART1_TX);
    bflb_gpio_uart_init(gpio, PIN_UART_RX, GPIO_UART_FUNC_UART1_RX);
    uart1 = bflb_device_get_by_name("uart1");
    bflb_irq_attach(uart1->irq_num, uart_isr, NULL);
    s_line_seq = g_uart_line.change_seq;
    apply_line();
}

uint8_t uart_bridge_mode(void)
{
    return s_mode;
}

void uart_bridge_set_mode(uint8_t mode)
{
    s_mode = mode;
    if (mode != BRIDGE_MODE_UART && !s_borrowed) {
        ring_clear(&rx_ring);
    }
}

static uint32_t uart_tx_space(void)
{
    return (getreg32(uart1->reg_base + UART_FIFO_CONFIG_1_OFFSET) & UART_TX_FIFO_CNT_MASK) >> UART_TX_FIFO_CNT_SHIFT;
}

static void set_borrowed(uint32_t baud)
{
    if (baud != s_borrowed) {
        s_borrowed = baud;
        s_line_seq = g_uart_line.change_seq;
        apply_line();
    }
    ring_clear(&rx_ring);
}

void uart_bridge_borrow(uint32_t baud, bool drop)
{
    s_drop = drop;
    set_borrowed(baud);
}

void uart_bridge_return(void)
{
    set_borrowed(0);
}

uint32_t uart_borrowed_read(uint8_t *d, uint32_t n)
{
    return ring_read(&rx_ring, d, n);
}

uint32_t uart_borrowed_write(const uint8_t *d, uint32_t n)
{
    uint32_t space = uart_tx_space();
    n = n < space ? n : space;
    for (uint32_t i = 0; i < n; i++) {
        putreg8(d[i], uart1->reg_base + UART_FIFO_WDATA_OFFSET);
    }
    return n;
}

void uart_bridge_service(bool restarted)
{
    ftdi_port_t *p = &g_port[PORT_B];
    const uint8_t *in;
    uint32_t n;

    if (!s_borrowed && s_line_seq != g_uart_line.change_seq) {
        s_line_seq = g_uart_line.change_seq;
        apply_line();
    }
    if (restarted) {
        s_esc = false;
    }

    /* UART -> host */
    if (s_mode == BRIDGE_MODE_UART && !s_borrowed) {
        uint8_t tmp[64];
        while ((n = ring_free(&p->tx)) > 0 && ring_used(&rx_ring)) {
            if (n > sizeof(tmp)) {
                n = sizeof(tmp);
            }
            n = ring_read(&rx_ring, tmp, n);
            ring_write(&p->tx, tmp, n);
        }
    }

    /* host -> UART / console */
    while ((n = port_rx_avail(p, &in)) > 0) {
        if (s_mode == BRIDGE_MODE_CONSOLE) {
            uint32_t used = 0;
            while (used < n && console_can_accept()) {
                console_input(in[used++]);
            }
            port_rx_consume(p, used);
            if (used < n) {
                return;
            }
            continue;
        }

        if (s_mode == BRIDGE_MODE_UART && p->rx_off == 0 && n == 1) {
            /* stock escape sequence: 0x18 then 0x03, each a 1-byte packet */
            if (s_esc && in[0] == 0x03) {
                s_esc = false;
                port_rx_consume(p, 1);
                uart_bridge_set_mode(BRIDGE_MODE_CONSOLE);
                console_enter();
                continue;
            }
            s_esc = in[0] == 0x18;
        }

        if (s_mode != BRIDGE_MODE_UART) {
            port_rx_consume(p, n); /* "spi" mode: discarded like the stock firmware */
            continue;
        }

        if (s_borrowed) {
            if (!s_drop) {
                return;
            }
            menu_host(in, n);
            port_rx_consume(p, n);
            continue;
        }

        uint32_t space = uart_tx_space();
        if (space > n) {
            space = n;
        }
        for (uint32_t i = 0; i < space; i++) {
            putreg8(in[i], uart1->reg_base + UART_FIFO_WDATA_OFFSET);
        }
        port_rx_consume(p, space);
        if (space < n) {
            return; /* UART FIFO full: come back next loop */
        }
    }
}
