// A cartridge's address decoding: up to 64 KB as they are, more with one of the common
// mappers, which is guessed from the program while it is loaded, as openMSX does it: by the
// addresses that its LD (nn),A instructions write to.
`default_nettype none

module cart (
    input  wire         clk,
    input  wire         rst,            // the machine's: the banks' first values

    input  wire         clear,          // a file begins
    input  wire         load,           // a clock: byte d_in at n
    input  wire  [21:0] n,
    input  wire   [7:0] d_in,
    input  wire         other,          // a clock: the next kind instead

    input  wire  [15:0] a,
    input  wire         wr,             // a clock, in the cartridge's slot
    input  wire   [7:0] d,
    output logic        hit,            // there is something at a
    output logic [21:0] at,             // and this
    output wire         scc             // the SCC's registers are at a
);
    typedef enum logic [2:0] {PLAIN, SCC, KONAMI, ASCII8, ASCII16, EIGHT} kind_t;
    kind_t       kind, guess;
    logic [22:0] size;
    logic  [7:0] b1, b2;
    logic  [1:0] ab;                    // "AB" at 0 and 4000
    logic        a_seen;
    logic [11:0] votes [0:3];           // SCC, KONAMI, ASCII8, ASCII16
    wire  [15:0] nn = {d_in, b1};
    logic  [3:0] vote;
    always_comb begin
        case (nn)
        16'h5000, 16'h9000, 16'hb000: vote = 4'b0001;
        16'h4000, 16'h8000, 16'ha000: vote = 4'b0010;
        16'h6800, 16'h7800: vote = 4'b0100;
        16'h6000: vote = 4'b1110;
        16'h7000: vote = 4'b1101;
        16'h77ff: vote = 4'b1000;
        default: vote = 0;
        endcase
        if (b2 != 8'h32)
            vote = 0;
    end
    logic [11:0] v8, m01, m23;
    always_comb begin
        v8 = votes[2] - 12'(votes[2] != 0);         // (ASCII16 wins a tie)
        m01 = votes[1] >= votes[0] ? votes[1] : votes[0];
        m23 = votes[3] >= v8 ? votes[3] : v8;
        guess = size <= 23'h10000 && (size != 23'h10000 || ab[1] || !ab[0]) ? PLAIN
              : m01 == 0 && m23 == 0 ? (size <= 23'h10000 ? PLAIN : EIGHT)
              : m23 >= m01 && m23 != 0 ? (votes[3] >= v8 && votes[3] != 0 ? ASCII16 : ASCII8)
              : votes[1] >= votes[0] ? KONAMI : SCC;
    end
    logic        loaded;
    logic  [8:0] mask;                  // of the banks of 8 KB
    always_ff @(posedge clk) begin
        if (load) begin
            b1 <= d_in;
            b2 <= b1;
            size <= 23'(n) + 1'b1;
            for (int i = 0; i < 4; i++)
                if (vote[i])
                    votes[i] <= votes[i] + 1'b1;
            if (n[13:0] == 0)
                a_seen <= d_in == "A";
            if (n == 22'd1)
                ab[0] <= a_seen && d_in == "B";
            if (n == 22'h4001)
                ab[1] <= a_seen && d_in == "B";
            loaded <= 1;
            // (as many ones as the number of the last bank has places)
            mask <= mask | n[21:13];
        end else begin
            mask <= mask | mask >> 1;
            if (loaded)
                kind <= guess;
            loaded <= 0;
        end
        if (other)
            kind <= kind == EIGHT ? PLAIN : kind_t'(kind + 3'd1);
        if (clear) begin
            for (int i = 0; i < 4; i++)
                votes[i] <= 0;
            size <= 0;
            mask <= 0;
            ab <= 0;
            loaded <= 0;
            kind <= PLAIN;
        end
    end

    // Four banks of 8 KB from 4000 on
    logic  [8:0] bank [0:3];
    wire   [1:0] w = 2'(a[14:13] - 2'd2);
    always_ff @(posedge clk) begin
        if (wr)
            case (kind)
            SCC: if (a[12:11] == 2'b10 && a[15:14] != 0 && a[15:14] != 3)       // 5000, 7000, 9000, b000
                bank[w] <= {1'b0, d};
            KONAMI: if (a[15:13] != 3'd2 && a[15:14] != 0 && a[15:14] != 3)     // 6000, 8000, a000
                bank[w] <= {1'b0, d};
            ASCII8: if (a[15:13] == 3'd3)                       // 6000, 6800, 7000, 7800
                bank[a[12:11]] <= {1'b0, d};
            ASCII16: if (a[15:13] == 3'd3 && !a[11]) begin      // 6000, 7000
                bank[{a[12], 1'b0}] <= {d, 1'b0};
                bank[{a[12], 1'b1}] <= {d, 1'b1};
            end
            EIGHT: if (a[15:14] != 0 && a[15:14] != 3)
                bank[w] <= {1'b0, d};
            default: ;
            endcase
        if (rst)
            for (int i = 0; i < 4; i++)
                bank[i] <= kind == ASCII8 ? 9'd0 : kind == ASCII16 ? 9'(i & 1) : 9'(i);
    end
    assign scc = kind == SCC && a[15:11] == 5'b10011 && bank[2][5:0] == 6'h3f;
    wire         middle = a[15:14] == 2'd1 || a[15:14] == 2'd2;
    // Below 64 KB: up to 32 KB from 4000 on (16 and 8 KB several times), 48 KB as well if they
    // begin there, else from 0
    always_comb begin
        hit = middle;
        at = {bank[w] & mask, a[12:0]};
        if (kind == PLAIN) begin
            if (size > 23'h8000 && ab[0] && !ab[1]) begin
                hit = a[15:14] != 0;
                at = {6'd0, 16'(a - 16'h4000)};
            end else if (size > 23'h8000 || (size > 23'h4000 && ab[1] && !ab[0])) begin
                hit = 1;
                at = {6'd0, a};
            end else
                at = {7'd0, 2'(a[14:13] - 2'd2) & mask[1:0], a[12:0]};
            if (at >= size[21:0] && size[22:16] == 0)
                hit = 0;
        end
        if (size == 0)
            hit = 0;
    end
endmodule

`default_nettype wire
