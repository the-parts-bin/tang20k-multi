// The game from the SD card: finds its header, gives that to SNESTang's
// smc_parser, then writes the whole game to the SDRAM. The launch parameters
// say where the file is (rtl/storage/sd_card.sv).
//
// A file with an odd number of sectors begins with a copier's header, 512
// bytes that aren't the game's. The game's own header is at 7FC0 (LoROM) or
// FFC0 (HiROM): the place whose 64 bytes look more like one, by their checksum
// and its complement, the map mode and the reset vector.
`default_nettype none

module snes_loader #(
    parameter int CLK_HZ = 21_600_000
) (
    input  wire         clk,
    input  wire         rst,            // (and while the SDRAM isn't ready)

    output wire         sd_clk,
    output wire         sd_cs_n,
    output wire         sd_mosi,
    input  wire         sd_miso,

    output logic  [7:0] data,
    output logic        hdr_start,      // a clock before the header
    output logic        hdr_valid,      // a byte of the header
    input  wire   [7:0] rom_type,       // what the parser makes of it

    output logic        we,             // a word of the game, held until the next
    output logic [21:1] wa,
    output logic [15:0] wd,

    output logic [21:0] rom_mask,       // the game's size, rounded up to a power of two, - 1
    output logic        big,            // it needs all of 4 MB
    output logic        loaded,
    output logic        no_game,        // not a game, or too big a one
    output logic        no_chip         // one that needs a chip we don't have
);
    localparam logic [3:0] GAP = 4'd5;  // clocks for each byte

    wire  [27:0] sectors;
    wire         card_ok, done, err, idle;
    wire   [7:0] rdata;
    logic        req;
    logic  [3:0] count;
    logic [27:0] lba;
    logic [11:0] a;
    sd_card #(.CLK_HZ(CLK_HZ)) card (
        .clk(clk), .rst(rst),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .sectors(sectors), .init_done(), .card_ok(card_ok), .save_base(32'd0),
        .m_req(req), .m_write(1'b0), .m_count(count), .m_lba({4'd0, lba}),
        .m_done(done), .m_err(err), .m_idle(idle),
        .m_addr(a), .m_we(1'b0), .m_wdata(8'd0), .m_rdata(rdata), .dbg_st()
    );

    wire         copier = sectors[0];
    wire  [27:0] size = sectors - 28'(copier);
    wire  [12:0] top = size[12:0] - 13'd1;
    wire  [27:0] left = sectors - lba;

    // LO, HI: a look at either place; PARSE: the better one once more, for the parser
    enum logic [2:0] {START, LO, HI, PARSE, JUDGE, GAME, END} st;
    enum logic [1:0] {ASK, WAIT, SEND} sub;
    logic  [3:0] t;
    logic  [3:0] score, lo_score;
    logic        is_hi, sums;
    logic  [7:0] c0, c1;
    wire         look = st == LO || st == HI;
    wire   [5:0] at = a[5:0];

    always_ff @(posedge clk) begin
        hdr_start <= 0;
        hdr_valid <= 0;
        we <= 0;
        case (st)
        START: begin
            sub <= ASK;
            is_hi <= 0;
            lba <= 28'h3f + 28'(copier);
            wa <= '1;
            if (card_ok && idle) begin
                st <= LO;
                for (int i = 0; i < 13; i++)
                    rom_mask[9 + i] <= (top >> i) != 0 || i < 9;    // (256 KB at least)
                rom_mask[8:0] <= '1;
                big <= size > 28'd7680;     // past 3.75 MB: where SNESTang has the RAMs
                if (sectors < 28'd64 || size > 28'd8192) begin
                    no_game <= 1;
                    st <= END;
                end
            end
        end
        JUDGE: begin
            // SA1, Super FX, S-DD1, CX4, SPC7110
            t <= t - 1'b1;
            if (t == 0) begin
                st <= GAME;
                lba <= 28'(copier);
                if (rom_type[7:6] == 2'b01 || rom_type[7:4] == 4'hd) begin
                    no_chip <= 1;
                    st <= END;
                end
            end
        end
        END: ;
        default:
            case (sub)
            ASK: begin
                a <= st == GAME ? 12'd0 : 12'h1c0;
                t <= GAP - 1'b1;
                count <= st != GAME ? 4'd1 : left >= 28'd8 ? 4'd8 : left[3:0];
                score <= 0;
                sums <= 1;
                if (st == GAME && left == 0) begin
                    loaded <= 1;
                    st <= END;
                end else if (st == HI && size < 28'd128) begin
                    lba <= 28'h3f + 28'(copier);
                    hdr_start <= 1;
                    st <= PARSE;
                    if (lo_score < 4'd4) begin
                        no_game <= 1;
                        st <= END;
                    end
                end else if (idle) begin
                    req <= 1;
                    sub <= WAIT;
                end
            end
            WAIT:
                if (done) begin
                    req <= 0;
                    sub <= err ? ASK : SEND;
                    if (err)
                        st <= START;
                end
            SEND: begin                 // (rdata follows a by a clock)
                t <= t - 1'b1;
                if (t == 4'd2)
                    data <= rdata;
                if (t == 4'd1) begin
                    hdr_valid <= st == PARSE;
                    if (st == GAME) begin
                        wd <= {data, wd[15:8]};
                        we <= a[0];
                        if (a[0])
                            wa <= wa + 1'b1;
                    end
                    if (at == 6'h15 && data[7:5] == 3'b001 && data[0] == (st == HI))
                        score <= score + 4'd2;
                    if (at == 6'h1c)
                        c0 <= data;
                    if (at == 6'h1d)
                        c1 <= data;
                    if (at == 6'h1e && data != ~c0)
                        sums <= 0;
                    if (at == 6'h1f && data == ~c1 && sums)
                        score <= score + 4'd4;
                    if (at == 6'h3d && data[7])
                        score <= score + 4'd2;
                end
                if (t == 0) begin
                    t <= GAP - 1'b1;
                    a <= a + 1'b1;
                    if (a[8:0] == 9'd511 && a[11:9] == 3'(count - 4'd1)) begin
                        sub <= ASK;
                        case (st)
                        LO: begin
                            lo_score <= score;
                            lba <= 28'h7f + 28'(copier);
                            st <= HI;
                        end
                        HI: begin
                            is_hi <= score > lo_score;
                            lba <= (score > lo_score ? 28'h7f : 28'h3f) + 28'(copier);
                            hdr_start <= 1;
                            st <= PARSE;
                            if (score < 4'd4 && lo_score < 4'd4) begin
                                no_game <= 1;
                                st <= END;
                            end
                        end
                        PARSE: begin
                            t <= 4'd15;
                            st <= JUDGE;
                        end
                        default: lba <= lba + 28'(count);
                        endcase
                    end
                end
            end
            default: sub <= ASK;
            endcase
        endcase
        if (rst) begin
            st <= START;
            sub <= ASK;
            req <= 0;
            loaded <= 0;
            no_game <= 0;
            no_chip <= 0;
        end
    end
endmodule

`default_nettype wire
