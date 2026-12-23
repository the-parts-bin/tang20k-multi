// The capture device's sound: SDL records it and plays it here, a little
// behind at most (what comes when too much waits is dropped), and gives it
// to the recorder
#include "remote.h"

#include <SDL3/SDL.h>
#include <cstdio>

static constexpr int RATE = Recorder::RATE;
static constexpr int MAX_WAIT = RATE * 4 * 120 / 1000;     // bytes: 120 ms

static std::string lower(std::string s) {
    for (auto &c : s)
        c = (char)tolower((unsigned char)c);
    return s;
}

Sound::Sound(const std::vector<std::string> &words, const std::string &want, Recorder *rec)
    : rec_(rec) {
    if (want == "none")
        return;
    int n = 0;
    SDL_AudioDeviceID *ids = SDL_GetAudioRecordingDevices(&n);
    SDL_AudioDeviceID id = 0;
    std::string names;
    for (int i = 0; i < n && !id; i++) {
        std::string name = SDL_GetAudioDeviceName(ids[i]);
        names += "\n    " + name;
        auto l = lower(name);
        if (!want.empty()) {
            if (l.find(lower(want)) != std::string::npos)
                id = ids[i];
            continue;
        }
        for (auto &w : words)
            if (!w.empty() && l.find(w) != std::string::npos)
                id = ids[i];
        if (id)
            name_ = name;
    }
    SDL_free(ids);
    if (!id) {
        fprintf(stderr, "remote: no sound: no recording device %s; there are:%s\n",
                want.empty() ? "named like the capture device" : ("like \"" + want + "\"").c_str(),
                names.empty() ? " none" : names.c_str());
        return;
    }
    name_ = SDL_GetAudioDeviceName(id);

    SDL_AudioSpec spec{SDL_AUDIO_S16LE, 2, RATE};
    out_ = SDL_OpenAudioDeviceStream(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, nullptr, nullptr);
    if (!out_)
        fprintf(stderr, "remote: no sound output: %s\n", SDL_GetError());
    in_ = SDL_OpenAudioDeviceStream(id, &spec, &Sound::got, this);
    if (!in_) {
        fprintf(stderr, "remote: cannot record from %s: %s\n", name_.c_str(), SDL_GetError());
        name_ = "none";
        return;
    }
    if (out_)
        SDL_ResumeAudioStreamDevice(out_);
    SDL_ResumeAudioStreamDevice(in_);
}

Sound::~Sound() {
    if (in_)
        SDL_DestroyAudioStream(in_);
    if (out_)
        SDL_DestroyAudioStream(out_);
}

// (SDL's audio thread: what was recorded is there to be taken)
void Sound::got(void *self_, SDL_AudioStream *s, int, int) {
    auto *self = static_cast<Sound *>(self_);
    int64_t t = now_ns();
    int avail = SDL_GetAudioStreamAvailable(s) & ~3;
    if (avail <= 0)
        return;
    self->buf_.resize(avail / 2);
    int got = SDL_GetAudioStreamData(s, self->buf_.data(), avail) & ~3;
    if (got <= 0)
        return;
    if (self->out_) {
        if (SDL_GetAudioStreamQueued(self->out_) > MAX_WAIT)
            SDL_ClearAudioStream(self->out_);
        SDL_PutAudioStreamData(self->out_, self->buf_.data(), got);
    }
    // (captured about when it came; the last sample then)
    int frames = got / 4;
    self->rec_->audio(self->buf_.data(), frames, t - (int64_t)frames * 1000000000 / RATE);
}
