#include "link_document.h"
#include "link_files.h"

#include "json.h"
#include "link_client.h"
#include "link_config.h"

#include <algorithm>
#include <chrono>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <functional>
#include <new>
#include <random>
#include <system_error>
#include <utility>

namespace attacca {

namespace {

// Global page-cache memory cap per document controller (512 MB across all active sources).
constexpr size_t maxCachedBytes = 512ULL * 1024 * 1024;
constexpr int64_t prefetchAhead = 4;
constexpr int64_t chunkFrames = 32768;
constexpr int64_t fadeFrames = 32;
constexpr double pi = 3.14159265358979323846;

// The most of Curator's asks of the transport kept until the DAW next asks for updates: the oldest
// go first. Seeks one after another (one every 60 ms while Curator's is dragged) are kept as the
// last, so it takes that many plays and stops to fill it.
constexpr size_t maxTransportAsks = 16;

// Where each channel of [source] is heard, as the DAW says (its channel arrangement: a VST3
// speaker arrangement, or Core Audio's layout in an Audio Unit host), for its [channels] read;
// mono the centre and stereo left and right where it says nothing (ARA lets a DAW leave those
// unsaid), more unsaid.
SpeakerLayout layoutOf (const LinkAudioSource& source, int channels)
{
    const ARA::ChannelFormat& format = source.getChannelFormat ();
    if (static_cast<int> (format.getChannelCount ()) == channels && format.getChannelArrangement ())
    {
        if (format.getChannelArrangementDataType () == ARA::kARAChannelArrangementVST3SpeakerArrangement)
            return SpeakerLayout::ofVst3 (*static_cast<const uint64_t*> (format.getChannelArrangement ()), channels);
#if defined(__APPLE__)
        if (format.getChannelArrangementDataType () == ARA::kARAChannelArrangementCoreAudioChannelLayout)
            return SpeakerLayout::ofCoreAudio (*static_cast<const AudioChannelLayout*> (format.getChannelArrangement ()), channels);
#endif
    }
    return SpeakerLayout::plain (channels);
}

std::string hexOf (const void* pointer)
{
    char buffer[24];
    std::snprintf (buffer, sizeof buffer, "%llx", static_cast<unsigned long long> (reinterpret_cast<uintptr_t> (pointer)));
    return buffer;
}

void color (JsonWriter& w, const char* key, const ARA::ARAColor* c)
{
    w.key (key);
    if (!c)
    {
        w.null ();
        return;
    }
    auto byte = [] (float v) { return static_cast<int> (std::lround (std::clamp (v, 0.0f, 1.0f) * 255)); };
    char buffer[8];
    std::snprintf (buffer, sizeof buffer, "#%02x%02x%02x", byte (c->r), byte (c->g), byte (c->b));
    w.string (buffer);
}

void name (JsonWriter& w, const char* key, const char* text)
{
    w.key (key);
    if (text)
        w.string (text);
    else
        w.null ();
}

// The frames [first, last) of a block of [frames] at [rate], its first frame at song sample
// [origin], that song time [from, to) can reach, with a frame to spare either side: no frame
// outside them plays any of it, so none needs a look. (One that isn't a number: the whole block.)
std::pair<int64_t, int64_t> framesWithin (double from, double to, double rate, double origin, int64_t frames)
{
    const double first = std::floor (from * rate - origin) - 1, last = std::ceil (to * rate - origin) + 1;
    const double n = static_cast<double> (frames);
    return { first > 0 ? static_cast<int64_t> (std::min (first, n)) : 0, last < n ? static_cast<int64_t> (std::max (last, 0.0)) : frames };
}

// Maps [sourceChannels] samples (in host order, described by [inLayout]) into [outChannels]
// (described by [outLayout]): preserves speaker mapping when counts match, places stereo on front
// L/R of surround buses (never LFE), and applies ITU-R BS.775 downmix for surround -> stereo/mono.
inline void mixChannels (int sourceChannels, const SpeakerLayout& inLayout, const float* inSample, int outChannels, const SpeakerLayout& outLayout,
                         float* outSample) noexcept
{
    for (int c = 0; c < outChannels; ++c)
        outSample[c] = 0.0f;
    if (sourceChannels <= 0 || outChannels <= 0)
        return;

    if (sourceChannels == outChannels)
    {
        if (inLayout.mask != 0 && outLayout.mask != 0 && inLayout.mask == outLayout.mask)
        {
            for (int w = 0; w < outChannels; ++w)
                outSample[outLayout.hostChannel (w)] = inSample[inLayout.hostChannel (w)];
        }
        else
        {
            for (int c = 0; c < outChannels; ++c)
                outSample[c] = inSample[c];
        }
        return;
    }

    if (sourceChannels == 1)
    {
        const float m = inSample[0];
        if (outChannels == 2)
        {
            outSample[0] = m;
            outSample[1] = m;
        }
        else if (outLayout.mask & 0x4u)
        {
            // Place mono on Centre speaker of a surround bus.
            int w = 0;
            for (int b = 0; b < 2; ++b)
                if (outLayout.mask & (1u << b))
                    ++w;
            outSample[outLayout.hostChannel (w)] = m;
        }
        else
        {
            outSample[0] = m;
            outSample[1] = m;
        }
        return;
    }

    if (sourceChannels == 2 && outChannels == 1)
    {
        outSample[0] = 0.5f * (inSample[0] + inSample[1]);
        return;
    }

    if (sourceChannels == 2 && outChannels > 2)
    {
        // Stereo -> surround: feed Front Left and Front Right only (never LFE/surrounds).
        if ((outLayout.mask & 0x3u) == 0x3u)
        {
            outSample[outLayout.hostChannel (0)] = inSample[0];
            outSample[outLayout.hostChannel (1)] = inSample[1];
        }
        else
        {
            outSample[0] = inSample[0];
            outSample[1] = inSample[1];
        }
        return;
    }

    if (outChannels <= 2)
    {
        // Surround -> stereo/mono: ITU-R BS.775 fold-down excluding LFE (bit 3).
        float left = 0.0f, right = 0.0f;
        constexpr float minus3dB = 0.70710678f;
        if (inLayout.mask != 0)
        {
            int w = 0;
            for (int b = 0; b < 18 && w < sourceChannels; ++b)
            {
                if ((inLayout.mask & (1u << b)) == 0)
                    continue;
                const float v = inSample[inLayout.hostChannel (w++)];
                switch (b)
                {
                    case 0: left += v; break;  // FL
                    case 1: right += v; break;  // FR
                    case 2: case 8: case 11: case 13: case 16:  // C, BC, TC, TFC, TBC
                        left += v * minus3dB;
                        right += v * minus3dB;
                        break;
                    case 3: break;  // LFE excluded
                    case 4: case 6: case 9: case 12: case 15:  // BL, FLC, SL, TFL, TBL
                        left += v * minus3dB;
                        break;
                    case 5: case 7: case 10: case 14: case 17:  // BR, FRC, SR, TFR, TBR
                        right += v * minus3dB;
                        break;
                    default: break;
                }
            }
        }
        else
        {
            for (int c = 0; c < sourceChannels; ++c)
            {
                const float v = inSample[c] / static_cast<float> (sourceChannels);
                left += v;
                right += v;
            }
        }
        if (outChannels == 2)
        {
            outSample[0] = left;
            outSample[1] = right;
        }
        else
        {
            outSample[0] = 0.5f * (left + right);
        }
        return;
    }

    // Multichannel -> multichannel with different counts: route matching WAV speakers by mask.
    if (inLayout.mask != 0 && outLayout.mask != 0)
    {
        int wi = 0, wo = 0;
        for (int b = 0; b < 18; ++b)
        {
            const bool hasIn = (inLayout.mask & (1u << b)) != 0;
            const bool hasOut = (outLayout.mask & (1u << b)) != 0;
            if (hasIn && hasOut && wi < sourceChannels && wo < outChannels)
                outSample[outLayout.hostChannel (wo)] = inSample[inLayout.hostChannel (wi)];
            if (hasIn)
                ++wi;
            if (hasOut)
                ++wo;
        }
        return;
    }

    const int common = std::min (sourceChannels, outChannels);
    for (int c = 0; c < common; ++c)
        outSample[c] = inSample[c];
}

// 8-tap Blackman-windowed sinc weight for fractional offset [x] and low-pass cutoff [cutoff] (<= 1).
inline float sincWeight (double x, double cutoff) noexcept
{
    constexpr double halfTaps = 4.0;
    if (std::abs (x) >= halfTaps)
        return 0.0f;
    const double u = pi * x * cutoff;
    const double s = std::abs (u) < 1e-8 ? 1.0 : std::sin (u) / u;
    const double t = (x + halfTaps) / (2.0 * halfTaps);
    const double w = 0.42 - 0.5 * std::cos (2.0 * pi * t) + 0.08 * std::cos (4.0 * pi * t);
    return static_cast<float> (s * w * cutoff);
}

// A region as it plays its source: [start, end) of the song, [offset] from song time to the
// source's, over what the source holds of it ([sourceStart, sourceEnd)), with its speaker layout.
struct RegionPlay
{
    LinkAudioSource* source;
    SpeakerLayout layout;
    double start, end, offset, sourceStart, sourceEnd;

