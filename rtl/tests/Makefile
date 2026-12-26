# Tests of the shared RTL (Verilator): make
MODELS := ../../cores/pcxt/sim
RTL    := ../storage/sd_card.sv ../launch/launch_rom.sv
BASE   := 5003
SIZE   := 3000

.PHONY: test clean
PAIRS := 0 1 2 3 4 5 6
test: obj/raw/tb obj/image/tb obj/usb/tb obj/usb8/tb obj/usb8_cpu/tb
	obj/raw/tb
	obj/image/tb
	obj/usb/tb
	obj/usb8_cpu/tb
	cd obj/usb8 && (for p in $(PAIRS); do ./tb $$p > $$p.out & done; wait) && cat *.out && [ $$(grep -c 'both ready.*pass' *.out | grep -c ':1') = $(words $(PAIRS)) ]

obj/raw/tb: S := 0
obj/image/tb: S := $(SIZE)
obj/%/tb: $(RTL) tb_sd_card.cpp $(MODELS)/models.h
	mkdir -p $(@D)
	verilator --cc --exe --build -j 4 -O3 -Wno-fatal -Wno-WIDTH --top-module sd_card -Mdir $(@D) \
	  "-DLAUNCH_BASE=32'd$(BASE)" "-DLAUNCH_SIZE=28'd$(S)" $(RTL) tb_sd_card.cpp \
	  -CFLAGS "-std=c++20 -O2 -I$(abspath $(MODELS)) -DIMG_BASE=$(BASE)u -DIMG_SIZE=$(S)u" -o tb

USB := tb_usb_ports.sv usb_host_stub.sv ../usb_fs/usb_ports.sv ../../cores/nes/rtl/pads.sv
obj/usb/tb: $(USB) tb_usb_ports.cpp
	mkdir -p $(@D)
	verilator --cc --exe --build -j 4 -O3 -Wno-fatal -Wno-lint --top-module tb_usb_ports -Mdir $(@D) \
	  $(USB) tb_usb_ports.cpp -CFLAGS "-std=c++20 -O2" -o tb

# The two-port USB host: its processor alone, and all of it with two simulated devices at a time
USB8 := ../usb8/usb8_host.sv ../usb8/usb8_cpu.sv ../usb8/usb8_sie.sv
obj/usb8/tb: $(USB8) ../usb8/usb8.hex tb_usb8.cpp
	mkdir -p $(@D)
	verilator --cc --exe --build -j 4 -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint --top-module usb8_core -Mdir $(@D) \
	  '-GROM_HEX="$(abspath ../usb8/usb8.hex)"' $(USB8) tb_usb8.cpp -CFLAGS "-std=c++20 -O2" -o tb
obj/usb8_cpu/tb: ../usb8/usb8_cpu.sv tb_usb8_cpu.sv tb_usb8_cpu.cpp
	mkdir -p $(@D)
	verilator --cc --exe --build -j 4 -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint --top-module tb_usb8_cpu -Mdir $(@D) \
	  tb_usb8_cpu.sv ../usb8/usb8_cpu.sv tb_usb8_cpu.cpp -CFLAGS "-std=c++20 -O2" -o tb

clean:
	rm -rf obj
