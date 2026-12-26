// The Spectrum's ULA: the picture's timing, the picture, the interrupt, and when the CPU has to
// wait for the memory that both use. 7 MHz dots, two for each of the CPU's clocks.
//
// Lines and frames: 448 dots and 312 lines (48K), or 456 and 311 (128K). hc 0 is where
// the ULA starts to get a line's first two characters; they show from hc 12 on.
`default_nettype none

module zx_video (
    input  wire         clk,            // 28 MHz
    input  wire         rst,
    input  wire         m128,
    output logic  [1:0] ph,             // clocks within a dot
    output logic  [8:0] hc,

    input  wire         page7,          // the other screen
    output logic [13:0] va,             // {page 7, address in the screen}
    input  wire   [7:0] vd,             // two clocks after va
    input  wire   [2:0] border,

    output wire         busy,           // the ULA is at the memory: the CPU waits if it wants it too
    output logic  [7:0] bus,            // what it got last, or ff
    output logic        int_n,

    output logic        frame,          // for frame_store
    output logic        line,
    output logic        ce,
    output logic        de,
    output logic  [3:0] dot             // {bright, green, red, blue}
);
    logic  [8:0] vc;
    logic  [4:0] flash;
    wire         last_h = hc == (m128 ? 9'd455 : 9'd447);
    wire         last_v = vc == (m128 ? 9'd310 : 9'd311);
    wire         paper = !hc[8] && vc < 9'd192;     // the ULA is getting something
    assign busy = paper && (hc[2] || hc[3]);

    // The picture's window in both: 32 dots and 24 lines of border around
    localparam int LEFT = 32, TOP = 24;
    wire   [8:0] w0 = (m128 ? 9'd456 : 9'd448) + 9'd12 - 9'(LEFT);      // the first dot, on the line before
    wire   [8:0] l0 = (m128 ? 9'd311 : 9'd312) - 9'(TOP);

    logic  [7:0] bits, attr, sh, at;
    logic  [2:0] edge_c;
    logic        shows;                 // paper on the screen, not border
    wire         ink = sh[7] ^ (at[7] && flash[4]);
    wire   [2:0] color = ink ? at[2:0] : at[5:3];
    logic  [8:0] col;                   // dots since the window's first
    logic  [5:0] int_t;

    always_ff @(posedge clk) begin
        ph <= ph + 1'b1;
        frame <= 0;
        line <= 0;
        ce <= 0;
        // The memory: characters at 8 and 12, their colours at 10 and 14
        if (ph == 2'd0)
            va <= !hc[1] ? {page7, vc[7:6], vc[2:0], vc[5:3], hc[7:4], hc[2]}
                         : {page7, 3'b110, vc[7:3], hc[7:4], hc[2]};
        if (ph == 2'd3) begin
            if (paper && hc[3] && !hc[0]) begin
                if (!hc[1])
                    bits <= vd;
                else
                    attr <= vd;
                bus <= vd;
            end
            if (!paper || hc[3:0] == 4'd1)
                bus <= 8'hff;

            // The next dot: characters change at 12 and 20, four on
            if (hc[2:0] == 3'd3) begin
                sh <= bits;
                at <= attr;
                shows <= vc < 9'd192 && hc >= 9'd11 && hc < 9'd267;
                edge_c <= border;
            end else
                sh <= {sh[6:0], 1'b0};

            hc <= hc + 1'b1;
            if (last_h) begin
                hc <= 0;
                vc <= last_v ? 9'd0 : vc + 1'b1;
                if (last_v)
                    flash <= flash + 1'b1;
            end
            if (int_t != 0)
                int_t <= int_t - 1'b1;
            if (vc == 9'd248 && hc == (m128 ? 9'd7 : 9'd3)) begin
                int_t <= '1;            // (32 of the CPU's clocks)
                int_n <= 0;
            end
            if (int_t == 6'd1)
                int_n <= 1;
        end
        // ... and out it goes
        if (ph == 2'd0) begin
            ce <= 1;
            de <= col < 9'd320;
            dot <= !shows ? {1'b0, edge_c} : {at[6] && color != 0, color};
            col <= col + (col != 9'd511);
        end
        // (a frame's start comes before its first line's)
        if (ph == 2'd1 && hc == w0 - 1'b1 && vc == l0 - 1'b1)
            frame <= 1;
        if (ph == 2'd2 && hc == w0 - 1'b1) begin
            col <= 0;
            line <= 1;
        end
        if (rst) begin
            hc <= 0;
            vc <= 0;
            ph <= 0;
            int_n <= 1;
            int_t <= 0;
            flash <= 0;
        end
    end
endmodule

`default_nettype wire
