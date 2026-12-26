// The SDRAM (8 MB, 2K rows x 256 columns x 4 banks x 32 bits) for the Atari ST, on a clock
// twice as fast as the chipset's 32 MHz. The chipset may begin an access every eight of its
// clocks, always at the same one of them, so there are slots of 16 of ours:
//    0   the chipset's RAM access: ACT, then READ at 2 or WRITE at 4 (its data comes later)
//    3   one of: a word of the ROM (READ at 5), the loader's word (WRITE at 5), eight words
//        of 32 bits for the picture (at 6 to 13); each in another bank than the RAM
//    9   a refresh, if it is due; then there is nothing at 3 but the ROM
// All with precharge. What a READ brings is in dq_in three clocks later, which needs the
// chip's clock at about 315 degrees.
//
// Banks: 0 and 1 the ST's RAM, 4 MB; 2 the ROM; 3 the pictures. Words are big-endian: the
// one at the lower address is in the upper half of 32 bits.
`default_nettype none

module st_mem #(
    parameter int CLK2_HZ = 64_169_976
) (
    input  wire         clk,            // the chipset's
    input  wire         clk2,           // twice that, in step
    input  wire         rst,
    output logic        ready,

    // The chipset (on clk). An access begins as ras rises.
    input  wire         ras,
    input  wire         refresh,        // it is none, really
    input  wire         we,
    input  wire   [1:0] ds,             // a write's bytes, two clocks after ras
    input  wire  [22:1] a,
    input  wire  [15:0] d,
    output logic [15:0] q,              // three clocks after ras

    input  wire         rom,            // reads as long as it is high
    input  wire  [18:1] rom_a,
    output logic [15:0] rom_q,          // at most nine clocks after it rose

    // The loader (on clk2): held until ld_done. The RAM's banks only between the chipset's
    // accesses.
    input  wire         ld_req,
    input  wire  [22:1] ld_a,
    input  wire  [15:0] ld_d,
    output logic        ld_done,

    // The picture (on clk2): eight words from f_a on. f_take: that is what is done now, the
    // next may be asked for; f_n: a write's word, wanted a clock later in f_d; f_valid:
    // a read's words, one after the other.
    input  wire         f_req,
    input  wire         f_wr,
    input  wire  [20:5] f_a,
    output logic        f_take,
    output wire   [2:0] f_n,
    input  wire  [31:0] f_d,
    output logic        f_valid,
    output wire  [31:0] f_q,

    inout  wire  [31:0] sdram_dq,
    output logic [10:0] sdram_a,
    output logic  [1:0] sdram_ba,
    output logic  [3:0] sdram_dqm,
    output wire         sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n, sdram_cke
);
    localparam logic [3:0] NOP = 4'b1111, ACT = 4'b0011, READ = 4'b0101, WRITE = 4'b0100, PRE = 4'b0010, REF = 4'b0001, MODE = 4'b0000;
    localparam int INIT = CLK2_HZ / 5000;               // 200 us
    localparam int REFRESH = CLK2_HZ / 133_000;         // 7.5 us

    logic  [3:0] cmd = NOP;
    assign {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = cmd;
    assign sdram_cke = 1'b1;
    logic        drive = 0;
    logic [31:0] dout, dq_in;
    assign sdram_dq = drive ? dout : 32'hzzzzzzzz;
    always_ff @(posedge clk2)
        dq_in <= sdram_dq;
    assign f_q = dq_in;

    // Which of our edges is one of clk's, too
    logic        tog = 0, tog_r = 0, both = 0;
    always_ff @(posedge clk)
        tog <= !tog;
    always_ff @(posedge clk2) begin
        tog_r <= tog;
        both <= tog != tog_r;
    end

    logic  [3:0] c;                     // the slot's clock
    logic  [6:0] lost;                  // waiting for the chipset's next access
    logic        ras_r;
    wire         go = both && ras && !ras_r;
    logic        ram;                   // there is an access in this slot
    logic [22:1] at;
    logic  [9:0] ref_n;
    logic        ref_due;
    enum logic [2:0] {NONE, ROM, LOAD, PIC_R, PIC_W} two;
    logic        rom_r, rom_due;
    logic  [7:0] col;                   // the second one's
    logic [14:0] n;                     // since the reset
    logic [15:0] ld_word;
    logic        ld_low;
    logic  [1:0] ld_ba;
    assign f_n = c[2:0] - 3'd5;
    logic  [3:0] rd_p, rom_p, pic_p;    // READs on their way
    logic        rd_low, rom_low;
    wire         pic_cas = c >= 4'd6 && c <= 4'd13;

    always_ff @(posedge clk2) begin
        cmd <= NOP;
        drive <= 0;
        sdram_dqm <= 4'h0;
        ld_done <= 0;
        f_take <= 0;
        if (both)
            ras_r <= ras;
        // (its address is there with it)
        if (both) begin
            rom_r <= rom;
            if (rom && !rom_r)
                rom_due <= 1;
        end
        ref_n <= ref_n == 10'(REFRESH) ? 10'd0 : ref_n + 1'b1;
        if (ref_n == 10'(REFRESH))
            ref_due <= 1;

        rd_p <= {rd_p[2:0], 1'b0};
        rom_p <= {rom_p[2:0], 1'b0};
        pic_p <= {pic_p[2:0], 1'b0};
        f_valid <= pic_p[2];
        if (rd_p[3])
            q <= rd_low ? dq_in[15:0] : dq_in[31:16];
        if (rom_p[3])
            rom_q <= rom_low ? dq_in[15:0] : dq_in[31:16];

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
            c <= 0;
            lost <= 0;
        end else begin
            c <= c + 1'b1;
            // An access at another time than expected, after a reset of the chipset: it is
            // lost, and the slots begin with the next one (or without, after a while)
            if (go && c != 0)
                lost <= '1;
            if (c == 0 && lost != 0) begin
                lost <= lost - 1'b1;
                c <= 0;
                if (go) begin
                    lost <= 0;
                    c <= 4'd1;
                end else if (lost == 7'd1)
                    c <= 4'd1;
            end

            // The chipset
            if (c == 0) begin
                ram <= go && !refresh;
                at <= a;
                if (go && !refresh) begin
                    cmd <= ACT;
                    sdram_ba <= a[22:21];
                    sdram_a <= a[20:10];
                end
            end
            if (c == 4'd2 && ram && !we) begin
                cmd <= READ;
                sdram_ba <= at[22:21];
                sdram_a <= {3'b100, at[9:2]};
                rd_p[0] <= 1;
                rd_low <= at[1];
            end
            if (c == 4'd4 && ram && we) begin
                cmd <= WRITE;
                sdram_ba <= at[22:21];
                sdram_a <= {3'b100, at[9:2]};
                sdram_dqm <= at[1] ? {2'b11, ~ds} : {~ds, 2'b11};
                dout <= {d, d};
                drive <= 1;
            end

            // The others
            if (c == 4'd3) begin
                two <= NONE;
                if (rom_due) begin
                    two <= ROM;
                    rom_due <= 0;
                    cmd <= ACT;
                    sdram_ba <= 2'd2;
                    sdram_a <= {2'b00, rom_a[18:10]};
                    col <= rom_a[9:2];
                    rom_low <= rom_a[1];
                end else if (ref_due)
                    ;
                else if (ld_req && !ld_done && (ld_a[22] || !ram)) begin
                    two <= LOAD;
                    cmd <= ACT;
                    sdram_ba <= ld_a[22:21];
                    sdram_a <= ld_a[20:10];
                    col <= ld_a[9:2];
                    ld_low <= ld_a[1];
                    ld_ba <= ld_a[22:21];
                    ld_word <= ld_d;
                    ld_done <= 1;
                end else if (f_req) begin
                    two <= f_wr ? PIC_W : PIC_R;
                    cmd <= ACT;
                    sdram_ba <= 2'd3;
                    sdram_a <= f_a[20:10];
                    col <= {f_a[9:5], 3'd0};
                    f_take <= 1;
                end
            end
            if (c == 4'd5 && two == ROM) begin
                cmd <= READ;
                sdram_ba <= 2'd2;
                sdram_a <= {3'b100, col};
                rom_p[0] <= 1;
            end
            if (c == 4'd5 && two == LOAD) begin
                cmd <= WRITE;
                sdram_ba <= ld_ba;
                sdram_a <= {3'b100, col};
                sdram_dqm <= ld_low ? 4'b1100 : 4'b0011;
                dout <= {ld_word, ld_word};
                drive <= 1;
            end
            if (pic_cas && (two == PIC_R || two == PIC_W)) begin
                cmd <= two == PIC_W ? WRITE : READ;
                sdram_ba <= 2'd3;
                sdram_a <= {c == 4'd13, 2'b00, col};
                col[2:0] <= col[2:0] + 1'b1;
                dout <= f_d;
                drive <= two == PIC_W;
                pic_p[0] <= two == PIC_R;
            end
            if (c == 4'd9 && ref_due && (two == NONE)) begin
                cmd <= REF;
                ref_due <= 0;
            end
        end

        if (rst) begin
            ready <= 0;
            n <= 0;
            c <= 0;
            lost <= 0;
            ref_n <= 0;
            ref_due <= 0;
            two <= NONE;
            ram <= 0;
            rom_due <= 0;
            rom_r <= 0;
            ras_r <= 0;
            rd_p <= 0;
            rom_p <= 0;
            pic_p <= 0;
        end
    end
endmodule

`default_nettype wire
