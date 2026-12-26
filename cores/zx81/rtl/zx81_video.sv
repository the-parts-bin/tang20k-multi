// The ZX81's picture. The CPU makes it: it runs through the display file in the upper
// half of the address space, where it is shown NOPs instead of the characters, and puts I and R on
// the bus for the refresh; then the character latched before and the row counter are the
// ROM's lower address bits, and what comes is shifted out. The hardware adds the lines'
// syncs, 207 clocks apart, an NMI for each while the program has them on, and the
// frame's sync, which lasts from reading the keyboard to the next OUT.
// After Grant Searle's description of the circuit, and MiSTer's ZX81 core.
//
// What comes out is for frame_store.sv: 320 x 240 around the characters. Like a
// television, it goes by the frames' syncs and counts the lines itself.
`default_nettype none

module zx81_video (
    input  wire         clk,            // 26 MHz
    input  wire         rst,
    input  wire         zx81,           // else a ZX80, which has no NMIs
    input  wire         cen_p,          // the CPU's clock rises, 3.25 MHz
    input  wire         dot_ce,         // 6.5 MHz

    input  wire  [15:0] a,
    input  wire         m1_n, mreq_n, iorq_n, wr_n, rfsh_n, halt_n,
    input  wire         kbd,            // port FE is read
    input  wire   [7:0] mem,            // what the memory has at a
    output wire         nop,            // the CPU gets a NOP instead
    output logic  [7:0] ch,             // the character
    output logic  [2:0] row,
    output wire         nmi_n,
    output wire         wait_n,

    output logic        frame, line, ce, de,
    output logic        white,
    output wire         ink             // the characters', undelayed
);
    // Lines, NMIs, frames
    logic  [7:0] t;
    logic        hsync, hsync_r, nmi_on, sync;
    wire         ack = !m1_n && !iorq_n;
    assign nmi_n = !(nmi_on && hsync);
    assign wait_n = !halt_n || nmi_n;   // (so that an NMI always comes the same time after a line's start)
    always_ff @(posedge clk) begin
        if (cen_p) begin
            t <= t == 8'd206 ? 8'd0 : t + 1'b1;
            if (t == 8'd15)
                hsync <= 1;
            if (t == 8'd31)
                hsync <= 0;
        end
        if (ack) begin
            t <= 0;
            hsync <= 0;
        end
        if (!iorq_n && !wr_n && a[1:0] == 2'b01)
            nmi_on <= 0;
        if (!iorq_n && !wr_n && a[1:0] == 2'b10)
            nmi_on <= zx81;
        if (!iorq_n && !wr_n && !nmi_on)
            sync <= 0;
        if (kbd && !nmi_on)
            sync <= 1;
        if (rst) begin
            t <= 0;
            hsync <= 0;
            nmi_on <= 0;
            sync <= 0;
        end
    end

    // Characters
    logic        some, load_r, inverse, on;
    logic  [7:0] bits;
    wire         load = mreq_n && some && cen_p && on;
    assign nop = a[15] && !mem[6] && halt_n;
    always_ff @(posedge clk) begin
        if (cen_p && rfsh_n && !mreq_n) begin
            ch <= mem;
            some <= nop;
        end
        if (dot_ce) begin
            bits <= {bits[6:0], 1'b0};
            if (cen_p && mreq_n)
                inverse <= 0;
            load_r <= load;
            if (load && !load_r) begin
                bits <= !m1_n && nop ? 8'd0 : mem;
                inverse <= ch[7];
            end
            hsync_r <= hsync;
            if (hsync && !hsync_r)
                row <= row + 1'b1;
        end
        if (sync)
            row <= 0;
    end

    // The television: lines of 414 dots, in step with the machine's since the last
    // frame's sync; one of less than three lines is none
    localparam logic [8:0] X0 = 9'd77;
    localparam logic [6:0] Y0 = 7'd31;  // lines from there to the first
    logic  [8:0] x;
    logic  [2:0] was;
    logic  [6:0] y;
    logic        wrap, wrap_r;
    assign on = !nmi_on;
    assign ink = bits[7] ^ inverse;
    always_ff @(posedge clk) begin
        frame <= 0;
        ce <= dot_ce;
        de <= x >= X0 && x < X0 + 9'd320;
        white <= !ink && !sync;
        wrap <= 0;
        wrap_r <= wrap;
        line <= wrap_r;
        if (dot_ce) begin
            x <= x == 9'd413 ? 9'd0 : x + 1'b1;
            if (hsync && !hsync_r) begin
                was <= {was[1:0], sync};
                if (&was) begin
                    x <= 0;
                    y <= 0;
                end
            end
            wrap <= x == X0 - 9'd4;
        end
        if (wrap) begin
            if (y == Y0)
                frame <= 1;
            if (y != '1)
                y <= y + 1'b1;
        end
        if (rst) begin
            x <= 0;
            y <= '1;
            was <= 0;
        end
    end
endmodule

`default_nettype wire
