// What NESTang's SDRAM controller asks for: the GW2AR-18's embedded SDRAM,
// 2K rows x 256 columns x 4 banks x 32 bits, 8 MB
package configPackage;
    localparam SDRAM_DATA_WIDTH = 32;
    localparam SDRAM_ROW_WIDTH = 11;
    localparam SDRAM_COL_WIDTH = 8;
    localparam SDRAM_BANK_WIDTH = 2;
endpackage
