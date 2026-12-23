// The menu's serial link with the BL616, 25.2 MHz / 25 = 1.008 Mbaud, 8N1.
// In: the bytes for the screen (term.sv). Out: frames of nine bytes,
//   0xA5, {report, port, S2, S1, type of port 1, type of port 0}, the USB
//   report's bytes 0-5, and the sum of the first eight,
// one for every USB report, and one without (report 0) every 20 ms, by which
// the BL616 knows that this core is there. A report that comes while one
// waits replaces it.
`default_nettype none

module link #(
    parameter int DIV = 25,
    parameter int BEAT = 504_000
) (
    input  wire         clk,
    input  wire         rst,

    input  wire         rxd,
    output logic        txd,

    output logic        rx_valid,
    output logic  [7:0] rx,

    input  wire         rpt_valid,
    input  wire         rpt_port,
    input  wire  [47:0] rpt,
    input  wire   [3:0] typ,
    input  wire   [1:0] btn             // {S2, S1}
);
    // ---------------------------------------------------------------------
    // In

    logic [2:0] rxd_s;
    logic [5:0] rx_t;
    logic [3:0] rx_n;                   // 0: idle; bits to come, the stop bit last
    always_ff @(posedge clk) begin
        rxd_s <= {rxd_s[1:0], rxd};
        rx_valid <= 0;
        if (rx_n == 0) begin
            rx_t <= 6'(DIV + DIV / 2 - 1);
            if (!rxd_s[1] && rxd_s[2])
                rx_n <= 4'd9;
        end else if (rx_t != 0)
            rx_t <= rx_t - 1'b1;
        else begin
            rx_t <= 6'(DIV - 1);
            rx_n <= rx_n - 1'b1;
            if (rx_n == 4'd1)
                rx_valid <= rxd_s[1];
            else
                rx <= {rxd_s[1], rx[7:1]};
        end
        if (rst) begin
            rx_n <= 0;
            rx_valid <= 0;
            rxd_s <= '1;
        end
    end

    // ---------------------------------------------------------------------
    // Out

    logic        pend, pend_port;
    logic [47:0] pend_rpt;
    logic  [1:0] btn_s1, btn_s2;
    logic [18:0] beat;
    logic        beat_due;

    logic [55:0] sh;                    // the frame's bytes 1-7, the next one lowest
    logic  [3:0] left;                  // bytes to come after this one
    logic  [7:0] sum;
    logic  [9:0] bits;
    logic  [3:0] bits_n;
    logic  [5:0] tx_t;

    assign txd = bits[0];

    always_ff @(posedge clk) begin
        {btn_s2, btn_s1} <= {btn_s1, btn};
        beat <= beat == 0 ? 19'(BEAT - 1) : beat - 1'b1;
        if (beat == 0)
            beat_due <= 1;

        if (tx_t != 0)
            tx_t <= tx_t - 1'b1;
        else if (bits_n != 0) begin
            tx_t <= 6'(DIV - 1);
            bits <= {1'b1, bits[9:1]};
            bits_n <= bits_n - 1'b1;
        end else if (left != 0) begin
            left <= left - 1'b1;
            tx_t <= 6'(DIV - 1);
            bits_n <= 4'd9;
            bits <= {1'b1, left == 4'd1 ? sum : sh[7:0], 1'b0};
            sum <= sum + sh[7:0];
            sh <= sh >> 8;
        end else if (pend || beat_due) begin
            sh <= {pend ? pend_rpt : 48'd0, pend, pend & pend_port, btn_s2, typ};
            left <= 4'd8;
            tx_t <= 6'(DIV - 1);
            bits_n <= 4'd9;
            bits <= {1'b1, 8'hA5, 1'b0};
            sum <= 8'hA5;
            if (pend)
                pend <= 0;
            else
                beat_due <= 0;
        end
        if (rpt_valid) begin
            pend <= 1;
            pend_rpt <= rpt;
            pend_port <= rpt_port;
        end
        if (rst) begin
            pend <= 0;
            beat <= 0;
            beat_due <= 0;
            left <= 0;
            bits_n <= 0;
            tx_t <= 0;
            bits <= '1;
        end
    end
endmodule

`default_nettype wire
