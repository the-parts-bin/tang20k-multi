cmake_minimum_required(VERSION 3.15)

find_package(bouffalo_sdk REQUIRED HINTS $ENV{BL_SDK_BASE})

sdk_add_include_directories(.)
sdk_add_include_directories(src)

target_sources(app PRIVATE
    src/usb_ftdi.c
    src/mpsse.c
    src/uart_bridge.c
    src/console.c
    src/clockgen.c
    src/gowin_jtag.c
    src/sd_spi.c
    src/ops.c
    src/drive.c
    src/core_image.c
    src/core_load.c
    src/exfat.c
    src/menu.c
    src/menu_ui.c
)

sdk_set_main_file(src/main.c)

project(tang20k_bl616)
