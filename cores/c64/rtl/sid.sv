// The sound chip, a 6581: its registers. The voices and the filter are the reDIP SID's
// and MiSTer's (port/).
`default_nettype none

module sid (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,             // a clock for each of the chip's
    input  wire         wr,
    input  wire         rd,
    input  wire   [4:0] a,
    input  wire   [7:0] d,
    output logic  [7:0] q,
    output logic signed [17:0] out
);
    logic  [7:0] f_lo [0:2], f_hi [0:2], pw_lo [0:2], ctl [0:2], ad [0:2], sr [0:2];
    logic  [3:0] pw_hi [0:2];
    logic  [2:0] fc_lo;
    logic  [7:0] fc_hi, res, vol;
    wire   [7:0] osc [0:2], env [0:2];
    always_ff @(posedge clk) begin
        for (int i = 0; i < 3; i++) begin
            if (wr && a == 5'(i * 7))     f_lo[i] <= d;
            if (wr && a == 5'(i * 7 + 1)) f_hi[i] <= d;
            if (wr && a == 5'(i * 7 + 2)) pw_lo[i] <= d;
            if (wr && a == 5'(i * 7 + 3)) pw_hi[i] <= d[3:0];
            if (wr && a == 5'(i * 7 + 4)) ctl[i] <= d;
            if (wr && a == 5'(i * 7 + 5)) ad[i] <= d;
            if (wr && a == 5'(i * 7 + 6)) sr[i] <= d;
            if (rst) begin
                f_lo[i] <= 0;
                f_hi[i] <= 0;
                pw_lo[i] <= 0;
                pw_hi[i] <= 0;
                ctl[i] <= 0;
                ad[i] <= 0;
                sr[i] <= 0;
            end
        end
        if (wr) begin
            q <= d;                     // (what is on its bus stays there)
            case (a)
            5'h15: fc_lo <= d[2:0];
            5'h16: fc_hi <= d;
            5'h17: res <= d;
            5'h18: vol <= d;
            default: ;
            endcase
        end else if (rd)
            case (a)
            5'h19, 5'h1a: q <= 8'hff;   // no paddles
            5'h1b: q <= osc[2];
            5'h1c: q <= env[2];
            default: ;
            endcase
        if (rst) begin
            fc_lo <= 0;
            fc_hi <= 0;
            res <= 0;
            vol <= 0;
        end
    end

    // The tables serve one voice after the other
    wire         msb [0:2];
    wire  [11:0] acc [0:2];
    wire  [21:0] voice [0:2];
    logic  [7:0] st [0:2], pt [0:2], ps [0:2], pst [0:2];
    wire   [7:0] t_st, t_pt, t_ps, t_pst;
    for (genvar i = 0; i < 3; i++) begin : v
        sid_voice voice_i (
            .clock(clk), .ce_1m(ce), .reset(rst), .mode(1'b0), .freq({f_hi[i], f_lo[i]}), .pw({pw_hi[i], pw_lo[i]}),
            .control(ctl[i]), .att_dec(ad[i]), .sus_rel(sr[i]), .osc_msb_in(msb[(i + 2) % 3]), .osc_msb_out(msb[i]),
            ._st_out(st[i]), .p_t_out(pt[i]), .ps__out(ps[i]), .pst_out(pst[i]),
            .acc_t(acc[i]), .voice_out(voice[i]), .osc_out(osc[i]), .env_out(env[i])
        );
    end
    logic  [3:0] state;
    logic [11:0] acc_now;
    wire  [15:0] f0;
    wire  [17:0] audio;
    sid_tables tables (
        .clock(clk), .acc_t(acc_now), ._st_out(t_st), .p_t_out(t_pt), .ps__out(t_ps), .pst_out(t_pst),
        .Fc({fc_hi, fc_lo}), .F0(f0)
    );
    sid_filter filter (
        .clk(clk), .state(state[3] ? 3'd0 : state[2:0]), .mode(1'b0), .F0(f0), .Res_Filt(res), .Mode_Vol(vol),
        .voice1(voice[0]), .voice2(voice[1]), .voice3(voice[2]), .ext_in(22'd0), .audio(audio)
    );
    always_ff @(posedge clk) begin
        state <= ce ? 4'd0 : state == 4'd15 ? state : state + 1'b1;
        case (state)
        4'd1: acc_now <= acc[0];
        4'd3: acc_now <= acc[1];
        4'd5: acc_now <= acc[2];
        default: ;
        endcase
        for (int i = 0; i < 3; i++)
            if (state == 4'(2 * i + 3)) begin
                st[i] <= t_st;
                pt[i] <= t_pt;
                ps[i] <= t_ps;
                pst[i] <= t_pst;
            end
        if (state == 4'd8)
            out <= audio;
    end
endmodule

`default_nettype wire
