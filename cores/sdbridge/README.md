# The SD card bridge

A few gates that connect the SD card to the BL616: its half-duplex SPI on one side, the card's on the
other ([sdbridge.v](sdbridge.v)). The BL616 loads this into the FPGA when it needs the card and the menu
isn't there, above all in drive mode, where the board is a USB drive.

    ./build.sh                  # Gowin IDE, see tools/gw_sh.sh; makes sdbridge.slot
    ../../tools/flash.sh slot   # into the BL616's flash (the board in BOOT mode)

With the firmware running, `tools/tang20k_ops.py upload cores/sdbridge/sdbridge.slot` writes it, too.

From our [tang20k-fw](https://github.com/the-parts-bin/tang20k-fw), Apache-2.0 ([LICENSE](LICENSE)).
