# A bootable FreeDOS disk image for the SD card (the card is the PC's hard
# disk: write the image to the card itself, not to a partition of it).
#
#   make [SIZE=32]   out/freedos.img: SIZE MiB (up to 2047, FAT16's limit),
#                    FreeDOS (the 8086 kernel, FreeCOM), XFER.COM (files
#                    from the computer while the PC runs: tools/xfer),
#                    LTEMM.EXE (the EMS driver, for 4 MB: ltemm.py; it
#                    needs a C compiler), UMB.SYS (the upper
#                    memory: umb.asm), CuteMouse, MEM, SBEMS.COM
#                    and EMSPAGES.COM (check the Sound Blaster and EMS,
#                    and every EMS page: tools/systest);
#                    config.sys (a boot menu) and autoexec.bat (BLASTER,
#                    the mouse) here
#   make GAMES=1     the same with a GAMES directory: shareware games from
#                    their original archives (tools/games/mkgames.py;
#                    Wolfenstein 3D's 286 check skipped), about 9 MB
#   make GAMES=1 EXTRA="/path/to/SimCityC=SIMCITY /path/CIVILIZATION=CIV"
#                    and games of your own, copied into GAMES under the
#                    names given (8.3 names only; see tools/games/mkgames.py)
#   make MSDOS=/path/to/msdos622
#                    MS-DOS 6.22 in place of FreeDOS, from your own copy
#                    (the MSDN CD's upgrade: msdos.py), with
#                    msdos-config.sys and msdos-autoexec.bat; the image is
#                    still out/freedos.img
#
# Files can be added afterwards with mtools, e.g.
#   mcopy -i out/freedos.img@@32256 GAME.EXE ::
# or, once the image is on the card, by any computer that reads FAT16.
ROOT  := ../..
CACHE ?= $(or $(PC_CACHE),$(abspath $(ROOT)/cache))
FD    := $(CACHE)/freedos
OUT   := out
SIZE  ?= 32
GAMES ?= 0
EXTRA ?=
MSDOS ?=
GAME_ZIPS := 1wolf14 4keen14 1duke20 1cosmo12 1bash21 jill12 scorch15
GAME_SRC  := $(foreach g,$(GAME_ZIPS),$(CACHE)/games/$(g).zip)

.PHONY: freedos clean
freedos: $(OUT)/freedos.img

$(FD)/ke2046_86f16.zip $(FD)/command086.zip:
	$(ROOT)/scripts/fetch.sh freedos/$(notdir $@)

$(CACHE)/fdkernel/boot/boot.asm:
	$(ROOT)/scripts/fetch.sh fdkernel

$(CACHE)/ltemm/LTEMM-r01.zip:
	$(ROOT)/scripts/fetch.sh ltemm/LTEMM-r01.zip

# (the assembler for it)
JWASM := $(CACHE)/jwasm/build/GccUnixR/jwasm
$(JWASM):
	$(ROOT)/scripts/fetch.sh jwasm
	$(MAKE) -C $(CACHE)/jwasm -f GccUnix.mak

$(OUT)/LTEMM.EXE: ltemm.py $(CACHE)/ltemm/LTEMM-r01.zip $(JWASM)
	mkdir -p $(OUT)
	python3 -I ltemm.py $(CACHE)/ltemm/LTEMM-r01.zip $(JWASM) $@

$(OUT)/mbr.bin: mbr.asm
	mkdir -p $(OUT)
	nasm -f bin -o $@ $<

$(OUT)/fat16.bin: $(CACHE)/fdkernel/boot/boot.asm
	mkdir -p $(OUT)
	cd $(CACHE)/fdkernel/boot && nasm -dISFAT16 -f bin -o $(abspath $@) boot.asm

$(OUT)/fd/KERNEL.SYS: $(FD)/ke2046_86f16.zip $(FD)/command086.zip
	mkdir -p $(OUT)/fd
	cd $(OUT)/fd && unzip -qjo $(FD)/ke2046_86f16.zip bin/kernel.sys && mv kernel.sys KERNEL.SYS
	cd $(OUT)/fd && unzip -qjo $(FD)/command086.zip BIN/COMMAND.COM

$(OUT)/fd/CONFIG.SYS: config.sys
	mkdir -p $(OUT)/fd
	sed 's/$$/\r/' $< > $@

$(OUT)/fd/AUTOEXEC.BAT: autoexec.bat
	mkdir -p $(OUT)/fd
	sed 's/$$/\r/' $< > $@

