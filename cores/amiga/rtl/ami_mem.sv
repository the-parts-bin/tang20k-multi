// The SDRAM (8 MB, 2K rows x 256 columns x 4 banks x 32 bits) for the Amiga, on a clock twice
// as fast as the chipset's 28 MHz. The chipset has the bus for one access in each cycle of its 7
// MHz, eight of our clocks. They are counted from the edge at which clk7_en is taken, 0:
//    2   the chipset's access, or else the loader's: ACT, then READ or WRITE at 4; what is read
//        is in q from 7 on, for the chipset to take at 0
//    3   three words of a picture to read: ACT, READ at 5, 6, 7
//    6   or three to write: ACT, WRITE at 0, 1, 3 of the next cycle; or a refresh, when
//        nobody wanted anything at 2
// The gaps keep the data pins free between what the chip and what we put on them. What a READ
// brings is there three clocks later, which needs the chip's clock at about 315 degrees.
//
// Banks: 0 the chip RAM, 1 the pictures, 3 slow RAM and ROM. Words are big-endian: the one at
// the lower address is in the upper half of 32 bits.
`default_nettype none

module ami_mem #(
    parameter int CLK2_HZ = 56_750_000
) (
    input  wire         clk,            // the chipset's
    input  wire         clk2,           // twice that, in step
    input  wire         rst,
    output logic        ready,

    // The chipset (on clk), all of it settled two of our clocks after clk7_en's edge, the data
    // four after it
    input  wire         clk7_en,
    input  wire         oe_n, we_n,
    input  wire         refresh,        // no access, really
    input  wire   [1:0] ds_n,
    input  wire  [22:1] a,
    input  wire  [15:0] d,
    output wire  [15:0] q,

    // The loader (on clk): held until ld_ack
    input  wire         ld_req,
    input  wire  [22:1] ld_a,
    input  wire  [15:0] ld_d,
    output logic        ld_ack,

    // The pictures (on clk2): three words from a column on; all of it stays until the take
    input  wire         w_req,
    input  wire  [18:0] w_at,           // {row, column}
    input  wire  [95:0] w_d,
    output logic        w_take,
    input  wire         r_req,
    input  wire  [18:0] r_at,
    output logic        r_take,
    output logic        r_valid,        // the words, one after the other
    output wire  [31:0] r_q,

    inout  wire  [31:0] sdram_dq,
    output logic [10:0] sdram_a,
    output logic  [1:0] sdram_ba,
    output logic  [3:0] sdram_dqm,
    output wire         sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n, sdram_cke
);
    localparam logic [3:0] NOP = 4'b1111, ACT = 4'b0011, READ = 4'b0101, WRITE = 4'b0100, PRE = 4'b0010, REF = 4'b0001, MODE = 4'b0000;
    localparam logic [1:0] PICTURES = 2'd1;
    localparam int INIT = CLK2_HZ / 5000;               // 200 us
    localparam int REFRESH = CLK2_HZ / 66_000;          // 15 us: 2K rows in 32 ms

    logic  [3:0] cmd = NOP;
    assign {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = cmd;
    assign sdram_cke = 1'b1;
    logic        drive = 0;
    logic [31:0] dout, dq_in, chip_in;
    logic        take_chip, chip_low;
    assign sdram_dq = drive ? dout : 32'hzzzzzzzz;
    always_ff @(posedge clk2) begin
        dq_in <= sdram_dq;
        if (take_chip)
            chip_in <= sdram_dq;
    end
    assign r_q = dq_in;
    assign q = chip_low ? chip_in[15:0] : chip_in[31:16];

    // Which of our edges is one of clk's, too
    logic        tog = 0, tog_r = 0, both = 0;
    always_ff @(posedge clk)
        tog <= !tog;
    always_ff @(posedge clk2) begin
        tog_r <= tog;
        both <= tog != tog_r;
    end

    logic  [2:0] c;                     // the coming edge
    logic        acc, wr;               // the chipset or the loader has this cycle, to write
    logic        idle;                  // nobody has
    logic        load;
    logic [22:1] at;
    logic  [9:0] ref_n;
    logic  [2:0] ref_due;
    logic        pic_r, pic_w;
    logic  [7:0] col;
    logic  [2:0] pic_p;                 // READs on their way
    logic [14:0] n;                     // since the reset

    always_ff @(posedge clk2) begin
        cmd <= NOP;
        drive <= 0;
        sdram_dqm <= 4'h0;
        w_take <= 0;
        r_take <= 0;
        c <= both && clk7_en ? 3'd1 : c + 1'b1;
        take_chip <= c == 3'd6 && acc && !wr;
        pic_p <= {pic_p[1:0], 1'b0};
        r_valid <= pic_p[2];

        ref_n <= ref_n == 10'(REFRESH) ? 10'd0 : ref_n + 1'b1;
        if (ref_n == 10'(REFRESH) && ref_due != '1)
            ref_due <= ref_due + 1'b1;

        if (!ready) begin
            n <= n + 1'b1;
            sdram_ba <= 0;
            case (n)
            15'(INIT):      begin cmd <= PRE; sdram_a <= 11'h400; end
            15'(INIT + 8),
            15'(INIT + 16): cmd <= REF;
            15'(INIT + 24): begin cmd <= MODE; sdram_a <= 11'h020; end      // CL 2, one word
            default: ;
            endcase
            if (n >= 15'(INIT + 32) && c == 3'd7)
                ready <= 1;
        end else begin
            case (c)
            3'd2: begin
                acc <= 0;
                idle <= 0;
                load <= 0;
                if (!refresh && !(oe_n && we_n)) begin
                    acc <= 1;
                    wr <= !we_n;
                    at <= a;
                    cmd <= ACT;
                    sdram_ba <= a[22:21];
                    sdram_a <= a[20:10];
                end else if (ref_due != 0)
                    idle <= 1;
                else if (ld_req) begin
                    acc <= 1;
                    load <= 1;
                    ld_ack <= 1;        // (for one clock of clk's)
                    wr <= 1;
                    at <= ld_a;
                    cmd <= ACT;
                    sdram_ba <= ld_a[22:21];
                    sdram_a <= ld_a[20:10];
                end
            end
            3'd3: begin
                if (pic_w) begin
                    cmd <= WRITE;
                    sdram_ba <= PICTURES;
                    sdram_a <= {3'b100, col};
                    dout <= w_d[31:0];
                    drive <= 1;
                    w_take <= 1;
                    pic_w <= 0;
                end else if (r_req && !w_req && !idle) begin
                    pic_r <= 1;
                    r_take <= 1;
                    cmd <= ACT;
                    sdram_ba <= PICTURES;
                    sdram_a <= r_at[18:8];
                    col <= r_at[7:0];
                end
            end
            3'd4: begin
                ld_ack <= 0;
                if (acc) begin
                    cmd <= wr ? WRITE : READ;
                    sdram_ba <= at[22:21];
                    sdram_a <= {3'b100, at[9:2]};
                    if (!wr)
                        chip_low <= at[1];
                    else begin
                        sdram_dqm <= load ? (at[1] ? 4'b1100 : 4'b0011) : at[1] ? {2'b11, ds_n} : {ds_n, 2'b11};
                        dout <= load ? {ld_word, ld_word} : {d, d};
                        drive <= 1;
                    end
                end
            end
            3'd6:
                if (idle) begin
                    cmd <= REF;
                    ref_due <= ref_due - (ref_n != 10'(REFRESH));
                end else if (w_req && !pic_r) begin
                    pic_w <= 1;
                    cmd <= ACT;
                    sdram_ba <= PICTURES;
                    sdram_a <= w_at[18:8];
                    col <= w_at[7:0];
                end
            3'd0, 3'd1:
                if (pic_w) begin
                    cmd <= WRITE;
                    sdram_ba <= PICTURES;
                    sdram_a <= {3'b000, col};
                    dout <= c[0] ? w_d[63:32] : w_d[95:64];
                    drive <= 1;
                    col <= col + 1'b1;
                end
            default: ;
            endcase
            if (pic_r && (c == 3'd5 || c == 3'd6 || c == 3'd7)) begin
                cmd <= READ;
                sdram_ba <= PICTURES;
                sdram_a <= {c == 3'd7, 2'b00, col};
                col <= col + 1'b1;
                pic_p[0] <= 1;
                if (c == 3'd7)
                    pic_r <= 0;
            end
        end

        if (rst) begin
            ready <= 0;
            n <= 0;
            c <= 0;
            acc <= 0;
            idle <= 0;
            ref_n <= 0;
            ref_due <= 0;
            pic_r <= 0;
            pic_w <= 0;
            pic_p <= 0;
            ld_ack <= 0;
        end
    end
    logic [15:0] ld_word;               // (ld_d changes as ld_ack is seen)
    always_ff @(posedge clk2)
        if (c == 3'd2)
            ld_word <= ld_d;
endmodule

`default_nettype wire
