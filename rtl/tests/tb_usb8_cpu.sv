// usb8_cpu with memories a test can fill and read (tb_usb8_cpu.cpp)
module tb_usb8_cpu(input clk, rst, output last, output [10:0] pc, output [7:0] a, output z, c, output [3:0] sp,
  input [15:0] pd, input [10:0] pa, input pw, input [7:0] ra, output [7:0] rd, input rw, input [7:0] rwd);
 logic [15:0] rom[0:2047]; logic [7:0] ram[0:255]; logic [15:0] ir; logic [7:0] q;
 wire [10:0] radr; wire en, we; wire [7:0] adr,d,iod; wire [4:0] ioa; wire iow;
 always_ff @(posedge clk) begin if(en) ir<=rom[radr]; if(pw) rom[pa]<=pd; if (rw) ram[ra]<=rwd; else if(we) ram[adr]<=d; else q<=ram[adr]; end
 usb8_cpu #(.AW(11)) u(.clk,.rst,.rom_adr(radr),.rom_en(en),.ir,.ram_adr(adr),.ram_we(we),.ram_d(d),.ram_q(q),.io_adr(ioa),.io_we(iow),.io_d(iod),.io_q({3'b101,ioa}^8'h3c));
 assign last=en; assign pc=u.pc; assign a=u.a; assign z=u.z; assign c=u.c; assign sp=u.sp; assign rd=ram[ra];
endmodule
