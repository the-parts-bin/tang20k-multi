// The PC's link to the computer at the board's USB serial port (the BL616
// bridge, pins 69/70): a UART with a large receive queue, for moving files
// onto the SD card while the PC runs (tools/xfer: XFER.COM on the PC, xfer.py
// on the computer), and for port E9h's debug bytes, which go out the same
// way.
//
// Ports (base 2E0h):
//   +0 R  the next received byte (FFh if none), taken by the read
//      W  a byte to send (dropped if the send queue is full)
//   +1 R  status: bit 0 a byte received, bit 1 room to send, bit 2 bytes
//         were lost (the receive queue was full; cleared by this read), bit
//         3 everything sent
//   +2 R  the received bytes waiting, bits 7-0 (the count is taken by this
//         read; +3 gives its bits 15-8)
//   +3 R  bits 15-8 of the count +2 took
//   +4 RW the rate: 0 115200 (after reset), 1 230400, 2 460800, 3 921600,
//         4 1500000, 5 2000000, 6 3000000 baud; 8N1
//
// Keyboard and mouse from the computer (tools/remote): F5h starts an
// escape in the received bytes. F5h F5h is one F5h for the queue; F5h 'K'
// and six bytes a USB boot keyboard report (modifiers, reserved, keys), F5h
// 'M' and three bytes a boot mouse report (buttons, X, Y), which go to
// rtl/pc/hid_input.sv as a USB device's would (rin_*); any other byte
// after F5h ends the escape, both dropped. So the computer's side doubles
// each F5h it sends for the PC (tools/xfer/xfer.py does).
//
// The receive queue holds 4096 bytes (a block RAM), the send queue 512.
// Bit times come from a phase accumulator, so any rate is exact on average
// (at 3 Mbaud, 8.4 clocks a bit: edges a clock early or late).
`default_nettype none

module serial_link #(
    parameter int CLK_HZ = 25_200_000
) (
    input  wire         clk,
    input  wire         rst,

    // The PC's I/O: rd a level for a read's cycle, wr a clock
    input  wire   [2:0] a,
    input  wire         rd,
    input  wire         wr,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata,

    // Port E9h's bytes, to the send queue too
    input  wire         e9_valid,
    input  wire   [7:0] e9_data,

    input  wire         rx,
    output logic        tx,

    // A report from the computer: a clock; keyboard (else mouse); bytes
    // 0-5, byte 0 lowest (a mouse's in 0-2)
    output logic        rin_valid,
    output logic        rin_kbd,
    output logic [47:0] rin_rpt,

    output logic  [2:0] rate            // (for the simulation's model)
);
    // The phase step a clock for each rate (constants: the division is
    // the compiler's)
    localparam logic [31:0] INC0 = 32'((longint'(115200) << 32) / CLK_HZ);
    localparam logic [31:0] INC1 = 32'((longint'(230400) << 32) / CLK_HZ);
    localparam logic [31:0] INC2 = 32'((longint'(460800) << 32) / CLK_HZ);
    localparam logic [31:0] INC3 = 32'((longint'(921600) << 32) / CLK_HZ);
    localparam logic [31:0] INC4 = 32'((longint'(1500000) << 32) / CLK_HZ);
    localparam logic [31:0] INC5 = 32'((longint'(2000000) << 32) / CLK_HZ);
    localparam logic [31:0] INC6 = 32'((longint'(3000000) << 32) / CLK_HZ);
    logic [31:0] step;
    always_ff @(posedge clk)
        case (rate)
        3'd0: step <= INC0;
        3'd1: step <= INC1;
        3'd2: step <= INC2;
        3'd3: step <= INC3;
        3'd4: step <= INC4;
        3'd5: step <= INC5;
        default: step <= INC6;
        endcase

    // ---------------------------------------------------------------------
    // Receiving

    logic  [2:0] rx_s;                  // synchroniser, then the last level
    logic [31:0] rx_ph;
    logic  [3:0] rx_n;                  // 0 idle; 1 the start bit's middle, 2-9 data, 10 stop
    logic  [7:0] rx_sh;
    logic        rx_put;
    logic  [7:0] rx_byte;

    always_ff @(posedge clk) begin
        logic [32:0] p;
        rx_s <= {rx_s[1:0], rx};
        rx_put <= 0;
        if (rx_n == 0) begin
            if (rx_s[2] && !rx_s[1]) begin
                // A start bit's edge: the middle of it half a bit on
                rx_ph <= 32'h8000_0000;
                rx_n <= 4'd1;
            end
        end else begin
            p = {1'b0, rx_ph} + {1'b0, step};
            rx_ph <= p[31:0];
            if (p[32]) begin
                if (rx_n == 4'd1) begin
                    if (rx_s[1])
                        rx_n <= 0;              // (a glitch, not a start bit)
                    else
                        rx_n <= 4'd2;
                end else if (rx_n == 4'd10) begin
                    if (rx_s[1]) begin          // (a framing error drops the byte)
                        rx_byte <= rx_sh;
                        rx_put <= 1;
                    end
                    rx_n <= 0;
                end else begin
                    rx_sh <= {rx_s[1], rx_sh[7:1]};
                    rx_n <= rx_n + 1'b1;
                end
            end
        end
        if (rst) begin
            rx_s <= 3'b111;
            rx_n <= 0;
        end
    end

    // The escapes: what is left goes to the queue (q_put, q_byte)
    localparam logic [7:0] ESC = 8'hf5;
    logic  [1:0] esc_st;                // 0 none, 1 after F5h, 2 a report's bytes
    logic  [2:0] esc_n;
    logic        q_put;
    logic  [7:0] q_byte;
    always_ff @(posedge clk) begin
        q_put <= 0;
        rin_valid <= 0;
        if (rx_put)
            case (esc_st)
            2'd0:
                if (rx_byte == ESC)
                    esc_st <= 2'd1;
                else begin
                    q_put <= 1;
                    q_byte <= rx_byte;
                end
            2'd1:
                if (rx_byte == ESC) begin
                    q_put <= 1;
                    q_byte <= ESC;
                    esc_st <= 2'd0;
                end else if (rx_byte == "K" || rx_byte == "M") begin
                    rin_kbd <= rx_byte == "K";
                    rin_rpt <= 0;
                    esc_n <= 0;
                    esc_st <= 2'd2;
                end else
                    esc_st <= 2'd0;
            default: begin
                rin_rpt[8 * esc_n +: 8] <= rx_byte;
                esc_n <= esc_n + 1'b1;
                if (esc_n == (rin_kbd ? 3'd5 : 3'd2)) begin
                    rin_valid <= 1;
                    esc_st <= 2'd0;
                end
            end
            endcase
        if (rst)
            esc_st <= 0;
    end

    // The receive queue
    (* ram_style = "block" *) logic [7:0] rq [0:4095];
    logic [12:0] rq_wp, rq_rp;
    logic  [7:0] rq_q;
    logic        lost;
    wire  [12:0] rq_n = rq_wp - rq_rp;
    always_ff @(posedge clk) begin
        if (q_put && rq_n != 13'd4096)
            rq[rq_wp[11:0]] <= q_byte;
        rq_q <= rq[rq_rp[11:0]];
    end

    // ---------------------------------------------------------------------
    // The PC's side

    logic        rd_d;
    logic [15:0] cnt_l;
    wire         rd_end = rd_d && !rd;
    logic  [2:0] rd_a;

    always_comb
        case (a)
        3'd0: rdata = rq_n != 0 ? rq_q : 8'hff;
        3'd1: rdata = {4'h0, tx_idle, lost, tq_n != 10'd512, rq_n != 0};
        3'd2: rdata = rq_n[7:0];
        3'd3: rdata = cnt_l[15:8];
        3'd4: rdata = {5'd0, rate};
        default: rdata = 8'hff;
        endcase

    always_ff @(posedge clk) begin
        rd_d <= rd;
        if (rd)
            rd_a <= a;
        if (q_put) begin
            if (rq_n != 13'd4096)
                rq_wp <= rq_wp + 1'b1;
            else
                lost <= 1;
        end
        // A read's effect, as it ends
        if (rd_end)
            case (rd_a)
            3'd0: if (rq_n != 0) rq_rp <= rq_rp + 1'b1;
            3'd1: lost <= 0;
            default: ;
            endcase
        if (rd && !rd_d && a == 3'd2)
            cnt_l <= {3'd0, rq_n};
        if (wr && a == 3'd4)
            rate <= wdata[2:0] > 3'd6 ? 3'd6 : wdata[2:0];
        if (rst) begin
            rq_wp <= 0;
            rq_rp <= 0;
            lost <= 0;
            rate <= 0;
            rd_d <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Sending: the queue (the PC's writes and port E9h's), the UART

    logic [7:0] tq [0:511];
    logic [9:0] tq_wp, tq_rp;
    wire  [9:0] tq_n = tq_wp - tq_rp;
    logic [7:0] tq_q;
    logic       tx_idle;
    logic [9:0] tx_sh;
    logic [3:0] tx_n;
    logic [31:0] tx_ph;
    logic [1:0] tx_st;                  // 0 idle, 1 the queue's read, 2 sending

    always_ff @(posedge clk) begin
        logic       put;
        logic [7:0] b;
        logic [32:0] p;
        put = 0;
        b = 0;
        if (wr && a == 3'd0) begin
            put = 1;
            b = wdata;
        end else if (e9_valid) begin
            put = 1;
            b = e9_data;
        end
        if (put && tq_n != 10'd512) begin
            tq[tq_wp[8:0]] <= b;
            tq_wp <= tq_wp + 1'b1;
        end
        tq_q <= tq[tq_rp[8:0]];
        tx_idle <= tx_st == 0 && tq_n == 0;
        case (tx_st)
        2'd0:
            if (tq_n != 0)
                tx_st <= 2'd1;
        2'd1: begin
            tx_sh <= {1'b1, tq_q, 1'b0};
            tx_n <= 4'd10;
            tx_ph <= 0;
            tq_rp <= tq_rp + 1'b1;
            tx_st <= 2'd2;
        end
        default: begin
            tx <= tx_sh[0];
            p = {1'b0, tx_ph} + {1'b0, step};
            tx_ph <= p[31:0];
            if (p[32]) begin
                tx_sh <= {1'b1, tx_sh[9:1]};
                tx_n <= tx_n - 1'b1;
                if (tx_n == 4'd1)
                    tx_st <= 2'd0;
            end
        end
        endcase
        if (rst) begin
            tq_wp <= 0;
            tq_rp <= 0;
            tx_st <= 0;
            tx <= 1;
        end
    end
endmodule

`default_nettype wire
