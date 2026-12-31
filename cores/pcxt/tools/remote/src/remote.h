// The board from the computer: shared pieces of the remote tool.
#pragma once

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

// Monotonic time in nanoseconds (CLOCK_MONOTONIC, as v4l2's timestamps)
int64_t now_ns();

[[noreturn]] void die(const std::string &msg);

// ---------------------------------------------------------------------------
// Finding the devices (devices.cpp)

struct VideoDevice {
    std::string node;   // /dev/videoN
    std::string name;   // the driver's name for it
};

std::string find_port();
VideoDevice find_video();
// A node given by hand, with the driver's name for it
VideoDevice video_device(const std::string &node);
// "yuyv" from a USB 3 device, "mjpeg" from a slower one
std::string find_format(const std::string &node);
// Words that name the capture device's sound card: the video name's first
// word, and the ALSA card's names that contain it
std::vector<std::string> sound_names(const std::string &video_name);
// Turns on the capture switches of the capture device's own sound card (the
// UGREEN 15390 starts with its "Digital In Capture Switch" off, and then
// records silence): the names of those it turned on
std::vector<std::string> capture_switches_on(const std::string &node);

// ---------------------------------------------------------------------------
// The serial link (link.cpp): reports to the board, its port E9h to stdout

class Link {
public:
    explicit Link(const std::string &port);
    ~Link();
    // ESC, kind, payload (the link's escapes, rtl/serial/serial_link.sv)
    void send(char kind, const uint8_t *payload, size_t n);

private:
    void reader();
    int fd_ = -1;
    std::mutex lock_;
    std::atomic<bool> closing_{false};
    std::thread thread_;
};

// ---------------------------------------------------------------------------
// A captured picture: YUY2, full range, BT.709 (see capture.cpp)

struct Frame {
    int w = 0, h = 0;
    int64_t t_ns = 0;               // when it was captured (monotonic)
    std::vector<uint8_t> data;      // w * h * 2 bytes
};
using FramePtr = std::shared_ptr<const Frame>;

class Capture {
public:
    Capture(const std::string &node, int w, int h, const std::string &format);
    ~Capture();
    int width() const { return w_; }
    int height() const { return h_; }
    // The newest frame if one came since the last call, else null
    FramePtr take();
    bool failed() const { return failed_; }

private:
    void reader();
    struct Mjpeg;
    int fd_ = -1;
    int w_, h_;
    bool mjpeg_;
    std::vector<std::pair<void *, size_t>> bufs_;
    std::unique_ptr<Mjpeg> dec_;
    std::mutex lock_;
    FramePtr latest_;
    bool fresh_ = false;
    std::atomic<bool> closing_{false}, failed_{false};
    std::thread thread_;
};

// ---------------------------------------------------------------------------
// Recording (recorder.cpp): H.264 and AAC in Matroska, encoded in a thread
// of its own; and screenshots

class Recorder {
public:
    static constexpr int RATE = 48000;
    Recorder();
    ~Recorder();
    // A file of this picture size (others are scaled to it)
    bool start(const std::string &path, int w, int h);
    void stop();
    bool active() const { return active_; }
    void video(FramePtr f);
    // Interleaved stereo, captured about at t_ns
    void audio(const int16_t *samples, int frames, int64_t t_ns);

private:
    struct State;
    void run();
    std::unique_ptr<State> st_;
    std::atomic<bool> active_{false};
    std::thread thread_;
};

bool save_png(const Frame &f, const std::string &path);

// ---------------------------------------------------------------------------
// Sound (sound.cpp): the capture device's, played here and recorded

struct SDL_AudioStream;

class Sound {
public:
    // A recording device whose name has one of these words (case ignored)
    // or contains `want`; want "none": no sound
    Sound(const std::vector<std::string> &words, const std::string &want, Recorder *rec);
    ~Sound();
    const std::string &name() const { return name_; }

private:
    static void got(void *self, SDL_AudioStream *s, int additional, int total);
    SDL_AudioStream *in_ = nullptr, *out_ = nullptr;
    Recorder *rec_;
    std::string name_ = "none";
    std::vector<int16_t> buf_;
};

// ---------------------------------------------------------------------------
// The picture's shape (shape.cpp): which system it is, from the picture

class Shape {
public:
    static constexpr std::pair<int, int> PC{1280, 960}, M20{1280, 720};
    // The size to capture, or nothing: unchanged as far as it can tell
    std::optional<std::pair<int, int>> look(const Frame &f);

private:
    std::vector<std::pair<int, int>> counts_;
    int64_t next_ = 0;
    int turn_ = 0;
};
