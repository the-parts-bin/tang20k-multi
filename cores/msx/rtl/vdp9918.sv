// The TMS9918A, by TI's data manual: four modes, 32 sprites with four in a line, the
// flags for a fifth and for coinciding ones, 16 KB of memory. The CPU has a port of its own into
// that, so it never has to wait.
//
// ce is the dot clock, 5.37 MHz, at most every fourth clock: 342 dots, 262 lines. What comes
// out is for frame_store.sv: 320 x 240 dots around the picture's 256 x 192, as numbers of
// the 16 colours.
`default_nettype none

module vdp9918 (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,

    input  wire         rd,             // a clock at a read's end: the CPU has q
    input  wire         wr,             // a clock
    input  wire         mode,           // the port: 0 memory, 1 registers and status
    input  wire   [7:0] d,
    output wire   [7:0] q,
    output wire         int_n,

    output logic        frame, line, o_ce, de,
    output logic  [3:0] dot
);
    // ---------------------------------------------------------------------
    // The CPU's side

    logic  [7:0] r [0:7];
    logic [13:0] at;
    logic  [7:0] first, ahead;
    logic        second, get, get_r;
    logic        f, c, s5;
    logic  [4:0] s_no;
    assign q = mode ? {f, s5, c, s_no} : ahead;
    assign int_n = !(f && r[1][5]);

    logic  [7:0] vram [0:16383];
    logic  [7:0] a_q, vd;
    logic [13:0] va;
    wire         mem_we = wr && !mode;
    always_ff @(posedge clk) begin
        if (mem_we)
            vram[at] <= d;
        else
            a_q <= vram[at];
    end
    always_ff @(posedge clk)
        vd <= vram[va];

    wire         set_f;
    logic        set_c, set_5;
    logic  [4:0] last_no;
    always_ff @(posedge clk) begin
        get <= 0;
        get_r <= get;
        if (get_r) begin
            ahead <= a_q;
            at <= at + 1'b1;
        end
        if (wr && !mode) begin
            ahead <= d;
            at <= at + 1'b1;
            second <= 0;
        end
        if (rd && !mode) begin
            get <= 1;
            second <= 0;
        end
        if (wr && mode) begin
            second <= !second;
            if (!second) begin
                first <= d;
                at[7:0] <= d;
            end else if (d[7])
                r[d[2:0]] <= first;
            else begin
                at <= {d[5:0], first};
                get <= !d[6];
            end
        end
        if (rd && mode) begin
            f <= 0;
            c <= 0;
            s5 <= 0;
            second <= 0;
        end
        if (set_f)
            f <= 1;
        if (set_c)
            c <= 1;
        if (!s5)
            s_no <= last_no;
        if (set_5 && !s5)
            s5 <= 1;
        if (rst) begin
            for (int i = 0; i < 8; i++)
                r[i] <= 0;
            f <= 0;
            c <= 0;
            s5 <= 0;
            second <= 0;
            get <= 0;
            get_r <= 0;
            at <= 0;
        end
    end

    wire         m_text = r[1][4], m_multi = r[1][3], m_g2 = r[0][1], on = r[1][6];

    // ---------------------------------------------------------------------
    // Where the picture is: a character is fetched while the one before it is shown, so
    // the first dot is at h = 8 (in text mode 16)

    logic  [8:0] h, v;
    wire         last_h = h == 9'd341;
    always_ff @(posedge clk) begin
        if (ce) begin
            h <= last_h ? 9'd0 : h + 1'b1;
            if (last_h)
                v <= v == 9'd261 ? 9'd0 : v + 1'b1;
        end
        if (rst) begin
            h <= 0;
            v <= 9'd192;
        end
    end
    assign set_f = ce && last_h && v == 9'd191;
    wire         active = v < 9'd192;

    logic  [2:0] cx;                    // dot in the character that is fetched
    logic  [5:0] col;
    wire   [2:0] cx_last = m_text ? 3'd5 : 3'd7;
    logic  [7:0] name, pat, colour;
    logic  [7:0] sh, sc;                // the one shown, and its colours
    logic  [9:0] base;                  // the row's first name: row * 32 or 40
    logic  [1:0] sub;                   // clocks since ce
    wire   [9:0] name_at = base + 10'(col);
    logic [13:0] ta, sa;
    logic        spr;                   // the sprites have the memory
    assign va = spr ? sa : ta;
    always_comb
        if (cx < 3'd2)
            ta = {r[2][3:0], name_at};
        else if (cx < 3'd4)
            ta = m_g2 && !m_text && !m_multi ? {r[4][2], v[7:6] & r[4][1:0], name, v[2:0]}
               : m_multi ? {r[4][2:0], name, v[4:2]} : {r[4][2:0], name, v[2:0]};
        else
            ta = m_g2 ? {r[3][7], {v[7:6], name} & {r[3][6:0], 3'b111}, v[2:0]} : {r[3], 1'b0, name[7:3]};
    always_ff @(posedge clk) begin
        sub <= ce ? 2'd0 : sub + (sub != 2'd3);
        if (sub == 2'd2)
            case (cx)
            3'd1: name <= vd;
            3'd3: pat <= vd;
            3'd5: colour <= vd;
            default: ;
            endcase
        if (ce) begin
            sh <= {sh[6:0], 1'b0};
            cx <= cx + 1'b1;
            if (cx == cx_last) begin
                cx <= 0;
                col <= col + 1'b1;
                if (m_multi) begin
                    sh <= 8'hf0;
                    sc <= pat;
                end else begin
                    sh <= pat;
                    sc <= m_text ? r[7] : colour;
                end
            end
            if (h == (m_text ? 9'd9 : 9'd341)) begin
                cx <= 0;
                col <= 0;
            end
            if (last_h) begin
                if (v == 9'd261)
                    base <= 0;
                else if (v[2:0] == 3'd7)
                    base <= base + (m_text ? 10'd40 : 10'd32);
            end
        end
        if (rst)
            base <= 0;
    end

    // ---------------------------------------------------------------------
    // The next line's sprites, once this one is over

    typedef enum logic [2:0] {OFF, LOOK, NEXT, X, NAME, COLOUR, LEFT, RIGHT} st_t;
    st_t         st;
    logic        w1;                    // the memory answers a clock later
    logic  [4:0] no;
    logic  [2:0] n, k;                  // found, being fetched
    logic  [4:0] s_idx [0:3];
    logic  [3:0] s_row [0:3];
    logic  [7:0] s_x [0:3], s_name;
    logic  [4:0] s_col [0:3];           // {early clock, colour}
    logic [15:0] s_pat [0:3];           // the first n are there. (Not cleared instead: Gowin's
                                        // synthesis would lose that, see tools/netcheck)
    wire   [7:0] nl = v == 9'd261 ? 8'd0 : v[7:0] + 1'b1;
    wire   [7:0] off = nl - vd - 8'd1;  // the line in the sprite
    wire         big = r[1][1], mag = r[1][0];
    wire   [5:0] high = 6'd8 << big << mag;
    wire   [1:0] kk = k[1:0];
    always_comb begin
        spr = st != OFF;
        case (st)
        LOOK, NEXT: sa = {r[5][6:0], no, 2'd0};
        X: sa = {r[5][6:0], s_idx[kk], 2'd1};
        NAME: sa = {r[5][6:0], s_idx[kk], 2'd2};
        COLOUR: sa = {r[5][6:0], s_idx[kk], 2'd3};
        LEFT: sa = {r[6][2:0], big ? {s_name[7:2], 1'b0, s_row[kk]} : {s_name, s_row[kk][2:0]}};
        default: sa = {r[6][2:0], s_name[7:2], 1'b1, s_row[kk]};
        endcase
    end
    always_ff @(posedge clk) begin
        set_5 <= 0;
        w1 <= !w1;
        case (st)
        OFF: begin
            w1 <= 0;
            if (ce && h == 9'd264) begin
                n <= 0;
                k <= 0;
                no <= 0;
                if ((v < 9'd191 || v == 9'd261) && on && !m_text)
                    st <= LOOK;
            end
        end
        LOOK: if (w1) begin
            if (vd == 8'hd0) begin
                st <= X;
                last_no <= no;
            end else begin
                if (off < 8'(high)) begin
                    if (n == 3'd4) begin
                        set_5 <= 1;
                        st <= X;
                    end else begin
                        s_idx[n[1:0]] <= no;
                        s_row[n[1:0]] <= mag ? off[4:1] : off[3:0];
                        n <= n + 1'b1;
                    end
                end
                last_no <= no;
                no <= no + 1'b1;
                if (no == 5'd31)
                    st <= X;
                else if (!(off < 8'(high) && n == 3'd4))
                    st <= LOOK;
            end
        end
        X: if (k == n)
            st <= OFF;
        else if (w1) begin
            s_x[kk] <= vd;
            st <= NAME;
        end
        NAME: if (w1) begin
            s_name <= vd;
            st <= COLOUR;
        end
        COLOUR: if (w1) begin
            s_col[kk] <= {vd[7], vd[3:0]};
            st <= LEFT;
        end
        LEFT: if (w1) begin
            s_pat[kk] <= {vd, 8'h00};
            st <= big ? RIGHT : X;
            if (!big)
                k <= k + 1'b1;
        end
        RIGHT: if (w1) begin
            s_pat[kk][7:0] <= vd;
            st <= X;
            k <= k + 1'b1;
        end
        default: st <= OFF;
        endcase
        if (rst) begin
            st <= OFF;
            last_no <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Dots

    wire   [7:0] px = 8'(h - 9'd8);
    wire         in = active && h >= 9'd8 && h < 9'd264;
    wire         in_text = h >= 9'd16 && h < 9'd256;
    logic  [3:0] hit;
    logic  [8:0] pos [0:3];
    always_comb
        for (int i = 0; i < 4; i++) begin
            pos[i] = 9'(px) - 9'(s_x[i]) + (s_col[i][4] ? 9'd32 : 9'd0);
            hit[i] = 3'(i) < n && pos[i] < (mag ? 9'd32 : 9'd16) && s_pat[i][4'd15 - (mag ? pos[i][4:1] : pos[i][3:0])];
        end
    logic  [3:0] back, over;
    always_comb begin
        back = sh[7] ? sc[7:4] : sc[3:0];
        if (!on || !in || (m_text && !in_text) || back == 0)
            back = r[7][3:0];
        over = 0;
        for (int i = 3; i >= 0; i--)
            if (hit[i] && s_col[i][3:0] != 0)
                over = s_col[i][3:0];
    end
    always_ff @(posedge clk) begin
        set_c <= 0;
        frame <= 0;
        line <= 0;
        o_ce <= ce;
        if (ce) begin
            de <= h >= 9'd318 || h < 9'd296;
            dot <= in && on && !m_text && over != 0 ? over : back;
            if (in && on && !m_text && (hit & (hit - 4'd1)) != 0)
                set_c <= 1;
            // (before the first of the dots, and the frame before the line)
            frame <= h == 9'd310 && v == 9'd237;
            line <= h == 9'd312;
        end
    end
endmodule

`default_nettype wire
