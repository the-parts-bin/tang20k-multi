// A cartridge's battery-backed RAM in a file on the SD card, for consoles whose
// cartridge RAM is in the SDRAM (sdram_ctl.sv's port b, a byte at a time). The
// BL616 makes the file and says where it is (launch_save_rom); without one, the
// RAM only starts empty.
//
// Before the game starts, the file goes into the cartridge's RAM (m_card = 0) and
// into a copy of what the card has (m_card = 1). Once the game has not
// written there for a second, or ten seconds after its first write if it never stops,
// and when button S2 goes down (flush), the two are compared, and the sectors
// that differ go to the card. So a game that writes the same again, or works in this
// RAM, costs the card little.
`default_nettype none

module cart_save #(
    parameter int QUIET = 21_600_000,   // clocks
    parameter int LATEST = 216_000_000,
    parameter int SEC_BITS = 6          // 2^n sectors at most
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         start,          // the game is loaded
    input  wire         battery,        // and has one
    input  wire  [SEC_BITS-1:0] last,   // the RAM's last sector
    output logic        ready,          // it may run
    output logic        fault,          // the file can't be read
    output logic        writing,
    input  wire         touched,        // the game writes there
    input  wire         flush,

    // The card: rtl/storage/sd_card.sv's requests, for one sector each
    output logic [31:0] save_base,
    output logic        c_req,
    output logic        c_write,
    output logic [SEC_BITS-1:0] sec,
    input  wire         c_done,
    input  wire         c_err,
    input  wire         c_idle,
    output logic  [8:0] c_addr,
    output logic        c_we,
    output wire   [7:0] c_wdata,
    input  wire   [7:0] c_rdata,

    output logic        m_req,
    output logic        m_wr,
    output logic        m_card,
    output wire  [SEC_BITS+8:0] m_a,
    output logic  [7:0] m_d,
    input  wire   [7:0] m_q,
    input  wire         m_done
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
        OFF, NONE, FAILED, ZERO, ZERO_NEXT,
        L_REQ, L_WAIT, L_BYTE, L_CARD, L_NEXT,
        RUN, C_GAME, C_CARD, C_CMP,
        F_READ, F_PUT, F_NEXT, W_REQ, W_WAIT, U_BYTE, U_NEXT, NEXT
    } st;
    logic  [8:0] i;                     // the byte in the sector
    logic  [1:0] t;                     // the buffer's byte comes
    logic  [2:0] tries;
    logic  [7:0] mine;
    logic        dirty, on, touched_r, flush_r, asked;
    logic [27:0] quiet, age;
    assign m_a = {sec, i};
    assign c_addr = i;
    assign c_wdata = m_q;

    task automatic mem(input logic card, input logic we, input logic [7:0] d);
        m_req <= 1;
        m_card <= card;
        m_wr <= we;
        m_d <= d;
    endtask

    always_ff @(posedge clk) begin
        c_we <= 0;
        if (t != 0)
            t <= t - 1'b1;
        if (m_done)
            m_req <= 0;
        if (dirty && quiet != 28'(QUIET))
            quiet <= quiet + 1'b1;
        if (dirty && age != 28'(LATEST))
            age <= age + 1'b1;

        if (!m_req && t == 0)
        case (st)
        OFF:
            if (start && l_n[4]) begin
                sec <= 0;
                i <= 0;
                tries <= 0;
                st <= battery && save_base != 0 ? L_REQ : ZERO;
            end
        ZERO: begin
            mem(0, 1, 8'd0);
            st <= ZERO_NEXT;
        end
        ZERO_NEXT: begin
            {sec, i} <= {sec, i} + 1'b1;
            st <= ZERO;
            if (i == '1 && sec == last) begin
                ready <= 1;
                st <= NONE;
            end
        end

        // ---- The file into the RAM and the copy
        L_REQ:
            if (c_idle) begin
                c_req <= 1;
                c_write <= 0;
                st <= L_WAIT;
            end
        L_WAIT:
            if (c_done) begin
                c_req <= 0;
                i <= 0;
                t <= 2'd2;
                tries <= tries + 1'b1;
                st <= !c_err ? L_BYTE : tries == 3'd7 ? FAILED : L_REQ;
            end
        L_BYTE: begin
            mine <= c_rdata;
            mem(0, 1, c_rdata);
            st <= L_CARD;
        end
        L_CARD: begin
            mem(1, 1, mine);
            st <= L_NEXT;
        end
        L_NEXT: begin
            i <= i + 1'b1;
            t <= 2'd2;
            st <= L_BYTE;
            if (i == '1) begin
                tries <= 0;
                sec <= sec + 1'b1;
                st <= L_REQ;
                if (sec == last) begin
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
        C_GAME: begin
            mem(0, 0, 8'd0);
            st <= C_CARD;
        end
        C_CARD: begin
            mine <= m_q;
            mem(1, 0, 8'd0);
            st <= C_CMP;
        end
        C_CMP: begin
            i <= i + 1'b1;
            st <= i == '1 ? NEXT : C_GAME;
            if (mine != m_q) begin
                i <= 0;
                st <= F_READ;
            end
        end
        // ---- A sector that differs: into the card's buffer,
        F_READ: begin
            mem(0, 0, 8'd0);
            st <= F_PUT;
        end
        F_PUT: begin
            c_we <= 1;
            st <= F_NEXT;
        end
        F_NEXT: begin                   // (c_we is out, with c_addr and m_q as they were)
            i <= i + 1'b1;
            st <= i == '1 ? W_REQ : F_READ;
        end
        // to the card,
        W_REQ:
            if (c_idle) begin
                writing <= 1;
                c_req <= 1;
                c_write <= 1;
                st <= W_WAIT;
            end
        W_WAIT:
            if (c_done) begin
                c_req <= 0;
                i <= 0;
                t <= 2'd2;
                st <= U_BYTE;
                if (c_err) begin        // again in a second
                    dirty <= 1;
                    st <= RUN;
                end
            end
        // and, now that it has it, from the buffer into the copy
        U_BYTE: begin
            mem(1, 1, c_rdata);
            st <= U_NEXT;
        end
        U_NEXT: begin
            i <= i + 1'b1;
            t <= 2'd2;
            st <= i == '1 ? NEXT : U_BYTE;
        end
        NEXT: begin
            i <= 0;
            sec <= sec + 1'b1;
            st <= sec == last ? RUN : C_GAME;
        end
        FAILED: fault <= 1;
        default: ;
        endcase

        flush_r <= flush;
        if (flush && !flush_r)
            asked <= 1;
        touched_r <= touched;
        if (on && touched && !touched_r) begin
            dirty <= 1;
            quiet <= 0;
        end

        if (rst) begin
            st <= OFF;
            ready <= 0;
            fault <= 0;
            writing <= 0;
            c_req <= 0;
            m_req <= 0;
            on <= 0;
            dirty <= 0;
            quiet <= 0;
            age <= 0;
            asked <= 0;
            t <= 0;
        end
    end
endmodule

`default_nettype wire
