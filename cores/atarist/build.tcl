# See rtl/home/board/build.tcl
set sys atarist
set m cache/misterynano/src
set files [concat [glob $m/fx68k/*.sv] [glob $m/gstmcu/hdl/*.v] [glob $m/jt49/*.v] [glob $m/fdc1772/*.v] \
    $m/efinix/fdc_dpram.v $m/misc/lmc1992.v [glob rtl/*.sv]]
foreach f {acia.v acsi.v dma.v io_fifo.v mfp.v mfp_hbit16.v mfp_srff16.v mfp_timer.v stBlitter.sv atarist.v ste_joypad.v} {
    lappend files $m/atarist/$f
}
set cst top.cst
set launch 0
source ../../rtl/home/board/build.tcl
