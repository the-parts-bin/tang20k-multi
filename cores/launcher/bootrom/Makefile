# bootrom.hex, which rtl/soc.sv reads: 512 words of 64 bits. sim.hex: without the
# SDRAM's sweep, for the simulation.
CROSS  ?= riscv64-unknown-elf-
CFLAGS := -march=rv32im_zba_zicsr_zifencei_zicbom -mabi=ilp32 -Os -ffreestanding -fno-builtin \
          -nostdlib -nostartfiles -Wall -Wextra -T link.ld -Wl,--gc-sections

all: bootrom.hex ../build/bootrom_sim.hex

../build/bootrom_sim.hex: CFLAGS += -DSIM
bootrom.hex ../build/bootrom_sim.hex: start.S bootrom.c link.ld ../fw/hw.h
	mkdir -p ../build
	$(CROSS)gcc $(CFLAGS) start.S bootrom.c -lgcc -o ../build/$(basename $(@F)).elf
	$(CROSS)objcopy -O binary ../build/$(basename $(@F)).elf ../build/$(basename $(@F)).bin
	python3 -c "import struct,sys; d=open(sys.argv[1],'rb').read(); print(len(d),'of 4096 bytes',file=sys.stderr); assert len(d)<=4096; open(sys.argv[2],'w').write(''.join('%016x\n'%w for w in struct.unpack('<512Q',d.ljust(4096,b'\0'))))" ../build/$(basename $(@F)).bin $@

.PHONY: all
