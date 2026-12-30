# The graphical menu's core; its program is fw/.
#
#   make fw          build/launcher.img (riscv64-unknown-elf-gcc)
#   make bitstream   impl/pnr/launcher.fs (Gowin EDA)
#   make flash       both into the board's SPI flash (openFPGALoader)
#   make preview     the menu with a made-up card, drawn on this PC: build/preview.ppm
#   make test        the 2D engine against its model, and the whole computer
#                    with a card, a pad and a stand-in for the BL616: its pictures
#                    have to be the preview's (Verilator, exfatprogs, udisksctl)
RTL := $(wildcard rtl/*.sv rtl/*.v)
V   := verilator --cc --exe --build -j 8 -O3 -Wno-fatal -Wno-lint

.PHONY: fw rom bitstream flash preview test clean
fw:
	$(MAKE) -C fw
rom:
	$(MAKE) -C bootrom
bitstream: rom
	./build.sh
flash:
	openFPGALoader -b tangnano20k -f --verify --file-type bin -o $$(python3 ../../tools/flashmap.py get launcher) build/launcher.img
	openFPGALoader -b tangnano20k -f --verify -r impl/pnr/launcher.fs
preview: build/card.img
	$(MAKE) -C fw preview
	build/preview build/preview.ppm "+++rr++" build/card.img

build/card.img: sim/mkdisk.py ../../tools/covers.py
	mkdir -p build
	python3 sim/mkdisk.py $@

# What the BL616 says was started last: the FNV-1a of this
LAST := $(shell python3 -c "import functools; print(functools.reduce(lambda h, c: (h ^ c) * 16777619 & 0xffffffff, b'cores/nes.t20\0images/nes/Castle_of_Glass.nes\0', 2166136261))")
test: build/blit/Vtb_blit build/soc/Vsoc fw preview
	for s in 1 2 3 4; do build/blit/Vtb_blit $$s 1000 > build/blit$$s.out & p="$$p $$!"; done; \
	  timeout 600 build/soc/Vsoc build/card.img build/soc $(LAST) || exit 1; for i in $$p; do wait $$i || exit 1; done; grep -h rectangles build/blit?.out
	sim/compare.sh $(LAST)
	python3 sim/damaged.py && echo "pass"

build/blit/Vtb_blit: sim/tb_blit.sv sim/tb_blit.cpp sim/sdram.h sim/blit_model.h rtl/blit.sv rtl/sdram_ctrl.v
	mkdir -p build
	$(V) --x-assign unique --x-initial unique --Mdir build/blit --top-module tb_blit \
	  sim/tb_blit.sv rtl/blit.sv rtl/sdram_ctrl.v sim/tb_blit.cpp -CFLAGS "-O2 -std=c++20" > build/blit.log
build/soc/Vsoc: $(RTL) sim/tb_soc.cpp sim/sdram.h ../pcxt/sim/models.h rom
	mkdir -p build
	$(V) --x-assign fast --x-initial fast --noassert '-GBOOTROM="build/bootrom_sim.hex"' --Mdir build/soc --top-module soc \
	  $(filter-out rtl/top.sv,$(RTL)) sim/tb_soc.cpp -CFLAGS "-O2 -std=c++20" > build/soc.log

clean:
	rm -rf build impl
