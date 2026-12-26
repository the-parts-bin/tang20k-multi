// The disk drive, a 1541: its own computer (6502, 2 KB, two 6522s, 16 KB of ROM) and a
// disk from a .d64 in the SDRAM. It can only be read: the drive sees a tab over the notch.
//
// The .d64 has the sectors' contents; what lies around them on the disk is made here: for
// each sector a sync mark, its header, a gap, a sync mark, the data and a gap, in the
// drive's code of five bits for four.
`default_nettype none

module drive #(
    parameter int CLK_HZ = 31_527_936
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         disk,           // there is one
    input  wire   [7:0] id1, id2,

    // The serial bus: the lines as they are, and what the drive makes of its two
    input  wire         atn, sclk, sdata,
    output wire         sclk_out, sdata_out,
    output logic        present,        // it has a ROM

    output logic        req,            // a byte of the .d64
    output logic [17:0] a,
    input  wire   [7:0] q,
    input  wire         done
);
    // 1 MHz: 31 or 32 clocks each
    localparam int FRAC = int'((longint'(CLK_HZ) - 31_000_000) * 256 / 1_000_000);
    logic  [4:0] c;
    logic  [7:0] frac;
    logic        long_one;
    wire         ce = c == 5'd0, rise = c == 5'd16;     // the end of a cycle; its middle
    always_ff @(posedge clk) begin
        c <= c == (long_one ? 5'd31 : 5'd30) ? 5'd0 : c + 1'b1;
        if (ce)
            {long_one, frac} <= {1'b0, frac} + 9'(FRAC);
        if (rst) begin
            c <= 1;
            frac <= 0;
            long_one <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The computer

    wire  [23:0] ca;
    wire   [7:0] cd, v1_q, v2_q;
    wire         rw, v1_irq, v2_irq, so_n;
    logic  [7:0] rom [0:16383];
    logic  [7:0] ram [0:2047];
    initial $readmemh("cache/dos.hex", rom);
    logic  [7:0] rom_q, ram_q, di;
    wire         s_ram = !ca[15] && ca[12:11] == 2'b00, s_v1 = !ca[15] && ca[12:10] == 3'b110, s_v2 = !ca[15] && ca[12:10] == 3'b111;
    wire         s_rom = ca[15] && ca[14];
    always_ff @(posedge clk) begin
        rom_q <= rom[ca[13:0]];
        if (s_ram && !rw && c == 5'd20)
            ram[ca[10:0]] <= cd;
        else
            ram_q <= ram[ca[10:0]];
        // An empty ROM is ff everywhere, and so is what the CPU sees of it
        if (ce && s_rom && rw && rom_q != 8'hff)
            present <= 1;
        if (rst)
            present <= 0;
    end
    always_comb
        di = !rw ? cd : s_rom ? rom_q : s_ram ? ram_q : s_v1 ? v1_q : s_v2 ? v2_q : 8'hff;
    T65 cpu (
        .Mode(2'b00), .BCD_en(1'b1), .Res_n(!rst), .Enable(ce), .Clk(clk), .Rdy(1'b1), .Abort_n(1'b1), .IRQ_n(!v1_irq && !v2_irq),
        .NMI_n(1'b1), .SO_n(so_n), .R_W_n(rw), .Sync(), .EF(), .MF(), .XF(), .ML_n(), .VP_n(), .VDA(), .VPA(),
        .A(ca), .DI(di), .DO(cd), .Regs(), .DEBUG(), .NMI_ack()
    );

    wire   [7:0] pa1_o, pa1_t, pb1_o, pb1_t, pa2_o, pa2_t, pb2_o, pb2_t;
    wire         ca2_o, ca2_t, cb1_o, cb1_t, cb2_o, cb2_t, da2_o, da2_t, db1_o, db1_t, db2_o, db2_t;
    // A line that nobody drives is high; the drive pulls the bus when its port is
    wire   [7:0] pb1 = pb1_o | ~pb1_t, pb2 = pb2_o | ~pb2_t;
    assign sdata_out = !present || (!pb1[1] && !(pb1[4] ^ !atn));
    assign sclk_out = !present || !pb1[3];
    via6522 v1 (
        .clock(clk), .rising(rise), .falling(ce), .reset(rst), .addr(ca[3:0]), .wen(!rw && s_v1), .ren(rw && s_v1),
        .data_in(cd), .data_out(v1_q),
        .port_a_o(pa1_o), .port_a_t(pa1_t), .port_a_i(8'hfe & (pa1_o | ~pa1_t)),
        .port_b_o(pb1_o), .port_b_t(pb1_t), .port_b_i({!atn, 2'b00, 2'b11, !sclk, 1'b1, !sdata} & pb1),
        .ca1_i(!atn), .ca2_o(ca2_o), .ca2_t(ca2_t), .ca2_i(ca2_o | !ca2_t),
        .cb1_o(cb1_o), .cb1_t(cb1_t), .cb1_i(cb1_o | !cb1_t), .cb2_o(cb2_o), .cb2_t(cb2_t), .cb2_i(cb2_o | !cb2_t), .irq(v1_irq)
    );
    wire         sync_n, byte_n;
    logic  [7:0] head;
    assign so_n = byte_n || !(da2_o | !da2_t);
    via6522 v2 (
        .clock(clk), .rising(rise), .falling(ce), .reset(rst), .addr(ca[3:0]), .wen(!rw && s_v2), .ren(rw && s_v2),
        .data_in(cd), .data_out(v2_q),
        .port_a_o(pa2_o), .port_a_t(pa2_t), .port_a_i(head & (pa2_o | ~pa2_t)),
        .port_b_o(pb2_o), .port_b_t(pb2_t), .port_b_i({sync_n, 2'b11, 1'b0, 4'b1111} & pb2),
        .ca1_i(so_n), .ca2_o(da2_o), .ca2_t(da2_t), .ca2_i(da2_o | !da2_t),
        .cb1_o(db1_o), .cb1_t(db1_t), .cb1_i(db1_o | !db1_t), .cb2_o(db2_o), .cb2_t(db2_t), .cb2_i(db2_o | !db2_t), .irq(v2_irq)
    );

    // ---------------------------------------------------------------------
    // The head: half tracks from 0 (track 1)

    logic  [6:0] half;
    logic  [1:0] step;
    wire         motor = pb2[2];
    wire   [5:0] track = 6'(half[6:1]) + 6'd1;
    always_ff @(posedge clk) begin
        if (ce) begin
            step <= pb2[1:0];
            if (pb2[1:0] == step + 2'd1 && half < 7'd82)
                half <= half + 1'b1;
            if (pb2[1:0] == step - 2'd1 && half != 0)
                half <= half - 1'b1;
        end
        if (rst) begin
            half <= 7'd34;              // track 18
            step <= 0;
        end
    end

    wire   [1:0] zone = track < 6'd18 ? 2'd3 : track < 6'd25 ? 2'd2 : track < 6'd31 ? 2'd1 : 2'd0;
    logic  [4:0] last;                  // sector
    logic  [9:0] base;                  // the sectors before the track
    logic  [6:0] cell_t;                // clocks for a bit
    always_ff @(posedge clk)
        case (zone)
        2'd3: begin last <= 5'd20; cell_t <= 7'd102; base <= 10'((track - 6'd1) * 5'd21); end      // 3.25 us
        2'd2: begin last <= 5'd18; cell_t <= 7'd109; base <= 10'd357 + 10'((track - 6'd18) * 5'd19); end
        2'd1: begin last <= 5'd17; cell_t <= 7'd117; base <= 10'd490 + 10'((track - 6'd25) * 5'd18); end
        default: begin last <= 5'd16; cell_t <= 7'd125; base <= 10'd598 + 10'((track - 6'd31) * 5'd17); end
        endcase

    function automatic logic [4:0] gcr(input logic [3:0] n);
        case (n)
        4'h0: gcr = 5'b01010; 4'h1: gcr = 5'b01011; 4'h2: gcr = 5'b10010; 4'h3: gcr = 5'b10011;
        4'h4: gcr = 5'b01110; 4'h5: gcr = 5'b01111; 4'h6: gcr = 5'b10110; 4'h7: gcr = 5'b10111;
        4'h8: gcr = 5'b01001; 4'h9: gcr = 5'b11001; 4'ha: gcr = 5'b11010; 4'hb: gcr = 5'b11011;
        4'hc: gcr = 5'b01101; 4'hd: gcr = 5'b11101; 4'he: gcr = 5'b11110; default: gcr = 5'b10101;
        endcase
    endfunction

    // Ten bits at a time: a byte in the drive's code, or as many of a sync mark (ones) or a
    // gap (0101...)
    enum logic [2:0] {SYNC1, HEADER, GAP1, SYNC2, DATA, GAP2} part;
    logic  [8:0] i;                     // in the part
    logic  [4:0] sector;
    logic  [7:0] sum, next;             // next: the .d64's next byte
    logic  [9:0] bits;
    logic  [3:0] nbit;
    logic  [6:0] t;
    logic  [2:0] n8;
    logic  [7:0] sh;
    logic        in_sync;
    logic  [6:0] low;
    wire   [7:0] h_byte = i == 0 ? 8'h08 : i == 1 ? {3'd0, sector} ^ {2'd0, track} ^ id1 ^ id2 : i == 2 ? {3'd0, sector}
                        : i == 3 ? {2'd0, track} : i == 4 ? id2 : i == 5 ? id1 : 8'h0f;
    wire   [7:0] d_byte = i == 0 ? 8'h07 : i <= 9'd256 ? next : i == 9'd257 ? sum : 8'h00;
    wire   [7:0] now = part == HEADER ? h_byte : d_byte;
    wire   [8:0] ends = part == SYNC1 || part == SYNC2 ? 9'd3 : part == HEADER ? 9'd7 : part == GAP1 ? 9'd6 : part == DATA ? 9'd259 : 9'd7;
    wire         spinning = motor && disk;
    assign sync_n = !(in_sync && spinning);
    assign byte_n = low == 0;
    always_ff @(posedge clk) begin
        if (low != 0)
            low <= low - 1'b1;
        if (req && done) begin
            req <= 0;
            next <= q;
        end
        if (spinning) begin
            t <= t >= cell_t - 7'd1 ? 7'd0 : t + 1'b1;
            if (t == 0) begin
                // A bit under the head
                sh <= {sh[6:0], bits[9]};
                bits <= {bits[8:0], 1'b1};
                nbit <= nbit == 4'd9 ? 4'd0 : nbit + 1'b1;
                if (in_sync)
                    n8 <= 0;
                else begin
                    n8 <= n8 + 1'b1;
                    if (n8 == 3'd7) begin
                        head <= {sh[6:0], bits[9]};
                        low <= 7'd80;
                    end
                end
                if (nbit == 4'd9) begin
                    in_sync <= part == SYNC1 || part == SYNC2;
                    bits <= part == SYNC1 || part == SYNC2 ? 10'h3ff : part == GAP1 || part == GAP2 ? 10'b0101010101
                          : {gcr(now[7:4]), gcr(now[3:0])};
                    if (part == DATA) begin
                        if (i != 0 && i <= 9'd256)
                            sum <= sum ^ next;
                        if (i < 9'd256) begin
                            req <= 1;
                            a <= {base + 10'(sector), i[7:0]};
                        end
                    end else
                        sum <= 0;
                    i <= i + 1'b1;
                    if (i == ends) begin
                        i <= 0;
                        case (part)
                        SYNC1: part <= HEADER;
                        HEADER: part <= GAP1;
                        GAP1: part <= SYNC2;
                        SYNC2: part <= DATA;
                        DATA: part <= GAP2;
                        default: begin
                            part <= SYNC1;
                            sector <= sector >= last ? 5'd0 : sector + 1'b1;
                        end
                        endcase
                    end
                end
            end
        end
        if (rst) begin
            part <= SYNC1;
            i <= 0;
            sector <= 0;
            nbit <= 0;
            t <= 0;
            n8 <= 0;
            low <= 0;
            req <= 0;
            in_sync <= 0;
        end
    end
endmodule

`default_nettype wire
