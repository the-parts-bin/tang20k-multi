// The launcher's registers (rtl/soc.sv has them in full) and its layout of
// the flash and the SDRAM.
#pragma once
#include <stdint.h>

#define CLOCK_HZ     48000000u
#define CLOCK_PER_MS (CLOCK_HZ / 1000u)

#define SDRAM_BASE   0x800000u
#define SDRAM_SIZE   0x800000u

#define IO(a)        (*(volatile uint32_t *)(a))
#define UART_DATA    IO(0x410000u)
#define UART_STATUS  IO(0x410004u)  // 0 busy, 1 a byte is there, 2 one was lost
#define UART_DIV     IO(0x410008u)
#define LINES        ((volatile uint32_t *)0x420000u)
#define VIDEO_ON     IO(0x430000u)
#define IRQ_PENDING  IO(0x430004u)
#define IRQ_ENABLE   IO(0x430008u)
#define IRQ_VBLANK   1u
#define IRQ_USB      8u
#define CLOCK_CNT    IO(0x44000Cu)
#define SPI_DATA     IO(0x450000u)
#define SPI_CTRL     IO(0x450004u)
#define SPI_DIV      IO(0x450008u)
#define SPI_STREAM   IO(0x45000Cu)
#define SPI_LAST     IO(0x45001Cu)
#define SPI_CS_FLASH 1u
#define SPI_CS_SD    2u
#define SPI_FLASH_OE 16u
#define SPI_BUSY     256u
#define USB_STATUS(p) IO(0x460000u + 16u * (p))
#define USB_RPT0(p)  IO(0x460004u + 16u * (p))
#define USB_RPT1(p)  IO(0x460008u + 16u * (p))
#define SDRAM_CFG    IO(0x480000u)
#define BLIT(r)      IO(0x490000u + 4u * (r))
#define BLIT_BUSY    (IO(0x490000u) >> 31)
#define BOARD        IO(0x4A0000u)

// The program in the flash: flash_map.toml's launcher 
#define FW_FLASH     0x140000u
#define FW_MAX       0x080000u
#define FW_MAGIC     0x464C3254u    // "T2LF"
typedef struct {
    uint32_t magic, size, load, entry, sum, reserved[3];
} fw_header_t;
