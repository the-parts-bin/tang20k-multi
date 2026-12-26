// The ZX81's 40 keys from a PC's: letters, digits, Enter (NEWLINE) and Space (BREAK) are
// themselves, both Shifts SHIFT. Backspace and the arrows are the shifted keys that do that,
// and so are , ; ' (as ") - = / and the number block's * + for what a ZX81 has shifted.
// The gamepad: the arrows without Shift (5 to 8, what most games take), A is 0,
// Start NEWLINE, Select Space.
`default_nettype none

module zx81_keys (
    input  wire         clk,
    input  wire         rst,
    input  wire   [7:0] key,            // hid_scan's
    input  wire         first,
    input  wire         last,
    input  wire  [11:0] joy,
    input  wire         typing,         // instead: this one key
    input  wire   [7:0] typed,          // {SHIFT, none, row, column}
    input  wire   [7:0] rows,           // low: read this one
    output logic  [4:0] cols,           // low: down
    output logic        f5              // down
);
    // {SHIFT, none, row, column}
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
        8'he1, 8'he5: k = 8'o200;       // Shift
        8'h37, 8'h63: k = 8'o071;       // .
        8'h2a: k = 8'o240;              // Backspace: SHIFT 0
        8'h50: k = 8'o234;              // left, down, up, right: SHIFT 5 6 7 8
        8'h51: k = 8'o244;
        8'h52: k = 8'o243;
        8'h4f: k = 8'o242;
        8'h36: k = 8'o271;              // , ; ' - = / * +: SHIFT . X P J L V B K
        8'h33: k = 8'o202;
        8'h34: k = 8'o250;
        8'h2d, 8'h56: k = 8'o263;
        8'h2e: k = 8'o261;
        8'h38, 8'h54: k = 8'o204;
        8'h55: k = 8'o274;
        8'h57: k = 8'o262;
        default: k = 8'o100;
        endcase

    logic  [7:0] kr;
    logic        first_r, last_r, last_rr, f5_n;
    logic  [4:0] now [0:7];
    logic  [4:0] down [0:7];
    always_ff @(posedge clk) begin
        kr <= k;
        first_r <= first;
        last_r <= last;
        last_rr <= last_r;
        for (int i = 0; i < 8; i++) begin
            now[i] <= (first_r ? 5'd0 : now[i]) | (kr[5:3] == 3'(i) && !kr[6] ? 5'd1 << kr[2:0] : 5'd0)
                    | (i == 0 && kr[7] ? 5'b00001 : 5'd0);
            if (last_rr) begin
                down[i] <= now[i];
                case (i)
                3: down[i][4] <= now[i][4] | joy[1];                            // 5: left
                4: down[i] <= now[i] | {joy[2], joy[3], joy[0], 1'b0, joy[4]};  // 6 7 8 - 0: down, up, right, A
                6: down[i][0] <= now[i][0] | joy[11];
                7: down[i][0] <= now[i][0] | joy[10];
                default: ;
                endcase
            end
        end
        f5_n <= (first ? 1'b0 : f5_n) | key == 8'h3e;
        if (last_r)
            f5 <= f5_n;
        if (rst) begin
            for (int i = 0; i < 8; i++)
                down[i] <= 0;
            f5 <= 0;
        end
    end
    always_comb begin
        cols = '1;
        for (int i = 0; i < 8; i++)
            if (!rows[i])
                cols &= typing ? ~((typed[5:3] == 3'(i) && !typed[6] ? 5'd1 << typed[2:0] : 5'd0) | (i == 0 && typed[7] ? 5'd1 : 5'd0))
                               : ~down[i];
    end
endmodule

`default_nettype wire
