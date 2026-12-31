// The capture device through v4l2: YUYV frames as they come (a USB 3
// device), or MJPEG ones decoded by libavcodec (a slower one).
//
// The colours (measured on a Hagibis): its frames are full range (0-255)
// with BT.709's matrix, whatever the MJPEG ones say. The window's texture is
// made for exactly that (main.cpp), so the frames go to it untouched.
#include "remote.h"

#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <linux/videodev2.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libswscale/swscale.h>
}

static int xioctl(int fd, unsigned long req, void *arg) {
    int r;
    do
        r = ioctl(fd, req, arg);
    while (r < 0 && errno == EINTR);
    return r;
}

struct Capture::Mjpeg {
    AVCodecContext *ctx = nullptr;
    AVPacket *pkt = nullptr;
    AVFrame *frame = nullptr;
    SwsContext *sws = nullptr;
    std::vector<uint8_t> in;

    Mjpeg() {
        const AVCodec *c = avcodec_find_decoder(AV_CODEC_ID_MJPEG);
        if (!c)
            die("no MJPEG decoder in this ffmpeg");
        ctx = avcodec_alloc_context3(c);
        if (avcodec_open2(ctx, c, nullptr) < 0)
            die("cannot open the MJPEG decoder");
        pkt = av_packet_alloc();
        frame = av_frame_alloc();
    }
    ~Mjpeg() {
        sws_freeContext(sws);
        av_frame_free(&frame);
        av_packet_free(&pkt);
        avcodec_free_context(&ctx);
    }
    // One JPEG to YUY2 of the frame's size; false if it would not decode
    bool decode(const uint8_t *data, size_t n, Frame &out) {
        // (a UGREEN's first buffers are empty: not a JPEG, not tried)
        if (n < 4 || data[0] != 0xFF || data[1] != 0xD8)
            return false;
        in.assign(data, data + n);
        in.resize(n + AV_INPUT_BUFFER_PADDING_SIZE, 0);
        pkt->data = in.data();
        pkt->size = (int)n;
        if (avcodec_send_packet(ctx, pkt) < 0 || avcodec_receive_frame(ctx, frame) < 0)
            return false;
        auto fmt = (AVPixelFormat)frame->format;
        // (yuvj formats are the full-range ones: as plain yuv, no range change)
        if (fmt == AV_PIX_FMT_YUVJ422P)
            fmt = AV_PIX_FMT_YUV422P;
        else if (fmt == AV_PIX_FMT_YUVJ420P)
            fmt = AV_PIX_FMT_YUV420P;
        sws = sws_getCachedContext(sws, frame->width, frame->height, fmt, out.w, out.h,
                                   AV_PIX_FMT_YUYV422, SWS_BILINEAR, nullptr, nullptr, nullptr);
        if (!sws)
            return false;
        uint8_t *dst[1] = {out.data.data()};
        int stride[1] = {out.w * 2};
        sws_scale(sws, frame->data, frame->linesize, 0, frame->height, dst, stride);
        return true;
    }
};

