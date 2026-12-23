// Writes random text through the serial line, compares a whole frame with
// what the font says, and checks the frames that come back.
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <fstream>
#include <random>
#include <vector>
#include "Vtb_top.h"
#include "verilated.h"

static Vtb_top t;
static std::mt19937 rnd(1);
static int bad;
static std::vector<uint8_t> got; // bytes from txd
static double bit_len = 25.2;    // the BL616's: 1 MHz against our 1.008
static std::deque<uint8_t> out;
static double tx_at = 0;
static int tx_bit = -1;
static int rx_t = -1, rx_n;
static uint8_t rx_b;
static long now;

static void expect(bool ok, const char *what) { if (!ok && bad++ < 10) printf("FAILED: %s at %ld\n", what, now); }

static void clk()
{
    if (tx_bit < 0 && !out.empty()) { tx_bit = 0; tx_at = now; }
    if (tx_bit >= 0 && now >= tx_at + bit_len) {
        tx_at += bit_len;
        if (++tx_bit == 10) { out.pop_front(); tx_bit = out.empty() ? -1 : 0; }
    }
    t.rxd = tx_bit < 0 || tx_bit == 9 ? 1 : tx_bit == 0 ? 0 : out.front() >> (tx_bit - 1) & 1;
    t.clk = 0; t.eval(); t.clk = 1; t.eval(); now++;
    if (rx_t < 0) { if (!t.txd) { rx_t = 37; rx_n = 0; } }
    else if (--rx_t == 0) {
        if (rx_n == 8) { expect(t.txd, "stop bit"); got.push_back(rx_b); rx_t = -1; }
        else { rx_b = rx_b >> 1 | t.txd << 7; rx_n++; rx_t = 25; }
    }
}

int main()
{
    std::vector<int> font, screen;
    for (auto [v, f] : {std::pair{&font, "rtl/font.hex"}, {&screen, "rtl/screen.hex"}}) {
        std::ifstream s(f);
        for (int x; s >> std::hex >> x;) v->push_back(x);
    }
    const int pal[16] = {0x10141c, 0x1c2431, 0x2f6fd0, 0x5a6578, 0xa03030, 0x7fd08a, 0xf0b050, 0xc4ccd8, 0x8a94a6, 0x7fb2ff,
                         0xffffff, 0xffffff, 0xffffff, 0xffffff, 0xffffff, 0xffffff};
    t.rst = 1; t.rxd = 1;
    for (int i = 0; i < 20; i++) clk();
    t.rst = 0;

    for (int round = 0; round < 3; round++) {
        if (round) {
            int cur = -1, attr = 7;
            if (round == 2) { out.push_back(1); out.push_back(0); out.push_back(0); } // left unfinished, ended
            else out.push_back(0);
            for (int i = 0; i < 400; i++) {
                int r = rnd() % 30, c = rnd() % 80;
                if (cur < 0 || rnd() % 2) { cur = r * 80 + c; out.insert(out.end(), {1, (uint8_t)r, (uint8_t)c}); }
                if (rnd() % 2) { attr = rnd() & 0xff; }
                out.insert(out.end(), {2, (uint8_t)attr});
                for (int n = rnd() % 20; n && cur < 2400; n--) {
                    uint8_t ch = rnd() % 224 + 32;
                    out.push_back(ch); screen[cur++] = attr << 8 | ch;
                }
                if (cur >= 2400) cur = -1;
            }
        }
        while (!out.empty()) clk();
        while (!t.vs) clk();
        while (t.vs) clk();
        // the first line after vs starts 33 lines later: wait for the picture
        int hs = 0, len = 0;
        for (int y = 0; y < 480; y++) {
            while (t.blank) clk();
            for (int x = 0; x < 640; x++, clk()) {
                int cell = screen[y / 16 * 80 + x / 8];
                int on = font[(cell & 0xff) * 16 + y % 16] >> (7 - x % 8) & 1;
                expect(!t.blank && (int)t.rgb == pal[on ? cell >> 8 & 15 : cell >> 12], "pixel");
            }
            expect(t.blank, "line end");
        }
        long a = now;
        while (!t.vs) { hs += t.hs; len++; clk(); }
        expect(len > 0 && a > 0 && hs % 96 == 0, "sync");
        while (t.vs) clk();
        a = now;
        while (!t.vs) clk();
        while (t.vs) clk();
        expect(now - a == 800 * 525, "frame length");
    }

    // reports, some of them closer together than a frame takes
    got.clear(); while (rx_t >= 0) clk();
    got.clear();
    std::vector<uint8_t> last; int n = 0, reports = 0, beats = 0;
    for (int i = 0; i < 200; i++) {
        uint64_t r = ((uint64_t)rnd() << 32 | rnd()) & 0xffffffffffffull;
        t.rpt = r; t.rpt_port = rnd() & 1; t.typ = rnd() & 15; t.btn = rnd() & 3; t.rpt_valid = 0;
        for (int k = 0; k < 2600; k++) clk(); // whatever was going out
        t.rpt_valid = 1; clk(); t.rpt_valid = 0; t.rpt = 0;
        for (int k = 0; k < 5200; k++) clk();
        for (; n + 9 <= (int)got.size(); n += 9) {
            uint8_t s = 0; for (int k = 0; k < 8; k++) s += got[n + k];
            expect(got[n] == 0xa5 && s == got[n + 8], "frame");
            if (!(got[n + 1] & 0x80)) { beats++; continue; }
            reports++;
            uint64_t g = 0; for (int k = 0; k < 6; k++) g |= (uint64_t)got[n + 2 + k] << 8 * k;
            expect(g == r && (got[n + 1] & 0x7f) == (t.rpt_port << 6 | t.btn << 4 | t.typ), "report");
        }
    }
    expect(reports == 200 && beats > 20, "how many");
    printf("%s: 3 screens, %d reports, %d heartbeats\n", bad ? "FAILED" : "pass", reports, beats);
    return bad != 0;
}
