// Cartridges: where the chips of a .crt go in the memory while it is loaded, and which
// bank the CPU sees. A bank is 16 KB: its half at 8000 (ROML), then the one at A000 or
// E000 (ROMH).
`default_nettype none

module cart (
    input  wire         clk,
    input  wire         rst,
    input  wire         clear,          // a new file
    input  wire         on,             // it is a .crt

    input  wire         load,           // its byte n
    input  wire  [22:0] n,
    input  wire   [7:0] d_in,
    output logic        put,            // which goes, a clock later, to at
    output logic [21:0] at,

    input  wire         io1, io2,       // DE00 and DF00
    input  wire         wr, rd,         // a clock for each
    input  wire   [7:0] a,
    input  wire   [7:0] d,
    output logic  [7:0] bank,
    output logic        game, exrom,    // low: active
    output wire         same,           // ROMH is ROML's chip again
    output wire         ram             // DF00 is 256 bytes of RAM
);
    localparam logic [7:0] PLAIN = 0, SIMONS = 4, OCEAN = 5, FUNPLAY = 7, SYSTEM3 = 15, DINAMIC = 17, MAGIC = 19, EASY = 32;

    // ---------------------------------------------------------------------
    // The file: a header, then packets of 16 bytes and a chip's

    logic  [7:0] typ, h_bank;
    logic        h_ex, h_game, hi, skip;
    logic  [5:0] head;                  // the header's length is 40
    logic [15:0] left;
    logic  [3:0] p;
    logic        data;
    logic [13:0] o;
    always_ff @(posedge clk) begin
        put <= 0;
        if (clear) begin
            data <= 0;
            p <= 0;
            typ <= 0;
        end else if (load && on) begin
            case (n)
            23'h17: typ <= d_in;
            23'h18: h_ex <= d_in[0];
            23'h19: h_game <= d_in[0];
            default: ;
            endcase
            if (n >= 23'h40) begin
                if (!data) begin
                    p <= p + 1'b1;
                    case (p)
                    4'h0: skip <= d_in != "C";          // (what follows the last one)
                    4'hb: h_bank <= d_in;
                    4'hc: hi <= d_in[5];
                    4'he: left[15:8] <= d_in;
                    4'hf: begin
                        left[7:0] <= d_in;
                        o <= 0;
                        data <= !skip && {left[15:8], d_in} != 0;
                    end
                    default: ;
                    endcase
                end else begin
                    put <= 1;
                    // Ocean's: the same chip at both places
                    at <= {h_bank, o[13] ^ (hi && typ != OCEAN), o[12:0]};
                    o <= o + 1'b1;
                    left <= left - 1'b1;
                    if (left == 16'd1)
                        data <= 0;
                end
            end
        end
    end

    // ---------------------------------------------------------------------
    // The registers

    logic        off;
    logic  [2:0] easy;
    logic        s16;
    assign ram = on && typ == EASY;
    assign same = typ == OCEAN;
    always_ff @(posedge clk) begin
        if (wr && io1)
            case (typ)
            OCEAN: bank <= {2'b00, d[5:0]};
            FUNPLAY: begin
                bank <= {4'd0, d[0], d[5:3]};
                off <= d == 8'h86;
            end
            MAGIC: begin
                bank <= {1'b0, d[6:0]};
                off <= d[7];
            end
            EASY:
                if (a[1])
                    easy <= d[2:0];
                else
                    bank <= {2'b00, d[5:0]};
            SIMONS: s16 <= 1;
            default: ;
            endcase
        if (rd && io1 && typ == SIMONS)
            s16 <= 0;
        if ((rd || wr) && io1 && (typ == SYSTEM3 || typ == DINAMIC))
            bank <= {2'b00, a[5:0]};
        if (rst) begin
            bank <= 0;
            off <= 0;
            easy <= 0;
            s16 <= 0;
        end
    end
    always_comb begin
        exrom = h_ex;
        game = h_game;
        case (typ)
        EASY: begin
            exrom = !easy[1];
            game = easy[2] && !easy[0];
        end
        SIMONS: begin
            exrom = 0;
            game = !s16;
        end
        FUNPLAY, SYSTEM3, DINAMIC, MAGIC: begin
            exrom = off;
            game = 1;
        end
        default: ;
        endcase
        if (!on) begin
            exrom = 1;
            game = 1;
        end
    end
endmodule

`default_nettype wire
