// rtl/usb_fs/usb_ports.sv with stand-ins for its two hosts, and the NES's pads.sv behind it
#include "Vtb_usb_ports.h"
#include "Vtb_usb_ports___024root.h"
#include <cstdio>
#include <vector>
typedef unsigned long long u64;
static Vtb_usb_ports t;
static double now, next48, nextc;
struct rep { double at; int port, typ; u64 r; };
static std::vector<rep> got;
static int bad;
static void run(double us) {
    for (double end = now + us; now < end;) {
        now = next48 < nextc ? next48 : nextc;
        if (now == next48) { t.clk48 = !t.clk48; next48 += 0.5 / 48; }
        if (now == nextc) { t.clk = !t.clk; nextc += 0.5 / 21.6; if (t.clk) { t.eval(); if (t.rpt_valid) got.push_back({now, t.rpt_port, t.typ, t.rpt}); } }
        t.eval();
    }
}
#define H(p, x) (*(p ? &t.rootp->tb_usb_ports__DOT__u__DOT__port__BRA__1__KET____DOT__host__DOT__##x \
                     : &t.rootp->tb_usb_ports__DOT__u__DOT__port__BRA__0__KET____DOT__host__DOT__##x))
static void pulse(int p, bool kbd) {
    while (t.clk48) run(0.005);
    (kbd ? H(p, kbd_report) : H(p, pad_report)) = 1;
    while (!t.clk48) run(0.005);
    while (t.clk48) run(0.005);
    (kbd ? H(p, kbd_report) : H(p, pad_report)) = 0;
}
static void pad(int p, int type, int d, int b, int x, int y) {
    H(p, dev_connected) = 1; H(p, dev_type) = type;
    H(p, pad_dpad) = d; H(p, pad_btns) = b; H(p, pad_lx) = x; H(p, pad_ly) = y;
    pulse(p, false);
}
static void is(const char *what, u64 a, u64 b) {
    if (a != b) { printf("FAIL %s: %llx, not %llx\n", what, a, b); bad++; }
}
int main() {
    t.rst = 1; run(5); t.rst = 0; run(500);
    is("nothing there", t.typ, 0); is("no reports", got.size(), 0);
    enum { A = 1, B = 2, SEL = 4, START = 8, UP = 16, DOWN = 32, LEFT = 64, RIGHT = 128 };
    struct { int type, d, b, x, y, nes; } c[] = {
        {4, 0, 0, 0, 0, 0}, {4, 8, 0, 0, 0, UP}, {4, 4, 0, 0, 0, DOWN}, {4, 2, 0, 0, 0, LEFT}, {4, 1, 0, 0, 0, RIGHT},
        {4, 9, 0, 0, 0, UP | RIGHT}, {4, 0, 1 << 1, 0, 0, A}, {4, 0, 1 << 2, 0, 0, B}, {4, 0, 1 << 3, 0, 0, B},
        {4, 0, 1 << 4, 0, 0, A}, {4, 0, 1 << 7, 0, 0, SEL}, {4, 0, 1 << 8, 0, 0, START}, {4, 0, 1 << 1 | 1 << 3, 0, 0, A | B},
        {4, 0, 1 | 1 << 5 | 1 << 6 | 1 << 9 | 3 << 10, 0, 0, 0},
        {4, 0, 0, 0, 127, UP}, {4, 0, 0, 0, -128, DOWN}, {4, 0, 0, -128, 0, LEFT}, {4, 0, 0, 127, 0, RIGHT}, {4, 0, 0, 40, -40, 0},
        {3, 0, 0, 0, 127, DOWN}, {3, 0, 0, 0, -128, UP}, {3, 8, 0, 0, -128, UP},
        {3, 0, 1, 0, 0, A}, {3, 0, 2, 0, 0, A}, {3, 0, 4, 0, 0, B}, {3, 0, 8, 0, 0, B}, {3, 0, 1 << 8, 0, 0, SEL}, {3, 0, 1 << 9, 0, 0, START},
    };
    int n = 0;
    for (auto &k : c) {
        pad(0, k.type, k.d, k.b, k.x, k.y); run(500);
        char w[32]; sprintf(w, "pad case %d", n++);
        is(w, t.pad1, k.nes); is(w, t.pad2, 0); is("type", t.typ, 3);
    }
    pad(0, 4, 0, 0, 0, 0); run(500);
    // again by itself, about every 11 ms
    got.clear(); run(60000);
    is("again", got.size() >= 4 && got.size() <= 7, 1);
    // both at once: neither lost
    got.clear(); H(1, dev_connected) = 1;
    pad(0, 4, 8, 0, 0, 0); pad(1, 4, 4, 0, 0, 0); run(700);
    is("both", got.size(), 2); is("types", t.typ, 0xf); is("player 1", t.pad1, UP); is("player 2", t.pad2, DOWN);
    is("apart", got.size() == 2 && got[1].at - got[0].at > 100, 1);
    // a pad that goes
    H(1, dev_connected) = 0; pad(1, 0, 0, 0, 0, 0); H(1, dev_connected) = 0; run(700);
    is("one gone", t.typ, 3); is("its buttons", t.pad2, 0);
    // a keyboard: each report, the keys in place, and not again by itself
    H(1, dev_connected) = 1; H(1, dev_type) = 1; H(1, kbd_modifiers) = 0x20; H(1, kbd_key1) = 0x52;
    H(1, dev_connected) = 1; run(1); got.clear(); pulse(1, true); run(400);
    u64 kr = 0; int kn = 0;
    for (auto &g : got) if (g.port == 1) { kr = g.r; kn++; is("kbd type", g.typ >> 2, 1); }
    is("kbd", kr, 0x00040302520020ull); is("kbd once", kn, 1);
    got.clear(); run(30000); kn = 0; for (auto &g : got) kn += g.port;
    is("kbd again", kn, 0);
    printf(bad ? "%d wrong\n" : "PASS usb_ports\n", bad);
    return bad != 0;
}
