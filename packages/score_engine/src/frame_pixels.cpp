// frame_pixels.cpp — a drawn frame's pixels made 8-bit, for a video.
//
// Where the GPU keeps a frame 16 bits a channel (macOS: 10 of them used, values beyond the
// screen's range too), Flutter makes it 8-bit on one thread, which took most of a video
// export's time. Dart reads the frame back as it is kept instead and has it made 8-bit here,
// on several threads, with tables it filled from what Flutter's own conversion gives
// (lib/src/frame_pixels.dart), so the bytes are the same.

#include "verovio_bridge.h"

#include <algorithm>
#include <cstring>
#include <system_error>
#include <thread>
#include <vector>

namespace {

// Pixels [from, to). Paper is most of a frame: a pixel the same as the one before it (all 64
// bits) is written as that one was.
void Convert(const uint16_t *wide, uint8_t *rgba, int64_t from, int64_t to, const uint8_t *tables, int r, int g, int b)
{
    const uint8_t *red = tables, *green = tables + 1024, *blue = tables + 2048;
    const uint16_t *in = wide + from * 4;
    uint8_t *out = rgba + from * 4;
    uint64_t last = 0;
    uint8_t made[4] = { red[0], green[0], blue[0], 255 };
    for (int64_t i = from; i < to; i++, in += 4, out += 4) {
        uint64_t pixel;
        std::memcpy(&pixel, in, 8);
        if (pixel != last) {
            last = pixel;
            made[0] = red[in[r] >> 6];
            made[1] = green[in[g] >> 6];
            made[2] = blue[in[b] >> 6];
        }
        std::memcpy(out, made, 4);
    }
}

} // namespace

void vb_wide_to_rgba8(const uint16_t *wide, uint8_t *rgba, int64_t pixels, const uint8_t *tables, const int32_t *words)
{
    if (!wide || !rgba || !tables || !words || pixels <= 0) return;
    const int r = words[0] & 3, g = words[1] & 3, b = words[2] & 3;
    // A thread for every quarter of a million pixels, 8 at most (more gain little: memory is the limit).
    const int64_t wanted = std::min<int64_t>({ 8, int64_t(std::max(1u, std::thread::hardware_concurrency())), pixels >> 18 });
    const int threads = int(std::max<int64_t>(1, wanted));
    const int64_t share = pixels / threads;
    std::vector<std::thread> others;
    others.reserve(size_t(threads - 1));
    int64_t from = 0;
    for (int i = 1; i < threads; i++) {
        try {
            others.emplace_back(Convert, wide, rgba, from, from + share, tables, r, g, b);
        } catch (const std::system_error &) {
            break; // no more threads to be had: the rest is done here
        }
        from += share;
    }
    Convert(wide, rgba, from, pixels, tables, r, g, b);
    for (auto &thread : others) thread.join();
}
