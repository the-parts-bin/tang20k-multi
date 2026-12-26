// The VIC-20's keyboard and joystick on the two 6522s' ports, from hid_scan's keys and
// pads: a PC's keys at the VIC's places, not by what is on them, where the two differ (as
// for the C64).
`default_nettype none

module vic_keys (
    input  wire         clk,
    input  wire         rst,
    input  wire   [7:0] key,            // hid_scan's
    input  wire         first,
    input  wire         last,
    input  wire  [11:0] pad1, pad2,
    input  wire   [7:0] pa, pb,         // the second 6522's outputs, high where it drives nothing
    output logic  [7:0] pa_in, pb_in,
    output logic  [3:0] stick_n,        // for the first: fire, left, down, up; right is on pb
    output logic        restore,        // down
    output logic        f10, f12
);
    // {none, SHIFT, port b's bit, port a's}
    logic  [7:0] k;
    always_comb
        case (key)
        // 1 3 5 7 9 + £ DEL
        8'h1e: k = 8'o000; 8'h20: k = 8'o001; 8'h22: k = 8'o002; 8'h24: k = 8'o003; 8'h26: k = 8'o004; 8'h2d, 8'h57: k = 8'o005;
        8'h49: k = 8'o006; 8'h2a: k = 8'o007;
        // arrow left W R Y I P * RETURN
        8'h35: k = 8'o010; 8'h1a: k = 8'o011; 8'h15: k = 8'o012; 8'h1c: k = 8'o013; 8'h0c: k = 8'o014; 8'h13: k = 8'o015;
        8'h30, 8'h55: k = 8'o016; 8'h28, 8'h58: k = 8'o017;
        // CTRL A D G J L ; RIGHT
        8'h2b, 8'he4: k = 8'o020; 8'h04: k = 8'o021; 8'h07: k = 8'o022; 8'h0a: k = 8'o023; 8'h0d: k = 8'o024; 8'h0f: k = 8'o025;
        8'h34: k = 8'o026; 8'h4f: k = 8'o027; 8'h50: k = 8'o127;
        // STOP LSH X V N , / DOWN
        8'h29: k = 8'o030; 8'he1: k = 8'o031; 8'h1b: k = 8'o032; 8'h19: k = 8'o033; 8'h11: k = 8'o034; 8'h36: k = 8'o035;
        8'h38, 8'h54: k = 8'o036; 8'h51: k = 8'o037; 8'h52: k = 8'o137;
        // SPACE Z C B M . RSH F1
        8'h2c: k = 8'o040; 8'h1d: k = 8'o041; 8'h06: k = 8'o042; 8'h05: k = 8'o043; 8'h10: k = 8'o044; 8'h37: k = 8'o045;
        8'he5: k = 8'o046; 8'h3a: k = 8'o047; 8'h3b: k = 8'o147;
        // C= S F H K : = F3
        8'he0, 8'he2: k = 8'o050; 8'h16: k = 8'o051; 8'h09: k = 8'o052; 8'h0b: k = 8'o053; 8'h0e: k = 8'o054; 8'h33: k = 8'o055;
        8'h31, 8'h32: k = 8'o056; 8'h3c: k = 8'o057; 8'h3d: k = 8'o157;
        // Q E T U O @ arrow up F5
        8'h14: k = 8'o060; 8'h08: k = 8'o061; 8'h17: k = 8'o062; 8'h18: k = 8'o063; 8'h12: k = 8'o064; 8'h2f: k = 8'o065;
        8'h4c: k = 8'o066; 8'h3e: k = 8'o067; 8'h3f: k = 8'o167;
        // 2 4 6 8 0 - HOME F7
        8'h1f: k = 8'o070; 8'h21: k = 8'o071; 8'h23: k = 8'o072; 8'h25: k = 8'o073; 8'h27: k = 8'o074; 8'h2e, 8'h56: k = 8'o075;
        8'h4a: k = 8'o076; 8'h40: k = 8'o077; 8'h41: k = 8'o177;
        default: k = 8'o200;
        endcase

    logic  [7:0] kr, key_r;
    logic        first_r, last_r, last_rr;
    logic [63:0] now, down;
    logic  [4:0] num_n, num;            // the number block's joystick: fire, right, left, down, up
    logic        res_n, f10_n, f12_n;
    // A pad's Start is F1, its Select RUN/STOP, its Y Space; A, B and X fire
    wire  [11:0] pads = pad1 | pad2;
    logic  [4:0] stick;
    always_ff @(posedge clk) begin
        kr <= k;
        key_r <= key;
        first_r <= first;
        last_r <= last;
        last_rr <= last_r;
        now <= (first_r ? 64'd0 : now) | (kr[7] ? 64'd0 : 64'd1 << kr[5:0]) | (kr[6] && !kr[7] ? 64'd1 << 6'o31 : 64'd0);
        num_n <= (first_r ? 5'd0 : num_n) | {key_r == 8'h62, key_r == 8'h5e, key_r == 8'h5c, key_r == 8'h5a || key_r == 8'h5d, key_r == 8'h60};
        res_n <= (first_r ? 1'b0 : res_n) | key_r == 8'h4b;
        f10_n <= (first_r ? 1'b0 : f10_n) | key_r == 8'h43;
        f12_n <= (first_r ? 1'b0 : f12_n) | key_r == 8'h45;
        if (last_rr) begin
            down <= now | (pads[11] ? 64'd1 << 6'o47 : 64'd0) | (pads[10] ? 64'd1 << 6'o30 : 64'd0) | (pads[7] ? 64'd1 << 6'o40 : 64'd0);
            num <= num_n;
            restore <= res_n;
            f10 <= f10_n;
            f12 <= f12_n;
        end
        stick <= num | {pads[4] | pads[5] | pads[6], pads[0], pads[1], pads[2], pads[3]};
        if (rst) begin
            down <= 0;
            num <= 0;
            restore <= 0;
            f10 <= 0;
            f12 <= 0;
        end
    end
    assign stick_n = ~{stick[4], stick[2:0]};

    wire   [7:0] pb_l = pb & {!stick[3], 7'h7f};
    always_ff @(posedge clk)
        for (int i = 0; i < 8; i++) begin
            logic lo_a, lo_b;
            lo_a = 0;
            lo_b = 0;
            for (int j = 0; j < 8; j++) begin
                lo_a |= down[j * 8 + i] && !pb_l[j];
                lo_b |= down[i * 8 + j] && !pa[j];
            end
            pa_in[i] <= pa[i] && !lo_a;
            pb_in[i] <= pb_l[i] && !lo_b;
        end
endmodule

`default_nettype wire
