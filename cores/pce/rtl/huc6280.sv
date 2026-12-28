// The HuC6280's processor: a 65C02 with more instructions, eight mapping registers, and two
// speeds. Written from the published descriptions of its instructions and their cycles.
//
// ce ends a cycle; what was read is taken with it. The clock after that (go) does the
// arithmetic, the next one (go2) sees what a new opcode is, so there have to be at least three
// clocks from one ce to the next. The
// address is there from the clock after ce on. ce comes from outside, after as many clocks
// as the speed (fast) says and when the memory is ready.
`default_nettype none

module huc6280 (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,
    output logic        fast,           // 7.16 MHz, else 1.79

    output logic [20:0] a,              // physical
    output logic        rd,
    output logic        wr,
    output logic  [7:0] q,
    input  wire   [7:0] d,
    output logic        low,            // the zero page or the stack (for tests)

    input  wire         irq1,           // the levels, masked: VDC,
    input  wire         irq2,           // the extension port,
    input  wire         tiq,            // timer
    output wire         fetch           // the first cycle of an instruction (for tests)
);
    // ---------------------------------------------------------------------
    // What an opcode is

    typedef enum logic [3:0] {IMP, IMM, ZP, ZPX, ZPY, ABS, ABX, ABY, IND, INX, INY, SPC} mode_t;
    typedef enum logic [1:0] {RD, WR, RMW} kind_t;
    typedef enum logic [5:0] {
        ORA, AND, EOR, ADC, SBC, CMP, CPX, CPY, LDA, LDX, LDY, BIT, NOP,
        ASL, ROL, LSR, ROR, INC, DEC, TSB, TRB, MBIT,
        STA, STX, STY, STZ,
        ASLA, ROLA, LSRA, RORA, INCA, DECA, INX_, INY_, DEX, DEY,
        TAX, TXA, TAY, TYA, TSX, TXS, SXY, SAX, SAY, CLA, CLX, CLY,
        CLC, SEC, CLI, SEI, CLV, CLD, SED, SET, CSL, CSH, TST, PLP, TMA
    } alu_t;
    typedef enum logic [3:0] {BRA, BBX, JMP, JMI, JSR, BSR, RTS, RTI, INT, PSH, PUL, STN, TAM, TMAS, BLK, TSTS} spc_t;

    logic  [7:0] op;
    mode_t       mode;
    kind_t       kind;
    alu_t        alu;
    spc_t        spc;
    logic        slow3;                 // three cycles instead of two
    // It is known two clocks after the opcode; in the first one of a cycle nothing depends on it
    mode_t       n_mode;
    kind_t       n_kind;
    alu_t        n_alu;
    spc_t        n_spc;
    logic        n_slow3;
    always_ff @(posedge clk) begin
        mode <= n_mode;
        kind <= n_kind;
        alu <= n_alu;
        spc <= n_spc;
        slow3 <= n_slow3;
    end
    always_comb begin
        n_mode = IMP;
        n_kind = RD;
        n_alu = NOP;
        n_spc = BRA;
        n_slow3 = 0;
        // Eight in a column of the table: ORA AND EOR ADC STA LDA CMP SBC
        if (op[1:0] == 2'b01 || op[4:0] == 5'h12) begin
            case (op[7:5])
            3'd0: n_alu = ORA; 3'd1: n_alu = AND; 3'd2: n_alu = EOR; 3'd3: n_alu = ADC;
            3'd4: n_alu = STA; 3'd5: n_alu = LDA; 3'd6: n_alu = CMP; default: n_alu = SBC;
            endcase
            n_kind = op[7:5] == 3'd4 ? WR : RD;
            case (op[4:2])
            3'd0: n_mode = op[1] ? IND : INX;
            3'd1: n_mode = ZP; 3'd2: n_mode = IMM; 3'd3: n_mode = ABS;
            3'd4: n_mode = op[1] ? IND : INY;
            3'd5: n_mode = ZPX; 3'd6: n_mode = ABY; default: n_mode = ABX;
            endcase
            if (op == 8'h89) begin
                n_alu = BIT;
                n_kind = RD;
            end
        end else if (op[3:0] == 4'h7) begin             // RMB, SMB
            n_mode = ZP;
            n_kind = RMW;
            n_alu = MBIT;
        end else if (op[3:0] == 4'hf) begin             // BBR, BBS
            n_mode = SPC;
            n_spc = BBX;
        end else if (op[4:0] == 5'h10) begin
            n_mode = SPC;
            n_spc = BRA;
        end else
            case (op)
            8'h06, 8'h0e, 8'h16, 8'h1e: begin n_alu = ASL; n_kind = RMW; end
            8'h26, 8'h2e, 8'h36, 8'h3e: begin n_alu = ROL; n_kind = RMW; end
            8'h46, 8'h4e, 8'h56, 8'h5e: begin n_alu = LSR; n_kind = RMW; end
            8'h66, 8'h6e, 8'h76, 8'h7e: begin n_alu = ROR; n_kind = RMW; end
            8'hc6, 8'hce, 8'hd6, 8'hde: begin n_alu = DEC; n_kind = RMW; end
            8'he6, 8'hee, 8'hf6, 8'hfe: begin n_alu = INC; n_kind = RMW; end
            8'h04, 8'h0c: begin n_alu = TSB; n_kind = RMW; end
            8'h14, 8'h1c: begin n_alu = TRB; n_kind = RMW; end
            8'h24, 8'h2c, 8'h34, 8'h3c: n_alu = BIT;
            8'h64, 8'h74, 8'h9c, 8'h9e: begin n_alu = STZ; n_kind = WR; end
            8'h84, 8'h94, 8'h8c: begin n_alu = STY; n_kind = WR; end
            8'h86, 8'h96, 8'h8e: begin n_alu = STX; n_kind = WR; end
            8'ha0, 8'ha4, 8'hac, 8'hb4, 8'hbc: n_alu = LDY;
            8'ha2, 8'ha6, 8'hae, 8'hb6, 8'hbe: n_alu = LDX;
            8'hc0, 8'hc4, 8'hcc: n_alu = CPY;
            8'he0, 8'he4, 8'hec: n_alu = CPX;
            8'h0a: n_alu = ASLA; 8'h2a: n_alu = ROLA; 8'h4a: n_alu = LSRA; 8'h6a: n_alu = RORA;
            8'h1a: n_alu = INCA; 8'h3a: n_alu = DECA;
            8'he8: n_alu = INX_; 8'hc8: n_alu = INY_; 8'hca: n_alu = DEX; 8'h88: n_alu = DEY;
            8'haa: n_alu = TAX; 8'h8a: n_alu = TXA; 8'ha8: n_alu = TAY; 8'h98: n_alu = TYA; 8'hba: n_alu = TSX; 8'h9a: n_alu = TXS;
            8'h02: begin n_alu = SXY; n_slow3 = 1; end
            8'h22: begin n_alu = SAX; n_slow3 = 1; end
            8'h42: begin n_alu = SAY; n_slow3 = 1; end
            8'h62: n_alu = CLA; 8'h82: n_alu = CLX; 8'hc2: n_alu = CLY;
            8'h18: n_alu = CLC; 8'h38: n_alu = SEC; 8'h58: n_alu = CLI; 8'h78: n_alu = SEI; 8'hb8: n_alu = CLV;
            8'hd8: n_alu = CLD; 8'hf8: n_alu = SED; 8'hf4: n_alu = SET;
            8'h54: begin n_alu = CSL; n_slow3 = 1; end
            8'hd4: begin n_alu = CSH; n_slow3 = 1; end
            8'h00: begin n_mode = SPC; n_spc = INT; end
            8'h20: begin n_mode = SPC; n_spc = JSR; end
            8'h40: begin n_mode = SPC; n_spc = RTI; end
            8'h60: begin n_mode = SPC; n_spc = RTS; end
            8'h44: begin n_mode = SPC; n_spc = BSR; end
            8'h80: begin n_mode = SPC; n_spc = BRA; end
            8'h4c: begin n_mode = SPC; n_spc = JMP; end
            8'h6c, 8'h7c: begin n_mode = SPC; n_spc = JMI; end
            8'h08, 8'h48, 8'h5a, 8'hda: begin n_mode = SPC; n_spc = PSH; end
            8'h28: begin n_mode = SPC; n_spc = PUL; n_alu = PLP; end
            8'h68: begin n_mode = SPC; n_spc = PUL; n_alu = LDA; end
            8'h7a: begin n_mode = SPC; n_spc = PUL; n_alu = LDY; end
            8'hfa: begin n_mode = SPC; n_spc = PUL; n_alu = LDX; end
            8'h03, 8'h13, 8'h23: begin n_mode = SPC; n_spc = STN; end
            8'h53: begin n_mode = SPC; n_spc = TAM; end
            8'h43: begin n_mode = SPC; n_spc = TMAS; n_alu = TMA; end
            8'h73, 8'hc3, 8'hd3, 8'he3, 8'hf3: begin n_mode = SPC; n_spc = BLK; end
            8'h83, 8'h93, 8'ha3, 8'hb3: begin n_mode = SPC; n_spc = TSTS; n_alu = TST; end
            default: ;
            endcase
        // The mode of those that aren't in the first group, by their column
        if (n_mode == IMP && (n_kind != RD || n_alu inside {BIT, LDX, LDY, CPX, CPY}) && op != 8'h89)
            case (op[4:2])
            3'd0: n_mode = IMM;
            3'd1: n_mode = ZP;
            3'd3: n_mode = ABS;
            3'd5: n_mode = n_alu == LDX || n_alu == STX ? ZPY : ZPX;
            default: n_mode = op == 8'h9c ? ABS : n_alu == LDX ? ABY : ABX;
            endcase
        if (op == 8'h14)
            n_mode = ZP;                  // (TRB isn't where its column says)
        if (op == 8'h1c)
            n_mode = ABS;
    end

    // ---------------------------------------------------------------------
    // Registers

    logic  [7:0] ra, rx, ry, rs;
    logic        n, v, t, dm, i, z, c;
    logic [15:0] pc;
    logic  [7:0] mpr [0:7];

    typedef enum logic [4:0] {
        FET, OP1, OP2, IDX, PT0, PT1, PTI, ACC, MI, MI2, MWR, DEC1, TR, TI, TW, SP, IMP2, IMP3
    } state_t;
    state_t      st;
    logic  [4:0] k;                     // the step in SP
    logic        irq;                   // this is an interrupt, no opcode
    logic  [2:0] vec;                   // its vector: fff0 + 2 * vec
    logic  [7:0] dl;                    // what was read last
    logic [15:0] ea;
    logic  [7:0] r;                     // to be written back
    logic  [7:0] im;                    // TST's first operand, BBR's bits
    logic [15:0] src, dst, len;
    logic        alt;
    logic        go;                    // the clock after ce: arithmetic
    logic        go2;
    logic        doit;                  // there is some
    logic        t_now;                 // SET came just before
    wire         t_op = t_now && alu inside {ORA, AND, EOR, ADC} && kind == RD;

    assign fetch = st == FET;

    // ---------------------------------------------------------------------
    // The bus in each state

    logic [15:0] la;
    logic        io;                    // ST0-2: the VDC, wherever the registers point
    always_comb begin
        la = pc;
        rd = 0;
        wr = 0;
        low = 0;
        io = 0;
        q = r;
        case (st)
        FET, OP1, OP2: rd = 1;
        PT0: begin la = {8'h20, ea[7:0]}; rd = 1; low = 1; end
        PT1: begin la = {8'h20, ea[7:0] + 8'd1}; rd = 1; low = 1; end
        ACC: begin
            la = ea;
            low = mode inside {ZP, ZPX, ZPY};
            rd = kind != WR;
            wr = kind == WR;
            q = alu == STA ? ra : alu == STX ? rx : alu == STY ? ry : 8'h00;
        end
        MWR: begin la = ea; low = mode inside {ZP, ZPX, ZPY}; wr = 1; end
        TR: begin la = {8'h20, rx}; low = 1; rd = 1; end
        TW: begin la = {8'h20, rx}; low = 1; wr = 1; end
        SP:
            case (spc)
            BRA: rd = k == 0;
            BBX, TSTS: begin
                rd = 1;
                if (spc == BBX) begin
                    if (k == 2) begin la = ea; low = 1; end
                    rd = k == 0 || k == 2 || k == 3;
                end else begin          // im, lo, (hi), idle, read
                    if (k == 4) begin la = ea; low = !op[4]; end
                    rd = k < 2 || (k == 2 && op[4]) || k == 4;
                end
            end
            JMP: rd = k < 2;
            JMI: begin
                rd = k < 2 || k == 3 || k == 4;
                if (k == 3 || k == 4) la = ea;
            end
            JSR: begin
                rd = k < 2;
                if (k == 3 || k == 4) begin la = {8'h21, rs}; low = 1; wr = 1; q = k == 3 ? pc[15:8] : pc[7:0]; end
            end
            BSR: begin
                rd = k == 0;
                if (k == 2 || k == 3) begin la = {8'h21, rs}; low = 1; wr = 1; q = k == 2 ? pc[15:8] : pc[7:0]; end
            end
            RTS: if (k == 1 || k == 2) begin la = {8'h21, rs + 8'd1}; low = 1; rd = 1; end
            RTI: if (k >= 1 && k <= 3) begin la = {8'h21, rs + 8'd1}; low = 1; rd = 1; end
            INT:
                case (k)
                5'd0: rd = 1;
                5'd1, 5'd2, 5'd3: begin
                    la = {8'h21, rs};
                    low = 1;
                    wr = 1;
                    q = k == 1 ? pc[15:8] : k == 2 ? pc[7:0] : {n, v, t_now, !irq, dm, i, z, c};
                end
                5'd4, 5'd5: begin la = {12'hfff, vec, k[0]}; rd = 1; end
                default: ;
                endcase
            PSH: if (k == 1) begin
                la = {8'h21, rs};
                low = 1;
                wr = 1;
                q = op == 8'h08 ? {n, v, t_now, 1'b1, dm, i, z, c} : op == 8'h48 ? ra : op == 8'h5a ? ry : rx;
            end
            PUL: if (k == 2) begin la = {8'h21, rs + 8'd1}; low = 1; rd = 1; end
            STN: begin
                rd = k == 0;
                if (k == 2) begin wr = 1; io = 1; q = dl; end
            end
            TAM, TMAS: rd = k == 0;
            BLK:
                case (k)
                5'd0, 5'd1, 5'd2, 5'd3, 5'd4, 5'd5: rd = 1;
                5'd6, 5'd7, 5'd8: begin
                    la = {8'h21, rs};
                    low = 1;
                    wr = 1;
                    q = k == 6 ? ry : k == 7 ? ra : rx;
                end
                5'd12: begin la = src; rd = 1; end
                5'd14: begin la = dst; wr = 1; q = dl; end
                5'd18, 5'd19, 5'd20: begin la = {8'h21, rs + 8'd1}; low = 1; rd = 1; end
                default: ;
                endcase
            default: ;
            endcase
        default: ;
        endcase
        // The first cycle after the opcode always reads what follows it, needed or not: what
        // the opcode is is only known when the memory has started already
        if ((st == SP && k == 0) || st == IMP3 || (st == IMP2 && !slow3))
            rd = 1;
        a = io ? {8'hff, 11'd0, op[5:4] == 2'd0 ? 2'd0 : {1'b1, op[5]}} : {mpr[la[15:13]], la[12:0]};
    end

    // ---------------------------------------------------------------------
    // Arithmetic, in the clock after

    wire   [7:0] x1 = t_op ? r : ra;    // (r is the zero page's byte then)
    logic  [8:0] sum;
    logic  [4:0] hl;
    logic  [5:0] hh;
    logic  [7:0] res;
    logic        sv, sc;
    wire   [7:0] m = dl;
    always_comb begin
        logic [7:0] mm;
        logic       adj;
        mm = alu == SBC ? ~m : m;
        sum = {1'b0, x1} + {1'b0, mm} + {8'd0, c};
        sv = (x1[7] == mm[7]) && sum[7] != x1[7];
        sc = sum[8];
        res = sum[7:0];
        hl = {1'b0, x1[3:0]} + {1'b0, mm[3:0]} + {4'd0, c};
        adj = hl > 5'd9;
        hh = 0;
        if (dm && alu == ADC) begin
            hh = {2'b00, x1[7:4]} + {2'b00, m[7:4]} + {5'd0, adj};
            res[3:0] = adj ? hl[3:0] + 4'd6 : hl[3:0];
            sc = hh > 6'd9;
            res[7:4] = sc ? hh[3:0] + 4'd6 : hh[3:0];
        end else if (dm && alu == SBC) begin
            hh = {2'b00, x1[7:4]} + {2'b00, mm[7:4]} + {5'd0, hl[4]};
            res[3:0] = hl[4] ? hl[3:0] : hl[3:0] - 4'd6;
            res[7:4] = hh[4] ? hh[3:0] : hh[3:0] - 4'd6;
        end
    end
    wire   [7:0] lhs = alu == CPX ? rx : alu == CPY ? ry : ra;
    wire   [8:0] cmp = {1'b0, lhs} + {1'b0, ~m} + 9'd1;

    // One result that sets N and Z
    logic  [7:0] nz;
    logic        nz_we;
    always_comb begin
        nz_we = 1;
        case (alu)
        ORA: nz = x1 | m;
        AND: nz = x1 & m;
        EOR: nz = x1 ^ m;
        ADC, SBC: nz = res;
        CMP, CPX, CPY: nz = cmp[7:0];
        LDA, LDX, LDY: nz = m;
        ASL: nz = {m[6:0], 1'b0};
        ROL: nz = {m[6:0], c};
        LSR: nz = {1'b0, m[7:1]};
        ROR: nz = {c, m[7:1]};
        INC: nz = m + 8'd1;
        DEC: nz = m - 8'd1;
        ASLA: nz = {ra[6:0], 1'b0};
        ROLA: nz = {ra[6:0], c};
        LSRA: nz = {1'b0, ra[7:1]};
        RORA: nz = {c, ra[7:1]};
        INCA: nz = ra + 8'd1;
        DECA: nz = ra - 8'd1;
        INX_: nz = rx + 8'd1;
        DEX: nz = rx - 8'd1;
        INY_: nz = ry + 8'd1;
        DEY: nz = ry - 8'd1;
        TAX, TAY: nz = ra;
        TXA: nz = rx;
        TYA: nz = ry;
        TSX: nz = rs;
        default: begin nz = 0; nz_we = 0; end
        endcase
    end

    // Which registers TAM writes, TMA reads
    logic  [7:0] map_q;
    always_comb begin
        map_q = 0;
        for (int j = 0; j < 8; j++)
            if (dl[j])
                map_q |= mpr[j];
    end

    // ---------------------------------------------------------------------

    wire         pending = !i && (tiq || irq1 || irq2);
    logic        take;                  // the branch
    always_comb
        case (op[7:5])
        3'd0: take = !n; 3'd1: take = n; 3'd2: take = !v; 3'd3: take = v;
        3'd4: take = !c; 3'd5: take = c; 3'd6: take = !z; default: take = z;
        endcase
    wire  [15:0] rel = pc + {{8{dl[7]}}, dl};
    wire         dec_more = dm && (alu == ADC || alu == SBC);

    task automatic done();              // the instruction is over
        st <= FET;
        k <= 0;
        irq <= pending;
        vec <= tiq ? 3'd5 : irq1 ? 3'd4 : 3'd3;
    endtask

    always_ff @(posedge clk) begin
        go <= ce;
        go2 <= go;
        if (ce) begin
            if (rd)
                dl <= d;
            doit <= 0;
            k <= k + 1'b1;
            case (st)
            FET: begin
                k <= 0;
                t_now <= t;
                t <= 0;
                if (irq) begin
                    op <= 8'h00;
                    st <= SP;
                end else begin
                    op <= d;
                    pc <= pc + 1'b1;
                    st <= OP1;          // (what it is is known from the next clock on)
                end
            end
            // The operand, if there is one (else st changes before the cycle ends, below)
            OP1: begin
                pc <= pc + 1'b1;
                ea <= {8'h20, d};
                if (mode == IMM) begin
                    if (t_op)
                        st <= TR;
                    else if (dec_more)
                        st <= DEC1;
                    else begin
                        doit <= 1;
                        done();
                    end
                end else if (mode inside {ABS, ABX, ABY})
                    st <= OP2;
                else
                    st <= IDX;
            end
            OP2: begin
                pc <= pc + 1'b1;
                ea <= {d, ea[7:0]};
                st <= IDX;
            end
            IDX: begin
                case (mode)
                ZPX, INX: ea[7:0] <= ea[7:0] + rx;
                ZPY: ea[7:0] <= ea[7:0] + ry;
                ABX: ea <= ea + {8'd0, rx};
                ABY: ea <= ea + {8'd0, ry};
                default: ;
                endcase
                st <= mode inside {IND, INX, INY} ? PT0 : ACC;
            end
            PT0: st <= PT1;
            PT1: begin
                ea <= {d, dl};
                st <= PTI;
            end
            PTI: begin
                if (mode == INY)
                    ea <= ea + {8'd0, ry};
                st <= ACC;
            end
            ACC:
                if (kind == RMW) begin
                    doit <= 1;
                    st <= MI;
                end else if (kind == WR)
                    done();
                else if (t_op)
                    st <= TR;
                else if (dec_more)
                    st <= DEC1;
                else begin
                    doit <= 1;
                    done();
                end
            MI: st <= alu == MBIT ? MI2 : MWR;
            MI2: st <= MWR;
            MWR: done();
            DEC1: begin
                doit <= 1;
                done();
            end
            // With SET before it: the zero page's byte at X instead of A
            TR: begin
                r <= d;
                dl <= dl;
                st <= TI;
                doit <= 1;
            end
            TI: st <= TW;
            TW:
                if (dec_more) begin     // (a cycle more; nothing else)
                    st <= IMP2;
                    doit <= 0;
                end else
                    done();
            IMP2: begin
                doit <= mode == IMP;
                done();
            end
            IMP3: st <= IMP2;
            SP:
                case (spc)
                BRA: begin
                    if (k == 0) begin
                        pc <= pc + 1'b1;
                        if (!(take || op == 8'h80))
                            done();
                    end
                    if (k == 1)
                        pc <= rel;
                    if (k == 2)
                        done();
                end
                BBX: begin              // zp, idle, read, rel, idle, (two more)
                    if (k == 0) begin
                        ea <= {8'h20, d};
                        pc <= pc + 1'b1;
                    end
                    if (k == 2)
                        im <= d;
                    if (k == 3)
                        pc <= pc + 1'b1;
                    if (k == 4) begin
                        if (im[op[6:4]] != op[7])
                            done();
                        else
                            pc <= rel;
                    end
                    if (k == 6)
                        done();
                end
                TSTS: begin             // im, lo, hi or idle, idle, read, two idle; one less for zp
                    if (k == 0) im <= d;
                    if (k == 1) ea <= {8'h20, op[5] && !op[4] ? d + rx : d};
                    if (k == 0 || k == 1 || (k == 2 && op[4])) pc <= pc + 1'b1;
                    if (k == 2 && op[4]) ea <= {d, ea[7:0]} + (op[5] ? {8'd0, rx} : 16'd0);
                    if (k == (op[4] ? 5'd6 : 5'd5)) begin
                        doit <= 1;
                        done();
                    end
                end
                JMP: begin
                    if (k == 0) begin
                        ea[7:0] <= d;
                        pc <= pc + 1'b1;
                    end
                    if (k == 1)
                        ea[15:8] <= d;
                    if (k == 2) begin
                        pc <= ea;
                        done();
                    end
                end
                JMI: begin
                    if (k == 0) begin
                        ea[7:0] <= d;
                        pc <= pc + 1'b1;
                    end
                    if (k == 1)
                        ea[15:8] <= d;
                    if (k == 2 && op[4])
                        ea <= ea + {8'd0, rx};
                    if (k == 3)
                        ea <= ea + 1'b1;
                    if (k == 4)
                        pc <= {d, dl};
                    if (k == 5)
                        done();
                end
                JSR: begin              // (what is pushed is the address of its last byte)
                    if (k == 0) begin
                        ea[7:0] <= d;
                        pc <= pc + 1'b1;
                    end
                    if (k == 1)
                        ea[15:8] <= d;
                    if (k == 3 || k == 4)
                        rs <= rs - 1'b1;
                    if (k == 5) begin
                        pc <= ea;
                        done();
                    end
                end
                BSR: begin
                    if (k == 1)
                        ea <= pc + 16'd1 + {{8{dl[7]}}, dl};
                    if (k == 2 || k == 3)
                        rs <= rs - 1'b1;
                    if (k == 4)
                        pc <= ea;
                    if (k == 6)
                        done();
                end
                RTS: begin
                    if (k == 1 || k == 2)
                        rs <= rs + 1'b1;
                    if (k == 2)
                        pc <= {d, dl};
                    if (k == 3)
                        pc <= pc + 1'b1;
                    if (k == 5)
                        done();
                end
                RTI: begin
                    if (k >= 1 && k <= 3)
                        rs <= rs + 1'b1;
                    if (k == 1)
                        {n, v, t, dm, i, z, c} <= {d[7:5], d[3:0]};
                    if (k == 3)
                        pc <= {d, dl};
                    if (k == 5)
                        done();
                end
                INT: begin
                    if (k == 0 && !irq)
                        pc <= pc + 1'b1;
                    if (k >= 1 && k <= 3)
                        rs <= rs - 1'b1;
                    if (k == 3) begin
                        i <= 1;
                        dm <= 0;
                        if (!irq)
                            vec <= 3'd3;
                    end
                    if (k == 5)
                        pc <= {d, dl};
                    if (k == 6)
                        done();
                end
                PSH: if (k == 1) begin
                    rs <= rs - 1'b1;
                    done();
                end
                PUL: if (k == 2) begin
                    rs <= rs + 1'b1;
                    doit <= 1;
                    done();
                end
                STN: begin
                    if (k == 0)
                        pc <= pc + 1'b1;
                    if (k == 2)
                        done();
                end
                TAM: begin
                    if (k == 0)
                        pc <= pc + 1'b1;
                    if (k == 1)
                        for (int j = 0; j < 8; j++)
                            if (dl[j])
                                mpr[j] <= ra;
                    if (k == 3)
                        done();
                end
                TMAS: begin
                    if (k == 0)
                        pc <= pc + 1'b1;
                    if (k == 2) begin
                        doit <= 1;
                        done();
                    end
                end
                // Three addresses' bytes, Y A X pushed, three idle; six for each byte (12 to 17);
                // X A Y pulled, one idle
                BLK: begin
                    if (k <= 5)
                        pc <= pc + 1'b1;
                    if (k == 0) src[7:0] <= d;
                    if (k == 1) src[15:8] <= d;
                    if (k == 2) dst[7:0] <= d;
                    if (k == 3) dst[15:8] <= d;
                    if (k == 4) len[7:0] <= d;
                    if (k == 5) len[15:8] <= d;
                    if (k >= 6 && k <= 8)
                        rs <= rs - 1'b1;
                    if (k == 11)
                        alt <= 0;
                    if (k == 17) begin
                        len <= len - 1'b1;
                        alt <= !alt;
                        case (op[7:4])
                        4'h7: begin src <= src + 1'b1; dst <= dst + 1'b1; end       // TII
                        4'hc: begin src <= src - 1'b1; dst <= dst - 1'b1; end       // TDD
                        4'hd: src <= src + 1'b1;                                    // TIN
                        4'he: begin src <= src + 1'b1; dst <= alt ? dst - 1'b1 : dst + 1'b1; end    // TIA
                        default: begin src <= alt ? src - 1'b1 : src + 1'b1; dst <= dst + 1'b1; end // TAI
                        endcase
                        if (len != 16'd1)
                            k <= 5'd12;
                    end
                    if (k >= 18 && k <= 20)
                        rs <= rs + 1'b1;
                    if (k == 18) rx <= d;       // (they differ if the block went over the stack)
                    if (k == 19) ra <= d;
                    if (k == 20) ry <= d;
                    if (k == 21)
                        done();
                end
                default: done();
                endcase
            default: done();
            endcase
        end

        // A new opcode is known (which can't be the clock with ce)
        if (go2 && st == OP1 && k == 0) begin
            if (mode == SPC)
                st <= SP;
            else if (mode == IMP)
                st <= slow3 ? IMP3 : IMP2;
        end
        // The clock after ce: there is something to calculate
        if (go && doit) begin
            if (nz_we) begin
                n <= nz[7];
                z <= nz == 0;
            end
            case (alu)
            ORA, AND, EOR: if (t_op) r <= nz; else ra <= nz;
            ADC: begin
                if (t_op) r <= nz; else ra <= nz;
                if (!dm)
                    v <= sv;
                c <= sc;
            end
            SBC: begin
                ra <= nz;
                if (!dm)
                    v <= sv;
                c <= sc;
            end
            CMP, CPX, CPY: c <= cmp[8];
            LDA: ra <= m;
            LDX: rx <= m;
            LDY: ry <= m;
            BIT: begin
                n <= m[7];
                v <= m[6];
                z <= (m & ra) == 0;
            end
            TST: begin
                n <= m[7];
                v <= m[6];
                z <= (m & im) == 0;
            end
            ASL, ROL: begin r <= nz; c <= m[7]; end
            LSR, ROR: begin r <= nz; c <= m[0]; end
            INC, DEC: r <= nz;
            TSB, TRB: begin
                r <= alu == TSB ? m | ra : m & ~ra;
                n <= m[7];
                v <= m[6];
                z <= (m & ra) == 0;
            end
            MBIT: begin
                r <= m;
                r[op[6:4]] <= op[7];
            end
            ASLA, ROLA: begin ra <= nz; c <= ra[7]; end
            LSRA, RORA: begin ra <= nz; c <= ra[0]; end
            INCA, DECA, TXA, TYA: ra <= nz;
            INX_, DEX, TAX, TSX: rx <= nz;
            INY_, DEY, TAY: ry <= nz;
            TXS: rs <= rx;
            SXY: begin rx <= ry; ry <= rx; end
            SAX: begin ra <= rx; rx <= ra; end
            SAY: begin ra <= ry; ry <= ra; end
            CLA: ra <= 0;
            CLX: rx <= 0;
            CLY: ry <= 0;
            CLC: c <= 0;
            SEC: c <= 1;
            CLI: i <= 0;
            SEI: i <= 1;
            CLV: v <= 0;
            CLD: dm <= 0;
            SED: dm <= 1;
            SET: t <= 1;
            CSL: fast <= 0;
            CSH: fast <= 1;
            TMA: ra <= map_q;
            PLP: {n, v, t, dm, i, z, c} <= {m[7:5], m[3:0]};
            default: ;
            endcase
        end
        if (rst) begin                  // (as an interrupt that writes nothing would leave it)
            st <= SP;
            op <= 8'h00;
            k <= 5'd4;
            irq <= 1;
            vec <= 3'd7;
            i <= 1;
            dm <= 0;
            t <= 0;
            t_now <= 0;
            fast <= 0;
            mpr[7] <= 0;
            doit <= 0;
            go <= 0;
        end
    end
endmodule

`default_nettype wire