    static RegionPlay of (const ARA::PlugIn::PlaybackRegion* region) noexcept
    {
        auto* src = region->getAudioModification ()->getAudioSource<LinkAudioSource> ();
        return { src, src->layout (), region->getStartInPlaybackTime (), region->getEndInPlaybackTime (),
                 region->getStartInAudioModificationTime () - region->getStartInPlaybackTime (),
                 std::max (0.0, region->getStartInAudioModificationTime ()), region->getEndInAudioModificationTime () };
    }

    // The song's time between which it may be heard: within the region and the source.
    double from () const noexcept { return std::max (start, sourceStart - offset); }
    double to () const noexcept { return std::min (end, sourceEnd - offset); }

    // What it plays at frames [first, last) of a block, frame i at song time songAt (i), into
    // [channels] (described by [outLayout]): add (i, c, value) for each. Uses [readAt(c, index)]
    // to fetch source samples; direct copy when same-rate and sample-aligned, else 8-tap
    // Blackman-windowed sinc with anti-aliasing cutoff when downsampling.
    template <typename ReadAt, typename SongAt, typename Add>
    void mix (int64_t totalFrames, int channels, const SpeakerLayout& outLayout, double outRate, int64_t first, int64_t last, ReadAt readAt, SongAt songAt,
              Add add) const noexcept
    {
        const double rate = source->getSampleRate ();
        const int sourceChannels = std::min (source->channels (), 64);
        const int outCh = std::min (channels, 64);
        if (sourceChannels <= 0 || outCh <= 0 || totalFrames <= 0 || rate <= 0)
            return;
        const bool sameRate = std::abs (rate - outRate) < 1e-6;
        const double cutoff = outRate > 0 && rate > outRate ? outRate / rate : 1.0;

        float inBuf[64];
        float outBuf[64];
        for (int64_t i = first; i < last; ++i)
        {
            const double song = songAt (i);
            if (song < start || song >= end)
                continue;
            const double at = song + offset;
            if (at < sourceStart || at >= sourceEnd)
                continue;
            const double position = at * rate;
            const int64_t nearest = static_cast<int64_t> (std::llround (position));
            if (sameRate && std::abs (position - static_cast<double> (nearest)) < 1e-5)
            {
                if (nearest < 0 || nearest >= totalFrames)
                    continue;
                for (int c = 0; c < sourceChannels; ++c)
                    inBuf[c] = readAt (c, nearest);
            }
            else
            {
                const int64_t base = static_cast<int64_t> (std::floor (position));
                if (base < 0 || base >= totalFrames)
                    continue;
                float weights[8];
                float weightSum = 0.0f;
                for (int k = 0; k < 8; ++k)
                {
                    weights[k] = sincWeight (position - static_cast<double> (base - 3 + k), cutoff);
                    weightSum += weights[k];
                }
                const float inv = weightSum > 1e-6f ? 1.0f / weightSum : 1.0f;
                for (int c = 0; c < sourceChannels; ++c)
                {
                    float acc = 0.0f;
                    for (int k = 0; k < 8; ++k)
                    {
                        const int64_t idx = std::clamp<int64_t> (base - 3 + k, 0, totalFrames - 1);
                        acc += readAt (c, idx) * weights[k];
                    }
                    inBuf[c] = acc * inv;
                }
            }
            mixChannels (sourceChannels, layout, inBuf, outCh, outLayout, outBuf);
            for (int c = 0; c < outCh; ++c)
                add (i, c, outBuf[c]);
        }
    }
};

}  // namespace

// MARK: - LinkAudioSource

LinkAudioSource::~LinkAudioSource ()
{
    if (controller_)
        closeAccess (controller_);
}

void LinkAudioSource::openAccess (LinkDocumentController* controller)
{
    closeAccess (controller);
    controller_ = controller;
    problem_.clear ();

    const int channels = static_cast<int> (getChannelCount ());
    const int64_t frames = channels > 0 ? getSampleCount () : 0;
    if (frames <= 0)
        return;

    const int64_t pageCount = (frames + pageFrames - 1) / pageFrames;
    std::unique_ptr<std::atomic<Page*>[]> dir (new (std::nothrow) std::atomic<Page*>[static_cast<size_t> (pageCount)]);
    if (!dir)
    {
        problem_ = "out of memory";
        return;
    }
    for (int64_t p = 0; p < pageCount; ++p)
        dir[static_cast<size_t> (p)].store (nullptr, std::memory_order_relaxed);

    // ARA allows creating HostAudioReader only in audio source callbacks (here) or endEditing.
    std::unique_ptr<ARA::PlugIn::HostAudioReader> reader;
    try
    {
        reader = std::make_unique<ARA::PlugIn::HostAudioReader> (this);
    }
    catch (const std::exception&)
    {
        problem_ = "out of memory";
        return;
    }

    {
        std::lock_guard<std::mutex> rlock (readerMutex_);
        hostReader_ = std::move (reader);
    }
    try
    {
        ownedPages_.clear ();
        ownedPages_.resize (static_cast<size_t> (pageCount));
    }
    catch (const std::exception&)
    {
        {
            std::lock_guard<std::mutex> rlock (readerMutex_);
            hostReader_.reset ();
        }
        problem_ = "out of memory";
        return;
    }
    const SpeakerLayout layout = layoutOf (*this, channels);
    wantedPage_.store (0, std::memory_order_relaxed);

    // Swap pointer directory under lockout (microseconds: no sample allocation or I/O here).
    controller->lockOutRenderers ();
    channels_ = channels;
    frames_ = frames;
    pageCount_ = pageCount;
    layout_ = layout;
    pages_ = std::move (dir);
    controller->letRenderersIn ();

    controller->addActiveSource (this);
}

void LinkAudioSource::closeAccess (LinkDocumentController* controller)
{
    if (controller)
        controller->removeActiveSource (this);

    std::unique_ptr<std::atomic<Page*>[]> oldDir;
    std::vector<std::unique_ptr<Page>> oldPages;
    size_t freedBytes = 0;

    if (controller)
        controller->lockOutRenderers ();
    oldDir = std::move (pages_);
    oldPages = std::move (ownedPages_);
    const int ch = channels_;
    channels_ = 0;
    frames_ = 0;
    pageCount_ = 0;
    if (controller)
        controller->letRenderersIn ();

    for (const auto& p : oldPages)
    {
        if (p)
            freedBytes += static_cast<size_t> (p->frames) * static_cast<size_t> (ch) * sizeof (float);
    }
    oldPages.clear ();
    oldDir.reset ();
    if (controller && freedBytes > 0)
        controller->noteFreedCacheBytes (freedBytes);

    {
        std::lock_guard<std::mutex> rlock (readerMutex_);
        hostReader_.reset ();
    }
    controller_ = nullptr;
}

void LinkAudioSource::notePlaybackFrame (int64_t index) noexcept
{
    if (pageCount_ <= 0)
        return;
    if (index < 0)
        index = 0;
    const int64_t p = std::clamp<int64_t> (index / pageFrames, 0, pageCount_ - 1);
    const int64_t prev = wantedPage_.exchange (p, std::memory_order_relaxed);
    if (controller_ && (prev != p || !pageFor (index) || (p + 1 < pageCount_ && !pages_[static_cast<size_t> (p + 1)].load (std::memory_order_acquire))))
        controller_->requestLoad ();
}

bool LinkAudioSource::isPageLoaded (int64_t page) const noexcept
{
    return page >= 0 && page < pageCount_ && pages_ && pages_[static_cast<size_t> (page)].load (std::memory_order_relaxed) != nullptr;
}

std::unique_ptr<LinkAudioSource::Page> LinkAudioSource::loadPage (int64_t page, uint64_t tick)
{
    if (page < 0 || page >= pageCount_ || channels_ <= 0)
        return nullptr;
    const int64_t start = page * pageFrames;
    const int64_t count = std::min (pageFrames, frames_ - start);
    if (count <= 0)
        return nullptr;
    auto data = std::make_unique<Page> ();
    data->frames = count;
    data->lastUsed = tick;
    data->channels.reserve (static_cast<size_t> (channels_));
    std::vector<void*> buffers (static_cast<size_t> (channels_));
    for (int c = 0; c < channels_; ++c)
    {
        std::unique_ptr<float[]> buf (new (std::nothrow) float[static_cast<size_t> (count)] ());
        if (!buf)
            return nullptr;
        buffers[static_cast<size_t> (c)] = buf.get ();
        data->channels.push_back (std::move (buf));
    }
    std::lock_guard<std::mutex> rlock (readerMutex_);
    if (!hostReader_)
        return nullptr;
    if (!hostReader_->readAudioSamples (start, count, buffers.data ()))
    {
        for (int c = 0; c < channels_; ++c)
            std::memset (data->channels[static_cast<size_t> (c)].get (), 0, sizeof (float) * static_cast<size_t> (count));
    }
    return data;
}

void LinkAudioSource::installPage (int64_t page, std::unique_ptr<Page> data, size_t& totalBytes)
{
    if (!data || page < 0 || page >= pageCount_ || !pages_)
        return;
    if (ownedPages_[static_cast<size_t> (page)])
        return;
    Page* raw = data.get ();
    totalBytes += static_cast<size_t> (data->frames) * static_cast<size_t> (channels_) * sizeof (float);
    ownedPages_[static_cast<size_t> (page)] = std::move (data);
    pages_[static_cast<size_t> (page)].store (raw, std::memory_order_release);
}

std::unique_ptr<LinkAudioSource::Page> LinkAudioSource::evictPage (int64_t page, size_t& totalBytes)
{
    if (page < 0 || page >= pageCount_ || !pages_ || !ownedPages_[static_cast<size_t> (page)])
        return nullptr;
    pages_[static_cast<size_t> (page)].store (nullptr, std::memory_order_seq_cst);
    auto gone = std::move (ownedPages_[static_cast<size_t> (page)]);
    const size_t bytes = static_cast<size_t> (gone->frames) * static_cast<size_t> (channels_) * sizeof (float);
    totalBytes = totalBytes >= bytes ? totalBytes - bytes : 0;
    return gone;
}

bool LinkAudioSource::findOldestEvictable (int64_t& bestPage, uint64_t& bestTick, int64_t keepAhead) const
{
    const int64_t w = wantedPage_.load (std::memory_order_relaxed);
    bool found = false;
    for (int64_t p = 0; p < pageCount_; ++p)
    {
        if (p >= w - 1 && p <= w + keepAhead)
            continue;
        const auto& owned = ownedPages_[static_cast<size_t> (p)];
        if (owned && (!found || owned->lastUsed < bestTick))
        {
            bestTick = owned->lastUsed;
            bestPage = p;
            found = true;
        }
    }
    return found;
}

bool LinkAudioSource::readFrames (int64_t at, int64_t count, float* const* out) const
{
    if (channels_ <= 0 || count <= 0)
        return false;
    int64_t done = 0;
    std::vector<void*> ptrs (static_cast<size_t> (channels_));
    while (done < count)
    {
        const int64_t pos = at + done;
        if (pos < 0 || pos >= frames_)
        {
            const int64_t n = pos < 0 ? std::min (count - done, -pos) : (count - done);
            for (int c = 0; c < channels_; ++c)
                std::memset (out[c] + done, 0, sizeof (float) * static_cast<size_t> (n));
            done += n;
            continue;
        }
        const int64_t page = pos / pageFrames;
        const int64_t inPage = pos - page * pageFrames;
        const int64_t n = std::min ({ count - done, pageFrames - inPage, frames_ - pos });
        // Always safe to read directly from HostAudioReader under readerMutex_ (streams arbitrarily
        // long files without ever touching evicted pages).
        std::lock_guard<std::mutex> rlock (readerMutex_);
        if (!hostReader_)
            return false;
        for (int c = 0; c < channels_; ++c)
            ptrs[static_cast<size_t> (c)] = out[c] + done;
        if (!hostReader_->readAudioSamples (pos, n, ptrs.data ()))
            return false;
        done += n;
    }
    return true;
}

// MARK: - LinkPlaybackRenderer

void LinkPlaybackRenderer::willAddPlaybackRegion (ARA::PlugIn::PlaybackRegion*) noexcept
{
    if (auto* controller = getDocumentController<LinkDocumentController> ())
        controller->lockOutRenderers ();
}

void LinkPlaybackRenderer::didAddPlaybackRegion (ARA::PlugIn::PlaybackRegion*) noexcept
{
    if (auto* controller = getDocumentController<LinkDocumentController> ())
        controller->letRenderersIn ();
}

void LinkPlaybackRenderer::willRemovePlaybackRegion (ARA::PlugIn::PlaybackRegion*) noexcept
{
    if (auto* controller = getDocumentController<LinkDocumentController> ())
        controller->lockOutRenderers ();
}

void LinkPlaybackRenderer::didRemovePlaybackRegion (ARA::PlugIn::PlaybackRegion*) noexcept
{
    if (auto* controller = getDocumentController<LinkDocumentController> ())
        controller->letRenderersIn ();
}

void LinkPlaybackRenderer::render (float* const* out, int channels, double sampleRate, int64_t songSample, int64_t frames, bool playing) noexcept
{
    // (As many channels as the host gives buffers for this block, whatever it was set up with.)
    if (!out || channels <= 0 || frames <= 0)
        return;
    for (int c = 0; c < channels; ++c)
    {
        if (!out[c])
            return;
    }
    for (int c = 0; c < channels; ++c)
        std::memset (out[c], 0, sizeof (float) * static_cast<size_t> (frames));
    const int tracked = std::min (channels, 64);
    if (!playing)
    {
        lastOut_.fill (0.0f);
        wasMuted_ = false;
        return;
    }
    const double songRate = sampleRate > 0 ? sampleRate : 44100;

    auto* controller = getDocumentController<LinkDocumentController> ();
    if (!controller->rendererWillAccessModel ())
    {
        // Smooth de-click fade-out when locked out by a host edit.
        const int64_t ramp = std::min (frames, fadeFrames);
        for (int c = 0; c < tracked; ++c)
        {
            const float start = lastOut_[static_cast<size_t> (c)];
            if (start == 0.0f)
                continue;
            for (int64_t i = 0; i < ramp; ++i)
                out[c][i] = start * static_cast<float> (ramp - i) / static_cast<float> (ramp);
            lastOut_[static_cast<size_t> (c)] = 0.0f;
        }
        wasMuted_ = true;
        return;
    }
    const SpeakerLayout outLayout = SpeakerLayout::plain (channels);
    for (const auto* region : getPlaybackRegions ())
    {
        const auto play = RegionPlay::of (region);
        const int64_t total = play.source->frames ();
        if (total <= 0 || play.source->channels () <= 0)
            continue;
        // Only the frames the region can reach: a track of many regions costs a block little.
        const auto [first, last] = framesWithin (play.from (), play.to (), songRate, static_cast<double> (songSample), frames);
        if (first >= last)
            continue;
        // Steer background page prefetch toward where this block is playing.
        const double firstSourceSec = static_cast<double> (songSample + first) / songRate + play.offset;
        play.source->notePlaybackFrame (static_cast<int64_t> (std::floor (firstSourceSec * play.source->getSampleRate ())));
        auto readAt = [src = play.source] (int c, int64_t idx) noexcept -> float {
            const auto* page = src->pageFor (idx);
            return page ? page->channels[static_cast<size_t> (c)][static_cast<size_t> (idx % LinkAudioSource::pageFrames)] : 0.0f;
        };
        play.mix (
            total, channels, outLayout, songRate, first, last, readAt,
            [&] (int64_t i) { return static_cast<double> (songSample + i) / songRate; },
            [out] (int64_t i, int c, float v) { out[c][i] += v; });
    }
    controller->rendererDidAccessModel ();

    if (wasMuted_)
    {
        const int64_t ramp = std::min (frames, fadeFrames);
        for (int c = 0; c < tracked; ++c)
            for (int64_t i = 0; i < ramp; ++i)
                out[c][i] *= static_cast<float> (i + 1) / static_cast<float> (ramp);
        wasMuted_ = false;
    }
    for (int c = 0; c < tracked; ++c)
        lastOut_[static_cast<size_t> (c)] = out[c][frames - 1];
}

// MARK: - LinkDocumentController

LinkDocumentController::LinkDocumentController (const ARA::PlugIn::PlugInEntry* entry, const ARA::ARADocumentControllerHostInstance* instance) noexcept
: ARA::PlugIn::DocumentController (entry, instance),
  id_ (randomId ()),
  client_ (LinkClient::retain ())
{
    listener_ = client_.listen ([this] (const Message& m) { onMessage (m); });
}

LinkDocumentController::~LinkDocumentController ()
{
    if (listener_ != 0)
    {
        client_.unlisten (listener_);
        listener_ = 0;
    }
    stopExport (nullptr);
    stopLoader ();
    // (Closed already: willDestroyDocument comes first, from the host's destroyDocumentController.)
    LinkClient::release ();
}

void LinkDocumentController::willDestroyDocument (ARA::PlugIn::Document*) noexcept
{
    // The host is done with the document (its interfaces are good only until now), though an
    // instance may keep this controller a while: Curator is told now and asks nothing more of
    // it, and what it asked that the DAW wasn't asked yet never is.
    if (listener_ != 0)
    {
        client_.unlisten (listener_);
        listener_ = 0;
    }
    {
        std::lock_guard<std::mutex> lock (transportMutex_);
        transport_.clear ();
    }
    stopExport (nullptr);
    stopLoader ();
    JsonWriter closed;
    closed.object ().field ("t", "closed").field ("id", id_).endObject ();
    client_.retract (id_, closed.text ());
}

void LinkDocumentController::willBeginEditing () noexcept
{
    lockOutRenderers ();
}

void LinkDocumentController::didEndEditing () noexcept
{
    letRenderersIn ();
    // Content may be read now, from endEditing, for every object.
    readContent ();
    publish ();
}

void LinkDocumentController::notifyModelUpdates () noexcept
{
    // A DAW that gives no word of changes still asks (ARA has every DAW ask, outside its edits),
    // but ARA's library takes it up only for one that does: what Curator asked (the transport, a
    // file) would else never be.
    if (!getHostModelUpdateController ())
        willNotifyModelUpdates ();
    ARA::PlugIn::DocumentController::notifyModelUpdates ();
}

void LinkDocumentController::willNotifyModelUpdates () noexcept
{
    // The host calls this on its main thread every so often: what Curator asked since is taken
    // up here, where the model may be read and the DAW asked.
    askTransport ();
    reclaimRetired ();
    {
        std::lock_guard<std::mutex> lock (exportMutex_);
        if (!busy_.load () && exporter_.joinable ())
            exporter_.join ();
    }
    startPendingExport ();
    // What changed outside an edit (a recording's samples let be read, or no longer) is told here,
    // with the song as read when the last edit ended (it may not be read here).
    if (dirty_ && lockouts_ == 0)
        publish ();
}

void LinkDocumentController::doUpdateMusicalContextContent (ARA::PlugIn::MusicalContext*, const ARA::ARAContentTimeRange*, ARA::ContentUpdateScopes) noexcept
{
    dirty_ = true;
}

void LinkDocumentController::doUpdateAudioSourceContent (ARA::PlugIn::AudioSource*, const ARA::ARAContentTimeRange*, ARA::ContentUpdateScopes) noexcept
{
    // The samples change only while they can't be read; they are read again when they can.
}

ARA::PlugIn::AudioSource* LinkDocumentController::doCreateAudioSource (ARA::PlugIn::Document* document, ARA::ARAAudioSourceHostRef hostRef) noexcept
{
    return new LinkAudioSource (document, hostRef);
}

void LinkDocumentController::willEnableAudioSourceSamplesAccess (ARA::PlugIn::AudioSource* source, bool enable) noexcept
{
    if (enable)
        return;
    auto* link = static_cast<LinkAudioSource*> (source);
    stopExport (link);
    link->closeAccess (this);
}

void LinkDocumentController::didEnableAudioSourceSamplesAccess (ARA::PlugIn::AudioSource* source, bool enable) noexcept
{
    // A DAW may do this outside an edit: Curator is told (`access`, `problem`) when the edit
    // ends, or else when the DAW next asks for model updates.
    dirty_ = true;
    if (!enable || source->isDeactivatedForUndoHistory ())
        return;
    auto* link = static_cast<LinkAudioSource*> (source);
    stopExport (link);
    link->openAccess (this);
}

void LinkDocumentController::willDeactivateAudioSourceForUndoHistory (ARA::PlugIn::AudioSource* source, bool deactivate) noexcept
{
    if (!deactivate)
        return;
    auto* link = static_cast<LinkAudioSource*> (source);
    stopExport (link);
    link->closeAccess (this);
}

void LinkDocumentController::didDeactivateAudioSourceForUndoHistory (ARA::PlugIn::AudioSource* source, bool deactivate) noexcept
{
    dirty_ = true;
    if (deactivate || !source->isSampleAccessEnabled ())
        return;
    auto* link = static_cast<LinkAudioSource*> (source);
    link->openAccess (this);
}

void LinkDocumentController::willDestroyAudioSource (ARA::PlugIn::AudioSource* source) noexcept
{
    auto* link = static_cast<LinkAudioSource*> (source);
    stopExport (link);
    link->closeAccess (this);
}

void LinkDocumentController::addActiveSource (LinkAudioSource* source)
{
    std::lock_guard<std::mutex> lock (loaderMutex_);
    if (std::find (activeSources_.begin (), activeSources_.end (), source) == activeSources_.end ())
        activeSources_.push_back (source);
    prefetchDone_ = false;
    if (!loader_.joinable () && !loaderStop_)
    {
        try
        {
            loader_ = std::thread ([this] { runLoader (); });
        }
        catch (const std::exception&)
        {
        }
    }
    loaderRequested_.store (true, std::memory_order_release);
    loaderWake_.notify_all ();
}

void LinkDocumentController::removeActiveSource (LinkAudioSource* source)
{
    std::unique_lock<std::mutex> lock (loaderMutex_);
    activeSources_.erase (std::remove (activeSources_.begin (), activeSources_.end (), source), activeSources_.end ());
    prefetchDone_ = false;
    // Wait until the shared loader finishes any single-page read of [source] before destroying it.
    loaderIdle_.wait (lock, [&] { return loadingSource_ != source; });
}

void LinkDocumentController::noteFreedCacheBytes (size_t bytes)
{
    std::lock_guard<std::mutex> lock (loaderMutex_);
    totalCachedBytes_ = totalCachedBytes_ >= bytes ? totalCachedBytes_ - bytes : 0;
    prefetchDone_ = false;
}

void LinkDocumentController::reclaimRetired ()
{
    if (renderersAccessing_.load (std::memory_order_seq_cst) != 0)
        return;
    std::vector<std::unique_ptr<LinkAudioSource::Page>> gone;
    {
        std::lock_guard<std::mutex> lock (loaderMutex_);
        if (retiredPages_.empty () || renderersAccessing_.load (std::memory_order_seq_cst) != 0)
            return;
        gone.swap (retiredPages_);
    }
}

void LinkDocumentController::stopLoader ()
{
    {
        std::lock_guard<std::mutex> lock (loaderMutex_);
        loaderStop_ = true;
        activeSources_.clear ();
    }
    loaderWake_.notify_all ();
    if (loader_.joinable ())
        loader_.join ();
    std::lock_guard<std::mutex> lock (loaderMutex_);
    retiredPages_.clear ();
    totalCachedBytes_ = 0;
}

void LinkDocumentController::runLoader ()
{
    while (true)
    {
        reclaimRetired ();
        LinkAudioSource* target = nullptr;
        int64_t targetPage = -1;
        bool isPrefetch = false;
        uint64_t tick = 0;

        {
            std::unique_lock<std::mutex> lock (loaderMutex_);
            if (loaderStop_)
                break;

            // Pass 1: priority window [wantedPage, wantedPage + prefetchAhead] for every source.
            for (LinkAudioSource* s : activeSources_)
            {
                const int64_t w = s->wantedPage ();
                const int64_t end = std::min (s->pageCount (), w + prefetchAhead + 1);
                for (int64_t p = w; p < end; ++p)
                {
                    if (!s->isPageLoaded (p))
                    {
                        target = s;
                        targetPage = p;
                        break;
                    }
                }
                if (target)
                    break;
            }

            // Pass 2: if strictly under the global memory cap, opportunistically prefetch a page
            // that fits in the remaining budget without ever evicting existing pages.
            if (!target && !prefetchDone_ && totalCachedBytes_ < maxCachedBytes)
            {
                for (LinkAudioSource* s : activeSources_)
                {
                    const int64_t totalFrames = s->frames ();
                    const size_t ch = static_cast<size_t> (std::max (1, s->channels ()));
                    for (int64_t p = 0; p < s->pageCount (); ++p)
                    {
                        if (!s->isPageLoaded (p))
                        {
                            const int64_t pageLen = std::min (LinkAudioSource::pageFrames, totalFrames - p * LinkAudioSource::pageFrames);
                            const size_t pageBytes = static_cast<size_t> (std::max<int64_t> (0, pageLen)) * ch * sizeof (float);
                            if (totalCachedBytes_ + pageBytes <= maxCachedBytes)
                            {
                                target = s;
                                targetPage = p;
                                isPrefetch = true;
                                break;
                            }
                        }
                    }
                    if (target)
                        break;
                }
                if (!target)
                    prefetchDone_ = true;
            }

            if (!target)
            {
                loaderRequested_.store (false, std::memory_order_relaxed);
                const auto wait = activeSources_.empty () || (prefetchDone_ && retiredPages_.empty ())
                    ? std::chrono::milliseconds (25)
                    : std::chrono::milliseconds (5);
                loaderWake_.wait_for (lock, wait, [&] { return loaderStop_ || loaderRequested_.load (std::memory_order_acquire); });
                continue;
            }

            // Enforce the global memory budget before reading a demand page (Pass 1 only).
            if (!isPrefetch)
            {
                const int64_t pageLen = std::min (LinkAudioSource::pageFrames, target->frames () - targetPage * LinkAudioSource::pageFrames);
                const size_t needBytes = static_cast<size_t> (std::max<int64_t> (0, pageLen)) * static_cast<size_t> (std::max (1, target->channels ())) * sizeof (float);
                while (totalCachedBytes_ + needBytes > maxCachedBytes)
                {
                    LinkAudioSource* victim = nullptr;
                    int64_t victimPage = -1;
                    uint64_t oldest = UINT64_MAX;
                    for (LinkAudioSource* s : activeSources_)
                    {
                        int64_t p = -1;
                        uint64_t t = oldest;
                        if (s->findOldestEvictable (p, t, prefetchAhead) && t < oldest)
                        {
                            oldest = t;
                            victim = s;
                            victimPage = p;
                        }
                    }
                    if (!victim)
                        break;
                    if (auto evicted = victim->evictPage (victimPage, totalCachedBytes_))
                    {
                        retiredPages_.push_back (std::move (evicted));
                        prefetchDone_ = false;
                    }
                }
            }

            loadingSource_ = target;
            tick = ++lruTick_;
        }

        // Read outside loaderMutex_ so source removal or model threads aren't stalled unnecessarily.
        auto loaded = target->loadPage (targetPage, tick);

        {
            std::lock_guard<std::mutex> lock (loaderMutex_);
            if (loaded && std::find (activeSources_.begin (), activeSources_.end (), target) != activeSources_.end ())
                target->installPage (targetPage, std::move (loaded), totalCachedBytes_);
            loadingSource_ = nullptr;
        }
        loaderIdle_.notify_all ();
    }
}

bool LinkDocumentController::doRestoreObjectsFromArchive (ARA::PlugIn::HostArchiveReader*, const ARA::PlugIn::RestoreObjectsFilter*) noexcept
{
    // Attacca keeps nothing in the DAW's project: all it knows, the DAW tells it again.
    return true;
}

bool LinkDocumentController::doStoreObjectsToArchive (ARA::PlugIn::HostArchiveWriter*, const ARA::PlugIn::StoreObjectsFilter*) noexcept
{
    return true;
}

ARA::PlugIn::PlaybackRenderer* LinkDocumentController::doCreatePlaybackRenderer () noexcept
{
    return new LinkPlaybackRenderer (this);
}

// A renderer says it is in, then looks whether it may be; the host's thread says it may not, then
// looks whether one is in. All four sequentially consistent: with anything weaker each could miss
// the other's word, and a renderer would read samples being made anew.
bool LinkDocumentController::rendererWillAccessModel () noexcept
{
    renderersAccessing_.fetch_add (1);
    if (renderersMayAccess_.load ())
        return true;
    renderersAccessing_.fetch_sub (1);
    return false;
}

void LinkDocumentController::rendererDidAccessModel () noexcept
{
    renderersAccessing_.fetch_sub (1);
}

// Both on the host's main thread, and nested (samples made anew inside an edit).
void LinkDocumentController::lockOutRenderers () noexcept
{
    if (lockouts_++ > 0)
        return;
    renderersMayAccess_.store (false);
    while (renderersAccessing_.load () > 0)
        std::this_thread::yield ();
}

void LinkDocumentController::letRenderersIn () noexcept
{
    if (lockouts_ > 0 && --lockouts_ == 0)
        renderersMayAccess_.store (true);
}

// MARK: Publishing

void LinkDocumentController::readContent ()
{
    content_.clear ();
    for (const auto* context : getDocument ()->getMusicalContexts ())
    {
        ContextContent& content = content_[context];

        // The tempo map: pairs of seconds and quarters from the song's start, the tempo
        // constant between them (and before the first, after the last, as next to them).
        JsonWriter w;
        w.array ();
        if (const ARA::PlugIn::HostContentReader<ARA::kARAContentTypeTempoEntries> tempo { context })
        {
            for (ARA::ARAInt32 i = 0; i < tempo.getEventCount (); ++i)
            {
                const auto e = tempo[i];
                w.array ().number (e.timePosition).number (e.quarterPosition).endArray ();
            }
        }
        content.tempo = w.endArray ().text ();

        w = JsonWriter ();
        w.array ();
        if (const ARA::PlugIn::HostContentReader<ARA::kARAContentTypeBarSignatures> bars { context })
        {
            for (ARA::ARAInt32 i = 0; i < bars.getEventCount (); ++i)
            {
                const auto e = bars[i];
                w.array ().number (e.numerator).number (e.denominator).number (e.position).endArray ();
            }
        }
        content.bars = w.endArray ().text ();

        w = JsonWriter ();
        w.array ();
        if (const ARA::PlugIn::HostContentReader<ARA::kARAContentTypeKeySignatures> keys { context })
        {
            for (ARA::ARAInt32 i = 0; i < keys.getEventCount (); ++i)
            {
                const auto e = keys[i];
                w.object ().field ("root", static_cast<double> (e.root)).field ("at", e.position);
                name (w, "name", e.name);
                w.key ("intervals").array ();
                for (auto used : e.intervals)
                    w.number (used);
                w.endArray ().endObject ();
            }
        }
        content.keys = w.endArray ().text ();

        w = JsonWriter ();
        w.array ();
        if (const ARA::PlugIn::HostContentReader<ARA::kARAContentTypeSheetChords> chords { context })
        {
            for (ARA::ARAInt32 i = 0; i < chords.getEventCount (); ++i)
            {
                const auto e = chords[i];
                w.object ().field ("root", static_cast<double> (e.root)).field ("bass", static_cast<double> (e.bass)).field ("at", e.position);
                name (w, "name", e.name);
                w.endObject ();
            }
        }
        content.chords = w.endArray ().text ();
    }
}

std::string LinkDocumentController::snapshot ()
{
    JsonWriter w;
    auto* document = getDocument ();
    w.object ().field ("t", "document").field ("id", id_);
    name (w, "name", document->getName ());
    // Whether the DAW lets Attacca drive its transport (Curator's then does, while following).
    w.field ("playback", getHostPlaybackController () != nullptr);
    // What the DAW gives Attacca of ARA's host interfaces: by these Curator tells whether the
    // DAW can do what it asks of it, never by the DAW's name. Samples ("audio") and the
    // project's archive every ARA host gives; the song ("content": tempo, bars, keys), word of
    // changes ("updates") and its transport ("playback") a host may leave out.
    w.key ("interfaces").array ();
    w.string ("audio").string ("archiving");
    if (getHostContentAccessController ())
        w.string ("content");
    if (getHostModelUpdateController ())
        w.string ("updates");
    if (getHostPlaybackController ())
        w.string ("playback");
    w.endArray ();

    w.key ("contexts").array ();
    for (const auto* context : document->getMusicalContexts ())
    {
        w.object ().field ("id", hexOf (context)).field ("order", static_cast<double> (context->getOrderIndex ()));
        name (w, "name", context->getName ());

        // The song as read when the last edit ended (readContent).
        static const ContextContent none;
        const auto read = content_.find (context);
        const ContextContent& content = read != content_.end () ? read->second : none;
        w.key ("tempo").raw (content.tempo).key ("bars").raw (content.bars).key ("keys").raw (content.keys).key ("chords").raw (content.chords);
        w.endObject ();
    }
    w.endArray ();

    w.key ("tracks").array ();
    for (const auto* track : document->getRegionSequences ())
    {
        w.object ().field ("id", hexOf (track)).field ("order", static_cast<double> (track->getOrderIndex ()));
        name (w, "name", track->getName ());
        color (w, "color", track->getColor ());
        w.field ("context", hexOf (track->getMusicalContext ())).endObject ();
    }
    w.endArray ();

    w.key ("sources").array ();
    for (const auto* source : document->getAudioSources<LinkAudioSource> ())
    {
        w.object ().field ("id", source->getPersistentID ());
        name (w, "name", source->getName ());
        w.field ("rate", source->getSampleRate ())
            .field ("frames", static_cast<double> (source->getSampleCount ()))
            .field ("channels", static_cast<double> (source->getChannelCount ()))
            .field ("access", source->isSampleAccessEnabled ());
        if (!source->problem ().empty ())
            w.field ("problem", source->problem ());
        w.endObject ();
    }
    w.endArray ();

    w.key ("regions").array ();
    for (const auto* source : document->getAudioSources ())
    {
        for (const auto* modification : source->getAudioModifications ())
        {
            for (const auto* region : modification->getPlaybackRegions ())
            {
                w.object ().field ("id", hexOf (region));
                name (w, "name", region->getEffectiveName ());
                color (w, "color", region->getEffectiveColor ());
                // In ARA 2 every region is on a track, the track in a musical context.
                if (const auto* track = region->getRegionSequence ())
                    w.field ("track", hexOf (track)).field ("context", hexOf (track->getMusicalContext ()));
                w.field ("source", source->getPersistentID ())
                    .field ("start", region->getStartInPlaybackTime ())
                    .field ("length", region->getDurationInPlaybackTime ())
                    .field ("from", region->getStartInAudioModificationTime ())
                    .field ("span", region->getDurationInAudioModificationTime ())
                    .endObject ();
            }
        }
    }
    w.endArray ();

    w.endObject ();
    return w.text ();
}

void LinkDocumentController::publish ()
{
    dirty_ = false;
    client_.publish (id_, snapshot ());  // sent only when it differs from the last (LinkClient::publish)
}

// MARK: Files for Curator

namespace {

// Writes a 32-bit float WAV (RF64 past what RIFF holds: [wavHeader]) of [frames] frames of
// [channels] at [rate], each where [mask] says, to [path], through a file beside it put in place
// at the end ([putInPlace]: where it is then, usually [path]); [fill] gives [n] frames from frame
// [at], interleaved, and [progress] hears the share written. Empty when it can't be written or
// [cancel] is set.
std::string writeFloatWav (const std::string& path, int channels, double rate, int64_t frames, uint32_t mask, const std::atomic<bool>& cancel,
                    const std::function<void (float* block, int64_t at, int64_t n)>& fill, const std::function<void (double done)>& progress)
{
    const std::string partial = path + ".part";
    std::ofstream f;
    if (!cancel.load ())
        f.open (fileOf (partial), std::ios::binary | std::ios::trunc);
    bool ok = f.is_open ();
    if (ok)
    {
        const std::string header = wavHeader (channels, rate, frames, mask);
        f.write (header.data (), static_cast<std::streamsize> (header.size ()));

        std::vector<float> block (static_cast<size_t> (chunkFrames * channels));
        auto lastSaid = std::chrono::steady_clock::now ();
        for (int64_t at = 0; at < frames && ok; at += chunkFrames)
        {
            if (cancel.load ())
            {
                ok = false;
                break;
            }
            const int64_t n = std::min (chunkFrames, frames - at);
            fill (block.data (), at, n);
            f.write (reinterpret_cast<const char*> (block.data ()), static_cast<std::streamsize> (sizeof (float) * static_cast<size_t> (n * channels)));
            ok = f.good ();
            if (std::chrono::steady_clock::now () - lastSaid > std::chrono::milliseconds (100))
            {
                lastSaid = std::chrono::steady_clock::now ();
                progress (static_cast<double> (at + n) / static_cast<double> (frames));
            }
        }
        f.close ();
        ok = !f.fail () && ok;
    }
    if (const std::string put = ok ? putInPlace (partial, path) : std::string (); !put.empty ())
        return put;
    removeFile (partial);
    return {};
}

}  // namespace

void LinkDocumentController::onMessage (const Message& message)
{
    // On the connection's thread: only noted here, taken up on the host's main thread.
    auto field = [&] (const char* key) { return fieldOf (message, key); };
    const std::string* t = field ("t");
    // Curator gone: what it asked is no longer awaited (it failed it as `disconnected`), so the
    // DAW isn't asked it after all, and a file being written for it stops (the DAW's main thread
    // lets its writer go as it next asks for updates).
    if (t && *t == "disconnected")
    {
        {
            std::lock_guard<std::mutex> lock (transportMutex_);
            transport_.clear ();
        }
        std::lock_guard<std::mutex> lock (exportMutex_);
        pending_.clear ();
        cancelExport_.store (true);
        ++connection_;
        return;
    }
    const std::string* document = field ("document");
    if (!t || !document || *document != id_)
        return;
    // Curator's transport (following this DAW, or capturing the mix) driving the DAW's: asked of
    // the DAW on its model thread (askTransport), never from here.
    if (*t == "play" || *t == "stop" || *t == "seek")
    {
        const double at = numberOf (message, "at", NAN);
        // (A seek to nowhere asks nothing.)
        if (*t == "seek" && !std::isfinite (at))
            return;
        std::lock_guard<std::mutex> lock (transportMutex_);
        // A seek after a seek: only where the last goes matters, and a play or stop before them
        // is never pushed out by them.
        if (*t == "seek" && !transport_.empty () && transport_.back ().what == "seek")
        {
            transport_.back ().at = at;
            return;
        }
        if (transport_.size () >= maxTransportAsks)
            transport_.erase (transport_.begin ());
        transport_.push_back ({ *t, at });
        return;
    }
    // Curator no longer waits for a file it asked for (Cancel as it is got): not asked of the DAW
    // if still waiting its turn, ended if being written (`exported` or `stemmed` with `error`:
    // `cancelled`). (A Capturer's `cancel` names the Capturer: its own.)
    if (*t == "cancel" && !field ("capturer") && (field ("source") || field ("track")))
    {
        const bool stem = field ("track") != nullptr;
        const std::string id = stem ? *field ("track") : *field ("source");
        const std::string req = field ("req") ? *field ("req") : std::string ();
        std::lock_guard<std::mutex> lock (exportMutex_);
        pending_.erase (std::remove_if (pending_.begin (), pending_.end (),
                                        [&] (const ExportJob& j) {
                                            return req.empty () ? (j.stem == stem && j.id == id) : (j.req == req);
                                        }),
                        pending_.end ());
        const bool matchesCurrent = req.empty () ? (exporting_ == (stem ? "track:" : "source:") + id) : (exportingReq_ == req);
        if (matchesCurrent)
            cancelExport_.store (true);
        return;
    }
    ExportJob job;
    if (field ("req"))
        job.req = *field ("req");
    if (*t == "export" && field ("source"))
    {
        job.id = *field ("source");
    }
    else if (*t == "stem" && field ("track") && field ("from") && field ("length"))
    {
        job.stem = true;
        job.id = *field ("track");
        job.from = numberOf (message, "from", 0);
        job.length = numberOf (message, "length", 0);
        if (!std::isfinite (job.from) || !std::isfinite (job.length))
            return;
    }
    else
    {
        return;
    }
    std::lock_guard<std::mutex> lock (exportMutex_);
    job.asked = connection_;
    pending_.push_back (job);
}

// What Curator asked of the transport since, asked of the DAW now, in the order it came. Here, on
// the DAW's model thread, not on the connection's: a DAW may have its main thread carry out what
// it is asked and wait for it, while closing a document there, which waits for any call of the
// document's handler under way (LinkClient::unlisten). Here the DAW does one, then the other,
// and is never asked for a document it has closed.
void LinkDocumentController::askTransport ()
{
    std::vector<TransportAsk> asked;
    {
        std::lock_guard<std::mutex> lock (transportMutex_);
        asked.swap (transport_);
    }
    auto* playback = getHostPlaybackController ();
    if (!playback)
        return;
    for (const auto& [what, at] : asked)
    {
        if (what != "stop" && std::isfinite (at))
            playback->requestSetPlaybackPosition (std::max (0.0, at));
        if (what == "play")
            playback->requestStartPlayback ();
        else if (what == "stop")
            playback->requestStopPlayback ();
    }
}

void LinkDocumentController::startPendingExport ()
{
    ExportJob job;
    {
        std::lock_guard<std::mutex> lock (exportMutex_);
        if (exporter_.joinable () || pending_.empty ())
            return;
        job = pending_.front ();
        pending_.erase (pending_.begin ());
        cancelExport_.store (false);
        exporting_ = std::string (job.stem ? "track:" : "source:") + job.id;
        exportingReq_ = job.req;
    }
    if (job.stem)
        startStem (job);
    else
        startRecording (job);
}

void LinkDocumentController::startRecording (const ExportJob& job)
{
    const std::string sourceID = job.id, req = job.req;
    auto reply = [this, sourceID, req] (const char* key, const std::string& value) { client_.answer ("exported", id_, "source", sourceID, key, value, req); };

    LinkAudioSource* found = nullptr;
    for (auto* source : getDocument ()->getAudioSources<LinkAudioSource> ())
    {
        if (source->getPersistentID () == sourceID)
            found = source;
    }
    if (!found)
        return reply ("error", "gone");
    if (!found->problem ().empty ())
        return reply ("error", found->problem ());
    if (found->frames () <= 0 || found->channels () <= 0 || !found->isSampleAccessEnabled ())
        return reply ("error", "unreadable");
    if (static_cast<double> (found->frames ()) * found->channels () > static_cast<double> (maxFileSamples))
        return reply ("error", "too long");

    // A folder for each recording (by its ID), the file named as the DAW names the recording:
    // Curator calls the take it makes of it by the file's name.
    const std::string folder = nativePath (curatorCacheFolder () + "/DAW Link/" + hashOf (sourceID));
    makeFolders (folder);
    const char* sourceName = found->getName ();
    const std::string path = nativePath (folder + "/" + safeName (sourceName ? sourceName : "") + ".wav");

    // Its channels in WAV's order, each where the DAW says it is heard (read here, as the DAW asks
    // for updates, where ARA lets the model be read).
    const SpeakerLayout layout = layoutOf (*found, found->channels ());
    const int channels = found->channels ();
    const double rate = found->getSampleRate ();
    const int64_t frames = found->frames ();
    auto write = [this, found, path, reply, sourceID, req, layout, channels, rate, frames] {
        try
        {
            // Stream directly chunk-by-chunk through HostAudioReader (constant ~1 MB RAM at any length).
            std::vector<std::vector<float>> planar (static_cast<size_t> (channels), std::vector<float> (static_cast<size_t> (chunkFrames)));
            std::vector<float*> ptrs (static_cast<size_t> (channels));
            for (int c = 0; c < channels; ++c)
                ptrs[static_cast<size_t> (c)] = planar[static_cast<size_t> (c)].data ();
            bool readFailed = false;
            const std::string written = writeFloatWav (
                path, channels, rate, frames, layout.mask, cancelExport_,
                [found, channels, &layout, &planar, &ptrs, &readFailed] (float* block, int64_t at, int64_t n) {
                    if (readFailed || !found->readFrames (at, n, ptrs.data ()))
                    {
                        readFailed = true;
                        std::fill (block, block + static_cast<size_t> (n * channels), 0.0f);
                        return;
                    }
                    for (int64_t i = 0; i < n; ++i)
                        for (int c = 0; c < channels; ++c)
                            block[static_cast<size_t> (i * channels + c)] = planar[static_cast<size_t> (layout.hostChannel (c))][static_cast<size_t> (i)];
                },
                [this, sourceID, req] (double done) {
                    client_.progress (id_, "source", sourceID, done, req);
                });
            if (readFailed)
            {
                if (!written.empty ())
                    removeFile (written);
                reply ("error", "unreadable");
            }
            else if (!written.empty ())
                reply ("path", written);
            else
                reply ("error", cancelExport_.load () ? "cancelled" : "unwritable");
        }
        catch (const std::bad_alloc&)
        {
            reply ("error", "out of memory");
        }
        catch (const std::exception&)
        {
            reply ("error", "unwritable");
        }
        busy_.store (false);
    };
    std::lock_guard<std::mutex> lock (exportMutex_);
    // (Asked by a Curator gone since it was taken up: no one waits for it.)
    if (job.asked != connection_)
        return;
    if (cancelExport_.load ())
        return reply ("error", "cancelled");
    exporting_ = "source:" + sourceID;
    exportingReq_ = req;
    busy_.store (true);
    try
    {
        using_ = { found };
        exporter_ = std::thread (std::move (write));
    }
    catch (const std::exception&)
    {
        // No memory or thread to be had for it (std::thread throws either): the DAW goes on.
        busy_.store (false);
        using_.clear ();
        reply ("error", "out of memory");
    }
}

void LinkDocumentController::startStem (const ExportJob& job)
{
    const std::string trackID = job.id, req = job.req;
    auto reply = [this, trackID, req] (const char* key, const std::string& value) { client_.answer ("stemmed", id_, "track", trackID, key, value, req); };

    const ARA::PlugIn::RegionSequence* track = nullptr;
    for (const auto* t : getDocument ()->getRegionSequences ())
    {
        if (hexOf (t) == trackID)
            track = t;
    }
    if (!track)
        return reply ("error", "gone");

    // What the track plays, copied out of the model: the thread writing it reads no more of it.
    std::vector<RegionPlay> pieces;
    std::vector<const LinkAudioSource*> sources;
    double rate = 0;
    int channels = 0;
    for (const auto* region : track->getPlaybackRegions ())
    {
        const auto* source = region->getAudioModification ()->getAudioSource<const LinkAudioSource> ();
        if (!source->problem ().empty ())
            return reply ("error", source->problem ());
        if (source->frames () <= 0 || !source->isSampleAccessEnabled ())
            return reply ("error", "unreadable");
        pieces.push_back (RegionPlay::of (region));
        if (std::find (sources.begin (), sources.end (), source) == sources.end ())
            sources.push_back (source);
        rate = std::max (rate, source->getSampleRate ());
        channels = std::max (channels, source->channels ());
    }
    if (pieces.empty ())
        return reply ("error", "empty");
    // (Weighed before it is counted, which a length past any song would overflow.)
    if (job.length * rate * channels > static_cast<double> (maxFileSamples))
        return reply ("error", "too long");
    // Where each channel is heard in WAV order: as the DAW says of its max-channel recordings
    // (each source remaps from its own SpeakerLayout into the file's WAV speaker order).
    SpeakerLayout layout = SpeakerLayout::plain (channels);
    bool first = true;
    for (const auto* source : sources)
    {
        if (source->channels () != channels)
            continue;
        const SpeakerLayout said = layoutOf (*source, channels);
        if (first)
            layout = said;
        else if (said.mask != layout.mask)
            layout = SpeakerLayout::plain (channels);
        first = false;
    }
    // Output WAV layout: channels already in WAV speaker-mask order (from[c] = c).
    SpeakerLayout wavLayout = layout;
    for (int c = 0; c < wavLayout.channels; ++c)
        wavLayout.from[static_cast<size_t> (c)] = static_cast<uint8_t> (c);
    const int64_t frames = static_cast<int64_t> (std::llround (job.length * rate));
    if (frames <= 0)
        return reply ("error", "empty");

    // A folder for each track of each document open, the file named as the DAW names the track.
    const std::string folder = nativePath (curatorCacheFolder () + "/DAW Link/Stems/" + hashOf (id_ + "/" + trackID));
    makeFolders (folder);
    const char* trackName = track->getName ();
    const std::string path = nativePath (folder + "/" + safeName (trackName && *trackName ? trackName : "Track") + ".wav");
    const double from = job.from;

    auto write = [this, pieces, sources, path, reply, trackID, req, rate, channels, frames, from, wavLayout] {
        try
        {
            // Stream each region chunk-by-chunk from HostAudioReader, resampled with windowed sinc
            // and mapped from each source's own speaker layout into WAV channel order.
            bool readFailed = false;
            const std::string written = writeFloatWav (
                path, channels, rate, frames, wavLayout.mask, cancelExport_,
                [&pieces, &wavLayout, rate, channels, from, &readFailed] (float* block, int64_t at, int64_t n) {
                    std::fill (block, block + n * channels, 0.0f);
                    if (readFailed)
                        return;
                    for (const auto& p : pieces)
                    {
                        const auto [first, last] = framesWithin (p.from (), p.to (), rate, from * rate + static_cast<double> (at), n);
                        if (first >= last)
                            continue;
                        const double srcRate = p.source->getSampleRate ();
                        const int64_t srcTotal = p.source->frames ();
                        const int srcCh = p.source->channels ();
                        if (srcRate <= 0 || srcTotal <= 0 || srcCh <= 0)
                            continue;
                        const double t0 = from + static_cast<double> (at + first) / rate + p.offset;
                        const double t1 = from + static_cast<double> (at + last - 1) / rate + p.offset;
                        const int64_t minIdx = std::clamp<int64_t> (static_cast<int64_t> (std::floor (t0 * srcRate)) - 4, 0, srcTotal - 1);
                        const int64_t maxIdx = std::clamp<int64_t> (static_cast<int64_t> (std::ceil (t1 * srcRate)) + 4, minIdx, srcTotal - 1);
                        const int64_t span = maxIdx - minIdx + 1;
                        std::vector<std::vector<float>> planar (static_cast<size_t> (srcCh), std::vector<float> (static_cast<size_t> (span)));
                        std::vector<float*> ptrs (static_cast<size_t> (srcCh));
                        for (int c = 0; c < srcCh; ++c)
                            ptrs[static_cast<size_t> (c)] = planar[static_cast<size_t> (c)].data ();
                        if (!p.source->readFrames (minIdx, span, ptrs.data ()))
                        {
                            readFailed = true;
                            return;
                        }
                        auto readAt = [&planar, minIdx, span] (int c, int64_t idx) noexcept -> float {
                            const int64_t rel = idx - minIdx;
                            return (rel >= 0 && rel < span) ? planar[static_cast<size_t> (c)][static_cast<size_t> (rel)] : 0.0f;
                        };
                        p.mix (
                            srcTotal, channels, wavLayout, rate, first, last, readAt,
                            [&] (int64_t i) { return from + static_cast<double> (at + i) / rate; },
                            [block, channels] (int64_t i, int c, float v) { block[i * channels + c] += v; });
                    }
                },
                [this, trackID, req] (double done) {
                    client_.progress (id_, "track", trackID, done, req);
                });
            if (readFailed)
            {
                if (!written.empty ())
                    removeFile (written);
                reply ("error", "unreadable");
            }
            else if (!written.empty ())
                reply ("path", written);
            else
                reply ("error", cancelExport_.load () ? "cancelled" : "unwritable");
        }
        catch (const std::bad_alloc&)
        {
            reply ("error", "out of memory");
        }
        catch (const std::exception&)
        {
            reply ("error", "unwritable");
        }
        busy_.store (false);
    };
    std::lock_guard<std::mutex> lock (exportMutex_);
    // (Asked by a Curator gone since it was taken up: no one waits for it.)
    if (job.asked != connection_)
        return;
    if (cancelExport_.load ())
        return reply ("error", "cancelled");
    exporting_ = "track:" + trackID;
    exportingReq_ = req;
    busy_.store (true);
    try
    {
        using_ = sources;
        exporter_ = std::thread (std::move (write));
    }
    catch (const std::exception&)
    {
        // No memory or thread to be had for it (std::thread throws either): the DAW goes on.
        busy_.store (false);
        using_.clear ();
        reply ("error", "out of memory");
    }
}

void LinkDocumentController::stopExport (const LinkAudioSource* source)
{
    std::lock_guard<std::mutex> lock (exportMutex_);
    if (!exporter_.joinable ())
        return;
    // Only a file made of [source] stops for it (one finished is let go either way).
    if (source && busy_.load () && std::find (using_.begin (), using_.end (), source) == using_.end ())
        return;
    cancelExport_.store (true);
    exporter_.join ();
    using_.clear ();
}

// MARK: Factory

namespace {

class LinkFactoryConfig : public ARA::PlugIn::FactoryConfig {
public:
    const char* getFactoryID () const noexcept override { return LINK_FACTORY_ID; }
    const char* getPlugInName () const noexcept override { return LINK_NAME; }
    const char* getManufacturerName () const noexcept override { return LINK_VENDOR; }
    const char* getInformationURL () const noexcept override { return LINK_URL; }
    const char* getVersion () const noexcept override { return LINK_VERSION_TEXT; }
    const char* getDocumentArchiveID () const noexcept override { return LINK_ARCHIVE_ID; }
};

}  // namespace

const ARA::ARAFactory* LinkDocumentController::getARAFactory () noexcept
{
    return ARA::PlugIn::PlugInEntry::getPlugInEntry<LinkFactoryConfig, LinkDocumentController> ()->getFactory ();
}

}  // namespace attacca
