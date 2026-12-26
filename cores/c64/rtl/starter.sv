// Brings a program into the C64 as soon as its BASIC waits for a line, and starts it, by
// writing to its memory while the CPU stands still:
//   .prg, .t64           copied to its place, then RUN, or SYS and its address
//   .d64 with a drive    LOAD"*",8,1 and, once that is over, RUN
//   .d64 without one     the first program on the disk, like a .prg
//   .tap                 LOAD"",1 and RUN after it (LOAD alone is the drive's with the Open ROMs)
// What it types goes to the KERNAL's keyboard buffer. All through one port of bytes.
`default_nettype none

module starter #(
    parameter logic [22:0] FILE = 23'h100000
) (
    input  wire         clk,
    input  wire         rst,            // the machine's
    input  wire         prg, t64, d64, tap,
    input  wire         drive,          // there is one
    input  wire  [22:0] size,
    input  wire  [22:0] t64_at,         // its first program: where, and for which addresses
    input  wire  [15:0] t64_from, t64_to,
    input  wire         idle,           // a clock: the KERNAL waits for a key, ..
    input  wire         typing,         // .. or has got one

    output logic        hold,           // the CPU
    output logic        play,           // the tape recorder's key
    output logic        req, wr,
    output logic [22:0] a,
    output logic  [7:0] d,
    input  wire   [7:0] q,
    input  wire         done
);
    enum logic [4:0] {CLEAR, WAIT, PAUSE, ENTRY, ENTRY_T, ENTRY_S, LINK_T, LINK_S, FROM_L, FROM_H, GET, PUT, POINT, DIGIT, KEY, DRAIN, OFF} st;
    logic [21:0] t;
    logic        turn;                  // 0: at first, 1: RUN, after a LOAD
    logic        armed;
    logic [15:0] from, to;
    logic [22:0] src, left;
    logic  [2:0] e;                     // the directory's entry
    logic  [5:0] trk;
    logic  [4:0] sec;
    logic  [7:0] i;                     // in the sector
    logic  [7:0] end_i;
    logic        more, dir;             // another sector follows; this is the directory
    logic  [7:0] nt, ns;
    logic  [3:0] n;
    // The sectors before a track
    function automatic logic [9:0] blocks(input logic [5:0] tr);
        blocks = tr < 6'd18 ? 10'((tr - 6'd1) * 5'd21) : tr < 6'd25 ? 10'd357 + 10'((tr - 6'd18) * 5'd19)
               : tr < 6'd31 ? 10'd490 + 10'((tr - 6'd25) * 5'd18) : 10'd598 + 10'((tr - 6'd31) * 5'd17);
    endfunction
    logic  [9:0] block;
    always_ff @(posedge clk)
        block <= blocks(trk) + 10'(sec);
    wire  [22:0] disk_at = FILE + {5'd0, block, 8'd0};
    logic  [2:0] ready;                 // (block follows trk and sec)

    // What is typed
    enum logic [2:0] {T_RUN, T_SYS, T_DISK, T_REST, T_TAPE} what;
    logic [15:0] val;
    logic  [2:0] dig;
    logic [19:0] bcd;
    logic [15:0] pow;
    always_comb
        case (dig)
        3'd0: pow = 16'd10000;
        3'd1: pow = 16'd1000;
        3'd2: pow = 16'd100;
        3'd3: pow = 16'd10;
        default: pow = 16'd1;
        endcase
    logic  [7:0] ch;
    logic [79:0] str;
    logic  [3:0] len;
    always_comb begin
        case (what)
        T_RUN:  begin str = {"RUN", 8'h0d, 48'd0}; len = 4'd4; end
        T_SYS:  begin
            str = {"SYS", 4'h3, bcd[19:16], 4'h3, bcd[15:12], 4'h3, bcd[11:8], 4'h3, bcd[7:4], 4'h3, bcd[3:0], 8'h0d, 8'd0};
            len = 4'd9;
        end
        T_DISK: begin str = {"LOAD", 8'h22, "*", 8'h22, ",8,"}; len = 4'd10; end     // (all that the buffer takes)
        T_REST: begin str = {"1", 8'h0d, 64'd0}; len = 4'd2; end
        default: begin str = {"LOAD", 8'h22, 8'h22, ",1", 8'h0d, 8'd0}; len = 4'd9; end
        endcase
        ch = str[{4'd9 - n, 3'b000} +: 8];
    end

    task automatic get(input logic [22:0] at);
        req <= 1;
        wr <= 0;
        a <= at;
    endtask
    task automatic put(input logic [15:0] at, input logic [7:0] b);
        req <= 1;
        wr <= 1;
        a <= {7'd0, at};
        d <= b;
    endtask
    wire         now = done && req;
    always_ff @(posedge clk) begin
        if (now)
            req <= 0;
        if (t != 0)
            t <= t - 1'b1;
        if (ready != 0)
            ready <= ready - 1'b1;
        case (st)
        CLEAR:                          // no trace of a cartridge from before the reset
            if (now) st <= WAIT; else put(16'h8004, 8'h00);
        WAIT: begin
            if (typing)
                armed <= 1;
            if (idle && armed) begin
                armed <= 0;
                t <= '1;                // 0.13 s
                st <= PAUSE;
            end
        end
        PAUSE:
            if (t == 0) begin
                hold <= 1;
                n <= 0;
                e <= 0;
                dir <= 1;
                trk <= 6'd18;
                sec <= 5'd1;
                ready <= '1;
                what <= T_RUN;
                if (turn)
                    st <= KEY;
                else if (prg) begin
                    src <= FILE;
                    left <= size - 23'd2;
                    st <= FROM_L;
                end else if (t64) begin
                    src <= FILE + t64_at;
                    from <= t64_from;
                    to <= t64_from;
                    left <= {7'd0, t64_to - t64_from};
                    st <= GET;
                end else if (d64) begin
                    what <= T_DISK;
                    st <= drive ? KEY : ENTRY;
                end else if (tap) begin
                    what <= T_TAPE;
                    st <= KEY;
                end else begin
                    hold <= 0;
                    st <= OFF;
                end
            end

        // The disk's first program
        ENTRY:
            if (now) begin
                e <= e + 1'b1;
                if (q[7] && q[2:0] == 3'd2)
                    st <= ENTRY_T;
                else if (e == 3'd7)
                    st <= LINK_T;
            end else if (!req && ready == 0) get(disk_at + {15'd0, e, 5'd2});
        ENTRY_T:
            if (now) begin nt <= q; st <= ENTRY_S; end
            else if (!req) get(a + 1'b1);
        ENTRY_S:
            if (now) begin
                trk <= nt[5:0];
                sec <= q[4:0];
                ready <= '1;
                dir <= 0;
                from <= 0;
                more <= 0;
                st <= LINK_T;
            end else if (!req) get(a + 1'b1);
        LINK_T:
            if (now) begin nt <= q; st <= LINK_S; end
            else if (!req && ready == 0) get(disk_at);
        LINK_S:
            if (now) begin
                ns <= q;
                if (dir) begin
                    trk <= nt[5:0];
                    sec <= q[4:0];
                    ready <= '1;
                    hold <= nt != 0;
                    st <= nt == 0 ? OFF : ENTRY;
                end else begin
                    src <= disk_at + 23'd2;
                    left <= nt == 0 ? (q < 8'd2 ? 23'd0 : 23'(q) - 23'd1) : 23'd254;
                    st <= more ? GET : FROM_L;
                    more <= 1;
                end
            end else if (!req) get(a + 1'b1);

        // Its address, for a file with one
        FROM_L:
            if (now) begin from[7:0] <= q; st <= FROM_H; end
            else if (!req) get(src);
        FROM_H:
            if (now) begin
                from[15:8] <= q;
                to <= {q, from[7:0]};
                src <= src + 23'd2;
                if (d64)
                    left <= left - 23'd2;
                st <= GET;
            end else if (!req) get(src + 1'b1);
        GET:
            if (now) begin d <= q; st <= PUT; end
            else if (left == 0) begin
                n <= 0;
                st <= POINT;
                if (d64 && nt != 0) begin
                    trk <= nt[5:0];
                    sec <= ns[4:0];
                    ready <= '1;
                    st <= LINK_T;
                end
            end else if (!req) get(src);
        PUT:
            if (now) begin
                src <= src + 1'b1;
                left <= to == 16'hffff ? 23'd0 : left - 1'b1;
                if (to == 16'hffff)
                    nt <= 0;
                to <= to + 1'b1;
                st <= GET;
            end else if (!req) put(to, d);
        POINT:                          // BASIC's end of the program and of its variables, LOAD's
            if (now) begin
                n <= n + 1'b1;
                if (n == 4'd7) begin
                    n <= 0;
                    val <= from;
                    dig <= 0;
                    bcd <= 0;
                    what <= from == 16'h0801 ? T_RUN : T_SYS;
                    st <= from == 16'h0801 ? KEY : DIGIT;
                end
            end else if (!req) begin
                if (n[3:1] == 3'd3 || from == 16'h0801)
                    put(n[3:1] == 3'd3 ? 16'h00ae + 16'(n[0]) : 16'h002d + 16'(n), n[0] ? to[15:8] : to[7:0]);
                else
                    n <= 4'd6;
            end
        DIGIT:
            if (val >= pow) begin
                val <= val - pow;
                bcd[3:0] <= bcd[3:0] + 1'b1;
            end else if (dig == 3'd4) begin
                st <= from < 16'h0400 ? OFF : KEY;      // (over the vectors: it starts by itself)
                hold <= from >= 16'h0400;
            end else begin
                bcd <= bcd << 4;
                dig <= dig + 1'b1;
            end
        KEY:
            if (now) begin
                n <= n + 1'b1;
                if (n == len) begin
                    hold <= 0;
                    play <= tap;
                    turn <= 1;
                    st <= what == T_RUN || what == T_SYS ? OFF : what == T_DISK ? DRAIN : WAIT;
                end
            end else if (!req) begin
                if (n == len) put(16'h00c6, {4'd0, len}); else put(16'h0277 + 16'(n), ch);
            end
        DRAIN:                          // until the KERNAL has taken all the keys
            if (now) begin
                t <= 22'd100000;
                if (q == 0) begin
                    hold <= 1;
                    n <= 0;
                    what <= T_REST;
                    st <= KEY;
                end
            end else if (!req && t == 0) get(23'h0000c6);
        default: ;
        endcase
        if (rst) begin
            st <= CLEAR;
            t <= 0;
            turn <= 0;
            armed <= 1;
            hold <= 0;
            play <= 0;
            req <= 0;
        end
    end
endmodule

`default_nettype wire
