// A real-mode x86 CPU of the 80186's instruction set, written for this
// machine: correct results, no attempt at an 8088's timing.
//
// Instructions: everything an 8086/8088 has (with its undocumented SALC, POP
// CS and the aliases its test suite covers), and the 80186's additions:
// PUSHA, POPA, BOUND, PUSH immediate, IMUL with an immediate, INS, OUTS,
// shifts by an immediate count, ENTER, LEAVE. Where the 8088 and the 186
// differ the 8088 is followed (DIV's exception pushes the next instruction's
// address, PUSH SP pushes the decremented SP), except that with SHIFT_MASK
// shift counts are masked to five bits as on the 186. No invalid-opcode
// trap, no NMI, no coprocessor (ESC instructions do nothing, WAIT returns at
// once).
//
// Structure: a state machine that takes an instruction a step a clock:
// prefixes, opcode, ModRM, displacement, immediate, the memory operand, then
// the instruction's own steps. Every memory and I/O access is a byte (a word
// is two, the second at offset + 1 within the segment, as an 8086 wraps).
// Multiplications use one multiplier (a DSP block), divisions a bit a clock.
//
// Bus: m_req with m_io, m_we, m_inta, m_addr, m_wdata held until m_ack (a
// clock), which brings a read's byte on m_rdata. The request may change in
// the clock after m_ack (to the next access): the other side must not take
// m_req in the clock it acknowledges as a new request. I/O addresses are
// 16 bits (m_addr[15:0]). An interrupt acknowledge is two m_inta accesses,
// the second bringing the vector.
//
// stall holds the CPU at the next instruction boundary, or the next
// iteration of a repeated string instruction (the machine's throttle). For
// the throttle th_cost estimates the 8088's time: a string instruction's
// iterations by Intel's table, everything else four clocks a byte accessed
// (instruction bytes included: the 8088 is mostly bound by its bus) and two
// more, with what multiplications, divisions and shifts take on top. inst_done is high for a clock after each instruction, with the
// registers as it left them (dbg_state), and when HLT stops the CPU. The
// test port: while ld_en, the registers are loaded from ld_state and the
// CPU waits at an instruction boundary. Both pack {AX, BX, CX, DX, CS, SS,
// DS, ES, SP, BP, SI, DI, IP, FLAGS}, AX highest.
`default_nettype none

module cpu186 #(
    parameter bit SHIFT_MASK = 1
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          stall,

    output logic         m_req,
    output logic         m_io,
    output logic         m_we,
    output logic         m_inta,
    output logic  [19:0] m_addr,
    output logic   [7:0] m_wdata,
    input  wire          m_ack,
    input  wire    [7:0] m_rdata,

    input  wire          intr,

    output wire          inst_done,
    output wire          halted,
    // An estimate of what the work just done takes an 8088, in its clocks:
    // th_cost with th_valid (a clock), after each instruction and each
    // iteration of a string instruction
    output logic         th_valid,
    output logic   [7:0] th_cost,

    input  wire          ld_en,
    input  wire  [223:0] ld_state,
    output wire  [223:0] dbg_state
);
    // ---------------------------------------------------------------------
    // Registers

    localparam int AX = 0, CX = 1, DX = 2, BX = 3, SP = 4, BP = 5, SI = 6, DI = 7;
    localparam int ES = 0, CS = 1, SS = 2, DS = 3;

    logic [15:0] r [8];                 // AX CX DX BX SP BP SI DI
    logic [15:0] sr [4];                // ES CS SS DS
    logic [15:0] ip;
    logic        cf, pf, af, zf, sf, tf, ifl, df, of;

    wire [15:0] flags_w = {4'hf, of, df, ifl, tf, sf, zf, 1'b0, af, 1'b0, pf, 1'b1, cf};

    assign dbg_state = {r[AX], r[BX], r[CX], r[DX], sr[CS], sr[SS], sr[DS], sr[ES],
                        r[SP], r[BP], r[SI], r[DI], ip, flags_w};

    // A register by its ModRM number: word, or byte (AL CL DL BL AH CH DH BH)
    function automatic logic [15:0] rd(logic [2:0] i, logic w);
        if (w)
            return r[i];
        return {8'h00, i[2] ? r[i[1:0]][15:8] : r[i[1:0]][7:0]};
    endfunction

    // ---------------------------------------------------------------------
    // Decode

    typedef enum logic [2:0] {I_NONE, I_8, I_8SX, I_16, I_FAR, I_ENTER} imm_t;
    typedef enum logic [6:0] {
        C_NOP, C_ALU_EG, C_ALU_GE, C_ALU_AI, C_GRP1, C_TEST_EG, C_TEST_AI, C_XCHG_EG,
        C_MOV_EG, C_MOV_GE, C_MOV_ES, C_LEA, C_MOV_SE, C_POP_E, C_MOV_EI, C_MOV_RI, C_MOV_AM,
        C_INCDEC_R, C_PUSH_R, C_POP_R, C_PUSH_S, C_POP_S, C_XCHG_AR, C_CBW, C_CWD,
        C_LAHF, C_SAHF, C_PUSHF, C_POPF, C_FLAG, C_SALC, C_JCC, C_JMP, C_CALL, C_JMPF,
        C_CALLF, C_LOOP, C_RET, C_RETF, C_IRET, C_INT, C_INTO, C_IO, C_XLAT, C_HLT,
        C_STR, C_GRP2, C_GRP3, C_GRP4, C_GRP5, C_LXS, C_DAX, C_AAX, C_AAM, C_AAD,
        C_PUSHA, C_POPA, C_BOUND, C_PUSHI, C_IMULI, C_ENTER, C_LEAVE
    } cls_t;
    typedef struct packed {
        logic modrm;                    // a ModRM byte follows
        logic w;                        // word operands
        imm_t imm;
        logic rde;                      // the E operand is read
        cls_t cls;
    } dec_t;

    function automatic dec_t decode(logic [7:0] op, logic [2:0] rg);
        dec_t d;
        d.modrm = 0;
        d.w = op[0];
        d.imm = I_NONE;
        d.rde = 0;
        d.cls = C_NOP;
        if (op[7:6] == 2'b00 && op[2:0] <= 3'd5) begin
            case (op[2:1])
            2'b00: begin d.modrm = 1; d.rde = 1; d.cls = C_ALU_EG; end
            2'b01: begin d.modrm = 1; d.rde = 1; d.cls = C_ALU_GE; end
            default: begin d.imm = op[0] ? I_16 : I_8; d.cls = C_ALU_AI; end
            endcase
        end else
            casez (op)
            8'h06, 8'h0e, 8'h16, 8'h1e: d.cls = C_PUSH_S;
            8'h07, 8'h0f, 8'h17, 8'h1f: d.cls = C_POP_S;
            8'h27, 8'h2f: d.cls = C_DAX;
            8'h37, 8'h3f: d.cls = C_AAX;
            8'b0100_????: begin d.w = 1; d.cls = C_INCDEC_R; end
            8'b0101_0???: begin d.w = 1; d.cls = C_PUSH_R; end
            8'b0101_1???: begin d.w = 1; d.cls = C_POP_R; end
            8'h60: d.cls = C_PUSHA;
            8'h61: d.cls = C_POPA;
            8'h62: begin d.modrm = 1; d.rde = 1; d.w = 1; d.cls = C_BOUND; end
            8'h63, 8'h64, 8'h65, 8'h66, 8'h67: begin d.imm = I_8SX; d.cls = C_JCC; end
            8'h68: begin d.imm = I_16; d.cls = C_PUSHI; end
            8'h6a: begin d.imm = I_8SX; d.cls = C_PUSHI; end
            8'h69: begin d.modrm = 1; d.rde = 1; d.w = 1; d.imm = I_16; d.cls = C_IMULI; end
            8'h6b: begin d.modrm = 1; d.rde = 1; d.w = 1; d.imm = I_8SX; d.cls = C_IMULI; end
            8'b0110_11??: d.cls = C_STR;
            8'b0111_????: begin d.imm = I_8SX; d.cls = C_JCC; end
            8'h80, 8'h82: begin d.modrm = 1; d.rde = 1; d.w = 0; d.imm = I_8; d.cls = C_GRP1; end
            8'h81: begin d.modrm = 1; d.rde = 1; d.imm = I_16; d.cls = C_GRP1; end
            8'h83: begin d.modrm = 1; d.rde = 1; d.w = 1; d.imm = I_8SX; d.cls = C_GRP1; end
            8'h84, 8'h85: begin d.modrm = 1; d.rde = 1; d.cls = C_TEST_EG; end
            8'h86, 8'h87: begin d.modrm = 1; d.rde = 1; d.cls = C_XCHG_EG; end
            8'h88, 8'h89: begin d.modrm = 1; d.cls = C_MOV_EG; end
            8'h8a, 8'h8b: begin d.modrm = 1; d.rde = 1; d.cls = C_MOV_GE; end
            8'h8c: begin d.modrm = 1; d.w = 1; d.cls = C_MOV_ES; end
            8'h8d: begin d.modrm = 1; d.w = 1; d.cls = C_LEA; end
            8'h8e: begin d.modrm = 1; d.rde = 1; d.w = 1; d.cls = C_MOV_SE; end
            8'h8f: begin d.modrm = 1; d.w = 1; d.cls = C_POP_E; end
            8'h90, 8'h9b: d.cls = C_NOP;
            8'b1001_0???: begin d.w = 1; d.cls = C_XCHG_AR; end
            8'h98: d.cls = C_CBW;
            8'h99: d.cls = C_CWD;
            8'h9a: begin d.imm = I_FAR; d.cls = C_CALLF; end
            8'h9c: d.cls = C_PUSHF;
            8'h9d: d.cls = C_POPF;
            8'h9e: d.cls = C_SAHF;
            8'h9f: d.cls = C_LAHF;
            8'b1010_00??: begin d.imm = I_16; d.cls = C_MOV_AM; end
            8'ha8: begin d.imm = I_8; d.cls = C_TEST_AI; end
            8'ha9: begin d.imm = I_16; d.cls = C_TEST_AI; end
            8'b1010_01??, 8'b1010_101?, 8'b1010_11??: d.cls = C_STR;
            8'b1011_0???: begin d.w = 0; d.imm = I_8; d.cls = C_MOV_RI; end
            8'b1011_1???: begin d.w = 1; d.imm = I_16; d.cls = C_MOV_RI; end
            8'hc0, 8'hc1: begin d.modrm = 1; d.rde = 1; d.imm = I_8; d.cls = C_GRP2; end
            8'hc2: begin d.imm = I_16; d.cls = C_RET; end
            8'hc3: d.cls = C_RET;
            8'hc4, 8'hc5: begin d.modrm = 1; d.rde = 1; d.w = 1; d.cls = C_LXS; end
            8'hc6: begin d.modrm = 1; d.imm = I_8; d.cls = C_MOV_EI; end
            8'hc7: begin d.modrm = 1; d.imm = I_16; d.cls = C_MOV_EI; end
            8'hc8: begin d.imm = I_ENTER; d.cls = C_ENTER; end
            8'hc9: d.cls = C_LEAVE;
            8'hca: begin d.imm = I_16; d.cls = C_RETF; end
            8'hcb: d.cls = C_RETF;
            8'hcc: d.cls = C_INT;
            8'hcd: begin d.imm = I_8; d.cls = C_INT; end
            8'hce: d.cls = C_INTO;
            8'hcf: d.cls = C_IRET;
            8'b1101_00??: begin d.modrm = 1; d.rde = 1; d.cls = C_GRP2; end
            8'hd4: begin d.imm = I_8; d.cls = C_AAM; end
            8'hd5: begin d.imm = I_8; d.cls = C_AAD; end
            8'hd6: d.cls = C_SALC;
            8'hd7: d.cls = C_XLAT;
            8'b1101_1???: begin d.modrm = 1; d.cls = C_NOP; end    // ESC
            8'b1110_00??: begin d.imm = I_8SX; d.cls = C_LOOP; end
            8'b1110_01??: begin d.imm = I_8; d.cls = C_IO; end
            8'b1110_11??: d.cls = C_IO;
            8'he8: begin d.imm = I_16; d.cls = C_CALL; end
            8'he9: begin d.imm = I_16; d.cls = C_JMP; end
            8'hea: begin d.imm = I_FAR; d.cls = C_JMPF; end
            8'heb: begin d.imm = I_8SX; d.cls = C_JMP; end
            8'hf4: d.cls = C_HLT;
            8'hf5, 8'b1111_10??, 8'hfc, 8'hfd: d.cls = C_FLAG;
            8'hf6, 8'hf7: begin
                d.modrm = 1;
                d.rde = 1;
                d.cls = C_GRP3;
                if (rg[2:1] == 2'b00)
                    d.imm = op[0] ? I_16 : I_8;
            end
            8'hfe: begin d.modrm = 1; d.rde = 1; d.cls = C_GRP4; end
            8'hff: begin d.modrm = 1; d.rde = 1; d.cls = C_GRP5; end
            default: d.cls = C_NOP;
            endcase
        return d;
    endfunction

    // ---------------------------------------------------------------------
    // ALU

    typedef struct packed {
        logic [15:0] r;
        logic        c, a, o;
    } alu_t;

    localparam logic [2:0] A_ADD = 0, A_OR = 1, A_ADC = 2, A_SBB = 3, A_AND = 4, A_SUB = 5,
                           A_XOR = 6, A_CMP = 7;

    function automatic alu_t addsub(logic [15:0] a, logic [15:0] b, logic ci, logic sub, logic w);
        alu_t o;
        logic [16:0] s;
        logic [15:0] am, bm;
        logic        msb;
        am = w ? a : {8'h00, a[7:0]};
        bm = w ? b : {8'h00, b[7:0]};
        s = sub ? {1'b0, am} - {1'b0, bm} - 17'(ci) : {1'b0, am} + {1'b0, bm} + 17'(ci);
        o.r = w ? s[15:0] : {8'h00, s[7:0]};
        o.c = w ? s[16] : s[8];
        o.a = (am[4] ^ bm[4] ^ s[4]);
        msb = w ? 1'b1 : 1'b0;
        if (sub)
            o.o = w ? ((am[15] ^ bm[15]) & (am[15] ^ s[15])) : ((am[7] ^ bm[7]) & (am[7] ^ s[7]));
        else
            o.o = w ? (~(am[15] ^ bm[15]) & (am[15] ^ s[15])) : (~(am[7] ^ bm[7]) & (am[7] ^ s[7]));
        return o;
    endfunction

    function automatic alu_t alu(logic [2:0] op, logic [15:0] a, logic [15:0] b, logic w);
        alu_t o;
        logic [15:0] l;
        case (op)
        A_ADD: o = addsub(a, b, 1'b0, 1'b0, w);
        A_ADC: o = addsub(a, b, cf, 1'b0, w);
        A_SBB: o = addsub(a, b, cf, 1'b1, w);
        A_SUB, A_CMP: o = addsub(a, b, 1'b0, 1'b1, w);
        default: begin
            l = op == A_OR ? a | b : op == A_AND ? a & b : a ^ b;
            o.r = w ? l : {8'h00, l[7:0]};
            o.c = 0;
            o.a = 0;
            o.o = 0;
        end
        endcase
        return o;
    endfunction

    function automatic logic [17:0] shift1(logic [2:0] op, logic [15:0] v, logic ci, logic w);
        logic        m, c, o, nm, nm1;
        logic [15:0] n;
        m = w ? v[15] : v[7];
        case (op)
        3'd0: begin c = m;    n = w ? {v[14:0], m} : {8'h00, v[6:0], m}; end
        3'd1: begin c = v[0]; n = w ? {v[0], v[15:1]} : {8'h00, v[0], v[7:1]}; end
        3'd2: begin c = m;    n = w ? {v[14:0], ci} : {8'h00, v[6:0], ci}; end
        3'd3: begin c = v[0]; n = w ? {ci, v[15:1]} : {8'h00, ci, v[7:1]}; end
        3'd5: begin c = v[0]; n = w ? {1'b0, v[15:1]} : {8'h00, 1'b0, v[7:1]}; end
        3'd7: begin c = v[0]; n = w ? {v[15], v[15:1]} : {8'h00, v[7], v[7:1]}; end
        default: begin c = m; n = w ? {v[14:0], 1'b0} : {8'h00, v[6:0], 1'b0}; end
        endcase
        nm = w ? n[15] : n[7];
        nm1 = w ? n[14] : n[6];
        case (op)
        3'd1, 3'd3: o = nm ^ nm1;
        3'd5: o = m;
        3'd7: o = 0;
        default: o = nm ^ c;
        endcase
        return {n, c, o};
    endfunction

    function automatic logic cond(logic [3:0] cc);
        logic b;
        case (cc[3:1])
        3'd0: b = of;
        3'd1: b = cf;
        3'd2: b = zf;
        3'd3: b = cf | zf;
        3'd4: b = sf;
        3'd5: b = pf;
        3'd6: b = sf ^ of;
        default: b = zf | (sf ^ of);
        endcase
        return b ^ cc[0];
    endfunction

    function automatic logic [19:0] phys(logic [15:0] seg, logic [15:0] off);
        return {seg, 4'h0} + {4'h0, off};
    endfunction

    // ---------------------------------------------------------------------
    // State

    typedef enum logic [4:0] {
        S_BOUND, S_HLT, S_F, S_MEM0, S_MEM1, S_OPC, S_MODRM, S_D8, S_D16L, S_D16H,
        S_IMM, S_I8, S_I16L, S_I16H, S_I2L, S_I2H, S_I2B, S_RDE, S_EXEC, S_WBE, S_INT, S_INTA,
        S_DIVI, S_DIVF
    } st_t;
    st_t         st, fret, mret;
    logic  [3:0] step;
    logic  [7:0] fb;                    // the byte fetched
    logic  [7:0] opc /* verilator public_flat_rd */, modrm /* verilator public_flat_rd */;
    logic        pseg_v;                // a segment prefix: pseg
    logic  [1:0] pseg;
    logic  [1:0] prep;                  // 0 none, 2 REPNE, 3 REP/REPE
    logic [15:0] ip_start;              // the instruction's first prefix
    logic        tf_start;              // TF as the instruction began: trap after it
    logic        inhibit;               // no interrupt before the next instruction
    logic        in_insn;
    logic [15:0] ea_off;
    logic  [1:0] ea_s;
    logic  [7:0] tmp8;
    logic [15:0] imm, imm2;
    logic [15:0] ope;                   // the E operand
    logic        rde_load;              // the access under way reads it
    logic [15:0] res, opa, tseg, frame, tp;
    logic  [7:0] vec;
    logic  [4:0] cnt;
    logic  [7:0] sh_n;
    logic [15:0] sh_v;
    // The memory unit
    logic [15:0] mseg, moff, mwd, md;
    logic        mword, mwe, mio;
    // Multiplier
    logic signed [16:0] mul_a, mul_b;
    logic signed [33:0] prod;
    always_ff @(posedge clk)
        prod <= mul_a * mul_b;
    // Divider
    logic [16:0] dv_rem;
    logic [15:0] dv_q, dv_d;
    logic  [4:0] dv_n;
    logic        dv_nneg, dv_dneg, dv_aam, dv_w, dv_sgn;

    // The throttle's estimate
    logic  [7:0] th_acc;                // bytes accessed in this instruction
    logic  [7:0] th_extra;              // its execution's own clocks, beyond them
    function automatic logic [7:0] str_clocks(logic [2:0] k, logic wd);
        // (Intel's figures for a repeated iteration, times 1.4: what the
        // cycle-exact 8088 of kr260-pc takes over them, its 8-bit bus and
        // the DRAM refresh's stolen cycles)
        case (k)
        3'd0: return wd ? 8'd35 : 8'd24;        // MOVS
        3'd1: return wd ? 8'd42 : 8'd31;        // CMPS
        3'd2: return wd ? 8'd20 : 8'd14;        // STOS
        3'd3: return wd ? 8'd24 : 8'd18;        // LODS
        3'd4: return wd ? 8'd27 : 8'd21;        // SCAS
        default: return wd ? 8'd28 : 8'd17;     // INS, OUTS (the 186's)
        endcase
    endfunction

    dec_t dec;
    always_comb dec = decode(opc, modrm[5:3]);
    // The register writes of a clock, gathered (see the end of the steps):
    // port 1 a byte or word register, port 2 a word register, and SP by
    // spd (push, pop, RET's immediate, ENTER's frame)
    logic        rw1, rw2, spw;
    logic  [2:0] rw1_i, rw2_i;
    logic        rw1_w;
    logic [15:0] rw1_v, rw2_v, spd;
    wire  [15:0] sp_m2 = r[SP] - 16'd2;
    dec_t d_fb;                         // (the byte fetched, as an opcode)
    always_comb d_fb = decode(fb, 3'd0);
    wire         w = dec.w;
    wire   [2:0] reg_f = modrm[5:3];
    wire   [2:0] rm = modrm[2:0];
    wire         mod3 = modrm[7:6] == 2'b11;
    wire  [15:0] opg = rd(reg_f, w);
    wire  [15:0] acc = w ? r[AX] : {8'h00, r[AX][7:0]};
    wire  [15:0] eseg = sr[ea_s];
    wire  [15:0] dseg = sr[pseg_v ? pseg : 2'(DS)];
    wire  [15:0] delta = df ? (w ? 16'hfffe : 16'hffff) : (w ? 16'd2 : 16'd1);

    // The string instruction: 0 MOVS 1 CMPS 2 STOS 3 LODS 4 SCAS 5 INS 6 OUTS
    logic [2:0] str_k;
    always_comb
        case (opc[7:1])
        7'h52: str_k = 3'd0;
        7'h53: str_k = 3'd1;
        7'h55: str_k = 3'd2;
        7'h56: str_k = 3'd3;
        7'h57: str_k = 3'd4;
        7'h36: str_k = 3'd5;
        default: str_k = 3'd6;
        endcase
    wire str_si = str_k == 3'd0 || str_k == 3'd1 || str_k == 3'd3 || str_k == 3'd6;
    wire str_di = str_k == 3'd0 || str_k == 3'd1 || str_k == 3'd2 || str_k == 3'd4 || str_k == 3'd5;

    assign inst_done = (st == S_BOUND || st == S_HLT) && in_insn;
    assign halted = st == S_HLT;

    // ---------------------------------------------------------------------
    // The ALU: one, its operands chosen by the instruction

    logic  [2:0] alu_op;
    logic [15:0] alu_a, alu_b;
    logic        alu_w;
    alu_t        aluo;
    always_comb begin
        alu_op = A_ADD;
        alu_a = ope;
        alu_b = opg;
        alu_w = w;
        case (dec.cls)
        C_ALU_EG: alu_op = opc[5:3];
        C_ALU_GE: begin alu_op = opc[5:3]; alu_a = opg; alu_b = ope; end
        C_ALU_AI: begin alu_op = opc[5:3]; alu_a = acc; alu_b = imm; end
        C_GRP1: begin alu_op = reg_f; alu_b = imm; end
        C_TEST_EG: alu_op = A_AND;
        C_TEST_AI: begin alu_op = A_AND; alu_a = acc; alu_b = imm; end
        C_STR: begin alu_op = A_SUB; alu_a = step == 4'd2 ? opa : acc; alu_b = md; end
        C_GRP3:
            if (reg_f == 3'd3) begin
                alu_op = A_SUB;
                alu_a = 16'd0;
                alu_b = ope;
            end else begin
                alu_op = A_AND;
                alu_b = imm;
            end
        C_INCDEC_R: begin
            alu_op = opc[3] ? A_SUB : A_ADD;
            alu_a = r[opc[2:0]];
            alu_b = 16'd1;
            alu_w = 1;
        end
        C_GRP4, C_GRP5: begin alu_op = reg_f[0] ? A_SUB : A_ADD; alu_b = 16'd1; end
        C_AAD: begin alu_a = {8'h00, r[AX][7:0]}; alu_b = {8'h00, prod[7:0]}; alu_w = 0; end
        default: ;
        endcase
        aluo = alu(alu_op, alu_a, alu_b, alu_w);
    end

    // ---------------------------------------------------------------------
    // The bus

    logic [15:0] a_seg, a_off;
    always_comb begin
        m_req = 0;
        m_io = 0;
        m_we = 0;
        m_inta = 0;
        m_wdata = mwd[7:0];
        a_seg = sr[CS];
        a_off = ip;
        case (st)
        S_F: m_req = 1;
        S_MEM0: begin
            m_req = 1;
            m_io = mio;
            m_we = mwe;
            a_seg = mseg;
            a_off = moff;
        end
        S_MEM1: begin
            m_req = 1;
            m_io = mio;
            m_we = mwe;
            a_seg = mseg;
            a_off = moff + 16'd1;
            m_wdata = mwd[15:8];
        end
        S_INTA: begin
            m_req = 1;
            m_inta = 1;
        end
        default: ;
        endcase
        m_addr = m_io ? {4'h0, a_off} : phys(a_seg, a_off);
    end

    // ---------------------------------------------------------------------
    // The steps

    task automatic fetch(input st_t ret);
        fret <= ret;
        st <= S_F;
    endtask
    task automatic mem(input logic [15:0] seg, input logic [15:0] off, input logic wd, input logic we,
                       input logic io, input logic [15:0] data, input st_t ret, input logic [3:0] nstep);
        mseg <= seg;
        moff <= off;
        mword <= wd;
        mwe <= we;
        mio <= io;
        mwd <= data;
        mret <= ret;
        step <= nstep;
        st <= S_MEM0;
    endtask
    task automatic push(input logic [15:0] v, input st_t ret, input logic [3:0] nstep);
        spw = 1;
        spd = 16'hfffe;
        mem(sr[SS], sp_m2, 1'b1, 1'b1, 1'b0, v, ret, nstep);
    endtask
    task automatic pop(input st_t ret, input logic [3:0] nstep);
        spw = 1;
        spd = 16'd2;
        mem(sr[SS], r[SP], 1'b1, 1'b0, 1'b0, 16'd0, ret, nstep);
    endtask
    task automatic wr1(input logic [2:0] i, input logic wd, input logic [15:0] v);
        rw1 = 1;
        rw1_i = i;
        rw1_w = wd;
        rw1_v = v;
    endtask
    task automatic wr2(input logic [2:0] i, input logic [15:0] v);
        rw2 = 1;
        rw2_i = i;
        rw2_v = v;
    endtask
    task automatic szp(input logic [15:0] v, input logic wd);
        zf <= wd ? v == 16'd0 : v[7:0] == 8'd0;
        sf <= wd ? v[15] : v[7];
        pf <= ~^v[7:0];
    endtask
    task automatic setf(input logic wd);
        cf <= aluo.c;
        af <= aluo.a;
        of <= aluo.o;
        szp(aluo.r, wd);
    endtask
    task automatic setf_nc(input logic wd);      // (INC, DEC: CF stays)
        af <= aluo.a;
        of <= aluo.o;
        szp(aluo.r, wd);
    endtask
    task automatic load_flags(input logic [15:0] v);
        of <= v[11];
        df <= v[10];
        ifl <= v[9];
        tf <= v[8];
        sf <= v[7];
        zf <= v[6];
        af <= v[4];
        pf <= v[2];
        cf <= v[0];
    endtask
    task automatic wr_e(input logic [15:0] v);
        res <= v;
        st <= S_WBE;
    endtask
    task automatic done();
        st <= S_BOUND;
    endtask
    task automatic interrupt(input logic [7:0] v);
        vec <= v;
        step <= 0;
        st <= S_INT;
    endtask

    always_ff @(posedge clk) begin
        logic [9:0] tc;
        th_valid <= 0;
        if (m_req && m_ack && th_acc != 8'hff)
            th_acc <= th_acc + 1'b1;
        if ((st == S_BOUND || st == S_HLT) && in_insn) begin
            tc = {th_acc, 2'b00} + 10'd2 + 10'(th_extra);
            th_cost <= tc[9:8] != 0 ? 8'hff : tc[7:0];
            th_valid <= 1;
            th_acc <= 0;
            th_extra <= 0;
        end
        if (st == S_EXEC && dec.cls == C_STR && step == 4'd4) begin
            th_cost <= str_clocks(str_k, w);
            th_valid <= 1;
            th_acc <= 0;
        end
        if (st == S_EXEC && step == 4'd0)
            case (dec.cls)
            C_GRP3: if (reg_f[2]) th_extra <= reg_f[1] ? 8'd150 : 8'd100;   // DIV, MUL
            C_IMULI: th_extra <= 8'd100;
            C_AAM: th_extra <= 8'd80;
            C_AAD: th_extra <= 8'd55;
            C_GRP2: th_extra <= opc[4] && !opc[1] ? 8'd0 : {r[CX][5:0], 2'b00};
            default: ;
            endcase
        if (rst || ld_en) begin
            th_acc <= 0;
            th_extra <= 0;
        end
    end

    always_ff @(posedge clk) begin
        logic [17:0] s1;
        logic [15:0] t16, base;
        logic [31:0] num;
        logic [15:0] q;
        logic        j;

        rw1 = 0;
        rw2 = 0;
        spw = 0;
        rw1_i = 0;
        rw1_w = 0;
        rw1_v = 0;
        rw2_i = 0;
        rw2_v = 0;
        spd = 0;

        case (st)
        // ---- Between instructions: the trap, an interrupt, or the next one
        S_BOUND: begin
            in_insn <= 0;
            if (!stall) begin
                if (!inhibit && tf_start)
                    interrupt(8'd1);
                else if (!inhibit && intr && ifl) begin
                    step <= 0;
                    st <= S_INTA;
                end else begin
                    inhibit <= 0;
                    pseg_v <= 0;
                    prep <= 0;
                    ip_start <= ip;
                    tf_start <= tf;
                    in_insn <= 1;
                    fetch(S_OPC);
                end
            end
        end
        S_HLT: begin
            in_insn <= 0;
            if (intr && ifl)
                st <= S_BOUND;
        end

        // ---- Memory
        S_F:
            if (m_ack) begin
                fb <= m_rdata;
                ip <= ip + 16'd1;
                st <= fret;
            end
        S_MEM0:
            if (m_ack) begin
                if (mword) begin
                    md[7:0] <= m_rdata;
                    st <= S_MEM1;
                end else begin
                    md <= {8'h00, m_rdata};
                    if (rde_load)
                        ope <= {8'h00, m_rdata};
                    rde_load <= 0;
                    st <= mret;
                end
            end
        S_MEM1:
            if (m_ack) begin
                md[15:8] <= m_rdata;
                if (rde_load)
                    ope <= {m_rdata, md[7:0]};
                rde_load <= 0;
                st <= mret;
            end
        S_INTA:
            if (m_ack) begin
                if (step == 0)
                    step <= 1;
                else
                    interrupt(m_rdata);
            end

        // ---- The instruction's bytes
        S_OPC:
            case (fb)
            8'h26, 8'h2e, 8'h36, 8'h3e: begin
                pseg_v <= 1;
                pseg <= fb[4:3];
                fetch(S_OPC);
            end
            8'hf0, 8'hf1: fetch(S_OPC);
            8'hf2, 8'hf3: begin
                prep <= fb[1:0];
                fetch(S_OPC);
            end
            default: begin
                opc <= fb;
                if (d_fb.modrm)
                    fetch(S_MODRM);
                else
                    st <= S_IMM;
            end
            endcase
        S_MODRM: begin
            modrm <= fb;
            case (fb[2:0])
            3'd0: base = r[BX] + r[SI];
            3'd1: base = r[BX] + r[DI];
            3'd2: base = r[BP] + r[SI];
            3'd3: base = r[BP] + r[DI];
            3'd4: base = r[SI];
            3'd5: base = r[DI];
            3'd6: base = fb[7:6] == 2'b00 ? 16'd0 : r[BP];
            default: base = r[BX];
            endcase
            ea_off <= base;
            if (pseg_v)
                ea_s <= pseg;
            else
                ea_s <= fb[2:1] == 2'b01 || (fb[2:0] == 3'd6 && fb[7:6] != 2'b00) ? 2'(SS) : 2'(DS);
            case (fb[7:6])
            2'b00: if (fb[2:0] == 3'd6) fetch(S_D16L); else st <= S_IMM;
            2'b01: fetch(S_D8);
            2'b10: fetch(S_D16L);
            default: st <= S_IMM;
            endcase
        end
        S_D8: begin
            ea_off <= ea_off + {{8{fb[7]}}, fb};
            st <= S_IMM;
        end
        S_D16L: begin
            tmp8 <= fb;
            fetch(S_D16H);
        end
        S_D16H: begin
            ea_off <= ea_off + {fb, tmp8};
            st <= S_IMM;
        end
        S_IMM:
            case (dec.imm)
            I_NONE: st <= S_RDE;
            I_8, I_8SX: fetch(S_I8);
            default: fetch(S_I16L);
            endcase
        S_I8: begin
            imm <= dec.imm == I_8SX ? {{8{fb[7]}}, fb} : {8'h00, fb};
            st <= S_RDE;
        end
        S_I16L: begin
            imm[7:0] <= fb;
            fetch(S_I16H);
        end
        S_I16H: begin
            imm[15:8] <= fb;
            if (dec.imm == I_FAR)
                fetch(S_I2L);
            else if (dec.imm == I_ENTER)
                fetch(S_I2B);
            else
                st <= S_RDE;
        end
        S_I2L: begin
            imm2[7:0] <= fb;
            fetch(S_I2H);
        end
        S_I2H: begin
            imm2[15:8] <= fb;
            st <= S_RDE;
        end
        S_I2B: begin
            imm2 <= {8'h00, fb};
            st <= S_RDE;
        end
        S_RDE:
            if (dec.rde && !mod3) begin
                rde_load <= 1;
                mem(eseg, ea_off, w, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd0);
            end else begin
                ope <= rd(rm, w);
                step <= 0;
                st <= S_EXEC;
            end

        // ---- Writing the E operand (res), the instruction's end
        S_WBE:
            if (mod3) begin
                wr1(rm, w, res);
                done();
            end else
                mem(eseg, ea_off, w, 1'b1, 1'b0, res, S_BOUND, 4'd0);

        // ---- Interrupts: flags, CS and IP onto the stack, the vector
        S_INT:
            case (step)
            4'd0: begin
                push(flags_w, S_INT, 4'd1);
                ifl <= 0;
                tf <= 0;
                tf_start <= 0;
            end
            4'd1: push(sr[CS], S_INT, 4'd2);
            4'd2: push(ip, S_INT, 4'd3);
            4'd3: mem(16'd0, {6'd0, vec, 2'b00}, 1'b1, 1'b0, 1'b0, 16'd0, S_INT, 4'd4);
            4'd4: begin
                ip <= md;
                mem(16'd0, {6'd0, vec, 2'b10}, 1'b1, 1'b0, 1'b0, 16'd0, S_INT, 4'd5);
            end
            default: begin
                sr[CS] <= md;
                done();
            end
            endcase

        // ---- The divider (DIV, IDIV, AAM): a quotient bit a clock, then the
        // results (or the divide error)
        S_DIVI: begin
            if ({dv_rem[15:0], dv_q[15]} >= {1'b0, dv_d}) begin
                dv_rem <= {dv_rem[15:0], dv_q[15]} - {1'b0, dv_d};
                dv_q <= {dv_q[14:0], 1'b1};
            end else begin
                dv_rem <= {dv_rem[15:0], dv_q[15]};
                dv_q <= {dv_q[14:0], 1'b0};
            end
            dv_n <= dv_n - 1'b1;
            if (dv_n == 5'd1)
                st <= S_DIVF;
        end
        S_DIVF: begin
            q = dv_w ? dv_q : {8'h00, dv_q[7:0]};
            t16 = dv_rem[15:0];
            if (dv_aam) begin
                wr1(3'(AX), 1'b1, {q[7:0], t16[7:0]});
                szp({8'h00, t16[7:0]}, 1'b0);
                done();
            end else if (dv_sgn && (dv_w ? q[15] : q[7]))
                interrupt(8'd0);
            else begin
                if (dv_nneg ^ dv_dneg)
                    q = -q;
                if (dv_nneg)
                    t16 = -t16;
                if (dv_w) begin
                    wr1(3'(AX), 1'b1, q);
                    wr2(3'(DX), t16);
                end else
                    wr1(3'(AX), 1'b1, {t16[7:0], q[7:0]});
                done();
            end
        end

        // ---- The instructions
        S_EXEC:
            case (dec.cls)
            C_NOP: done();
            C_ALU_EG: begin
                setf(w);
                if (opc[5:3] != A_CMP)
                    wr_e(aluo.r);
                else
                    done();
            end
            C_ALU_GE: begin
                setf(w);
                if (opc[5:3] != A_CMP)
                    wr1(reg_f, w, aluo.r);
                done();
            end
            C_ALU_AI: begin
                setf(w);
                if (opc[5:3] != A_CMP)
                    wr1(3'd0, w, aluo.r);
                done();
            end
            C_GRP1: begin
                setf(w);
                if (reg_f != A_CMP)
                    wr_e(aluo.r);
                else
                    done();
            end
            C_TEST_EG, C_TEST_AI: begin
                setf(w);
                done();
            end
            C_XCHG_EG: begin
                wr1(reg_f, w, ope);
                wr_e(opg);
            end
            C_MOV_EG: wr_e(opg);
            C_MOV_GE: begin
                wr1(reg_f, w, ope);
                done();
            end
            C_MOV_ES: wr_e(sr[reg_f[1:0]]);
            C_LEA: begin
                wr1(reg_f, 1'b1, ea_off);
                done();
            end
            C_MOV_SE: begin
                sr[reg_f[1:0]] <= ope;
                inhibit <= 1;
                done();
            end
            C_POP_E:
                if (step == 0)
                    pop(S_EXEC, 4'd1);
                else
                    wr_e(md);
            C_MOV_EI: wr_e(imm);
            C_MOV_RI: begin
                wr1(opc[2:0], opc[3], imm);
                done();
            end
            C_MOV_AM:
                if (opc[1])
                    mem(dseg, imm, w, 1'b1, 1'b0, acc, S_BOUND, 4'd0);
                else if (step == 0)
                    mem(dseg, imm, w, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd1);
                else begin
                    wr1(3'd0, w, md);
                    done();
                end
            C_INCDEC_R: begin
                setf_nc(1'b1);
                wr1(opc[2:0], 1'b1, aluo.r);
                done();
            end
            C_PUSH_R: push(opc[2:0] == 3'(SP) ? sp_m2 : r[opc[2:0]], S_BOUND, 4'd0);
            C_POP_R:
                if (step == 0)
                    pop(S_EXEC, 4'd1);
                else begin
                    wr1(opc[2:0], 1'b1, md);
                    done();
                end
            C_PUSH_S: push(sr[opc[4:3]], S_BOUND, 4'd0);
            C_POP_S:
                if (step == 0)
                    pop(S_EXEC, 4'd1);
                else begin
                    sr[opc[4:3]] <= md;
                    inhibit <= 1;
                    done();
                end
            C_XCHG_AR: begin
                wr1(3'(AX), 1'b1, r[opc[2:0]]);
                wr2(opc[2:0], r[AX]);
                done();
            end
            C_CBW: begin
                wr1(3'd4, 1'b0, {8'h00, {8{r[AX][7]}}});
                done();
            end
            C_CWD: begin
                wr1(3'(DX), 1'b1, {16{r[AX][15]}});
                done();
            end
            C_LAHF: begin
                wr1(3'd4, 1'b0, {8'h00, sf, zf, 1'b0, af, 1'b0, pf, 1'b1, cf});
                done();
            end
            C_SAHF: begin
                sf <= r[AX][15];
                zf <= r[AX][14];
                af <= r[AX][12];
                pf <= r[AX][10];
                cf <= r[AX][8];
                done();
            end
            C_PUSHF: push(flags_w, S_BOUND, 4'd0);
            C_POPF:
                if (step == 0)
                    pop(S_EXEC, 4'd1);
                else begin
                    load_flags(md);
                    done();
                end
            C_FLAG: begin
                case (opc)
                8'hf5: cf <= !cf;
                8'hf8: cf <= 0;
                8'hf9: cf <= 1;
                8'hfa: ifl <= 0;
                8'hfb: begin ifl <= 1; inhibit <= 1; end
                8'hfc: df <= 0;
                default: df <= 1;
                endcase
                done();
            end
            C_SALC: begin
                wr1(3'd0, 1'b0, {8'h00, {8{cf}}});
                done();
            end
            C_JCC: begin
                if (cond(opc[3:0]))
                    ip <= ip + imm;
                done();
            end
            C_JMP: begin
                ip <= ip + imm;
                done();
            end
            C_CALL:
                if (step == 0)
                    push(ip, S_EXEC, 4'd1);
                else begin
                    ip <= ip + imm;
                    done();
                end
            C_JMPF: begin
                ip <= imm;
                sr[CS] <= imm2;
                done();
            end
            C_CALLF:
                case (step)
                4'd0: push(sr[CS], S_EXEC, 4'd1);
                4'd1: push(ip, S_EXEC, 4'd2);
                default: begin
                    ip <= imm;
                    sr[CS] <= imm2;
                    done();
                end
                endcase
            C_LOOP: begin
                t16 = r[CX] - 16'd1;
                case (opc[1:0])
                2'd0: j = t16 != 0 && !zf;
                2'd1: j = t16 != 0 && zf;
                2'd2: j = t16 != 0;
                default: j = r[CX] == 0;
                endcase
                if (opc[1:0] != 2'd3)
                    wr1(3'(CX), 1'b1, t16);
                if (j)
                    ip <= ip + imm;
                done();
            end
            C_RET:
                if (step == 0)
                    pop(S_EXEC, 4'd1);
                else begin
                    ip <= md;
                    if (!opc[0]) begin
                        spw = 1;
                        spd = imm;
                    end
                    done();
                end
            C_RETF:
                case (step)
                4'd0: pop(S_EXEC, 4'd1);
                4'd1: begin
                    ip <= md;
                    pop(S_EXEC, 4'd2);
                end
                default: begin
                    sr[CS] <= md;
                    if (!opc[0]) begin
                        spw = 1;
                        spd = imm;
                    end
                    done();
                end
                endcase
            C_IRET:
                case (step)
                4'd0: pop(S_EXEC, 4'd1);
                4'd1: begin
                    ip <= md;
                    pop(S_EXEC, 4'd2);
                end
                4'd2: begin
                    sr[CS] <= md;
                    pop(S_EXEC, 4'd3);
                end
                default: begin
                    load_flags(md);
                    done();
                end
                endcase
            C_INT: interrupt(opc[0] ? imm[7:0] : 8'd3);
            C_INTO:
                if (of)
                    interrupt(8'd4);
                else
                    done();
            C_IO: begin
                t16 = opc[3] ? r[DX] : imm;
                if (opc[1])
                    mem(16'd0, t16, w, 1'b1, 1'b1, acc, S_BOUND, 4'd0);
                else if (step == 0)
                    mem(16'd0, t16, w, 1'b0, 1'b1, 16'd0, S_EXEC, 4'd1);
                else begin
                    wr1(3'd0, w, md);
                    done();
                end
            end
            C_XLAT:
                if (step == 0)
                    mem(dseg, r[BX] + {8'h00, r[AX][7:0]}, 1'b0, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd1);
                else begin
                    wr1(3'd0, 1'b0, md);
                    done();
                end
            C_HLT: st <= S_HLT;
            C_STR:
                case (step)
                4'd0:
                    if (prep != 0 && r[CX] == 0)
                        done();
                    else if (stall)
                        ;                       // (the throttle, between iterations too)
                    else
                        case (str_k)
                        3'd2: mem(sr[ES], r[DI], w, 1'b1, 1'b0, acc, S_EXEC, 4'd4);
                        3'd4: mem(sr[ES], r[DI], w, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd3);
                        3'd5: mem(16'd0, r[DX], w, 1'b0, 1'b1, 16'd0, S_EXEC, 4'd1);
                        default: mem(dseg, r[SI], w, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd1);
                        endcase
                4'd1:
                    case (str_k)
                    3'd1: begin
                        opa <= md;
                        mem(sr[ES], r[DI], w, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd2);
                    end
                    3'd3: begin
                        wr1(3'd0, w, md);
                        step <= 4'd4;
                    end
                    3'd6: mem(16'd0, r[DX], w, 1'b1, 1'b1, md, S_EXEC, 4'd4);
                    default: mem(sr[ES], r[DI], w, 1'b1, 1'b0, md, S_EXEC, 4'd4);
                    endcase
                4'd2, 4'd3: begin
                    // (CMPS: opa - md; SCAS: the accumulator - md)
                    setf(w);
                    step <= 4'd4;
                end
                default: begin
                    if (str_si)
                        r[SI] <= r[SI] + delta;
                    if (str_di)
                        r[DI] <= r[DI] + delta;
                    if (prep == 0)
                        done();
                    else begin
                        r[CX] <= r[CX] - 16'd1;
                        if (r[CX] == 16'd1 || ((str_k == 3'd1 || str_k == 3'd4) && zf != prep[0]))
                            done();
                        else if (intr && ifl) begin
                            // (to be taken now, then the instruction again)
                            ip <= ip_start;
                            done();
                        end else
                            step <= 4'd0;
                    end
                end
                endcase
            C_GRP2:
                case (step)
                4'd0: begin
                    t16 = {8'h00, opc[4] ? (opc[1] ? r[CX][7:0] : 8'd1) : imm[7:0]};
                    if (SHIFT_MASK)
                        t16[7:5] = 0;
                    sh_v <= ope;
                    sh_n <= t16[7:0];
                    if (t16[7:0] == 0)
                        done();
                    else if (reg_f == 3'd6)
                        step <= 4'd2;
                    else
                        step <= 4'd1;
                end
                4'd1: begin
                    s1 = shift1(reg_f, sh_v, cf, w);
                    sh_v <= s1[17:2];
                    cf <= s1[1];
                    of <= s1[0];
                    sh_n <= sh_n - 1'b1;
                    if (sh_n == 8'd1)
                        step <= 4'd2;
                end
                default: begin
                    // SETMO (/6, undocumented): all ones
                    t16 = reg_f == 3'd6 ? (w ? 16'hffff : 16'h00ff) : sh_v;
                    if (reg_f == 3'd6) begin
                        cf <= 0;
                        of <= 0;
                    end
                    if (reg_f[2]) begin
                        szp(t16, w);
                        af <= 0;
                    end
                    wr_e(t16);
                end
                endcase
            C_GRP3:
                case (reg_f)
                3'd0, 3'd1: begin
                    setf(w);
                    done();
                end
                3'd2: wr_e(~ope);
                3'd3: begin
                    setf(w);
                    wr_e(aluo.r);
                end
                3'd4, 3'd5:
                    case (step)
                    4'd0: begin
                        if (w) begin
                            mul_a <= {reg_f[0] & r[AX][15], r[AX]};
                            mul_b <= {reg_f[0] & ope[15], ope};
                        end else begin
                            mul_a <= {{9{reg_f[0] & r[AX][7]}}, r[AX][7:0]};
                            mul_b <= {{9{reg_f[0] & ope[7]}}, ope[7:0]};
                        end
                        step <= 4'd1;
                    end
                    4'd1: step <= 4'd2;
                    default: begin
                        wr1(3'(AX), 1'b1, prod[15:0]);
                        if (w) begin
                            wr2(3'(DX), prod[31:16]);
                            j = reg_f[0] ? prod[31:16] != {16{prod[15]}} : prod[31:16] != 0;
                        end else
                            j = reg_f[0] ? prod[15:8] != {8{prod[7]}} : prod[15:8] != 0;
                        cf <= j;
                        of <= j;
                        done();
                    end
                    endcase
                default: begin
                    // DIV, IDIV: the magnitudes, then S_DIVI
                    dv_aam <= 0;
                    dv_w <= w;
                    dv_sgn <= reg_f[0];
                    if (w) begin
                        num = {r[DX], r[AX]};
                        t16 = ope;
                        dv_nneg <= reg_f[0] & num[31];
                        dv_dneg <= reg_f[0] & t16[15];
                        if (reg_f[0] & num[31])
                            num = -num;
                        if (reg_f[0] & t16[15])
                            t16 = -t16;
                        dv_rem <= {1'b0, num[31:16]};
                        dv_q <= num[15:0];
                        dv_d <= t16;
                        dv_n <= 5'd16;
                        j = num[31:16] >= t16;
                    end else begin
                        num = {16'd0, r[AX]};
                        t16 = {8'h00, ope[7:0]};
                        dv_nneg <= reg_f[0] & num[15];
                        dv_dneg <= reg_f[0] & t16[7];
                        if (reg_f[0] & num[15])
                            num[15:0] = -num[15:0];
                        if (reg_f[0] & t16[7])
                            t16[7:0] = -t16[7:0];
                        dv_rem <= {9'd0, num[15:8]};
                        dv_q <= {num[7:0], 8'h00};
                        dv_d <= t16;
                        dv_n <= 5'd8;
                        j = num[15:8] >= t16[7:0];
                    end
                    if (j)
                        interrupt(8'd0);
                    else
                        st <= S_DIVI;
                end
                endcase
            C_GRP4:
                if (reg_f[2:1] == 2'b00) begin
                    setf_nc(1'b0);
                    wr_e(aluo.r);
                end else
                    done();
            C_GRP5:
                case (reg_f)
                3'd0, 3'd1: begin
                    setf_nc(1'b1);
                    wr_e(aluo.r);
                end
                3'd2:
                    if (step == 0)
                        push(ip, S_EXEC, 4'd1);
                    else begin
                        ip <= ope;
                        done();
                    end
                3'd3:
                    case (step)
                    4'd0: mem(eseg, ea_off + 16'd2, 1'b1, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd1);
                    4'd1: begin
                        tseg <= md;
                        push(sr[CS], S_EXEC, 4'd2);
                    end
                    4'd2: push(ip, S_EXEC, 4'd3);
                    default: begin
                        sr[CS] <= tseg;
                        ip <= ope;
                        done();
                    end
                    endcase
                3'd4: begin
                    ip <= ope;
                    done();
                end
                3'd5:
                    if (step == 0)
                        mem(eseg, ea_off + 16'd2, 1'b1, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd1);
                    else begin
                        sr[CS] <= md;
                        ip <= ope;
                        done();
                    end
                default: push(mod3 && rm == 3'(SP) ? sp_m2 : ope, S_BOUND, 4'd0);
                endcase
            C_LXS:
                if (step == 0) begin
                    wr1(reg_f, 1'b1, ope);
                    mem(eseg, ea_off + 16'd2, 1'b1, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd1);
                end else begin
                    // (constant indices: Gowin's synthesis lost LDS's write
                    // as sr[opc[0] ? 2'(DS) : 2'(ES)] <= md, LES's worked)
                    if (opc[0])
                        sr[DS] <= md;
                    else
                        sr[ES] <= md;
                    done();
                end
            C_DAX: begin
                // DAA, DAS (opc[3])
                t16 = {8'h00, r[AX][7:0]};
                if (r[AX][3:0] > 4'd9 || af) begin
                    t16[7:0] = opc[3] ? t16[7:0] - 8'd6 : t16[7:0] + 8'd6;
                    af <= 1;
                end else
                    af <= 0;
                // (the 8088's: past 9Fh, not 99h, with AF set)
                if (r[AX][7:0] > (af ? 8'h9f : 8'h99) || cf) begin
                    t16[7:0] = opc[3] ? t16[7:0] - 8'h60 : t16[7:0] + 8'h60;
                    cf <= 1;
                end else
                    cf <= 0;
                wr1(3'd0, 1'b0, t16);
                szp(t16, 1'b0);
                done();
            end
            C_AAX: begin
                // AAA, AAS (opc[3])
                if (r[AX][3:0] > 4'd9 || af) begin
                    t16[7:0] = opc[3] ? r[AX][7:0] - 8'd6 : r[AX][7:0] + 8'd6;
                    wr1(3'(AX), 1'b1, {opc[3] ? r[AX][15:8] - 8'd1 : r[AX][15:8] + 8'd1, 4'h0, t16[3:0]});
                    af <= 1;
                    cf <= 1;
                end else begin
                    wr1(3'd0, 1'b0, {12'h000, r[AX][3:0]});
                    af <= 0;
                    cf <= 0;
                end
                done();
            end
            C_AAM:
                if (imm[7:0] == 0) begin
                    szp(16'd0, 1'b0);       // (as the 8088 leaves them)
                    interrupt(8'd0);
                end else begin
                    dv_aam <= 1;
                    dv_w <= 0;
                    dv_rem <= 17'd0;
                    dv_q <= {r[AX][7:0], 8'h00};
                    dv_d <= {8'h00, imm[7:0]};
                    dv_n <= 5'd8;
                    st <= S_DIVI;
                end
            C_AAD:
                case (step)
                4'd0: begin
                    mul_a <= {9'd0, r[AX][15:8]};
                    mul_b <= {9'd0, imm[7:0]};
                    step <= 4'd1;
                end
                4'd1: step <= 4'd2;
                default: begin
                    setf(1'b0);
                    wr1(3'(AX), 1'b1, {8'h00, aluo.r[7:0]});
                    done();
                end
                endcase
            C_PUSHA:
                if (step == 0) begin
                    tp <= r[SP];
                    cnt <= 5'd1;
                    push(r[AX], S_EXEC, 4'd1);
                end else begin
                    cnt <= cnt + 1'b1;
                    if (cnt == 5'd8)
                        done();
                    else
                        push(cnt[2:0] == 3'(SP) ? tp : r[cnt[2:0]], S_EXEC, 4'd1);
                end
            C_POPA:
                if (step == 0) begin
                    cnt <= 5'd7;
                    pop(S_EXEC, 4'd1);
                end else begin
                    if (cnt[2:0] != 3'(SP))
                        wr1(cnt[2:0], 1'b1, md);
                    cnt <= cnt - 1'b1;
                    if (cnt == 5'd0)
                        done();
                    else
                        pop(S_EXEC, 4'd1);
                end
            C_BOUND:
                if (step == 0)
                    mem(eseg, ea_off + 16'd2, 1'b1, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd1);
                else if ($signed(opg) < $signed(ope) || $signed(opg) > $signed(md)) begin
                    ip <= ip_start;
                    interrupt(8'd5);
                end else
                    done();
            C_PUSHI: push(imm, S_BOUND, 4'd0);
            C_IMULI:
                case (step)
                4'd0: begin
                    mul_a <= {ope[15], ope};
                    mul_b <= {imm[15], imm};
                    step <= 4'd1;
                end
                4'd1: step <= 4'd2;
                default: begin
                    wr1(reg_f, 1'b1, prod[15:0]);
                    j = prod[31:16] != {16{prod[15]}};
                    cf <= j;
                    of <= j;
                    done();
                end
                endcase
            C_ENTER:
                case (step)
                4'd0: begin
                    tp <= r[BP];
                    push(r[BP], S_EXEC, 4'd1);
                end
                4'd1: begin
                    frame <= r[SP];
                    cnt <= imm2[4:0] - 1'b1;
                    step <= imm2[4:0] == 0 ? 4'd4 : 4'd2;
                end
                4'd2:
                    if (cnt == 0)
                        push(frame, S_EXEC, 4'd4);
                    else begin
                        tp <= tp - 16'd2;
                        mem(sr[SS], tp - 16'd2, 1'b1, 1'b0, 1'b0, 16'd0, S_EXEC, 4'd3);
                    end
                4'd3: begin
                    cnt <= cnt - 1'b1;
                    push(md, S_EXEC, 4'd2);
                end
                default: begin
                    wr1(3'(BP), 1'b1, frame);
                    spw = 1;
                    spd = -imm;
                    done();
                end
                endcase
            C_LEAVE:
                case (step)
                4'd0: begin
                    wr1(3'(SP), 1'b1, r[BP]);
                    step <= 4'd1;
                end
                4'd1: pop(S_EXEC, 4'd2);
                default: begin
                    wr1(3'(BP), 1'b1, md);
                    done();
                end
                endcase
            default: done();
            endcase
        default: st <= S_BOUND;
        endcase

        // The register writes gathered above
        if (spw)
            r[SP] <= r[SP] + spd;
        if (rw2)
            r[rw2_i] <= rw2_v;
        if (rw1) begin
            if (rw1_w)
                r[rw1_i] <= rw1_v;
            else if (rw1_i[2])
                r[rw1_i[1:0]][15:8] <= rw1_v[7:0];
            else
                r[rw1_i[1:0]][7:0] <= rw1_v[7:0];
        end

        if (rst || ld_en) begin
            st <= S_BOUND;
            in_insn <= 0;
            inhibit <= 0;
            tf_start <= 0;
            rde_load <= 0;
            pseg_v <= 0;
            prep <= 0;
            if (ld_en) begin
                r[AX] <= ld_state[223:208];
                r[BX] <= ld_state[207:192];
                r[CX] <= ld_state[191:176];
                r[DX] <= ld_state[175:160];
                sr[CS] <= ld_state[159:144];
                sr[SS] <= ld_state[143:128];
                sr[DS] <= ld_state[127:112];
                sr[ES] <= ld_state[111:96];
                r[SP] <= ld_state[95:80];
                r[BP] <= ld_state[79:64];
                r[SI] <= ld_state[63:48];
                r[DI] <= ld_state[47:32];
                ip <= ld_state[31:16];
                load_flags(ld_state[15:0]);
            end else begin
                for (int i = 0; i < 8; i++)
                    r[i] <= 0;
                sr[ES] <= 0;
                sr[CS] <= 16'hffff;
                sr[SS] <= 0;
                sr[DS] <= 0;
                ip <= 0;
                load_flags(16'd0);
            end
        end
    end
endmodule

`default_nettype wire
