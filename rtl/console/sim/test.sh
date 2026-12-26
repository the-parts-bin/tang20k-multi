#!/bin/sh
# One test of a console's simulation with the test cartridge (cart.py):
#   test.sh TB sms|gg|gb|gbc|md|md256 OUT_DIR run|again|nocard|flush|bad|slow
# Run where the core's sources are read from (its directory). CART: another cart.py.
set -eu
tb=$1 sys=$2 out=$3 what=$4
c=${CART:-$(dirname "$0")/cart.py}
case $sys in
gb)  ms=1500 at=900 buttons=12 ;;       # right, B
gbc) ms=1700 at=1350 buttons=12 ;;
md*) ms=600 at=250 buttons=1008 ;;     # right, A
*)   ms=600 at=250 buttons=18 ;;        # right, button 1
esac
mkdir -p "$out"
o=$out/$sys-$what
rm -f "$o.sav"
python3 "$c" make $sys "$o.rom"
keys="4f $at 1d $((at + 130))"
picture() { python3 "$c" image $sys "$o.ppm"; }
case $what in
run)    "$tb" "$o.rom" $ms "$o.ppm" save "$o.sav" flush $((ms - 50)) $keys
        python3 "$c" save $sys "$o.sav" 1 $buttons; picture ;;
again)  # with what a start before has left; gb's clock goes on by a second in that one
        first=$ms
        [ $sys != gb ] || first=2000
        "$tb" "$o.rom" $first "$o.ppm" save "$o.sav" flush $((first - 50))
        "$tb" "$o.rom" $ms "$o.ppm" save "$o.sav" flush $((ms - 50))
        python3 "$c" save $sys "$o.sav" 2; picture ;;
nocard) "$tb" "$o.rom" $((ms + 400)) "$o.ppm" save "$o.sav" nocard
        python3 "$c" save $sys "$o.sav" 1; picture ;;
flush)  # (a TB that wouldn't write for a long time)
        "$tb" "$o.rom" $ms "$o.ppm" save "$o.sav"
        if python3 "$c" save $sys "$o.sav" 1 > /dev/null; then echo "written too early: FAILED"; exit 1; fi
        rm "$o.sav"
        "$tb" "$o.rom" $ms "$o.ppm" save "$o.sav" flush $((ms - 50))
        python3 "$c" save $sys "$o.sav" 1; picture ;;
bad)    "$tb" "$o.rom" 200 "$o.ppm" bad ;;
slow)   "$tb" "$o.rom" $((ms + 250)) "$o.ppm" slow; picture ;;
esac
