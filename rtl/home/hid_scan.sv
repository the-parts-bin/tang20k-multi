// The keys that are down, one after the other, from two USB keyboards or the
// computer's (the PC cores' tools/remote): every clock another place of the reports, as a
// USB usage (0: nothing there). The modifiers come as their usages e0 to e7 too.
// A machine's keyboard matrix is made from one round, from first to last.
//
// And a gamepad on each port: {start, select, R, L, Y, X, B, A, up, down, left, right},
// the buttons by their names on an Xbox pad; joy1 is the only one's, or port 0's.
`default_nettype none

module hid_scan (
    input  wire         clk,
    input  wire         rst,

    input  wire         rpt_valid,
    input  wire         rpt_port,
    input  wire  [55:0] rpt,            // byte 0 lowest
    input  wire   [3:0] typ,            // {port 1, port 0}: 1 keyboard, 3 gamepad
    input  wire         rin_valid,
    input  wire  [47:0] rin_rpt,

    output logic  [7:0] key,
    output logic        first,          // with key
    output logic        last,
    output wire  [11:0] joy1,
    output wire  [11:0] joy2
);
    // Modifiers (byte 0) and four keys (from byte 2 on) of each
    logic [39:0] down [0:2];
    logic [11:0] pad [0:1];
    wire   [1:0] t0 = typ[1:0], t1 = typ[3:2];

    // rtl/usb8's pads: X and Y in bytes 0 and 1; X A B Y in byte 5's bits 4-7;
    // L, R, select, start in byte 6's bits 0, 1, 4, 5
    function automatic logic [11:0] sticks(input logic [55:0] r);
        sticks = {r[53], r[52], r[49], r[48], r[47], r[44], r[46], r[45],
                  r[15:8] < 8'h40, r[15:8] > 8'hc0, r[7:0] < 8'h40, r[7:0] > 8'hc0};
    endfunction

    always_ff @(posedge clk) begin
        if (rpt_valid)
            case (rpt_port ? t1 : t0)
            2'd1: if (rpt[23:16] != 8'h01) down[rpt_port] <= {rpt[47:16], rpt[7:0]};  // (1: too many keys)
            2'd3: pad[rpt_port] <= sticks(rpt);
            default: ;
            endcase
        if (t0 != 2'd1)
            down[0] <= 0;
        if (t1 != 2'd1)
            down[1] <= 0;
        if (t0 != 2'd3)
            pad[0] <= 0;
        if (t1 != 2'd3)
            pad[1] <= 0;
        if (rin_valid)
            down[2] <= {rin_rpt[47:16], rin_rpt[7:0]};
        if (rst) begin
            down[0] <= 0;
            down[1] <= 0;
            down[2] <= 0;
            pad[0] <= 0;
            pad[1] <= 0;
        end
    end
    assign joy1 = t0 == 2'd3 ? pad[0] : pad[1];
    assign joy2 = t0 == 2'd3 ? pad[1] : 12'd0;

    logic  [1:0] who;
    logic  [3:0] n;                     // 0-7 a modifier, 8-11 a key
    wire  [39:0] r = down[who];
    always_ff @(posedge clk) begin
        n <= n == 4'd11 ? 4'd0 : n + 1'b1;
        if (n == 4'd11)
            who <= who == 2'd2 ? 2'd0 : who + 1'b1;
        key <= !n[3] ? (r[n[2:0]] ? {5'b11100, n[2:0]} : 8'd0) : r[8 + {n[1:0], 3'b000} +: 8];
        first <= who == 0 && n == 0;
        last <= who == 2'd2 && n == 4'd11;
        if (rst) begin
            who <= 0;
            n <= 0;
            first <= 0;
            last <= 0;
        end
    end
endmodule

`default_nettype wire
