# A Commodore VIC-20 on the Tang Nano 20K. README.md says what is whose.
#
#   make roms KERNAL=FILE BASIC=FILE CHARS=FILE [DOS=FILE]
#                    the ROMs, into cache/, needed first; DOS is the 16 KB of a 1541, instead of
#                    the C64 core's own
#   make bitstream   impl/pnr/vic20.fs (Gowin EDA)
#   make core        build/vic20.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with test programs (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any file: its picture and sound, sim/out/game.*
HZ     := 31035326
T65    := $(addprefix ../a2600/rtl/port/,t65_pack.sv t65_alu.sv t65_mcode.sv t65.sv)
OWN    := $(T65) $(addprefix ../c64/rtl/,port/via6522.sv tape.sv drive.sv) $(wildcard rtl/*.sv)
ROMS   := cache/kernal.hex
TESTS  := $(addprefix sim-,text.prg big.prg high.prg three.prg text.crt a000.prg both.prg raw.bin half.bin disk.d64 tape.tap)
PIC     = python3 sim/files.py check sim/out/$*
include ../../rtl/home/board/home.mk

$(TESTS): ARGS := last
$(TESTS): MS := 3000
sim-disk.d64: MS := 9000
sim-tape.tap: MS := 26000

cache/kernal.hex:
	@$(MAKE) --no-print-directory roms
roms:
	mkdir -p cache
	python3 -I scripts/roms.py cache "$(KERNAL)" "$(BASIC)" "$(CHARS)" "$(DOS)"
