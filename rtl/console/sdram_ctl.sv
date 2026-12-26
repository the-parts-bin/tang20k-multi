// The GW2AR's SDRAM (8 MB, 2K rows x 256 columns x 4 banks x 32 bits) for a
// console's cartridge, on one clock of 20 to 40 MHz; the chip's own is the same,
// half a period later. Every access takes four clocks, with the row opened and
// closed again.
//
// The console's port has no request: q is the byte at address a, and ok says
// when it is, five clocks after a changed (nine if something else had just
// begun). A word read stays, so the three bytes beside it are there at once. A write
// begins as wr rises. The console comes first, then the refresh, then port b, for
// whole words: b_req with the rest held until b_done, one clock, when b_q is valid
// (and stays until the port's next read).
`default_nettype none

module sdram_ctl #(
    parameter int CLK_HZ = 21_600_000
) (
    input  wire         clk,
    input  wire         rst,
    output logic        ready,

    input  wire         en,             // the console reads
    input  wire  [22:0] a,
    input  wire         wr,
    input  wire   [7:0] d,
    output wire   [7:0] q,
    output wire         ok,

    input  wire         b_req,
    input  wire         b_wr,
    input  wire  [22:2] b_a,
    input  wire   [3:0] b_be,
    input  wire  [31:0] b_d,
    output logic [31:0] b_q,
    output logic        b_done,

    inout  wire  [31:0] sdram_dq,
    output logic [10:0] sdram_a,
    output logic  [1:0] sdram_ba,
    output logic  [3:0] sdram_dqm,
    output wire         sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n, sdram_cke
);
    localparam logic [3:0] NOP = 4'b1111, ACT = 4'b0011, READ = 4'b0101, WRITE = 4'b0100, PRE = 4'b0010, REF = 4'b0001, MODE = 4'b0000;
    localparam int INIT = CLK_HZ / 5000;                // 200 us
    localparam int REFRESH = CLK_HZ / 133_000;          // 7.5 us

    logic  [3:0] cmd = NOP;
    assign {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = cmd;
    assign sdram_cke = 1'b1;
    logic        drive = 0;
    logic [31:0] dout;
    assign sdram_dq = drive ? dout : 32'hzzzzzzzz;

    logic [13:0] n;                     // since the reset
    logic  [7:0] ref_n;
    logic        ref_due;
    logic  [1:0] t;                     // the access's clock
    logic        busy, writing, for_b;
    logic [22:2] at;
    logic  [3:0] be;

    logic [22:2] tag;
    logic        have;
    logic [31:0] word;
    assign q = word[{a[1:0], 3'b000} +: 8];
    assign ok = have && tag == a[22:2];

    logic        wr_r, pend;
    logic [22:0] pa;
    logic  [7:0] pd;

    // (the answer to a request that is just being taken back isn't another)
    wire         b_go = b_req && !b_done;

    task automatic open(input logic [22:2] adr);
        cmd <= ACT;
        sdram_ba <= adr[22:21];
        sdram_a <= adr[20:10];
        at <= adr;
        busy <= 1;
        t <= 1;
    endtask

    always_ff @(posedge clk) begin
        cmd <= NOP;
        drive <= 0;
        sdram_dqm <= 4'hf;
        b_done <= 0;
        wr_r <= wr;
        if (wr && !wr_r) begin
            pend <= 1;
            pa <= a;
            pd <= d;
        end
        ref_n <= ref_n == 8'(REFRESH) ? 8'd0 : ref_n + 1'b1;
        if (ref_n == 8'(REFRESH))
            ref_due <= 1;

        if (!ready) begin
            n <= n + 1'b1;
            sdram_ba <= 0;
            case (n)
            14'(INIT):      begin cmd <= PRE; sdram_a <= 11'h400; end
            14'(INIT + 4),
            14'(INIT + 8):  cmd <= REF;
            14'(INIT + 12): begin cmd <= MODE; sdram_a <= 11'h020; end      // CL 2, one word
            14'(INIT + 16): ready <= 1;
            default: ;
            endcase
        end else if (!busy) begin
            writing <= 0;
            for_b <= 0;
            be <= 4'b0000;
            if (pend) begin
                open(pa[22:2]);
                writing <= 1;
                be <= 4'b0001 << pa[1:0];
                dout <= {4{pd}};
                pend <= wr && !wr_r;
                if (tag == pa[22:2])
                    have <= 0;
            end else if (en && !ok && !(wr && !wr_r)) begin
                open(a[22:2]);
                have <= 0;
            end else if (ref_due) begin
                cmd <= REF;
                ref_due <= 0;
                for_b <= 1;             // (nothing for the console)
                writing <= 1;
                busy <= 1;
                t <= 1;
            end else if (b_go) begin
                open(b_a);
                for_b <= 1;
                writing <= b_wr;
                be <= b_be;
                dout <= b_d;
                if (b_wr && tag == b_a)
                    have <= 0;
            end
        end else begin
            t <= t + 1'b1;
            // CAS with precharge; a refresh has none
            if (t == 2'd1 && (!writing || be != 0)) begin
                cmd <= writing ? WRITE : READ;
                sdram_a <= {3'b100, at[9:2]};
                sdram_dqm <= writing ? ~be : 4'h0;
                drive <= writing;
            end
            if (t == 2'd1 && for_b && writing && be != 0)
                b_done <= 1;
            if (t == 2'd3) begin
                busy <= 0;
                if (!writing && !for_b) begin
                    word <= sdram_dq;
                    tag <= at;
                    have <= 1;
                end
                if (!writing && for_b) begin
                    b_q <= sdram_dq;
                    b_done <= 1;
                end
            end
        end

        if (rst) begin
            ready <= 0;
            n <= 0;
            ref_n <= 0;
            ref_due <= 0;
            busy <= 0;
            have <= 0;
            pend <= 0;
            wr_r <= 0;
        end
    end
endmodule

`default_nettype wire
