// The USB host's line engine: packets between a RAM and one of two ports, at
// low or full speed. 48 MHz: 4 clocks a full-speed bit, 32 a low-speed one.
//
// go, len: sends len bytes from adr on (SYNC before, EOP after; no bytes: an
// EOP alone, low speed's keep-alive); with rx, then waits for an answer and
// writes it (PID, data, CRC16) to adr on, in the RAM's upper half only. No
// answer: nothing is written. ok:
// the CRC16 was right. The firmware makes the CRCs of what it sends.
`default_nettype none
module usb8_sie (
    input  wire        clk, rst,
    input  wire        dp, dm,          // the port's, any time
    input  wire        fs,
    output logic       oe,
    output logic       o_dp, o_dm,

    input  wire        go,
    input  wire        rx,
    input  wire  [3:0] len,
    input  wire        adr_we,
    input  wire  [7:0] adr_d,
    output logic [7:0] adr,
    output wire        busy,
    output wire        ok,
    output wire  [1:0] line,            // {dp, dm}

    output wire        ram_we,
    output wire  [7:0] ram_d,
    input  wire  [7:0] ram_q
);
    typedef enum logic [2:0] {IDLE, TX, EOP, TURN, WAIT, RX, DONE} st_t;
    st_t st;
    logic [1:0] s1, s2;                 // {dp, dm}
    logic       lj;                     // the last level that was J or K
    logic [4:0] t;                      // within a bit
    logic [2:0] n;                      // bits of the byte
    logic [2:0] ones;
    logic [4:0] w;                      // bytes left; bits waited
    logic [7:0] sr;
    logic       nrz, want, wr;
    logic       sync;                   // receiving: SYNC's end seen
    logic       skip;                   // the PID isn't in the CRC
    logic [15:0] crc;

    assign line = s2;
    assign busy = st != IDLE;
    assign ok = crc == 16'hb001;
    assign ram_d = sr;
    assign ram_we = wr;

    wire tick = t[1:0] == 2'd3 && (fs || t[4:2] == 3'd7);
    // (full speed: the second clock after an edge; an edge can be seen a clock
    // late, so the first would read some bits twice)
    wire mid  = fs ? t[1:0] == 2'd1 : t == 5'd15;
    wire j    = s2[1] == fs;            // (of a differential level)
    wire se0  = s2 == 2'b00;
    // (between J and K both wires can be the same for a moment)
    wire edge_ = s2[1] != s2[0] && j != lj;
    wire bit_ = nrz == j;               // received: no change is a 1
    wire stuff = ones == 3'd6;

    always_ff @(posedge clk) begin
        s1 <= {dp, dm};
        s2 <= s1;
        if (s2[1] != s2[0]) lj <= j;
        wr <= 0;
        if (adr_we)
            adr <= adr_d;
        else if (wr)
            adr <= adr + 1'b1;
        t <= tick || ((st == WAIT || st == RX) && edge_) || st == IDLE ? 5'd0 : t + 1'b1;

        case (st)
        IDLE: begin
            oe <= 0;
            nrz <= 1;
            n <= 0;
            ones <= 0;
            sr <= 8'h80;
            w <= {1'b0, len};
            want <= rx;
            if (go) st <= len == 0 ? EOP : TX;
        end
        TX: if (t == 0) begin           // a bit starts
            oe <= 1;
            if (stuff || !sr[0]) begin
                nrz <= !nrz;
                {o_dp, o_dm} <= {!nrz ^ !fs, nrz ^ !fs};
                ones <= 0;
            end else begin
                {o_dp, o_dm} <= {nrz ^ !fs, !nrz ^ !fs};
                ones <= ones + 1'b1;
            end
            if (!stuff) begin
                sr <= {1'b0, sr[7:1]};
                n <= n + 1'b1;
            end
        end else if (tick && n == 0 && !stuff) begin
            sr <= ram_q;
            w <= w - 1'b1;
            if (w == 0) begin
                st <= EOP;
                n <= 0;
            end else
                adr <= adr + 1'b1;
        end
        EOP: begin                      // two bits of SE0, one of J
            if (t == 0) begin
                oe <= 1;
                {o_dp, o_dm} <= n[1] ? {fs, !fs} : 2'b00;
            end
            if (tick) begin
                n <= n + 1'b1;
                if (n == 3'd2) begin
                    st <= want ? TURN : IDLE;
                    oe <= 0;
                    n <= 0;
                end
            end
        end
        TURN: begin                     // the line's own J, through the synchroniser
            w <= 0;
            if (tick) st <= WAIT;
        end
        WAIT: begin                     // up to 24 bits for a K
            sync <= 0;
            skip <= 0;
            n <= 0;
            nrz <= 1;
            ones <= 0;
            crc <= '1;
            if (tick) w <= w + 1'b1;
            if (!j && s2[1] != s2[0]) st <= RX;
            else if (w[4:3] == 2'b11) st <= IDLE;
        end
        RX: if (mid) begin
            if (se0 || (stuff && bit_ && sync)) begin // the end, or no packet
                st <= DONE;
                n <= 0;
            end else begin
                nrz <= j;
                ones <= bit_ ? ones + 1'b1 : 3'd0;
                if (!sync)
                    sync <= bit_;       // the SYNC's last bit: the first 1
                else if (!stuff) begin
                    sr <= {bit_, sr[7:1]};
                    n <= n + 1'b1;
                    if (skip) crc <= {1'b0, crc[15:1]} ^ (bit_ ^ crc[0] ? 16'ha001 : 16'h0);
                    if (n == 3'd7) begin
                        wr <= adr[7];
                        skip <= 1;
                    end
                end
            end
        end
        DONE:                           // the EOP's end; at low speed the device's J, too
            if (!se0 && (fs || n[1])) st <= IDLE;
            else if (!se0 && tick) n <= n + 1'b1;
        default: st <= IDLE;
        endcase
        if (rst) begin
            st <= IDLE;
            oe <= 0;
        end
    end
endmodule
`default_nettype wire
