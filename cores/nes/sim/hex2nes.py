#!/usr/bin/env python3
"""NESTang's test games as .nes files: hex2nes.py IN.hex OUT.nes"""
import sys
open(sys.argv[2], "wb").write(bytes(int(x, 16) for x in open(sys.argv[1]).read().split()))
