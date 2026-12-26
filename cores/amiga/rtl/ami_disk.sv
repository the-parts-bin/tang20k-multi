// The launched image as the Amiga's disks, sector by sector on the SD card, reads and writes:
// one ADF (880 KB) is the floppy in DF0. Several in one file, up to eight one after the other,
// are a set: one of them is in DF0, the next one in DF1, and a key changes both for those that
// follow. Anything else is a hard disk (on the A600's IDE port), up to 4 GB; more is the card
// itself, that is, no image.
//
// Between Minimig's controllers, which ask for a sector and then want its 512 bytes one after the
// other, and sd_card.sv with its buffer.
`default_nettype none

module ami_disk #(
    parameter int CLK_HZ = 28_375_000
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         change,         // the next disk (a clock)
    output logic        ready,          // it is known what there is
    output logic        two,            // drives

    output logic  [7:0] mounted,        // a clock, with size: DF0, DF1, ..., 4 the hard disk
    output logic [31:0] size,           // in bytes; 0: no disk (any more)
    input  wire   [7:0] rd, wr,         // until busy
    input  wire  [31:0] sector,
    output logic        busy,           // as long as it takes
    output logic        done,
    output logic  [8:0] at,
    output logic        put,            // a byte that has been read
    output wire   [7:0] q,
    input  wire   [7:0] d,              // what is written, a few clocks after at

    output wire         sd_clk,
    output wire         sd_cs_n,
    output wire         sd_mosi,
    input  wire         sd_miso
);
    localparam int ADF = 1760;          // sectors
    localparam int GAP = CLK_HZ / 4;    // no disk in the drive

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

    enum logic [3:0] {LOOK, COUNT, MOUNT, MOUNT2, IDLE, FETCH, GIVE, TAKE, STORE, OVER} st;
    logic  [2:0] ph;
    logic [13:0] sum;                   // of the disks counted
    logic        set;                   // floppies
    logic [13:0] base [0:1];            // where the disks in the drives begin
    logic        ask;                   // for a change
    logic [22:0] gap;
    wire  [13:0] base1 = base[0] + 14'(ADF), next = base1 == sum ? 14'd0 : base1;

    always_ff @(posedge clk) begin
        mounted <= 0;
        put <= 0;
        done <= 0;
        m_we <= 0;
        if (gap != 0)
            gap <= gap - 1'b1;
        if (change && two)
            ask <= 1;
        case (st)
        LOOK:
            if (init_done)
                st <= COUNT;
        COUNT:                          // is it a number of ADFs?
            if (sum < sectors[13:0] && sum != 14'(8 * ADF) && sectors[27:14] == 0)
                sum <= sum + 14'(ADF);
            else begin
                set <= sectors[27:14] == 0 && sum == sectors[13:0] && sectors != 0;
                st <= MOUNT;
            end
        MOUNT: begin
            two <= set && sum != 14'(ADF);
            base[1] <= next;
            size <= set ? 32'(ADF * 512) : {sectors[22:0], 9'd0};
            if (gap == 0) begin
                mounted[0] <= set;
                mounted[4] <= !set && sectors != 0 && sectors[27:23] == 0;
                st <= MOUNT2;
            end
        end
        MOUNT2: begin
            mounted[1] <= two;
            st <= IDLE;
        end
        IDLE: begin
            ready <= 1;
            at <= 0;
            ph <= 0;
            m_write <= wr != 0;
            lba <= sector + (set ? 32'(base[rd[1] || wr[1]]) : 32'd0);
            if (m_idle && rd != 0)
                st <= FETCH;
            else if (m_idle && wr != 0) begin
                busy <= 1;
                st <= TAKE;
            end else if (ask) begin
                ask <= 0;
                size <= 0;
                mounted[1:0] <= '1;
                base[0] <= next;
                gap <= 23'(GAP);
                st <= MOUNT;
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
        GIVE: begin                     // eight clocks a byte
            ph <= ph + 1'b1;
            put <= ph == 3'd3;
            if (ph == 3'd7) begin
                at <= at + 1'b1;
                m_at <= at + 1'b1;
                if (&at)
                    st <= OVER;
            end
        end
        TAKE: begin
            ph <= ph + 1'b1;
            if (ph == 3'd6) begin
                m_we <= 1;
                m_at <= at;
                m_d <= d;
            end
            if (ph == 3'd7) begin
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
            done <= busy;
            if (!busy)
                st <= IDLE;
        end
        default: st <= LOOK;
        endcase

        if (rst) begin
            st <= LOOK;
            ready <= 0;
            two <= 0;
            sum <= 0;
            base[0] <= 0;
            ask <= 0;
            gap <= 0;
            busy <= 0;
            m_req <= 0;
        end
    end
endmodule

`default_nettype wire
