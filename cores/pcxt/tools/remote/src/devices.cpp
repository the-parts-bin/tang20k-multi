// Finding the board's serial port, the capture device and its sound card
#include "remote.h"

#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <regex>

#include <fcntl.h>
#include <sound/asound.h>
#include <sys/ioctl.h>
#include <unistd.h>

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

// The USB device a video node belongs to ("" if it is not on USB: a
// laptop's camera, say)
static fs::path usb_device(const fs::path &sys) {
    std::error_code ec;
    auto dev = fs::canonical(sys / "device", ec);
    if (ec || !fs::exists(dev.parent_path() / "idVendor"))
        return {};
    return dev.parent_path();
}

VideoDevice video_device(const std::string &node) {
    std::error_code ec;
    auto sys = fs::path("/sys/class/video4linux") / fs::canonical(node, ec).filename();
    auto name = read_line(sys / "name");
    return {node, name.empty() ? node : name};
}

VideoDevice find_video() {
    // The capture node (index 0) of each device, in number order, with its
    // USB maker: the grabbers' chips are often MacroSilicon's, whatever the
    // name on the box (Hagibis, UGREEN, ...)
    struct Node {
        int n;
        VideoDevice d;
        std::string maker;
        bool usb;
    };
    std::vector<Node> nodes;
    std::error_code ec;
    for (auto &e : fs::directory_iterator("/sys/class/video4linux", ec)) {
        auto n = e.path().filename().string();
        if (n.rfind("video", 0) != 0)
            continue;
        if (read_line(e.path() / "index") != "0")
            continue;
        auto usb = usb_device(e.path());
        nodes.push_back({atoi(n.c_str() + 5), {"/dev/" + n, read_line(e.path() / "name")},
                         usb.empty() ? "" : read_line(usb / "manufacturer"), !usb.empty()});
    }
    std::sort(nodes.begin(), nodes.end(), [](auto &a, auto &b) { return a.n < b.n; });
    static const std::regex grabber(
        "hagibis|ugreen|capture|hdmi|usb video|cam link|macrosilicon", std::regex::icase);
    for (auto &x : nodes)
        if (std::regex_search(x.d.name + " " + x.maker, grabber))
            return x.d;
    for (auto &x : nodes)
        if (x.usb)
            return x.d;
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

// The capture device's own sound cards: those under the same USB device
static std::vector<int> usb_cards(const std::string &node) {
    std::vector<int> cards;
    std::error_code ec;
    auto usb = usb_device(fs::path("/sys/class/video4linux") / fs::canonical(node, ec).filename());
    if (usb.empty())
        return cards;
    for (auto &intf : fs::directory_iterator(usb, ec)) {
        std::error_code ec2;
        for (auto &e : fs::directory_iterator(intf.path() / "sound", ec2)) {
            auto n = e.path().filename().string();
            if (n.rfind("card", 0) == 0)
                cards.push_back(atoi(n.c_str() + 4));
        }
    }
    return cards;
}

std::vector<std::string> capture_switches_on(const std::string &node) {
    std::vector<std::string> turned;
    for (int card : usb_cards(node)) {
        int fd = open(("/dev/snd/controlC" + std::to_string(card)).c_str(), O_RDWR | O_CLOEXEC);
        if (fd < 0)
            continue;
        snd_ctl_elem_list list{};
        if (ioctl(fd, SNDRV_CTL_IOCTL_ELEM_LIST, &list) == 0 && list.count) {
            std::vector<snd_ctl_elem_id> ids(list.count);
            list.space = list.count;
            list.pids = ids.data();
            if (ioctl(fd, SNDRV_CTL_IOCTL_ELEM_LIST, &list) == 0) {
                for (unsigned i = 0; i < list.used; i++) {
                    std::string name = (const char *)ids[i].name;
                    if (ids[i].iface != SNDRV_CTL_ELEM_IFACE_MIXER ||
                        name.find("Capture Switch") == std::string::npos)
                        continue;
                    snd_ctl_elem_info info{};
                    info.id = ids[i];
                    if (ioctl(fd, SNDRV_CTL_IOCTL_ELEM_INFO, &info) != 0 ||
                        info.type != SNDRV_CTL_ELEM_TYPE_BOOLEAN ||
                        !(info.access & SNDRV_CTL_ELEM_ACCESS_WRITE))
                        continue;
                    snd_ctl_elem_value v{};
                    v.id = ids[i];
                    if (ioctl(fd, SNDRV_CTL_IOCTL_ELEM_READ, &v) != 0)
                        continue;
                    bool off = false;
                    for (unsigned c = 0; c < info.count && c < 128; c++)
                        if (!v.value.integer.value[c]) {
                            off = true;
                            v.value.integer.value[c] = 1;
                        }
                    if (off && ioctl(fd, SNDRV_CTL_IOCTL_ELEM_WRITE, &v) >= 0)
                        turned.push_back(name);
                }
            }
        }
        close(fd);
    }
    return turned;
}
