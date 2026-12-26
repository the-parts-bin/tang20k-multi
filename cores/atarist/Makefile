# An Atari STE on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/atarist.fs (Gowin EDA)
#   make core        build/atarist.t20, for the BL616 to load
#   make rom         writes the ROM into the board's SPI flash (once)
#   make sim         the simulation (Verilator) with test disks (make -j)
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the same with any disk: its picture and sound, sim/out/game.*
#   make roms [TOS=FILE]
#                    the ROM, cache/tos.img: EmuTOS, or a real TOS of 192 or 256 KB
HZ     := 32084988
M      := cache/misterynano/src
CHIPS  := $(addprefix $(M)/,$(addprefix atarist/,acia.v acsi.v dma.v io_fifo.v mfp.v mfp_hbit16.v mfp_srff16.v mfp_timer.v \
            stBlitter.sv atarist.v ste_joypad.v) misc/lmc1992.v fdc1772/fdc1772.v fdc1772/floppy.v \
          $(addprefix gstmcu/hdl/,clockgen.v gstmcu.v gstshifter.v hdegen.v hsyncgen.v latch.v mcucontrol.v modules.v \
            register.v shifter_video.v shifter_video_async.v sndcnt.v vdegen.v vidcnt.v vsyncgen.v) \
          $(addprefix jt49/,jt49.v jt49_bus.v jt49_cen.v jt49_div.v jt49_eg.v jt49_exp.v jt49_noise.v))
# fx68k as Verilator wants it: MiSTeryNano's own patch
FX     := $(addprefix build/fx/fx68k/,fx68k.sv fx68kAlu.sv uaddrPla.sv)
OWN    := $(CHIPS) $(FX) $(addprefix rtl/,st_mem.sv st_frame.sv st_rom.sv st_disk.sv st_ikbd.sv machine.sv)
ROMS   := cache/tos.img
TESTS  := sim-test.st sim-test60.st sim-hard.st
PIC     = python3 sim/files.py check sim/out/$*.ppm sim/out/$* sim/out/$*.after
SIMHZ  := 64169976
SIMFLAGS := -Wno-BLKANDNBLK --no-timing -Ibuild/fx/fx68k -I../../rtl/launch $(if $(TRACE),-DTRACE)
SIMDEPS := ../md/sim/cart.py
SIMC   := -DHALF_CLOCK -DNO_ROM
include ../../rtl/home/board/home.mk

# Space ends EmuTOS's wait
$(TESTS): MS := 5400
$(TESTS): ARGS = 2c 2600 last disk sim/out/$*.after

roms cache/tos.img:
	scripts/fetch.sh
	python3 -I scripts/roms.py cache/emutos.zip cache "$(TOS)"
	cp $(M)/fx68k/microrom.mem $(M)/fx68k/nanorom.mem .

$(FX) &: cache/tos.img
	mkdir -p build/fx/fx68k
	cp $(M)/fx68k/*.sv build/fx/fx68k
	cd build/fx && patch -s -p1 < ../../cache/misterynano/sim/fx68k_sim.patch

rom: cache/tos.img
	openFPGALoader -b tangnano20k -f --verify --file-type bin -o $$(python3 ../../tools/flashmap.py get atarist_rom) cache/tos.img

.PHONY: roms rom
