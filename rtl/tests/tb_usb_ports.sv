module tb_usb_ports (
    input wire clk48, clk, rst, output wire rpt_valid, rpt_port, output wire [55:0] rpt, output wire [3:0] typ,
    output wire [7:0] pad1, pad2
);
    wire a, b, c, d;
    usb_ports u (.clk48(clk48), .rst(rst), .usb_dm(a), .usb_dp(b), .usb2_dm(c), .usb2_dp(d), .clk(clk),
                 .typ(typ), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt));
    pads p (.clk(clk), .rst(rst), .rpt_valid(rpt_valid), .rpt_port(rpt_port), .rpt(rpt), .typ(typ),
            .rin_valid(1'b0), .rin_rpt(48'd0), .pad1(pad1), .pad2(pad2));
endmodule
