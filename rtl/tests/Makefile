# Tests of the shared RTL (Verilator): make
MODELS := ../../cores/pcxt/sim
RTL    := ../storage/sd_card.sv ../launch/launch_rom.sv
BASE   := 5003
SIZE   := 3000

.PHONY: test clean
test: obj/raw/tb obj/image/tb
	obj/raw/tb
	obj/image/tb

obj/raw/tb: S := 0
obj/image/tb: S := $(SIZE)
obj/%/tb: $(RTL) tb_sd_card.cpp $(MODELS)/models.h
	mkdir -p $(@D)
	verilator --cc --exe --build -j 4 -O3 -Wno-fatal -Wno-WIDTH --top-module sd_card -Mdir $(@D) \
	  "-DLAUNCH_BASE=32'd$(BASE)" "-DLAUNCH_SIZE=28'd$(S)" $(RTL) tb_sd_card.cpp \
	  -CFLAGS "-std=c++20 -O2 -I$(abspath $(MODELS)) -DIMG_BASE=$(BASE)u -DIMG_SIZE=$(S)u" -o tb

clean:
	rm -rf obj
