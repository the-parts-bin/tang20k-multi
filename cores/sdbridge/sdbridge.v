// SD card <-> BL616 pass-through for the Tang Nano 20K drive mode.
//
// The BL616 talks to the card in SD SPI mode over its half-duplex link to
// the FPGA (CS, SCLK, one bidirectional data line, DIR). DIR is driven by the
// BL616 (it is also the BL616 BOOT strap, so it must only ever be an input
// here):
//   DIR = 0: BL616 drives DAT        -> card CMD (MOSI)
//   DIR = 1: FPGA drives DAT = DAT0 (MISO); card CMD held high (0xFF filler)
// The card is clocked straight from SCLK and selected via DAT3 (SPI CS).
module sdbridge (
    input  wire spi_csn,
    input  wire spi_sclk,
    input  wire spi_dir,
    inout  wire spi_dat,

    output wire sd_clk,
    output wire sd_cmd,
    input  wire sd_d0,
    output wire sd_d3,

    output wire led0        // on (low) while the card is selected
);
    assign sd_clk  = spi_sclk;
    assign sd_d3   = spi_csn;
    assign sd_cmd  = spi_dir ? 1'b1 : spi_dat;
    assign spi_dat = spi_dir ? sd_d0 : 1'bz;
    assign led0    = spi_csn;
endmodule
