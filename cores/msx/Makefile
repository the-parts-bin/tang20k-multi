# An MSX on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/msx.fs (Gowin EDA)
#   make core        build/msx.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with test cartridges (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any cartridge: its picture and sound, sim/out/game.*
#   make roms [BIOS=FILE]
#                    the BIOS, into cache/: C-BIOS, or the 32 KB of a real MSX1's ROM
HZ     := 21477272
OWN    := $(addprefix rtl/,vdp9918.sv scc.sv cart.sv msx_keys.sv machine.sv)
ROMS   := cache/bios.hex
VDP    := g1 g2 g2mask text multi sprites sprites16 spritesmag spritesend dark
CARTS  := plain16 plain32 plain48 plain64 scc konami ascii8 ascii16 eight
TESTS  := $(patsubst %,sim-%.rom,$(VDP) $(CARTS))
PIC     = python3 sim/files.py check sim/out/$*
include ../../rtl/home/board/home.mk

MS     := 3600
$(TESTS): ARGS := last

roms cache/bios.hex:
	scripts/fetch.sh
	python3 -I scripts/roms.py cache/cbios.zip cache $(BIOS)
