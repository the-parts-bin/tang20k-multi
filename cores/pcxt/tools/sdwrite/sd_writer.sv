// The SD card writer's logic: blocks of the card read and written from the
// computer at the board's USB serial port, for putting a disk image on a
// card, or getting one off it, without a card reader (tools/sdwrite/
// sdwrite.py is the computer's side). The PC's own SD card and serial link modules do the work.
//
// Commands (the computer's bytes; numbers little-endian), each answered:
//   'I'                     -> 'I', card_ok, the card's sectors (4 bytes)
//                              (after the card's first initialisation)
//   'B' r                   -> 'B', then the rate is r (serial_link's rates:
//                              0 115200 ... 3 921600 ... 6 3000000 baud)
//   'R' lba(4) n            -> 'K' and the CRC-32 (zlib's) of the n sectors
//                              (1-8) from lba, or 'E' 2 (the card failed)
//   'D' lba(4) n            -> 'K', the n sectors (1-8) from lba and their
//                              CRC-32, or 'E' 2
//   'W' lba(4) n data crc(4)-> 'K' once the n sectors (1-8) of data are on
//                              the card; 'E' 1 if crc isn't the data's
//                              CRC-32 (nothing written), 'E' 2 if the card
//                              failed
//   a bad n                 -> 'E' 3
// Each F5h in the computer's bytes is sent twice (serial_link's escapes).
// Other bytes are ignored. A command whose bytes stop coming for half a
// second is dropped; with no command for three seconds the rate goes back
// to 115200, so the computer can always start again from there.
`default_nettype none

module sd_writer #(
    parameter int CLK_HZ = 27_000_000
) (
    input  wire         clk,
    input  wire         rst,

    input  wire         rx,
    output wire         tx,
    output wire   [2:0] rate,

    output wire         sd_clk,
    output wire         sd_cs_n,
    output wire         sd_mosi,
    input  wire         sd_miso,

    output wire         card_ok,
    output logic        busy,           // a command is being carried out
    output logic        failed          // a write failed (until reset)
);
    // ---------------------------------------------------------------------
    // The serial link, driven through its PC-side ports

    logic  [2:0] sa;
    logic        srd, swr;
    logic  [7:0] swd;
    wire   [7:0] sq;

    serial_link #(.CLK_HZ(CLK_HZ)) link (
        .clk(clk), .rst(rst),
        .a(sa), .rd(srd), .wr(swr), .wdata(swd), .rdata(sq),
        .e9_valid(1'b0), .e9_data(8'h00),
        .rx(rx), .tx(tx), .rate(rate)
    );

    // ---------------------------------------------------------------------
    // The card

    logic        m_req, m_write;
    logic  [3:0] m_count;
    logic [31:0] m_lba;
    wire         m_done, m_err, m_idle;
    logic [11:0] m_addr;
    logic        m_we;
    logic  [7:0] m_wdata;
    wire   [7:0] m_rdata;
    wire  [27:0] sectors;
    wire         init_done;

    sd_card #(.CLK_HZ(CLK_HZ), .LAUNCH(0)) card (
        .clk(clk), .rst(rst),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .sectors(sectors), .init_done(init_done), .card_ok(card_ok),
        .save_base(32'd0), .m_req(m_req), .m_write(m_write), .m_count(m_count), .m_lba(m_lba),
        .m_done(m_done), .m_err(m_err), .m_idle(m_idle),
        .m_addr(m_addr), .m_we(m_we), .m_wdata(m_wdata), .m_rdata(m_rdata),
        .dbg_st()
    );

    // ---------------------------------------------------------------------
    // CRC-32, reflected, polynomial EDB88320h (zlib's crc32 with the start
    // value FFFFFFFFh and the result inverted)

    function automatic logic [31:0] crc_byte(input logic [31:0] c, input logic [7:0] d);
        logic [31:0] x;
        x = c ^ {24'd0, d};
        for (int i = 0; i < 8; i++)
            x = x[0] ? (x >> 1) ^ 32'hEDB88320 : x >> 1;
        return x;
    endfunction

    // ---------------------------------------------------------------------
    // The commands

    typedef enum logic [4:0] {
        IDLE, CMD,
        G0, G1, G2, G3,                 // a byte from the link into b
        P0, P1, P2, P3,                 // pb to the link
        I_WAIT, I_SEND,
        B_GOT, B_WAIT, B_SET,
        HDR, HDR_GOT,
        W_DATA, W_CRC, W_CHECK,
        REQ, REQ_WAIT, REQ_GAP,
        R_SUM0, R_SUM1, R_SEND,
        D_ADDR, D_WAIT, D_BYTE,
        ERR_SEND, DONE_SEND
    } st_t;
    st_t         st, ret;

    localparam int CMD_TMO  = CLK_HZ / 2;
    localparam int IDLE_TMO = CLK_HZ * 3;

    logic  [7:0] b, pb, cmd;
    logic  [7:0] rv;                    // the rate to set
    logic [39:0] hdr;
    logic  [3:0] n;                     // sectors
    logic [12:0] k;                     // bytes, or the reply's bytes
    logic [31:0] crc, crc_in;
    logic [27:0] tmo;
    logic  [2:0] dly;
    logic        cerr;
    logic [47:0] reply;                 // bytes to send, the first lowest

    always_ff @(posedge clk) begin
        swr <= 0;
        m_we <= 0;
        case (st)
        IDLE: begin
            busy <= 0;
            ret <= CMD;
            st <= G0;
        end
        CMD: begin
            busy <= 1;
            cmd <= b;
            k <= 0;
            case (b)
            "I": st <= I_WAIT;
            "B": begin ret <= B_GOT; st <= G0; end
            "R", "D", "W": begin ret <= HDR; st <= G0; end
            default: st <= IDLE;
            endcase
        end

        // ---- A byte from the link: the status (port 1) until one has
        // come, then the byte (port 0, taken as the read ends)
        G0: begin
            sa <= 3'd1;
            srd <= 0;
            st <= G1;
        end
        G1:
            if (sq[0]) begin
                sa <= 3'd0;
                srd <= 1;
                tmo <= 0;
                st <= G2;
            end else begin
                tmo <= tmo + 1'b1;
                if (ret == CMD) begin
                    if (rate != 3'd0 && tmo >= 28'(IDLE_TMO)) begin
                        rv <= 0;
                        tmo <= 0;
                        dly <= 0;
                        st <= B_WAIT;
                    end
                end else if (tmo >= 28'(CMD_TMO)) begin
                    tmo <= 0;
                    st <= IDLE;
                end
            end
        G2: begin
            b <= sq;
            srd <= 0;
            st <= G3;
        end
        G3: st <= ret;                  // (the queue moves on meanwhile)

        // ---- A byte to the link once there is room
        P0: begin
            sa <= 3'd1;
            st <= P1;
        end
        P1:
            if (sq[1]) begin
                sa <= 3'd0;
                swd <= pb;
                st <= P2;
            end
        P2: begin
            swr <= 1;
            st <= P3;
        end
        P3: begin
            sa <= 3'd1;
            st <= ret;
        end

        // ---- 'I'
        I_WAIT:
            if (init_done) begin
                reply <= {4'd0, sectors, 7'd0, card_ok, 8'h49};
                k <= 6;
                st <= I_SEND;
            end
        I_SEND, R_SEND, ERR_SEND, DONE_SEND:
            // send k bytes of reply
            if (k == 0)
                st <= IDLE;
            else begin
                pb <= reply[7:0];
                reply <= reply >> 8;
                k <= k - 1'b1;
                ret <= st;
                st <= P0;
            end

        // ---- 'B': the answer at the old rate, then the new one
        B_GOT: begin
            rv <= b > 8'd6 ? 8'd6 : b;
            pb <= "B";
            dly <= 0;
            ret <= B_WAIT;
            st <= P0;
        end
        B_WAIT: begin
            // (the link's idle flag a few clocks after the byte went in)
            sa <= 3'd1;
            if (dly != 3'd7)
                dly <= dly + 1'b1;
            else if (sq[3])
                st <= B_SET;
        end
        B_SET: begin
            sa <= 3'd4;
            swd <= rv;
            if (sa == 3'd4) begin
                swr <= 1;
                st <= IDLE;
            end
        end

        // ---- 'R' and 'W': the LBA and the count
        HDR: begin
            hdr <= {b, hdr[39:8]};
            if (k == 4) begin
                k <= 0;
                st <= HDR_GOT;
            end else begin
                k <= k + 1'b1;
                st <= G0;
            end
        end
        HDR_GOT: begin
            m_lba <= hdr[31:0];
            n <= hdr[35:32];
            crc <= 32'hFFFFFFFF;
            if (hdr[39:32] == 0 || hdr[39:32] > 8) begin
                st <= ERR_SEND;
                reply <= {32'd0, 8'd3, 8'h45};
                k <= 2;
            end else if (cmd == "W") begin
                k <= 0;
                ret <= W_DATA;
                st <= G0;
            end else
                st <= REQ;
        end

        // ---- 'W': the data into the card's buffer, then its CRC
        W_DATA: begin
            m_addr <= k[11:0];
            m_wdata <= b;
            m_we <= 1;
            crc <= crc_byte(crc, b);
            if (k + 1'b1 == {n, 9'd0}) begin
                k <= 0;
                ret <= W_CRC;
            end else begin
                k <= k + 1'b1;
                ret <= W_DATA;
            end
            st <= G0;
        end
        W_CRC: begin
            crc_in <= {b, crc_in[31:8]};
            if (k == 3)
                st <= W_CHECK;
            else begin
                k <= k + 1'b1;
                st <= G0;
            end
        end
        W_CHECK:
            if (~crc != crc_in) begin
                reply <= {32'd0, 8'd1, 8'h45};
                k <= 2;
                st <= ERR_SEND;
            end else
                st <= REQ;

        // ---- The card's request
        REQ: begin
            m_write <= cmd == "W";
            m_count <= n;
            m_req <= 1;
            st <= REQ_WAIT;
        end
        REQ_WAIT:
            if (m_done) begin
                m_req <= 0;
                cerr <= m_err;
                dly <= 0;
                st <= REQ_GAP;
            end
        REQ_GAP:
            // (sd_card waits for m_req to drop before it is idle again)
            if (dly != 3'd3)
                dly <= dly + 1'b1;
            else if (cerr) begin
                if (cmd == "W")
                    failed <= 1;
                reply <= {32'd0, 8'd2, 8'h45};
                k <= 2;
                st <= ERR_SEND;
            end else if (cmd == "W") begin
                reply <= {40'd0, 8'h4B};
                k <= 1;
                st <= DONE_SEND;
            end else begin
                crc <= 32'hFFFFFFFF;
                k <= 0;
                m_addr <= 0;
                if (cmd == "D") begin
                    pb <= "K";
                    ret <= D_ADDR;
                    st <= P0;
                end else
                    st <= R_SUM0;
            end

        // ---- 'R': the CRC of what was read (the buffer a clock behind
        // its address)
        R_SUM0: begin
            m_addr <= 12'd1;
            st <= R_SUM1;
        end
        R_SUM1: begin
            crc <= crc_byte(crc, m_rdata);
            m_addr <= m_addr + 1'b1;
            if (k + 1'b1 == {n, 9'd0}) begin
                st <= R_SEND;
                k <= 5;
                reply <= {8'd0, ~crc_byte(crc, m_rdata), 8'h4B};
            end else
                k <= k + 1'b1;
        end

        // ---- 'D': the buffer's bytes, then their CRC
        D_ADDR: begin
            m_addr <= k[11:0];
            st <= D_WAIT;
        end
        D_WAIT: st <= D_BYTE;
        D_BYTE: begin
            pb <= m_rdata;
            crc <= crc_byte(crc, m_rdata);
            if (k + 1'b1 == {n, 9'd0}) begin
                reply <= {16'd0, ~crc_byte(crc, m_rdata)};
                k <= 4;
                ret <= R_SEND;
            end else begin
                k <= k + 1'b1;
                ret <= D_ADDR;
            end
            st <= P0;
        end

        default: st <= IDLE;
        endcase

        if (rst) begin
            st <= IDLE;
            sa <= 3'd1;
            srd <= 0;
            swr <= 0;
            m_req <= 0;
            m_we <= 0;
            tmo <= 0;
            busy <= 0;
            failed <= 0;
        end
    end
endmodule

`default_nettype wire
