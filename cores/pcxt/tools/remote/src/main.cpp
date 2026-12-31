// The board from the computer: its picture and sound from an HDMI capture
// device (a UVC one, such as the Hagibis), its keyboard and mouse from this
// window, sent over the board's USB serial port as USB boot reports (the
// link's escapes, rtl/serial/serial_link.sv). The board takes them as it
// takes a USB keyboard's and mouse's, so either can be used, or both.
#include "remote.h"

#include <SDL3/SDL.h>
extern "C" {
#include <libavutil/log.h>
}
#include <algorithm>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <termios.h>
#include <unistd.h>

static const char USAGE[] = R"(usage: remote [options]

The board's picture and sound in a window; its keyboard and mouse from it.

  --port TTY         the board's serial port (found by its name)
  --video DEV        the capture device (found by its name)
  --audio NAME|none  the sound's recording device: part of its name
                     (default: the one named like the capture device)
  --size WxH         the capture's size (default auto: 1280x960 for the PC,
                     1280x720 for the m20, told apart from the picture)
  --format F         auto, yuyv or mjpeg (default: yuyv from a USB 3
                     device, else mjpeg)
  --mouse-scale F    mouse speed (default 1)
  --save-dir DIR     where recordings and screenshots go (default: here)
  --record           record from the start

Keys go to the PC while the window has the focus. Click in it to capture the
mouse; Ctrl+Alt+G lets it go. Ctrl+Alt+End sends Ctrl+Alt+Del. Ctrl+Alt+R
starts and stops recording (H.264 and AAC, .mkv), Ctrl+Alt+S saves a
screenshot (.png). The board's own hotkeys work as on a USB keyboard
(Ctrl+Alt+minus / plus: slower / faster). What the board sends over the
serial port (the PC's port E9h) is printed here.

The tool holds the serial port: quit it before using tools/xfer/xfer.py.
)";

