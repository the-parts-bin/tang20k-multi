# See rtl/home/board/build.tcl
set sys zx
set files [concat cache/rom48.sv [glob rtl/*.sv]]
source ../../rtl/home/board/build.tcl
