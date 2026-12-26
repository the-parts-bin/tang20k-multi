// The whole computer with an SD card (sim/mkdisk.py), a gamepad, and this in
// the BL616's place: boots build/launcher.img from a flash, then goes through
// the steps below. tb CARD OUT HASH: OUT1.ppm to OUT3.ppm are the pictures after
// the start, with HASH as what was started last; after the pad's right; and
// after a start that the BL616 says went wrong.
#include "Vsoc.h"
#include "sdram.h"
#include "verilated.h"
#include <cstring>
#include <deque>
#include <string>
#include <fcntl.h>
#include <termios.h>
#include <unistd.h>
static uint64_t now = 0;                // (what models.h expects)
static constexpr double CLK_HZ = 48e6;
#include "../../pcxt/sim/models.h"

static Vsoc top;
static Sdram ram;
static SdCard card;
struct Pins { uint8_t sdc_clk, sdc_cs_n, sdc_mosi, sdc_miso; };     // the model's names

static long c;                          // of the 96 MHz clock
static double ms() { return c / 96e3; }

// ---- The BL616's side of the serial port

static std::deque<uint8_t> s_send;
static std::string s_last;              // the last frame but for the heartbeats
static int s_beats, s_wrong;
static bool s_fast;                     // past the greeting, at 1 Mbaud

static void frame(char kind, std::string d)
{
    std::string f = std::string("\xa6") + kind + (char)d.size() + d;
    uint8_t sum = 0;
    for (uint8_t b : f) sum += b;
    for (uint8_t b : f) s_send.push_back(b);
    s_send.push_back(sum);
}

static void received(uint8_t b)
{
    static std::string f;
    if (!s_fast) {
        if (b == '\n') { printf("%7.1f ms: %s\n", ms(), f.c_str()); s_fast = f == "launcher"; f.clear(); }
        else f += (char)b;
        return;
    }
    if (f.empty() && b != 0xa6) { printf("%7.1f ms: %02x between frames\n", ms(), b); s_wrong++; return; }
    f += (char)b;
    if (f.size() < 4 || f.size() < 4u + (uint8_t)f[2]) return;
    uint8_t sum = 0;
    for (size_t i = 0; i + 1 < f.size(); i++) sum += f[i];
    if (sum != b) { printf("a frame's sum is wrong\n"); s_wrong++; }
    static double beat;
    if (beat && ms() - beat > 200) { printf("%.0f ms without a frame\n", ms() - beat); s_wrong++; }
    beat = ms();
    if (getenv("BEATS")) printf("%.1f %c\n", ms(), f[1]);
    if (f[1] == 'H') s_beats++;
    else {
        s_last = f.substr(1, f.size() - 2);
        for (char &x : f) if (!x) x = '|';
        printf("%7.1f ms: %s\n", ms(), f.substr(3, f.size() - 4).insert(0, 1, ' ').insert(0, 1, s_last[0]).c_str());
        fflush(stdout);
    }
    f.clear();
}

static void uart()
{
    const long bit = 2 * (s_fast ? 48 : 417);
    static int n, out_n;
    static long t, out_t;
    static uint8_t b;
    if (!n) { if (!top.txd) n = 1, t = c + bit * 3 / 2; }
    else if (c >= t) {
        t += bit;
        if (n++ <= 8) b = b >> 1 | top.txd << 7;
        else { n = 0; received(b); }
    }
    if (c < out_t) return;
    if (!out_n && s_send.empty()) return;
    top.rxd = out_n == 0 ? 0 : out_n <= 8 ? s_send.front() >> (out_n - 1) & 1 : 1;
    out_t = c + 95;                     // (1.008 Mbaud)
    if (++out_n == 10) out_n = 0, s_send.pop_front();
}

// ---- What happens

static std::string s_out;
static bool s_picture;                  // wanted

static void pad(uint8_t x)
{
    top.usb_typ = 3;
    top.usb_port = 0;
    top.usb_rpt = (uint64_t)x | 0x7full << 8 | 0x7f7f7full << 16 | 0x0full << 40;
    top.usb_valid = 1;
}

// Returns true at the end
static bool script(uint32_t hash)
{
    static int step;
    static double since;
    auto next = [&] { step++; since = ms(); };
    double t = ms() - since;
    top.usb_valid = 0;
    switch (step) {
        case 0: if (s_beats == 3) { frame('S', std::string((char *)&hash, 4)); next(); } break;
        case 1: if (t > 720) s_picture = true, next(); break;
        case 2: if (!s_picture) pad(0xff), next(); break;
        case 3: if (t > 50) pad(0x7f), next(); break;
        case 4: if (t > 400) s_picture = true, next(); break;
        case 5: if (!s_picture) frame('K', "\7"), next(); break;
        case 6: if (s_last[0] == 'L') frame('P', ""), next(); break;
        case 7: if (s_last[0] == 'F') {
            if (top.sd_ours) printf("but it still has the card\n"), s_wrong++;
            next();
        } break;
        case 8: if (t > 5) frame('R', ""), frame('E', std::string("\xea\0", 2)), next(); break;
        case 9: if (t > 350) s_picture = true, next(); break;
        case 10: return !s_picture;
    }
    return false;
}

