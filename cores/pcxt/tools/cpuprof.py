#!/usr/bin/env python3
"""Adds up the simulator's CPU profiles (sim/tb.cpp --profile DIR: a file a
second of the machine's time) and prints where the clocks went.

    cpuprof.py DIR [FROM [TO]]     seconds FROM-TO (default all)

By opcode: the share of the clocks, the count, the clocks an instruction
takes on average, its memory accesses, and the clocks it waited for memory
(a cache hit waits one clock, a miss the SDRAM's time). Then the CS:IPs
after which the most clocks were spent (an instruction's clocks are counted
at the address after it).
"""
import collections
import os
import sys

NAMES = {
    0x00: "ADD Eb,Gb", 0x01: "ADD Ev,Gv", 0x02: "ADD Gb,Eb", 0x03: "ADD Gv,Ev", 0x04: "ADD AL,Ib", 0x05: "ADD AX,Iv",
    0x08: "OR Eb,Gb", 0x09: "OR Ev,Gv", 0x0A: "OR Gb,Eb", 0x0B: "OR Gv,Ev", 0x0C: "OR AL,Ib", 0x0D: "OR AX,Iv",
    0x10: "ADC Eb,Gb", 0x11: "ADC Ev,Gv", 0x12: "ADC Gb,Eb", 0x13: "ADC Gv,Ev", 0x15: "ADC AX,Iv",
    0x18: "SBB Eb,Gb", 0x19: "SBB Ev,Gv", 0x1A: "SBB Gb,Eb", 0x1B: "SBB Gv,Ev", 0x1D: "SBB AX,Iv",
    0x20: "AND Eb,Gb", 0x21: "AND Ev,Gv", 0x22: "AND Gb,Eb", 0x23: "AND Gv,Ev", 0x24: "AND AL,Ib", 0x25: "AND AX,Iv",
    0x28: "SUB Eb,Gb", 0x29: "SUB Ev,Gv", 0x2A: "SUB Gb,Eb", 0x2B: "SUB Gv,Ev", 0x2C: "SUB AL,Ib", 0x2D: "SUB AX,Iv",
    0x30: "XOR Eb,Gb", 0x31: "XOR Ev,Gv", 0x32: "XOR Gb,Eb", 0x33: "XOR Gv,Ev", 0x34: "XOR AL,Ib", 0x35: "XOR AX,Iv",
    0x38: "CMP Eb,Gb", 0x39: "CMP Ev,Gv", 0x3A: "CMP Gb,Eb", 0x3B: "CMP Gv,Ev", 0x3C: "CMP AL,Ib", 0x3D: "CMP AX,Iv",
    0x06: "PUSH ES", 0x07: "POP ES", 0x0E: "PUSH CS", 0x16: "PUSH SS", 0x17: "POP SS", 0x1E: "PUSH DS", 0x1F: "POP DS",
    0x27: "DAA", 0x2F: "DAS", 0x37: "AAA", 0x3F: "AAS",
    0x60: "PUSHA", 0x61: "POPA", 0x62: "BOUND", 0x68: "PUSH Iv", 0x69: "IMUL Gv,Ev,Iv", 0x6A: "PUSH Ib",
    0x6B: "IMUL Gv,Ev,Ib", 0x6C: "INSB", 0x6D: "INSW", 0x6E: "OUTSB", 0x6F: "OUTSW",
    0x84: "TEST Eb,Gb", 0x85: "TEST Ev,Gv", 0x86: "XCHG Eb,Gb", 0x87: "XCHG Ev,Gv",
    0x88: "MOV Eb,Gb", 0x89: "MOV Ev,Gv", 0x8A: "MOV Gb,Eb", 0x8B: "MOV Gv,Ev", 0x8C: "MOV Ev,Sw",
    0x8D: "LEA", 0x8E: "MOV Sw,Ev", 0x90: "NOP", 0x98: "CBW", 0x99: "CWD", 0x9A: "CALL far",
    0x9C: "PUSHF", 0x9D: "POPF", 0x9E: "SAHF", 0x9F: "LAHF",
    0xA0: "MOV AL,[m]", 0xA1: "MOV AX,[m]", 0xA2: "MOV [m],AL", 0xA3: "MOV [m],AX",
    0xA4: "MOVSB", 0xA5: "MOVSW", 0xA6: "CMPSB", 0xA7: "CMPSW", 0xA8: "TEST AL,Ib", 0xA9: "TEST AX,Iv",
    0xAA: "STOSB", 0xAB: "STOSW", 0xAC: "LODSB", 0xAD: "LODSW", 0xAE: "SCASB", 0xAF: "SCASW",
    0xC2: "RET Iw", 0xC3: "RET", 0xC4: "LES", 0xC5: "LDS", 0xC6: "MOV Eb,Ib", 0xC7: "MOV Ev,Iv",
    0xC8: "ENTER", 0xC9: "LEAVE", 0xCA: "RETF Iw", 0xCB: "RETF", 0xCC: "INT3", 0xCD: "INT Ib", 0xCF: "IRET",
    0xD4: "AAM", 0xD5: "AAD", 0xD7: "XLAT",
    0xE0: "LOOPNZ", 0xE1: "LOOPZ", 0xE2: "LOOP", 0xE3: "JCXZ", 0xE4: "IN AL,Ib", 0xE6: "OUT Ib,AL",
    0xE8: "CALL", 0xE9: "JMP", 0xEA: "JMP far", 0xEB: "JMP short", 0xEC: "IN AL,DX", 0xED: "IN AX,DX",
    0xEE: "OUT DX,AL", 0xEF: "OUT DX,AX", 0xF4: "HLT", 0xF5: "CMC",
    0xF8: "CLC", 0xF9: "STC", 0xFA: "CLI", 0xFB: "STI", 0xFC: "CLD", 0xFD: "STD",
}
for i, n in enumerate(["JO", "JNO", "JB", "JNB", "JZ", "JNZ", "JBE", "JA", "JS", "JNS", "JP", "JNP", "JL", "JGE", "JLE", "JG"]):
    NAMES[0x70 + i] = n
