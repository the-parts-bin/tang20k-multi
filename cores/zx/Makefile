# The ZX Spectrum on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/zx.fs (Gowin EDA)
#   make core        build/zx.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with a test program in all formats (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any program: its picture and sound, sim/out/game.*
#   make roms        the Spectrum's ROMs, into cache/
#   make loader      loader/loader.hex from its source (sdcc's assembler)
HZ     := 28000000
OWN    := cache/rom48.sv $(addprefix rtl/,zx_video.sv zx_keys.sv machine.sv)
ROMS   := cache/rom48.sv
DEPS   := loader/loader.hex
SIMDEPS := sim/test.hex
TESTS  := $(addprefix sim-,test48.sna test128.sna test1.z80 test1p.z80 test2.z80 test3.z80 test.tap test.tzx)
PIC     = python3 sim/files.py check sim/out/$*.ppm
include ../../rtl/home/board/home.mk

$(filter %.sna %.z80,$(TESTS)): MS := 1900
$(filter %.tap %.tzx,$(TESTS)): MS := 3600
$(filter %.sna %.z80,$(TESTS)): ARGS = +banks=sim/out/banks$(if $(filter test128.sna test3.z80,$*),128,48).bin

.PHONY: loader
loader:
	loader/make.sh

roms cache/rom48.sv:
	scripts/fetch.sh
	python3 -I scripts/roms.py cache/boot.rom cache
