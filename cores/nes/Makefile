# The NES on the Tang Nano 20K. README.md says what is whose.
#
#   make fetch       NESTang, pinned, into cache/
#   make bitstream   impl/pnr/nes.fs (Gowin EDA; about a minute and a half)
#   make core        build/nes.t20: the bitstream packed for the BL616 to load
#   make sim         the simulation (Verilator): a game from the SD card,
#                    frames in sim/out
#   make sram        load the bitstream into the FPGA only (without a game: a
#                    red screen; tools/tang20k_ops.py launch gives it one)
LOADER ?= openFPGALoader -b tangnano20k
N      := cache/nestang/src
M      := $(N)/mappers
BASE   := 5003
# the test game is 28688 bytes, 57 sectors
SECT   := 57
SRCS   := rtl/config.sv $(N)/verilator/sdram_sim.v $(addprefix $(N)/,apu.v cart.sv compat.v dpram.v EEPROM_24C0x.sv \
          nes.v ppu.v game_loader.v t65/T65_Pack.v t65/T65_ALU.v t65/T65_MCode.v t65/T65.v) \
          $(addprefix $(M)/,generic.sv iir_filter.v JYCompany.sv misc.sv MMC1.sv MMC2.sv MMC3.sv MMC5.sv Namco.sv \
          Sachen.sv Sunsoft.sv) \
          ../../rtl/launch/launch_rom.sv ../../rtl/storage/sd_card.sv \
          $(addprefix rtl/,rom_reader.sv nes_save.sv nes_video.sv nes_audio.sv pads.sv remote_kbd.sv nes_sys.sv)

.PHONY: fetch bitstream core sim sram clean

fetch:
	scripts/fetch.sh

bitstream:
	./build.sh

core: build/nes.t20
build/nes.t20: impl/pnr/nes.fs ../../tools/mkcore.py
	mkdir -p build
	../../tools/mkcore.py impl/pnr/nes.fs $@ --name nes --attn --images nes --need-image \
	  --save 8192 --save-if 6:2 --clock 48000000

build/%/tb: $(SRCS) sim/tb.cpp ../pcxt/sim/models.h
	mkdir -p $(@D)
	verilator --cc --exe --build -j 8 -O3 -Wno-fatal -Wno-lint --top-module nes_sys -Mdir $(@D) \
	  "-DLAUNCH_BASE=32'd$(BASE)" "-DLAUNCH_SIZE=28'd$(patsubst sim%,%,$*)" $(SRCS) sim/tb.cpp \
	  -CFLAGS "-std=c++20 -O2 -I$(abspath ../pcxt/sim) -DIMG_BASE=$(BASE)u" -o tb > $(@D)/log 2>&1 \
	  || { grep -m 20 -E "rror" $(@D)/log; exit 1; }

# With a file for saves, a pass 5 ms after the last write (flush: never), 10 at the latest
SAVE := 9000
build/save/tb: QUIET := 108000
build/flush/tb: QUIET := 200000000
build/save/tb build/flush/tb: $(SRCS) sim/tb.cpp ../pcxt/sim/models.h
	mkdir -p $(@D)
	verilator --cc --exe --build -j 8 -O3 -Wno-fatal -Wno-lint --top-module nes_sys -Mdir $(@D) \
	  "-DLAUNCH_BASE=32'd$(BASE)" "-DLAUNCH_SIZE=28'd65" "-DLAUNCH_SAVE=32'd$(SAVE)" \
	  -GSAVE_QUIET=$(QUIET) -GSAVE_LATEST=$$(( $(QUIET) * 2 > 216000 ? 210000000 : 216000 )) $(SRCS) sim/tb.cpp \
	  -CFLAGS "-std=c++20 -O2 -I$(abspath ../pcxt/sim) -DIMG_BASE=$(BASE)u -DSAVE_BASE=$(SAVE)u" -o tb > $(@D)/log 2>&1 \
	  || { grep -m 20 -E "rror" $(@D)/log; exit 1; }
build/save.nes build/scratch.nes: sim/mksave.py
	mkdir -p build
	python3 $< $@ $(filter scratch,$(basename $(@F)))

build/nes15.nes: $(N)/roms/nes15.hex sim/hex2nes.py
	mkdir -p build
	python3 sim/hex2nes.py $< $@

# (one after the other within a target, the targets side by side: make -j)
sim: sim-run sim-bad sim-short sim-save sim-nocard sim-scratch sim-flush
sim-run: build/sim$(SECT)/tb build/nes15.nes
	mkdir -p sim/out
	$< build/nes15.nes 1500 sim/out/nes15.ppm 28 900
sim-bad: build/sim$(SECT)/tb build/nes15.nes
	mkdir -p sim/out
	$< build/nes15.nes 200 sim/out/bad.ppm bad
sim-short: build/sim30/tb build/nes15.nes
	mkdir -p sim/out
	$< build/nes15.nes 200 sim/out/short.ppm short
sim-save sim-nocard: sim-%: build/save/tb build/save.nes
	mkdir -p sim/out
	$< build/save.nes $(if $(filter nocard,$*),480,180) sim/out/$*.ppm $*
sim-scratch: build/save/tb build/scratch.nes
	mkdir -p sim/out
	$< build/scratch.nes 180 sim/out/scratch.ppm scratch
sim-flush: build/flush/tb build/save.nes
	mkdir -p sim/out
	$< build/save.nes 160 sim/out/flush.ppm flush

sram:
	$(LOADER) impl/pnr/nes.fs

clean:
	rm -rf build impl sim/out
