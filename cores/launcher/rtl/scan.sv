// The menu's picture and sound: 640 x 480 at 60 Hz (800 x 525 clocks of
// 25.2 MHz), RGB565 from SDRAM, and 48 kHz stereo.
//
// Every line has an entry in a table that the CPU writes:
//   [14:0]  where it starts in SDRAM, in 256-byte blocks
//   [21:15] and how many pixels further
//   [22]    shown (else black)
// so that parts of the screen can scroll, or come from another buffer, for
// nothing. While line L is shown, L + 1 is fetched: its entry is read as L
// begins (a change counts from the line after next).
//
// Sound: two halves of 256 samples ({right, left}) are played in turn; a half
// that is through gives an interrupt, and the CPU has it filled from SDRAM
// again by writing its address. (All this is the m20's, for this mode.)
`default_nettype none

module scan (
    input  wire         clk,            // the pixel clock
    input  wire         rst,
    output logic [23:0] rgb,
    output logic        blank,
    output logic        hs, vs,         // positive
    output logic        aud_valid,
    output logic [15:0] aud_l, aud_r,

    // The CPU: levels and toggles, brought over here
    input  wire         cpu_clk,
    input  wire         table_we,
    input  wire   [8:0] table_wa,
    input  wire  [22:0] table_wd,
    input  wire         video_on,
    input  wire         audio_on,
    input  wire   [1:0] fill_toggle,    // fetch half B, A
    input  wire  [14:0] block_a, block_b, // (still when that changes)
    output logic  [2:0] irq_toggle,     // half B played, half A, vertical blank

    // The SDRAM controller's DMA (sdram_ctrl.v)
    input  wire         sys_clk,
    output wire         dma_start,
    output logic [15:0] dma_block,
    output logic  [4:0] dma_to,
    output logic  [4:0] dma_count,
    input  wire         dma_busy,
    input  wire         buf_we,
    input  wire   [9:0] buf_wa,
    input  wire  [63:0] buf_wd
);
    // ---------------------------------------------------------------------
    // Memories. The buffer, in 256-byte blocks: 0-5 even lines, 8-13 odd ones,
    // 16-19 sound's half A, 20-23 B

    logic [22:0] lines [0:511];
    logic [22:0] line_q;
    logic  [8:0] line_a;
    always_ff @(posedge cpu_clk)
        if (table_we)
            lines[table_wa] <= table_wd;
    always_ff @(posedge clk)
        line_q <= lines[line_a];

    logic [63:0] buffer [0:1023];
    logic [63:0] buf_q;
    logic  [9:0] buf_a;
    always_ff @(posedge sys_clk)
        if (buf_we)
            buffer[buf_wa] <= buf_wd;
    always_ff @(posedge clk)
        buf_q <= buffer[buf_a];

    // ---------------------------------------------------------------------
    // From the CPU

    logic [3:0] cfg0, cfg1;
    logic [1:0] fill_q;
    wire        audio = cfg1[1];
    wire  [1:0] fill = cfg1[3:2] ^ fill_q;
    always_ff @(posedge clk) begin
        cfg0 <= {fill_toggle, audio_on, video_on};
        cfg1 <= cfg0;
        fill_q <= cfg1[3:2];
    end

    // ---------------------------------------------------------------------
    // Counters; h, v are one pixel; three clocks later it is in rgb

    logic [9:0] h, v;
    wire  [9:0] v_next = v == 10'd524 ? 10'd0 : v + 1'b1;
    always_ff @(posedge clk) begin
        h <= h + 1'b1;
        if (h == 10'd799) begin
            h <= 0;
            v <= v_next;
        end
        if (rst) begin
            h <= 0;
            v <= 10'd480;
        end
    end

    logic        on [0:1];              // of the line in each buffer
    logic  [6:0] shift [0:1];
    wire         b = v[0];
    wire   [9:0] x = h + {3'd0, shift[b]};
    wire         active = h < 10'd640 && v < 10'd480;

    logic  [1:0] x1, x2;
    logic        show1, show2, de1, de2, hs1, hs2, vs1, vs2;
    logic  [9:0] snd_a;
    wire  [15:0] px = buf_q[{x2, 4'd0} +: 16];
    always_ff @(posedge clk) begin
        buf_a <= active ? {1'b0, b, x[9:2]} : snd_a;
        x1 <= x[1:0];
        x2 <= x1;
        show1 <= active && on[b];
        show2 <= show1;
        {de1, hs1, vs1} <= {active, h >= 10'd656 && h < 10'd752, v >= 10'd490 && v < 10'd492};
        {de2, hs2, vs2} <= {de1, hs1, vs1};
        {blank, hs, vs} <= {!de2, hs2, vs2};
        rgb <= show2 ? {px[15:11], px[15:13], px[10:5], px[10:9], px[4:0], px[4:2]} : 24'd0;
    end

    // ---------------------------------------------------------------------
    // Fetching. One request at a time, the picture's first

    wire         n = v_next[0];         // (not !b: 525 lines are an odd number)
    logic        vid_want;
    logic  [1:0] snd_want;
    logic [14:0] vid_block;
    logic        vid_buf, vid_more;
    logic  [1:0] state;                 // 0 idle, 1 asked, 2 under way
    logic        dma_toggle;
    logic  [1:0] busy_s;
    always_ff @(posedge clk) begin
        line_a <= v_next[8:0];
        if (h == 10'd4) begin
            on[n] <= line_q[22] && cfg1[0] && v_next < 10'd480;
            shift[n] <= line_q[21:15];
            vid_block <= line_q[14:0];
            vid_more <= line_q[21:15] != 0;
            vid_buf <= n;
            vid_want <= line_q[22] && cfg1[0] && v_next < 10'd480;
        end
        snd_want <= snd_want | fill;

        busy_s <= {busy_s[0], dma_busy};
        case (state)
            2'd0: if (vid_want) begin
                dma_block <= {1'b0, vid_block};
                dma_to <= {1'b0, vid_buf, 3'd0};
                dma_count <= vid_more ? 5'd6 : 5'd5;
                vid_want <= 0;
                state <= 2'd1;
            end else if (snd_want != 0) begin
                dma_block <= {1'b0, snd_want[0] ? block_a : block_b};
                dma_to <= snd_want[0] ? 5'd16 : 5'd20;
                dma_count <= 5'd4;
                snd_want <= (snd_want[0] ? {snd_want[1], 1'b0} : 2'b00) | fill;
                state <= 2'd1;
            end
            2'd1: begin
                dma_toggle <= !dma_toggle;
                state <= 2'd2;
            end
            2'd2: if (busy_s[1])
                state <= 2'd3;
            default: if (!busy_s[1])
                state <= 2'd0;
        endcase
        if (rst) begin
            state <= 0;
            vid_want <= 0;
            snd_want <= 0;
            dma_toggle <= 0;
            on[0] <= 0;
            on[1] <= 0;
        end
    end

    logic [2:0] start_s = 0;
    always_ff @(posedge sys_clk)
        start_s <= {start_s[1:0], dma_toggle};
    assign dma_start = start_s[2] != start_s[1];

    // ---------------------------------------------------------------------
    // Sound: a sample every 525 clocks; the queue gets two more in a line's
    // blanking (800 clocks) when it has room

    logic   [9:0] aud_t;
    logic   [7:0] idx;                  // the next sample to read
    logic         half;
    logic [127:0] queue;
    logic   [2:0] have;
    wire          tick = aud_t == 10'd524;
    wire          load = h == 10'd720 && audio && have <= 3'd2;  // (buf_a has been snd_a since 641)
    wire    [2:0] left = have - 3'(tick && have != 0);
    assign snd_a = {2'b10, half, idx[7:1]};
    always_ff @(posedge clk) begin
        irq_toggle[0] <= irq_toggle[0] ^ (h == 0 && v == 10'd480);
        aud_t <= tick ? 10'd0 : aud_t + 1'b1;
        aud_valid <= tick;
        if (tick) begin
            {aud_r, aud_l} <= have == 0 ? 32'd0 : queue[31:0];
            queue <= queue >> 32;
        end
        have <= left;
        if (load) begin
            queue[{left[1:0], 5'd0} +: 64] <= buf_q;
            have <= left + 3'd2;
            idx <= idx + 8'd2;
            if (idx == 8'd254) begin
                half <= !half;
                irq_toggle[half ? 2 : 1] <= !irq_toggle[half ? 2 : 1];
            end
        end
        if (!audio) begin
            have <= 0;
            half <= 0;
            idx <= 0;
        end
        if (rst) begin
            aud_t <= 0;
            irq_toggle <= 0;
        end
    end
endmodule

`default_nettype wire
