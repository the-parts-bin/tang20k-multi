// The menu's screen: 80 x 30 characters of 8 x 16 in 640 x 480 at 60 Hz,
// written by the BL616 through the UART.
//
// What it sends: 0x20 and up is a character, put at the cursor in the current
// colours, the cursor moves on (at a line's end into the next line). 0x01 ROW
// COLUMN moves the cursor. 0x02 COLOURS sets them: background in bits 7:4,
// foreground in 3:0 (the palette is below). Other bytes do nothing, so two
// 0x00 end whatever was left unfinished.
`default_nettype none

module term (
    input  wire         clk,            // 25.2 MHz: the pixel clock
    input  wire         rst,

    input  wire         rx_valid,
    input  wire   [7:0] rx,

    output logic [23:0] rgb,
    output logic        blank,
    output logic        hs,             // positive pulses
    output logic        vs
);
    // ---------------------------------------------------------------------
    // Writing

    logic  [1:0] want;                  // arguments still to come
    logic        colours;               // they are 0x02's
    logic  [4:0] row;
    logic [11:0] cur;                   // row * 80 + column
    logic  [7:0] attr;
    logic        we;
    logic [11:0] wa;
    logic [15:0] wd;

    always_ff @(posedge clk) begin
        we <= 0;
        if (rx_valid) begin
            if (want != 0) begin
                want <= want - 1'b1;
                if (colours)
                    attr <= rx;
                else if (want == 2'd2)
                    row <= rx[4:0];
                else
                    cur <= {1'b0, row, 6'd0} + {3'b0, row, 4'd0} + {5'b0, rx[6:0]};
            end else if (rx >= 8'h20) begin
                we <= 1;
                wa <= cur;
                wd <= {attr, rx};
                cur <= cur + 1'b1;
            end else if (rx == 8'h01) begin
                want <= 2'd2;
                colours <= 0;
            end else if (rx == 8'h02) begin
                want <= 2'd1;
                colours <= 1;
            end
        end
        if (rst) begin
            want <= 0;
            cur <= 0;
            attr <= 8'h07;
        end
    end

    logic [15:0] cells [0:4095];
    logic  [7:0] font  [0:4095];
    initial $readmemh("rtl/screen.hex", cells);
    initial $readmemh("rtl/font.hex", font);

    always_ff @(posedge clk)
        if (we)
            cells[wa] <= wd;

    // ---------------------------------------------------------------------
    // Showing: 800 x 525 clocks; the cell is read, then its font line

    logic  [9:0] h, v;
    logic [11:0] line;                  // the text line's first cell
    always_ff @(posedge clk) begin
        h <= h + 1'b1;
        if (h == 10'd799) begin
            h <= 0;
            v <= v + 1'b1;
            if (v == 10'd524) begin
                v <= 0;
                line <= 0;
            end else if (v[3:0] == 4'd15)
                line <= line + 12'd80;
        end
        if (rst) begin
            h <= 0;
            v <= 0;
            line <= 0;
        end
    end

    logic [15:0] cell_q;
    logic  [7:0] font_q, attr_q;
    logic  [2:0] x1, x2;
    logic        de1, de2, hs1, hs2, vs1, vs2;
    always_ff @(posedge clk) begin
        cell_q <= cells[line + {5'd0, h[9:3]}];
        x1 <= h[2:0];
        de1 <= h < 10'd640 && v < 10'd480;
        hs1 <= h >= 10'd656 && h < 10'd752;
        vs1 <= v >= 10'd490 && v < 10'd492;

        font_q <= font[{cell_q[7:0], v[3:0]}];
        attr_q <= cell_q[15:8];
        {x2, de2, hs2, vs2} <= {x1, de1, hs1, vs1};

        rgb <= colour(font_q[3'd7 - x2] ? attr_q[3:0] : attr_q[7:4]);
        blank <= !de2;
        {hs, vs} <= {hs2, vs2};
    end

    function automatic logic [23:0] colour(input logic [3:0] c);
        case (c)
            4'd0: colour = 24'h10141c;      // the background
            4'd1: colour = 24'h1c2431;      // a bar's
            4'd2: colour = 24'h2f6fd0;      // what is selected
            4'd3: colour = 24'h5a6578;      // frames
            4'd4: colour = 24'ha03030;
            4'd5: colour = 24'h7fd08a;
            4'd6: colour = 24'hf0b050;
            4'd7: colour = 24'hc4ccd8;      // text
            4'd8: colour = 24'h8a94a6;      // less important
            4'd9: colour = 24'h7fb2ff;
            default: colour = 24'hffffff;
        endcase
    endfunction
endmodule

`default_nettype wire
