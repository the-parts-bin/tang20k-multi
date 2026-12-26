// USB host for the board's two ports, low and full speed: keyboards, mice,
// gamepads (HID and wired Xbox 360). One small processor with firmware in C
// (fw/) and one line engine serve both.
//
// A report comes as rpt_valid, for rpt_port, in the old low-speed host's
// format: keyboard and mouse as they send it (boot protocol); a pad's X, Y in
// bytes 0, 1, buttons in 5, 6.
`default_nettype none
module usb8_host #(parameter ROM_HEX = "../../rtl/usb8/usb8.hex", parameter AW = 11) (
    input  wire         clk48,          // exactly 48 MHz
    input  wire         rst,            // of any clock
    inout  wire         usb_dm,         // port 0
    inout  wire         usb_dp,
    inout  wire         usb2_dm,        // port 1
    inout  wire         usb2_dp,

    input  wire         clk,            // for the rest; at least 2 MHz or so
    output logic  [3:0] typ,            // {port 1, port 0}: 0 none, 1 keyboard, 2 mouse, 3 gamepad
    output logic        rpt_valid,
    output logic        rpt_port,
    output logic [55:0] rpt             // byte 0 lowest
);
    logic [1:0] rst_s = 0;
    always_ff @(posedge clk48 or posedge rst)
        if (rst) rst_s <= 0;
        else     rst_s <= {rst_s[0], 1'b1};

    wire  [1:0] o_dp, o_dm, oe;
    wire  [3:0] typ_u;
    wire        report, port_u;
    wire [55:0] rpt_u;
    usb8_core #(.ROM_HEX(ROM_HEX), .AW(AW)) core (
        .clk48, .rst(!rst_s[1]), .dp({usb2_dp, usb_dp}), .dm({usb2_dm, usb_dm}), .o_dp, .o_dm, .oe,
        .typ(typ_u), .report, .report_port(port_u), .rpt(rpt_u)
    );
    assign usb_dp  = oe[0] ? o_dp[0] : 1'bz;
    assign usb_dm  = oe[0] ? o_dm[0] : 1'bz;
    assign usb2_dp = oe[1] ? o_dp[1] : 1'bz;
    assign usb2_dm = oe[1] ? o_dm[1] : 1'bz;

    // To clk: a toggle, the bytes holding still for some microseconds
    logic [2:0] tog_s = 0;
    logic [3:0] typ_s;
    always_ff @(posedge clk) begin
        tog_s <= {tog_s[1:0], report};
        typ_s <= typ_u;
        typ <= typ_s;
        rpt_valid <= tog_s[2] != tog_s[1];
        if (tog_s[2] != tog_s[1]) begin
            rpt <= rpt_u;
            rpt_port <= port_u;
        end
    end
endmodule

module usb8_core #(parameter ROM_HEX = "../../rtl/usb8/usb8.hex", parameter AW = 11) (
    input  wire        clk48, rst,
    input  wire  [1:0] dp, dm,          // of port 1, port 0
    output wire  [1:0] o_dp, o_dm, oe,
    output logic [3:0]  typ,            // {port 1, port 0}: 0 none, 1 keyboard, 2 mouse, 3 gamepad
    output logic        report,         // toggles for each report
    output logic        report_port,
    output logic [55:0] rpt             // byte 0 lowest
);
    logic [15:0] rom [0:(1 << AW) - 1];
    logic [15:0] ir;
    logic  [7:0] ram [0:255];
    logic  [7:0] ram_q, dma_q;
    initial $readmemh(ROM_HEX, rom);

    wire [AW-1:0] rom_adr;
    wire          rom_en, ram_we, io_we, dma_we, busy, ok, s_oe, s_dp, s_dm;
    wire    [7:0] ram_adr, ram_d, io_d, dma_adr, dma_d;
    wire    [4:0] io_adr;
    wire    [1:0] line;
    always_ff @(posedge clk48) if (rom_en) ir <= rom[rom_adr];
    always_ff @(posedge clk48) begin
        if (ram_we) ram[ram_adr] <= ram_d;
        else ram_q <= ram[ram_adr];
    end
    always_ff @(posedge clk48) begin
        if (dma_we) ram[dma_adr] <= dma_d;
        else dma_q <= ram[dma_adr];
    end

    // Registers: 10 port, speed, the ports' resets; 11 line, engine, tick;
    // 12 engine's address; 13 go; 14 report's byte; 15 types; 16 report
    logic       port, fs, tick;
    logic [1:0] se0;
    logic [15:0] ms;
    wire wr = io_we && io_adr[4];
    wire  [7:0] io_q = io_adr[1] ? dma_adr : {3'd0, tick, ok, line, busy};

    usb8_cpu #(.AW(AW)) cpu (.clk(clk48), .rst, .rom_adr, .rom_en, .ir, .ram_adr, .ram_we, .ram_d, .ram_q,
                             .io_adr, .io_we, .io_d, .io_q);
    usb8_sie sie (.clk(clk48), .rst, .dp(dp[port]), .dm(dm[port]), .fs,
                  .oe(s_oe), .o_dp(s_dp), .o_dm(s_dm), .go(wr && io_adr[2:0] == 3'd3), .rx(io_d[7]), .len(io_d[3:0]),
                  .adr_we(wr && io_adr[2:0] == 3'd2), .adr_d(io_d), .adr(dma_adr), .busy, .ok, .line,
                  .ram_we(dma_we), .ram_d(dma_d), .ram_q(dma_q));

    always_ff @(posedge clk48) begin
        ms <= ms == 16'd47999 ? 16'd0 : ms + 1'b1;
        if (wr)
            case (io_adr[2:0])
            3'd0: {se0, fs, port} <= io_d[3:0];
            3'd1: tick <= 0;
            3'd4: rpt <= {io_d, rpt[55:8]};
            3'd5: typ <= io_d[3:0];
            3'd6: begin report <= !report; report_port <= io_d[0]; end
            default: ;
            endcase
        if (ms == 0) tick <= 1;
        if (rst) begin
            {se0, fs, port} <= 0;
            typ <= 0;
            report <= 0;
        end
    end

    assign oe = se0 | {s_oe && port, s_oe && !port};
    assign o_dp = {2{s_dp}} & ~se0;
    assign o_dm = {2{s_dm}} & ~se0;
endmodule
`default_nettype wire
