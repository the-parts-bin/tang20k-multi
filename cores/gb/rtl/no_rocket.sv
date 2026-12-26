// The mapper of the "Rocket Games" cartridges, which is off here as the other rare ones
// (mappers.v), but in a form that not every tool reads
`default_nettype none

module rocket (
    input  wire        enable, clk_sys, ce_cpu, savestate_load, has_ram, cart_a15, cart_wr,
    input  wire [15:0] savestate_data,
    input  wire  [1:0] ram_mask,
    input  wire  [4:0] rom_mask,
    input  wire [14:0] cart_addr,
    input  wire  [7:0] cart_mbc_type, cart_di, rom_di, cram_di,
    output wire [15:0] savestate_back_b,
    output wire  [7:0] rom_do_b, cram_do_b,
    output wire [16:0] cram_addr_b,
    output wire [22:0] mbc_addr_b,
    output wire        ram_enabled_b, has_battery_b
);
    assign {savestate_back_b, rom_do_b, cram_do_b, cram_addr_b, mbc_addr_b, ram_enabled_b, has_battery_b} = '0;
endmodule

`default_nettype wire
