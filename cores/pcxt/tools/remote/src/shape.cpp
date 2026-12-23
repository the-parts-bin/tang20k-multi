// Which system's picture it is, from the picture: the capture device gives
// any size asked for and doesn't say what comes in. At 1280 wide the m20's
// (1280 x 720) has its own dots, so many steps from one dot to the next are
// sharp: flat on both sides. The PC's 640 dots come smoothed to twice the
// width, and next to none are. (Of the steps: the m20's boot screen and
// games 17% to 89%, the PC 3%; 5% at most in simulated ones.)
#include "remote.h"

#include <algorithm>
#include <cstdlib>

static constexpr int64_t EVERY = 400'000'000;   // ns between looks
static constexpr int ROWS = 24;                 // looked at, others each time
static constexpr int STEP = 20;                 // levels
static constexpr size_t LOOKS = 4;              // that count together
static constexpr int ENOUGH = 300;              // steps in them, or it stays as it is

std::optional<std::pair<int, int>> Shape::look(const Frame &f) {
    int64_t now = now_ns();
    if (now < next_)
        return std::nullopt;
    next_ = now + EVERY;
    const int w = f.w, h = f.h, gap = h / ROWS;
    int steps = 0, sharp = 0;
    turn_ = (turn_ + 7) % gap;
    std::vector<int> d(w);
    for (int y = turn_; y < h; y += gap) {
        const uint8_t *row = f.data.data() + 2 * w * y;     // (YUY2: the even bytes are Y)
        int lo = 255, hi = 0;
        for (int x = 0; x < w; x++) {
            lo = std::min<int>(lo, row[2 * x]);
            hi = std::max<int>(hi, row[2 * x]);
        }
        if (hi - lo < STEP)
            continue;
        for (int x = 0; x + 1 < w; x++)
            d[x] = abs(row[2 * x] - row[2 * x + 2]);
        for (int x = 0; x + 3 < w; x++) {
            int a = d[x], b = d[x + 1], c = d[x + 2];
            if (b >= STEP && b >= a && b >= c) {
                steps++;
                sharp += 6 * a <= b && 6 * c <= b;
            }
        }
    }
    counts_.push_back({steps, sharp});
    if (counts_.size() > LOOKS)
        counts_.erase(counts_.begin());
    steps = sharp = 0;
    for (auto &[s, sh] : counts_) {
        steps += s;
        sharp += sh;
    }
    if (counts_.size() < LOOKS || steps < ENOUGH)
        return std::nullopt;
    if (sharp > 0.12 * steps)
        return M20;
    if (sharp < 0.07 * steps)
        return PC;
    return std::nullopt;
}
