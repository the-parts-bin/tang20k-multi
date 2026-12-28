# The Philips Videopac+ on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/videopac.fs (Gowin EDA)
#   make core        build/videopac.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with test cartridges (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="1e 1500:150 last"]
#                    the same with any cartridge: its picture and sound, sim/out/game.*
#   make roms BIOS=FILE   the BIOS (1024 bytes, not zipped), into cache/
HZ     := 35468952
U      := cache/odyssey2/rtl
OWN    := $(addprefix $(U)/,$(shell cat scripts/files.txt)) $(addprefix rtl/,vp_keys.sv machine.sv)
ROMS   := cache/bios.hex
TESTS  := $(addprefix sim-,test8k.bin rally.bin)
PIC     = python3 sim/files.py check sim/out/$*.ppm
SIMFLAGS := -Wfuture-PROCASSINIT -I$(U)/cart -I$(U)/savestate
include ../../rtl/home/board/home.mk

MS     := 700

$(filter-out %/o2_clocks.sv,$(filter $(U)/%,$(OWN))): $(U)/o2_clocks.sv
$(U)/o2_clocks.sv:
	scripts/fetch.sh

roms: $(U)/o2_clocks.sv
	@[ -n "$(BIOS)" ] || { echo "make roms BIOS=FILE"; exit 1; }
	python3 -I scripts/roms.py "$(BIOS)" cache/bios.hex
cache/bios.hex:
	@echo "The BIOS is missing: make roms BIOS=FILE"; exit 1
