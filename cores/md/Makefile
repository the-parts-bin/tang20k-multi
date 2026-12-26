# The Mega Drive on the Tang Nano 20K. README.md says what is whose.
#
#   make fetch       Gen Thang, pinned, into cache/
#   make bitstream   impl/pnr/md.fs (Gowin EDA)
#   make core        build/md.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with test cartridges (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any game: its picture and sound, sim/out/game.*
LOADER ?= openFPGALoader -b tangnano20k
G      := cache/genthang/src
C      := ../../rtl/console
SRCS   := $(addprefix $(G)/common/,dpram.v dpram_block.v sdpram_block.v dpram32_block.v) \
          $(addprefix $(G)/fx68k/,fx68k.sv fx68kAlu.sv uaddrPla.sv) $(wildcard $(G)/t80/*.v $(G)/jt89/*.v $(G)/jt12/*.v) \
          $(G)/jt12/adpcm/jt10_adpcm_div.v $(G)/vdp/vdp.v $(G)/peripherals/gen_io.sv \
          ../../rtl/launch/launch_rom.sv ../../rtl/storage/sd_card.sv $(addprefix $(C)/,cart_save.sv audio48.sv) \
          $(addprefix ../nes/rtl/,rom_reader.sv remote_kbd.sv) ../snes/rtl/pads.sv \
          $(addprefix rtl/,md_header.sv md_sdram.sv md_machine.sv md_video.sv md_sys.sv)
MS     ?= 2000
OUT    ?= game

T      := CART=sim/cart.py ../../rtl/console/sim/test.sh
TESTS  := $(foreach s,md md256,$(addprefix sim-$(s)-,run)) $(addprefix sim-md-,again nocard bad slow flush)
CLANG  := $(if $(shell which clang++),-MAKEFLAGS CXX=clang++)

.PHONY: fetch bitstream core sim $(TESTS) play sram clean

fetch:
	scripts/fetch.sh

bitstream:
	./build.sh
impl/pnr/md.fs:
	./build.sh

# (R of "RA" at 1b0: the cartridge has a battery)
core: build/md.t20
build/md.t20: impl/pnr/md.fs ../../tools/mkcore.py
	mkdir -p $(@D)
	../../tools/mkcore.py $< $@ --name md --attn --images md --need-image --save 65536 --save-if 0x1b0:0x42 --clock 48000000

# (build/mdq: one that waits for a second before it writes a save)
build/%/tb: $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp ../pcxt/sim/models.h
	mkdir -p $(@D)
	ln -sf $(abspath $(G)/fx68k)/*.mem .
	verilator --cc --exe --build -j 8 -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-BLKANDNBLK --noassert --flatten \
	  --top-module tb $(if $(filter mdq,$*),-GQUIET=27000000) -Mdir $(@D) -DLAUNCH_ARGS -I$(G)/vdp -I$(G) $(C)/sim/tb.vlt $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp \
	  -CFLAGS "-std=c++20 -O3 -march=native -I$(abspath ../pcxt/sim) -DCLK_HZ=54e6 -DBAD_SIZE=400 -DSAVE_SECTORS=128 -DBIG_ENDIAN_16 -DHALF_CLOCK" -MAKEFLAGS OPT_FAST=-O2 $(CLANG) -o tb > $(@D)/log 2>&1 \
	  || { grep -m 9 -E "(rror:|error:)" $(@D)/log | cut -c1-200; exit 1; }

sim: $(TESTS)
sim-md-flush: build/mdq/tb
	$(T) $< md sim/out flush
$(filter-out %-flush,$(TESTS)): sim-%: build/md/tb
	$(T) $< $(subst -, sim/out ,$*)

play: build/md/tb
	mkdir -p sim/out
	$< "$(GAME)" $(MS) sim/out/$(OUT).ppm $(KEYS) wav sim/out/$(OUT).wav

sram:
	$(LOADER) impl/pnr/md.fs

clean:
	rm -rf build impl sim/out
