// The two controllers from USB devices and from the computer's keyboard
// (tools/remote of the PC cores, through the serial port: remote_kbd.sv).
// Buttons, as the NES reads them: {right, left, down, up, start, select, B, A}.
//
// Keyboards are player 1's: arrows, X or K = A, Z or J = B, Enter = start,
// right shift, backspace or space = select; W A S D move as well. A gamepad on port 0
// is player 1's, one on port 1 player 2's, or player 1's if it is the only one.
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

    output logic  [7:0] pad1,
    output logic  [7:0] pad2,
    output logic  [1:0] lr,             // {R, L} of either, for cores with a use for them (Q E on a keyboard)
    output logic  [7:0] x1, x2         // how far their sticks lean, 80 in the middle (or no stick)
);
    function automatic logic [7:0] key(input logic [7:0] u);
        case (u)
        8'h1b, 8'h0e:        key = 8'h01;   // X K
        8'h1d, 8'h0d:        key = 8'h02;   // Z J
        8'h2a, 8'h2c:        key = 8'h04;   // backspace, space
        8'h28, 8'h58:        key = 8'h08;   // Enter
        8'h52, 8'h1a:        key = 8'h10;   // up W
        8'h51, 8'h16:        key = 8'h20;   // down S
        8'h50, 8'h04:        key = 8'h40;   // left A
        8'h4f, 8'h07:        key = 8'h80;   // right D
        default:             key = 8'h00;
        endcase
    endfunction
    function automatic logic [7:0] keys(input logic [47:0] r);
        keys = key(r[23:16]) | key(r[31:24]) | key(r[39:32]) | key(r[47:40]) | {5'd0, r[5], 2'd0};
    endfunction

    function automatic logic [1:0] qe(input logic [47:0] r);
        qe = 0;
        for (int i = 2; i < 6; i++)
            qe |= {r[8 * i +: 8] == 8'h08, r[8 * i +: 8] == 8'h14};
    endfunction

    // What the USB host (rtl/usb8) makes of any pad: as the usual low-speed ones, with X and Y in bytes 0 and 1, or, when byte 0
    // is 1, in 3 and 4; X A B Y in byte 5's bits 4-7, select and start in byte
    // 6's bits 4 and 5. A and X are A here, B and Y B
    function automatic logic [7:0] pad(input logic [55:0] r);
        logic [7:0] x, y;
        x = r[7:0] == 8'h01 ? r[31:24] : r[7:0];
        y = r[7:0] == 8'h01 ? r[39:32] : r[15:8];
        pad = {x > 8'hc0, x < 8'h40, y > 8'hc0, y < 8'h40, r[53], r[52], r[46] | r[47], r[45] | r[44]};
    endfunction

    logic [7:0] usb [0:1];
    logic [7:0] com;
    logic [7:0] usb_x [0:1];
    logic [1:0] usb_lr [0:1], com_lr;
    wire  [1:0] t0 = typ[1:0], t1 = typ[3:2];
    always_ff @(posedge clk) begin
        if (rpt_valid)
            case (rpt_port ? t1 : t0)
            2'd1: if (rpt[23:16] != 8'h01) begin usb[rpt_port] <= keys(rpt[47:0]); usb_lr[rpt_port] <= qe(rpt[47:0]); end   // (1: too many keys)
            2'd3: if (rpt[1:0] != 2'b10) begin usb[rpt_port] <= pad(rpt); usb_lr[rpt_port] <= rpt[49:48]; usb_x[rpt_port] <= rpt[7:0] == 8'h01 ? rpt[31:24] : rpt[7:0]; end     // (2: not the buttons)
            default: ;
            endcase
        if (t0 == 0) begin
            usb[0] <= 0;
            usb_lr[0] <= 0;
        end
        if (t1 == 0) begin
            usb[1] <= 0;
            usb_lr[1] <= 0;
        end
        if (t0 != 2'd3)
            usb_x[0] <= 8'h80;
        if (t1 != 2'd3)
            usb_x[1] <= 8'h80;
        x1 <= t0 == 2'd3 ? usb_x[0] : usb_x[1];
        x2 <= t0 == 2'd3 ? usb_x[1] : 8'h80;
        if (rin_valid) begin
            com <= keys(rin_rpt);
            com_lr <= qe(rin_rpt);
        end
        lr <= usb_lr[0] | usb_lr[1] | com_lr;
        pad1 <= socd(com | usb[0] | (t1 != 2'd3 || t0 != 2'd3 ? usb[1] : 8'd0));
        pad2 <= socd(t1 == 2'd3 && t0 == 2'd3 ? usb[1] : 8'd0);
        if (rst) begin
            usb_x[0] <= 8'h80;
            usb_x[1] <= 8'h80;
            usb[0] <= 0;
            usb[1] <= 0;
            com <= 0;
            usb_lr[0] <= 0;
            usb_lr[1] <= 0;
            com_lr <= 0;
        end
    end

    // Not both left and right, nor up and down: no controller could, and some
    // games go wrong
    function automatic logic [7:0] socd(input logic [7:0] b);
        socd = {b[7] & !b[6], b[6] & !b[7], b[5] & !b[4], b[4] & !b[5], b[3:0]};
    endfunction
endmodule

`default_nettype wire
