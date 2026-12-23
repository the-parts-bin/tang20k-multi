module tb_top (
    input  logic clk, rst, rxd, rpt_valid, rpt_port,
    input  logic [47:0] rpt,
    input  logic [3:0] typ,
    input  logic [1:0] btn,
    output logic txd, blank, hs, vs,
    output logic [23:0] rgb
);
    logic rx_valid;
    logic [7:0] rx;
    link #(.BEAT(50_000)) link (.*);
    term term (.*);
endmodule
