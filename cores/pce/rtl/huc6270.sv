// The HuC6270, the video display controller: the background from tiles, 64 sprites, its
// video memory's way to the processor and the two DMAs. Written from the published
// descriptions of its registers and timing.
//
// The video memory is in the SDRAM: one access of 32 bits in each slot of three clocks (see
// pce_mem.sv), which is far more than the chip had, so they aren't at the times when the
// chip did them, but always before they are needed. First the background's, then the
// processor's, the sprites', the DMAs'.
//
// A line starts with hs, a clock long, from the colour encoder, and has the widths that the
// registers say from then on: sync, HDS, display, the rest.
`default_nettype none

module huc6270 (
    input  wire         clk,
    input  wire         rst,
    input  wire         cen,            // a dot; at least two clocks apart
    input  wire         hs,             // a line starts,
    input  wire         vs,             // and with it a frame

    input  wire         ce,             // the end of the processor's cycle
    input  wire         rd,             // (selected)
    input  wire         wr,
    input  wire   [1:0] a,
    input  wire   [7:0] d,
    output logic  [7:0] q,
    output wire         hold,           // not yet
    output wire         irq,

    input  wire         slot,           // clock 1 of a slot: the time to ask
    input  wire         v_ok,
    output logic        v_rd,
    output logic        v_wr,
    output logic [15:0] v_a,
    output logic [15:0] v_d,
    input  wire  [31:0] v_q,

    output logic        de,             // pix is a dot of the picture, for a clock
    output logic  [8:0] pix             // {sprite, palette, colour}
);
    // ---------------------------------------------------------------------
    // Registers

    logic  [4:0] ar;
    logic [15:0] mawr, marr, cr, dcr, sour, desr, lenr, satb;
    logic  [9:0] rcr, bxr;
    logic  [8:0] byr, vdw;
    logic  [2:0] mwr;                   // the map's size
    logic  [4:0] hsw, vsw;
    logic  [6:0] hds, hdw;
    logic  [7:0] vds;
    logic  [7:0] lo;                    // VWR's lower byte
    logic [15:0] rbuf;
    logic        wb_v, rb_v;            // the processor's write and read, not done yet
    logic [15:0] wb_a, wb_d;
    logic        f_cr, f_or, f_rr, f_ds, f_dv, f_vd;

    wire         vreg = a[1] && (ar == 5'd2 || ar == 5'd1);
    assign hold = (rd || wr) && vreg && (wb_v || rb_v);
    assign irq = f_cr || f_or || f_rr || f_ds || f_dv || f_vd;
    always_comb
        case (a)
        2'd0: q = {1'b0, wb_v || rb_v, f_vd, f_dv, f_ds, f_rr, f_or, f_cr};
        2'd2: q = rbuf[7:0];
        2'd3: q = rbuf[15:8];
        default: q = 8'h00;
        endcase

    logic [15:0] inc;
    always_comb
        case (cr[12:11])
        2'd0: inc = 16'd1; 2'd1: inc = 16'd32; 2'd2: inc = 16'd64; default: inc = 16'd128;
        endcase

    // ---------------------------------------------------------------------
    // Where the beam is

    typedef enum logic [1:0] {SYNC, START, SHOW, REST} part_t;
    part_t       hst, vst;
    logic  [2:0] dot;
    logic  [6:0] hc;
    logic  [8:0] vc;
    logic        shown;                 // this line's display is over
    logic        first;                 // the picture's first line
    logic        burst;                 // the frame started with nothing switched on
    wire         char_end = cen && dot == 3'd7;
    wire         show_go = char_end && hst == START && hc == 0;     // the display starts,
    wire         show_end = (char_end && hst == SHOW && hc == 0) || (hs && !shown); // it is over
    wire         bg_go = (char_end && hst == SYNC && hc == 0 && hds < 7'd2) || (char_end && hst == START && hc == 7'd2);
    wire         on = vst == SHOW;                                  // a line with a picture
    wire         next_first = vst == START && vc == 0;
    wire         next_on = next_first || (on && vc != 0);
    wire         vblank = hs && on && (vc == 0 || vs);
    always_ff @(posedge clk) begin
        if (cen) begin
            dot <= dot + 1'b1;
            if (dot == 3'd7) begin
                hc <= hc - 1'b1;
                if (hc == 0)
                    case (hst)
                    SYNC:  begin hst <= START; hc <= hds; end
                    START: begin hst <= SHOW; hc <= hdw; end
                    SHOW:  begin hst <= REST; shown <= 1; end
                    default: ;
                    endcase
            end
        end
        if (hs) begin
            dot <= 0;
            hst <= SYNC;
            hc <= {2'd0, hsw};
            shown <= 0;
            vc <= vc - 1'b1;
            first <= vst == START && vc == 0;
            if (vc == 0)
                case (vst)
                SYNC:  begin vst <= START; vc <= {1'b0, vds} + 1'b1; end
                START: begin vst <= SHOW; vc <= vdw; end
                default: vst <= REST;
                endcase
            if (vs) begin
                vst <= SYNC;
                vc <= {4'd0, vsw};
                burst <= cr[7:6] == 0;
            end
        end
        if (rst) begin
            hst <= SYNC;
            vst <= REST;
            shown <= 1;
        end
    end

    // The raster counter: 64 is the first line. It changes as the line before ends.
    logic  [9:0] rc;
    wire   [9:0] rc_n = next_first ? 10'd64 : rc + 1'b1;
    always_ff @(posedge clk)
        if (show_end)
            rc <= rc_n;

    // ---------------------------------------------------------------------
    // Who gets the video memory

    typedef enum logic [2:0] {NONE, BAT, CG, CPU, SPR, SAT, DMA} who_t;
    who_t        who, tag;              // tag: whose data comes
    wire         got = slot && tag != NONE;
    logic        bat_want, cg_want, sp_want, sat_want;
    logic [15:0] bat_a, cg_a, sp_a, sat_a;
    logic        dma_on, dma_have, dma_tick;
    wire         dma_may = dma_on && dma_tick && (!on || burst);
    logic [15:0] dma_d;
    always_comb begin
        who = NONE;
        v_wr = 0;
        v_a = bat_a;
        v_d = wb_d;
        if (bat_want)
            who = BAT;
        else if (cg_want) begin
            who = CG;
            v_a = cg_a;
        end else if (wb_v) begin
            who = CPU;
            v_wr = 1;
            v_a = wb_a;
        end else if (rb_v && tag != CPU) begin
            who = CPU;
            v_a = marr;
        end else if (sp_want) begin
            who = SPR;
            v_a = sp_a;
        end else if (sat_want) begin
            who = SAT;
            v_a = sat_a;
        end else if (dma_may && tag != DMA) begin
            who = DMA;
            v_wr = dma_have;
            v_a = dma_have ? desr : sour;
            v_d = dma_d;
        end
        v_rd = who != NONE && !v_wr;
    end
    wire         grant = slot && v_ok;
    // The half that a word is in, of what comes now
    logic        half;
    wire  [15:0] vw = half ? v_q[31:16] : v_q[15:0];
    always_ff @(posedge clk) begin
        if (slot) begin
            tag <= v_ok && !v_wr ? who : NONE;
            half <= v_a[3];
        end
        if (rst)
            tag <= NONE;
    end

    // ---------------------------------------------------------------------
    // The processor's side, the DMAs and the interrupts

    logic        sat_due, sat_on;
    logic  [7:0] sat_n;
    logic        sat_wait;
    logic  [1:0] tick;
    logic        coll, over;            // from the sprites
    assign sat_a = satb + {8'd0, sat_n};
    assign sat_want = sat_on && !sat_wait && dma_tick;
    logic        sat_we;
    logic  [7:0] sat_wa;
    logic [15:0] sat_wd;
    always_ff @(posedge clk) begin
        sat_we <= 0;
        // A DMA moves a word in four dots (a read and a write in eight)
        if (cen) begin
            tick <= tick + 1'b1;
            if (&tick)
                dma_tick <= 1;
        end
        if (grant && (who == SAT || who == DMA))
            dma_tick <= 0;

        if (grant && who == CPU && v_wr)
            wb_v <= 0;
        if (got && tag == CPU) begin
            rbuf <= vw;
            rb_v <= 0;
        end

        // The sprites' table
        if (vblank && (sat_due || dcr[4])) begin
            sat_due <= 0;
            sat_on <= 1;
            sat_n <= 0;
            sat_wait <= 0;
        end
        if (grant && who == SAT)
            sat_wait <= 1;
        if (got && tag == SAT) begin
            sat_wait <= 0;
            sat_we <= 1;
            sat_wa <= sat_n;
            sat_wd <= vw;
            sat_n <= sat_n + 1'b1;
            if (&sat_n) begin
                sat_on <= 0;
                if (dcr[0])
                    f_ds <= 1;
            end
        end

        // From video memory to video memory
        if (got && tag == DMA) begin
            dma_d <= vw;
            dma_have <= 1;
        end
        if (grant && who == DMA && v_wr) begin
            dma_have <= 0;
            sour <= dcr[2] ? sour - 1'b1 : sour + 1'b1;
            desr <= dcr[3] ? desr - 1'b1 : desr + 1'b1;
            lenr <= lenr - 1'b1;
            if (lenr == 0) begin
                dma_on <= 0;
                if (dcr[1])
                    f_dv <= 1;
            end
        end

        if (ce && rd && a == 2'd0)
            {f_cr, f_or, f_rr, f_ds, f_dv, f_vd} <= 0;
        if (vblank && cr[3])
            f_vd <= 1;
        if (show_end && rc_n == rcr && cr[2])
            f_rr <= 1;
        if (coll && cr[0])
            f_cr <= 1;
        if (over && cr[1])
            f_or <= 1;

        if (ce && rd && a == 2'd3 && ar == 5'd2) begin
            marr <= marr + inc;
            rb_v <= 1;
        end
        if (ce && wr)
            case (a)
            2'd0: ar <= d[4:0];
            2'd2:
                case (ar)
                5'h00: mawr[7:0] <= d;
                5'h01: marr[7:0] <= d;
                5'h02: lo <= d;
                5'h05: cr[7:0] <= d;
                5'h06: rcr[7:0] <= d;
                5'h07: bxr[7:0] <= d;
                5'h08: byr[7:0] <= d;
                5'h09: mwr <= d[6:4];
                5'h0a: hsw <= d[4:0];
                5'h0b: hdw <= d[6:0];
                5'h0c: vsw <= d[4:0];
                5'h0d: vdw[7:0] <= d;
                5'h0f: dcr[7:0] <= d;
                5'h10: sour[7:0] <= d;
                5'h11: desr[7:0] <= d;
                5'h12: lenr[7:0] <= d;
                5'h13: satb[7:0] <= d;
                default: ;
                endcase
            2'd3:
                case (ar)
                5'h00: mawr[15:8] <= d;
                5'h01: begin marr[15:8] <= d; rb_v <= 1; end
                5'h02: begin
                    wb_v <= 1;
                    wb_a <= mawr;
                    wb_d <= {d, lo};
                    mawr <= mawr + inc;
                end
                5'h05: cr[15:8] <= d;
                5'h06: rcr[9:8] <= d[1:0];
                5'h07: bxr[9:8] <= d[1:0];
                5'h08: byr[8] <= d[0];
                5'h0a: hds <= d[6:0];
                5'h0c: vds <= d;
                5'h0d: vdw[8] <= d[0];
                5'h10: sour[15:8] <= d;
                5'h11: desr[15:8] <= d;
                5'h12: begin lenr[15:8] <= d; dma_on <= 1; dma_have <= 0; end
                5'h13: begin satb[15:8] <= d; sat_due <= 1; end
                default: ;
                endcase
            default: ;
            endcase
        if (rst) begin
            ar <= 0;
            cr <= 0;
            dcr <= 0;
            rcr <= 0;
            bxr <= 0;
            byr <= 0;
            mwr <= 0;
            hsw <= 5'd2;
            hds <= 7'd2;
            hdw <= 7'd31;
            vsw <= 5'd2;
            vds <= 8'd15;
            vdw <= 9'd239;
            wb_v <= 0;
            rb_v <= 0;
            sat_due <= 0;
            sat_on <= 0;
            sat_wait <= 0;
            dma_on <= 0;
            dma_have <= 0;
            dma_tick <= 0;
            {f_cr, f_or, f_rr, f_ds, f_dv, f_vd} <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The background. Tiles go from the memory to nxt and from there, at their edges, to cur;
    // a line's first goes to cur at once: with fine scrolling the second can be due a dot later.
    // So does one that comes too late, after a write to the scroll registers just before the line:
    // a few dots are wrong, but not the tiles after it.

    logic  [8:0] by;                    // the map's line
    logic        bg_on, sp_on;          // for this line
    logic  [6:0] col;                   // the next tile's
    logic  [2:0] fine;
    logic        bf_on;
    enum logic [1:0] {B_ASK, B_WAIT, C_ASK, C_WAIT} bf;
    // A write to the scroll registers counts for the line until its display starts, though
    // its first tiles are on their way by then: they are asked for again
    logic        early, drop;           // before the display; what comes next is not wanted any more
    wire         w_x = ce && wr && a[1] && ar == 5'h07, w_y = ce && wr && a[1] && ar == 5'h08;
    wire   [9:0] nx = a[0] ? {d[1:0], bxr[7:0]} : {bxr[9:8], d};
    wire   [8:0] ny = a[0] ? {d[0], byr[7:0]} : {byr[8], d};
    // The vertical one counts for the line up to four dots into its display, and the first byte
    // decides for the second. (R-Type, Bravoman and Ordyne write it as the display starts, an
    // interrupt's few dots sooner or later: with one of the two bytes on the other side of the
    // limit, the picture jumps by a line. Of the cards at hand none has its first byte between dots
    // 1 and 5.)
    logic        y_this, y_half;        // a write counts for this line; the second byte is still to come
    wire         in_time = early || (hst == SHOW && hc == hdw && !dot[2] && !shown);
    wire         this_y = a[0] ? y_this : in_time;
    always_ff @(posedge clk) begin
        if (bg_go && on)
            y_this <= 1;
        else if (!in_time && hst == SHOW && !y_half)
            y_this <= 0;
        if (w_y) begin
            y_half <= !a[0];
            if (!a[0])
                y_this <= in_time;
        end
        if (hs)
            y_half <= 0;
        if (rst) begin
            y_this <= 0;
            y_half <= 0;
        end
    end
    wire   [8:0] ny1 = ny + 9'(this_y && !first);
    wire         again = early && ((w_x && nx != bxr) || (w_y && ny1 != by));
    logic [15:0] entry;
    logic [31:0] nxt, cur;
    logic  [3:0] nxt_pal, cur_pal;
    logic        nxt_v, lead;           // lead: the tile that comes is due already, or the line's first
    logic  [2:0] pos;
    wire         tile_take = cen && hst == SHOW && pos == 3'd7;
    wire   [5:0] row = {mwr[2] && by[8], by[7:3]};
    always_comb
        case (mwr[1:0])
        2'd0: bat_a = {5'd0, row, col[4:0]};
        2'd1: bat_a = {4'd0, row, col[5:0]};
        default: bat_a = {3'd0, row, col};
        endcase
    assign bat_want = bf_on && bf == B_ASK;
    assign cg_want = bf_on && bf == C_ASK && !nxt_v;
    assign cg_a = {entry[11:0], 1'b0, by[2:0]};
    always_ff @(posedge clk) begin
        if (tile_take) begin
            cur <= nxt;
            cur_pal <= nxt_pal;
            nxt_v <= 0;
            if (!nxt_v && bf_on)
                lead <= 1;
        end
        if (show_go)
            pos <= fine;
        else if (cen && hst == SHOW)
            pos <= pos + 1'b1;
        if (grant && who == BAT)
            bf <= B_WAIT;
        if (slot)
            drop <= 0;
        if (got && tag == BAT && !drop) begin
            entry <= vw;
            bf <= C_ASK;
        end
        if (grant && who == CG)
            bf <= C_WAIT;
        if (got && tag == CG && !drop) begin
            if (lead || (tile_take && !nxt_v)) begin
                cur <= v_q;
                cur_pal <= entry[15:12];
            end else begin
                nxt <= v_q;
                nxt_pal <= entry[15:12];
                nxt_v <= 1;
            end
            lead <= 0;
            col <= col + 1'b1;
            bf <= B_ASK;
        end
        if (show_end)
            bf_on <= 0;
        if (bg_go && on) begin
            by <= first ? byr : by + 1'b1;
            col <= bxr[9:3];
            fine <= bxr[2:0];
            bg_on <= cr[7];
            sp_on <= cr[6];
            bf_on <= cr[7];
            bf <= B_ASK;
            nxt_v <= 0;
            lead <= 1;
        end
        if (show_go || hs)
            early <= 0;
        else if (bg_go && on)
            early <= 1;
        // (a write to it counts at once, and one more is added for the next line)
        if (w_y)
            by <= ny1;
        if (early && w_x)
            fine <= nx[2:0];
        if (again) begin
            col <= w_x ? nx[9:3] : bxr[9:3];
            bf <= B_ASK;
            nxt_v <= 0;
            lead <= 1;
            drop <= slot ? grant && (who == BAT || who == CG) : drop || bf == B_WAIT || bf == C_WAIT;
        end
        if (rst)
            bf_on <= 0;
    end
    wire   [2:0] b = ~pos;
    wire   [3:0] bg = {cur[{2'd3, b}], cur[{2'd2, b}], cur[{2'd1, b}], cur[{2'd0, b}]} & {4{bg_on}};

    // ---------------------------------------------------------------------
    // The sprites' table, a copy of the video memory's

    logic [15:0] sat [0:255] /* synthesis syn_ramstyle="block_ram" */;
    logic  [7:0] s_a;
    logic [15:0] s_q;
    always_ff @(posedge clk) begin
        if (sat_we)
            sat[sat_wa] <= sat_wd;
        s_q <= sat[s_a];
    end

    // While a line is shown, those of the next are looked for: up to 16 cells of 16 dots
    enum logic [2:0] {E_OFF, E_Y, E_ATTR, E_TEST, E_X, E_PAT, E_PUT, E_PUT2} ev;
    logic  [5:0] sn;                    // the sprite
    logic  [9:0] sl;                    // the line to be drawn
    logic  [9:0] sy;
    logic  [3:0] s_pal;
    logic        s_front, s_wide, s_hf;
    logic  [1:0] s_tall;                // which bits of the code the line gives
    logic  [5:0] s_row;                 // in the sprite, turned over if it is to be
    logic  [9:0] s_x, s_code;
    logic  [4:0] cells;
    logic        put, right;
    wire   [9:0] rel = sl - sy;
    wire   [5:0] tall = {s_q[13], s_q[13] | s_q[12], 4'hf};     // its height - 1
    logic  [9:0] code;                  // with the bits that size and line give
    always_comb begin
        code = s_code;
        if (s_wide)
            code[0] = right ^ s_hf;
        code[2:1] = s_row[5:4];
        s_a = {sn, ev == E_ATTR ? 2'd3 : ev == E_TEST ? 2'd1 : ev == E_X ? 2'd2 : 2'd0};
    end

    // {x, code, row, palette, in front, turned, sprite 0}
    logic [30:0] list [0:15] /* synthesis syn_ramstyle="distributed_ram" */;
    logic  [3:0] ln;
    wire  [30:0] lq = list[ln];
    always_ff @(posedge clk)
        if (put)
            list[cells[3:0]] <= {s_x + (right ? 10'd16 : 10'd0), code, s_row[3:0], s_pal, s_front, s_hf, sn == 0};

    assign put = (ev == E_PUT || ev == E_PUT2) && !cells[4];
    assign right = ev == E_PUT2;
    always_ff @(posedge clk) begin
        over <= 0;
        case (ev)
        E_Y:                            // (the table's y is on its way)
            ev <= E_ATTR;
        E_ATTR: begin
            sy <= s_q[9:0];
            ev <= E_TEST;
        end
        E_TEST: begin
            s_pal <= s_q[3:0];
            s_front <= s_q[7];
            s_wide <= s_q[8];
            s_hf <= s_q[11];
            s_tall <= tall[5:4];
            s_row <= s_q[15] ? tall - rel[5:0] : rel[5:0];
            if (rel <= {4'd0, tall})
                ev <= E_X;
            else begin
                sn <= sn + 1'b1;
                ev <= &sn ? E_OFF : E_Y;
            end
        end
        E_X: begin
            s_x <= s_q[9:0] - 10'd32;
            ev <= E_PAT;
        end
        E_PAT: begin
            s_code <= s_q[10:1];
            s_row[5:4] <= (s_q[3:2] & ~s_tall) | (s_row[5:4] & s_tall);
            ev <= E_PUT;
        end
        E_PUT, E_PUT2: begin
            if (cells[4])
                over <= 1;
            else
                cells <= cells + 1'b1;
            if (ev == E_PUT && s_wide)
                ev <= E_PUT2;
            else begin
                sn <= sn + 1'b1;
                ev <= &sn || cells[4] ? E_OFF : E_Y;
            end
        end
        default: ;
        endcase
        if (show_go) begin
            ev <= next_on && cr[6] ? E_Y : E_OFF;
            sl <= next_first ? 10'd64 : rc + 1'b1;
            sn <= 0;
            cells <= 0;
        end
        if (rst)
            ev <= E_OFF;
    end

    // Then they are fetched and drawn, the last one first: four planes, sixteen dots.
    // Before sprite 0 is drawn, its dots are compared with what is there.
    logic        buf_n;                 // the line buffer that is shown
    enum logic [2:0] {D_OFF, D_NEXT, D_ASK, D_WAIT, D_LOOK, D_DRAW} dr;
    logic        drawn;                 // (or begun, for this line)
    logic  [1:0] pl, pl_got;
    logic [15:0] plane [0:3];
    logic        pl_all;
    logic  [3:0] px_n;
    wire   [3:0] pb = lq[1] ? px_n : ~px_n;     // (bit 15 is the left one)
    wire   [3:0] pc = {plane[3][pb], plane[2][pb], plane[1][pb], plane[0][pb]};
    wire   [9:0] dx = lq[30:21] + {6'd0, px_n};
    logic        look_r;                // the dot in lb_q is to be looked at
    logic  [9:0] lb_qa, lb_qb;
    assign sp_want = dr == D_ASK;
    assign sp_a = {lq[20:11], pl, lq[10:7]};
    always_ff @(posedge clk) begin
        coll <= look_r && lb_qa[3:0] != 0;
        look_r <= dr == D_LOOK && pc != 0 && !dx[9];
        if (got && tag == SPR) begin
            plane[pl_got] <= vw;
            pl_got <= pl_got + 1'b1;
            if (&pl_got)
                pl_all <= 1;
        end
        case (dr)
        D_NEXT: begin
            pl <= 0;
            pl_got <= 0;
            pl_all <= 0;
            px_n <= 0;
            dr <= D_ASK;
        end
        D_ASK:
            if (grant && who == SPR) begin
                pl <= pl + 1'b1;
                if (&pl)
                    dr <= D_WAIT;
            end
        D_WAIT:
            if (pl_all)
                dr <= lq[0] ? D_LOOK : D_DRAW;
        D_LOOK: begin
            px_n <= px_n + 1'b1;
            if (&px_n)
                dr <= D_DRAW;
        end
        D_DRAW: begin
            px_n <= px_n + 1'b1;
            if (&px_n) begin
                ln <= ln - 1'b1;
                dr <= ln == 0 ? D_OFF : D_NEXT;
            end
        end
        default: ;
        endcase
        if (dr == D_OFF && ev == E_OFF && cells != 0 && !drawn) begin
            drawn <= 1;
            ln <= cells[3:0] - 1'b1;
            dr <= D_NEXT;
        end
        if (show_go) begin
            drawn <= 0;
            dr <= D_OFF;
        end
        if (rst)
            dr <= D_OFF;
    end

    // The two line buffers: {sprite 0 (unused), in front, palette, colour}. One is drawn into; the other one
    // is shown and, dot by dot, cleared, and what wasn't shown afterwards.
    logic  [9:0] lbuf [0:1023] /* synthesis syn_ramstyle="block_ram" */;
    logic  [8:0] x;
    logic        wipe;
    wire         lb_we = dr == D_DRAW && pc != 0 && !dx[9];
    wire         show = cen && hst == SHOW;
    always_ff @(posedge clk) begin
        if (lb_we)
            lbuf[{!buf_n, dx[8:0]}] <= {1'b0, lq[2], lq[6:3], pc};
        else                            // (Gowin's have no other way with two ports)
            lb_qa <= lbuf[{!buf_n, dx[8:0]}];
    end
    always_ff @(posedge clk) begin
        if (show || wipe)
            lbuf[{buf_n, x}] <= 10'd0;
        else
            lb_qb <= lbuf[{buf_n, x}];
    end
    logic        wide;                  // more than 512 dots: the rest has no sprites
    always_ff @(posedge clk) begin
        if (show || wipe) begin
            x <= x + 1'b1;
            if (&x) begin
                wipe <= 0;
                wide <= 1;
            end
        end
        if (show_end && !wide)
            wipe <= 1;
        if (show_go) begin
            x <= 0;
            wide <= 0;
            wipe <= 0;
            buf_n <= !buf_n;
        end
        if (rst) begin
            buf_n <= 0;
            wipe <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Which of them is seen

    wire         s_dot = sp_on && !wide && lb_qb[3:0] != 0;
    always_ff @(posedge clk) begin
        de <= show && on;
        pix <= !bg_on && !sp_on ? 9'h100
             : s_dot && (lb_qb[8] || bg == 0) ? {1'b1, lb_qb[7:0]}
             : bg != 0 ? {1'b0, cur_pal, bg} : 9'h000;
    end
endmodule

`default_nettype wire
