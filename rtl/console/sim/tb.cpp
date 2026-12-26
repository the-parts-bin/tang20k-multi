// A console's core (its tb.sv) with a game on the SD card model:
//   tb GAME MS OUT.ppm [bad] [save FILE [nocard]] [flush AT] [KEY MS[:LONG]]... [wav FILE] [all] [slow] [card] [last] [disk FILE]
// save: FILE is what the card has for the cartridge's RAM, and is written back
// at the end (nocard: the card is away for a while once the game runs). flush: button S2 at AT.
// Of a game only the first and last few KB come from the card, the rest is in the SDRAM
// already (slow: all of it does). card: no launch parameters, so the core gets the whole card.
// Checks the video signal's form, what the machine reads and the SDRAM's rules, and
// writes the frame with the most colours (last: the last one; all: every eighth one too, OUT.ppm.N) and
// the sound; FILE is what became of the game, if the machine may write to it. KEY (a USB usage, hex; 100 more for Ctrl, 200 for Shift, 400 for Alt) is pressed at MS for 100 ms or LONG through the
// serial port, as tools/remote does it.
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
#include "Vtb.h"
#include "Vtb___024root.h"
#include "verilated.h"
static uint64_t now = 0;                // (what models.h expects: clocks of CLK_HZ)
#include <fcntl.h>
#include <termios.h>
#include <unistd.h>
#include "models.h"
static constexpr uint32_t IMG_BASE = 5003;
#ifdef BIG_ENDIAN_16                    // the SDRAM's words, for a 68000
static constexpr size_t LANE = 1;
#else
static constexpr size_t LANE = 0;
#endif
// The size's address mask, for the machines that keep one.
template <class T> static void set_mask(T *top, size_t n) {
    if constexpr (requires { top->tb__DOT__sys__DOT__mask; })
        for (uint32_t b = 1; b < n; b <<= 1) top->tb__DOT__sys__DOT__mask |= b;
}

static Vtb *d;
static int bad;
static void expect(bool ok, const char *what) { if (!ok && bad++ < 10) printf("FAILED: %s at %.3f ms\n", what, now / CLK_HZ * 1e3); }
struct Pins { uint8_t sdc_clk, sdc_cs_n, sdc_mosi, sdc_miso; };
struct Key { int usage; double at, len; };
static std::vector<uint8_t> load(const char *name)
{
    std::ifstream f(name, std::ios::binary);
    return {std::istreambuf_iterator<char>(f), {}};
}
static void ppm(const std::string &name, const std::vector<uint32_t> &pic)
{
    FILE *o = fopen(name.c_str(), "wb");
    fprintf(o, "P6 640 480 255\n");
    for (auto c : pic) { uint8_t b[3] = {uint8_t(c >> 16), uint8_t(c >> 8), uint8_t(c)}; fwrite(b, 1, 3, o); }
    fclose(o);
}

