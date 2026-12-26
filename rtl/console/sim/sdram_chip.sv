// A model of the GW2AR's SDRAM (2K rows x 256 columns x 4 banks x 32 bits, CL 2,
// single words) for the consoles' simulations: it keeps what is written and
// complains when its timing isn't kept. Its clock is half a period behind
// the controller's. What it reads is on the pins from the falling edge of the
// controller's clock one and a half periods after the command, for one period;
// before and after that there is nothing.
`default_nettype none

module sdram_chip #(
    parameter real NS = 46.3,           // a clock
    parameter bit ROWS = 0,             // a row may stay open for more words
    parameter bit LATE = 0              // what it reads comes a clock later: for controllers
                                        // that shift its clock by more than half a period
) (
    input  wire         clk,            // the controller's
    input  wire         rst,
    inout  wire  [31:0] dq,
    input  wire  [10:0] a,
    input  wire   [1:0] ba,
    input  wire   [3:0] dqm,
    input  wire         cs_n, ras_n, cas_n, we_n,
    output int          errors,
    output int          refreshes
);
    logic [31:0] mem [0:2097151] /* verilator public_flat_rw */;
    logic [10:0] row [0:3];
    logic  [3:0] open = 0;
    int          t = 1000;
    int          act [0:3], free_at [0:3];
    int          ref_at = 0;
    logic [31:0] out1, out2, out3;
    logic        oe1 = 0, oe2 = 0, oe3 = 0, mode = 0;
    assign dq = (LATE ? oe3 : oe2) ? LATE ? out3 : out2 : 32'hzzzzzzzz;
    wire  [20:0] at = {ba, row[ba], a[7:0]};
    function automatic int clocks(input real ns);       // rounded up
        clocks = $rtoi((ns - 0.01) / NS) + 1;
    endfunction
    task automatic complain(input string what);
        if (errors < 10)
            $display("SDRAM: %s, bank %0d, clock %0d", what, ba, t);
        errors <= errors + 1;
    endtask
    logic [15:0] rst_r = '1;
    always @(negedge clk) begin
        t <= t + 1;
        out2 <= out1;
        oe2 <= oe1;
        out3 <= out2;
        oe3 <= oe2;
        oe1 <= 0;
        rst_r <= {rst_r[14:0], rst};
        if (!cs_n && !rst_r[15])        // (nothing is on the pins before the reset)
            case ({ras_n, cas_n, we_n})
            3'b011: begin
                if (!mode) complain("activated before it is set up");
                if (open[ba]) complain("activated twice");
                if (t < free_at[ba]) complain("activated before the precharge is over");
                if (t - act[ba] < clocks(60.0)) complain("tRC");
                if (t - ref_at < clocks(70.0)) complain("activated in a refresh");
                open[ba] <= 1;
                row[ba] <= a;
                act[ba] <= t;
            end
            3'b101, 3'b100: begin
                if (!open[ba]) complain("read or write without a row");
                if (t - act[ba] < clocks(18.0)) complain("tRCD");
                if (!a[10] && !ROWS) complain("no precharge");
                if (a[10] || !ROWS) open[ba] <= 0;
                if (we_n) begin
                    out1 <= mem[at];
                    oe1 <= 1;
                    free_at[ba] <= t + 1 + clocks(18.0);
                end else begin
                    for (int i = 0; i < 4; i++)
                        if (!dqm[i]) mem[at][8 * i +: 8] <= dq[8 * i +: 8];
                    free_at[ba] <= t + clocks(15.0) + clocks(18.0);
                end
            end
            3'b001: begin
                if (open != 0) complain("refresh with a row open");
                for (int i = 0; i < 4; i++)
                    if (mode && t < free_at[i]) complain("refresh before the precharge is over");
                if (t - ref_at < clocks(70.0)) complain("refresh in a refresh");
                ref_at <= t;
                refreshes <= refreshes + 1;
            end
            3'b010: open <= 0;
            3'b000: begin
                mode <= 1;
                if (a != 11'h020) complain("mode");
            end
            default: ;
            endcase
    end
endmodule

`default_nettype wire
