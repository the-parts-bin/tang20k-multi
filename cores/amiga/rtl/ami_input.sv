// The Amiga's keyboard, from what hid_scan.sv sees, and a USB mouse as the four contacts of
// an Amiga's.
//
// Which keys are down: all of them are looked up in one round of hid_scan's, then compared with
// what the Amiga knows, one change at a time. It takes a code when it has read the one before.
`default_nettype none

module ami_input (
    input  wire         clk,            // 28 MHz
    input  wire         rst,

    input  wire   [7:0] key,            // hid_scan.sv's
    input  wire         first, last,
    output logic        reset_keys,     // Ctrl and both Amiga keys

    output logic        level,          // changes with each new code
    output logic  [7:0] code_out,       // bit 7: up
    input  wire         ack,            // (while the Amiga reads it)

    input  wire         m_valid,        // a mouse's report
    input  wire   [7:0] m_dx, m_dy,
    output wire   [3:0] quad            // as right, left, down, up of a joystick there
);
    localparam logic [6:0] NONE = 7'h7f, CAPS = 7'h62;

    function automatic logic [6:0] code(input logic [7:0] u);
        case (u)
        8'h04: code = 7'h20; 8'h05: code = 7'h35; 8'h06: code = 7'h33; 8'h07: code = 7'h22;  // A B C D
        8'h08: code = 7'h12; 8'h09: code = 7'h23; 8'h0a: code = 7'h24; 8'h0b: code = 7'h25;  // E F G H
        8'h0c: code = 7'h17; 8'h0d: code = 7'h26; 8'h0e: code = 7'h27; 8'h0f: code = 7'h28;  // I J K L
        8'h10: code = 7'h37; 8'h11: code = 7'h36; 8'h12: code = 7'h18; 8'h13: code = 7'h19;  // M N O P
        8'h14: code = 7'h10; 8'h15: code = 7'h13; 8'h16: code = 7'h21; 8'h17: code = 7'h14;  // Q R S T
        8'h18: code = 7'h16; 8'h19: code = 7'h34; 8'h1a: code = 7'h11; 8'h1b: code = 7'h32;  // U V W X
        8'h1c: code = 7'h15; 8'h1d: code = 7'h31;                                            // Y Z
        8'h1e, 8'h1f, 8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h25, 8'h26, 8'h27: code = 7'(u - 8'h1d); // 1-9, 0
        8'h28: code = 7'h44; 8'h29: code = 7'h45; 8'h2a: code = 7'h41; 8'h2b: code = 7'h42;  // Return Esc Backspace Tab
        8'h2c: code = 7'h40; 8'h2d: code = 7'h0b; 8'h2e: code = 7'h0c; 8'h2f: code = 7'h1a;  // Space - = [
        8'h30: code = 7'h1b; 8'h31: code = 7'h0d; 8'h32: code = 7'h2b; 8'h33: code = 7'h29;  // ] \ # ;
        8'h34: code = 7'h2a; 8'h35: code = 7'h00; 8'h36: code = 7'h38; 8'h37: code = 7'h39;  // ' ` , .
        8'h38: code = 7'h3a; 8'h39: code = CAPS;                                             // / Caps Lock
        8'h3a, 8'h3b, 8'h3c, 8'h3d, 8'h3e, 8'h3f, 8'h40, 8'h41, 8'h42, 8'h43: code = 7'(u + 8'h16); // F1-F10
        8'h49, 8'h4d: code = 7'h5f; 8'h4c: code = 7'h46;                                     // Insert, End: Help; Delete
        8'h4a: code = 7'h5a; 8'h4b: code = 7'h5b; 8'h4e: code = 7'h67;                       // Home, PgUp: ( ); PgDn: right Amiga
        8'h4f: code = 7'h4e; 8'h50: code = 7'h4f; 8'h51: code = 7'h4d; 8'h52: code = 7'h4c;  // right left down up
        8'h54: code = 7'h5c; 8'h55: code = 7'h5d; 8'h56: code = 7'h4a; 8'h57: code = 7'h5e;  // the keypad's / * - +
        8'h58: code = 7'h43; 8'h59: code = 7'h1d; 8'h5a: code = 7'h1e; 8'h5b: code = 7'h1f;  // Enter 1 2 3
        8'h5c: code = 7'h2d; 8'h5d: code = 7'h2e; 8'h5e: code = 7'h2f; 8'h5f: code = 7'h3d;  // 4 5 6 7
        8'h60: code = 7'h3e; 8'h61: code = 7'h3f; 8'h62: code = 7'h0f; 8'h63: code = 7'h3c;  // 8 9 0 .
        8'h64: code = 7'h30; 8'he0, 8'he4: code = 7'h63; 8'he1: code = 7'h60; 8'he5: code = 7'h61;   // < Ctrl Shift Shift
        8'he2: code = 7'h64; 8'he6: code = 7'h65; 8'he3: code = 7'h66; 8'he7: code = 7'h67;  // Alt Alt Amiga Amiga
        default: code = NONE;
        endcase
    endfunction
    logic        now [0:127];
    logic        sent [0:127];
    enum logic [1:0] {CLEAR, GATHER, TELL} ks;
    logic  [6:0] kn;
    logic  [6:0] k_code;
    logic        k_first, k_last, k_in;
    logic        now_we, now_d;
    logic  [6:0] now_a;
    always_comb begin
        now_a = kn;
        now_d = 0;
        now_we = ks == CLEAR;
        if (ks == GATHER) begin
            now_a = k_code;
            now_d = 1;
            now_we = k_in || k_first;
        end
    end
    always_ff @(posedge clk)
        if (now_we)
            now[now_a] <= now_d;
    logic        k_ev, k_take;          // a key's change waits, is taken
    logic  [7:0] k_byte;
    logic        fresh;                 // after a reset no key is known to be down
    logic        caps;                  // its light: the key tells of that, not of itself
    logic  [2:0] three;
    wire         k_now = now[kn], k_was = sent[kn] && !fresh;
    wire         look = ks == TELL && !k_ev;
    always_ff @(posedge clk) begin
        k_code <= code(key);
        k_first <= first;
        k_last <= last;
        if (k_take)
            k_ev <= 0;
        case (ks)
        CLEAR: begin
            kn <= kn + 1'b1;
            k_in <= 0;
            if (kn == 7'd127)
                ks <= GATHER;
        end
        GATHER: begin
            if (k_first)
                k_in <= 1;
            if (k_in && k_last) begin
                k_in <= 0;
                ks <= TELL;
                kn <= 0;
            end
        end
        default:
            if (look) begin
                if (kn != NONE && k_now != k_was) begin
                    k_byte <= {!k_now, kn};
                    k_ev <= 1;
                    if (kn == CAPS) begin
                        k_ev <= k_now;
                        k_byte <= {caps, kn};
                        caps <= caps ^ k_now;
                    end
                end
                case (kn)
                7'h63: three[0] <= k_now;
                7'h66: three[1] <= k_now;
                7'h67: three[2] <= k_now;
                default: ;
                endcase
                kn <= kn + 1'b1;
                if (kn == 7'd127) begin
                    fresh <= 0;
                    ks <= CLEAR;
                end
            end
        endcase
        reset_keys <= &three;
        if (rst) begin
            ks <= CLEAR;
            kn <= 0;
            k_ev <= 0;
            fresh <= 1;
            caps <= 0;
        end
    end
    always_ff @(posedge clk)
        if (look)
            sent[kn] <= k_now;

    // One code at a time: until it is read, or a while, and then a millisecond more
    logic        waiting;
    logic [21:0] t;
    always_ff @(posedge clk) begin
        k_take <= 0;
        t <= t - (t != 0);
        if (t == 0 && !waiting && k_ev && !k_take) begin
            code_out <= k_byte;
            level <= !level;
            waiting <= 1;
            k_take <= 1;
            t <= '1;
        end else if (waiting && (ack || t == 0)) begin
            waiting <= 0;
            t <= 22'd32767;
        end
        if (rst) begin
            waiting <= 0;
            t <= '1;
        end
    end

    // ---------------------------------------------------------------------
    // The mouse: its way still to go, a step every 18 us

    logic signed [9:0] dx, dy;
    logic        [1:0] px, py;
    logic        [8:0] step;
    function automatic logic signed [9:0] more(input logic signed [9:0] have, input logic [7:0] add);
        logic signed [10:0] s;
        s = 11'(have) + 11'(signed'(add));
        more = s > 11'sd400 ? 10'sd400 : s < -11'sd400 ? -10'sd400 : s[9:0];
    endfunction
    always_ff @(posedge clk) begin
        step <= step + 1'b1;
        if (m_valid) begin
            dx <= more(dx, m_dx);
            dy <= more(dy, m_dy);
        end else if (&step) begin
            if (dx != 0) begin
                dx <= dx[9] ? dx + 1'b1 : dx - 1'b1;
                px <= dx[9] ? px - 1'b1 : px + 1'b1;
            end
            if (dy != 0) begin
                dy <= dy[9] ? dy + 1'b1 : dy - 1'b1;
                py <= dy[9] ? py - 1'b1 : py + 1'b1;
            end
        end
        if (rst) begin
            dx <= 0;
            dy <= 0;
        end
    end
    assign quad = {py[1] ^ py[0], px[1] ^ px[0], py[1], px[1]};
endmodule

`default_nettype wire
