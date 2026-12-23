/* Tang Nano 20K BL616 pin map (taken from the stock firmware's GPIO setup). */
#pragma once
#include <stdint.h>
#include "bflb_core.h"
#include "bl616.h"
#include "hardware/gpio_reg.h"

/* JTAG to the GW2AR-18 */
#define PIN_TCK 10
#define PIN_TDI 12
#define PIN_TDO 14
#define PIN_TMS 16

/* UART1 to the FPGA */
#define PIN_UART_TX 11
#define PIN_UART_RX 13

/* I2C0 to the MS5351 clock generator (address 0x60) */
#define PIN_I2C_0 21
#define PIN_I2C_1 22

/* Fast GPIO access (pins 0..31), GPIO in set/clear mode. */
#define GPIO_SET_REG (*(volatile uint32_t *)(GLB_BASE + GLB_GPIO_CFG138_OFFSET))
#define GPIO_CLR_REG (*(volatile uint32_t *)(GLB_BASE + GLB_GPIO_CFG140_OFFSET))
#define GPIO_IN_REG  (*(volatile uint32_t *)(GLB_BASE + GLB_GPIO_CFG128_OFFSET))

#define M_TCK (1u << PIN_TCK)
#define M_TDI (1u << PIN_TDI)
#define M_TDO (1u << PIN_TDO)
#define M_TMS (1u << PIN_TMS)
