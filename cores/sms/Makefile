# The Master System and the Game Gear on the Tang Nano 20K: two cores of one
# source. README.md says what is whose.
#
#   make fetch       SMSTang, pinned, into cache/
#   make bitstreams  impl/pnr/sms.fs and ../gg/impl/pnr/gg.fs (Gowin EDA)
#   make cores       build/sms.t20 and ../gg/build/gg.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with test cartridges (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"] [SYS=gg]
#                    the same with any game: its picture and sound, sim/out/game.*
LOADER ?= openFPGALoader -b tangnano20k
N      := cache/smstang/fpga
E      := $(N)/engine
C      := ../../rtl/console
SRCS   := $(addprefix $(E)/,system.v vdp.v vdp_main.v vdp_background.v vdp_sprites.v vdp_sprite_shifter.v vdp_cram.v \
          dpram.v io.v audiomix.v) $(filter-out %/t80pa.v,$(wildcard $(E)/t80/*.v)) $(wildcard $(E)/jt89/*.v) \
          $(N)/opll.v $(N)/rtl/sms_nano_raster.v \
          ../../rtl/launch/launch_rom.sv ../../rtl/storage/sd_card.sv $(addprefix $(C)/,sdram_ctl.sv cart_save.sv audio48.sv) \
          $(addprefix ../nes/rtl/,rom_reader.sv remote_kbd.sv pads.sv) $(addprefix rtl/,sms_stubs.sv sms_video.sv sms_sys.sv)
SYS    ?= $(if $(filter %.gg,$(GAME)),gg,sms)
MS     ?= 2000
OUT    ?= game

T      := ../../rtl/console/sim/test.sh
TESTS  := $(foreach s,sms gg,$(addprefix sim-$(s)-,run again nocard bad slow)) sim-sms-flush
CLANG  := $(if $(shell which clang++),-MAKEFLAGS CXX=clang++)

.PHONY: fetch bitstreams cores sim $(TESTS) play sram clean

fetch:
	scripts/fetch.sh

bitstreams:
	./build.sh
	./build.sh gg
impl/pnr/sms.fs:
	./build.sh
../gg/impl/pnr/gg.fs:
	./build.sh gg

cores: build/sms.t20 ../gg/build/gg.t20
# (a file doesn't say whether its cartridge had a battery: each game gets a save file)
build/sms.t20 ../gg/build/gg.t20: ../../tools/mkcore.py
build/sms.t20: impl/pnr/sms.fs
../gg/build/gg.t20: ../gg/impl/pnr/gg.fs
build/sms.t20 ../gg/build/gg.t20:
	mkdir -p $(@D)
	../../tools/mkcore.py $(filter %.fs,$^) $@ --name $(basename $(@F)) --attn --images $(basename $(@F)) --need-image \
	  --save 32768 --clock 48000000

# (build/smsq: one that waits for a second before it writes a save)
build/%/tb: $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp ../pcxt/sim/models.h
	mkdir -p $(@D)
	verilator --cc --exe --build -j 8 -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint --top-module tb \
	  $(if $(filter gg,$*),-DGAME_GEAR) $(if $(filter smsq,$*),-GQUIET=21600000) -Mdir $(@D) -DLAUNCH_ARGS $(C)/sim/tb.vlt $(SRCS) sim/tb.sv $(C)/sim/sdram_chip.sv $(C)/sim/tb.cpp \
	  -CFLAGS "-std=c++20 -O3 -march=native -I$(abspath ../pcxt/sim) -DCLK_HZ=21.6e6 -DBAD_SIZE=400 -DSAVE_SECTORS=64" -MAKEFLAGS OPT_FAST=-O2 $(CLANG) -o tb > $(@D)/log 2>&1 \
	  || { grep -m 9 -E "(rror:|error:)" $(@D)/log | cut -c1-200; exit 1; }

sim: $(TESTS)
sim-sms-flush: build/smsq/tb
	$(T) $< sms sim/out flush
$(filter sim-sms-%,$(filter-out %-flush,$(TESTS))): sim-sms-%: build/sms/tb
	$(T) $< sms sim/out $*
$(filter sim-gg-%,$(TESTS)): sim-gg-%: build/gg/tb
	$(T) $< gg sim/out $*

play: build/$(SYS)/tb
	mkdir -p sim/out
	$< "$(GAME)" $(MS) sim/out/$(OUT).ppm $(KEYS) wav sim/out/$(OUT).wav

sram:
	$(LOADER) $(if $(filter gg,$(SYS)),../gg/impl/pnr/gg.fs,impl/pnr/sms.fs)

clean:
	rm -rf build impl sim/out ../gg/build ../gg/impl
