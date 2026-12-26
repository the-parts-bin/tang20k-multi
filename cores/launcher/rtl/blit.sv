// The menu's 2D engine: rectangles filled, copied and blended in SDRAM, a
// pixel a clock. The destination is RGB565; the source
//   0  one colour
//   1  RGB565
//   2  A8: coverage for the one colour (text, rounded corners, shadows)
//   3  ARGB4444
// each times a constant alpha.
//
// Registers (reg, through a FIFO of 511 words, in order):
//   0  SRC     byte offset in SDRAM (even, unless A8)
//   1  STRIDE  bytes from row to row: [15:0] destination, [31:16] source; signed
//   2  COLOR   [15:0] RGB565, [24:16] alpha, 0..256
//   3  DST     byte offset, even
//   4  GO      [10:0] width, [26:16] height, [30:29] the source's kind; starts
// All keep their values, so a glyph of a line of text is three writes.
//
// Memory goes in 64-byte lines through the SDRAM controller's engine port
// (sdram_ctrl.v), which comes after the CPU's and the picture's. A row is
// done in pieces that end where a destination line does: the source's one or
// two lines are read (two are kept), then the destination's if anything
// shines through, then the piece goes through the pipeline into one of two
// write buffers, which is written, with byte masks, while the next piece is
// worked on. Nothing is read while a write waits, so rows may share lines.
//
// The source must not overlap the destination, except where the destination
// is 128 bytes or more before it. What the CPU has written must have left its
// cache (cbo.clean), and it must not hold what is drawn over.
`default_nettype none

module blit (
    input  wire         clk,            // the CPU's, half of sys_clk and in step with it
    input  wire         rst,

    input  wire         we,             // not while full
    input  wire   [2:0] sel,
    input  wire  [31:0] wdata,
    output wire         full,
    output wire         busy,           // until all is in SDRAM
    output wire   [8:0] used,

    input  wire         sys_clk,
    output logic        eng_req_toggle,
    output logic        eng_write,
    output logic [16:0] eng_addr,       // byte offset [22:6]
    input  wire         eng_ack_toggle,
    output logic [63:0] eng_rdata,
    output logic  [7:0] eng_rmask,
    input  wire         vr_write,
    input  wire         x_eng,
    input  wire   [9:0] vr_addr,
    input  wire  [63:0] vr_write_data
);
    localparam [1:0] SOLID = 2'd0, RGB = 2'd1, A8 = 2'd2;

    // ---------------------------------------------------------------------
    // The FIFO

    logic [34:0] fifo [0:511];
    logic [34:0] fifo_q;
    logic  [8:0] wp, rp;
    logic        fifo_valid;            // fifo_q is the word at rp
    wire         pop;
    wire   [8:0] rp_next = rp + 9'(pop);
    assign used = wp - rp;
    assign full = used == 9'd511;
    always_ff @(posedge clk) begin
        if (we)
            fifo[wp] <= {sel, wdata};
        fifo_q <= fifo[rp_next];
        rp <= rp_next;
        // (the word written this clock can't be read in it)
        fifo_valid <= rp_next != wp;
        if (we)
            wp <= wp + 1'b1;
        if (rst) begin
            wp <= 0;
            rp <= 0;
            fifo_valid <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The buffers

    logic [63:0] sbuf [0:15];           // the source's lines, by address bit 6
    logic [63:0] dbuf [0:7];
    logic        rd_dst, rd_bank;       // where the line being read goes
    always_ff @(posedge sys_clk)
        if (vr_write && x_eng) begin
            if (rd_dst)
                dbuf[vr_addr[2:0]] <= vr_write_data;
            else
                sbuf[{rd_bank, vr_addr[2:0]}] <= vr_write_data;
        end

    logic [15:0] wbuf0 [0:15], wbuf1 [0:15], wbuf2 [0:15], wbuf3 [0:15];
    logic [31:0] wmask [0:1];           // a bit a pixel
    logic [16:0] waddr [0:1];
    logic  [1:0] wfull;
    logic        wf, wd;                // being filled, to be written next
    wire   [4:0] wmask_i = {vr_addr[2:0], 2'b00};
    wire   [3:0] wmask_q = wmask[wd][wmask_i +: 4];
    always_ff @(posedge sys_clk) begin
        eng_rdata <= {wbuf3[{wd, vr_addr[2:0]}], wbuf2[{wd, vr_addr[2:0]}],
                      wbuf1[{wd, vr_addr[2:0]}], wbuf0[{wd, vr_addr[2:0]}]};
        eng_rmask <= {{2{wmask_q[3]}}, {2{wmask_q[2]}}, {2{wmask_q[1]}}, {2{wmask_q[0]}}};
    end

    logic ack_q;
    always_ff @(posedge clk)
        ack_q <= eng_ack_toggle;
    wire  pending = eng_req_toggle != ack_q;
    logic port_wr;                      // the request under way is a write

    // ---------------------------------------------------------------------
    // Pieces

    typedef enum logic [3:0] { IDLE, SPLIT, LAST, SRC0, SRC1, DST, ROOM, RUN, FLUSH, READ } state_t;
    state_t state, ret;

    logic [22:0] r_src, r_dst;
    logic [15:0] r_sstride, r_dstride, r_color;
    logic  [8:0] r_alpha;

    logic  [1:0] kind;
    logic        blend;
    logic [10:0] width, left, rows;
    logic [22:0] d, s, drow, srow, slast;
    logic  [5:0] n, i;                  // the piece's pixels, 1..32
    logic  [1:0] flush;
    logic [16:0] stag [0:1];
    logic  [1:0] svalid;

    assign pop  = state == IDLE && fifo_valid;
    assign busy = used != 0 || state != IDLE || wfull != 0;

    wire   [5:0] room = 6'd32 - {1'b0, d[5:1]};
    wire  [22:0] srun = kind == A8 ? 23'(n) : {16'd0, n, 1'b0};
    wire  [22:0] want = state == SRC0 ? s : slast;
    wire         hit  = svalid[want[6]] && stag[want[6]] == want[22:6];
    wire         port_free = !pending && wfull == 0;

    always_ff @(posedge clk) begin
        // Writes go first
        if (!pending) begin
            if (port_wr) begin
                port_wr <= 0;
                wfull[wd] <= 0;
                wmask[wd] <= 0;
                wd <= !wd;
            end else if (wfull[wd] && state != READ) begin
                port_wr <= 1;
                eng_req_toggle <= !eng_req_toggle;
                eng_write <= 1;
                eng_addr <= waddr[wd];
            end
        end

        case (state)
            IDLE: if (fifo_valid)
                case (fifo_q[34:32])
                    3'd0: r_src <= fifo_q[22:0];
                    3'd1: {r_sstride, r_dstride} <= fifo_q[31:0];
                    3'd2: {r_alpha, r_color} <= fifo_q[24:0];
                    3'd3: r_dst <= fifo_q[22:0];
                    3'd4: begin
                        kind <= fifo_q[30:29];
                        blend <= fifo_q[30] || r_alpha != 9'd256;
                        width <= fifo_q[10:0];
                        left <= fifo_q[10:0];
                        rows <= fifo_q[26:16];
                        {d, drow} <= {2{r_dst}};
                        {s, srow} <= {2{r_src}};
                        svalid <= 0;
                        if (fifo_q[10:0] != 0 && fifo_q[26:16] != 0)
                            state <= SPLIT;
                    end
                    default: ;
                endcase
            SPLIT: begin
                n <= left < 11'(room) ? left[5:0] : room;
                state <= LAST;
            end
            LAST: begin
                slast <= s + srun - 1'b1;
                state <= kind == SOLID ? DST : SRC0;
            end
            SRC0, SRC1:
                if (hit)
                    state <= state == SRC0 ? SRC1 : DST;
                else if (port_free) begin
                    eng_req_toggle <= !eng_req_toggle;
                    eng_write <= 0;
                    eng_addr <= want[22:6];
                    rd_dst <= 0;
                    rd_bank <= want[6];
                    stag[want[6]] <= want[22:6];
                    svalid[want[6]] <= 1;
                    ret <= state;
                    state <= READ;
                end
            DST:
                if (!blend)
                    state <= ROOM;
                else if (port_free) begin
                    eng_req_toggle <= !eng_req_toggle;
                    eng_write <= 0;
                    eng_addr <= d[22:6];
                    rd_dst <= 1;
                    ret <= ROOM;
                    state <= READ;
                end
            READ: if (!pending)
                state <= ret;
            ROOM: if (!wfull[wf]) begin
                waddr[wf] <= d[22:6];
                i <= 0;
                state <= RUN;
            end
            RUN: begin
                i <= i + 1'b1;
                flush <= 2'd2;
                if (i + 1'b1 == n)
                    state <= FLUSH;
            end
            FLUSH: begin
                flush <= flush - 1'b1;
                if (flush == 0) begin
                    wfull[wf] <= 1;
                    wf <= !wf;
                    left <= left - 11'(n);
                    d <= d + {16'd0, n, 1'b0};
                    s <= s + srun;
                    state <= SPLIT;
                    if (left == 11'(n)) begin
                        left <= width;
                        d <= drow + {{7{r_dstride[15]}}, r_dstride};
                        drow <= drow + {{7{r_dstride[15]}}, r_dstride};
                        s <= srow + {{7{r_sstride[15]}}, r_sstride};
                        srow <= srow + {{7{r_sstride[15]}}, r_sstride};
                        rows <= rows - 1'b1;
                        if (rows == 11'd1)
                            state <= IDLE;
                    end
                end
            end
            default: state <= IDLE;
        endcase

        if (v3)
            wmask[wf][p3] <= 1;

        if (rst) begin
            state <= IDLE;
            eng_req_toggle <= 0;
            port_wr <= 0;
            wfull <= 0;
            wmask[0] <= 0;
            wmask[1] <= 0;
            wf <= 0;
            wd <= 0;
            svalid <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Pixels: fetched; colour and alpha; multiplied; added and stored

    wire   [6:0] sa = kind == A8 ? s[6:0] + 7'(i) : s[6:0] + {i, 1'b0};
    wire  [63:0] sw = sbuf[sa[6:3]];
    wire   [4:0] da = d[5:1] + i[4:0];
    wire  [63:0] dw = dbuf[da[4:2]];

    logic        v1, v2, v3;
    logic  [4:0] p1, p2, p3;
    logic [15:0] s1, d1, d2, d3;
    logic  [7:0] m1;
    always_ff @(posedge clk) begin
        v1 <= state == RUN;
        p1 <= da;
        s1 <= sw[{sa[2:1], 4'd0} +: 16];
        m1 <= sw[{sa[2:0], 3'd0} +: 8];
        d1 <= dw[{da[1:0], 4'd0} +: 16];
        if (rst)
            v1 <= 0;
    end

    logic [15:0] c1;
    logic  [7:0] a1;
    always_comb begin
        c1 = kind[0] ? s1 : r_color;
        a1 = 8'hff;
        if (kind == A8)
            a1 = m1;
        else if (kind == 2'd3) begin
            c1 = {s1[11:8], s1[11], s1[7:4], s1[7:6], s1[3:0], s1[3]};
            a1 = {2{s1[15:12]}};
        end
    end
    // (0..255 to 0..256)
    wire  [17:0] am = 18'({1'b0, a1} + 9'(a1[7])) * 18'(r_alpha);

    logic [15:0] c2;
    logic  [8:0] a2;
    always_ff @(posedge clk) begin
        v2 <= v1;
        p2 <= p1;
        d2 <= d1;
        c2 <= c1;
        a2 <= am[16:8];
        if (rst)
            v2 <= 0;
    end

    function automatic logic signed [16:0] part(input logic [5:0] c, input logic [5:0] b, input logic [8:0] a);
        logic signed [6:0] diff;
        diff = $signed({1'b0, c}) - $signed({1'b0, b});
        part = 17'(diff * $signed({1'b0, a}));
    endfunction
    function automatic logic [5:0] sum(input logic [5:0] b, input logic signed [16:0] p);
        logic signed [16:0] t;
        t = p + 17'sd128;
        sum = b + t[13:8];
    endfunction

    logic signed [16:0] mr, mg, mb;
    always_ff @(posedge clk) begin
        v3 <= v2;
        p3 <= p2;
        d3 <= blend ? d2 : c2;
        mr <= part({1'b0, c2[15:11]}, {1'b0, d2[15:11]}, blend ? a2 : 9'd0);
        mg <= part(c2[10:5], d2[10:5], blend ? a2 : 9'd0);
        mb <= part({1'b0, c2[4:0]}, {1'b0, d2[4:0]}, blend ? a2 : 9'd0);
        if (rst)
            v3 <= 0;
    end

    wire   [5:0] or_ = sum({1'b0, d3[15:11]}, mr), og = sum(d3[10:5], mg), ob = sum({1'b0, d3[4:0]}, mb);
    wire  [15:0] o = {or_[4:0], og, ob[4:0]};
    always_ff @(posedge clk) begin
        if (v3 && p3[1:0] == 2'd0) wbuf0[{wf, p3[4:2]}] <= o;
        if (v3 && p3[1:0] == 2'd1) wbuf1[{wf, p3[4:2]}] <= o;
        if (v3 && p3[1:0] == 2'd2) wbuf2[{wf, p3[4:2]}] <= o;
        if (v3 && p3[1:0] == 2'd3) wbuf3[{wf, p3[4:2]}] <= o;
    end
endmodule

`default_nettype wire
