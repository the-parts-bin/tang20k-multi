// The computer's keyboard through the board's USB serial port, 115200 baud:
// the PC cores' tools/remote sends F5h 'K' and a USB boot keyboard report's
// six bytes, F5h 'M' and three of a mouse's (cores/pcxt/rtl/serial/
// serial_link.sv). Everything else is ignored.
`default_nettype none

module remote_kbd #(
    parameter int CLK_HZ = 21_600_000
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         rx,
    output logic        valid,
    output logic [47:0] rpt             // byte 0 lowest
);
    localparam int DIV = CLK_HZ / 115200;
    logic  [2:0] rx_s;
    logic  [8:0] t;
    logic  [3:0] n;                     // bits to come, the stop bit last
    logic  [7:0] b;
    logic        got;
    logic  [3:0] at;                    // 0: outside; 1: after F5h; else bytes to come + 1
    logic        mouse;

    always_ff @(posedge clk) begin
        rx_s <= {rx_s[1:0], rx};
        got <= 0;
        valid <= 0;
        if (n == 0) begin
            t <= 9'(DIV + DIV / 2 - 1);
            if (!rx_s[1] && rx_s[2])
                n <= 4'd9;
        end else if (t != 0)
            t <= t - 1'b1;
        else begin
            t <= 9'(DIV - 1);
            n <= n - 1'b1;
            if (n == 4'd1)
                got <= rx_s[1];
            else
                b <= {rx_s[1], b[7:1]};
        end

        if (got)
            case (at)
            4'd0: at <= 4'(b == 8'hf5);
            4'd1: begin
                mouse <= b == "M";
                at <= b == "K" ? 4'd7 : b == "M" ? 4'd4 : 4'd0;
            end
            default: begin
                if (!mouse)
                    rpt <= {b, rpt[47:8]};
                valid <= !mouse && at == 4'd2;
                at <= at == 4'd2 ? 4'd0 : at - 1'b1;
            end
            endcase
        if (rst) begin
            rx_s <= '1;
            n <= 0;
            got <= 0;
            at <= 0;
        end
    end
endmodule

`default_nettype wire
