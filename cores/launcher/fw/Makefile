# The launcher's program: ../build/launcher.img for the flash. preview: the menu
# on this PC (host/preview.c).
CROSS  ?= riscv64-unknown-elf-
CFLAGS := -march=rv32im_zba_zicsr_zifencei_zicbom -mabi=ilp32 -O2 -ffreestanding -ffunction-sections -fdata-sections \
          -fno-tree-loop-distribute-patterns -Wall -Wextra
XF     := ../../../firmware/src
COMMON := app.c lib.c menu.c gfx.c font_data.c $(XF)/exfat.c
SRCS   := crt0.S main.c sd.c link.c $(COMMON)
HDRS   := $(wildcard *.h) $(XF)/exfat.h $(XF)/error_text.h $(XF)/core_image.h
B      := ../build

all: $(B)/launcher.img

$(B)/launcher.elf: $(SRCS) $(HDRS) link.ld Makefile
	mkdir -p $(B)
	$(CROSS)gcc $(CFLAGS) -nostdlib -nostartfiles -T link.ld -Wl,--gc-sections $(SRCS) -lgcc -o $@

$(B)/launcher.img: $(B)/launcher.elf mkimage.py
	$(CROSS)objcopy -O binary $< $(B)/launcher.bin
	python3 mkimage.py $(B)/launcher.bin $@

preview: $(B)/preview
$(B)/preview: host/preview.c $(COMMON) $(HDRS) ../sim/blit_model.h Makefile
	mkdir -p $(B)
	gcc -O2 -g -Wall -Wextra -fsanitize=address,undefined -fno-sanitize-recover -o $@ host/preview.c $(COMMON)

.PHONY: all preview
