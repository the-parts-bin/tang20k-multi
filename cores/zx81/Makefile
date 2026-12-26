# The ZX81 on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/zx81.fs (Gowin EDA)
#   make core        build/zx81.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with test programs (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any program: its picture and sound, sim/out/game.*
#   make roms        the ROMs, into cache/
HZ     := 26000000
OWN    := $(addprefix rtl/,zx81_video.sv zx81_keys.sv machine.sv)
ROMS   := cache/zx81_rom.hex
TESTS  := $(addprefix sim-,test.p test.p81 test.o)
PIC     = $(if $(filter test.p%,$*),python3 sim/files.py check sim/out/$*.ppm cache/zx81_rom.hex)
include ../../rtl/home/board/home.mk

MS     := 5000
# R, NEWLINE: RUN
sim-test.o: ARGS := 15 2500 28 2900

roms cache/zx81_rom.hex:
	scripts/fetch.sh
	python3 -I scripts/roms.py cache/zx8x.mif cache/zx81_rom.hex
