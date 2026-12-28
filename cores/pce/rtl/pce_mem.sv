// The SDRAM (8 MB, 2K rows x 256 columns x 4 banks x 32 bits) for the PC Engine, on a clock
// twice as fast as the machine's 21.48 MHz. A slot is three of the machine's clocks, a cycle
// of the processor at 7.16 MHz, or six of ours, and has room for two accesses:
//    1   a byte of the cartridge, for the processor (READ or WRITE at 2; it takes the byte
//        as the slot ends), or a refresh, at 2, which leaves no time for the other one
//    4   32 bits of the video memory (READ at 5, or WRITE of 16 at 0 of the next slot, when
//        the other access's data is off the pins for sure)
// All with precharge. What a READ brings is in dq_in three clocks later, which needs the
// chip's clock at 315 degrees or more.
//
// Refreshes go where the processor doesn't need the cartridge; if there is no such slot for
// too long, it has to wait for one (stall).
//
// Banks: 0 and 1 the cartridge, 3 the video memory. Its word w is in the 32 bits at
// {w[14:4], w[2:0]}, in the upper half if w[3]: so the four bit planes of a line of a
// background tile (words n and n + 8) are read at once.
`default_nettype none

module pce_mem #(
    parameter int CLK_HZ = 21_477_270
) (
    input  wire         clk,            // the machine's
    input  wire         clk2,           // twice that, in step
    input  wire         rst,
    output logic        ready,
    output logic  [1:0] p,              // the slot's clock (of clk), 0 to 2

    // The cartridge; address and request all through the slot
    input  wire         c_rd,
    input  wire         c_wr,
    input  wire  [21:0] c_a,
    input  wire   [7:0] c_d,
    output wire   [7:0] c_q,            // in the slot's last clock
    output logic        stall,          // this slot is a refresh's, whatever was asked for

    // The video memory: asked for in clock 1 of a slot, if v_ok; what it reads is there in
    // clock 1 of the next
    output logic        v_ok,
    input  wire         v_rd,
    input  wire         v_wr,
    input  wire  [15:0] v_a,            // words; there are none from 8000 on
    input  wire  [15:0] v_d,
    output logic [31:0] v_q,

    inout  wire  [31:0] sdram_dq,
    output logic [10:0] sdram_a,
    output logic  [1:0] sdram_ba,
    output logic  [3:0] sdram_dqm,
    output wire         sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n, sdram_cke
);
    localparam logic [3:0] NOP = 4'b1111, ACT = 4'b0011, READ = 4'b0101, WRITE = 4'b0100, PRE = 4'b0010, REF = 4'b0001, MODE = 4'b0000;
    localparam int INIT = CLK_HZ / 2500;                // 200 us, in clocks of clk2
    localparam int REFRESH = CLK_HZ / 3 / 133_000;      // 7.5 us, in slots

    logic  [3:0] cmd = NOP;
    assign {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = cmd;
    assign sdram_cke = 1'b1;
    logic        drive = 0;
    logic [31:0] dout, dq_in;
    assign sdram_dq = drive ? dout : 32'hzzzzzzzz;
    always_ff @(posedge clk2)
        dq_in <= sdram_dq;
    assign c_q = c_a[1] ? c_a[0] ? dq_in[31:24] : dq_in[23:16] : c_a[0] ? dq_in[15:8] : dq_in[7:0];

    // ---------------------------------------------------------------------
    // The slots and their refreshes, on clk

    logic  [5:0] ref_n;
    logic  [2:0] owed;
    wire         ref_now = stall || (owed != 0 && !c_rd && !c_wr);      // (valid in clock 0)
    logic  [1:0] ready_s;
    always_ff @(posedge clk) begin
        ready_s <= {ready_s[0], ready};
        p <= p == 2'd2 ? 2'd0 : p + 1'b1;
        if (p == 2'd0)
            v_ok <= !ref_now && ready_s[1];
        if (p == 2'd2) begin
            ref_n <= ref_n == 6'(REFRESH - 1) ? 6'd0 : ref_n + 1'b1;
            stall <= owed >= 3'd5;
            case ({ref_n == 6'(REFRESH - 1), !v_ok && owed != 0 && ready_s[1]})
            2'b10: if (owed != 3'd7) owed <= owed + 1'b1;
            2'b01: begin
                owed <= owed - 1'b1;
                stall <= owed >= 3'd6;
            end
            default: ;
            endcase
        end
        if (rst) begin
            p <= 0;
            ref_n <= 0;
            owed <= 0;
            stall <= 0;
            v_ok <= 0;
            ready_s <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // On clk2. both: this edge is one of clk's, too

    logic        tog = 0, tog_r = 0, both = 0;
    always_ff @(posedge clk)
        tog <= !tog;
    always_ff @(posedge clk2) begin
        tog_r <= tog;
        both <= tog != tog_r;
    end

    logic  [2:0] c;                     // the slot's clock (of clk2): this edge is number c
    logic [14:0] n;
    logic        a_rd, a_wr, a_ref, b_rd, b_wr, b_none, b_none_r;
    logic [15:0] b_d;
    logic        b_hi;
    logic  [7:0] b_col;
    always_ff @(posedge clk2) begin
        cmd <= NOP;
        drive <= 0;
        sdram_dqm <= 4'h0;
        c <= both && p == 2'd2 ? 3'd1 : c == 3'd5 ? 3'd0 : c + 1'b1;
        if (!ready) begin
            n <= n + 1'b1;
            sdram_ba <= 0;
            case (n)
            15'(INIT):      begin cmd <= PRE; sdram_a <= 11'h400; end
            15'(INIT + 8),
            15'(INIT + 16): cmd <= REF;
            15'(INIT + 24): begin cmd <= MODE; sdram_a <= 11'h020; end      // CL 2, one word
            15'(INIT + 32): ready <= 1;
            default: ;
            endcase
            {a_rd, a_wr, a_ref, b_rd, b_wr} <= 0;
        end else
            case (c)
            3'd0:
                if (b_wr) begin
                    cmd <= WRITE;
                    sdram_ba <= 2'd3;
                    sdram_a <= {3'b100, b_col};
                    sdram_dqm <= b_hi ? 4'b0011 : 4'b1100;
                    dout <= {b_d, b_d};
                    drive <= 1;
                end
            3'd1: begin
                a_ref <= ref_now;
                a_rd <= c_rd && !ref_now;
                a_wr <= c_wr && !ref_now;
                sdram_ba <= {1'b0, c_a[21]};
                sdram_a <= c_a[20:10];
                if ((c_rd || c_wr) && !ref_now)
                    cmd <= ACT;
            end
            3'd2: begin
                sdram_a <= {3'b100, c_a[9:2]};
                if (a_ref)
                    cmd <= REF;
                if (a_rd)
                    cmd <= READ;
                if (a_wr) begin
                    cmd <= WRITE;
                    sdram_dqm <= ~(4'b0001 << c_a[1:0]);
                    dout <= {4{c_d}};
                    drive <= 1;
                end
            end
            3'd3: v_q <= b_none_r ? 32'd0 : dq_in;
            3'd4: begin
                b_rd <= v_rd && v_ok;
                b_wr <= v_wr && v_ok && !v_a[15];
                b_none <= v_a[15];
                b_d <= v_d;
                b_hi <= v_a[3];
                b_col <= {v_a[8:4], v_a[2:0]};
                sdram_ba <= 2'd3;
                sdram_a <= {5'd0, v_a[14:9]};
                if (v_ok && (v_rd || (v_wr && !v_a[15])))
                    cmd <= ACT;
            end
            default: begin
                b_none_r <= b_none;
                sdram_a <= {3'b100, b_col};
                if (b_rd)
                    cmd <= READ;
            end
            endcase
        if (rst) begin
            ready <= 0;
            n <= 0;
        end
    end
endmodule

`default_nettype wire
