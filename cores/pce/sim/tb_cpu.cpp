// The processor alone. Klaus Dormann's functional test of the 6502 (tb_cpu FILE), and single
// instructions with random registers and memory against the model below: registers, every
// write in its order, and the number of cycles.
#include "Vhuc6280.h"
#include "Vhuc6280___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <unordered_map>
#include <vector>
typedef uint8_t u8;
typedef uint16_t u16;
static Vhuc6280 *t;
static u8 mem[0x200000];
#define R(x) t->rootp->huc6280__DOT__##x
struct W { uint32_t a; u8 d; bool operator==(const W &o) const { return a == o.a && d == o.d; } };
static bool klaus;
static uint32_t phys() { return klaus && t->low ? t->a & 0x1ff : t->a; }
static void clk() { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
// One cycle of three clocks; the memory answers at its end
static bool cycle(std::vector<W> *w = nullptr)
{
    t->ce = 0; clk(); clk();
    t->clk = 0; t->eval();
    u8 op = R(op);
    bool pull = klaus && t->low && t->rd && ((op == 0x28) || (op == 0x40 && R(k) == 1)) ;
    t->d = t->rd ? mem[phys()] & (pull ? 0xdf : 0xff) : rand();
    if (t->wr) {
        u8 q = t->q;
        if (klaus && (op == 0x08 || (op == 0 && R(k) == 3))) q |= 0x20;
        mem[phys()] = q;
        if (w) w->push_back({phys(), q});
    }
    t->ce = 1; clk(); t->ce = 0;
    t->eval();
    return t->fetch;
}
static void reset() { t->rst = 1; clk(); clk(); t->rst = 0; }

// The model
struct Cpu {
    u8 a, x, y, s, m[8]; bool n, v, tf, d, i, z, c, fast; u16 pc;
    std::vector<W> w; int cyc;
    uint32_t ph(u16 l) { return m[l >> 13] << 13 | (l & 0x1fff); }
    std::unordered_map<uint32_t, u8> over;
    u8 rd(u16 l) { uint32_t p = ph(l); auto f = over.find(p); return f == over.end() ? mem[p] : f->second; }
    void wrp(uint32_t p, u8 q) { w.push_back({p, q}); over[p] = q; }
    void wr(u16 l, u8 q) { wrp(ph(l), q); }
    void push(u8 q) { wr(0x2100 | s, q); s--; }
    u8 pull() { s++; return rd(0x2100 | s); }
    u8 im() { return rd(pc++); }
    u16 im16() { u8 l = im(); return l | im() << 8; }
    u16 zw(u8 z_) { return rd(0x2000 | z_) | rd(0x2000 | u8(z_ + 1)) << 8; }
    u8 p(bool b) { return n << 7 | v << 6 | tn << 5 | b << 4 | d << 3 | i << 2 | z << 1 | c; }
    void setp(u8 q) { n = q >> 7; v = q >> 6 & 1; tf = q >> 5 & 1; d = q >> 3 & 1; i = q >> 2 & 1; z = q >> 1 & 1; c = q & 1; }
    void nz(u8 q) { n = q >> 7; z = !q; }
    bool tn;
    u8 adc(u8 l, u8 q) {
        if (d) { int v1 = (l & 15) + (q & 15) + c, h = (l >> 4) + (q >> 4); if (v1 > 9) { v1 += 6; h++; } c = h > 9; if (c) h += 6; cyc++; u8 o = h << 4 | (v1 & 15); nz(o); return o; }
        int o = l + q + c; v = ~(l ^ q) & (l ^ o) & 0x80; c = o > 255; nz(o); return o; }
    void sbc(u8 q) {
        int o = a - q - !c;
        if (d) { int l = (a & 15) - (q & 15) - !c, h = (a >> 4) - (q >> 4); if (l < 0) { l -= 6; h--; } if (h < 0) h -= 6; c = o >= 0; a = (h & 15) << 4 | (l & 15); cyc++; nz(a); return; }
        v = (a ^ q) & (a ^ o) & 0x80; c = o >= 0; a = o; nz(a); }
    void cmp(u8 l, u8 q) { c = l >= q; nz(l - q); }
    void bit(u8 l, u8 q) { n = q >> 7; v = q >> 6 & 1; z = !(l & q); }
    void intr(int vec, bool b) { push(pc >> 8); push(pc); push(p(b)); i = 1; d = 0; pc = rd(vec) | rd(vec + 1) << 8; cyc = 8; }
    void step() {
        w.clear(); over.clear(); tn = tf; tf = 0;
        u8 op = im(); int hi = op >> 4, lo = op & 15;
        // addressing by table: letters as in the opcode's column
        auto zp = [&] { cyc = 4; return u16(0x2000 | im()); };
        auto zpx = [&](u8 r) { cyc = 4; return u16(0x2000 | u8(im() + r)); };
        auto ab = [&](u8 r) { cyc = 5; return u16(im16() + r); };
        auto alu = [&](int f, u8 q) {
            if (tn && f < 4) { u16 o = 0x2000 | x; u8 l = rd(o), r;
                switch (f) { case 0: r = l | q; nz(r); break; case 1: r = l & q; nz(r); break; case 2: r = l ^ q; nz(r); break; default: r = adc(l, q); }
                wr(o, r); cyc += 3; return; }
            switch (f) { case 0: a |= q; nz(a); break; case 1: a &= q; nz(a); break; case 2: a ^= q; nz(a); break; case 3: a = adc(a, q); break;
                case 5: a = q; nz(a); break; case 6: cmp(a, q); break; case 7: sbc(q); } };
        auto rmw = [&](int f, u8 q) -> u8 { u8 r;
            switch (f) { case 0: r = q << 1; c = q >> 7; break; case 1: r = q << 1 | c; c = q >> 7; break; case 2: r = q >> 1; c = q & 1; break;
                case 3: r = q >> 1 | c << 7; c = q & 1; break; case 6: r = q - 1; break; default: r = q + 1; }
            nz(r); return r; };
        auto br = [&](bool k) { int8_t r = im(); cyc = 2; if (k) { pc += r; cyc = 4; } };
        cyc = 2;
        if (lo == 7) { u16 e = zp(); u8 q = rd(e); wr(e, op & 0x80 ? q | 1 << (hi & 7) : q & ~(1 << (hi & 7))); cyc = 7; return; }
        if (lo == 15) { u8 q = rd(0x2000 | im()); int8_t r = im(); cyc = 6; if ((q >> (hi & 7) & 1) == op >> 7) { pc += r; cyc = 8; } return; }
        if ((lo & 3) == 1 || (op & 0x1f) == 0x12) {
            u16 e = 0; bool imm = false; int f = op >> 5;
            switch (op & 0x1f) { case 0x01: e = zw(im() + x); cyc = 7; break; case 0x05: e = zp(); break; case 0x09: imm = true; break; case 0x0d: e = ab(0); break;
                case 0x11: e = zw(im()) + y; cyc = 7; break; case 0x12: e = zw(im()); cyc = 7; break; case 0x15: e = zpx(x); break; case 0x19: e = ab(y); break; case 0x1d: e = ab(x); break; }
            if (imm) { u8 q = im(); if (f == 4) bit(a, q); else alu(f, q); return; }
            if (f == 4) wr(e, a); else alu(f, rd(e));
            return; }
        if (lo == 0 && hi & 1) { bool k[8] = {!n, n, !v, v, !c, c, !z, z}; br(k[hi >> 1]); return; }
        u8 q, o; u16 e;
        switch (op) {
        case 0x06: case 0x26: case 0x46: case 0x66: case 0xc6: case 0xe6: e = zp(); wr(e, rmw(op >> 5, rd(e))); cyc = 6; break;
        case 0x16: case 0x36: case 0x56: case 0x76: case 0xd6: case 0xf6: e = zpx(x); wr(e, rmw(op >> 5, rd(e))); cyc = 6; break;
        case 0x0e: case 0x2e: case 0x4e: case 0x6e: case 0xce: case 0xee: e = ab(0); wr(e, rmw(op >> 5, rd(e))); cyc = 7; break;
        case 0x1e: case 0x3e: case 0x5e: case 0x7e: case 0xde: case 0xfe: e = ab(x); wr(e, rmw(op >> 5, rd(e))); cyc = 7; break;
        case 0x0a: case 0x2a: case 0x4a: case 0x6a: a = rmw(op >> 5, a); break;
        case 0x1a: a++; nz(a); break; case 0x3a: a--; nz(a); break;
        case 0x04: case 0x14: case 0x0c: case 0x1c: e = op & 8 ? ab(0) : zp(); q = rd(e); wr(e, op & 16 ? q & ~a : q | a); bit(a, q); cyc = op & 8 ? 7 : 6; break;
        case 0x24: bit(a, rd(zp())); break; case 0x34: bit(a, rd(zpx(x))); break; case 0x2c: bit(a, rd(ab(0))); break; case 0x3c: bit(a, rd(ab(x))); break;
        case 0x64: wr(zp(), 0); break; case 0x74: wr(zpx(x), 0); break; case 0x9c: wr(ab(0), 0); break; case 0x9e: wr(ab(x), 0); break;
        case 0x84: wr(zp(), y); break; case 0x94: wr(zpx(x), y); break; case 0x8c: wr(ab(0), y); break;
        case 0x86: wr(zp(), x); break; case 0x96: wr(zpx(y), x); break; case 0x8e: wr(ab(0), x); break;
        case 0xa0: nz(y = im()); break; case 0xa4: nz(y = rd(zp())); break; case 0xb4: nz(y = rd(zpx(x))); break; case 0xac: nz(y = rd(ab(0))); break; case 0xbc: nz(y = rd(ab(x))); break;
        case 0xa2: nz(x = im()); break; case 0xa6: nz(x = rd(zp())); break; case 0xb6: nz(x = rd(zpx(y))); break; case 0xae: nz(x = rd(ab(0))); break; case 0xbe: nz(x = rd(ab(y))); break;
        case 0xc0: cmp(y, im()); break; case 0xc4: cmp(y, rd(zp())); break; case 0xcc: cmp(y, rd(ab(0))); break;
        case 0xe0: cmp(x, im()); break; case 0xe4: cmp(x, rd(zp())); break; case 0xec: cmp(x, rd(ab(0))); break;
        case 0xe8: nz(++x); break; case 0xc8: nz(++y); break; case 0xca: nz(--x); break; case 0x88: nz(--y); break;
        case 0xaa: nz(x = a); break; case 0x8a: nz(a = x); break; case 0xa8: nz(y = a); break; case 0x98: nz(a = y); break; case 0xba: nz(x = s); break; case 0x9a: s = x; break;
        case 0x02: std::swap(x, y); cyc = 3; break; case 0x22: std::swap(a, x); cyc = 3; break; case 0x42: std::swap(a, y); cyc = 3; break;
        case 0x62: a = 0; break; case 0x82: x = 0; break; case 0xc2: y = 0; break;
        case 0x18: c = 0; break; case 0x38: c = 1; break; case 0x58: i = 0; break; case 0x78: i = 1; break; case 0xb8: v = 0; break; case 0xd8: d = 0; break; case 0xf8: d = 1; break;
        case 0xf4: tf = 1; break; case 0x54: fast = 0; cyc = 3; break; case 0xd4: fast = 1; cyc = 3; break;
        case 0x00: pc++; intr(0xfff6, true); break;
        case 0x20: e = im16(); pc--; push(pc >> 8); push(pc); pc = e; cyc = 7; break;
        case 0x44: { int8_t r = rd(pc); push(pc >> 8); push(pc); pc += 1 + r; cyc = 8; break; }
        case 0x40: setp(pull()); q = pull(); pc = q | pull() << 8; cyc = 7; break;
        case 0x60: q = pull(); pc = (q | pull() << 8) + 1; cyc = 7; break;
        case 0x80: br(true); break; case 0x4c: pc = im16(); cyc = 4; break;
        case 0x6c: e = im16(); pc = rd(e) | rd(e + 1) << 8; cyc = 7; break;
        case 0x7c: e = im16() + x; pc = rd(e) | rd(e + 1) << 8; cyc = 7; break;
        case 0x08: push(p(true)); cyc = 3; break; case 0x48: push(a); cyc = 3; break; case 0x5a: push(y); cyc = 3; break; case 0xda: push(x); cyc = 3; break;
        case 0x28: setp(pull()); cyc = 4; break; case 0x68: nz(a = pull()); cyc = 4; break; case 0x7a: nz(y = pull()); cyc = 4; break; case 0xfa: nz(x = pull()); cyc = 4; break;
        case 0x03: wrp(0x1fe000, im()); cyc = 4; break; case 0x13: wrp(0x1fe002, im()); cyc = 4; break; case 0x23: wrp(0x1fe003, im()); cyc = 4; break;
        case 0x53: q = im(); for (int j = 0; j < 8; j++) if (q >> j & 1) m[j] = a; cyc = 5; break;
        case 0x43: q = im(); o = 0; for (int j = 0; j < 8; j++) if (q >> j & 1) o |= m[j]; a = o; cyc = 4; break;
        case 0x83: q = im(); bit(q, rd(zp())); cyc = 7; break; case 0xa3: q = im(); bit(q, rd(zpx(x))); cyc = 7; break;
        case 0x93: q = im(); bit(q, rd(ab(0))); cyc = 8; break; case 0xb3: q = im(); bit(q, rd(ab(x))); cyc = 8; break;
        case 0x73: case 0xc3: case 0xd3: case 0xe3: case 0xf3: {
            u16 sr = im16(), de = im16(), n_ = im16(); int l = n_ ? n_ : 65536;
            push(y); push(a); push(x);
            for (int j = 0; j < l; j++) {
                u16 s1 = sr, d1 = de;
                switch (hi) { case 7: s1 += j; d1 += j; break; case 12: s1 -= j; d1 -= j; break; case 13: s1 += j; break; case 14: s1 += j; d1 += j & 1; break; default: s1 += j & 1; d1 += j; }
                wr(d1, rd(s1)); }
            x = pull(); a = pull(); y = pull(); cyc = 17 + 6 * l; break; }
        default: break; }
    }
};

int main(int argc, char **argv)
{
    t = new Vhuc6280; t->rst = 1; t->ce = 0; t->irq1 = t->irq2 = t->tiq = 0;
    if (argc > 1) {
        FILE *f = fopen(argv[1], "rb"); if (!f || fread(mem, 1, 65536, f) != 65536) return puts("no file"), 1;
        klaus = true; mem[0xfff6] = mem[0xfffe]; mem[0xfff7] = mem[0xffff]; mem[0xfffe] = 0; mem[0xffff] = 4;
        for (int j = 0; j < 8; j++) R(mpr)[j] = j;
        reset(); for (int j = 0; j < 8; j++) R(mpr)[j] = j;
        uint32_t last = 0x10000; long n = 0;
        for (;; n++) if (cycle()) { if (R(irq)) continue; uint32_t p = R(pc); if (p == last) break; last = p; }
        printf("functional test: stopped at %04x after %ld cycles: %s\n", last, n, last == 0x3469 ? "passed" : "FAILED");
        return last != 0x3469;
    }
    int part = getenv("PART") ? atoi(getenv("PART")) : -1;     // one sixteenth of the opcodes
    std::mt19937 g(1 + part); auto rn = [&] { return u8(g() >> 7); };
    int bad = 0, badop[256] = {}; long total = 0; int per = getenv("PER") ? atoi(getenv("PER")) : 3000;
    reset(); while (!cycle()); 
    for (int op = 0; op < 256; op++) if (part < 0 || op % 16 == part) for (int k = 0; k < per; k++) {
        Cpu c; c.a = rn(); c.x = rn(); c.y = rn(); c.s = rn(); c.pc = rn() << 8 | rn(); c.setp(rn());
        if (k & 1) c.tf = 0; if (k & 2) c.d = 0;
        c.fast = rn() & 1; for (auto &q : c.m) q = rn();
        // Fresh bytes where the instruction can look: at the program, zero page, stack
        for (int j = 0; j < 8; j++) mem[c.ph(c.pc + j)] = rn();
        for (int j = 0; j < 256; j++) { mem[c.ph(0x2000 + j)] = rn(); mem[c.ph(0x2100 + j)] = rn(); }
        if (k % 5 == 0) mem[c.ph(0x2000 + c.x)] = rn() & 1 ? 0xff : 0;
        mem[c.ph(c.pc)] = op;
        bool blk = op == 0x73 || op == 0xc3 || op == 0xd3 || op == 0xe3 || op == 0xf3;
        if (blk) { if (k > 300) break; mem[c.ph(c.pc + 6)] = 0; if (k == 7) mem[c.ph(c.pc + 5)] = 0; else mem[c.ph(c.pc + 5)] = 1 + rn() % 40; }
        // Interrupt afterwards? The lines are raised before the last cycle
        int irq = k % 7 == 0 ? 1 + rn() % 7 : 0;
        R(ra) = c.a; R(rx) = c.x; R(ry) = c.y; R(rs) = c.s; R(pc) = c.pc; R(n) = c.n; R(v) = c.v; R(t) = c.tf; R(dm) = c.d; R(i) = c.i; R(z) = c.z; R(c) = c.c; R(fast) = c.fast;
        for (int j = 0; j < 8; j++) R(mpr)[j] = c.m[j];
        R(irq) = 0; R(doit) = 0; R(st) = 0; R(k) = 0; t->eval();
        t->irq1 = irq & 1; t->irq2 = irq >> 1 & 1; t->tiq = irq >> 2 & 1;
        Cpu before = c; bool iold = c.i; c.step(); std::vector<W> w; int n = 0;
        do { n++; if (!R(irq)) {} } while (!cycle(&w) && n < 500000);
        if (op == 0x40 || op == 0x00) iold = c.i;
        int cy = c.cyc; bool wantirq = irq && !iold; bool gotirq = R(irq);
        clk(); clk();                       // the arithmetic
        auto same = [&] { bool ok = R(ra) == c.a && R(rx) == c.x && R(ry) == c.y && R(rs) == c.s && R(pc) == c.pc && R(n) == c.n && R(v) == c.v && R(t) == c.tf && R(dm) == c.d && R(i) == c.i && R(z) == c.z && R(c) == c.c && R(fast) == c.fast;
            for (int j = 0; j < 8; j++) ok &= R(mpr)[j] == c.m[j]; return ok; };
        bool ok = same() && n == cy && w == c.w && gotirq == wantirq;
        if (ok && wantirq) {
            c.w.clear(); c.over.clear(); c.tn = c.tf; c.tf = 0; c.intr(irq & 4 ? 0xfffa : irq & 1 ? 0xfff8 : 0xfff6, false);
            w.clear(); n = 0; do n++; while (!cycle(&w) && n < 100);
            cy = c.cyc; clk(); clk(); ok = same() && n == cy && w == c.w; }
        t->irq1 = t->irq2 = t->tiq = 0; total++;
        if (!ok) { bad++; if (!badop[op]++ && bad < 4000) {
            printf("%02x: %d cycles for %d, %zu writes for %zu, irq %d for %d (T %d D %d)\n", op, n, cy, w.size(), c.w.size(), gotirq, wantirq, before.tf, before.d);
            for (size_t j = 0; j < w.size() && j < c.w.size(); j++) if (!(w[j] == c.w[j])) { printf("   write %zu: %06x %02x for %06x %02x\n", j, w[j].a, w[j].d, c.w[j].a, c.w[j].d); break; }
            printf("   is     A %02x X %02x Y %02x S %02x PC %04x NVTDIZC %d%d%d%d%d%d%d\n   should A %02x X %02x Y %02x S %02x PC %04x NVTDIZC %d%d%d%d%d%d%d\n", R(ra), R(rx), R(ry), R(rs), R(pc), R(n), R(v), R(t), R(dm), R(i), R(z), R(c), c.a, c.x, c.y, c.s, c.pc, c.n, c.v, c.tf, c.d, c.i, c.z, c.c); } }
    }
    printf("%ld instructions, %d wrong\n", total, bad);
    return bad != 0;
}
