// Konami's SCC (K051649), the sound chip in its cartridges: five channels, each playing 32
// signed bytes round and round. The last two share their bytes.
// a: 00-7f the bytes, 80-89 periods, 8a-8e volumes, 8f which channels are on; 90-9f are
// 80-8f again. ce is its clock, the CPU's, with five clocks or more in between (six for the CPU to
// read).
`default_nettype none

module scc (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,
    input  wire         wr,             // a clock
    input  wire   [7:0] a,
    input  wire   [7:0] d,
    output logic  [7:0] q,
    output logic signed [11:0] out
);
    logic  [7:0] wave [0:127];
    logic  [7:0] per_l [0:4];           // (two arrays: Gowin's synthesis loses writes to parts
                                        // of an element, tools/netcheck)
    logic  [3:0] per_h [0:4];
    logic  [3:0] vol [0:4];
    logic  [4:0] on;
    wire         regs = a[7:5] == 3'b100;
    wire   [2:0] pn = a[3:1];
    always_ff @(posedge clk) begin
        if (wr && !a[7])
            wave[a[6:0]] <= d;
        if (wr && regs)
            case (a[3:0]) inside
            [4'd0:4'd9]:
                for (int i = 0; i < 5; i++)
                    if (pn == 3'(i)) begin
                        if (a[0])
                            per_h[i] <= d[3:0];
                        else
                            per_l[i] <= d;
                    end
            4'd15: on <= d[4:0];
            default:
                for (int i = 0; i < 5; i++)
                    if (a[3:0] == 4'd10 + 4'(i))
                        vol[i] <= d[3:0];
            endcase
        if (rst)
            on <= 0;
    end

    // One channel after the other
    logic  [2:0] ch;                    // 5: the CPU's turn
    logic [11:0] cnt [0:4];
    logic  [4:0] pos [0:4];
    wire  [11:0] per = {per_h[ch], per_l[ch]};
    logic signed [7:0] w;
    logic  [2:0] ch_r;
    logic        go;
    logic signed [11:0] sum;
    wire   [6:0] wa = ch < 3'd5 ? {ch == 3'd4 ? 2'd3 : ch[1:0], pos[ch]} : a[6:0];
    wire signed [12:0] prod = w * $signed({1'b0, vol[ch_r]});
    always_ff @(posedge clk) begin
        w <= wave[wa];
        ch_r <= ch;
        go <= ch < 3'd5;
        if (ch_r == 3'd5)
            q <= a[7] ? 8'hff : w;
        if (ce)
            ch <= 0;
        else if (ch != 3'd5)
            ch <= ch + 1'b1;
        if (ch < 3'd5) begin
            // (periods below 9 stop it)
            if (cnt[ch] == 0) begin
                cnt[ch] <= per;
                if (per > 12'd8)
                    pos[ch] <= pos[ch] + 1'b1;
            end else
                cnt[ch] <= cnt[ch] - 1'b1;
        end
        if (go) begin
            if (ch_r == 0)
                sum <= on[0] ? 12'(prod >>> 4) : 12'sd0;
            else if (on[ch_r])
                sum <= sum + 12'(prod >>> 4);
        end
        if (go && ch_r == 3'd4)
            out <= on[4] ? sum + 12'(prod >>> 4) : sum;
        if (rst) begin
            ch <= 3'd5;
            sum <= 0;
            out <= 0;
            for (int i = 0; i < 5; i++) begin
                cnt[i] <= 0;
                pos[i] <= 0;
            end
        end
    end
endmodule

`default_nettype wire
