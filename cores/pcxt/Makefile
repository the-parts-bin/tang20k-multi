# The PC XT with VGA on the Tang Nano 20K. README.md has the whole story.
#
#   make fetch       third-party sources and ROMs, pinned, into cache/
#   make roms        build/roms.bin: the ROMs as the flash holds them
#   make bitstream   impl/pnr/pcxt.fs (Gowin EDA; about four minutes)
#   make core        build/pcxt.t20: the bitstream packed for the BL616 to load
#   make disk        tools/dosimg/out/freedos.img: a FreeDOS disk for the SD card
#   make sim         the simulation (Verilator): the BIOS's start, frames in sim/out/boot
#   make flash       write the bitstream and the ROMs to the board's flash
#   make sram        load the bitstream into the FPGA only (until power-off;
#                    the ROMs have to be in the flash already)
CACHE  ?= $(or $(PC_CACHE),cache)
VGABIOS := $(CACHE)/martypc/install/media/roms/VGA/BOCHS-VGABIOS.bin
XUB     := $(CACHE)/roms/ide_xt_r638.bin
BIOS    := $(CACHE)/bios/GLABIOS_0.4.2_8X.ROM
LOADER  ?= openFPGALoader -b tangnano20k
ROM_OFFSET = $(shell ../../tools/flashmap.py get pcxt_roms build/roms.bin)

.PHONY: core fetch roms bitstream disk sim flash flash-roms sram clean

fetch:
	scripts/fetch.sh

$(VGABIOS) $(XUB) $(BIOS):
	scripts/fetch.sh

roms: build/roms.bin
build/roms.bin: $(VGABIOS) $(XUB) $(BIOS) scripts/mkrom.py scripts/mkoptrom.py
	mkdir -p build
	python3 -I scripts/mkoptrom.py $(XUB) build/ide_xt.rom
	python3 -I scripts/mkrom.py $@ $(VGABIOS)@c0000 build/ide_xt.rom@c8000 $(BIOS)@fe000

bitstream:
	./build.sh

core: build/pcxt.t20
build/pcxt.t20: impl/pnr/pcxt.fs ../../tools/mkcore.py
	mkdir -p build
	../../tools/mkcore.py impl/pnr/pcxt.fs $@ --name pcxt --attn --images pc

disk:
	$(MAKE) -C tools/dosimg

sim: build/roms.bin
	$(MAKE) -C sim boot

flash: build/roms.bin
	$(LOADER) -f --verify impl/pnr/pcxt.fs
	$(LOADER) -f --verify -r --file-type bin -o $(ROM_OFFSET) build/roms.bin

flash-roms: build/roms.bin
	$(LOADER) -f --verify -r --file-type bin -o $(ROM_OFFSET) build/roms.bin

sram:
	$(LOADER) impl/pnr/pcxt.fs

clean:
	rm -rf build impl
	$(MAKE) -C sim clean
