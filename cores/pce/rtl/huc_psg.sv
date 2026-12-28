// The HuC6280's sound: six channels, each with a wave of 32 values of 5 bits or values
// straight from the processor; noise on the last two; the second can bend the first one's
// pitch. Volumes are in steps of 1.5 dB (the channel's) and 3 dB (left and right, the
// channel's and the whole).
//
// It works at 3.58 MHz, six of the machine's clocks: one for each channel.
`default_nettype none

module huc_psg (
    input  wire         clk,            // 21.48 MHz
    input  wire         rst,
    input  wire         wr,             // for a clock
    input  wire   [3:0] a,
    input  wire   [7:0] d,
    output logic signed [15:0] l,
    output logic signed [15:0] r
);
    logic  [2:0] sel;
    logic  [7:0] main, lfo_f, lfo_c;
    logic  [7:0] f_lo [0:5], bal [0:5];
    logic  [3:0] f_hi [0:5];
    logic  [4:0] vol [0:5], dda [0:5], wp [0:5];
    logic  [5:0] on, direct;
    logic  [4:0] nf [0:1];
    logic  [1:0] noisy;

    // The waves: the processor writes, each channel reads in its turn
    logic  [4:0] wave [0:255] /* synthesis syn_ramstyle="block_ram" */;
    logic  [4:0] wave_q;
    logic  [7:0] wave_a;
    wire         w_we = wr && a == 4'd6 && sel < 3'd6 && !on[sel] && !direct[sel];
    always_ff @(posedge clk) begin
        if (w_we)
            wave[{sel, wp[sel]}] <= d[4:0];
        wave_q <= wave[wave_a];
    end

    always_ff @(posedge clk) begin
        if (wr) begin
            case (a)
            4'd0: sel <= d[2:0];
            4'd1: main <= d;
            4'd8: lfo_f <= d;
            4'd9: lfo_c <= d;
            default: ;
            endcase
            if (sel < 3'd6)
                case (a)
                4'd2: f_lo[sel] <= d;
                4'd3: f_hi[sel] <= d[3:0];
                4'd4: begin
                    on[sel] <= d[7];
                    direct[sel] <= d[6];
                    vol[sel] <= d[4:0];
                    if (d[6])
                        wp[sel] <= 0;
                end
                4'd5: bal[sel] <= d;
                4'd6:
                    if (direct[sel])
                        dda[sel] <= d[4:0];
                    else if (!on[sel])
                        wp[sel] <= wp[sel] + 1'b1;
                4'd7:
                    if (sel[2]) begin
                        noisy[sel[0]] <= d[7];
                        nf[sel[0]] <= d[4:0];
                    end
                default: ;
                endcase
        end
        if (rst) begin
            sel <= 0;
            main <= 0;
            lfo_f <= 0;
            lfo_c <= 0;
            on <= 0;
            direct <= 0;
            noisy <= 0;
            for (int i = 0; i < 6; i++) begin
                wp[i] <= 0;
                vol[i] <= 0;
                bal[i] <= 0;
                f_lo[i] <= 0;
                f_hi[i] <= 0;
                dda[i] <= 0;
            end
        end
    end

    // ---------------------------------------------------------------------
    // Each channel's turn: its period runs, its place in the wave moves on

    logic  [2:0] ch;
    logic [11:0] cnt [0:5];
    logic  [4:0] rp [0:5];
    logic  [7:0] lfo_n;
    logic [10:0] n_cnt [0:1];
    logic [17:0] sr [0:1];
    logic  [4:0] mod;                   // the second channel's value now, for the first one's pitch
    wire         lfo = lfo_c[1:0] != 0;
    wire  [11:0] f = {f_hi[ch], f_lo[ch]};
    logic [11:0] fm;                    // the first one's, bent
    wire signed  [5:0] ms = $signed({1'b0, mod}) - 6'sd16;
    always_comb
        case (lfo_c[1:0])
        2'd1: fm = f + 12'(ms);
        2'd2: fm = f + {{4{ms[5]}}, ms, 2'b00};
        2'd3: fm = f + {{2{ms[5]}}, ms, 4'b0000};
        default: fm = f;
        endcase
    assign wave_a = {ch, rp[ch]};
    always_ff @(posedge clk) begin
        ch <= ch == 3'd5 ? 3'd0 : ch + 1'b1;
        if (ch == 3'd1 && lfo && lfo_c[7]) begin
            rp[1] <= 0;
            cnt[1] <= f;
            lfo_n <= lfo_f;
        end else if (!on[ch])
            cnt[ch] <= 12'd1;
        else if (ch == 3'd1 && lfo && lfo_n != 0)
            lfo_n <= lfo_n - 1'b1;
        else begin
            if (ch == 3'd1)
                lfo_n <= lfo_f - 1'b1;
            cnt[ch] <= cnt[ch] - 1'b1;
            if (cnt[ch] == 12'd1) begin
                cnt[ch] <= ch == 0 ? fm : f;
                rp[ch] <= rp[ch] + 1'b1;
            end
        end
        // (writing a wave starts at the beginning, and so does playing it)
        if (wr && a == 4'd4 && sel < 3'd6 && d[6])
            rp[sel] <= 0;
        for (int i = 0; i < 2; i++)
            if (ch == 3'(4 + i)) begin
                n_cnt[i] <= n_cnt[i] - 1'b1;
                if (n_cnt[i] == 0) begin
                    n_cnt[i] <= nf[i] == 5'h1f ? 11'd31 : {~nf[i], 6'd0} - 1'b1;
                    sr[i] <= {sr[i][0] ^ sr[i][1] ^ sr[i][11] ^ sr[i][12] ^ sr[i][17], sr[i][17:1]};
                end
            end
        if (rst) begin
            ch <= 0;
            lfo_n <= 0;
            for (int i = 0; i < 6; i++) begin
                cnt[i] <= 1;
                rp[i] <= 0;
            end
            for (int i = 0; i < 2; i++) begin
                n_cnt[i] <= 0;
                sr[i] <= 18'd1;
            end
        end
    end

    // ---------------------------------------------------------------------
    // Its value, its volumes, the sum. (Three clocks behind ch.)

    function automatic logic [11:0] gain(input logic [6:0] x);      // steps of 1.5 dB down
        case (x[6:5] != 0 ? 5'd31 : x[4:0])
        5'd0: gain = 12'd4095; 5'd1: gain = 12'd3446; 5'd2: gain = 12'd2899; 5'd3: gain = 12'd2439;
        5'd4: gain = 12'd2052; 5'd5: gain = 12'd1727; 5'd6: gain = 12'd1453; 5'd7: gain = 12'd1223;
        5'd8: gain = 12'd1029; 5'd9: gain = 12'd865; 5'd10: gain = 12'd728; 5'd11: gain = 12'd613;
        5'd12: gain = 12'd516; 5'd13: gain = 12'd434; 5'd14: gain = 12'd365; 5'd15: gain = 12'd307;
        5'd16: gain = 12'd258; 5'd17: gain = 12'd217; 5'd18: gain = 12'd183; 5'd19: gain = 12'd154;
        5'd20: gain = 12'd129; 5'd21: gain = 12'd109; 5'd22: gain = 12'd92; 5'd23: gain = 12'd77;
        5'd24: gain = 12'd65; 5'd25: gain = 12'd55; 5'd26: gain = 12'd46; 5'd27: gain = 12'd39;
        5'd28: gain = 12'd33; 5'd29: gain = 12'd27; 5'd30: gain = 12'd23;
        default: gain = 12'd0;
        endcase
    endfunction
    logic  [2:0] ch1, ch2, ch3;
    logic  [4:0] val;
    logic  [6:0] dn_l, dn_r;
    logic        quiet;
    logic signed  [5:0] s2;
    logic signed [12:0] g_l, g_r;
    // (kept as registers of their own: else Gowin's synthesis puts the sum into the multiplier's
    // DSP block as well, without the block's output register. The sum then runs around without a
    // clock, and channels are missing.)
    logic signed [18:0] m_l /* synthesis syn_preserve = 1 */, m_r /* synthesis syn_preserve = 1 */;
    logic signed [20:0] sum_l, sum_r;
    always_comb
        val = direct[ch1] ? dda[ch1] : ch1[2] && noisy[ch1[0]] ? {5{sr[ch1[0]][0]}} : wave_q;
    wire signed [20:0] nx_l = (ch3 == 0 ? 21'sd0 : sum_l) + 21'(m_l), nx_r = (ch3 == 0 ? 21'sd0 : sum_r) + 21'(m_r);
    function automatic logic signed [15:0] clip(input logic signed [20:0] s);
        clip = s[20:19] == {2{s[20]}} ? s[19:4] : {s[20], {15{!s[20]}}};
    endfunction
    always_ff @(posedge clk) begin
        ch1 <= ch;
        dn_l <= {2'd0, ~vol[ch]} + {2'd0, ~bal[ch][7:4], 1'b0} + {2'd0, ~main[7:4], 1'b0};
        dn_r <= {2'd0, ~vol[ch]} + {2'd0, ~bal[ch][3:0], 1'b0} + {2'd0, ~main[3:0], 1'b0};
        quiet <= !on[ch] || (ch == 3'd1 && lfo);
        ch2 <= ch1;
        if (ch1 == 3'd1)
            mod <= val;
        s2 <= quiet ? 6'sd0 : $signed({val, 1'b1}) ^ 6'sh20;        // -31 to 31
        g_l <= {1'b0, gain(dn_l)};
        g_r <= {1'b0, gain(dn_r)};
        ch3 <= ch2;
        m_l <= s2 * g_l;
        m_r <= s2 * g_r;
        sum_l <= nx_l;
        sum_r <= nx_r;
        if (ch3 == 3'd5) begin
            l <= clip(nx_l);
            r <= clip(nx_r);
        end
        if (rst) begin
            l <= 0;
            r <= 0;
        end
    end
endmodule

`default_nettype wire
