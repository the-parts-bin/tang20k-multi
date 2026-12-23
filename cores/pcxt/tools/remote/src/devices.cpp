// Finding the board's serial port, the capture device and its sound card
#include "remote.h"

#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <regex>

namespace fs = std::filesystem;

static std::string read_line(const fs::path &p) {
    std::ifstream f(p);
    std::string s;
    std::getline(f, s);
    while (!s.empty() && isspace((unsigned char)s.back()))
        s.pop_back();
    return s;
}

static std::string lower(std::string s) {
    for (auto &c : s)
        c = (char)tolower((unsigned char)c);
    return s;
}

std::string find_port() {
    std::vector<std::string> found;
    std::error_code ec;
    for (auto &e : fs::directory_iterator("/dev/serial/by-id", ec)) {
        auto n = e.path().filename().string();
        if (n.find("SIPEED") != std::string::npos && n.find("if01") != std::string::npos)
            found.push_back(e.path().string());
    }
    if (!found.empty()) {
        std::sort(found.begin(), found.end());
        return found[0];
    }
    const char *env = getenv("XFER_PORT");
    return env ? env : "/dev/ttyUSB1";
}

VideoDevice find_video() {
    // The capture node (index 0) of each device, in number order
    std::vector<std::pair<int, VideoDevice>> nodes;
    std::error_code ec;
    for (auto &e : fs::directory_iterator("/sys/class/video4linux", ec)) {
        auto n = e.path().filename().string();
        if (n.rfind("video", 0) != 0)
            continue;
        if (read_line(e.path() / "index") != "0")
            continue;
        nodes.push_back({atoi(n.c_str() + 5), {"/dev/" + n, read_line(e.path() / "name")}});
    }
    std::sort(nodes.begin(), nodes.end(), [](auto &a, auto &b) { return a.first < b.first; });
    static const std::regex grabber("hagibis|capture|hdmi|usb video|cam link|macrosilicon",
                                    std::regex::icase);
    for (auto &[_, d] : nodes)
        if (std::regex_search(d.name, grabber))
            return d;
    if (!nodes.empty())
        return nodes[0].second;
    die("no video capture device (give --video)");
}

std::string find_format(const std::string &node) {
    // The USB device's speed (Mb/s): its raw frames come too slowly below USB 3
    std::error_code ec;
    auto dev = fs::canonical(fs::path("/sys/class/video4linux") /
                             fs::canonical(node, ec).filename() / "device", ec);
    if (ec)
        return "mjpeg";
    double speed = atof(read_line(dev.parent_path() / "speed").c_str());
    return speed >= 5000 ? "yuyv" : "mjpeg";
}

std::vector<std::string> sound_names(const std::string &video_name) {
    std::vector<std::string> words;
    auto first = video_name.substr(0, video_name.find(':'));
    first = first.substr(0, first.find(' '));
    if (first.empty())
        return words;
    words.push_back(lower(first));
    // /proc/asound/cards: " 1 [Hagibis        ]: USB-Audio - Hagibis" and then
    // the long name ("MACROSILICON Hagibis at usb-...")
    std::ifstream f("/proc/asound/cards");
    static const std::regex card(R"(^\s*\d+\s+\[(\S+)\s*\]:.* - (.*)$)");
    std::string line, prev;
    while (std::getline(f, line)) {
        std::smatch m;
        if (std::regex_match(line, m, card) &&
            lower(m[1].str() + m[2].str()).find(words[0]) != std::string::npos) {
            words.push_back(lower(m[2].str()));
            std::string longname;
            if (std::getline(f, longname)) {
                longname = longname.substr(longname.find_first_not_of(' '));
                longname = longname.substr(0, longname.find(" at "));
                words.push_back(lower(longname));
            }
        }
    }
    return words;
}
