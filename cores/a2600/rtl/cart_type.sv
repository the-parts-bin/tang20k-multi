// Which cartridge a file is from: nothing in it says so, but its size does, and
// the instructions that switch its banks. The signatures are Stella's, as
// MiSTer's detect2600.sv has them, the sizes where they count too. The bytes come
// by once, n is their number; the answer is right once all have.
`default_nettype none

module cart_type (
    input  wire        clk,
    input  wire        rst,
    input  wire        valid,
    input  wire  [7:0] data,
    input  wire [16:0] n,
    input  wire  [7:0] sectors,         // 1 to 128
    output logic [4:0] bss,             // as A2601top has them
    output logic       sc,              // with the Superchip's RAM
    output logic       ok               // it's one of those that are there
);
    localparam logic [4:0] B4K = 0, BF8 = 1, BF6 = 2, BFE = 3, BE0 = 4, B3F = 5, BF4 = 6, BDPC = 7, BFA = 8, BCV = 9,
                           B2K = 10, BUA = 11, BE7 = 12, BF0 = 13, B32 = 14, BNONE = 31;
    localparam int EF = 0, DPCP = 1, CTY = 2, CDF = 3, T3F = 4, T3E = 5, WD = 6, E7 = 7, E0 = 8, F8 = 9, FE = 10, CV = 11, UA = 12;

    typedef struct packed {
        logic  [3:0] what;
        logic  [1:0] times;
        logic  [2:0] len;
        logic [39:0] bytes;
    } sig_t;
    localparam int SIGS = 40;
    localparam sig_t [0:SIGS-1] SIG = {
        {4'(EF), 2'd1, 3'd3, 40'h0CE0FF},   {4'(EF), 2'd1, 3'd3, 40'hADE0FF},   {4'(EF), 2'd1, 3'd3, 40'h0CE01F},
        {4'(EF), 2'd1, 3'd3, 40'hADE01F},   {4'(DPCP), 2'd2, 3'd4, 40'h4450432B}, {4'(CTY), 2'd1, 3'd5, 40'h4C454E494E},
        {4'(CDF), 2'd3, 3'd3, 40'h434446},  {4'(CDF), 2'd1, 3'd5, 40'h534344464A}, {4'(T3F), 2'd2, 3'd2, 40'h853F},
        {4'(T3E), 2'd1, 3'd2, 40'h853E},    {4'(WD), 2'd1, 3'd3, 40'hA5394C},
        {4'(E7), 2'd1, 3'd3, 40'hADE2FF},   {4'(E7), 2'd1, 3'd3, 40'hADE5FF},   {4'(E7), 2'd1, 3'd3, 40'hADE51F},
        {4'(E7), 2'd1, 3'd3, 40'hADE71F},   {4'(E7), 2'd1, 3'd3, 40'h0CE71F},   {4'(E7), 2'd1, 3'd3, 40'h8DE7FF},
        {4'(E0), 2'd1, 3'd3, 40'h8DE01F},   {4'(E0), 2'd1, 3'd3, 40'h8DE05F},   {4'(E0), 2'd1, 3'd3, 40'h8DE9FF},
        {4'(E0), 2'd1, 3'd3, 40'h0CE01F},   {4'(E0), 2'd1, 3'd3, 40'hADE01F},   {4'(E0), 2'd1, 3'd3, 40'hADE9FF},
        {4'(E0), 2'd1, 3'd3, 40'hADEDFF},   {4'(E0), 2'd1, 3'd3, 40'hADF3BF},
        {4'(F8), 2'd2, 3'd3, 40'h8DF91F},   {4'(F8), 2'd2, 3'd3, 40'h8DF9FF},
        {4'(FE), 2'd1, 3'd5, 40'h2000D0C6C5}, {4'(FE), 2'd1, 3'd5, 40'h20C3F8A582}, {4'(FE), 2'd1, 3'd5, 40'hD0FB2073FE},
        {4'(FE), 2'd1, 3'd5, 40'h2000F084D6}, {4'(CV), 2'd1, 3'd3, 40'h9DFFF3},   {4'(CV), 2'd1, 3'd3, 40'h9900F4},
        {4'(UA), 2'd1, 3'd3, 40'h8D4002},   {4'(UA), 2'd1, 3'd3, 40'hAD4002},   {4'(UA), 2'd1, 3'd3, 40'hBD1F02},
        {4'(UA), 2'd1, 3'd3, 40'h2CC002},   {4'(UA), 2'd1, 3'd3, 40'h8DC002},   {4'(UA), 2'd1, 3'd3, 40'hADC002},
        {4'(UA), 2'd1, 3'd3, 40'h2CC00F}
    };

    logic       [39:0] last;
    logic              new_byte;
    always_ff @(posedge clk) begin
        new_byte <= valid;
        if (valid)
            last <= {last[31:0], data};
        if (rst)
            last <= 0;
    end

    wire [SIGS-1:0] found;
    for (genvar i = 0; i < SIGS; i++) begin : sig
        localparam sig_t      T = SIG[i];
        localparam logic [39:0] MASK = 40'hffffffffff >> (8 * (5 - T.len));
        logic [1:0] c;
        assign found[i] = c == T.times;
        always_ff @(posedge clk)
            if (rst)
                c <= 0;
            else if (new_byte && c != T.times && ((last ^ T.bytes) & MASK) == 0)
                c <= c + 1'b1;
    end
    logic       [15:0] has;
    always_comb begin
        has = 0;
        for (int i = 0; i < SIGS; i++)
            if (found[i])
                has[SIG[i].what] = 1'b1;
    end

    // The Superchip's 256 bytes hide what the ROM has there, in each bank: the
    // first half is the same as the second
    logic        [7:0] half [0:127], was;
    logic              differs, second;
    logic        [7:0] now;
    always_ff @(posedge clk) begin
        was <= half[n[6:0]];
        now <= data;
        second <= valid && n[11:7] == 5'd1;
        if (valid && n[11:7] == 5'd0)
            half[n[6:0]] <= data;
        if (second && was != now)
            differs <= 1;
        if (rst)
            differs <= 0;
    end

    always_ff @(posedge clk) begin
        if (sectors == 8'd12 || sectors == 8'd17 || sectors == 8'd33 || sectors == 8'd50 || sectors == 8'd66)
            bss <= BNONE;               // (the Supercharger's tapes)
        else if (sectors <= 8'd4)
            bss <= has[CV] ? BCV : B2K;
        else if (sectors <= 8'd8)
            bss <= B4K;
        else if (has[T3F])
            bss <= sectors <= 8'd16 && !has[T3E] ? B3F : BNONE;
        else if (sectors <= 8'd16)
            bss <= has[E7] ? BE7 : has[FE] && !has[F8] ? BFE : has[E0] ? BE0 : has[WD] ? BNONE : has[UA] ? BUA : BF8;
        else if (sectors <= 8'd21)
            bss <= BDPC;
        else if (sectors <= 8'd24)
            bss <= BFA;
        else if (sectors <= 8'd32)
            bss <= has[E7] ? BE7 : BF6;
        else if (has[CDF])
            bss <= BNONE;
        else if (sectors <= 8'd64)
            bss <= sectors == 8'd64 && (has[DPCP] || has[CTY]) ? BNONE : BF4;
        else if (sectors < 8'd128)
            bss <= has[CTY] ? BNONE : B32;
        else
            bss <= has[EF] ? BNONE : BF0;
    end
    assign ok = bss != BNONE;
    assign sc = !differs && (bss == BF8 || bss == BF6 || bss == BF4);
endmodule

`default_nettype wire
