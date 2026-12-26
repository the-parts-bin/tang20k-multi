# See rtl/home/board/build.tcl
set sys vic20
set files [concat ../a2600/rtl/port/t65_pack.sv ../a2600/rtl/port/t65_alu.sv ../a2600/rtl/port/t65_mcode.sv ../a2600/rtl/port/t65.sv \
    ../c64/rtl/port/via6522.sv ../c64/rtl/drive.sv ../c64/rtl/tape.sv [glob rtl/*.sv]]
source ../../rtl/home/board/build.tcl
