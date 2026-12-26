// The machine's memories, instead of MiSTer's Altera ones: only port a, which the machine
// uses (b is for saved states). A read in a write's clock gives what is written.
`default_nettype none

module dpram #(
    parameter addr_width = 8, data_width = 8, mem_init_file = " ", shared_snapshot_port = 0
) (
    input  wire                   clock_a, clken_a, wren_a,
    input  wire  [addr_width-1:0] address_a,
    input  wire  [data_width-1:0] data_a,
    output wire  [data_width-1:0] q_a,
    input  wire                   clock_b, clken_b, wren_b,
    input  wire  [addr_width-1:0] address_b,
    input  wire  [data_width-1:0] data_b,
    output wire  [data_width-1:0] q_b
);
    // (what is written comes past the RAM: GowinSynthesis crashes on one that does it)
    logic [data_width-1:0] mem [0:2**addr_width-1];
    logic [data_width-1:0] q, d;
    logic                  w;
    always_ff @(posedge clock_a)
        if (clken_a) begin
            if (wren_a)
                mem[address_a] <= data_a;
            q <= mem[address_a];
            d <= data_a;
            w <= wren_a;
        end
    assign q_a = w ? d : q;
    assign q_b = '0;
endmodule

module dpram_blk #(
    parameter addr_width = 8, data_width = 8
) (
    input  wire                   clock_a, clken_a, wren_a,
    input  wire  [addr_width-1:0] address_a,
    input  wire  [data_width-1:0] data_a,
    output wire  [data_width-1:0] q_a,
    input  wire                   clock_b, clken_b, wren_b,
    input  wire  [addr_width-1:0] address_b,
    input  wire  [data_width-1:0] data_b,
    output wire  [data_width-1:0] q_b
);
    dpram #(addr_width, data_width) ram (.*);
endmodule

// The boot ROMs, 4 KB: SameBoy's (MIT) for the Game Boy Color at 000, the Game Boy
// at 900, the Super Game Boy at A00
module boot_rom (
    input  wire         clk,
    input  wire  [11:0] addr,
    output logic  [7:0] q
);
    logic [7:0] rom [0:4095];
    initial $readmemh("cache/pocketgbc/rtl/gb_port/boot_rom.hex", rom);
    always_ff @(posedge clk) q <= rom[addr];
endmodule

`default_nettype wire
