// The ST's keyboard, mouse and joysticks: what its 6301 with Atari's program does at the other
// end of the serial line, 7812.5 bits a second, from the documentation of its commands.
//
// Keys go down and up as they do on the USB keyboards. The mouse is a USB mouse; the first
// gamepad is the joystick in port 1, a second one the one in port 0 (whose button is the
// mouse's left one, as port 1's is the right one, while there is a mouse).
//
// Not there: programs that are sent to it (commands 20, 22: a few demos), joysticks as cursor
// keys (19) and the monitoring modes (17, 18). Its clock keeps the time it is given.
`default_nettype none

module st_ikbd (
    input  wire         clk,            // 32 MHz
    input  wire         rst,

    input  wire         rx,             // from the ST's ACIA
    output logic        tx,

    input  wire   [7:0] key,            // hid_scan.sv's
    input  wire         first, last,
    input  wire  [11:0] pad1, pad2,
    input  wire         m_valid,        // a mouse's report
    input  wire   [7:0] m_btn, m_dx, m_dy
);
    localparam int BIT = 4096;          // clocks: the ACIA's idea of it

    // ---------------------------------------------------------------------
    // The line

    logic  [1:0] rx_s;
    logic [11:0] rx_t;
    logic  [3:0] rx_n;                  // bits to come
    logic  [7:0] rx_b;
    logic        got;                   // rx_b is new
    always_ff @(posedge clk) begin
        rx_s <= {rx_s[0], rx};
        got <= 0;
        rx_t <= rx_t - 1'b1;
        if (rx_n == 0) begin
            rx_t <= 12'(BIT / 2);
            if (!rx_s[1])
                rx_n <= 4'd10;
        end else if (rx_t == 0) begin   // the start bit's middle, then each bit's
            rx_n <= rx_n - 1'b1;
            if (rx_n == 4'd10 && rx_s[1])
                rx_n <= 0;
            else if (rx_n == 4'd1)
                got <= rx_s[1];
            else if (rx_n != 4'd10)
                rx_b <= {rx_s[1], rx_b[7:1]};
        end
        if (rst)
            rx_n <= 0;
    end

    logic  [7:0] fifo [0:15];
    logic  [4:0] put_i, get_i;
    wire   [4:0] used = put_i - get_i;
    wire         empty = used == 0;
    logic        put;
    logic  [7:0] put_d;
    logic [11:0] tx_t;
    logic  [3:0] tx_n;
    logic  [8:0] tx_b;
    logic        hold;                  // output paused (command 13)
    always_ff @(posedge clk) begin
        if (put) begin
            fifo[put_i[3:0]] <= put_d;
            put_i <= put_i + 1'b1;
        end
        tx_t <= tx_t - 1'b1;
        if (tx_t == 0) begin
            if (tx_n != 0) begin
                tx_n <= tx_n - 1'b1;
                {tx_b, tx} <= {1'b1, tx_b};
            end else if (!empty && !hold) begin
                tx <= 0;
                tx_b <= {1'b1, fifo[get_i[3:0]]};
                tx_n <= 4'd9;
                get_i <= get_i + 1'b1;
            end
        end
        if (rst) begin
            tx <= 1;
            tx_n <= 0;
            put_i <= 0;
            get_i <= 0;
            tx_t <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Which keys are down: all of them are looked up in one round of hid_scan's, then
    // compared with what the ST knows, one change at a time

    function automatic logic [6:0] code(input logic [7:0] u);
        case (u)
        8'h04: code = 7'h1e; 8'h05: code = 7'h30; 8'h06: code = 7'h2e; 8'h07: code = 7'h20;  // A B C D
        8'h08: code = 7'h12; 8'h09: code = 7'h21; 8'h0a: code = 7'h22; 8'h0b: code = 7'h23;  // E F G H
        8'h0c: code = 7'h17; 8'h0d: code = 7'h24; 8'h0e: code = 7'h25; 8'h0f: code = 7'h26;  // I J K L
        8'h10: code = 7'h32; 8'h11: code = 7'h31; 8'h12: code = 7'h18; 8'h13: code = 7'h19;  // M N O P
        8'h14: code = 7'h10; 8'h15: code = 7'h13; 8'h16: code = 7'h1f; 8'h17: code = 7'h14;  // Q R S T
        8'h18: code = 7'h16; 8'h19: code = 7'h2f; 8'h1a: code = 7'h11; 8'h1b: code = 7'h2d;  // U V W X
        8'h1c: code = 7'h15; 8'h1d: code = 7'h2c;                                            // Y Z
        8'h1e, 8'h1f, 8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h25, 8'h26, 8'h27: code = 7'(u - 8'h1c); // 1-9, 0
        8'h28: code = 7'h1c; 8'h29: code = 7'h01; 8'h2a: code = 7'h0e; 8'h2b: code = 7'h0f;  // Return Esc Backspace Tab
        8'h2c: code = 7'h39; 8'h2d: code = 7'h0c; 8'h2e: code = 7'h0d; 8'h2f: code = 7'h1a;  // Space - = [
        8'h30: code = 7'h1b; 8'h31, 8'h32: code = 7'h2b; 8'h33: code = 7'h27; 8'h34: code = 7'h28; // ] \ ; '
        8'h35: code = 7'h29; 8'h36: code = 7'h33; 8'h37: code = 7'h34; 8'h38: code = 7'h35;  // ` , . /
        8'h39: code = 7'h3a;                                                                 // Caps Lock
        8'h3a, 8'h3b, 8'h3c, 8'h3d, 8'h3e, 8'h3f, 8'h40, 8'h41, 8'h42, 8'h43: code = 7'(u + 8'h01); // F1-F10
        8'h49: code = 7'h52; 8'h4a: code = 7'h47; 8'h4b: code = 7'h62; 8'h4c: code = 7'h53;  // Insert Home PgUp: Help, Delete
        8'h4d, 8'h4e: code = 7'h61; 8'h4f: code = 7'h4d; 8'h50: code = 7'h4b;                // End, PgDn: Undo, right left
        8'h51: code = 7'h50; 8'h52: code = 7'h48; 8'h47: code = 7'h64; 8'h53: code = 7'h63;  // down up, Scroll Lock ) Num Lock (
        8'h54: code = 7'h65; 8'h55: code = 7'h66; 8'h56: code = 7'h4a; 8'h57: code = 7'h4e;  // the keypad's / * - +
        8'h58: code = 7'h72; 8'h59: code = 7'h6d; 8'h5a: code = 7'h6e; 8'h5b: code = 7'h6f;  // Enter 1 2 3
        8'h5c: code = 7'h6a; 8'h5d: code = 7'h6b; 8'h5e: code = 7'h6c; 8'h5f: code = 7'h67;  // 4 5 6 7
        8'h60: code = 7'h68; 8'h61: code = 7'h69; 8'h62: code = 7'h70; 8'h63: code = 7'h71;  // 8 9 0 .
        8'h64: code = 7'h60;                                                                 // the key beside the left Shift
        8'he0, 8'he4: code = 7'h1d; 8'he1: code = 7'h2a; 8'he5: code = 7'h36; 8'he2, 8'he6: code = 7'h38; // Ctrl Shift Shift Alt
        default: code = 7'h00;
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
    wire         k_now = now[kn], k_sent = sent[kn];
    logic        fresh;                 // after a reset no key is known to be down
    always_ff @(posedge clk) begin
        k_code <= code(key);
        k_first <= first;
        k_last <= last;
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
            if (!k_ev || k_take) begin
                if (kn != 0 && k_now != (k_sent && !fresh)) begin
                    k_ev <= 1;
                    k_byte <= {!k_now, kn};
                end else
                    k_ev <= 0;
                kn <= kn + 1'b1;
                if (kn == 7'd127) begin
                    fresh <= 0;
                    ks <= CLEAR;
                end
            end
        endcase
        if (k_take && ks != TELL)
            k_ev <= 0;
        if (rst) begin
            ks <= CLEAR;
            kn <= 0;
            k_ev <= 0;
            fresh <= 1;
        end
    end
    always_ff @(posedge clk)
        if (ks == TELL && (!k_ev || k_take))
            sent[kn] <= k_now;

    // ---------------------------------------------------------------------
    // Commands: the byte, then its parameters

    function automatic logic [2:0] params(input logic [7:0] c);
        case (c)
        8'h07, 8'h17, 8'h80: params = 3'd1;
        8'h0a, 8'h0b, 8'h0c, 8'h21, 8'h22: params = 3'd2;
        8'h20: params = 3'd3;
        8'h09: params = 3'd4;
        8'h0e: params = 3'd5;
        8'h19, 8'h1b: params = 3'd6;
        default: params = 3'd0;
        endcase
    endfunction
    logic  [7:0] cmd;
    logic  [2:0] c_n;                   // parameters to come
    logic  [7:0] skip;                  // a program's bytes to come
    logic [47:0] arg;                   // the parameters, the last one lowest
    logic        run;                   // cmd is complete
    always_ff @(posedge clk) begin
        run <= 0;
        if (got) begin
            if (skip != 0)
                skip <= skip - 1'b1;
            else if (c_n != 0) begin
                arg <= {arg[39:0], rx_b};
                c_n <= c_n - 1'b1;
                run <= c_n == 3'd1;
                if (c_n == 3'd1 && cmd == 8'h20)
                    skip <= rx_b;
            end else begin
                cmd <= rx_b;
                c_n <= params(rx_b);
                run <= params(rx_b) == 0;
            end
        end
        if (rst) begin
            c_n <= 0;
            skip <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // Mouse and joysticks

    logic        rel, abs, m_off;       // the mouse: motion, position, nothing
    logic        joy_ev, joy_off;       // joysticks: each change, nothing (else when asked)
    logic        y_up;                  // Y counts from the bottom
    logic  [7:0] thr_x, thr_y;
    logic  [7:0] act;                   // what buttons do (command 07)
    logic [15:0] max_x, max_y, pos_x, pos_y;
    logic  [3:0] abs_btn;               // since the last question: {left up, left down, right up, right down}
    logic signed [9:0] dx, dy;          // motion not told yet
    logic  [1:0] btn, btn_told;         // {left, right}
    logic  [7:0] joy0, joy1, told0, told1;
    logic  [1:0] usb_btn;
    wire         mouse_on = !m_off;
    // {fire, 000, right, left, down, up}
    wire   [7:0] stick1 = {pad1[4], 3'd0, pad1[0], pad1[1], pad1[2], pad1[3]};
    wire   [7:0] stick0 = {pad2[4], 3'd0, pad2[0], pad2[1], pad2[2], pad2[3]};
    function automatic logic signed [9:0] add(input logic signed [9:0] a, input logic signed [7:0] b);
        logic signed [10:0] s;
        s = 11'(a) + 11'(b);
        add = s > 11'sd500 ? 10'sd500 : s < -11'sd500 ? -10'sd500 : 10'(s);
    endfunction
    function automatic logic signed [7:0] part(input logic signed [9:0] a);     // as much as fits
        part = a > 10'sd127 ? 8'sd127 : a < -10'sd127 ? -8'sd127 : 8'(a);
    endfunction
    function automatic logic [15:0] move(input logic [15:0] p, input logic signed [7:0] d, input logic [15:0] max);
        logic signed [17:0] s;
        s = $signed({2'b00, p}) + 18'(d);
        move = s < 0 ? 16'd0 : s > $signed({2'b00, max}) ? max : s[15:0];
    endfunction
    wire signed [7:0] sx = part(dx), sy = part(dy);
    wire   [7:0] ax = dx[9] ? 8'(-sx) : sx, ay = dy[9] ? 8'(-sy) : sy;
    wire         moved = ax >= thr_x && ax != 0 || ay >= thr_y && ay != 0;

    // What goes out, up to eight bytes, the first one highest
    logic [63:0] out;
    logic  [3:0] out_n;
    logic [47:0] clock;
    logic [19:0] wait_t;                // before the answer to a reset
    logic        booting;
    wire         room = used <= 5'd7 && !put && out_n == 0;
    wire         quiet = booting;

    always_ff @(posedge clk) begin
        put <= 0;
        k_take <= 0;
        joy1 <= joy_off ? 8'd0 : mouse_on ? {1'b0, stick1[6:0]} : stick1;
        joy0 <= joy_off || mouse_on ? 8'd0 : stick0;
        btn <= {usb_btn[1] || stick0[7], usb_btn[0] || stick1[7]};
        if (m_valid) begin
            usb_btn <= {m_btn[0], m_btn[1]};
            dx <= add(dx, m_dx);
            dy <= add(dy, m_dy);
        end
        if (btn[1] != btn_told[1] && abs) abs_btn[btn[1] ? 2 : 3] <= 1;
        if (btn[0] != btn_told[0] && abs) abs_btn[btn[0] ? 0 : 1] <= 1;
        if (abs) btn_told <= btn;

        if (out_n != 0) begin
            put <= 1;
            put_d <= out[63:56];
            out <= {out[55:0], 8'd0};
            out_n <= out_n - 1'b1;
        end else if (booting) begin
            wait_t <= wait_t - 1'b1;
            if (wait_t == 0) begin
                booting <= 0;
                out <= {8'hf1, 56'd0};
                out_n <= 4'd1;
            end
        end else if (room && !m_valid && !run) begin
            if (k_ev && !k_take) begin
                k_take <= 1;
                out <= {k_byte, 56'd0};
                out_n <= 4'd1;
            end else if (rel && mouse_on && (moved || btn != btn_told)) begin
                out <= {6'b111110, btn, sx, y_up ? 8'(-sy) : sy, 40'd0};
                out_n <= 4'd3;
                btn_told <= btn;
                dx <= dx - 10'(sx);
                dy <= dy - 10'(sy);
            end else if (abs && mouse_on && (sx != 0 || sy != 0)) begin
                pos_x <= move(pos_x, sx, max_x);
                pos_y <= move(pos_y, y_up ? 8'(-sy) : sy, max_y);
                dx <= dx - 10'(sx);
                dy <= dy - 10'(sy);
            end else if (joy_ev && !joy_off && joy1 != told1) begin
                out <= {8'hff, joy1, 48'd0};
                out_n <= 4'd2;
                told1 <= joy1;
            end else if (joy_ev && !joy_off && joy0 != told0) begin
                out <= {8'hfe, joy0, 48'd0};
                out_n <= 4'd2;
                told0 <= joy0;
            end
        end

        // (an answer pushes out what was to be told: it is asked for seldom)
        if (run) begin
            hold <= 0;                  // any command but 13 lets it go on
            case (cmd)
            8'h80: if (arg[7:0] == 8'h01) begin
                booting <= 1;
                wait_t <= '1;           // 33 ms
                {rel, abs, m_off, joy_ev, joy_off, y_up} <= 6'b100100;
                thr_x <= 8'd1;
                thr_y <= 8'd1;
                act <= 0;
                told0 <= 0;
                told1 <= 0;
                dx <= 0;
                dy <= 0;
                out_n <= 0;
            end
            8'h07: act <= arg[7:0];
            8'h08: {rel, abs, m_off} <= 3'b100;
            8'h09: begin
                {rel, abs, m_off} <= 3'b010;
                max_x <= arg[31:16];
                max_y <= arg[15:0];
                pos_x <= arg[31:16] >> 1;
                pos_y <= arg[15:0] >> 1;
                abs_btn <= 0;
            end
            8'h0a: {rel, abs, m_off} <= 3'b000;
            8'h0b: {thr_x, thr_y} <= arg[15:0];
            8'h0d: if (abs) begin
                out <= {8'hf7, 4'd0, abs_btn, pos_x, pos_y, 16'd0};
                out_n <= 4'd6;
                abs_btn <= 0;
            end
            8'h0e: {pos_x, pos_y} <= arg[31:0];
            8'h0f: y_up <= 1;
            8'h10: y_up <= 0;
            8'h12: {rel, abs, m_off} <= 3'b001;
            8'h13: hold <= 1;
            8'h14: {joy_ev, joy_off, rel, abs, m_off} <= 5'b10001;      // (both without the mouse)
            8'h15: {joy_ev, joy_off, rel, abs, m_off} <= 5'b00001;
            8'h16: begin
                out <= {8'hfd, joy0, joy1, 40'd0};
                out_n <= 4'd3;
            end
            8'h1a: {joy_ev, joy_off} <= 2'b01;
            8'h1b: clock <= arg;
            8'h1c: begin
                out <= {8'hfc, clock, 8'd0};
                out_n <= 4'd7;
            end
            8'h21: begin                // its memory: nothing in it
                out <= {8'hf6, 8'h20, 48'd0};
                out_n <= 4'd8;
            end
            8'h87: begin out <= {8'hf6, 8'h07, act, 40'd0}; out_n <= 4'd8; end
            8'h88, 8'h89, 8'h8a: begin
                out <= {8'hf6, abs ? {8'h09, max_x, max_y} : {rel ? 8'h08 : 8'h0a, 32'd0}, 16'd0};
                out_n <= 4'd8;
            end
            8'h8b: begin out <= {8'hf6, 8'h0b, thr_x, thr_y, 32'd0}; out_n <= 4'd8; end
            8'h8f, 8'h90: begin out <= {8'hf6, y_up ? 8'h0f : 8'h10, 48'd0}; out_n <= 4'd8; end
            8'h92: begin out <= {8'hf6, m_off ? 8'h12 : 8'h00, 48'd0}; out_n <= 4'd8; end
            8'h94, 8'h95: begin out <= {8'hf6, joy_ev ? 8'h14 : 8'h15, 48'd0}; out_n <= 4'd8; end
            8'h9a: begin out <= {8'hf6, joy_off ? 8'h1a : 8'h00, 48'd0}; out_n <= 4'd8; end
            default: ;
            endcase
            if (cmd == 8'h12 || cmd == 8'h14) begin
                told0 <= cmd == 8'h14 ? ~joy0 : told0;  // 14 has both told at once
                told1 <= cmd == 8'h14 ? ~joy1 : told1;
            end
        end

        if (rst) begin
            {rel, abs, m_off, joy_ev, joy_off, y_up} <= 6'b100100;
            thr_x <= 8'd1;
            thr_y <= 8'd1;
            act <= 0;
            out_n <= 0;
            booting <= 0;
            hold <= 0;
            dx <= 0;
            dy <= 0;
            usb_btn <= 0;
            btn_told <= 0;
            told0 <= 0;
            told1 <= 0;
            abs_btn <= 0;
            clock <= 48'h87_01_01_00_00_00;
        end
    end
endmodule

`default_nettype wire
