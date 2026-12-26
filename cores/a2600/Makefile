# The Atari 2600 on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/a2600.fs (Gowin EDA)
#   make core        build/a2600.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with test cartridges (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any game: its picture and sound, sim/out/game.*
LOADER ?= openFPGALoader -b tangnano20k
C      := ../../rtl/console
P      := rtl/port
PORT   := $(P)/t65_pack.sv $(P)/common.sv $(filter-out %/t65_pack.sv %/common.sv,$(wildcard $(P)/*.sv))
SRCS   := $(PORT) ../../rtl/launch/launch_rom.sv ../../rtl/storage/sd_card.sv $(C)/sdram_ctl.sv $(C)/audio48.sv \
          $(addprefix ../nes/rtl/,rom_reader.sv remote_kbd.sv pads.sv) $(addprefix rtl/,cart_type.sv a2600_video.sv a2600_sys.sv)
MS     ?= 2000
OUT    ?= game
TESTS  := sim-ntsc sim-pal sim-bad sim-types
CLANG  := $(if $(shell which clang++),-MAKEFLAGS CXX=clang++)

.PHONY: bitstream core sim $(TESTS) play sram clean

bitstream impl/pnr/a2600.fs:
	./build.sh

core: build/a2600.t20
build/a2600.t20: impl/pnr/a2600.fs ../../tools/mkcore.py
	mkdir -p $(@D)
	../../tools/mkcore.py $< $@ --name a2600 --attn --images a2600 --need-image --clock 48000000

build/tb/tb: $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp ../pcxt/sim/models.h
	mkdir -p $(@D)
	verilator --cc --exe --build -j 8 -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint --top-module tb \
	  -Mdir $(@D) -DLAUNCH_ARGS $(C)/sim/tb.vlt $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp \
	  -CFLAGS "-std=c++20 -O3 -march=native -I$(abspath ../pcxt/sim) -DCLK_HZ=18e6 -DBAD_SIZE=400 -DSAVE_SECTORS=16 -DWHOLE_FILE" \
	  -MAKEFLAGS OPT_FAST=-O2 $(CLANG) -o tb > $(@D)/log 2>&1 \
	  || { grep -m 9 -E "(rror:|error:)" $(@D)/log | cut -c1-200; exit 1; }
build/types/tb: rtl/cart_type.sv sim/tb_types.sv
	mkdir -p $(@D)
	verilator --binary -j 4 -O3 -Wno-fatal -Wno-lint --top-module tb_types -Mdir $(@D) $^ -o tb > $(@D)/log 2>&1 \
	  || { grep -m 9 -E "(rror:|error:)" $(@D)/log | cut -c1-200; exit 1; }

sim: $(TESTS)
sim-types: build/types/tb
	$<
# (right, up, fire, start, select, Q; E for the paddles, then left and fire)
sim-ntsc: KEYS := 4f 200 52 320 1b 440 28 560 2a 680 14 800
sim-pal:  KEYS := 08 200 50 320:900 1b 1300
sim-ntsc sim-pal: sim-%: build/tb/tb
	mkdir -p sim/out
	python3 sim/cart.py make $* sim/out/$*.a26
	$< sim/out/$*.a26 1500 sim/out/$*.ppm $(KEYS) wav sim/out/$*.wav
	python3 sim/cart.py check $* sim/out/$*.ppm sim/out/$*.wav
sim-bad: build/tb/tb
	mkdir -p sim/out
	python3 sim/cart.py make ntsc sim/out/bad.a26
	$< sim/out/bad.a26 200 sim/out/bad.ppm bad

play: build/tb/tb
	mkdir -p sim/out
	$< "$(GAME)" $(MS) sim/out/$(OUT).ppm $(KEYS) wav sim/out/$(OUT).wav

sram:
	$(LOADER) impl/pnr/a2600.fs

clean:
	rm -rf build impl sim/out
