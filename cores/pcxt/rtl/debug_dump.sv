// A look inside the running machine from the computer: on go (button S2),
// the CPU's registers, the instructions it has carried out, and its last
// 32 bus cycles go out of the board's USB serial port as text (through
// port E9h's path, at the link's rate: 115200 baud unless XFER changed it),
// a byte every 100 us so the link's send queue never overflows:
//
//   AX=0000 BX=0000 CX=0000 DX=0000 CS=0000 SS=0000 DS=0000
//   ES=0000 SP=0000 BP=0000 SI=0000 DI=0000 IP=0000 FL=0000
//   N=00000000 I=0
//   5 003A4 12      256 bus cycles below WATCH, oldest first (type, address,
//   ...              data; types 0 INTA, 1 I/O read, 2 I/O write, 4 memory
//                    read by a cache fill, 5 from the cache, 6 memory write)
//   F000:E05B       512 control transfers, oldest first: where an
//   ...              instruction ended that wasn't up to 6 bytes on from
//                    the previous one's end
//
// T after I= says the trace froze at the trigger (the first instruction
// to end below TRIG_BELOW after one ended with CS = ARM_CS): then the registers,
// cycles and transfers are those of that moment, however late S2 comes.
// The registers are those of the last instruction done; N counts them
// (from reset); I is the CPU's interrupt request line.
`default_nettype none

module debug_dump #(
    parameter int CLK_HZ = 25_200_000,
    // The trace freezes at the first instruction to end below linear
    // TRIG_BELOW (by default in the interrupt vectors, where nothing runs)
    // after one has ended with CS = ARM_CS (the boot sector's)
    parameter logic [15:0] ARM_CS = 16'h0000,
    parameter logic [19:0] TRIG_BELOW = 20'h00400,
    parameter logic [19:0] WATCH = 20'h00400
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          go,            // a pulse

    input  wire  [223:0] state,         // cpu186's dbg_state
    input  wire          inst_done,
    input  wire          intr,
    input  wire          cyc,           // a bus cycle, with:
    input  wire    [2:0] cyc_type,
    input  wire   [19:0] cyc_addr,
    input  wire    [7:0] cyc_data,

    output logic         valid,
    output logic   [7:0] data
);
    // The bus cycles below WATCH (the interrupt vectors, by default), in a
    // ring (a block RAM), frozen while dumping and at the trigger
    logic [30:0] ring [0:255];
    logic  [7:0] wp, rp;
    logic [30:0] rq;
    logic        busy;
    always_ff @(posedge clk) begin
        if (cyc && !busy && !frozen && cyc_addr < WATCH) begin
            ring[wp] <= {cyc_type, cyc_addr, cyc_data};
            wp <= wp + 1'b1;
        end
        rq <= ring[rp];
        if (rst)
            wp <= 0;
    end

    // The control transfers: CS:IP where an instruction ended that isn't a
    // few bytes on from the last one's end, in a ring of 512, frozen at the
    // trigger (and while dumping)
    logic [31:0] bring [0:511];
    logic  [8:0] bwp, brp;
    logic [31:0] bq;
    logic [19:0] lin_d;
    logic        frozen, armed;
    wire  [15:0] s_cs = state[159:144], s_ip = state[31:16], s_cx = state[191:176];
    wire  [19:0] lin = {s_cs, 4'd0} + {4'd0, s_ip};
    wire  [19:0] step_d = lin - lin_d;
    wire         trig = inst_done && !frozen && armed && lin < TRIG_BELOW;
    always_ff @(posedge clk) begin
        if (inst_done && !frozen && !busy) begin
            lin_d <= lin;
            if (step_d > 20'd6) begin   // (not a string instruction's next iteration)
                bring[bwp] <= {s_cs, s_ip};
                bwp <= bwp + 1'b1;
            end
        end
        bq <= bring[brp];
        if (inst_done && s_cs == ARM_CS)
            armed <= 1;
        if (rst) begin
            bwp <= 0;
            armed <= 0;
        end
    end

    logic [31:0] n_inst;
    always_ff @(posedge clk)
        if (rst)
            n_inst <= 0;
        else if (inst_done)
            n_inst <= n_inst + 1'b1;

    // The text
    localparam int PACE = CLK_HZ / 10_000;
    function automatic logic [7:0] hex(input logic [3:0] v);
        return v < 10 ? 8'h30 + 8'(v) : 8'h37 + 8'(v);
    endfunction
    function automatic logic [15:0] name(input logic [3:0] i);
        case (i)
        0: return "AX"; 1: return "BX"; 2: return "CX"; 3: return "DX";
        4: return "CS"; 5: return "SS"; 6: return "DS"; 7: return "ES";
        8: return "SP"; 9: return "BP"; 10: return "SI"; 11: return "DI";
        12: return "IP"; default: return "FL";
        endcase
    endfunction

    logic [223:0] st;
    logic  [31:0] n_cap;
    logic         i_cap;
    logic  [15:0] pace;
    logic   [1:0] phase;                // 0 registers, 1 the count, 2 cycles, 3 transfers
    logic   [3:0] item;                 // register, or cycle field
    logic   [4:0] ch;                   // character within the item
    logic   [9:0] cyc_n;
    logic   [7:0] c;
    logic         emit, next;

    // The character for (phase, item, ch); next item when the last is done
    always_comb begin
        logic [15:0] v, nm;
        c = 8'h20;
        next = 0;
        v = st[223 - 16 * item -: 16];
        nm = name(item);
        case (phase)
        2'd0:
            case (ch)
            0: c = nm[15:8];
            1: c = nm[7:0];
            2: c = "=";
            3: c = hex(v[15:12]);
            4: c = hex(v[11:8]);
            5: c = hex(v[7:4]);
            6: c = hex(v[3:0]);
            default: begin
                c = (item == 6 || item == 13) ? 8'h0a : 8'h20;
                next = 1;
            end
            endcase
        2'd1:
            case (ch)
            0: c = "N";
            1: c = "=";
            2, 3, 4, 5, 6, 7, 8, 9: c = hex(n_cap[31 - 4 * (ch - 2) -: 4]);
            10: c = " ";
            11: c = "I";
            12: c = "=";
            13: c = i_cap ? "1" : "0";
            14: c = " ";
            15: c = frozen ? "T" : "-";
            default: begin c = 8'h0a; next = 1; end
            endcase
        2'd3:
            case (ch)
            0, 1, 2, 3: c = hex(bq[31 - 4 * ch -: 4]);
            4: c = ":";
            5, 6, 7, 8: c = hex(bq[15 - 4 * (ch - 5) -: 4]);
            default: begin c = 8'h0a; next = 1; end
            endcase
        default:
            case (ch)
            0: c = hex({1'b0, rq[30:28]});
            1: c = " ";
            2, 3, 4, 5, 6: c = hex(rq[27 - 4 * (ch - 2) -: 4]);
            7: c = " ";
            8: c = hex(rq[7:4]);
            9: c = hex(rq[3:0]);
            default: begin c = 8'h0a; next = 1; end
            endcase
        endcase
    end

    always_ff @(posedge clk) begin
        valid <= 0;
        if (trig) begin
            frozen <= 1;
            st <= state;
            n_cap <= n_inst;
            i_cap <= intr;
        end
        if (!busy) begin
            if (go) begin
                busy <= 1;
                if (!frozen) begin
                    st <= state;
                    n_cap <= n_inst;
                    i_cap <= intr;
                end
                phase <= 0;
                item <= 0;
                ch <= 0;
                rp <= wp;               // the oldest
                brp <= bwp;
                cyc_n <= 0;
                pace <= 0;
                // (a blank line first)
                data <= 8'h0a;
                valid <= 1;
            end
        end else if (pace != 16'(PACE - 1))
            pace <= pace + 1'b1;
        else begin
            pace <= 0;
            data <= c;
            valid <= 1;
            ch <= ch + 1'b1;
            if (next) begin
                ch <= 0;
                case (phase)
                2'd0:
                    if (item == 13)
                        phase <= 2'd1;
                    else
                        item <= item + 1'b1;
                2'd1:
                    phase <= 2'd2;
                2'd2: begin
                    rp <= rp + 1'b1;
                    cyc_n <= cyc_n + 1'b1;
                    if (cyc_n == 10'd255) begin
                        cyc_n <= 0;
                        phase <= 2'd3;
                    end
                end
                default: begin
                    brp <= brp + 1'b1;
                    cyc_n <= cyc_n + 1'b1;
                    if (cyc_n == 10'd511)
                        busy <= 0;
                end
                endcase
            end
        end
        if (rst) begin
            busy <= 0;
            frozen <= 0;
        end
    end
endmodule

`default_nettype wire
