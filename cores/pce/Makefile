# A PC Engine on the Tang Nano 20K. README.md says what is whose.
#
#   make bitstream   impl/pnr/pce.fs (Gowin EDA)
#   make core        build/pce.t20, for the BL616 to load
#   make cpu         the processor alone: a 6502's functional test, and each instruction
#                    against a model
#   make play GAME=FILE [MS=2000] [KEYS="28 1500"]
#                    the simulation (Verilator) with a game: its picture and sound, sim/out/game.*
# (each game gets a file of 2 KB for what it saves; a HuCard doesn't say whether it does)
HZ       := 21477270
COREARGS := --save 2048
OWN      := $(addprefix rtl/,huc6280.sv huc6270.sv huc6260.sv huc_psg.sv pce_mem.sv pce_video.sv machine.sv) ../nes/rtl/pads.sv ../../rtl/console/cart_save.sv
SIMHZ    := 42954540
SIMFLAGS := -Wno-BLKANDNBLK --no-timing -I../../rtl/launch
SIMC     := -DHALF_CLOCK -UWHOLE_FILE
include ../../rtl/home/board/home.mk

.PHONY: cpu
cpu: build/cpu/Vhuc6280 cache/6502_functional_test.bin
	$< cache/6502_functional_test.bin & \
	seq 0 15 | xargs -P 16 -I{} env PART={} $< && wait $$!
build/cpu/Vhuc6280: rtl/huc6280.sv sim/tb_cpu.cpp sim/cpu.vlt
	verilator --cc --exe --build -O3 -j 8 --x-assign fast -Wno-fatal -Wno-WIDTH -Mdir $(@D) --top huc6280 \
	  sim/cpu.vlt rtl/huc6280.sv sim/tb_cpu.cpp > $(@D).log 2>&1 || { tail -20 $(@D).log; exit 1; }
cache/6502_functional_test.bin:
	scripts/fetch.sh