int64_t now_ns() {
    timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

// ---------------------------------------------------------------------------
// The terminal this runs in: left as it was found, its settings, and no
// colours or modes still on

static termios term_attr;
static bool term_saved;

static void restore_terminal() {
    if (term_saved) {
        // (not stopped for it when in the background)
        auto old = signal(SIGTTOU, SIG_IGN);
        tcsetattr(0, TCSADRAIN, &term_attr);
        signal(SIGTTOU, old);
    }
    if (isatty(1)) {
        // Colours off, the ASCII character set, the cursor shown
        fputs("\x1b[0m\x1b(B\x0f\x1b[?25h", stdout);
    }
    fflush(stdout);
}

void die(const std::string &msg) {
    fprintf(stderr, "remote: %s\n", msg.c_str());
    restore_terminal();
    _exit(1);
}

static volatile sig_atomic_t quit_asked;

// ---------------------------------------------------------------------------
// Keyboard and mouse to boot reports

// SDL's scancodes are USB HID usages; its modifiers 224-231 the report's
// byte 0 bits 0-7
static constexpr int MOD_FIRST = 224;
static constexpr int SC_G = 0x0A, SC_R = 0x15, SC_S = 0x16, SC_END = 0x4D, SC_DELETE = 0x4C;
static constexpr int CTRL_BITS = 0x11, ALT_BITS = 0x44;
// Motion: a report this often at most, as a USB mouse's. The m20, which takes
// the same reports, has a 16-byte receive queue, emptied every 5.3 ms
static constexpr int64_t MOUSE_EVERY = 8'000'000;
// The board lets the computer's keys go 1.5 s after its last report
static constexpr int64_t KEEPALIVE = 500'000'000;

struct Input {
    Link &link;
    float scale;
    std::vector<uint8_t> keys;      // usages held, in the order pressed
    uint8_t mods = 0;
    uint8_t sent_kbd[6] = {};
    bool sent_any = false;
    int64_t last_kbd = 0;
    bool grabbed = false;
    uint8_t buttons = 0, sent_buttons = 0;
    float mx = 0, my = 0;
    int64_t last_mouse = 0;

    void send_kbd(bool force = false) {
        // Six bytes, as the link takes them: the last four keys pressed
        uint8_t r[6] = {mods, 0, 0, 0, 0, 0};
        size_t first = keys.size() > 4 ? keys.size() - 4 : 0;
        for (size_t i = first; i < keys.size(); i++)
            r[2 + i - first] = keys[i];
        if (force || !sent_any || memcmp(r, sent_kbd, 6)) {
            link.send('K', r, 6);
            memcpy(sent_kbd, r, 6);
            sent_any = true;
            last_kbd = now_ns();
        }
    }

    void key(int sc, bool down) {
        if (sc >= MOD_FIRST && sc < MOD_FIRST + 8) {
            uint8_t bit = 1 << (sc - MOD_FIRST);
            mods = down ? mods | bit : mods & ~bit;
        } else if (sc >= 4 && sc <= 0xA4) {
            auto it = std::find(keys.begin(), keys.end(), sc);
            if (down && it == keys.end())
                keys.push_back(sc);
            else if (!down && it != keys.end())
                keys.erase(it);
        }
        send_kbd();
    }

    void all_up() {
        keys.clear();
        mods = 0;
        send_kbd();
        buttons = 0;
        mx = my = 0;
        send_mouse();
    }

    bool ctrl_alt() const { return (mods & CTRL_BITS) && (mods & ALT_BITS); }

    void keepalive() {
        if ((!keys.empty() || mods) && now_ns() - last_kbd > KEEPALIVE)
            send_kbd(true);
    }

    // One report, if there is something to send: buttons at once, motion
    // every MOUSE_EVERY (what doesn't fit goes with the next)
    void send_mouse() {
        int64_t now = now_ns();
        int dx = std::clamp((int)mx, -127, 127), dy = std::clamp((int)my, -127, 127);
        if (buttons == sent_buttons && ((!dx && !dy) || now - last_mouse < MOUSE_EVERY))
            return;
        mx -= dx;
        my -= dy;
        uint8_t r[3] = {buttons, (uint8_t)dx, (uint8_t)dy};
        link.send('M', r, 3);
        sent_buttons = buttons;
        last_mouse = now;
    }
};

// ---------------------------------------------------------------------------

struct Args {
    std::string port, video, audio, size = "auto", format = "auto", save_dir = ".";
    float mouse_scale = 1;
    bool record = false;
};

static Args parse(int argc, char **argv) {
    Args a;
    for (int i = 1; i < argc; i++) {
        std::string o = argv[i];
        if (o == "-h" || o == "--help") {
            fputs(USAGE, stdout);
            exit(0);
        }
        if (o == "--record") {
            a.record = true;
            continue;
        }
        auto eq = o.find('=');
        std::string v;
        if (eq != std::string::npos) {
            v = o.substr(eq + 1);
            o = o.substr(0, eq);
        } else if (i + 1 < argc) {
            v = argv[++i];
        } else {
            die("option " + o + " needs a value (--help)");
        }
        if (o == "--port") a.port = v;
        else if (o == "--video") a.video = v;
        else if (o == "--audio") a.audio = v;
        else if (o == "--size") a.size = v;
        else if (o == "--format") a.format = v;
        else if (o == "--mouse-scale") a.mouse_scale = (float)atof(v.c_str());
        else if (o == "--save-dir") a.save_dir = v;
        else die("unknown option " + o + " (--help)");
    }
    if (a.format != "auto" && a.format != "yuyv" && a.format != "mjpeg")
        die("--format: auto, yuyv or mjpeg");
    return a;
}

static std::string stamp_path(const std::string &dir, const char *ext) {
    char s[64];
    time_t t = time(nullptr);
    strftime(s, sizeof s, "tang20k-%Y%m%d-%H%M%S", localtime(&t));
    return dir + "/" + s + ext;
}

static SDL_Texture *make_texture(SDL_Renderer *ren, int w, int h) {
    // The capture's frames as they are: YUY2, full range, BT.709 (capture.cpp)
    SDL_PropertiesID p = SDL_CreateProperties();
    SDL_SetNumberProperty(p, SDL_PROP_TEXTURE_CREATE_FORMAT_NUMBER, SDL_PIXELFORMAT_YUY2);
    SDL_SetNumberProperty(p, SDL_PROP_TEXTURE_CREATE_ACCESS_NUMBER, SDL_TEXTUREACCESS_STREAMING);
    SDL_SetNumberProperty(p, SDL_PROP_TEXTURE_CREATE_WIDTH_NUMBER, w);
    SDL_SetNumberProperty(p, SDL_PROP_TEXTURE_CREATE_HEIGHT_NUMBER, h);
    SDL_SetNumberProperty(p, SDL_PROP_TEXTURE_CREATE_COLORSPACE_NUMBER, SDL_COLORSPACE_BT709_FULL);
    SDL_Texture *t = SDL_CreateTextureWithProperties(ren, p);
    SDL_DestroyProperties(p);
    if (!t)
        die(std::string("SDL texture: ") + SDL_GetError());
    SDL_SetTextureScaleMode(t, SDL_SCALEMODE_LINEAR);
    SDL_SetRenderLogicalPresentation(ren, w, h, SDL_LOGICAL_PRESENTATION_LETTERBOX);
    return t;
}

int main(int argc, char **argv) {
    Args args = parse(argc, argv);
    if (args.port.empty())
        args.port = find_port();
    VideoDevice vdev = args.video.empty() ? find_video() : video_device(args.video);
    std::string fmt = args.format == "auto" ? find_format(vdev.node) : args.format;
    std::optional<Shape> shape;
    int w, h;
    if (args.size == "auto") {
        shape.emplace();
        std::tie(w, h) = Shape::PC;
    } else if (sscanf(args.size.c_str(), "%dx%d", &w, &h) != 2) {
        die("--size: WxH");
    }

    av_log_set_level(AV_LOG_ERROR);     // (libx264 says a lot)
    term_saved = tcgetattr(0, &term_attr) == 0;
    for (int sig : {SIGINT, SIGTERM, SIGHUP})
        signal(sig, [](int) { quit_asked = 1; });

    if (!SDL_Init(SDL_INIT_VIDEO | SDL_INIT_AUDIO))
        die(std::string("SDL: ") + SDL_GetError());
    SDL_SetHint(SDL_HINT_AUDIO_DEVICE_SAMPLE_FRAMES, "512");

    Link link(args.port);
    Input in{link, args.mouse_scale, {}};
    Recorder rec;
    auto cap = std::make_unique<Capture>(vdev.node, w, h, fmt);
    if (args.audio != "none")
        for (auto &sw : capture_switches_on(vdev.node))
            fprintf(stderr, "remote: turned on the capture device's \"%s\"\n", sw.c_str());
    // (closed before SDL_Quit, which would otherwise free its streams first)
    auto sound = std::make_unique<Sound>(sound_names(vdev.name), args.audio, &rec);
    fprintf(stderr, "remote: serial %s, video %s (%s, %s), sound %s\n", args.port.c_str(),
            vdev.node.c_str(), vdev.name.c_str(), fmt.c_str(), sound->name().c_str());

    SDL_Window *win = SDL_CreateWindow("tang20k", w, h, SDL_WINDOW_RESIZABLE);
    SDL_Renderer *ren = win ? SDL_CreateRenderer(win, nullptr) : nullptr;
    if (!win || !ren)
        die(std::string("SDL: ") + SDL_GetError());
    SDL_Texture *tex = make_texture(ren, w, h);
    FramePtr shown;

    auto title = [&] {
        std::string s = "tang20k - ";
        s += in.grabbed ? "Ctrl+Alt+G lets the mouse go" : "click to capture the mouse";
        if (rec.active())
            s += " - recording (Ctrl+Alt+R stops)";
        SDL_SetWindowTitle(win, s.c_str());
    };
    auto grab = [&](bool on) {
        in.grabbed = on;
        SDL_SetWindowRelativeMouseMode(win, on);
        SDL_SetWindowMouseGrab(win, on);
        SDL_SetWindowKeyboardGrab(win, on);
        if (!on) {
            in.buttons = 0;
            in.send_mouse();
        }
        title();
    };
    auto record = [&] {
        if (rec.active()) {
            rec.stop();
            fprintf(stderr, "remote: recording stopped\n");
        } else {
            auto path = stamp_path(args.save_dir, ".mkv");
            if (rec.start(path, w, h))
                fprintf(stderr, "remote: recording to %s\n", path.c_str());
        }
        title();
    };
    auto screenshot = [&] {
        if (!shown)
            return;
        auto path = stamp_path(args.save_dir, ".png");
        if (save_png(*shown, path))
            fprintf(stderr, "remote: screenshot %s\n", path.c_str());
        else
            fprintf(stderr, "remote: cannot save %s: %s\n", path.c_str(), strerror(errno));
    };

    if (args.record)
        record();
    title();
    bool running = true;
    std::string failure;
    while (running && !quit_asked) {
        SDL_Event ev;
        bool got = SDL_WaitEventTimeout(&ev, 4);
        while (got) {
            switch (ev.type) {
            case SDL_EVENT_QUIT:
                running = false;
                break;
            case SDL_EVENT_WINDOW_FOCUS_LOST:
                in.all_up();
                if (in.grabbed)
                    grab(false);
                break;
            case SDL_EVENT_KEY_DOWN:
            case SDL_EVENT_KEY_UP: {
                bool down = ev.type == SDL_EVENT_KEY_DOWN;
                int sc = ev.key.scancode;
                if (ev.key.repeat)
                    break;          // (the board repeats)
                if (down && in.ctrl_alt() && sc == SC_G) {
                    in.all_up();
                    grab(false);
                } else if (down && in.ctrl_alt() && sc == SC_END) {
                    in.key(SC_DELETE, true);
                    in.key(SC_DELETE, false);
                } else if (down && in.ctrl_alt() && sc == SC_R) {
                    record();
                } else if (down && in.ctrl_alt() && sc == SC_S) {
                    screenshot();
                } else {
                    in.key(sc, down);
                }
                break;
            }
            case SDL_EVENT_MOUSE_MOTION:
                if (in.grabbed) {
                    in.mx += ev.motion.xrel * in.scale;
                    in.my += ev.motion.yrel * in.scale;
                }
                break;
            case SDL_EVENT_MOUSE_BUTTON_DOWN:
            case SDL_EVENT_MOUSE_BUTTON_UP: {
                bool down = ev.type == SDL_EVENT_MOUSE_BUTTON_DOWN;
                int b = ev.button.button;
                if (!in.grabbed) {
                    if (down && b == SDL_BUTTON_LEFT)
                        grab(true);
                } else {
                    uint8_t bit = b == SDL_BUTTON_LEFT ? 1 : b == SDL_BUTTON_RIGHT ? 2 : 0;
                    in.buttons = down ? in.buttons | bit : in.buttons & ~bit;
                }
                break;
            }
            }
            got = SDL_PollEvent(&ev);
        }
        in.send_mouse();
        in.keepalive();

        if (FramePtr f = cap->take()) {
            shown = f;
            rec.video(f);
            SDL_UpdateTexture(tex, nullptr, f->data.data(), f->w * 2);
            SDL_RenderClear(ren);
            SDL_RenderTexture(ren, tex, nullptr, nullptr);
            SDL_RenderPresent(ren);
            auto want = shape ? shape->look(*f) : std::nullopt;
            if (want && *want != std::pair{w, h}) {
                // The other system: its size, and the window's unless it was resized
                fprintf(stderr, "remote: the picture is %s\n", *want == Shape::M20 ? "16:9" : "4:3");
                int ww, wh;
                SDL_GetWindowSize(win, &ww, &wh);
                if (ww == w && wh == h)
                    SDL_SetWindowSize(win, want->first, want->second);
                std::tie(w, h) = *want;
                shape.emplace();
                cap.reset();        // (the device is free again first)
                cap = std::make_unique<Capture>(vdev.node, w, h, fmt);
                SDL_DestroyTexture(tex);
                tex = make_texture(ren, w, h);
            }
        }
        if (cap->failed()) {
            failure = "the video stopped (unplugged?)";
            break;
        }
    }

    in.all_up();
    sound.reset();
    rec.stop();
    cap.reset();
    SDL_DestroyTexture(tex);
    SDL_DestroyRenderer(ren);
    SDL_DestroyWindow(win);
    SDL_Quit();
    restore_terminal();
    if (!failure.empty()) {
        fprintf(stderr, "remote: %s\n", failure.c_str());
        return 1;
    }
    return 0;
}
