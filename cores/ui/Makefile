# The menu's core (rtl/top.sv); the menu itself is firmware/src/menu*.c.
#
#   make bitstream   impl/pnr/ui.fs (Gowin EDA)
#   make sim         the screen and the link, simulated (Verilator)
#   make flash       write it to the board's SPI flash, at 0
#   make font        rtl/font.hex, rtl/screen.hex again
LOADER ?= openFPGALoader -b tangnano20k

.PHONY: bitstream sim flash font clean

bitstream:
	./build.sh

sim:
	mkdir -p build
	verilator --cc --exe --build -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-fatal -O3 --Mdir build/sim \
	    --top-module tb_top sim/tb_top.sv rtl/term.sv rtl/link.sv sim/tb.cpp
	build/sim/Vtb_top

flash:
	$(LOADER) -f --verify -r impl/pnr/ui.fs

font:
	python3 scripts/mkfont.py

clean:
	rm -rf build impl
