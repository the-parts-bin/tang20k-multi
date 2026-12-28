// The Videopac+'s keyboard, the two sticks and the RESET key, from hid_scan's keys and pads.
// A closed key joins a row and a column. The columns that are low are all that can be reached
// from a low row, through other rows too, as on the real membrane (after MiSTer's o2_keys): one
// step a clock, from the start again when anything changes.
`default_nettype none

module vp_keys (
    input  wire         clk,
    input  wire         rst,
    input  wire   [7:0] key,            // hid_scan's
    input  wire         first,
    input  wire         last,
    input  wire  [11:0] pad1, pad2,
    input  wire         two,            // there are two pads
    input  wire   [7:0] row_n,
    output logic  [7:0] col_n,
    output logic  [4:0] right_n,        // the sticks: action, left, down, right, up
    output logic  [4:0] left_n,
    output logic        reset
);
    // {none, row, column}
    logic  [6:0] k;
    always_comb
        case (key)
        // 0-9 space ? L P; on the number block too
        8'h27, 8'h62: k = 7'o00; 8'h1e, 8'h59: k = 7'o01; 8'h1f, 8'h5a: k = 7'o02; 8'h20, 8'h5b: k = 7'o03;
        8'h21, 8'h5c: k = 7'o04; 8'h22, 8'h5d: k = 7'o05; 8'h23, 8'h5e: k = 7'o06; 8'h24, 8'h5f: k = 7'o07;
        8'h25, 8'h60: k = 7'o10; 8'h26, 8'h61: k = 7'o11; 8'h2c: k = 7'o14; 8'h38: k = 7'o15; 8'h0f: k = 7'o16; 8'h13: k = 7'o17;
        // + W E R T U I O
        8'h57: k = 7'o20; 8'h1a: k = 7'o21; 8'h08: k = 7'o22; 8'h15: k = 7'o23; 8'h17: k = 7'o24; 8'h18: k = 7'o25;
        8'h0c: k = 7'o26; 8'h12: k = 7'o27;
        // Q S D F G H J K
        8'h14: k = 7'o30; 8'h16: k = 7'o31; 8'h07: k = 7'o32; 8'h09: k = 7'o33; 8'h0a: k = 7'o34; 8'h0b: k = 7'o35;
        8'h0d: k = 7'o36; 8'h0e: k = 7'o37;
        // A Z X C V B M .
        8'h04: k = 7'o40; 8'h1d: k = 7'o41; 8'h1b: k = 7'o42; 8'h06: k = 7'o43; 8'h19: k = 7'o44; 8'h05: k = 7'o45;
        8'h10: k = 7'o46; 8'h37, 8'h63: k = 7'o47;
        // - x / = Y N CLEAR ENTER
        8'h2d, 8'h56: k = 7'o50; 8'h55: k = 7'o51; 8'h54: k = 7'o52; 8'h2e: k = 7'o53; 8'h1c: k = 7'o54; 8'h11: k = 7'o55;
        8'h2a: k = 7'o56; 8'h28: k = 7'o57;
        // RET LOCK ; \ ] ' , [
        8'h58: k = 7'o60; 8'h39: k = 7'o61; 8'h33: k = 7'o62; 8'h31, 8'h32: k = 7'o63; 8'h30: k = 7'o64; 8'h34: k = 7'o65;
        8'h36: k = 7'o66; 8'h2f: k = 7'o67;
        // SHIFT BREAK CTRL ESC
        8'he1, 8'he5: k = 7'o70; 8'h4d: k = 7'o71; 8'he3: k = 7'o72; 8'h29: k = 7'o77;
        default: k = 7'o100;
        endcase

    logic  [6:0] kr;
    logic  [7:0] key_r;
    logic        first_r, last_r, last_rr;
    logic [63:0] now, down;
    logic  [4:0] arrow_n, arrow;
    logic        res_n, res;
    // The first pad's (either one's) other buttons: Start is 1, X 2, Y 3, L 0, R ENTER, Select RESET
    wire  [11:0] pads = pad1 | pad2;
    function automatic logic [4:0] stick(input logic [11:0] p);     // A or B is action
        stick = {p[4] | p[5], p[1], p[2], p[0], p[3]};
    endfunction
    always_ff @(posedge clk) begin
        kr <= k;
        key_r <= key;
        first_r <= first;
        last_r <= last;
        last_rr <= last_r;
        now <= (first_r ? 64'd0 : now) | (kr[6] ? 64'd0 : 64'd1 << kr[5:0]);
        arrow_n <= (first_r ? 5'd0 : arrow_n) |
                   {key_r == 8'he0 || key_r == 8'he4, key_r == 8'h50, key_r == 8'h51, key_r == 8'h4f, key_r == 8'h52};
        res_n <= (first_r ? 1'b0 : res_n) | key_r == 8'h3e;
        if (last_rr) begin
            down <= now;
            down[1] <= now[1] | pads[11];
            down[2] <= now[2] | pads[6];
            down[3] <= now[3] | pads[7];
            down[0] <= now[0] | pads[8];
            down[47] <= now[47] | pads[9];
            arrow <= arrow_n;
            res <= res_n;
        end
        // A single player has both sticks: which of them a game wants differs
        right_n <= ~(stick(pad1) | arrow);
        left_n <= ~(two ? stick(pad2) : stick(pad1) | arrow);
        reset <= res | pads[10];
        if (rst) begin
            down <= 0;
            arrow <= 0;
            res <= 0;
        end
    end

    logic  [7:0] low, rows, cols, to_cols, to_rows;
    logic [63:0] was;
    always_comb begin
        to_cols = 0;
        to_rows = 0;
        for (int r = 0; r < 8; r++) begin
            if (rows[r])
                to_cols |= was[r * 8 +: 8];
            to_rows[r] = |(cols & was[r * 8 +: 8]);
        end
    end
    always_ff @(posedge clk) begin
        low <= ~row_n;
        was <= down;
        if (low != ~row_n || was != down) begin
            rows <= ~row_n;
            cols <= 0;
        end else begin
            rows <= rows | to_rows;
            cols <= cols | to_cols;
        end
        col_n <= ~cols;
    end
endmodule

`default_nettype wire
