// In usb_hid_host.v's place for tb_usb_ports.cpp: its outputs come from there
module usb_hid_host #(
    parameter MINIMAL = 0, BRAM_KB = 8, CPU_W = 1, COMPRESSED = 0, ENABLE_MIDI = 0, ENABLE_UART_DBG = 0, INIT_HEX = ""
) (
    input wire usbclk, usbrst_n, usb_dp_i, usb_dm_i,
    output wire usb_dp_o, usb_dm_o, usb_oe,
    output reg [3:0] dev_connected /* verilator public_flat_rw */,
    output reg [2:0] dev_type /* verilator public_flat_rw */,
    output wire [1:0] dev_idx, output wire root_attached, dev_fs, conerr,
    output reg kbd_report /* verilator public_flat_rw */,
    output reg [7:0] kbd_modifiers /* verilator public_flat_rw */, kbd_key1 /* verilator public_flat_rw */,
    output wire [7:0] kbd_key2, kbd_key3, kbd_key4, kbd_key5, kbd_key6,
    output wire mouse_report, output wire [7:0] mouse_btn,
    output wire signed [11:0] mouse_dx, mouse_dy, output wire signed [7:0] mouse_wheel,
    output reg pad_report /* verilator public_flat_rw */,
    output reg [3:0] pad_dpad /* verilator public_flat_rw */,
    output reg [11:0] pad_btns /* verilator public_flat_rw */,
    output reg signed [7:0] pad_lx /* verilator public_flat_rw */, pad_ly /* verilator public_flat_rw */,
    output wire signed [7:0] pad_rx, pad_ry, output wire [7:0] pad_lt, pad_rt, input wire [15:0] pad_rumble,
    output wire midi_valid, output wire [31:0] midi_pkt, output wire dbg_uart_tx
);
    assign usb_oe = 0;
    assign usb_dp_o = 0;
    assign usb_dm_o = 0;
    assign {kbd_key2, kbd_key3, kbd_key4} = 24'h020304;
endmodule
