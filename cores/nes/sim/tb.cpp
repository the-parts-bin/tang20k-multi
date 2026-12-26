// nes_sys with a game on the SD card model: tb GAME.nes MS OUT.ppm [MODE] [KEY MS]...
// MODE: bad (header), short (file); save, scratch (sim/mksave.py's cartridges,
// built with LAUNCH_SAVE), nocard (the card is away for the first save), flush
// Checks the video signal's form, that the game comes up, and writes the last
// frame. KEY (a USB usage, hex) is pressed at MS for 100 ms, through the
// serial port as tools/remote does it.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <map>
#include <set>
#include <string>
#include <vector>
#include "Vnes_sys.h"
#include "verilated.h"
static uint64_t now = 0;                // (what models.h expects: clocks of CLK_HZ)
static constexpr double CLK_HZ = 21.6e6;
#include <fcntl.h>
#include <termios.h>
#include <unistd.h>
#include "models.h"

static Vnes_sys *d;
static int bad;
static void expect(bool ok, const char *what) { if (!ok && bad++ < 10) printf("FAILED: %s at %.3f ms\n", what, now / CLK_HZ * 1e3); }
struct Pins { uint8_t sdc_clk, sdc_cs_n, sdc_mosi, sdc_miso; };

int main(int argc, char **argv)
{
    std::ifstream f(argv[1], std::ios::binary);
    std::vector<uint8_t> game((std::istreambuf_iterator<char>(f)), {});
    double ms = atof(argv[2]);
    std::string mode;
    std::vector<std::pair<int, double>> keys;
    for (int i = 4; i < argc; i++)
        if (argv[i][0] >= 'a' && strlen(argv[i]) > 2) mode = argv[i];
        else { keys.push_back({strtol(argv[i], 0, 16), atof(argv[i + 1])}); i++; }
    if (mode == "bad") game[0] ^= 1;
    static SdCard card;
    card.image.assign(size_t(16384) * 512, 0x55);
    memcpy(&card.image[size_t(IMG_BASE) * 512], game.data(), game.size());

#ifdef SAVE_BASE
    bool saves = mode == "save" || mode == "scratch" || mode == "nocard" || mode == "flush";
    std::vector<uint8_t> want(card.image.begin(), card.image.end());
    uint8_t *sv = &card.image[size_t(SAVE_BASE) * 512];
    for (int i = 0; i < 8192; i++) sv[i] = i * 7 + (i >> 8) * 3 + 1;
    std::copy(sv, sv + 8192, &want[size_t(SAVE_BASE) * 512]);
    uint64_t blocks_at_flush = 0;
#endif
    d = new Vnes_sys;
    d->rst = d->px_rst = 1; d->sd_miso = 1; d->uart_rx = 1; d->reset_btn = d->flush = 0;
    const uint64_t half_n = 23148, half_p = 19841; // ps
    uint64_t tn = half_n, tp = half_p, end = uint64_t(ms * 1e9);
    std::vector<uint8_t> uart; size_t ub = 0; double ut = 0;
    std::vector<uint32_t> pic(640 * 480), last;
    long x = 0, line = 0, lines = 0, h = 0, frames = 0, hs_run = 0, aud = 0, short_frames = 0;
    int vs_d = 0, hs_d = 0, bl_d = 1; long px_line = 0;
    std::map<long, long> totals; std::set<uint32_t> colours;
    double run_at = -1, fault_at = -1; long px_n = 0; int amin = 40000, amax = -40000;
    size_t k = 0; bool up = false;
    while (std::min(tn, tp) < end) {
        if (tn <= tp) {
            d->clk = d->fclk = !d->clk; tn += half_n;
            d->eval();
            if (d->clk) {
                now++;
                if (now == 200) d->rst = 0;
                Pins p{d->sd_clk, d->sd_cs_n, d->sd_mosi, d->sd_miso};
                card.step(&p); d->sd_miso = p.sdc_miso;
                double t = now / CLK_HZ * 1e3;
                if (d->running && run_at < 0) run_at = t;
                if (d->fault && fault_at < 0) fault_at = t;
#ifdef SAVE_BASE
                if (mode == "nocard" && run_at > 0) card.present = t < run_at + 1 || t > run_at + 20;
                if (mode == "flush" && run_at > 0 && !d->flush && t > run_at + 4) { d->flush = 1; blocks_at_flush = card.wr_blocks; }
#endif
                if (k < keys.size() && t >= keys[k].second + (up ? 100 : 0) && ub == uart.size()) {
                    uint8_t r[8] = {0xf5, 'K', 0, 0, uint8_t(up ? 0 : keys[k].first), 0, 0, 0};
                    uart.assign(r, r + 8); ub = 0; ut = now;
                    if (up) k++;
                    up = !up;
                }
                if (ub < uart.size()) {
                    int bit = (now - ut) / (CLK_HZ / 115200);
                    if (bit >= 11) { ub++; ut = now; d->uart_rx = 1; }
                    else d->uart_rx = bit == 0 ? 0 : bit <= 8 ? uart[ub] >> (bit - 1) & 1 : 1;
                }
            }
            continue;
        }
        d->px = !d->px; tp += half_p;
        d->eval();
        if (!d->px) continue;
        if (++px_n == 100) d->px_rst = 0;
        if (px_n < 3000) continue;
        if (d->aud_valid) { aud++; int a = (int16_t)d->aud; if (run_at >= 0) { amin = std::min(amin, a); amax = std::max(amax, a); } }
        h++;
        if (d->hs && !hs_d) { if (lines++ > 1) expect(h == 800, "a line of 800"); h = 0; }
        if (d->hs) hs_run++;
        else { if (hs_d && lines > 2) expect(hs_run == 96, "hsync"); hs_run = 0; }
        if (!d->blank) {
            if (line < 480 && x < 640) pic[line * 640 + x] = d->rgb;
            x++;
        } else if (!bl_d) { expect(frames == 0 || x == 640, "640 pixels"); x = 0; line++; }
        if (d->vs && !vs_d) {
            if (frames > 1) { totals[lines]++; if (line != 480) short_frames++; }
            if (line == 480) last = pic;
            frames++; line = 0; lines = 0;
        }
        vs_d = d->vs; hs_d = d->hs; bl_d = d->blank;
    }
    for (auto c : last) colours.insert(c);
    printf("%s%s: %.0f ms, %ld frames (", argv[1], mode.empty() ? "" : (" " + mode).c_str(), ms, frames);
    for (auto [n, c] : totals) printf(" %ld lines: %ld", n, c);
    printf(" ), running at %.1f, fault at %.1f ms, %zu colours, sound %ld samples %d..%d, sd errors %lu\n", run_at, fault_at,
           colours.size(), aud, amin, amax, card.errors);
    expect(short_frames <= 1, "480 lines but once");
    expect(labs(aud - long(ms * 48)) < 20, "48 kHz");
    expect(card.errors == 0 || mode == "nocard", "the card");
#ifdef SAVE_BASE
    if (saves) {
        uint8_t *w = &want[size_t(SAVE_BASE) * 512];
        uint8_t n = ++w[0];
        w[0x1fff] = n ^ 0xff;
        w[0x1101]++;
        for (int x = 0; x < 256; x++) w[0x1ff + x] = x ^ n;
        if (mode == "scratch") { expect(w[0x1000] != sv[0x1000], "the scratch byte"); w[0x1000] = sv[0x1000]; }
        long wrong = 0;
        for (size_t i = 0; i < want.size(); i++) if (want[i] != card.image[i] && wrong++ < 5) printf("block %zu byte %zu: %02x, not %02x\n", i / 512, i % 512, card.image[i], want[i]);
        expect(!wrong, "the card's contents");
        printf("%lu sectors written\n", card.wr_blocks);
        // sectors 0, 1, 8 (7000-71ff) and 15; what is written again and again: once each pass
        if (mode == "scratch") expect(card.wr_blocks > 5 && card.wr_blocks < 4 + (ms - run_at) / 10 + 2, "written often enough, and not too often");
        else expect(card.wr_blocks == 4, "only what differs");
        if (mode == "flush") expect(blocks_at_flush == 0, "nothing before the button");
        expect(run_at > 0 && fault_at < 0, "it runs");
    } else
#endif
    if (mode.empty()) expect(run_at > 0 && fault_at < 0 && colours.size() > 2, "it runs");
    else expect(run_at < 0 && fault_at > 0 && colours == std::set<uint32_t>{0x601010}, "a fault");
    FILE *o = fopen(argv[3], "wb");
    fprintf(o, "P6 640 480 255\n");
    for (auto c : last) { uint8_t b[3] = {uint8_t(c >> 16), uint8_t(c >> 8), uint8_t(c)}; fwrite(b, 1, 3, o); }
    fclose(o);
    puts(bad ? "FAILED" : "pass");
    return bad != 0;
}
