// The VIC, a 6561 (PAL): picture and sound of the VIC-20. Written for this core; how the
// chip behaves, cycle by cycle, is what the VICE project has found out (vic-cycle.c, vic-mem.c,
// vic20sound.c), as is the table of its output's voltages.
//
// A cycle of the machine is 28 clocks, ph 0 to 27, a dot 7 of them. The chip has the memory
// at the beginning: va and ca are there from ph 5 on, vd and cd are taken at ph 10. The CPU's
// writes happen at ph 27.
`default_nettype none

module vic6561 (
    input  wire         clk,
    input  wire         rst,
    input  wire   [4:0] ph,

    output logic [13:0] va,             // the chip's own address: bit 13 is the CPU's A15, inverted
    output wire   [9:0] ca,             // in the colour memory
    output wire         fetch,          // it reads in this cycle
    input  wire   [7:0] vd,
    input  wire   [3:0] cd,

    input  wire         wr,             // the CPU, at ph 27
    input  wire   [3:0] a,
    input  wire   [7:0] d,
    output logic  [7:0] q,

    output logic        dot_ce,
    output logic  [3:0] dot,
    output logic  [8:0] x,              // of the dot: 4 for each step of register 0
    output logic  [8:0] y,
    output logic        line,           // before a line's first dot
    output wire         american,       // the picture is where NTSC machines have it
    output logic [14:0] sound
);
    logic  [7:0] r [0:15];
    logic  [6:0] c;                     // the cycle in the line, below 71
    logic  [8:0] ln;                    // the line, below 312
    always_comb
        case (a)
        4'd3: q = {ln[0], r[3][6:0]};
        4'd4: q = ln[8:1];
        4'd6, 4'd7: q = 8'd0;           // no light pen
        4'd8, 4'd9: q = 8'hff;          // no paddles
        default: q = r[a];
        endcase
    always_ff @(posedge clk) begin
        if (wr && ph == 5'd27)
            r[a] <= d;
        if (rst)
            for (int i = 0; i < 16; i++)
                r[i] <= 0;
    end

    // ---------------------------------------------------------------------
    // Where the picture is, and what to read for it

    enum logic [1:0] {ABOVE, PENDING, INSIDE, BELOW} area;
    enum logic [2:0] {IDLE, START, MATRIX, CHARGEN, DONE} fs;
    logic  [1:0] delay;
    logic        blank, was_blank;
    logic  [5:0] cols, cols_next, col, rows, row;
    logic  [5:0] yc;                    // the line in the characters (more after a change of their height)
    logic [11:0] ptr;
    logic  [5:0] ptr_inc;
    logic        do_m, do_c, new_c;
    logic  [7:0] code, gfx;
    logic  [3:0] hue, gfx_hue;
    wire         tall = r[3][0];
    wire   [5:0] height = tall ? 6'd16 : 6'd8;
    wire  [13:0] matrix = {r[5][7:4], r[2][7], 9'd0} + {2'd0, ptr} + 14'(col);
    wire  [13:0] pattern = {r[5][3:0], 10'd0} + (tall ? {2'd0, code, yc[3:0]} : {3'd0, code, yc[2:0]});
    assign fetch = do_m || do_c;
    assign ca = va[9:0];
    always_ff @(posedge clk) begin
        case (ph)
        5'd0: begin
            if (area == ABOVE && r[1] == ln[8:1])
                area <= rows == 0 ? BELOW : PENDING;
            c <= c + 1'b1;
            if (c == 7'd70) begin
                c <= 0;
                was_blank <= blank;
                blank <= 1;
                fs <= IDLE;
                if (area == INSIDE)
                    yc <= yc + 1'b1;
                ln <= ln + 1'b1;
                if (ln == 9'd311) begin
                    ln <= 0;
                    area <= ABOVE;
                    row <= 0;
                    yc <= 0;
                    ptr <= 0;
                    ptr_inc <= 0;
                end
            end
        end
        5'd1:
            if ((area == INSIDE || area == PENDING) && fs == IDLE && r[0][6:0] == c) begin
                fs <= START;
                delay <= 0;
                area <= INSIDE;
                ptr_inc <= 0;
                cols <= cols_next;
            end
        5'd2:
            if (area == INSIDE && c == 0) begin
                ptr_inc <= 0;
                if (yc == height || yc == {height[4:0], 1'b0}) begin
                    yc <= 0;
                    if (!was_blank)
                        ptr <= ptr + 12'(cols);
                    row <= row + 1'b1;
                    if (row + 1'b1 == rows)
                        area <= BELOW;
                end else
                    ptr <= ptr + 12'(ptr_inc);
            end
        5'd3: begin
            if (ln == 0 && c == 7'd2)
                rows <= r[3][6:1];
            if (c == 7'd1)
                cols_next <= r[2][6:0] > 7'd32 ? 6'd32 : r[2][5:0];
        end
        5'd4: begin
            do_m <= fs == MATRIX;
            do_c <= fs == CHARGEN;
            va <= fs == CHARGEN ? pattern : matrix;
            case (fs)
            START: begin
                delay <= delay + 1'b1;
                if (delay == 2'd3) begin
                    cols <= cols_next;
                    col <= 0;
                    fs <= cols_next == 0 ? DONE : MATRIX;
                    if (cols_next != 0)
                        blank <= 0;
                end
            end
            MATRIX:
                fs <= CHARGEN;
            CHARGEN: begin
                col <= col + 1'b1;
                if (yc == height - 1'b1)
                    ptr_inc <= col + 1'b1;
                fs <= col + 1'b1 >= cols ? DONE : MATRIX;
            end
            default: ;
            endcase
        end
        5'd10: begin
            if (do_m) begin
                code <= vd;
                hue <= cd;
            end
            if (do_c) begin
                gfx <= vd;
                gfx_hue <= hue;
            end
            new_c <= do_c;
        end
        default: ;
        endcase
        if (rst) begin
            c <= 0;
            ln <= 0;
            area <= ABOVE;
            fs <= IDLE;
            row <= 0;
            rows <= 0;
            cols <= 0;
            cols_next <= 0;
            col <= 0;
            yc <= 0;
            ptr <= 0;
            ptr_inc <= 0;
            blank <= 1;
            was_blank <= 1;
            do_m <= 0;
            do_c <= 0;
            new_c <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The dots: a character appears three cycles after its pattern has been read, a change
    // of a colour a dot later than one of the text would, of the inversion three dots

    logic        on1, on2;
    logic  [7:0] g1, g2, sh;
    logic  [3:0] h1, h2, h;
    logic  [3:0] left;                  // dots
    logic        half;                  // the second of a pair
    logic [11:0] ink;                   // auxiliary, background, 0, border
    logic  [2:0] normal;
    wire         tick = ph == 5'd6 || ph == 5'd13 || ph == 5'd20 || ph == 5'd27;
    wire         bright = sh[7] ^ !normal[2];
    always_ff @(posedge clk) begin
        dot_ce <= tick;
        line <= ph == 5'd27 && c == 7'd7;
        if (ph == 5'd27 && c == 7'd7)
            y <= ln;
        if (tick) begin
            x <= c == 7'd8 && ph == 5'd6 ? 9'd0 : x + 1'b1;
            ink <= {r[14][7:4], r[15][7:4], 1'b0, r[15][2:0]};
            normal <= {normal[1:0], r[15][3]};
            half <= !half;
            if (half || !h[3])
                sh <= h[3] ? {sh[5:0], 2'b00} : {sh[6:0], 1'b0};
            if (left != 0)
                left <= left - 1'b1;
            if (left == 0)
                dot <= ink[3:0];
            else if (h[3])
                case (sh[7:6])
                2'd0: dot <= ink[7:4];
                2'd1: dot <= ink[3:0];
                2'd2: dot <= {1'b0, h[2:0]};
                default: dot <= ink[11:8];
                endcase
            else
                dot <= bright ? {1'b0, h[2:0]} : ink[7:4];
        end
        if (ph == 5'd27) begin
            {on2, g2, h2} <= {on1, g1, h1};
            {on1, g1, h1} <= {new_c, gfx, gfx_hue};
            if (on2) begin
                sh <= g2;
                h <= h2;
                left <= 4'd8;
                half <= 0;
            end
        end
        if (rst) begin
            left <= 0;
            on1 <= 0;
            on2 <= 0;
            normal <= '1;
        end
    end

    // Programs for American machines have their picture further up and to the left
    logic  [5:0] same;
    logic        is_us;
    wire         us = r[0][6:0] < 7'd9 && r[1] < 8'd33 && r[1] != 0;
    assign american = is_us;
    always_ff @(posedge clk) begin
        if (ph == 5'd3 && c == 0 && ln == 0) begin
            same <= us == is_us ? 6'd0 : same + 1'b1;
            if (us != is_us && same == '1)
                is_us <= us;
        end
        if (rst) begin
            same <= 0;
            is_us <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Sound: three voices, each a ring of eight bits that turns at its pace and inverts what
    // goes round, and the noise, the same with a longer ring behind its clock

    logic  [3:0] pre;
    logic  [6:0] n [0:3];
    logic  [7:0] ring [0:3];
    logic [15:0] lfsr;
    logic        lfsr_old;
    wire   [3:0] turn = {pre[0], pre[1:0] == 2'b11, pre[2:0] == 3'b111, pre == 4'b1111};     // every 2, 4, 8, 16 cycles
    wire   [2:0] sum = 3'(ring[0][0]) + 3'(ring[1][0]) + 3'(ring[2][0]) + 3'(ring[3][0] && r[13][7]);
    always_ff @(posedge clk) begin
        if (ph == 5'd0) begin
            pre <= pre + 1'b1;
            for (int i = 0; i < 4; i++)
                if (turn[i]) begin
                    n[i] <= n[i] - 1'b1;
                    if (n[i] == 7'd1) begin
                        n[i] <= ~r[10 + i][6:0];        // (0: 128)
                        if (i != 3 || (lfsr[0] && !lfsr_old))
                            ring[i] <= {ring[i][6:0], !ring[i][7] && r[10 + i][7]};
                        if (i == 3) begin
                            lfsr_old <= lfsr[0];
                            lfsr <= {lfsr[14:0], !(!(lfsr[3] ^ lfsr[12] ^ lfsr[14] ^ lfsr[15]) && r[13][7])};
                        end
                    end
                end
        end
        sound <= volts({sum, r[14][3:0]});
        if (rst) begin
            pre <= 0;
            lfsr <= 0;
            lfsr_old <= 0;
            for (int i = 0; i < 4; i++) begin
                n[i] <= 7'd1;
                ring[i] <= 0;
            end
        end
    end
    function automatic logic [14:0] volts(input logic [6:0] i);     // {voices that are high, volume}
        case (i)
        7'd0: volts = 15'd0; 7'd1: volts = 15'd148; 7'd2: volts = 15'd297; 7'd3: volts = 15'd736; 7'd4: volts = 15'd915; 7'd5: volts = 15'd1127; 7'd6: volts = 15'd1322; 7'd7: volts = 15'd1503;
        7'd8: volts = 15'd1604; 7'd9: volts = 15'd1758; 7'd10: volts = 15'd1914; 7'd11: volts = 15'd2071; 7'd12: volts = 15'd2220; 7'd13: volts = 15'd2343; 7'd14: volts = 15'd2488; 7'd15: volts = 15'd3189;
        7'd16: volts = 15'd0; 7'd17: volts = 15'd1604; 7'd18: volts = 15'd3286; 7'd19: volts = 15'd4060; 7'd20: volts = 15'd5197; 7'd21: volts = 15'd6329; 7'd22: volts = 15'd7968; 7'd23: volts = 15'd8603;
        7'd24: volts = 15'd9889; 7'd25: volts = 15'd10040; 7'd26: volts = 15'd12299; 7'd27: volts = 15'd12327; 7'd28: volts = 15'd13970; 7'd29: volts = 15'd14064; 7'd30: volts = 15'd17351; 7'd31: volts = 15'd17837;
        7'd32: volts = 15'd0; 7'd33: volts = 15'd3189; 7'd34: volts = 15'd5189; 7'd35: volts = 15'd7730; 7'd36: volts = 15'd9814; 7'd37: volts = 15'd12281; 7'd38: volts = 15'd13899; 7'd39: volts = 15'd16926;
        7'd40: volts = 15'd17837; 7'd41: volts = 15'd20677; 7'd42: volts = 15'd22141; 7'd43: volts = 15'd23206; 7'd44: volts = 15'd24370; 7'd45: volts = 15'd25605; 7'd46: volts = 15'd26414; 7'd47: volts = 15'd27718;
        7'd48: volts = 15'd0; 7'd49: volts = 15'd3866; 7'd50: volts = 15'd7450; 7'd51: volts = 15'd9927; 7'd52: volts = 15'd12327; 7'd53: volts = 15'd17230; 7'd54: volts = 15'd20288; 7'd55: volts = 15'd22425;
        7'd56: volts = 15'd23889; 7'd57: volts = 15'd25767; 7'd58: volts = 15'd27284; 7'd59: volts = 15'd27862; 7'd60: volts = 15'd28048; 7'd61: volts = 15'd28233; 7'd62: volts = 15'd28419; 7'd63: volts = 15'd28605;
        7'd64: volts = 15'd0; 7'd65: volts = 15'd5001; 7'd66: volts = 15'd9209; 7'd67: volts = 15'd12324; 7'd68: volts = 15'd17594; 7'd69: volts = 15'd21653; 7'd70: volts = 15'd23649; 7'd71: volts = 15'd26037;
        7'd72: volts = 15'd27778; 7'd73: volts = 15'd28022; 7'd74: volts = 15'd28267; 7'd75: volts = 15'd28512; 7'd76: volts = 15'd28757; 7'd77: volts = 15'd29002; 7'd78: volts = 15'd29246; 7'd79: volts = 15'd29491;
        default: volts = 15'd0;
        endcase
    endfunction
endmodule

`default_nettype wire
