#!/bin/sh
# The full simulation's pictures against the preview's (from the Makefile's test)
LAST=$1; export LAST
n=0
for keys in "+++" "+++r++" "+++r++a.1.2.3.+"; do
  n=$((n + 1))
  build/preview build/want$n.ppm "$keys" build/card.img > build/want$n.out || exit 1
  cmp build/soc$n.ppm build/want$n.ppm || exit 1
done
