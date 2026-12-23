# Simulation of the system (rtl/pc_sys.sv) with Verilator: tb.cpp has the
# models and the options.
#
#   make                 build $(OBJ)/Vpc_sys
#   make boot [MS=3000]  the BIOS's start with no card, frames in out/boot
#   make dos  [MS=...]   boots DISK (a disk image) from the SD card model
#   make cpu [SST_OPS="00 01 ..."] [SST_N=500]
#                        the CPU (rtl/cpu/cpu186.sv) alone on SingleStepTests'
#                        8088 suite (by default every opcode the 8088 and the
#                        186 share that is in $(CACHE)/singlestep/8088: get
#                        them with cpu/singlestep.py fetch 8088, or point
#                        PC_CACHE at a cache that has them)
#   make cpu186          the 186's own instructions (tools/cputest/t186.asm)
ROOT   := ..
SHARED := ../../../rtl
FLASH_ROMS := $(shell ../../../tools/flashmap.py get pcxt_roms)
CACHE  ?= $(or $(PC_CACHE),$(ROOT)/cache)
PCXT   := $(CACHE)/pcxt/rtl
KF     := $(PCXT)/KFPC-XT/HDL
VERILATOR ?= verilator
VOPT   ?= -MAKEFLAGS "OPT_FAST=-O2\ -march=native OPT_GLOBAL=-O2\ -march=native"
VFLAGS := --cc --exe --build -j 0 -O3 --x-assign fast --x-initial fast \
          -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
          -Wno-PINCONNECTEMPTY -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
          -Wno-PINMISSING -Wno-UNDRIVEN -Wno-TIMESCALEMOD -Wno-EOFNEWLINE -Wno-GENUNNAMED -Wno-UNUSEDGENVAR -Wno-VARHIDDEN -Wno-BLKSEQ -Wno-SYNCASYNCNET -Wno-IMPORTSTAR -Wno-UNOPTFLAT -Wno-INITIALDLY -Wno-ASCRANGE -Wno-LATCH -Wno-COMBDLY -Wno-WIDTH $(VOPT)