int main(int argc, char **argv)
{
    if (argc < 4) return 2;
    std::vector<uint8_t> flash(8 << 20, 0xff), pic(640 * 480 * 3);
    FILE *f = fopen("build/launcher.img", "rb");
    if (!f || !fread(&flash[0x140000], 1, 0x80000, f)) return printf("no build/launcher.img\n"), 1;
    fclose(f);
    if (!(f = fopen(argv[1], "rb"))) return printf("no %s\n", argv[1]), 1;
    fseek(f, 0, SEEK_END);
    card.image.resize(ftell(f));
    rewind(f);
    if (!fread(card.image.data(), card.image.size(), 1, f)) return 1;
    fclose(f);
    s_out = argv[2];
    uint32_t hash = strtoul(argv[3], 0, 0);
    for (auto &w : ram.mem) w = (uint32_t)rand() * 2654435761u;
    bool sclk = false, last_de = false, last_vs = false;
    int bits = 0, x = 0, y = 0, pictures = 0, frames = 0;
    uint32_t in = 0, addr = 0;
    long pixt = 0;
    Pins p{0, 1, 1, 1};
    top.rxd = 1; top.bl_cs_n = 1; top.sd_miso = 1; top.flash_miso = 1; top.dq_q1 = 0xbad0bad0;
    top.pix_rst = 1;
    for (c = 0; c < 4000 * 96000L; c++) {
        top.rst_n = c > 100;
        top.pix_rst = c < 200;
        top.sys_clk = 1; top.clk = !(c & 1);
        top.eval();
        top.dq_q0 = ram.clock(top.sdram_cs_n << 3 | top.sdram_ras_n << 2 | top.sdram_cas_n << 1 | top.sdram_wen_n,
                              top.sdram_addr, top.sdram_ba, top.dq_out, top.dq_oe, top.sdram_dqm);
        if (!top.flash_cs || !top.flash_oe) bits = 0;
        else if (top.spi_clk && !sclk) {
            in = in << 1 | top.spi_mosi;
            if (++bits == 32) addr = in & 0xffffff;
        } else if (!top.spi_clk && sclk && bits >= 32) {
            int k = bits - 32;
            top.flash_miso = flash[(addr + k / 8) & 0x7fffff] >> (7 - k % 8) & 1;
        }
        if (top.spi_clk != sclk || top.sd_cs == p.sdc_cs_n) {
            p.sdc_clk = top.spi_clk; p.sdc_cs_n = !(top.sd_cs && top.sd_ours); p.sdc_mosi = top.spi_mosi;
            card.step(&p);
            static const bool log = getenv("CARD");
            static int cs = 1;
            static double from;
            static uint64_t blocks, clocks;
            if (p.sdc_clk) clocks++;
            if (log && p.sdc_cs_n != cs) {
                if (cs) from = ms(), blocks = card.rd_blocks, clocks = 0;
                else printf("card %.2f ms +%.3f, %lu blocks, %lu clocks\n", from, ms() - from, card.rd_blocks - blocks, clocks);
            }
            cs = p.sdc_cs_n;
            top.sd_miso = p.sdc_miso;
        }
        sclk = top.spi_clk;
        if (!(c & 1)) {
            now++;
            uart();
            if (script(hash)) {
                printf("%.0f ms; SDRAM: %ld complaints; SD card: %lu blocks, %lu complaints; %d other mistakes\n", ms(),
                       ram.errors, card.rd_blocks, card.errors, s_wrong);
                return ram.errors || card.errors || s_wrong;
            }
        }
        top.eval();
        top.sys_clk = 0;
        top.eval();
        // The pixel clock, 25.2 MHz: 21 to 80 of these
        for (pixt += 42; pixt >= 80; pixt -= 80) {
            top.pix_clk = !top.pix_clk;
            top.eval();
            if (!top.pix_clk) continue;
            if (!top.blank) {
                if (x < 640 && y < 480) {
                    pic[(y * 640 + x) * 3] = top.rgb >> 16;
                    pic[(y * 640 + x) * 3 + 1] = top.rgb >> 8;
                    pic[(y * 640 + x) * 3 + 2] = top.rgb;
                }
                x++;
            } else if (last_de) { if (x != 640 && s_fast) printf("a line of %d pixels\n", x), s_wrong++; x = 0; y++; }
            last_de = !top.blank;
            if (top.vs && !last_vs) {
                if (!s_picture) frames = 0;
                else if (++frames == 2) {       // (one whole frame since)
                    FILE *o = fopen((s_out + std::to_string(++pictures) + ".ppm").c_str(), "wb");
                    fprintf(o, "P6\n640 480\n255\n");
                    fwrite(pic.data(), 1, pic.size(), o);
                    fclose(o);
                    printf("%7.1f ms: picture %d\n", ms(), pictures);
                    fflush(stdout);
                    s_picture = false;
                }
                y = 0;
            }
            last_vs = top.vs;
        }
    }
    printf("it doesn't get any further; the last frame was %s\n", s_last.c_str());
    return 1;
}
