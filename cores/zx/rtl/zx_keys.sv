// The Spectrum's 40 keys from a PC's: letters, digits, Enter and Space are themselves,
// Shift is CAPS SHIFT, Ctrl and Alt SYMBOL SHIFT. Backspace, the arrows, Esc (BREAK), Caps Lock and
// Tab (both shifts) are what a Spectrum+ has keys for, and so are , . ; ' - = and /.
// A gamepad's Start is Enter, Select Space.
`default_nettype none

module zx_keys (
    input  wire         clk,
    input  wire         rst,
    input  wire   [7:0] key,            // hid_scan's
    input  wire         first,
    input  wire         last,
    input  wire         start, sel,
    input  wire   [7:0] rows,           // low: read this one
    output logic  [4:0] cols,           // low: down
    output logic        f5, f6          // down
);
    // {CAPS, SYMBOL, row, column}, 40 to 47 none
    logic  [7:0] k;
    always_comb
        case (key)
        8'h04: k = 8'o010; 8'h05: k = 8'o074; 8'h06: k = 8'o003; 8'h07: k = 8'o012; 8'h08: k = 8'o022;     // A B C D E
        8'h09: k = 8'o013; 8'h0a: k = 8'o014; 8'h0b: k = 8'o064; 8'h0c: k = 8'o052; 8'h0d: k = 8'o063;     // F G H I J
        8'h0e: k = 8'o062; 8'h0f: k = 8'o061; 8'h10: k = 8'o072; 8'h11: k = 8'o073; 8'h12: k = 8'o051;     // K L M N O
        8'h13: k = 8'o050; 8'h14: k = 8'o020; 8'h15: k = 8'o023; 8'h16: k = 8'o011; 8'h17: k = 8'o024;     // P Q R S T
        8'h18: k = 8'o053; 8'h19: k = 8'o004; 8'h1a: k = 8'o021; 8'h1b: k = 8'o002; 8'h1c: k = 8'o054;     // U V W X Y
        8'h1d: k = 8'o001;                                                                                 // Z
        8'h1e, 8'h59: k = 8'o030; 8'h1f, 8'h5a: k = 8'o031; 8'h20, 8'h5b: k = 8'o032;                      // 1 2 3
        8'h21, 8'h5c: k = 8'o033; 8'h22, 8'h5d: k = 8'o034; 8'h23, 8'h5e: k = 8'o044;                      // 4 5 6
        8'h24, 8'h5f: k = 8'o043; 8'h25, 8'h60: k = 8'o042; 8'h26, 8'h61: k = 8'o041;                      // 7 8 9
        8'h27, 8'h62: k = 8'o040;                                                                          // 0
        8'h28, 8'h58: k = 8'o060;       // Enter
        8'h2c: k = 8'o070;              // Space
        8'he1, 8'he5: k = 8'o000;       // Shift
        8'he0, 8'he2, 8'he4, 8'he6: k = 8'o071;
        8'h2a: k = 8'o240;              // Backspace: CAPS 0
        8'h50: k = 8'o234;              // left, down, up, right: CAPS 5 6 7 8
        8'h51: k = 8'o244;
        8'h52: k = 8'o243;
        8'h4f: k = 8'o242;
        8'h29: k = 8'o270;              // Esc: CAPS Space
        8'h39: k = 8'o231;              // Caps Lock: CAPS 2
        8'h2b: k = 8'o271;              // Tab: CAPS SYMBOL
        8'h36: k = 8'o173;              // , . ; ' - = /
        8'h37: k = 8'o172;
        8'h33: k = 8'o151;
        8'h34: k = 8'o143;
        8'h2d: k = 8'o163;
        8'h2e: k = 8'o161;
        8'h38: k = 8'o104;
        default: k = 8'o007;
        endcase

    logic  [7:0] kr;
    logic        first_r, last_r, last_rr, f5_n, f6_n;
    logic  [4:0] now [0:7];
    logic  [4:0] down [0:7];
    always_ff @(posedge clk) begin
        kr <= k;
        first_r <= first;
        last_r <= last;
        last_rr <= last_r;
        for (int i = 0; i < 8; i++) begin
            now[i] <= (first_r ? 5'd0 : now[i]) | (kr[5:3] == 3'(i) && kr[2:0] < 3'd5 ? 5'd1 << kr[2:0] : 5'd0)
                    | (i == 0 && kr[7] ? 5'b00001 : 5'd0) | (i == 7 && kr[6] ? 5'b00010 : 5'd0);
            if (last_rr)
                down[i] <= now[i] | (i == 6 && start ? 5'b00001 : 5'd0) | (i == 7 && sel ? 5'b00001 : 5'd0);
        end
        f5_n <= (first ? 1'b0 : f5_n) | key == 8'h3e;
        f6_n <= (first ? 1'b0 : f6_n) | key == 8'h3f;
        if (last_r) begin
            f5 <= f5_n;
            f6 <= f6_n;
        end
        if (rst) begin
            for (int i = 0; i < 8; i++)
                down[i] <= 0;
            f5 <= 0;
            f6 <= 0;
        end
    end
    always_comb begin
        cols = '1;
        for (int i = 0; i < 8; i++)
            if (!rows[i])
                cols &= ~down[i];
    end
endmodule

`default_nettype wire
