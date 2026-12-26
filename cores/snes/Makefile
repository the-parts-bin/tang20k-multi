# The SNES on the Tang Nano 20K. README.md says what is whose.
#
#   make fetch       SNESTang, pinned, into cache/
#   make bitstream   impl/pnr/snes.fs (Gowin EDA)
#   make core        build/snes.t20: the bitstream packed for the BL616 to load
#   make sim         the simulation (Verilator) with SNESTang's test program
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any game: its last frame and sound, sim/out/game.*
#   make sram        load the bitstream into the FPGA only (without a game: a
#                    red screen; tools/tang20k_ops.py launch gives it one)
LOADER ?= openFPGALoader -b tangnano20k
N      := cache/snestang/src
BASE   := 5003
SRCS   := $(N)/65C816/common.sv $(N)/65C816/mcode.sv \
          $(addprefix $(N)/65C816/,ALU.v AddSubBCD.v AddrGen.v BCDAdder.v P65C816.v adder4.v bit_adder.v) \
          $(addprefix $(N)/spc700/,_spc700_package.v addrgen.v addsub.v alu.v bcdadj.v mcode.v muldiv.v spc700.v) \
          $(addprefix $(N)/chip/DSP/,DSP_LHRomMap.v DSPn.v OBC1.v) \
          $(addprefix $(N)/,CEGen.v cpu.v dsp.v ppu.v ppucgram.v ppuhoam.v ppuoam.v main.v smc_parser.v smp.v SNES.v \
          swram.v controller_adapter.sv sdram_nano.v) \
          ../../rtl/launch/launch_rom.sv ../../rtl/storage/sd_card.sv ../nes/rtl/remote_kbd.sv \
          $(addprefix rtl/,snes_loader.sv snes_video.sv snes_audio.sv pads.sv snes_sys.sv)
TB     := build/sim/tb
MS     ?= 2000
OUT    ?= game

.PHONY: fetch bitstream core sim sim-run sim-big sim-bad sim-chip play sram clean

fetch:
	scripts/fetch.sh

bitstream:
	./build.sh

core: build/snes.t20
build/snes.t20: impl/pnr/snes.fs ../../tools/mkcore.py
	mkdir -p build
	../../tools/mkcore.py impl/pnr/snes.fs $@ --name snes --attn --images snes --need-image --clock 48000000

$(TB): $(SRCS) sim/tb.vlt sim/tb.sv sim/tb.cpp ../pcxt/sim/models.h
	mkdir -p $(@D)
	scripts/dsproms.py $(N)/chip/DSP
	cp $(N)/chip/DSP/dsp1b*.hex build
	verilator --cc --exe --build -j 8 -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint --top-module tb \
	  -Mdir $(@D) -I$(N) -I$(N)/spc700 -I$(N)/65C816 -DLAUNCH_ARGS sim/tb.vlt $(SRCS) sim/tb.sv sim/tb.cpp \
	  -CFLAGS "-std=c++20 -O2 -I$(abspath ../pcxt/sim) -DIMG_BASE=$(BASE)u" -o tb > $(@D)/log 2>&1 \
	  || { grep -m 20 -E "rror" $(@D)/log; exit 1; }

# (one after the other, or side by side: make -j4)
sim: sim-run sim-big sim-bad sim-chip
build/hello.smc: $(TB) ../nes/sim/hex2nes.py
	python3 ../nes/sim/hex2nes.py $(N)/roms/hello.hex $@
# The same as a game of 4 MB: again and again, without the copier's header
build/hello4.sfc: build/hello.smc
	tail -c +513 $< > $@.1 && for i in 1 2 3 4 5; do cat $@.1 $@.1 > $@.2 && mv $@.2 $@.1; done && mv $@.1 $@
sim-run sim-big sim-bad sim-chip: sim-%: $(TB) build/hello.smc build/hello4.sfc
	mkdir -p sim/out
	cd build && ./sim/tb $(if $(filter big,$*),hello4.sfc 280,hello.smc $(if $(filter run,$*),420,40)) ../sim/out/$*.ppm \
	  $(patsubst run,,$(patsubst big,skip,$*)) wav ../sim/out/$*.wav 2> sim/$*.err

play: $(TB)
	mkdir -p sim/out
	cd build && ./sim/tb "$(abspath $(GAME))" $(MS) "../sim/out/$(OUT).ppm" skip $(KEYS) wav "../sim/out/$(OUT).wav" 2> sim/play.err

sram:
	$(LOADER) impl/pnr/snes.fs

clean:
	rm -rf build impl sim/out
