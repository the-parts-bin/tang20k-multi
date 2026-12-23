// SDRAM controller for the GW2AR-18's embedded 64 Mbit SDRAM (2M x 32:
// 4 banks x 2048 rows x 256 columns) on the machine's one clock, the VGA's
// 25.2 MHz dot clock. Single words, CAS latency 2, every access ACTIVE then
// READ or WRITE with auto-precharge: no row stays open.
//
// The SDRAM's clock pin gets the inverted clock (top.sv), so it takes a
// command half a cycle after it leaves, and its read data, out two of its
// clocks later, has half a cycle less its access time to reach the capture
// register here: both sides have about 20 ns of margin with nothing to tune.
//
// Two ports:
//
// - The display's: the VGA fetches one word a character (8 dots, or 16 at
//   half the dot clock). disp_req (a clock, with disp_a) starts it at once,
//   and disp_valid comes with the word on disp_q five clocks later, always.
//
// - The general one (CPU memory, the VGA's memory for the CPU, the ROM
//   loader): req with we, a, be, wd held until ack. It runs in the gaps the
//   display leaves: k counts the clocks since the last disp_req, and a
//   general access (or a refresh, which goes first when due) starts at
//   k = 4, and at k = 9 in a 16-clock character. start (a clock) says it
//   has begun: a read's ack, with its word on q, comes four clocks after
//   start, a write's one clock after. The requester drops or changes req in
//   the clock after ack; until grant (the clock before start) it may also
//   change its mind and ask for something else.
//
//   On the pins, with k = 0 the disp_req clock:
//     k      1    2    3    4    5    6    7    8=0  1    2
//     cmd    ACT  RD   .    .    ACT  RD/WR .   .    ACT  RD
//     DQ                    [display]  [write] . [read  ]
//   (the SDRAM's own clock edges fall in the middle of these clocks; the
//   display's word is captured at the end of k = 4, a general read's at the
//   end of k = 8.) A write's recovery and precharge are over half a clock
//   before the next display ACTIVE reaches the SDRAM, a read's a clock
//   before.
//
// Without display requests (the VGA in reset: the ROM loader runs) k wraps
// at 16, and the general port gets two accesses in 16 clocks.
//
// A disp_req that comes while a general access is under way (the character
// clock changed phase: a mode change) is not run: disp_valid still comes,
// with whatever is on the pins. That costs one wrong character, where a
// command on top of another could cost memory contents.
//
// Addresses are words: {bank[1:0], row[10:0], column[7:0]}. be: the bytes a
// write changes.
`default_nettype none

module sdram #(
    parameter int CLK_HZ = 25_200_000
) (
    input  wire         clk,
    input  wire         rst,            // power-up only: runs the SDRAM's initialisation
    output logic        ready,

    input  wire         disp_req,
    input  wire  [20:0] disp_a,
    output wire  [31:0] disp_q,
    output logic        disp_valid,

    input  wire         req,
    input  wire         we,
    input  wire  [20:0] a,
    input  wire   [3:0] be,
    input  wire  [31:0] wd,
    output wire         grant,          // (this clock: the access begins)
    output logic        start,
    output logic        ack,
    output wire  [31:0] q,

    // The SDRAM's pins (registers here, to be placed in the I/O cells)
    output logic  [3:0] sd_cmd,         // {cs_n, ras_n, cas_n, we_n}
    output logic [10:0] sd_a,
    output logic  [1:0] sd_ba,
    output logic  [3:0] sd_dqm,
    output logic [31:0] sd_dq_out,
    output logic        sd_dq_oe,
    input  wire  [31:0] sd_dq_in
);
    localparam logic [3:0] C_NOP = 4'b0111, C_ACT = 4'b0011, C_RD = 4'b0101, C_WR = 4'b0100,
                           C_PRE = 4'b0010, C_REF = 4'b0001, C_MRS = 4'b0000;
    // CL 2, sequential, burst length 1 (reads and writes)
    localparam logic [10:0] MODE = 11'b000_0_010_0_000;
    // 200 us after power-up before the first command
    localparam int POWER_CLKS = CLK_HZ / 5000 + 16;
    // 4096 rows in 64 ms: one refresh every 15.6 us at most
    localparam int REF_CLKS = CLK_HZ / 1000 * 15 / 1000;

    // Read data, captured every clock
    logic [31:0] dq_in;
    always_ff @(posedge clk)
        dq_in <= sd_dq_in;
    assign disp_q = dq_in;
    assign q = dq_in;

    // ---------------------------------------------------------------------
    // Initialisation: PRECHARGE ALL, 8 REFRESH, MODE REGISTER SET

    logic [13:0] init_t;
    logic  [3:0] init_n;
    logic  [1:0] init_st;               // 0 power-up wait, 1 precharge, 2 refreshes, 3 mode

    // ---------------------------------------------------------------------
    // The schedule

    logic  [3:0] k_r;
    wire   [3:0] k = disp_req ? 4'd0 : k_r;
    logic  [2:0] gen_busy;              // a general access (or refresh): clocks left
    logic  [4:0] disp_sr, rd_sr;
    logic  [1:0] wr_sr;
    logic        disp_go_d, gen_go_d, gen_we_d;
    logic [20:0] a_d;
    logic  [3:0] be_d;
    logic [31:0] wd_d;
    logic  [8:0] ref_t;
    logic        ref_due;
    logic        taken;                 // the request under way, until its ack

    wire slot = k == 4'd4 || k == 4'd9;
    assign grant = ready && !disp_req && slot && !ref_due && req && !taken;

    always_ff @(posedge clk) begin
        sd_cmd <= C_NOP;
        sd_dq_oe <= 0;
        sd_dqm <= 4'b0000;
        start <= 0;
        disp_go_d <= 0;
        gen_go_d <= 0;
        disp_sr <= {disp_sr[3:0], 1'b0};
        rd_sr <= {rd_sr[3:0], 1'b0};
        wr_sr <= {wr_sr[0], 1'b0};
        disp_valid <= disp_sr[3];
        ack <= rd_sr[3] || wr_sr[0];
        if (ack)
            taken <= 0;
        k_r <= k + 1'b1;
        if (gen_busy != 0)
            gen_busy <= gen_busy - 1'b1;
        if (ref_t == 9'(REF_CLKS)) begin
            ref_t <= 0;
            ref_due <= 1;
        end else
            ref_t <= ref_t + 1'b1;

        if (!ready) begin
            if (init_t != 0)
                init_t <= init_t - 1'b1;
            else
                case (init_st)
                2'd0: init_st <= 2'd1;
                2'd1: begin
                    sd_cmd <= C_PRE;
                    sd_a <= 11'h400;
                    init_t <= 14'd3;
                    init_n <= 4'd8;
                    init_st <= 2'd2;
                end
                2'd2:
                    if (init_n != 0) begin
                        sd_cmd <= C_REF;
                        init_n <= init_n - 1'b1;
                        init_t <= 14'd3;
                    end else
                        init_st <= 2'd3;
                2'd3: begin
                    sd_cmd <= C_MRS;
                    sd_a <= MODE;
                    sd_ba <= 2'd0;
                    init_t <= 14'd3;
                    init_n <= init_n + 1'b1;
                    if (init_n == 4'd1) begin
                        // (the wait after the mode register set is over)
                        sd_cmd <= C_NOP;
                        ready <= 1;
                    end
                end
                endcase
        end else begin
            // The second clock of an access: READ or WRITE, auto-precharge
            if (disp_go_d) begin
                sd_cmd <= C_RD;
                sd_a <= {3'b100, a_d[7:0]};
            end
            if (gen_go_d) begin
                sd_cmd <= gen_we_d ? C_WR : C_RD;
                sd_a <= {3'b100, a_d[7:0]};
                sd_dq_out <= wd_d;
                sd_dq_oe <= gen_we_d;
                sd_dqm <= gen_we_d ? ~be_d : 4'b0000;
            end
            // The first: ACTIVE (or a refresh)
            if (disp_req) begin
                if (gen_busy == 0) begin
                    sd_cmd <= C_ACT;
                    sd_ba <= disp_a[20:19];
                    sd_a <= disp_a[18:8];
                    a_d <= disp_a;
                    disp_go_d <= 1;
                end
                disp_sr[0] <= 1;
            end else if (slot && ref_due) begin
                sd_cmd <= C_REF;
                ref_due <= 0;
                gen_busy <= 3'd3;
            end else if (grant) begin
                sd_cmd <= C_ACT;
                sd_ba <= a[20:19];
                sd_a <= a[18:8];
                a_d <= a;
                be_d <= be;
                wd_d <= wd;
                gen_we_d <= we;
                gen_go_d <= 1;
                gen_busy <= 3'd3;
                start <= 1;
                taken <= 1;
                if (we)
                    wr_sr[0] <= 1;
                else
                    rd_sr[0] <= 1;
            end
        end

        if (rst) begin
            ready <= 0;
            init_st <= 0;
            init_t <= 14'(POWER_CLKS);
            init_n <= 0;
            k_r <= 0;
            gen_busy <= 0;
            disp_sr <= 0;
            rd_sr <= 0;
            wr_sr <= 0;
            disp_valid <= 0;
            ack <= 0;
            start <= 0;
            taken <= 0;
            ref_t <= 0;
            ref_due <= 0;
            sd_cmd <= C_NOP;
            sd_dq_oe <= 0;
        end
    end
endmodule

`default_nettype wire
