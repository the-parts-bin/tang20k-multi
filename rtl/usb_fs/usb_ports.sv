// The board's two USB ports with a full-speed host on each (usb_hid_host.v),
// giving what the low-speed host in rtl/usb does: a type for each port, and the
// first bytes of a report. Pads are made to look like the usual low-speed
// ones, whatever they are:
//   byte 0, 1  X, Y: 00, 7F or FF, from the directions or the left stick
//   byte 5     bits 4-7: X, A, B, Y (buttons 1-4; an Xbox pad's X and Y change
//              places, so that Y is left of B, or of A, as on the others)
//   byte 6     bits 4, 5: select, start (else buttons 9, 10)
// A pad's state comes again every 11 ms, for those that only speak when
// something changes. Mice are not passed on.
//
// clk: at least 1 MHz or so; a report is there for 170 us.
`default_nettype none

module usb_ports #(
    parameter INIT_HEX = "../../rtl/usb_fs/usb_hid_host_fw.hex"
) (
    input  wire         clk48,          // exactly 48 MHz
    input  wire         rst,            // of any clock
    inout  wire         usb_dm,         // port 0
    inout  wire         usb_dp,
    inout  wire         usb2_dm,        // port 1
    inout  wire         usb2_dp,

    input  wire         clk,            // for the rest
    output logic  [3:0] typ,            // {port 1, port 0}: 0 none, 1 keyboard, 2 other, 3 gamepad
    output logic        rpt_valid,
    output logic        rpt_port,
    output logic [55:0] rpt             // byte 0 lowest
);
    logic [1:0] rst_s = 0;
    always_ff @(posedge clk48 or posedge rst)
        if (rst) rst_s <= 0;
        else     rst_s <= {rst_s[0], 1'b1};
    wire rst_n = rst_s[1];

    wire [1:0] dp_i = {usb2_dp, usb_dp}, dm_i = {usb2_dm, usb_dm};
    wire [1:0] dp_o, dm_o, oe;
    assign usb_dp  = oe[0] ? dp_o[0] : 1'bz;
    assign usb_dm  = oe[0] ? dm_o[0] : 1'bz;
    assign usb2_dp = oe[1] ? dp_o[1] : 1'bz;
    assign usb2_dm = oe[1] ? dm_o[1] : 1'bz;

    logic [12:0] slot = 0;              // the ports take turns, 170 us each
    logic  [5:0] again = 0;
    always_ff @(posedge clk48) begin
        slot <= slot + 1'b1;
        if (slot == 0) again <= again + 1'b1;
    end

    logic  [1:0] pend;
    logic  [1:0] ty [0:1];
    logic [55:0] r [0:1];
    logic        turn = 0, tog = 0, out_port;
    logic [55:0] out;
    wire         give = slot == 0 && pend[turn];

    for (genvar p = 0; p < 2; p++) begin : port
        wire  [3:0] conn, dpad;
        wire  [2:0] dt;
        wire        kr, pr;
        wire  [7:0] mod, k1, k2, k3, k4;
        wire [11:0] b;
        wire signed [7:0] lx, ly;
        usb_hid_host #(
            .MINIMAL(1'b0), .BRAM_KB(8), .CPU_W(1), .COMPRESSED(1'b0), .ENABLE_MIDI(1'b0),
            .ENABLE_UART_DBG(1'b0), .INIT_HEX(INIT_HEX)
        ) host (
            .usbclk(clk48), .usbrst_n(rst_n),
            .usb_dp_i(dp_i[p]), .usb_dm_i(dm_i[p]), .usb_dp_o(dp_o[p]), .usb_dm_o(dm_o[p]), .usb_oe(oe[p]),
            .dev_connected(conn), .dev_type(dt), .dev_idx(), .root_attached(), .dev_fs(), .conerr(),
            .kbd_report(kr), .kbd_modifiers(mod), .kbd_key1(k1), .kbd_key2(k2), .kbd_key3(k3), .kbd_key4(k4),
            .kbd_key5(), .kbd_key6(),
            .mouse_report(), .mouse_btn(), .mouse_dx(), .mouse_dy(), .mouse_wheel(),
            .pad_report(pr), .pad_dpad(dpad), .pad_btns(b), .pad_lx(lx), .pad_ly(ly), .pad_rx(), .pad_ry(),
            .pad_lt(), .pad_rt(), .pad_rumble(16'd0), .midi_valid(), .midi_pkt(), .dbg_uart_tx()
        );

        // An Xbox pad's stick is positive upwards, the others' downwards
        wire        xb = dt == 3'd4;
        wire        high = ly > 8'sd64, low = ly < -8'sd64;
        wire        up = dpad[3] | (xb ? high : low), down = dpad[2] | (xb ? low : high);
        wire        left = dpad[1] | lx < -8'sd64, right = dpad[0] | lx > 8'sd64;
        wire  [3:0] face = xb ? {b[3], b[2], b[1], b[4]} : b[3:0];      // Y B A X
        wire  [1:0] ss = xb ? {b[8], b[7]} : b[9:8];                    // start, select
        wire [55:0] pad = {2'd0, ss, 4'd0, face, 4'd0, 24'h7f7f7f,
                           up == down ? 8'h7f : up ? 8'h00 : 8'hff,
                           left == right ? 8'h7f : left ? 8'h00 : 8'hff};
        always_ff @(posedge clk48) begin
            if (give && turn == p)
                pend[p] <= 0;
            if (conn == 0)
                ty[p] <= 0;
            else if (ty[p] == 0)
                ty[p] <= dt == 3'd1 ? 2'd1 : dt == 3'd3 || dt == 3'd4 ? 2'd3 : 2'd2;
            if (conn != 0 && kr) begin
                ty[p] <= 2'd1;
                r[p] <= {8'd0, k4, k3, k2, k1, 8'd0, mod};
                pend[p] <= 1;
            end
            if (conn != 0 && pr) begin
                ty[p] <= 2'd3;
                if (r[p] != pad || ty[p] != 2'd3) begin
                    r[p] <= pad;
                    pend[p] <= 1;
                end
            end else if (ty[p] == 2'd3 && slot == 1 && again == 0)
                pend[p] <= 1;
            if (!rst_n) begin
                ty[p] <= 0;
                pend[p] <= 0;
                r[p] <= 56'h00_00_7f7f7f_7f7f;
            end
        end
    end

    always_ff @(posedge clk48)
        if (slot == 0) begin
            turn <= !turn;
            if (give) begin
                out <= r[turn];
                out_port <= turn;
                tog <= !tog;
            end
        end

    // To clk: a toggle, the bytes holding still
    logic [2:0] tog_s = 0;
    logic [3:0] typ_s;
    always_ff @(posedge clk) begin
        tog_s <= {tog_s[1:0], tog};
        typ_s <= {ty[1], ty[0]};
        typ <= typ_s;
        rpt_valid <= tog_s[2] != tog_s[1];
        if (tog_s[2] != tog_s[1]) begin
            rpt <= out;
            rpt_port <= out_port;
        end
    end
endmodule

`default_nettype wire