KFSRC  := $(foreach c,KF8259 KF8253 KF8255 KF8237,$(filter-out %_inst.sv,$(wildcard $(KF)/$(c)/HDL/*.sv)))
RTL    := $(ROOT)/rtl/cpu/cpu186.sv $(ROOT)/rtl/serial/serial_link.sv $(KFSRC) $(wildcard $(CACHE)/jtopl/hdl/*.v) \
          $(ROOT)/rtl/video/vga.sv $(ROOT)/rtl/mem/sdram.sv $(ROOT)/rtl/rom_loader.sv \
          $(SHARED)/storage/sd_card.sv $(SHARED)/launch/launch_rom.sv $(ROOT)/rtl/storage/ata_disk.sv $(ROOT)/rtl/storage/xtide.sv \
          $(SHARED)/pc/uart8250.sv $(SHARED)/pc/serial_mouse.sv \
          $(SHARED)/pc/pcm_sampler.sv $(SHARED)/pc/sb_dsp.sv $(ROOT)/rtl/chipset/xt_kbd.sv \
          $(SHARED)/pc/hid_input.sv \
          $(SHARED)/hdmi/hdmi_out.sv $(SHARED)/hdmi/tmds_channel.sv \
          $(SHARED)/hdmi/packet_picker.sv $(SHARED)/hdmi/packet_assembler.sv \
          $(SHARED)/hdmi/audio_sample_packet.sv $(SHARED)/hdmi/audio_clock_regeneration_packet.sv \
          $(SHARED)/hdmi/audio_info_frame.sv $(SHARED)/hdmi/auxiliary_video_information_info_frame.sv \
          $(ROOT)/rtl/debug_dump.sv $(ROOT)/rtl/pcxt.sv $(ROOT)/rtl/pc_sys.sv
INC    := $(foreach c,KF8259 KF8253 KF8255 KF8237,-I$(KF)/$(c)/HDL)
ROMS   := $(ROOT)/build/roms.bin
MS     ?= 3000
OBJ    ?= obj
DEFS   ?=
DISK   ?= $(ROOT)/build/freedos.img

all: $(OBJ)/Vpc_sys

$(OBJ)/Vpc_sys: $(RTL) tb.cpp models.h
	mkdir -p $(OBJ)
	$(VERILATOR) $(VFLAGS) $(DEFS) $(INC) -I$(SHARED)/launch --top-module pc_sys -Mdir $(OBJ) $(RTL) tb.cpp -CFLAGS -DFLASH_ROMS=$(FLASH_ROMS) -CFLAGS -I$(CURDIR) -o Vpc_sys

$(ROMS):
	$(MAKE) -C $(ROOT) roms

boot: $(OBJ)/Vpc_sys $(ROMS)
	mkdir -p out/boot
	cd $(OBJ) && ./Vpc_sys --rom $(abspath $(ROMS)) --ms $(MS) --frames $(abspath out/boot)

dos: $(OBJ)/Vpc_sys $(ROMS)
	mkdir -p out/dos
	cd $(OBJ) && ./Vpc_sys --rom $(abspath $(ROMS)) --sd $(abspath $(DISK)) --ms $(MS) --frames $(abspath out/dos) $(ARGS)

# The CPU alone
SST_N   ?= 500
# The 8088's aliases that the 186 uses for its own instructions
SST_186 := 60 61 62 68 69 6A 6B 6C 6D 6E 6F C0 C1 C8 C9
SST_ALL := $(patsubst %.json.gz,%,$(notdir $(wildcard $(CACHE)/singlestep/8088/*.json.gz)))
SST_OPS ?= $(filter-out $(SST_186),$(SST_ALL))

obj/cpu/Vcpu186: $(ROOT)/rtl/cpu/cpu186.sv cpu/tb_cpu.cpp
	mkdir -p obj/cpu
	$(VERILATOR) $(VFLAGS) -GSHIFT_MASK=0 --top-module cpu186 -Mdir obj/cpu $^ -o Vcpu186

out/sst/%.sst:
	@mkdir -p out/sst
	@python3 -I cpu/singlestep.py convert 8088 $* $@ -n $(SST_N)

# The 186's own instructions: tools/cputest/t186.asm on the CPU as the
# machine has it (shift counts masked)
obj/cpu186/Vcpu186: $(ROOT)/rtl/cpu/cpu186.sv cpu/tb_cpu.cpp
	mkdir -p obj/cpu186
	$(VERILATOR) $(VFLAGS) -GSHIFT_MASK=1 --top-module cpu186 -Mdir obj/cpu186 $^ -o Vcpu186

out/t186.bin: $(ROOT)/tools/cputest/t186.asm
	@mkdir -p out
	nasm -f bin -o $@ $<

cpu186: obj/cpu186/Vcpu186 out/t186.bin
	obj/cpu186/Vcpu186 -bin out/t186.bin

cpu: obj/cpu/Vcpu186 $(addprefix out/sst/,$(addsuffix .sst,$(SST_OPS)))
	obj/cpu/Vcpu186 $(addprefix out/sst/,$(addsuffix .sst,$(SST_OPS))) $(CPUFLAGS)

clean:
	rm -rf obj obj2 out

.PHONY: all boot dos cpu cpu186 sdwrite clean

# The SD card writer (tools/sdwrite) with the SD card and serial models:
# tools/sdwrite/sdwrite.py --no-load --port the pseudo-terminal talks to it
SDW_RTL := $(ROOT)/tools/sdwrite/sd_writer.sv $(ROOT)/rtl/serial/serial_link.sv $(SHARED)/storage/sd_card.sv $(SHARED)/launch/launch_rom.sv sdw_sim.sv
obj/sdw/Vsdw_sim: $(SDW_RTL) sdw_tb.cpp models.h
	$(VERILATOR) $(VFLAGS) --top-module sdw_sim -Mdir obj/sdw $(SDW_RTL) sdw_tb.cpp -CFLAGS -I$(CURDIR) -o Vsdw_sim
sdwrite: obj/sdw/Vsdw_sim
