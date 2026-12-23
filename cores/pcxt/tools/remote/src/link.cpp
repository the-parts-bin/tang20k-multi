// The board's USB serial port: reports to it, what it prints (port E9h) here
#include "remote.h"

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <poll.h>
#include <termios.h>
#include <unistd.h>

static constexpr uint8_t ESC = 0xF5;

Link::Link(const std::string &port) {
    fd_ = open(port.c_str(), O_RDWR | O_NOCTTY);
    if (fd_ < 0)
        die("serial " + port + ": " + strerror(errno));
    termios t{};
    tcgetattr(fd_, &t);
    t.c_iflag = t.c_oflag = t.c_lflag = 0;
    t.c_cflag = CS8 | CREAD | CLOCAL;
    cfsetispeed(&t, B115200);
    cfsetospeed(&t, B115200);
    t.c_cc[VMIN] = 0;
    t.c_cc[VTIME] = 0;
    tcsetattr(fd_, TCSANOW, &t);
    thread_ = std::thread(&Link::reader, this);
}

Link::~Link() {
    closing_ = true;
    if (thread_.joinable())
        thread_.join();
    close(fd_);
}

void Link::send(char kind, const uint8_t *payload, size_t n) {
    uint8_t buf[16] = {ESC, (uint8_t)kind};
    memcpy(buf + 2, payload, n);
    std::lock_guard g(lock_);
    if (write(fd_, buf, n + 2) < 0) {
        // (the board unplugged: said once by the reader)
    }
}

void Link::reader() {
    // For the terminal: no control characters but tabs and line ends (a
    // screenshot's bytes, say, would change its colours); Latin-1 as UTF-8
    uint8_t in[4096];
    std::string out;
    while (!closing_) {
        pollfd p{fd_, POLLIN, 0};
        if (poll(&p, 1, 200) <= 0)
            continue;
        if (p.revents & (POLLERR | POLLHUP)) {
            fprintf(stderr, "remote: the serial port went away\n");
            return;
        }
        ssize_t n = read(fd_, in, sizeof in);
        if (n <= 0)
            continue;
        out.clear();
        for (ssize_t i = 0; i < n; i++) {
            uint8_t c = in[i];
            if (c == 13)
                continue;
            if ((c < 32 && c != 9 && c != 10) || (c >= 127 && c < 160))
                out += '.';
            else if (c < 128)
                out += (char)c;
            else {
                out += (char)(0xC0 | c >> 6);
                out += (char)(0x80 | (c & 0x3F));
            }
        }
        fwrite(out.data(), 1, out.size(), stdout);
        fflush(stdout);
    }
}
