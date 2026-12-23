// Recording: the frames and the sound, with the times they were captured
// at, encoded (H.264 by x264, AAC) into a Matroska file in a thread of its
// own, so that the window doesn't wait for it. And screenshots, as PNG.
#include "remote.h"

#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <deque>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>
}

static constexpr int RATE = Recorder::RATE;
static constexpr size_t MAX_FRAMES = 30;       // waiting to be encoded, or dropped

static std::string av_err(int e) {
    char s[AV_ERROR_MAX_STRING_SIZE];
    av_strerror(e, s, sizeof s);
    return s;
}

// The capture's YUY2 (full range, BT.709) to `fmt` at w x h. Full range out
// for RGB; video range (16-235) out for the H.264, which players expect.
static void set_colours(SwsContext *sws, bool full_out) {
    const int *bt709 = sws_getCoefficients(SWS_CS_ITU709);
    sws_setColorspaceDetails(sws, bt709, 1, bt709, full_out ? 1 : 0, 0, 1 << 16, 1 << 16);
}

struct Item {
    FramePtr frame;                 // a picture, or
    std::vector<int16_t> samples;   // sound
    int64_t t_ns = 0;
};

struct Recorder::State {
    std::mutex m;
    std::condition_variable cv;
    std::deque<Item> q;
    size_t frames_waiting = 0;
    bool stopping = false;
    bool open = false;
    int dropped = 0;

    // (the encoding thread's, from start to stop)
    std::string path;
    int w = 0, h = 0;
    int64_t t0 = 0;
    AVFormatContext *oc = nullptr;
    AVCodecContext *venc = nullptr, *aenc = nullptr;
    AVStream *vst = nullptr, *ast = nullptr;
    AVFrame *vf = nullptr, *af = nullptr;
    AVPacket *pkt = nullptr;
    SwsContext *sws = nullptr;
    int sws_w = 0, sws_h = 0;
    int64_t last_vpts = -1;
    int64_t apts = -1;              // the next sound frame's, in samples
    std::vector<int16_t> pending;   // sound not yet a whole AAC frame

    void close() {
        sws_freeContext(sws);
        sws = nullptr;
        sws_w = sws_h = 0;
        av_frame_free(&vf);
        av_frame_free(&af);
        av_packet_free(&pkt);
        avcodec_free_context(&venc);
        avcodec_free_context(&aenc);
        if (oc) {
            if (oc->pb)
                avio_closep(&oc->pb);
            avformat_free_context(oc);
            oc = nullptr;
        }
        pending.clear();
        last_vpts = apts = -1;
    }

    bool write(AVCodecContext *enc, AVStream *st) {
        int r;
        while ((r = avcodec_receive_packet(enc, pkt)) == 0) {
            av_packet_rescale_ts(pkt, enc->time_base, st->time_base);
            pkt->stream_index = st->index;
            if ((r = av_interleaved_write_frame(oc, pkt)) < 0) {
                fprintf(stderr, "remote: recording: %s\n", av_err(r).c_str());
                return false;
            }
        }
        return r == AVERROR(EAGAIN) || r == AVERROR_EOF;
    }

    void video(const Frame &f) {
        int64_t pts = (f.t_ns - t0) / 1000;         // us
        if (pts < 0 || pts <= last_vpts)
            return;
        last_vpts = pts;
        if (f.w != sws_w || f.h != sws_h) {
            sws = sws_getCachedContext(sws, f.w, f.h, AV_PIX_FMT_YUYV422, w, h, AV_PIX_FMT_YUV420P,
                                       SWS_BILINEAR, nullptr, nullptr, nullptr);
            set_colours(sws, false);
            sws_w = f.w;
            sws_h = f.h;
        }
        av_frame_make_writable(vf);
        const uint8_t *src[1] = {f.data.data()};
        int stride[1] = {f.w * 2};
        sws_scale(sws, src, stride, 0, f.h, vf->data, vf->linesize);
        vf->pts = pts;
        if (avcodec_send_frame(venc, vf) == 0)
            write(venc, vst);
    }

