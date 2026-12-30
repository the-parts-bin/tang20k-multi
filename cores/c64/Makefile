# A Commodore 64 on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/c64.fs (Gowin EDA)
#   make core        build/c64.t20, for the BL616 to load
#   make sim         the simulation (Verilator) with test programs (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any file: its picture and sound, sim/out/game.*
#   make roms [KERNAL=FILE BASIC=FILE] [CHARS=FILE] [DOS=FILE]
#                    the ROMs, into cache/: the Open ROMs, or a real C64's; DOS is the
#                    16 KB of a 1541, instead of our own in dos/
HZ     := 31527936
T65    := $(addprefix ../a2600/rtl/port/,t65_pack.sv t65_alu.sv t65_mcode.sv t65.sv)
SID    := $(addprefix cache/c64nano/src/sid/,sid_dac.sv sid_filter.sv)
OWN    := $(T65) $(SID) $(wildcard rtl/port/*.sv rtl/port/*.v) $(addprefix rtl/,sid.sv c64_keys.sv cart.sv tape.sv drive.sv starter.sv machine.sv)
ROMS   := cache/kernal.hex $(SID)
TESTS  := $(addprefix sim-,text.prg text.crt high.prg tape.t64 tape.tap disk.d64 $(addsuffix .crt,plain16 ocean funplay system3 dinamic magic simons easy))
PIC     = python3 sim/files.py check sim/out/$*
include ../../rtl/home/board/home.mk

$(TESTS): ARGS := last
$(TESTS): MS := 900
sim-easy.crt: MS := 1800
$(filter-out %.crt,$(TESTS)): MS := 3600
sim-disk.d64: MS := 8000
sim-tape.tap: MS := 21000

# (fetched, not copied: their licence, see scripts/fetch.manifest)
$(SID) &: scripts/fetch.manifest $(wildcard scripts/patches/c64nano/*)
	scripts/fetch.sh c64nano
	touch $(SID)

roms cache/kernal.hex: dos/dos.hex | $(SID)
	scripts/fetch.sh
	python3 -I scripts/roms.py cache/open cache "$(KERNAL)" "$(BASIC)" "$(CHARS)" "$(DOS)"

# The drive with our DOS, by itself
T_DRIVE := $(T65) rtl/port/via6522.sv rtl/drive.sv sim/drive_tb.sv
build/drive/tb: $(T_DRIVE) $(ROMS)
	mkdir -p $(@D)
	verilator --binary --timing -j 4 -O3 --x-initial fast -Wno-fatal -Wno-lint -Wno-style --top-module drive_tb $(TRACE) \
	  -Mdir $(@D) $(T_DRIVE) -o tb > $(@D)/log 2>&1 || { grep -m 9 -E "(rror:|error:)" $(@D)/log; exit 1; }
sim: sim-drive
D := build/drive/tb +disk=sim/out/disk.d64 +out=sim/out/drive.
sim-drive: build/drive/tb sim/out/files
	$(D)load "+name=*" & $(D)pieces "+name=0:TE?T,P,R" +ch=2 +stop=100 & $(D)none +name=NOPE & \
	$(D)status +name=I +ch=15 & $(D)directory '+name=$$' & wait
	python3 sim/files.py drive sim/out
