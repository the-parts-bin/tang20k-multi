// Before the ST starts: its ROM, 256 KB, from the board's SPI flash into the SDRAM, and
// zeros where TOS looks whether it has been running already. A TOS begins with a branch,
// 60xx; without one in the flash the loader looks again every half second.
//
// SPI mode 0 at clk / 4, the READ command (03h): MOSI changes as SCK falls, MISO is taken as
// it rises.
`default_nettype none

module st_rom #(
    parameter logic [23:0] FLASH_BASE,           // (flash_map.toml)
    parameter int CLK_HZ = 32_084_988,
    parameter int WORDS = 131072
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         start,          // the SDRAM is ready (a level)
    output logic        done,
    output logic        error,          // no ROM in the flash (so far)
    output logic        st_rom_in,      // it is an ST's: 192 KB, at FC0000

    output logic        flash_clk,
    output logic        flash_cs_n,
    output logic        flash_mosi,
    input  wire         flash_miso,

    output logic        req,            // until ack
    output logic [22:1] a,
    output logic [15:0] d,
    input  wire         ack
);
    localparam int CLEAR = 1024;        // words, from 0 on
    localparam int RETRY = CLK_HZ / 2;

    enum logic [2:0] {WAIT, CMD, WORD, STORE, ZERO, DONE, AGAIN} st;
    logic  [1:0] ph;                    // SCK: low 0-1, high 2-3
    logic  [5:0] bits;                  // left in the command or word
    logic [31:0] sh;
    logic [15:0] rx;
    logic [17:0] n;
    logic [24:0] t;

    always_ff @(posedge clk) begin
        case (st)
        WAIT:
            if (start) begin
                flash_cs_n <= 0;
                sh <= {8'h03, FLASH_BASE};
                bits <= 6'd32;
                ph <= 0;
                n <= 0;
                st <= CMD;
            end
        CMD, WORD: begin
            ph <= ph + 1'b1;
            case (ph)
            2'd0: flash_mosi <= sh[31];
            2'd1: begin
                flash_clk <= 1;
                rx <= {rx[14:0], flash_miso};
            end
            2'd3: begin
                flash_clk <= 0;
                sh <= {sh[30:0], 1'b0};
                bits <= bits - 1'b1;
                if (bits == 6'd1) begin
                    bits <= 6'd16;
                    st <= st == CMD ? WORD : STORE;
                end
            end
            default: ;
            endcase
        end
        STORE:
            if (n == 0 && rx[15:8] != 8'h60) begin
                flash_cs_n <= 1;
                error <= 1;
                t <= 25'(RETRY);
                st <= AGAIN;
            end else if (!req) begin
                req <= 1;
                a <= {5'b10000, n[16:0]};
                d <= rx;
                if (n == 18'd2)         // where it starts
                    st_rom_in <= rx == 16'h00fc;
            end else if (ack) begin
                req <= 0;
                n <= n + 1'b1;
                st <= WORD;
                if (n == 18'(WORDS - 1)) begin
                    flash_cs_n <= 1;
                    n <= 0;
                    st <= ZERO;
                end
            end
        ZERO:
            if (!req) begin
                req <= 1;
                a <= {5'd0, n[16:0]};
                d <= 0;
            end else if (ack) begin
                req <= 0;
                n <= n + 1'b1;
                if (n == 18'(CLEAR - 1))
                    st <= DONE;
            end
        DONE: begin
            done <= 1;
            error <= 0;
        end
        AGAIN:
            if (t != 0)
                t <= t - 1'b1;
            else
                st <= WAIT;
        default: st <= WAIT;
        endcase

        if (rst) begin
            st <= WAIT;
            done <= 0;
            error <= 0;
            st_rom_in <= 0;
            req <= 0;
            flash_cs_n <= 1;
            flash_clk <= 0;
            flash_mosi <= 0;
        end
    end
endmodule

`default_nettype wire
