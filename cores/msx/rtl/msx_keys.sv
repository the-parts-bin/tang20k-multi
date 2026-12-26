// The MSX's keyboard (the international one's 11 rows) from a PC's: what is on both is
// itself; the left Alt is GRAPH, the right one CODE, Page Up STOP, Page Down SELECT,
// F6 to F10 the shifted F1 to F5. A gamepad's Start is Space, its Select RETURN.
`default_nettype none

module msx_keys (
    input  wire         clk,
    input  wire         rst,
    input  wire   [7:0] key,            // hid_scan's
    input  wire         first,
    input  wire         last,
    input  wire         start, sel,
    input  wire   [3:0] row,
    output logic  [7:0] cols,           // low: down
    output logic        f11, f12        // down
);
    // {SHIFT, row, column}; row 15: none
    logic  [7:0] k;
    function automatic logic [7:0] at(input int row, input int col);
        at = {1'b0, 4'(row), 3'(col)};
    endfunction
    always_comb
        case (key) inside
        [8'h04:8'h1d]: k = 8'(key - 8'h04) + 8'd22;     // A to Z: from row 2, column 6 on
        [8'h1e:8'h26]: k = 8'(key - 8'h1d);             // 1 to 9: from row 0, column 1 on
        8'h27: k = at(0, 0);
        8'h2d: k = at(1, 2);            // - = \ [ ] ;
        8'h2e: k = at(1, 3);
        8'h31, 8'h32, 8'h64: k = at(1, 4);
        8'h2f: k = at(1, 5);
        8'h30: k = at(1, 6);
        8'h33: k = at(1, 7);
        8'h34: k = at(2, 0);            // ' ` , . /
        8'h35: k = at(2, 1);
        8'h36: k = at(2, 2);
        8'h37: k = at(2, 3);
        8'h38: k = at(2, 4);
        8'he1, 8'he5: k = at(6, 0);     // SHIFT CTRL GRAPH CAPS CODE
        8'he0, 8'he4: k = at(6, 1);
        8'he2: k = at(6, 2);
        8'h39: k = at(6, 3);
        8'he6: k = at(6, 4);
        [8'h3a:8'h3e]: k = 8'(key - 8'h3a) + 8'd53;     // F1 to F5: from row 6, column 5 on
        [8'h3f:8'h43]: k = (8'(key - 8'h3f) + 8'd53) | 8'h80;
        8'h29: k = at(7, 2);            // ESC TAB STOP BS SELECT RETURN
        8'h2b: k = at(7, 3);
        8'h4b, 8'h48: k = at(7, 4);
        8'h2a: k = at(7, 5);
        8'h4e: k = at(7, 6);
        8'h28, 8'h58: k = at(7, 7);
        8'h2c: k = at(8, 0);            // SPACE HOME INS DEL, left, up, down, right
        8'h4a: k = at(8, 1);
        8'h49: k = at(8, 2);
        8'h4c: k = at(8, 3);
        8'h50: k = at(8, 4);
        8'h52: k = at(8, 5);
        8'h51: k = at(8, 6);
        8'h4f: k = at(8, 7);
        8'h55: k = at(9, 0);            // the number block: * + / 0 to 9 - .
        8'h57: k = at(9, 1);
        8'h54: k = at(9, 2);
        8'h62: k = at(9, 3);
        [8'h59:8'h61]: k = 8'(key - 8'h59) + 8'd76;
        8'h56: k = at(10, 5);
        8'h63: k = at(10, 7);
        default: k = at(15, 0);
        endcase

    logic  [7:0] kr;
    logic        first_r, last_r, last_rr, f11_n, f12_n;
    logic  [7:0] now [0:10];
    logic  [7:0] down [0:10];
    always_ff @(posedge clk) begin
        kr <= k;
        first_r <= first;
        last_r <= last;
        last_rr <= last_r;
        for (int i = 0; i < 11; i++) begin
            now[i] <= (first_r ? 8'd0 : now[i]) | (kr[6:3] == 4'(i) ? 8'd1 << kr[2:0] : 8'd0) | (i == 6 && kr[7] ? 8'd1 : 8'd0);
            if (last_rr)
                down[i] <= now[i] | (i == 8 && start ? 8'h01 : 8'd0) | (i == 7 && sel ? 8'h80 : 8'd0);
        end
        f11_n <= (first ? 1'b0 : f11_n) | key == 8'h44;
        f12_n <= (first ? 1'b0 : f12_n) | key == 8'h45;
        if (last_r) begin
            f11 <= f11_n;
            f12 <= f12_n;
        end
        cols <= row < 4'd11 ? ~down[row] : 8'hff;
        if (rst) begin
            for (int i = 0; i < 11; i++)
                down[i] <= 0;
            f11 <= 0;
            f12 <= 0;
        end
    end
endmodule

`default_nettype wire
