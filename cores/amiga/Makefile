# An Amiga 500 or 600 on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/amiga.fs (Gowin EDA)
#   make core        build/amiga.t20, for the BL616 to load
#   make rom         writes the Kickstart into the board's SPI flash (once)
#   make sim         the simulation (Verilator) with test disks (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any disk: its picture and sound, sim/out/game.*
#   make roms [KICK=FILE]
#                    the ROM, cache/kick.img: AROS, or a real Kickstart of 256 or 512 KB
HZ     := 28375160
M      := cache/nanomig/src
# fx68k as Verilator wants it: NanoMig's own patch
FX     := $(addprefix build/fx/fx68k/,fx68k.sv fx68kAlu.sv uaddrPla.sv)
OWN     = rtl/config.v $(FX) $(M)/nanomig.v $(filter-out %/cpu_cache_new.v %/cart.v %_ebr.v %/dpram.v,$(wildcard $(M)/minimig-aga/*.v)) \
          $(addprefix rtl/,ami_mem.sv ami_frame.sv ami_rom.sv ami_disk.sv ami_input.sv machine.sv)
ROMS   := cache/kick.img
TESTS  := sim-test.adf sim-set.adf sim-hard.hdf
PIC     = python3 sim/files.py check sim/out/$*.ppm sim/out/$* sim/out/$*.after
SIMHZ  := 56750320
SIMFLAGS := -Wno-BLKANDNBLK -Wno-MULTIDRIVEN --no-timing -DINFER_DPRAM -Ibuild/fx/fx68k -I../../rtl/launch $(if $(TRACE),-DTRACE)
SIMDEPS := ../md/sim/cart.py
SIMC   := -DHALF_CLOCK -DNO_ROM
include ../../rtl/home/board/home.mk

$(TESTS): MS := 7500
sim-set.adf: MS := 9500
sim-hard.hdf: MS := 9000
$(TESTS): ARGS = last disk sim/out/$*.after

roms cache/kick.img:
	scripts/fetch.sh
	python3 -I scripts/roms.py cache/aros.rom.cpp cache "$(KICK)"
	cp $(M)/fx68k/microrom.mem $(M)/fx68k/nanorom.mem .

$(FX) &: cache/kick.img
	mkdir -p build/fx/fx68k
	cp $(M)/fx68k/*.sv build/fx/fx68k
	cd build/fx && patch -s -p1 < ../../cache/nanomig/sim/fx68k_sim.patch

rom: cache/kick.img
	openFPGALoader -b tangnano20k -f --verify --file-type bin -o $$(python3 ../../tools/flashmap.py get amiga_rom) cache/kick.img

.PHONY: roms rom