    void audio(const std::vector<int16_t> &s, int64_t t_ns) {
        int64_t at = (t_ns - t0) * RATE / 1000000000;
        if (apts < 0) {
            if (at + (int64_t)s.size() / 2 <= 0)
                return;
            apts = std::max<int64_t>(at, 0);
        }
        pending.insert(pending.end(), s.begin(), s.end());
        const int n = aenc->frame_size;
        size_t used = 0;
        while (pending.size() - used >= (size_t)n * 2) {
            av_frame_make_writable(af);
            float *l = (float *)af->data[0], *r = (float *)af->data[1];
            for (int i = 0; i < n; i++) {
                l[i] = pending[used + 2 * i] / 32768.0f;
                r[i] = pending[used + 2 * i + 1] / 32768.0f;
            }
            used += 2 * n;
            af->pts = apts;
            apts += n;
            if (avcodec_send_frame(aenc, af) == 0)
                write(aenc, ast);
        }
        pending.erase(pending.begin(), pending.begin() + used);
    }

    void finish() {
        avcodec_send_frame(venc, nullptr);
        write(venc, vst);
        avcodec_send_frame(aenc, nullptr);
        write(aenc, ast);
        av_write_trailer(oc);
        close();
    }
};

Recorder::Recorder() : st_(std::make_unique<State>()) {}

Recorder::~Recorder() { stop(); }

bool Recorder::start(const std::string &path, int w, int h) {
    if (active_)
        return false;
    State &s = *st_;
    auto fail = [&](const std::string &what, int e) {
        fprintf(stderr, "remote: cannot record: %s%s%s\n", what.c_str(), e ? ": " : "",
                e ? av_err(e).c_str() : "");
        s.close();
        return false;
    };
    s.path = path;
    s.w = w;
    s.h = h;
    int r = avformat_alloc_output_context2(&s.oc, nullptr, "matroska", path.c_str());
    if (r < 0)
        return fail("matroska", r);

    const AVCodec *vc = avcodec_find_encoder_by_name("libx264");
    if (!vc)
        return fail("no libx264 in this ffmpeg", 0);
    s.venc = avcodec_alloc_context3(vc);
    s.venc->width = w;
    s.venc->height = h;
    s.venc->pix_fmt = AV_PIX_FMT_YUV420P;
    s.venc->time_base = {1, 1000000};
    s.venc->framerate = {60, 1};
    s.venc->gop_size = 120;
    s.venc->color_range = AVCOL_RANGE_MPEG;
    s.venc->colorspace = AVCOL_SPC_BT709;
    s.venc->color_primaries = AVCOL_PRI_BT709;
    s.venc->color_trc = AVCOL_TRC_BT709;
    av_opt_set(s.venc->priv_data, "preset", "veryfast", 0);
    av_opt_set(s.venc->priv_data, "crf", "18", 0);
    if (s.oc->oformat->flags & AVFMT_GLOBALHEADER)
        s.venc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    if ((r = avcodec_open2(s.venc, vc, nullptr)) < 0)
        return fail("libx264", r);

    const AVCodec *ac = avcodec_find_encoder(AV_CODEC_ID_AAC);
    if (!ac)
        return fail("no AAC encoder in this ffmpeg", 0);
    s.aenc = avcodec_alloc_context3(ac);
    s.aenc->sample_fmt = AV_SAMPLE_FMT_FLTP;
    s.aenc->sample_rate = RATE;
    s.aenc->ch_layout = AV_CHANNEL_LAYOUT_STEREO;
    s.aenc->bit_rate = 192000;
    s.aenc->time_base = {1, RATE};
    if (s.oc->oformat->flags & AVFMT_GLOBALHEADER)
        s.aenc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    if ((r = avcodec_open2(s.aenc, ac, nullptr)) < 0)
        return fail("aac", r);

    s.vst = avformat_new_stream(s.oc, nullptr);
    avcodec_parameters_from_context(s.vst->codecpar, s.venc);
    s.vst->time_base = s.venc->time_base;
    s.ast = avformat_new_stream(s.oc, nullptr);
    avcodec_parameters_from_context(s.ast->codecpar, s.aenc);
    s.ast->time_base = s.aenc->time_base;

    if ((r = avio_open(&s.oc->pb, path.c_str(), AVIO_FLAG_WRITE)) < 0)
        return fail(path, r);
    if ((r = avformat_write_header(s.oc, nullptr)) < 0)
        return fail("header", r);

    s.pkt = av_packet_alloc();
    s.vf = av_frame_alloc();
    s.vf->format = AV_PIX_FMT_YUV420P;
    s.vf->width = w;
    s.vf->height = h;
    s.vf->color_range = AVCOL_RANGE_MPEG;
    s.vf->colorspace = AVCOL_SPC_BT709;
    av_frame_get_buffer(s.vf, 0);
    s.af = av_frame_alloc();
    s.af->format = AV_SAMPLE_FMT_FLTP;
    s.af->sample_rate = RATE;
    s.af->ch_layout = AV_CHANNEL_LAYOUT_STEREO;
    s.af->nb_samples = s.aenc->frame_size;
    av_frame_get_buffer(s.af, 0);

    s.t0 = now_ns();
    {
        std::lock_guard g(s.m);
        s.q.clear();
        s.frames_waiting = 0;
        s.stopping = false;
        s.dropped = 0;
        s.open = true;
    }
    active_ = true;
    thread_ = std::thread(&Recorder::run, this);
    return true;
}

