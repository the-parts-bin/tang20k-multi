// Before the Amiga starts: its Kickstart, 1 MB from the board's SPI flash into the SDRAM (at
// 780000, the second half at 700000: what is at F80000 and at E00000). One begins with 1111
// (256 KB: 1.x) or 1114 (512 KB); without such a one in the flash the loader looks again every
// half second.
//
// SPI mode 0 at clk / 2, the READ command (03h): MOSI changes as SCK falls, MISO is taken as
// it rises.
`default_nettype none

module ami_rom #(
    parameter logic [23:0] FLASH_BASE,           // (flash_map.toml)
    parameter int CLK_HZ = 28_375_000,
    parameter int WORDS = 524288
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         start,          // the SDRAM is ready (a level)
    output logic        done,
    output logic        old,            // 256 KB

    output logic        flash_clk,
    output logic        flash_cs_n,
    output wire         flash_mosi,
    input  wire         flash_miso,

    output logic        req,            // until ack
    output wire  [22:1] a,
    output logic [15:0] d,
    input  wire         ack
);
    localparam int RETRY = CLK_HZ / 2;

    enum logic [2:0] {WAIT, CMD, WORD, STORE, DONE, AGAIN} st;
    logic  [5:0] bits;                  // left in the command or word
    logic [31:0] sh;
    logic [18:0] n;
    logic [23:0] t;
    assign flash_mosi = sh[31];
    assign a = {3'b111, !n[18], n[17:0]};

    always_ff @(posedge clk) begin
        case (st)
        WAIT: begin
            sh <= {8'h03, FLASH_BASE};
            bits <= 6'd32;
            n <= 0;
            if (start) begin
                flash_cs_n <= 0;
                st <= CMD;
            end
        end
        CMD, WORD: begin
            flash_clk <= !flash_clk;
            if (!flash_clk)
                d <= {d[14:0], flash_miso};
            else begin
                sh <= {sh[30:0], 1'b0};
                bits <= bits - 1'b1;
                if (bits == 6'd1) begin
                    bits <= 6'd16;
                    st <= st == CMD ? WORD : STORE;
                end
            end
        end
        STORE:
            if (n == 0 && d != 16'h1111 && d != 16'h1114) begin
                flash_cs_n <= 1;
                t <= 24'(RETRY);
                st <= AGAIN;
            end else begin
                if (n == 0)
                    old <= !d[2];
                req <= !ack;
                if (ack) begin
                    n <= n + 1'b1;
                    st <= n == 19'(WORDS - 1) ? DONE : WORD;
                end
            end
        DONE: begin
            flash_cs_n <= 1;
            done <= 1;
        end
        AGAIN: begin
            t <= t - 1'b1;
            if (t == 0)
                st <= WAIT;
        end
        default: st <= WAIT;
        endcase

        if (rst) begin
            st <= WAIT;
            done <= 0;
            req <= 0;
            flash_cs_n <= 1;
            flash_clk <= 0;
        end
    end
endmodule

`default_nettype wire
