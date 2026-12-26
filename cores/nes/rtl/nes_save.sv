// A cartridge's battery-backed RAM, 8 KB at $6000-$7FFF, in a file on the SD
// card. The BL616 makes the file and says where it is (launch_save_rom);
// without one, or without a battery in the cartridge, this does nothing.
//
// Before the game starts, the file goes into the cartridge's RAM (ld_*) and
// into two copies in the SDRAM's bank 2, where NESTang's softcore had its
// memory, so that nothing here gets in the machine's way:
//   0000-1FFF  what the game has: every write of the CPU's is repeated here
//   2000-3FFF  what the card has
// Once the game has not written for a second, or ten seconds after its first
// write if it never stops, and when button S2 goes down (flush), the
// two are compared, and the sectors that differ go to the card. So a game that
// writes the same again, or works in this RAM, costs the card little.
`default_nettype none

module nes_save #(
    parameter int QUIET = 21_600_000,   // clocks
    parameter int LATEST = 216_000_000
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         start,          // the game is loaded
    input  wire         battery,        // and has one
    output logic        ready,          // it may run
    output logic        fault,          // the file can't be read
    output logic        writing,
    input  wire         flush,

    // The card: rtl/storage/sd_card.sv's requests, for one sector each
    output logic [31:0] save_base,
    output logic        m_req,
    output logic        m_write,
    output logic  [3:0] sec,
    input  wire         m_done,
    input  wire         m_err,
    input  wire         m_idle,
    output logic  [8:0] m_addr,
    output logic        m_we,
    output logic  [7:0] m_wdata,
    input  wire   [7:0] m_rdata,

    // Into the cartridge's RAM
    output logic        ld_wr,
    output logic [12:0] ld_addr,
    output logic  [7:0] ld_data,

    // What the CPU writes
    input  wire         cpu_wr,
    input  wire  [21:0] cpu_a,
    input  wire   [7:0] cpu_d,

    // sdram_nes's third port: a change of rv_req is a request, done within
    // two of the SDRAM's rounds, four clocks
    output logic [20:1] rv_addr,
    output logic [15:0] rv_din,
    output logic  [1:0] rv_ds,
    output logic        rv_we,
    output logic        rv_req = 0,
    input  wire  [15:0] rv_dout
);
    // Where the file is
    logic [4:0] l_n;
    wire  [1:0] l_q;
    launch_save_rom launch (.a(l_n[3:0]), .q(l_q));
    always_ff @(posedge clk)
        if (rst)
            l_n <= 0;
        else if (!l_n[4]) begin
            l_n <= l_n + 1'b1;
            save_base <= {l_q[1], save_base[31:17], l_q[0], save_base[15:1]};
        end

    enum logic [4:0] {
        OFF, NONE, FAILED,
        L_REQ, L_WAIT, L_BYTE, L_GAME, L_CARD, L_NEXT,
        RUN, C_GAME, C_CARD, C_CMP,
        F_READ, F_LOW, F_HIGH, W_REQ, W_WAIT, U_LOW, U_HIGH, NEXT
    } st;
    logic  [8:0] i;                     // the byte in the sector
    logic  [3:0] t;                     // clocks to wait
    logic  [3:0] rv_t;                  // until the port is done
    logic  [2:0] tries;
    logic  [7:0] low;
    logic [15:0] word;
    logic        on;                    // the CPU's writes count

    // The CPU's writes, one at a time: they are 12 clocks apart
    logic        cpu_wr_r, pend;
    logic [12:0] p_a;
    logic  [7:0] p_d;
    wire         hit = on && cpu_wr && !cpu_wr_r && cpu_a[21:13] == 9'b11_1100_000;

    logic        dirty, flush_r, asked;
    logic [27:0] quiet, age;

    wire         step = t == 0 && rv_t == 0 && !pend;

    task automatic rv(input logic card, input logic [12:0] a, input logic we,
                      input logic [15:0] d, input logic [1:0] ds);
        rv_addr <= {7'd0, card, a[12:1]};
        rv_we <= we;
        rv_din <= d;
        rv_ds <= ds;
        rv_req <= !rv_req;
        rv_t <= 4'd8;
    endtask

    always_ff @(posedge clk) begin
        m_we <= 0;
        ld_wr <= 0;
        if (t != 0)
            t <= t - 1'b1;
        if (rv_t != 0)
            rv_t <= rv_t - 1'b1;

        if (pend && rv_t == 0) begin
            rv(0, p_a, 1, {p_d, p_d}, {p_a[0], !p_a[0]});
            pend <= 0;
        end

        if (dirty && quiet != 28'(QUIET))
            quiet <= quiet + 1'b1;
        if (dirty && age != 28'(LATEST))
            age <= age + 1'b1;

        case (st)
        OFF:
            if (start) begin
                sec <= 0;
                tries <= 0;
                if (battery && save_base != 0)
                    st <= L_REQ;
                else begin
                    ready <= 1;
                    st <= NONE;
                end
            end

        // ---- The file into the RAM and both copies
        L_REQ:
            if (m_idle) begin
                m_req <= 1;
                m_write <= 0;
                st <= L_WAIT;
            end
        L_WAIT:
            if (m_done) begin
                m_req <= 0;
                i <= 0;
                m_addr <= 0;
                t <= 4'd15;
                tries <= tries + 1'b1;
                st <= !m_err ? L_BYTE : tries == 3'd7 ? FAILED : L_REQ;
            end
        L_BYTE:
            if (step) begin
                ld_wr <= 1;
                ld_addr <= {sec, i};
                ld_data <= m_rdata;
                low <= m_rdata;
                m_addr <= i + 1'b1;
                t <= 4'd15;
                if (i[0]) begin
                    word <= {m_rdata, low};
                    st <= L_GAME;
                end else
                    i <= i + 1'b1;
            end
        L_GAME:
            if (step) begin
                rv(0, {sec, i}, 1, word, 2'b11);
                st <= L_CARD;
            end
        L_CARD:
            if (step) begin
                rv(1, {sec, i}, 1, word, 2'b11);
                st <= L_NEXT;
            end
        L_NEXT:
            if (step) begin
                i <= i + 1'b1;
                st <= L_BYTE;
                if (i == 9'd511) begin
                    tries <= 0;
                    sec <= sec + 1'b1;
                    st <= L_REQ;
                    if (sec == 4'd15) begin
                        ready <= 1;
                        on <= 1;
                        st <= RUN;
                    end
                end
            end

        // ---- The game runs
        RUN: begin
            writing <= 0;
            sec <= 0;
            i <= 0;
            if (dirty && (asked || (!flush && (quiet == 28'(QUIET) || age == 28'(LATEST))))) begin
                dirty <= 0;
                quiet <= 0;
                age <= 0;
                st <= C_GAME;
            end
            asked <= 0;
        end
        C_GAME:
            if (step) begin
                rv(0, {sec, i}, 0, 16'd0, 2'b11);
                st <= C_CARD;
            end
        C_CARD:
            if (step) begin
                word <= rv_dout;
                rv(1, {sec, i}, 0, 16'd0, 2'b11);
                st <= C_CMP;
            end
        C_CMP:
            if (step) begin
                i <= i + 9'd2;
                st <= C_GAME;
                if (word != rv_dout) begin
                    i <= 0;
                    st <= F_READ;
                end else if (i[8:1] == 8'd255)
                    st <= NEXT;
            end
        // ---- A sector that differs: into the card's buffer,
        F_READ:
            if (step) begin
                rv(0, {sec, i}, 0, 16'd0, 2'b11);
                st <= F_LOW;
            end
        F_LOW:
            if (step) begin
                m_addr <= i;
                m_wdata <= rv_dout[7:0];
                m_we <= 1;
                word <= rv_dout;
                st <= F_HIGH;
            end
        F_HIGH: begin
            m_addr <= i + 1'b1;
            m_wdata <= word[15:8];
            m_we <= 1;
            i <= i + 9'd2;
            st <= i[8:1] == 8'd255 ? W_REQ : F_READ;
        end
        // to the card,
        W_REQ:
            if (m_idle) begin
                writing <= 1;
                m_req <= 1;
                m_write <= 1;
                st <= W_WAIT;
            end
        W_WAIT:
            if (m_done) begin
                m_req <= 0;
                i <= 0;
                m_addr <= 0;
                t <= 4'd2;
                st <= U_LOW;
                if (m_err) begin        // again in a second
                    dirty <= 1;
                    st <= RUN;
                end
            end
        // and, now that it has it, from the buffer into the copy
        U_LOW:
            if (step) begin
                low <= m_rdata;
                m_addr <= i + 1'b1;
                t <= 4'd2;
                st <= U_HIGH;
            end
        U_HIGH:
            if (step) begin
                rv(1, {sec, i}, 1, {m_rdata, low}, 2'b11);
                m_addr <= i + 9'd2;
                i <= i + 9'd2;
                t <= 4'd2;
                st <= i[8:1] == 8'd255 ? NEXT : U_LOW;
            end
        NEXT: begin
            i <= 0;
            sec <= sec + 1'b1;
            st <= sec == 4'd15 ? RUN : C_GAME;
        end
        FAILED: fault <= 1;
        default: ;
        endcase

        flush_r <= flush;
        if (flush && !flush_r)
            asked <= 1;

        cpu_wr_r <= cpu_wr;
        if (hit) begin
            pend <= 1;
            p_a <= cpu_a[12:0];
            p_d <= cpu_d;
            dirty <= 1;
            quiet <= 0;
        end

        if (rst) begin
            st <= OFF;
            ready <= 0;
            fault <= 0;
            writing <= 0;
            m_req <= 0;
            on <= 0;
            pend <= 0;
            dirty <= 0;
            quiet <= 0;
            age <= 0;
            asked <= 0;
            t <= 0;
            rv_t <= 0;
        end
    end
endmodule

`default_nettype wire
