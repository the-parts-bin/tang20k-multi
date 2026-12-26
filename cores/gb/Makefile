# The Game Boy and Game Boy Color on the Tang Nano 20K. README.md says what is
# whose.
#
#   make fetch       Open Pocket GBC, pinned, into cache/
#   make bitstream   impl/pnr/gb.fs (Gowin EDA)
#   make core        build/gb.t20: the bitstream packed for the BL616 to load
#   make sim         the simulation (Verilator) with test cartridges (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any game: its picture and sound, sim/out/game.*
LOADER ?= openFPGALoader -b tangnano20k
N      := cache/pocketgbc/rtl
C      := ../../rtl/console
SRCS   := $(N)/gb_port/gb_stubs.v \
          $(addprefix $(N)/gb/,gb.v video.v cgb_palette.sv sprites.v sprites_extra.v sprites_extra_store.v timer.v hdma.v link.v cart.v) \
          $(wildcard $(N)/gb/mappers/*.v) \
          $(addprefix rtl/port/,bus_savestates.sv reg_savestates.sv t80_pack.sv t80_alu.sv t80_mcode.sv t80_reg.sv t80.sv gbse.sv gbc_snd.sv) \
          $(N)/sys/ce_gen.sv $(N)/sys/fb_writer.sv $(N)/video/gb_color.sv \
          ../../rtl/launch/launch_rom.sv ../../rtl/storage/sd_card.sv $(addprefix $(C)/,sdram_ctl.sv cart_save.sv audio48.sv) \
          $(addprefix ../nes/rtl/,rom_reader.sv remote_kbd.sv pads.sv) $(addprefix rtl/,gb_rams.sv no_rocket.sv gb_video.sv gb_sys.sv)
MS     ?= 2000
CLANG  := $(if $(shell which clang++),-MAKEFLAGS CXX=clang++)
OUT    ?= game

T      := ../../rtl/console/sim/test.sh
TESTS  := $(addprefix sim-gb-,run again nocard bad slow) $(addprefix sim-gbc-,run again)

.PHONY: fetch bitstream core sim $(TESTS) play sram clean

fetch:
	scripts/fetch.sh

bitstream impl/pnr/gb.fs:
	./build.sh

core: build/gb.t20
# (a save file for the types 03, 06, 0F, 10, 13, 1B, 1E and FF, that is, with a battery, and a few
# others; 128 KB of RAM and the clock's sector)
build/gb.t20: impl/pnr/gb.fs ../../tools/mkcore.py
	mkdir -p build
	../../tools/mkcore.py impl/pnr/gb.fs $@ --name gb --attn --images gb --need-image \
	  --save 131584 --save-if 0x147:0x12 --clock 48000000

build/sim/tb: $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp ../pcxt/sim/models.h
	mkdir -p $(@D)
	verilator --cc --exe --build -j 8 -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint --top-module tb \
	  -Mdir $(@D) -DLAUNCH_ARGS $(C)/sim/tb.vlt $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp \
	  -CFLAGS "-std=c++20 -O3 -march=native -I$(abspath ../pcxt/sim) -DCLK_HZ=33.75e6 -DBAD_SIZE=400 -DSAVE_SECTORS=257" -MAKEFLAGS OPT_FAST=-O2 $(CLANG) -o tb > $(@D)/log 2>&1 \
	  || { grep -m 9 -E "(rror:|error:)" $(@D)/log | cut -c1-200; exit 1; }

sim: $(TESTS)
$(filter sim-gb-%,$(TESTS)): sim-gb-%: build/sim/tb
	$(T) $< gb sim/out $*
$(filter sim-gbc-%,$(TESTS)): sim-gbc-%: build/sim/tb
	$(T) $< gbc sim/out $*

play: build/sim/tb
	mkdir -p sim/out
	$< "$(GAME)" $(MS) sim/out/$(OUT).ppm $(KEYS) wav sim/out/$(OUT).wav

sram:
	$(LOADER) impl/pnr/gb.fs

clean:
	rm -rf build impl sim/out
