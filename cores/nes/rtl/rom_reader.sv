// The game's file from the SD card, byte after byte: the launch parameters
// say where it is (rtl/storage/sd_card.sv). It starts after reset, reads until
// stop, and once more from the start should the card fail in between.
`default_nettype none

module rom_reader #(
    parameter int CLK_HZ = 21_600_000,
    parameter int GAP = 16              // clocks for each byte
) (
    input  wire         clk,
    input  wire         rst,

    output wire         sd_clk,
    output wire         sd_cs_n,
    output wire         sd_mosi,
    input  wire         sd_miso,

    output logic        loading,        // from the first byte to the last
    output logic  [7:0] data,
    output logic        valid,          // a clock for each byte
    input  wire         stop,           // that was enough
    output logic        eof             // the file ended without that
);
    wire  [27:0] sectors;
    wire         card_ok, done, err, idle;
    wire   [7:0] rdata;
    logic        req;
    logic [27:0] lba;
    logic [11:0] a;
    logic  [7:0] t;
    wire  [27:0] left = sectors - lba;
    wire   [3:0] count = left >= 28'd8 ? 4'd8 : left[3:0];

    sd_card #(.CLK_HZ(CLK_HZ)) card (
        .clk(clk), .rst(rst),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .sectors(sectors), .init_done(), .card_ok(card_ok),
        .m_req(req), .m_write(1'b0), .m_count(count), .m_lba({4'd0, lba}),
        .m_done(done), .m_err(err), .m_idle(idle),
        .m_addr(a), .m_we(1'b0), .m_wdata(8'd0), .m_rdata(rdata), .dbg_st()
    );

    enum logic [2:0] {START, ASK, WAIT, SEND, NEXT, END} st;

    always_ff @(posedge clk) begin
        valid <= 0;
        case (st)
        START: begin
            loading <= 0;
            lba <= 0;
            if (card_ok && idle) begin
                loading <= 1;
                st <= ASK;
            end
        end
        ASK:
            if (left == 0) begin
                eof <= 1;
                st <= END;
            end else if (idle) begin
                req <= 1;
                st <= WAIT;
            end
        WAIT:
            if (done) begin
                req <= 0;
                a <= 0;
                t <= 8'(GAP - 1);
                st <= err ? START : SEND;
            end
        SEND: begin                     // (rdata follows a by a clock)
            t <= t - 1'b1;
            if (t == 8'd4) begin
                data <= rdata;
                valid <= 1;
            end
            if (t == 0) begin
                t <= 8'(GAP - 1);
                a <= a + 1'b1;
                if (a[8:0] == 9'd511 && a[11:9] == 3'(count - 4'd1))
                    st <= NEXT;
            end
        end
        NEXT: begin
            lba <= lba + 28'(count);
            st <= ASK;
        end
        default: loading <= 0;
        endcase
        if (stop && st != START)
            st <= END;
        if (stop)
            req <= 0;
        if (rst) begin
            st <= START;
            req <= 0;
            loading <= 0;
            eof <= 0;
        end
    end
endmodule

`default_nettype wire