Capture::Capture(const std::string &node, int w, int h, const std::string &format)
    : w_(w), h_(h), mjpeg_(format == "mjpeg") {
    fd_ = open(node.c_str(), O_RDWR | O_NONBLOCK);
    if (fd_ < 0)
        die("video " + node + ": " + strerror(errno));

    v4l2_format f{};
    f.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    f.fmt.pix.width = w;
    f.fmt.pix.height = h;
    f.fmt.pix.pixelformat = mjpeg_ ? V4L2_PIX_FMT_MJPEG : V4L2_PIX_FMT_YUYV;
    f.fmt.pix.field = V4L2_FIELD_ANY;
    if (xioctl(fd_, VIDIOC_S_FMT, &f) < 0)
        die("video " + node + ": cannot set the format: " + strerror(errno) +
            " (is the device busy?)");
    if ((int)f.fmt.pix.width != w || (int)f.fmt.pix.height != h)
        die("video: the device has no " + std::to_string(w) + "x" + std::to_string(h) +
            " (it offered " + std::to_string(f.fmt.pix.width) + "x" +
            std::to_string(f.fmt.pix.height) + ")");

    // As many frames a second as it gives (60, from the Hagibis)
    v4l2_streamparm parm{};
    parm.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    parm.parm.capture.timeperframe = {1, 60};
    xioctl(fd_, VIDIOC_S_PARM, &parm);

    v4l2_requestbuffers req{};
    req.count = 4;
    req.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    req.memory = V4L2_MEMORY_MMAP;
    if (xioctl(fd_, VIDIOC_REQBUFS, &req) < 0 || req.count < 2)
        die("video: no capture buffers");
    for (unsigned i = 0; i < req.count; i++) {
        v4l2_buffer b{};
        b.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        b.memory = V4L2_MEMORY_MMAP;
        b.index = i;
        if (xioctl(fd_, VIDIOC_QUERYBUF, &b) < 0)
            die("video: VIDIOC_QUERYBUF failed");
        void *p = mmap(nullptr, b.length, PROT_READ | PROT_WRITE, MAP_SHARED, fd_, b.m.offset);
        if (p == MAP_FAILED)
            die("video: mmap failed");
        bufs_.push_back({p, b.length});
        if (xioctl(fd_, VIDIOC_QBUF, &b) < 0)
            die("video: VIDIOC_QBUF failed");
    }
    if (mjpeg_)
        dec_ = std::make_unique<Mjpeg>();
    int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    if (xioctl(fd_, VIDIOC_STREAMON, &type) < 0)
        die("video: cannot start streaming: " + std::string(strerror(errno)));
    thread_ = std::thread(&Capture::reader, this);
}

Capture::~Capture() {
    closing_ = true;
    if (thread_.joinable())
        thread_.join();
    int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    xioctl(fd_, VIDIOC_STREAMOFF, &type);
    for (auto &[p, n] : bufs_)
        munmap(p, n);
    close(fd_);
}

void Capture::reader() {
    const size_t size = (size_t)w_ * h_ * 2;
    while (!closing_) {
        pollfd p{fd_, POLLIN, 0};
        int r = poll(&p, 1, 200);
        if (r < 0 && errno != EINTR) {
            failed_ = true;
            return;
        }
        if (r <= 0)
            continue;
        v4l2_buffer b{};
        b.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        b.memory = V4L2_MEMORY_MMAP;
        if (xioctl(fd_, VIDIOC_DQBUF, &b) < 0) {
            if (errno == EAGAIN)
                continue;
            failed_ = true;         // (unplugged)
            return;
        }
        auto f = std::make_shared<Frame>();
        f->w = w_;
        f->h = h_;
        if ((b.flags & V4L2_BUF_FLAG_TIMESTAMP_MASK) == V4L2_BUF_FLAG_TIMESTAMP_MONOTONIC)
            f->t_ns = (int64_t)b.timestamp.tv_sec * 1000000000 + b.timestamp.tv_usec * 1000;
        else
            f->t_ns = now_ns();
        f->data.resize(size);
        const uint8_t *src = (const uint8_t *)bufs_[b.index].first;
        bool ok;
        if (mjpeg_)
            ok = dec_->decode(src, b.bytesused, *f);
        else if ((ok = b.bytesused >= size && !(b.flags & V4L2_BUF_FLAG_ERROR)))
            memcpy(f->data.data(), src, size);
        xioctl(fd_, VIDIOC_QBUF, &b);
        if (ok) {
            std::lock_guard g(lock_);
            latest_ = std::move(f);
            fresh_ = true;
        }
    }
}

FramePtr Capture::take() {
    std::lock_guard g(lock_);
    if (!fresh_)
        return nullptr;
    fresh_ = false;
    return latest_;
}
