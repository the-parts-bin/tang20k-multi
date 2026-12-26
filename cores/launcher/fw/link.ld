/* The launcher's program: the boot ROM copies it from the flash to 7 MB into
 * the SDRAM (hw.h's fw_header_t); variables and the stack take the last 128 KB.
 * Below it: the screens, the covers (main.c). */
ENTRY(_start)
MEMORY
{
    IMAGE (rx)  : ORIGIN = 0x00F00000, LENGTH = 512K
    RAM   (rwx) : ORIGIN = 0x00FE0000, LENGTH = 128K
}
SECTIONS
{
    .text : { KEEP(*(.text.start)) *(.text*) } > IMAGE
    .rodata : { *(.rodata*) *(.srodata*) } > IMAGE
    .data : ALIGN(4) {
        _data_start = .;
        *(.data*) *(.sdata*)
        . = ALIGN(4);
        _data_end = .;
    } > RAM AT > IMAGE
    _data_load = LOADADDR(.data);
    .bss (NOLOAD) : ALIGN(4) {
        _bss_start = .;
        *(.sbss*) *(.bss*) *(COMMON)
        . = ALIGN(4);
        _bss_end = .;
    } > RAM
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
