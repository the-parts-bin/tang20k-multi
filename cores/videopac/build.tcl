# See rtl/home/board/build.tcl
set sys videopac
set list [open scripts/files.txt]
set files [concat [lmap f [split [string trim [read $list]]] {set f cache/odyssey2/rtl/$f}] [glob rtl/*.sv]]
close $list
set incs {cache/odyssey2/rtl/cart cache/odyssey2/rtl/savestate}
source ../../rtl/home/board/build.tcl