for i, n in enumerate(["AX", "CX", "DX", "BX", "SP", "BP", "SI", "DI"]):
    NAMES[0x40 + i] = f"INC {n}"
    NAMES[0x48 + i] = f"DEC {n}"
    NAMES[0x50 + i] = f"PUSH {n}"
    NAMES[0x58 + i] = f"POP {n}"
    NAMES[0x90 + i] = f"XCHG AX,{n}" if i else "NOP"
    NAMES[0xB8 + i] = f"MOV {n},Iv"
for i, n in enumerate(["AL", "CL", "DL", "BL", "AH", "CH", "DH", "BH"]):
    NAMES[0xB0 + i] = f"MOV {n},Ib"
GRP1 = ["ADD", "OR", "ADC", "SBB", "AND", "SUB", "XOR", "CMP"]
GRP2 = ["ROL", "ROR", "RCL", "RCR", "SHL", "SHR", "SAL", "SAR"]
GRP3 = ["TEST", "?", "NOT", "NEG", "MUL", "IMUL", "DIV", "IDIV"]
GRP5 = ["INC", "DEC", "CALL", "CALL far", "JMP", "JMP far", "PUSH", "?"]


def name(key):
    if "/" not in key:
        return NAMES.get(int(key, 16), "?")
    op, reg = int(key[:2], 16), int(key[3])
    w = "b" if op in (0x80, 0x82, 0xC0, 0xD0, 0xD2, 0xF6, 0xFE) else "v"
    if 0x80 <= op <= 0x83:
        return f"{GRP1[reg]} E{w},I"
    if op in (0xC0, 0xC1):
        return f"{GRP2[reg]} E{w},Ib"
    if op in (0xD0, 0xD1):
        return f"{GRP2[reg]} E{w},1"
    if op in (0xD2, 0xD3):
        return f"{GRP2[reg]} E{w},CL"
    if op in (0xF6, 0xF7):
        return f"{GRP3[reg]} E{w}"
    if op in (0xFE, 0xFF):
        return f"{GRP5[reg]} E{w}"
    return "POP Ev"


def main():
    d = sys.argv[1]
    lo = int(sys.argv[2]) if len(sys.argv) > 2 else 0
    hi = int(sys.argv[3]) if len(sys.argv) > 3 else 1 << 30
    ops = collections.defaultdict(lambda: [0, 0, 0, 0])
    at = collections.Counter()
    secs = 0
    for f in os.listdir(d):
        if not f.endswith(".txt") or not lo <= int(f[:-4]) <= hi:
            continue
        secs += 1
        for line in open(os.path.join(d, f)):
            if line.startswith("#"):
                continue
            p = line.split()
            if p[0].startswith("@"):
                at[p[0][1:]] += int(p[1])
            else:
                for i in range(4):
                    ops[p[0]][i] += int(p[i + 1])
    total = sum(v[1] for v in ops.values())
    insts = sum(v[0] for v in ops.values())
    if not total:
        raise SystemExit("no profiles there")
    print(f"{secs} s, {insts} instructions, {total} clocks: {total / insts:.2f} clocks an instruction")
    print(f"{'op':6s} {'':16s} {'clocks':>7s} {'count':>10s} {'clk/ins':>8s} {'acc/ins':>8s} {'wait/ins':>8s}")
    for k, (n, c, a, w) in sorted(ops.items(), key=lambda e: -e[1][1])[:40]:
        print(f"{k:6s} {name(k):16s} {100 * c / total:6.2f}% {n:10d} {c / n:8.2f} {a / n:8.2f} {w / n:8.2f}")
    print("\nafter CS:IP")
    for k, c in at.most_common(25):
        print(f"  {k}  {100 * c / total:6.2f}%")


if __name__ == "__main__":
    main()
