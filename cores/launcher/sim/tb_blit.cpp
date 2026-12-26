// Random rectangles through blit.sv and through blit_model.h: tb [SEED [N]]
#include "Vtb_blit.h"
#include "blit_model.h"
#include "sdram.h"
#include "verilated.h"
#include <cstring>
#include <random>

static Vtb_blit top;
static Sdram ram;
static long clocks, load_every = 3024;   // the picture's 5 blocks a line (31.5 us)

static void tick() {   // one of clk's: two of sys_clk's
    for (int k = 0; k < 2; k++) {
        top.dma_start = load_every && clocks / 2 % load_every < 1;
        top.sys_clk = 1; top.clk = k == 0; top.eval();
        top.dq_q0 = ram.clock(top.cmd, top.addr, top.ba, top.dq_out, top.dq_oe, top.dqm);
        top.eval();
        top.sys_clk = 0; if (k) top.clk = 0; top.eval();
        clocks++;
    }
}
static void put(int sel, uint32_t v) {
    while (top.full) tick();
    top.we = 1; top.sel = sel; top.wdata = v; tick(); top.we = 0;
}
static long drain() { long c = clocks; while (top.busy) tick(); return (clocks - c) / 2; }

int main(int argc, char **argv) {
    std::mt19937 g(argc > 1 ? atoi(argv[1]) : 1);
    auto r = [&](int a, int b) { return a + (int)(g() % (unsigned)(b - a + 1)); };
    int n = argc > 2 ? atoi(argv[2]) : 3000;
    for (auto &w : ram.mem) w = g();
    top.rst = 1; for (int i = 0; i < 20; i++) tick(); top.rst = 0;
    while (!top.init_done) tick();
    for (int i = 0; i < 40; i++) tick();
    std::vector<uint32_t> ref = ram.mem;
    blit_model_t m = {};
    static const char *names[] = {"solid", "RGB565", "A8", "ARGB4444"};
    long bad = 0;
    for (int batch = 0; batch < n / 50 && !bad; batch++) {
        for (int i = 0; i < 50; i++) {
            // Sources in the upper half, destinations in the lower: small strides, so rows share lines
            int kind = r(0, 3), w = r(0, 9) ? r(1, 90) : r(0, 700), h = r(0, 20) ? r(1, 12) : 0;
            uint32_t c[5];
            c[0] = 0x400000 + (r(0, 0x3f0000) & (kind == 2 ? ~0 : ~1));
            c[1] = (r(0, 3) ? 2 * w + 2 * r(0, 40) : 1280) & 0xffff;
            c[1] |= (uint32_t)(r(0, 1) ? 2 * r(-400, 400) : 2 * w) << 16;
            c[2] = (g() & 0xffff) | (r(0, 1) ? 256 : r(0, 256)) << 16;
            c[3] = 0x10000 + (r(0, 0x3e0000) & ~1);
            c[4] = w | h << 16 | (uint32_t)kind << 29;
            for (int k = 0; k < 5; k++)
                if (k == 4 || r(0, 3) || !batch) { put(k, c[k]); blit_model(&m, (uint8_t *)ref.data(), k, c[k]); }
        }
        drain();
        // (kept registers may lead anywhere; only what the model wrote counts)
        for (size_t i = 0; i < ref.size() && bad < 5; i++)
            if (ref[i] != ram.mem[i]) { printf("batch %d: %06zx is %08x, not %08x\n", batch, 4 * i, ram.mem[i], ref[i]); bad++; }
    }
    printf("%d rectangles, %ld wrong, %ld complaints\n", n, bad, ram.errors);
    // Speed: a whole screen, with the picture's fetching
    for (int k = 0; k < 6; k++) {
        static const struct { int kind, alpha; const char *s; } t[] = {{0, 256, "opaque"}, {0, 128, "blended"}, {1, 256, "opaque"}, {1, 128, "blended"}, {2, 256, ""}, {3, 256, ""}};
        put(0, 0x400000); put(1, 1280 | (t[k].kind == 2 ? 640 : 1280) << 16); put(2, 0xffff | t[k].alpha << 16); put(3, 0);
        put(4, 640 | 480 << 16 | (uint32_t)t[k].kind << 29);
        long c = drain();
        printf("  640 x 480 %s %s: %.1f ms, %.1f Mpixels/s\n", names[t[k].kind], t[k].s, c / 48e3, 640 * 480 * 48.0 / c);
    }
    return bad || ram.errors;
}
