// The AY-3-8910's sound: three tones, noise and an envelope, by the data sheet and what
// is known of the chip (tone and noise counters restart when they have reached their
// period, a period of 0 is 1, the envelope starts over with every write to register 13).
// ce is the chip's clock / 8 (its tones are clock / 16 / period).
`default_nettype none

module ay8910 (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,
    input  wire         sel,            // a clock: d is the register's number
    input  wire         wr,             // a clock: d goes into it
    input  wire   [7:0] d,
    output logic  [7:0] q,              // the register's contents
    input  wire   [7:0] pa_in,          // the two ports, if they are inputs
    input  wire   [7:0] pb_in,
    output wire   [7:0] pa_out,
    output wire   [7:0] pb_out,
    output logic  [7:0] a, b, c         // the channels, 0 to 255
);
    logic  [3:0] at;
    logic        on;                    // (numbers above 15 select nothing)
    logic  [7:0] r [0:15];
    logic        shape;                 // register 13 was written
    assign pa_out = r[14];
    assign pb_out = r[15];

    always_comb
        case (at)
        4'd1, 4'd3, 4'd5, 4'd13: q = {4'd0, r[at][3:0]};
        4'd6, 4'd8, 4'd9, 4'd10: q = {3'd0, r[at][4:0]};
        4'd14: q = r[7][6] ? r[14] : pa_in;
        4'd15: q = r[7][7] ? r[15] : pb_in;
        default: q = r[at];
        endcase

    always_ff @(posedge clk) begin
        shape <= 0;
        if (sel) begin
            at <= d[3:0];
            on <= d[7:4] == 0;
        end
        if (wr && on) begin
            r[at] <= d;
            shape <= at == 4'd13;
        end
        if (rst) begin
            for (int i = 0; i < 16; i++)
                r[i] <= i == 7 ? 8'h3f : 8'h00;
            at <= 0;
            on <= 1;
        end
    end

    // Tones and noise
    logic [11:0] cnt [0:2];
    logic  [2:0] tone;
    logic  [5:0] n_cnt;
    logic [16:0] lfsr;
    always_ff @(posedge clk) begin
        if (ce) begin
            for (int i = 0; i < 3; i++)
                if (cnt[i] + 1'b1 >= {r[2 * i + 1][3:0], r[2 * i]}) begin
                    cnt[i] <= 0;
                    tone[i] <= !tone[i];
                end else
                    cnt[i] <= cnt[i] + 1'b1;
            n_cnt <= n_cnt + 1'b1;
            if (n_cnt + 1'b1 >= {r[6][4:0] == 0 ? 5'd1 : r[6][4:0], 1'b0}) begin
                n_cnt <= 0;
                lfsr <= {lfsr[0] ^ lfsr[3], lfsr[16:1]};
            end
        end
        if (rst) begin
            tone <= 0;
            n_cnt <= 0;
            lfsr <= 1;
            for (int i = 0; i < 3; i++)
                cnt[i] <= 0;
        end
    end

    // The envelope: 16 steps in clock / 256 / period
    logic [16:0] e_cnt;
    logic  [3:0] step;
    logic        up, hold;
    wire  [15:0] e_per = {r[12], r[11]} == 0 ? 16'd1 : {r[12], r[11]};
    wire   [3:0] env = up ? step : ~step;
    always_ff @(posedge clk) begin
        if (ce) begin
            e_cnt <= e_cnt + 1'b1;
            if (e_cnt + 1'b1 >= {e_per, 1'b0}) begin
                e_cnt <= 0;
                if (!hold) begin
                    step <= step + 1'b1;
                    if (step == 4'd15) begin
                        // {continue, attack, alternate, hold}
                        if (!r[13][3]) begin            // to 0, for good
                            hold <= 1;
                            up <= 1;
                            step <= 0;
                        end else if (r[13][0]) begin    // stays, at this or the other end
                            hold <= 1;
                            step <= 4'd15;
                            if (r[13][1])
                                up <= !up;
                        end else if (r[13][1])
                            up <= !up;
                    end
                end
            end
        end
        if (shape || rst) begin
            e_cnt <= 0;
            step <= 0;
            hold <= 0;
            up <= r[13][2];
        end
    end

    // 16 levels, 3 dB apart (measured ones: Matthew Westcott's, December 2001)
    function automatic logic [7:0] level(input logic [3:0] v);
        case (v)
        4'd0: level = 8'd0;   4'd1: level = 8'd3;   4'd2: level = 8'd4;   4'd3: level = 8'd6;
        4'd4: level = 8'd9;   4'd5: level = 8'd13;  4'd6: level = 8'd18;  4'd7: level = 8'd29;
        4'd8: level = 8'd34;  4'd9: level = 8'd55;  4'd10: level = 8'd77; 4'd11: level = 8'd98;
        4'd12: level = 8'd126; 4'd13: level = 8'd161; 4'd14: level = 8'd206; default: level = 8'd255;
        endcase
    endfunction
    function automatic logic [7:0] out(input int i);
        out = (tone[i] || r[7][i]) && (lfsr[0] || r[7][i + 3]) ? level(r[8 + i][4] ? env : r[8 + i][3:0]) : 8'd0;
    endfunction
    always_ff @(posedge clk) begin
        a <= out(0);
        b <= out(1);
        c <= out(2);
    end
endmodule

`default_nettype wire
