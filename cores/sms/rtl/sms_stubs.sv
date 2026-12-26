// Parts of the machine that no cartridge here needs: Game Genie codes, the boot ROM
// and the arcade boards' decryption. (System E's second VDP and PSG
// are never switched on, and the synthesis drops them.)
`default_nettype none

module CODES #(parameter ADDR_WIDTH = 16, DATA_WIDTH = 8) (
    input wire clk, reset, enable, input wire [15:0] addr_in, input wire [7:0] data_in, input wire [128:0] code,
    output wire available, genie_ovr, output wire [7:0] genie_data
);
    assign {available, genie_ovr, genie_data} = '0;
endmodule

module sprom #(parameter widthad_a = 14, width_a = 8, init_file = "") (
    input wire clock, input wire [widthad_a-1:0] address, output wire [width_a-1:0] q
);
    assign q = '1;
endmodule

module MC8123_rom_decrypt (
    input wire clk, m1, input wire [15:0] a, output wire [7:0] d, input wire [7:0] prog_d,
    output wire [12:0] key_a, input wire [7:0] key_d
);
    assign d = prog_d;
    assign key_a = '0;
endmodule

module SEGASYS1_DECT2 (
    input wire clk, mrom_m1, input wire [14:0] mrom_ad, output wire [7:0] mrom_dt, input wire [7:0] rdt,
    input wire ROMCL, input wire [24:0] ROMAD, input wire [7:0] ROMDT, input wire ROMEN
);
    assign mrom_dt = rdt;
endmodule

`default_nettype wire
