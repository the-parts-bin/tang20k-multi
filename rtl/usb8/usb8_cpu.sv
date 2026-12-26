// A small 8-bit processor for the USB host's firmware: the part of Padauk's
// 15-bit instruction set (SDCC's pdk15 target) that the compiler uses. Two
// clocks an instruction, idxm's load three. The return stack is a memory of
// its own (16 entries), not in the RAM: C doesn't look at it. Not there: mul,
// set0, set1, reti, reading f and sp, the AC and OV flags, 16-bit timers;
// mkfw.py refuses a program that has them.
`default_nettype none
module usb8_cpu #(parameter AW = 10) (
    input  wire          clk, rst,
    output wire [AW-1:0] rom_adr,       // registered read, when rom_en
    output wire          rom_en,
    input  wire   [15:0] ir,
    output wire    [7:0] ram_adr,       // registered read
    output wire          ram_we,
    output wire    [7:0] ram_d,
    input  wire    [7:0] ram_q,
    output wire    [4:0] io_adr,
    output wire          io_we,
    output wire    [7:0] io_d,
    input  wire    [7:0] io_q           // combinational
);
    logic [AW-1:0] pc;
    logic    [7:0] a;
    logic          z, c, skip;
    logic    [1:0] ph;                  // 0: operand's address, 1: execute, 2: idxm's load
    logic    [3:0] sp;
    localparam SW = AW > 10 ? AW : 10;
    logic [SW-1:0] stk [0:15];
    wire  [SW-1:0] top = stk[sp];       // (sp: the last one written)

    // ---- Decoding, registered: ir is there in phase 0
    logic d_imm, d_ix, d_ua, d_un, d_cmp, d_jump, d_call, d_push, d_pop, d_ret, d_pcadd;
    logic d_io, d_iow, d_ld, d_st, d_a, d_z, d_c, d_sh, d_swap, d_lg, d_clr, d_da, d_skz, d_bit;
    logic d_en, d_ip, d_iq, d_ci, d_cc, d_dec;
    logic [1:0] d_fn;
    wire [6:0] op = ir[14:8];
    wire [3:0] un = ir[14:8] == 0 ? ir[3:0] : ir[11:8];
    always_ff @(posedge clk) if (ph == 0) begin : decode
        logic imm, ma, am, um, ua, u, cmp, neg, zero_op;
        zero_op = op == 7'h00;
        imm = op[6:3] == 4'b1010;       // 50-57 a, k
        ma  = op[6:3] == 4'b0010;       // 10-17 m, a
        am  = op[6:3] == 4'b0011;       // 18-1f a, m
        um  = op[6:4] == 3'b010;        // 20-2f m
        ua  = zero_op && ir[6:4] == 3'd6; // 60-6f a
        cmp = (um && un[3:1] == 3'b111) || (imm && op[2:1] == 2'b01);
        u   = (um && un[3:1] != 3'b111) || ua;
        neg = u && un[3:1] == 3'b100;
        d_imm <= imm || op == 7'h02;    // (ret k)
        d_ix  <= op == 7'h07;
        d_ua  <= ua;
        d_cmp <= cmp;
        d_jump <= op[6:5] == 2'b11;
        d_call <= op[6:4] == 3'b111;
        d_push <= zero_op && ir[6:0] == 7'h72;
        d_pop  <= zero_op && ir[6:0] == 7'h73;
        d_ret  <= (zero_op && ir[6:0] == 7'h7a) || op == 7'h02;
        d_pcadd <= ua && un == 4'h7;
        d_io  <= op == 7'h01 && ir[7];
        d_iow <= op == 7'h01 && !ir[7];
        d_ld  <= op == 7'h07 && ir[0];
        d_st  <= ma || (um && !cmp) || op == 7'h0a || (op == 7'h07 && !ir[0]);
        d_a   <= am || (imm && !cmp) || (ua && un != 4'h7) || (um && un == 4'h7) || op == 7'h02;
        d_sh  <= (u && un[3] && !neg) || op == 7'h0a;
        d_swap <= op == 7'h0a || (ua && un == 4'he);
        // The logic's: and or xor, or the operand itself
        d_lg  <= ((imm || ma || am) && op[2]) || (um && un == 4'h7) || op == 7'h02 || op == 7'h07;
        d_fn  <= imm || ma || am ? op[1:0] : 2'd3;
        d_clr <= um && un == 4'h6;
        d_da  <= (ma && op[2:0] == 3'd7) || (um && un == 4'h7) || op == 7'h07;
        // The adder: (a & en) ^ ip + (operand ^ iq) + ci
        d_en  <= !u;
        d_ip  <= (ma && op[0]) || (u && !un[3] && un[0]);
        d_iq  <= cmp || neg || ((imm || am) && op[0]);
        d_cc  <= (u && un[3:1] == 0) || ((ma || am) && op[1]);  // with c
        d_ci  <= cmp || (neg && un[0]) || ((imm || ma || am) && op[0]) || (u && !un[3] && (un[2:0] == 3'd1 || un[2:0] == 3'd2 || un[2:0] == 3'd4));
        d_dec <= cmp || op[0];          // c is a borrow
        d_un  <= u && un[3:1] == 3'b001; // izsn, dzsn
        d_z   <= cmp || am || (ma && op[2:0] != 3'd7) || (imm && op[2:0] != 3'd7) ||
                 (u && (neg || (!un[3] && un[3:1] != 3'b011)));
        d_c   <= cmp || ((imm || ma || am) && !op[2]) || (u && !neg && un[3:1] != 3'b011 && un != 4'he);
        d_bit <= op[6:5] == 2'b10 ? !op[4] && !op[3] : op[6:4] == 3'b011;
        d_skz <= op[4];                 // (t0sn, t1sn: an I/O register's)
        if (ua) d_dec <= un[0];
    end

    wire run = ph[0] && !skip;

    // ---- Arithmetic, logic, shifts
    wire [7:0] b  = d_imm ? ir[7:0] : d_ua ? a : ram_q;         // the operand
    wire [7:0] p  = (a & {8{d_en}}) ^ {8{d_ip}};
    wire       ci = d_ci ^ (d_cc & c);
    wire [8:0] sum = {1'b0, p} + {1'b0, b ^ {8{d_iq}}} + 9'(ci);
    logic [7:0] lg;
    always_comb
        case (d_fn)
        2'd0: lg = a & b;
        2'd1: lg = a | b;
        2'd2: lg = a ^ b;
        2'd3: lg = b;
        endcase
    // sr sl src slc swap: un's low bits 2 3 4 5, a to d
    wire       si = un[2] & c;
    wire [7:0] sh = d_swap ? {b[3:0], b[7:4]} : un[0] ? {b[6:0], si} : {si, b[7:1]};
    wire [7:0] res = d_lg ? lg : d_sh ? sh : sum[7:0];
    wire       zero = res == 0;

    assign ram_adr = ph[0] && d_ix ? ram_q : {ir[7:1] & {op[6:5] != 2'b10, 6'h3f}, ir[0] && op != 7'h07};
    assign ram_we  = run && d_st;
    assign ram_d   = d_da ? a : d_clr ? 8'd0 : res;
    assign io_adr  = ir[4:0];
    assign io_we   = run && d_iow;
    assign io_d    = a;

    // ---- Bits
    wire ramb = ram_q[ir[9:7]], iob = ir[4] ? io_q[ir[9:7]] : ir[7] ? c : z;
    wire bitv = d_skz ? iob : ramb;

    // ---- The next instruction
    wire          last = ph[1] || (ph[0] && !(d_ld && !skip));
    wire          go   = !skip;
    wire          padd = d_pcadd && go;
    wire [AW-1:0] seq  = pc + (AW'(a) & {AW{padd}}) + AW'(!padd);
    assign rom_adr = d_jump && go ? ir[AW-1:0] : d_ret && go ? top[AW-1:0] : seq;
    assign rom_en  = last;

    wire psh = run && (d_call || d_push);
    always_ff @(posedge clk) begin
        ph <= {ph[0] && !last, ph == 0};
        if (last) begin
            pc <= rom_adr;
            skip <= run && ((d_cmp && (zero ^ ir[8])) || (d_un && zero) || (d_bit && (bitv ^ !ir[10])));
        end
        if ((run && (d_a || d_io || d_pop)) || ph[1])
            a <= d_pop ? top[7:0] : d_io ? io_q : res;
        if (run) begin
            if (d_z) z <= zero;
            if (d_c) c <= d_sh ? (un[0] ? b[7] : b[0]) : sum[8] ^ d_dec;
            if (d_pop) {c, z} <= top[9:8];
            if (d_ret || d_pop) sp <= sp - 1'b1;
        end
        if (psh) sp <= sp + 1'b1;
        if (rst) begin                  // as if at -1, with a skipped instruction
            ph <= 2'd1;
            pc <= '1;
            skip <= 1;
            sp <= 0;
        end
    end
    wire [3:0] spw = sp + 1'b1;
    always_ff @(posedge clk) if (psh) stk[spw] <= d_push ? SW'({c, z, a}) : SW'(seq);
endmodule
`default_nettype wire
