// The SD card writer (tools/sdwrite/sd_writer.sv) for the simulation
// (sdw_tb.cpp), its ports named as the models want them.
`default_nettype none

module sdw_sim (
    input  wire        clk,
    input  wire        rst,
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire  [2:0] link_rate,
    output wire        sdc_clk,
    output wire        sdc_cs_n,
    output wire        sdc_mosi,
    input  wire        sdc_miso,
    output wire        card_ok,
    output wire        busy,
    output wire        failed
);
    sd_writer #(.CLK_HZ(27_000_000)) w (
        .clk(clk), .rst(rst), .rx(uart_rx), .tx(uart_tx), .rate(link_rate),
        .sd_clk(sdc_clk), .sd_cs_n(sdc_cs_n), .sd_mosi(sdc_mosi), .sd_miso(sdc_miso),
        .card_ok(card_ok), .busy(busy), .failed(failed)
    );
endmodule

`default_nettype wire
