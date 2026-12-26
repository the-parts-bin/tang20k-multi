// The game's file from the SD card, byte after byte: the launch parameters
// say where it is (rtl/storage/sd_card.sv). It starts after reset, reads until
// stop, and once more from the start should the card fail in between. After
// that the card is nes_save.sv's (s_*).
`default_nettype none

module rom_reader #(
    parameter int CLK_HZ = 21_600_000,
    parameter int GAP = 16,             // clocks for each byte
    parameter int SEC_BITS = 4,         // of a save's sector
    parameter int SAVE_SECTORS = 16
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
    output logic        eof,            // the file ended without that
    output wire  [27:0] sectors,        // its size, once loading

    input  wire  [31:0] save_base,
    input  wire         s_req,
    input  wire         s_write,
    input  wire  [SEC_BITS-1:0] s_sec,
    output wire         s_done,
    output wire         s_err,
    output wire         s_idle,
    input  wire   [8:0] s_addr,
    input  wire         s_we,
    input  wire   [7:0] s_wdata,
    output wire   [7:0] rdata
);
    wire         card_ok, done, err, idle;
    logic        req;
    logic [27:0] lba;
    logic [11:0] a;
    logic  [7:0] t;
    wire  [27:0] left = sectors - lba;
    wire   [3:0] count = left >= 28'd8 ? 4'd8 : left[3:0];

    enum logic [2:0] {START, ASK, WAIT, SEND, NEXT, END} st;
    wire         over = st == END;
    assign s_done = over && done;
    assign s_err = err;
    assign s_idle = over && idle;

    sd_card #(.CLK_HZ(CLK_HZ), .SAVE_SECTORS(SAVE_SECTORS)) card (
        .clk(clk), .rst(rst),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .sectors(sectors), .init_done(), .card_ok(card_ok),
        .save_base(save_base),
        .m_req(over ? s_req : req), .m_write(over && s_write), .m_count(over ? 4'd1 : count),
        .m_lba(over ? {1'b1, {(31 - SEC_BITS){1'b0}}, s_sec} : {4'd0, lba}),
        .m_done(done), .m_err(err), .m_idle(idle),
        .m_addr(over ? {3'd0, s_addr} : a), .m_we(over && s_we), .m_wdata(s_wdata), .m_rdata(rdata), .dbg_st()
    );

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