$(FD)/ctmouse.zip $(FD)/mem.zip:
	$(ROOT)/scripts/fetch.sh freedos/$(notdir $@)

$(OUT)/CTMOUSE.EXE: $(FD)/ctmouse.zip
	mkdir -p $(OUT)
	unzip -qjo $< BIN/CTMOUSE.EXE -d $(OUT)
	touch $@

$(OUT)/MEM.EXE: $(FD)/mem.zip
	mkdir -p $(OUT)
	unzip -qjo $< BIN/MEM.EXE -d $(OUT)
	touch $@

$(OUT)/UMB.SYS: umb.asm
	mkdir -p $(OUT)
	nasm -f bin -o $@ $<

$(OUT)/XFER.COM: ../xfer/xfer.asm
	mkdir -p $(OUT)
	nasm -f bin -o $@ $<

$(OUT)/SBEMS.COM: ../systest/sbems.asm
	mkdir -p $(OUT)
	nasm -f bin -o $@ $<

$(OUT)/EMSPAGES.COM: ../systest/emspages.asm
	mkdir -p $(OUT)
	nasm -f bin -o $@ $<

$(GAME_SRC):
	$(ROOT)/scripts/fetch.sh $(foreach g,$(GAME_ZIPS),games/$(g).zip)

# (rebuilt every time: EXTRA may have changed)
.PHONY: $(OUT)/games.done
$(OUT)/games.done: $(GAME_SRC) ../games/mkgames.py ../games/unshr.py ../games/unlzexe.py
	rm -rf $(OUT)/GAMES && mkdir -p $(OUT)/GAMES
	python3 -I ../games/mkgames.py $(CACHE)/games $(OUT)/GAMES $(foreach e,$(EXTRA),--extra $(e))
	touch $@

ifeq ($(GAMES),1)
GAMES_DEP := $(OUT)/games.done
GAMES_ARG := $(OUT)/GAMES
endif

# MS-DOS 6.22 in place of FreeDOS, from your own copy (msdos.py)
.PHONY: $(OUT)/msdos.done
$(OUT)/msdos.done: msdos.py
	rm -rf $(OUT)/msdos && mkdir -p $(OUT)/msdos
	python3 -I msdos.py $(MSDOS) $(OUT)/msdos
	sed 's/$$/\r/' msdos-config.sys > $(OUT)/msdos/CONFIG.SYS
	sed 's/$$/\r/' msdos-autoexec.bat > $(OUT)/msdos/AUTOEXEC.BAT
	touch $@

ifeq ($(MSDOS),)
DOS_DEP   := $(OUT)/fd/KERNEL.SYS $(OUT)/fd/CONFIG.SYS $(OUT)/fd/AUTOEXEC.BAT $(OUT)/fat16.bin
DOS_BOOT  := $(OUT)/fat16.bin
DOS_FILES := $(OUT)/fd/KERNEL.SYS $(OUT)/fd/COMMAND.COM $(OUT)/fd/CONFIG.SYS $(OUT)/fd/AUTOEXEC.BAT
else
DOS_DEP   := $(OUT)/msdos.done
DOS_BOOT  := $(OUT)/msdos/BOOT.BIN
DOS_FILES := $(OUT)/msdos/IO.SYS $(OUT)/msdos/MSDOS.SYS $(OUT)/msdos/COMMAND.COM \
	$(OUT)/msdos/CONFIG.SYS $(OUT)/msdos/AUTOEXEC.BAT $(OUT)/msdos/DOS
endif

# (rebuilt every time: GAMES may have changed)
.PHONY: $(OUT)/freedos.img
$(OUT)/freedos.img: mkdosimg.py $(OUT)/mbr.bin $(DOS_DEP) $(OUT)/XFER.COM $(OUT)/LTEMM.EXE \
		$(OUT)/SBEMS.COM $(OUT)/EMSPAGES.COM $(OUT)/UMB.SYS $(OUT)/CTMOUSE.EXE $(OUT)/MEM.EXE $(GAMES_DEP)
	python3 -I mkdosimg.py $@ --size $(SIZE) --mbr $(OUT)/mbr.bin --boot $(DOS_BOOT) \
		$(DOS_FILES) $(OUT)/XFER.COM $(OUT)/LTEMM.EXE $(OUT)/SBEMS.COM $(OUT)/EMSPAGES.COM $(OUT)/UMB.SYS \
		$(OUT)/CTMOUSE.EXE $(if $(MSDOS),,$(OUT)/MEM.EXE) $(GAMES_ARG)

clean:
	rm -rf $(OUT)
