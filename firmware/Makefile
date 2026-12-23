SDK_DEMO_PATH ?= $(abspath .)
BL_SDK_BASE ?= $(abspath ../third_party/bouffalo_sdk)
TOOLCHAIN_BIN ?= $(abspath ../third_party/toolchain/riscv64-unknown-elf/bin)

export BL_SDK_BASE
export PATH := $(TOOLCHAIN_BIN):$(PATH)

CHIP ?= bl616
BOARD ?= bl616dk

include $(BL_SDK_BASE)/project.build
