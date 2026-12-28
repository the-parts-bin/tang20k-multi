# See rtl/home/board/build.tcl
set sys pce
set files [concat [glob rtl/*.sv] ../nes/rtl/pads.sv ../../rtl/console/cart_save.sv]
set cst top.cst
source ../../rtl/home/board/build.tcl
