# See rtl/home/board/build.tcl
set sys c64
set files [concat ../a2600/rtl/port/t65_pack.sv [glob ../a2600/rtl/port/t65.sv ../a2600/rtl/port/t65_*.sv] [glob rtl/*.sv rtl/port/*.sv rtl/port/*.v] \
    cache/c64nano/src/sid/sid_dac.sv cache/c64nano/src/sid/sid_filter.sv]
set files [concat [lindex $files 0] [lsearch -all -inline -not -glob $files *_pack.sv]]
source ../../rtl/home/board/build.tcl
