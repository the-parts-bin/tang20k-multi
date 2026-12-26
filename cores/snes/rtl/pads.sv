// The two controllers from USB devices and from the computer's keyboard
// (tools/remote of the PC cores, through the serial port: remote_kbd.sv).
// Buttons, from the first that the SNES reads: B, Y, select, start, up, down,
// left, right, A, X, L, R (bit 11).
//
// Keyboards are player 1's: arrows or W A S D; J K L I (or Z X C V) = Y B A X, as
// they lie on the controller; Q E (or U O) = L R; Enter = start; right shift,
// backspace or space = select. A gamepad on port 0 is player 1's, one on port 1
// player 2's, or player 1's if it is the only one.
`default_nettype none

module pads (
    input  wire         clk,
    input  wire         rst,

    input  wire         rpt_valid,
    input  wire         rpt_port,
    input  wire  [55:0] rpt,            // byte 0 lowest
    input  wire   [3:0] typ,            // {port 1, port 0}: 1 keyboard, 3 gamepad

    input  wire         rin_valid,      // the computer's keyboard
    input  wire  [47:0] rin_rpt,

    output logic [11:0] pad1,
    output logic [11:0] pad2
);
    function automatic logic [11:0] key(input logic [7:0] u);
        case (u)
        8'h1b, 8'h0e:        key = 12'h001; // X K: B
        8'h1d, 8'h0d:        key = 12'h002; // Z J: Y
        8'h2a, 8'h2c:        key = 12'h004; // backspace, space
        8'h28, 8'h58:        key = 12'h008; // Enter
        8'h52, 8'h1a:        key = 12'h010; // up W
        8'h51, 8'h16:        key = 12'h020; // down S
        8'h50, 8'h04:        key = 12'h040; // left A
        8'h4f, 8'h07:        key = 12'h080; // right D
        8'h06, 8'h0f:        key = 12'h100; // C L: A
        8'h19, 8'h0c:        key = 12'h200; // V I: X
        8'h14, 8'h18:        key = 12'h400; // Q U: L
        8'h08, 8'h12:        key = 12'h800; // E O: R
        default:             key = 12'h000;
        endcase
    endfunction
    function automatic logic [11:0] keys(input logic [47:0] r);
        keys = key(r[23:16]) | key(r[31:24]) | key(r[39:32]) | key(r[47:40]) | {9'd0, r[5], 2'd0};
    endfunction

    // What the USB host (rtl/usb8) makes of any pad: X and Y in bytes 0 and 1;
    // X A B Y in byte 5's bits 4-7; L, R, select, start in byte 6's bits 0, 1, 4, 5
    function automatic logic [11:0] pad(input logic [55:0] r);
        pad = {r[49], r[48], r[44], r[45], r[7:0] > 8'hc0, r[7:0] < 8'h40, r[15:8] > 8'hc0, r[15:8] < 8'h40,
               r[53], r[52], r[47], r[46]};
    endfunction

    logic [11:0] usb [0:1];
    logic [11:0] com;
    wire  [1:0] t0 = typ[1:0], t1 = typ[3:2];
    always_ff @(posedge clk) begin
        if (rpt_valid)
            case (rpt_port ? t1 : t0)
            2'd1: if (rpt[23:16] != 8'h01) usb[rpt_port] <= keys(rpt[47:0]);    // (1: too many keys)
            2'd3: usb[rpt_port] <= pad(rpt);
            default: ;
            endcase
        if (t0 == 0)
            usb[0] <= 0;
        if (t1 == 0)
            usb[1] <= 0;
        if (rin_valid)
            com <= keys(rin_rpt);
        pad1 <= socd(com | usb[0] | (t1 != 2'd3 || t0 != 2'd3 ? usb[1] : 12'd0));
        pad2 <= socd(t1 == 2'd3 && t0 == 2'd3 ? usb[1] : 12'd0);
        if (rst) begin
            usb[0] <= 0;
            usb[1] <= 0;
            com <= 0;
        end
    end

    // Not both left and right, nor up and down: no controller could, and some
    // games go wrong
    function automatic logic [11:0] socd(input logic [11:0] b);
        socd = {b[11:8], b[7] & !b[6], b[6] & !b[7], b[5] & !b[4], b[4] & !b[5], b[3:0]};
    endfunction
endmodule

`default_nettype wire
