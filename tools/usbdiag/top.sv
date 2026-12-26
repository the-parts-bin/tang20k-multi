// A look at the USB ports: the host core as the menu has it, and what happens
// on both ports' lines from its reset on, for usbdiag.py. A byte on the serial
// port (1 Mbaud): 'r' starts over, 'd' sends what there is.
//
// An event is {D-, D+, the host drives, clocks (12 MHz) since the last one}, 16 bits.
`default_nettype none
module top (
    input  wire        ext_clk,
    input  wire        rxd,
    output wire        txd,
    output wire  [5:0] led,
    inout  wire        usb_dm, usb_dp, usb2_dm, usb2_dp
);
    wire clk, lock;
    pll_usb pll (.clkoutd(clk), .lock(lock), .clkin(ext_clk));

    // UART, 12 clocks a bit
    logic [2:0] rx_s = '1;
    logic [7:0] rx_t = 0, rx_d;
    logic [3:0] rx_n = 0;
    logic       rx_v = 0;
    always_ff @(posedge clk) begin
        rx_s <= {rx_s[1:0], rxd};
        rx_v <= 0;
        if (rx_n == 0) begin
            if (!rx_s[2]) begin rx_n <= 4'd10; rx_t <= 8'd5; end
        end else if (rx_t != 0)
            rx_t <= rx_t - 1'b1;
        else begin
            rx_t <= 8'd11;
            rx_n <= rx_n - 1'b1;
            if (rx_n > 4'd1) rx_d <= {rx_s[2], rx_d[7:1]};
            if (rx_n == 4'd2) begin rx_v <= 1; rx_n <= 0; rx_t <= 0; end
        end
    end
    logic [9:0] tx_sh = '1;
    logic [3:0] tx_n = 0, tx_t = 0;
    logic       tx_go;
    logic [7:0] tx_d;
    assign txd = tx_sh[0];
    always_ff @(posedge clk)
        if (tx_n == 0) begin
            if (tx_go) begin tx_sh <= {1'b1, tx_d, 1'b0}; tx_n <= 4'd10; tx_t <= 4'd11; end
        end else if (tx_t != 0) tx_t <= tx_t - 1'b1;
        else begin tx_t <= 4'd11; tx_n <= tx_n - 1'b1; tx_sh <= {1'b1, tx_sh[9:1]}; end

    // A new start: 40 ms of reset
    logic [18:0] hold = '1;
    wire         run = hold == 0;
    always_ff @(posedge clk)
        if (!lock || (rx_v && rx_d == "r")) hold <= '1;
        else if (hold != 0) hold <= hold - 1'b1;

    logic [13:0] frame = 0;
    wire         sof = frame == 14'd12001;
    always_ff @(posedge clk) frame <= sof ? 14'd0 : frame + 1'b1;

    wire  [9:0] adr;
    wire  [3:0] code, typ;
    wire        report, report_port;
    wire [63:0] rpt;
    wire [27:0] dbg;
    usb_hid_host_rom rom (.clk(clk), .adr(adr), .data(code));
    usb_hid_host #(.RPT_BYTES(8)) usb (
        .usbclk(clk), .usbrst_n({run, run}), .sof(sof),
        .usb_dm0(usb_dm), .usb_dp0(usb_dp), .usb_dm1(usb2_dm), .usb_dp1(usb2_dp),
        .typ(typ), .report(report), .report_port(report_port), .conerr(),
        .rpt(rpt), .dbg_ukp(dbg), .rom_adr(adr), .rom_data(code)
    );
    logic [63:0] last [0:1];
    logic [15:0] count [0:1];
    always_ff @(posedge clk)
        if (!run) begin count[0] <= 0; count[1] <= 0; last[0] <= 0; last[1] <= 0; end
        else if (report) begin last[report_port] <= rpt; count[report_port] <= count[report_port] + 1'b1; end

    logic [12:0] ra;
    logic [15:0] q [0:1];
    logic [13:0] n [0:1];
    wire   [2:0] line [0:1];
    assign line[0] = {dbg[11], dbg[10], dbg[12]};
    assign line[1] = {dbg[25], dbg[24], dbg[26]};
    for (genvar p = 0; p < 2; p++) begin : port
        logic [15:0] mem [0:8191];
        logic  [2:0] was;
        logic [12:0] t;
        wire         ev = run && !n[p][13] && (line[p] != was || t == 13'h1fff);
        always_ff @(posedge clk) begin
            t <= t + 1'b1;
            if (ev) begin
                mem[n[p][12:0]] <= {was, t};
                n[p] <= n[p] + 1'b1;
                t <= 0;
            end
            was <= line[p];
            if (!run) begin n[p] <= 0; t <= 0; end
        end
        always_ff @(posedge clk) q[p] <= mem[ra];
    end

    // The dump: 32 bytes of state, then both ports' events
    wire [255:0] head = {last[1], last[0], 16'd0, count[1], count[0], 2'd0, n[1], 2'd0, n[0],
                         2'd0, line[1], line[0], 4'd0, typ, 32'h47444255};
    logic        dump = 0;
    logic [15:0] i;
    logic  [1:0] w;
    wire  [15:0] j = i - 16'd32;
    assign ra = j[13:1];
    always_ff @(posedge clk) begin
        tx_go <= 0;
        if (!dump) begin
            i <= 0; w <= 0;
            dump <= rx_v && rx_d == "d";
        end else if (w != 2'd3) w <= w + 1'b1;
        else if (tx_n == 0 && !tx_go) begin
            tx_go <= 1;
            tx_d <= i < 16'd32 ? head[{i[4:0], 3'd0} +: 8] : j[0] ? q[j[14]][15:8] : q[j[14]][7:0];
            i <= i + 1'b1;
            w <= 0;
            if (i == 16'd32799) dump <= 0;
        end
    end
    assign led = ~{2'd0, typ};
endmodule
`default_nettype wire