void Recorder::stop() {
    if (!active_)
        return;
    {
        std::lock_guard g(st_->m);
        st_->stopping = true;
        st_->open = false;
    }
    st_->cv.notify_one();
    thread_.join();
    active_ = false;
    if (st_->dropped)
        fprintf(stderr, "remote: (%d frames came faster than they could be encoded)\n",
                st_->dropped);
}

void Recorder::video(FramePtr f) {
    if (!active_)
        return;
    {
        std::lock_guard g(st_->m);
        if (!st_->open)
            return;
        if (st_->frames_waiting >= MAX_FRAMES) {
            st_->dropped++;
            return;
        }
        st_->frames_waiting++;
        st_->q.push_back({std::move(f), {}, 0});
    }
    st_->cv.notify_one();
}

void Recorder::audio(const int16_t *samples, int frames, int64_t t_ns) {
    if (!active_)
        return;
    {
        std::lock_guard g(st_->m);
        if (!st_->open)
            return;
        st_->q.push_back({nullptr, std::vector<int16_t>(samples, samples + 2 * frames), t_ns});
    }
    st_->cv.notify_one();
}

void Recorder::run() {
    State &s = *st_;
    for (;;) {
        Item it;
        {
            std::unique_lock g(s.m);
            s.cv.wait(g, [&] { return s.stopping || !s.q.empty(); });
            if (s.q.empty())
                break;              // (stopping, and all of it encoded)
            it = std::move(s.q.front());
            s.q.pop_front();
            if (it.frame)
                s.frames_waiting--;
        }
        if (it.frame)
            s.video(*it.frame);
        else
            s.audio(it.samples, it.t_ns);
    }
    s.finish();
}

bool save_png(const Frame &f, const std::string &path) {
    SwsContext *sws = sws_getContext(f.w, f.h, AV_PIX_FMT_YUYV422, f.w, f.h, AV_PIX_FMT_RGB24,
                                     SWS_BILINEAR, nullptr, nullptr, nullptr);
    const AVCodec *c = avcodec_find_encoder(AV_CODEC_ID_PNG);
    if (!sws || !c)
        return false;
    set_colours(sws, true);
    AVFrame *rgb = av_frame_alloc();
    rgb->format = AV_PIX_FMT_RGB24;
    rgb->width = f.w;
    rgb->height = f.h;
    av_frame_get_buffer(rgb, 0);
    const uint8_t *src[1] = {f.data.data()};
    int stride[1] = {f.w * 2};
    sws_scale(sws, src, stride, 0, f.h, rgb->data, rgb->linesize);
    sws_freeContext(sws);

    AVCodecContext *ctx = avcodec_alloc_context3(c);
    ctx->width = f.w;
    ctx->height = f.h;
    ctx->pix_fmt = AV_PIX_FMT_RGB24;
    ctx->time_base = {1, 1};
    AVPacket *pkt = av_packet_alloc();
    bool ok = avcodec_open2(ctx, c, nullptr) == 0 && avcodec_send_frame(ctx, rgb) == 0 &&
              avcodec_receive_packet(ctx, pkt) == 0;
    if (ok) {
        FILE *out = fopen(path.c_str(), "wb");
        ok = out && fwrite(pkt->data, 1, pkt->size, out) == (size_t)pkt->size;
        if (out)
            ok = fclose(out) == 0 && ok;
    }
    av_packet_free(&pkt);
    avcodec_free_context(&ctx);
    av_frame_free(&rgb);
    return ok;
}
