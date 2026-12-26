// What a file from the SD card needs before the machine starts. A cartridge's contents go
// to their places in the CPU's 64 KB; for a program, on its own or the first on a disk, its
// address says which memory expansion it is for. One port of bytes in the SDRAM.
//
// Cartridges: .crt, and as they are mostly found, the bare contents, with their address in front
// (a000, b000, or anything with the KERNAL's mark) or without. 16 KB in one file: the second half
// belongs to a000, or, if that was the first, to 6000.
`default_nettype none

module insert #(
    parameter logic [22:0] FILE = 23'h100000
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         clear,          // a new file begins
    input  wire         load,           // its next byte:
    input  wire  [22:0] n,
    input  wire   [7:0] b,
    input  wire         other,          // a tape: nothing for this
    input  wire         d64,
    input  wire  [13:0] sectors,
    input  wire         go,             // all of it is there
    output logic        ready,

    output wire         cart,
    output logic  [4:0] blocks,         // of the cartridge: a000, 6000, 4000, 2000, 0400
    output logic  [1:0] ram,            // the program wants 0: none, 1: 3 KB at 0400, 2: all

    output logic        req, wr,
    output logic [22:0] a,
    output logic  [7:0] d,
    input  wire   [7:0] q,
    input  wire         done
);
    localparam logic [39:0] MARK = {"A0", 24'hc3c2cd};
    logic [15:0] from;
    logic [39:0] last;
    logic        crt, raw, marked;
    always_ff @(posedge clk) begin
        if (load) begin
            last <= {last[31:0], b};
            if (n == 0) from[7:0] <= b;
            if (n == 1) from[15:8] <= b;
            if (n == 23'd9) raw <= last == MARK;            // (bytes 4 to 8)
            if (n == 23'd11) marked <= last == MARK;        // 6 to 10
            if (n == 23'd5) crt <= last == "VIC20";
        end
        if (clear) begin
            crt <= 0;
            raw <= 0;
            marked <= 0;
        end
    end
    wire         k4 = from[11:0] == 0;
    wire         bare = !crt && !raw && !other && !d64 && (marked || (k4 && from[15:13] == 3'b101) ||
                        (k4 && from[15:12] >= 4'h2 && from[15:12] < 4'h8 && sectors == 14'd33));
    assign cart = crt || bare || (raw && !d64 && !other);

    function automatic logic [1:0] wants(input logic [15:0] at);
        wants = at == 16'h0401 ? 2'd1 : at == 16'h1201 || (at >= 16'h2000 && at < 16'h8000) ? 2'd2 : 2'd0;
    endfunction

    enum logic [3:0] {IDLE, UNMARK, WHAT, CHIP, FIELD, GET, PUT, NEXT, ENTRY, TRACK, SECTOR, ADDR_L, ADDR_H, DONE} st;
    logic [22:0] src;
    logic [15:0] dst, len, size;
    logic        twice;
    logic  [1:0] f;
    logic  [2:0] e;
    logic  [5:0] trk;
    logic  [4:0] sec;
    logic  [9:0] block;
    always_ff @(posedge clk)            // a sector's place in the .d64
        block <= (trk < 6'd18 ? 10'((trk - 6'd1) * 5'd21) : trk < 6'd25 ? 10'd357 + 10'((trk - 6'd18) * 5'd19)
               : trk < 6'd31 ? 10'd490 + 10'((trk - 6'd25) * 5'd18) : 10'd598 + 10'((trk - 6'd31) * 5'd17)) + 10'(sec);

    task automatic get(input logic [22:0] at);
        req <= 1;
        wr <= 0;
        a <= at;
    endtask
    wire         now = req && done;
    wire  [15:0] up = dst + 1'b1;
    assign ready = st == DONE;
    always_ff @(posedge clk) begin
        if (now)
            req <= 0;
        case (st)
        IDLE:
            if (go) begin
                blocks <= 0;
                ram <= 0;
                st <= UNMARK;
            end
        UNMARK:                         // no trace of an earlier cartridge
            if (now) st <= WHAT;
            else if (!req) begin
                req <= 1;
                wr <= 1;
                a <= 23'h00a004;
                d <= 0;
            end
        WHAT: begin
            src <= FILE + (crt ? 23'h40 : raw ? 23'd0 : 23'd2);
            dst <= raw ? 16'ha000 : from;
            // Without the address in front, and what fills the last sector
            size <= raw ? {sectors[6:0], 9'd0} : {16'({sectors[6:0], 9'd0} - 16'd2) >> 11, 11'd0};
            len <= raw ? {sectors[6:0], 9'd0} : {16'({sectors[6:0], 9'd0} - 16'd2) >> 11, 11'd0};
            twice <= 0;
            f <= 0;
            e <= 0;
            st <= crt ? CHIP : cart ? GET : d64 ? ENTRY : DONE;
            if (!cart && !d64 && !other)
                ram <= wants(from);
        end

        // .crt: pieces, each with a header: "CHIP", .., at 12 its address, at 14 its size
        CHIP:
            if (now) begin
                src <= src + 23'd12;
                st <= q == "C" ? FIELD : DONE;
            end else if (!req) get(src);
        FIELD:
            if (now) begin
                src <= src + 1'b1;
                f <= f + 1'b1;
                if (f[1]) {size, len} <= {2{size[7:0], q}}; else dst <= {dst[7:0], q};
                if (f == 2'd3)
                    st <= GET;
            end else if (!req) get(src);

        GET:
            if (now) begin
                d <= q;
                st <= PUT;
            end else if (len == 0) st <= NEXT;
            else if (!req) get(src);
        PUT:
            if (now) begin
                src <= src + 1'b1;
                len <= len - 1'b1;
                dst <= up == 16'h8000 ? 16'ha000 : up == 16'hc000 ? 16'h6000 : up;
                st <= GET;
            end else if (!req) begin
                req <= 1;
                wr <= 1;
                a <= {7'd0, dst};
                case (dst[15:13])
                3'd1: blocks[1] <= 1;
                3'd2: blocks[2] <= 1;
                3'd3: blocks[3] <= 1;
                3'd5: blocks[4] <= 1;
                default: ;
                endcase
            end
        NEXT:                           // 4 KB are in the block's other half too
            if (size == 16'h1000 && dst[12] && !twice) begin
                twice <= 1;
                len <= size;
                src <= src - 23'h1000;
                st <= GET;
            end else begin
                twice <= 0;
                f <= 0;
                st <= crt ? CHIP : DONE;
            end

        // The disk's first program: the directory's first sector, eight entries
        ENTRY:
            if (now) begin
                e <= e + 1'b1;
                if (q[7] && q[2:0] == 3'd2)
                    st <= TRACK;
                else if (e == 3'd7)
                    st <= DONE;
            end else if (!req) get(FILE + 23'h16600 + {15'd0, e, 5'd2});
        TRACK:
            if (now) begin trk <= q[5:0]; st <= SECTOR; end
            else if (!req) get(a + 1'b1);
        SECTOR:
            if (now) begin sec <= q[4:0]; f <= 0; st <= ADDR_L; end
            else if (!req) get(a + 1'b1);
        ADDR_L:
            if (now) begin dst[7:0] <= q; st <= ADDR_H; end
            else if (!req) begin
                f <= f + 1'b1;          // (block follows)
                if (f == 2'd3) get(FILE + {5'd0, block, 8'd2});
            end
        ADDR_H:
            if (now) begin ram <= wants({q, dst[7:0]}); st <= DONE; end
            else if (!req) get(a + 1'b1);
        default: ;
        endcase
        if (rst || clear) begin
            st <= IDLE;
            req <= 0;
        end
    end
endmodule

`default_nettype wire
