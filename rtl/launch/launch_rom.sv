// The launch parameters: 64 bits that whoever loads the bitstream patches
// into it (tools/launchpatch.py, docs/launch.md), in four LUTs and no block
// RAM. Bit a of each word is on q:
//   q[0], q[1]  the image's first sector on the card, bits 15-0 and 31-16
//   q[2], q[3]  its size in sectors, bits 15-0 and 27-16; q[3] at a = 15 is
//               the valid bit. Without it the rest means nothing.
//
// The four instances must sit where launchpatch.py looks for them: a core's
// .cst places them with INS_LOC at R20C20 (see cores/pcxt/top.cst). The
// contents here are markers, by which the tool knows that it has found them
// and that the router kept the address lines' order; they aren't valid, so an
// unpatched bitstream has the whole card.
`default_nettype none

module launch_rom (
    input  wire  [3:0] a,
    output wire  [3:0] q
);
`ifdef VERILATOR
    `ifndef LAUNCH_BASE
        `define LAUNCH_BASE 32'd0
    `endif
    `ifndef LAUNCH_SIZE
        `define LAUNCH_SIZE 28'd0
    `endif
    logic [31:0] BASE = `LAUNCH_BASE;
    logic [27:0] SIZE = `LAUNCH_SIZE;
    `ifdef LAUNCH_ARGS                  // from the simulation's command line
    initial begin
        void'($value$plusargs("launch_base=%d", BASE));
        void'($value$plusargs("launch_size=%d", SIZE));
    end
    `endif
    wire  [31:0] W1 = {SIZE != 0, 3'd0, SIZE};
    assign q = {W1[{1'b1, a}], W1[{1'b0, a}], BASE[{1'b1, a}], BASE[{1'b0, a}]};
`else
    ROM16 #(.INIT_0(16'h1ce5)) r0 (.AD(a), .DO(q[0])) /* synthesis syn_keep=1 syn_preserve=1 */;
    ROM16 #(.INIT_0(16'h2d72)) r1 (.AD(a), .DO(q[1])) /* synthesis syn_keep=1 syn_preserve=1 */;
    ROM16 #(.INIT_0(16'h4b39)) r2 (.AD(a), .DO(q[2])) /* synthesis syn_keep=1 syn_preserve=1 */;
    ROM16 #(.INIT_0(16'h5a1d)) r3 (.AD(a), .DO(q[3])) /* synthesis syn_keep=1 syn_preserve=1 */;
`endif
endmodule

// 32 bits more, for cores whose file says that they have them (mkcore.py
// --save): the first sector of the file for a game's saves, bits 15-0 on q[0]
// and 31-16 on q[1]; 0: there is none. To be placed at R20C20[2].
module launch_save_rom (
    input  wire  [3:0] a,
    output wire  [1:0] q
);
`ifdef VERILATOR
    `ifndef LAUNCH_SAVE
        `define LAUNCH_SAVE 32'd0
    `endif
    logic [31:0] BASE = `LAUNCH_SAVE;
    `ifdef LAUNCH_ARGS
    initial void'($value$plusargs("launch_save=%d", BASE));
    `endif
    assign q = {BASE[{1'b1, a}], BASE[{1'b0, a}]};
`else
    ROM16 #(.INIT_0(16'h72c6)) s0 (.AD(a), .DO(q[0])) /* synthesis syn_keep=1 syn_preserve=1 */;
    ROM16 #(.INIT_0(16'h39a5)) s1 (.AD(a), .DO(q[1])) /* synthesis syn_keep=1 syn_preserve=1 */;
`endif
endmodule

`default_nettype wire