int main(int argc, char **argv)
{
    auto game = load(argv[1]);
    if (game.empty()) { printf("%s: nothing there\n", argv[1]); return 1; }
    double ms = atof(argv[2]), flush_at = 1e9;
    std::string wav, save, disk;
    bool broken = false, nocard = false, all = false, slow = false, whole = false, newest = false;
    std::vector<Key> keys;
    std::vector<const char *> plus = {"tb"};    // +NAME=VALUE: for the core's tb.sv
    for (int i = 4; i < argc; i++)
        if (!strcmp(argv[i], "wav")) wav = argv[++i];
        else if (!strcmp(argv[i], "save")) save = argv[++i];
        else if (!strcmp(argv[i], "flush")) flush_at = atof(argv[++i]);
        else if (!strcmp(argv[i], "bad")) broken = true;
        else if (!strcmp(argv[i], "nocard")) nocard = true;
        else if (!strcmp(argv[i], "all")) all = true;
        else if (!strcmp(argv[i], "slow")) slow = true;
        else if (!strcmp(argv[i], "card")) whole = true;
        else if (!strcmp(argv[i], "last")) newest = true;
        else if (!strcmp(argv[i], "disk")) disk = argv[++i];
        else if (argv[i][0] == '+') plus.push_back(argv[i]);
        else {
            const char *l = strchr(argv[i + 1], ':');
            keys.push_back({int(strtol(argv[i], 0, 16)), atof(argv[i + 1]), l ? atof(l + 1) : 100});
            i++;
        }
    if (broken) game.resize(BAD_SIZE);
#ifdef WHOLE_FILE
    size_t skip = 0;
    slow = true;                        // (its core looks at all of the file)
#else
    size_t skip = (game.size() + 511) / 512 % 2 * 512;
#endif
    if (game.size() <= skip) skip = 0;
    uint32_t sectors = (game.size() + 511) / 512;
    auto saved = save.empty() ? std::vector<uint8_t>() : load(save.c_str());
    if (!save.empty()) saved.resize(SAVE_SECTORS * 512);
    uint32_t save_base = save.empty() ? 0 : IMG_BASE + sectors + 7;
    std::string a1 = "+launch_base=" + std::to_string(IMG_BASE), a2 = "+launch_size=" + std::to_string(sectors),
                a3 = "+launch_save=" + std::to_string(save_base);
    if (!whole) plus.insert(plus.end(), {a1.c_str(), a2.c_str(), a3.c_str()});
    Verilated::commandArgs(int(plus.size()), plus.data());
    static SdCard card;
    card.image.assign((size_t(IMG_BASE) + sectors + SAVE_SECTORS + (whole ? 16384 : 64)) * 512, 0x55);
    memcpy(&card.image[size_t(IMG_BASE) * 512], game.data(), game.size());
    if (save_base) memcpy(&card.image[size_t(save_base) * 512], saved.data(), saved.size());
    auto before = card.image;

    d = new Vtb;
    size_t n = std::min(game.size() - skip, size_t(4 << 20));
#ifndef NO_ROM                          // (its tb.sv doesn't look at the file)
    for (size_t i = 0; i < n; i++) d->rootp->tb__DOT__rom[i] = game[i + skip];
    d->rootp->tb__DOT__rom_size = n;
#endif
    auto *top = d->rootp;
    if (sectors < 32) slow = true;
    d->rst = d->px_rst = 1; d->sd_miso = 1; d->uart_rx = 1; d->reset_btn = d->flush = 0;
    const uint64_t half_c = uint64_t(0.5e12 / CLK_HZ), half_p = 19841;  // ps
    uint64_t tc = half_c, tp = half_p, end = uint64_t(ms * 1e9);
    std::vector<uint8_t> uart; size_t ub = 0; double ut = 0;
    std::vector<uint32_t> pic(640 * 480), last, best;
    size_t most = 0; double best_at = 0;
    std::vector<int16_t> sound;
    long x = 0, line = 0, lines = 0, h = 0, frames = 0, hs_run = 0, aud = 0, short_frames = 0;
    int vs_d = 0, hs_d = 0, bl_d = 1;
    std::map<long, long> totals; std::set<uint32_t> colours;
    double run_at = -1, fault_at = -1; long px_n = 0; int amin = 40000, amax = -40000;
    size_t k = 0; bool up = false;
    while (std::min(tc, tp) < end) {
        if (tc <= tp) {
            d->clk = !d->clk; tc += half_c;
#ifdef HALF_CLOCK                       // clk_z, half as fast and in step
            if (d->clk) d->clk_z = !d->clk_z;
#endif
            d->eval();
            if (d->clk) {
                now++;
                if (now == 200) d->rst = 0;
#ifndef WHOLE_FILE
                if (!slow && top->tb__DOT__sys__DOT__reader__DOT__st == 1 && top->tb__DOT__sys__DOT__reader__DOT__lba == 8) {
                    slow = true;        // (the controller's rows, columns and banks are in order)
                    for (size_t i = 0; i < n; i++) {
                        uint32_t &w = top->tb__DOT__chip__DOT__mem[i >> 2];
                        int s = ((i % 4) ^ LANE) * 8;
                        w = (w & ~(0xffu << s)) | uint32_t(top->tb__DOT__rom[i]) << s;
                    }
                    uint32_t at = (sectors - 9) & ~7u;
                    top->tb__DOT__sys__DOT__reader__DOT__lba = at;
                    top->tb__DOT__sys__DOT__n = at * 512;
                    set_mask(top, n);
                }
#endif
                Pins p{d->sd_clk, d->sd_cs_n, d->sd_mosi, d->sd_miso};
                card.step(&p); d->sd_miso = p.sdc_miso;
                double t = now / CLK_HZ * 1e3;
                if (d->running && run_at < 0) run_at = t;
                if (d->fault && fault_at < 0) fault_at = t;
                if (nocard && run_at > 0) card.present = t < run_at + 1 || t > run_at + 60;
                d->flush = t >= flush_at;
                if (k < keys.size() && t >= keys[k].at + (up ? keys[k].len : 0) && ub == uart.size()) {
                    uint8_t r[8] = {0xf5, 'K', uint8_t(up ? 0 : keys[k].usage >> 8), 0, uint8_t(up ? 0 : keys[k].usage), 0, 0, 0};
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
        if (d->aud_valid) {
            aud++;
            int l = (int16_t)d->aud_l, r = (int16_t)d->aud_r;
            sound.push_back(l); sound.push_back(r);
            if (run_at >= 0) { amin = std::min({amin, l, r}); amax = std::max({amax, l, r}); }
        }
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
            if (line == 480) {
                last = pic;
                if (frames % 8 == 0) {
                    std::set<uint32_t> c(last.begin(), last.end());
                    if (c.size() >= most) { most = c.size(); best = last; best_at = now / CLK_HZ * 1e3; }
                    if (all) ppm(std::string(argv[3]) + "." + std::to_string(frames / 8), last);
                }
            }
            frames++; line = 0; lines = 0;
        }
        vs_d = d->vs; hs_d = d->hs; bl_d = d->blank;
    }
    for (auto c : last) colours.insert(c);
    if (!broken && !newest && most > colours.size()) last = best;
    printf("%s: %.0f ms, %ld frames (", argv[1], ms, frames);
    for (auto [n, c] : totals) printf(" %ld lines: %ld", n, c);
    printf(" ), running at %.1f, fault at %.1f ms, %zu colours, at %.0f ms %zu, sound %d..%d, sd errors %lu\n", run_at, fault_at,
           colours.size(), best_at, most, amin, amax, card.errors);
    printf("%d reads checked, %d wrong, the CPU waited %d clocks; SDRAM: %d errors, %d refreshes; %lu sectors written\n",
           d->reads, d->wrong, d->late, d->errors, d->refreshes, card.wr_blocks);
    expect(short_frames <= 1, "480 lines but once");
    for (auto [n, c] : totals) expect((n >= 515 && n <= 535) || (n < 515 && c == 1), "a frame's length");
    expect(labs(aud - long(ms * 48)) < 20, "48 kHz");
    expect(card.errors == 0 || nocard, "the card");
    expect(d->errors == 0, "the SDRAM's rules");
    expect(d->wrong == 0, "what the machine reads");
    expect(d->late == 0, "the CPU never waits");
    if (save_base) saved.assign(&card.image[size_t(save_base) * 512], &card.image[size_t(save_base + SAVE_SECTORS) * 512]);
    if (save_base) memcpy(&before[size_t(save_base) * 512], saved.data(), saved.size());
    if (!disk.empty()) {
        std::ofstream o(disk, std::ios::binary);
        o.write((char *)&card.image[size_t(IMG_BASE) * 512], size_t(sectors) * 512);
        memcpy(&before[size_t(IMG_BASE) * 512], &card.image[size_t(IMG_BASE) * 512], size_t(sectors) * 512);
    }
    expect(before == card.image, "nothing else on the card changes");
    if (!broken) {
        expect(run_at > 0 && fault_at < 0 && most > 1, "it runs");
        // (64 ms for all 2048 rows)
        if (ms - run_at > 100) expect(d->refreshes / (ms / 64) > 2048, "enough refreshes");
    } else expect(run_at < 0 && fault_at > 0 && colours == std::set<uint32_t>{0x601010u}, "a fault");
    ppm(argv[3], last);
    if (save_base) { std::ofstream o(save, std::ios::binary); o.write((char *)saved.data(), saved.size()); }
    if (!wav.empty()) {
        uint32_t b = sound.size() * 2, hd[11] = {0x46464952, b + 36, 0x45564157, 0x20746d66, 16, 0x20001, 48000, 192000, 0x100004, 0x61746164, b};
        FILE *o = fopen(wav.c_str(), "wb");
        fwrite(hd, 4, 11, o); fwrite(sound.data(), 2, sound.size(), o);
        fclose(o);
    }
    puts(bad ? "FAILED" : "pass");
    fflush(stdout);
    _exit(bad != 0);
}
