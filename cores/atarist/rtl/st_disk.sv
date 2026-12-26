// The launched image as the ST's disk, sector by sector on the SD card, reads and writes: up
// to 2.9 MB it is a floppy in drive A, more a hard disk (ACSI device 0). Without an image, the
// core having the whole card, or with one of more than 1 GB there is no disk.
//
// Between the chipset's two controllers, which ask for a sector and then want its 512 bytes
// one after the other, and sd_card.sv with its buffer.
`default_nettype none

module st_disk #(
    parameter int CLK_HZ = 32_084_988
) (
    input  wire         clk,
    input  wire         rst,
    output logic        ready,          // it is known what there is
    output logic        floppy, hard,

    output logic        mounted,        // a clock, with size
    output wire  [31:0] size,           // in bytes

    input  wire         f_rd, f_wr,     // until f_ack
    input  wire  [31:0] f_lba,
    output wire         f_ack,          // as long as it takes
    input  wire   [7:0] f_d,            // what is written, two clocks after at

    input  wire         h_rd, h_wr,     // likewise
    input  wire  [31:0] h_lba,
    output wire         h_ack,
    output logic        h_done,
    input  wire   [7:0] h_d,

    output logic  [8:0] at,
    output logic        put,            // a byte that has been read
    output wire   [7:0] q,

    output wire         sd_clk,
    output wire         sd_cs_n,
    output wire         sd_mosi,
    input  wire         sd_miso
);
    wire  [27:0] sectors;
    wire         init_done, m_done, m_idle;
    logic        m_req, m_write, m_we;
    logic [31:0] lba;
    logic  [8:0] m_at;
    logic  [7:0] m_d;
    sd_card #(.CLK_HZ(CLK_HZ)) card (
        .clk(clk), .rst(rst), .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .sectors(sectors), .init_done(init_done), .card_ok(), .save_base(32'd0),
        .m_req(m_req), .m_write(m_write), .m_count(4'd1), .m_lba(lba), .m_done(m_done), .m_err(), .m_idle(m_idle),
        .m_addr({3'd0, m_at}), .m_we(m_we), .m_wdata(m_d), .m_rdata(q), .dbg_st()
    );
    assign size = {2'd0, sectors[20:0], 9'd0};

    enum logic [2:0] {LOOK, IDLE, FETCH, GIVE, TAKE, STORE, OVER} st;
    logic        is_h;
    logic        busy;                  // (as the controllers see it)
    logic  [1:0] ph;
    assign f_ack = busy && !is_h, h_ack = busy && is_h;

    always_ff @(posedge clk) begin
        mounted <= 0;
        put <= 0;
        h_done <= 0;
        m_we <= 0;
        case (st)
        LOOK:
            if (init_done) begin
                floppy <= sectors != 0 && sectors <= 28'd5760;
                hard <= sectors > 28'd5760 && sectors < 28'h200000;
                mounted <= 1;
                st <= IDLE;
            end
        IDLE: begin
            ready <= 1;
            at <= 0;
            ph <= 0;
            is_h <= h_rd || h_wr;
            m_write <= h_wr || f_wr;
            lba <= h_rd || h_wr ? h_lba : f_lba;
            if (m_idle && (h_rd || f_rd))
                st <= FETCH;
            else if (m_idle && (h_wr || f_wr)) begin
                busy <= 1;
                st <= TAKE;
            end
        end
        FETCH: begin
            m_req <= 1;
            m_at <= 0;
            if (m_done) begin
                m_req <= 0;
                busy <= 1;
                st <= GIVE;
            end
        end
        GIVE: begin                     // four clocks a byte
            ph <= ph + 1'b1;
            if (ph == 2'd1)
                put <= 1;
            if (ph == 2'd3) begin
                at <= at + 1'b1;
                m_at <= at + 1'b1;
                if (&at)
                    st <= OVER;
            end
        end
        TAKE: begin
            ph <= ph + 1'b1;
            if (ph == 2'd2) begin
                m_we <= 1;
                m_at <= at;
                m_d <= is_h ? h_d : f_d;
            end
            if (ph == 2'd3) begin
                at <= at + 1'b1;
                if (&at)
                    st <= STORE;
            end
        end
        STORE: begin
            m_req <= 1;
            if (m_done) begin
                m_req <= 0;
                st <= OVER;
            end
        end
        OVER: begin
            busy <= 0;
            h_done <= is_h && busy;
            if (!busy)
                st <= IDLE;
        end
        default: st <= LOOK;
        endcase

        if (rst) begin
            st <= LOOK;
            ready <= 0;
            floppy <= 0;
            hard <= 0;
            busy <= 0;
            m_req <= 0;
        end
    end
endmodule

`default_nettype wire
