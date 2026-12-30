# What the home computers' Makefiles share. They set
#   HZ     the machine's clock (the MS5351's output 0)
#   OWN    their sources in Verilog; ROMS  what `make roms` makes, if anything
#   COREARGS  more for mkcore.py
#   TESTS  sim-FILE for each test, FILE in sim/out; each may set MS and ARGS
#   PIC    the command that checks a test's picture
#   SIMHZ  the bench's fast clock, if it isn't HZ; SIMFLAGS, SIMC  more for Verilator, for C++
SYS    := $(notdir $(CURDIR))
LOADER ?= openFPGALoader -b tangnano20k
C      := ../../rtl/console
B      := ../../rtl/home/board
SRCS   := ../../rtl/z80/t80_pack.sv $(filter-out %/t80_pack.sv,$(wildcard ../../rtl/z80/*.sv)) $(wildcard ../../rtl/home/*.sv) \
          ../../rtl/launch/launch_rom.sv ../../rtl/storage/sd_card.sv $(C)/sdram_ctl.sv $(C)/audio48.sv \
          $(addprefix ../nes/rtl/,rom_reader.sv remote_kbd.sv) $(OWN)
MS     ?= 2000
OUT    ?= game
CLANG  := $(if $(shell which clang++),-MAKEFLAGS CXX=clang++)

.PHONY: bitstream core sim $(TESTS) play roms sram clean

bitstream impl/pnr/$(SYS).fs: $(ROMS)
	$(B)/build.sh

core: build/$(SYS).t20
build/$(SYS).t20: impl/pnr/$(SYS).fs ../../tools/mkcore.py
	mkdir -p $(@D)
	../../tools/mkcore.py $< $@ --name $(SYS) --attn --images $(SYS) --clock 48000000 --clock0 $(HZ) $(COREARGS)

build/tb/tb: $(SRCS) $(ROMS) $(DEPS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp ../pcxt/sim/models.h
	mkdir -p $(@D)
	verilator --cc --exe --build -j 8 -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint -Wno-style $(SIMFLAGS) --top-module tb \
	  -Mdir $(@D) -DLAUNCH_ARGS $(C)/sim/tb.vlt $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp \
	  -CFLAGS "-std=c++20 -O3 -march=native -I$(abspath ../pcxt/sim) -DCLK_HZ=$(or $(SIMHZ),$(HZ)).0 -DBAD_SIZE=400 -DSAVE_SECTORS=16 -DWHOLE_FILE $(SIMC)" \
	  -MAKEFLAGS OPT_FAST=-O2 $(CLANG) -o tb > $(@D)/log 2>&1 \
	  || { grep -m 9 -E "(rror:|error:)" $(@D)/log | cut -c1-200; exit 1; }

sim: $(TESTS)
$(TESTS): sim-%: build/tb/tb sim/out/files
	$< sim/out/$* $(MS) sim/out/$*.ppm $(ARGS) wav sim/out/$*.wav
	$(PIC)
sim/out/files: sim/files.py $(SIMDEPS)
	mkdir -p sim/out
	python3 sim/files.py sim/out
	touch $@

play: build/tb/tb
	mkdir -p sim/out
	$< "$(GAME)" $(MS) sim/out/$(OUT).ppm $(KEYS) wav sim/out/$(OUT).wav

sram:
	$(LOADER) impl/pnr/$(SYS).fs

clean:
	rm -rf build impl sim/out
