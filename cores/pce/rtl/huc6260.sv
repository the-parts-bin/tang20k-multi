// The HuC6260, the video colour encoder: the dots' clock, the lines (1365 clocks) and frames
// (262 or 263 lines), and the 512 colours.
`default_nettype none

module huc6260 (
    input  wire         clk,            // 21.48 MHz
    input  wire         rst,
    output logic        cen,            // a dot
    output logic        hs,             // a line starts,
    output logic        vs,             // and with it a frame

    input  wire         ce,
    input  wire         rd,
    input  wire         wr,
    input  wire   [2:0] a,
    input  wire   [7:0] d,
    output wire   [7:0] q,

    input  wire         de,             // from the HuC6270
    input  wire   [8:0] pix,
    output logic        de_q,
    output logic  [8:0] color           // {green, red, blue}
);
    logic  [2:0] cr;                    // {263 lines, dot clock}
    logic  [8:0] cta;
    logic  [8:0] pal [0:511] /* synthesis syn_ramstyle="block_ram" */;
    logic  [8:0] pq, wd;
    logic        we;
    assign q = a == 3'd4 ? pq[7:0] : a == 3'd5 ? {7'h7f, pq[8]} : 8'hff;
    always_ff @(posedge clk) begin
        if (we)
            pal[cta] <= wd;
        else                            // (Gowin's have no other way with two ports)
            pq <= pal[cta];
    end
    always_ff @(posedge clk)
        color <= pal[pix];

    logic        step;
    always_ff @(posedge clk) begin
        de_q <= de;
        we <= 0;
        step <= 0;
        if (step)
            cta <= cta + 1'b1;
        if (ce && wr)
            case (a)
            3'd0: cr <= d[2:0];
            3'd2: cta[7:0] <= d;
            3'd3: cta[8] <= d[0];
            3'd4: begin we <= 1; wd <= {pq[8], d}; end
            3'd5: begin we <= 1; wd <= {d[0], pq[7:0]}; step <= 1; end
            default: ;
            endcase
        if (ce && rd && a == 3'd5)
            step <= 1;
        if (rst) begin
            cr <= 0;
            cta <= 0;
        end
    end

    logic [10:0] h;
    logic  [8:0] v;
    logic  [1:0] n;
    always_ff @(posedge clk) begin
        h <= h + 1'b1;
        hs <= 0;
        vs <= 0;
        cen <= n == 0;
        n <= n != 0 ? n - 1'b1 : cr[1] ? 2'd1 : cr[0] ? 2'd2 : 2'd3;
        if (h == 11'd1364) begin
            h <= 0;
            hs <= 1;
            cen <= 0;
            n <= cr[1] ? 2'd1 : cr[0] ? 2'd2 : 2'd3;
            v <= v + 1'b1;
            if (v >= (cr[2] ? 9'd262 : 9'd261)) begin
                v <= 0;
                vs <= 1;
            end
        end
        if (rst) begin
            h <= 0;
            v <= 0;
            n <= 0;
        end
    end
endmodule

`default_nettype wire
