# See rtl/home/board/build.tcl
set sys amiga
set m cache/nanomig/src
set files [concat rtl/config.v [glob $m/fx68k/*.sv] $m/nanomig.v $m/tang/nano20k/gowin_dpb/ide_dpram.v \
    [lsearch -all -inline -not -regexp [glob $m/minimig-aga/*.v] {cpu_cache_new|/cart|_ebr|/dpram}] [glob rtl/*.sv]]
set cst top.cst
set launch 0
source ../../rtl/home/board/build.tcl
