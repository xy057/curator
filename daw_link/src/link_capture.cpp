#include "link_capture.h"

#include "json.h"
#include "link_files.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <map>
#include <new>
#include <system_error>
#include <thread>
#include <vector>

namespace attacca {

namespace {

// The Capturers in this process, and how many are capturing.
std::mutex registryMutex;
std::vector<Capturer*> registry;
std::atomic<int> capturing { 0 };

// Before a capture listens, the DAW stopped and this quiet (peak, -80 dBFS) for a quarter of a
// second: what still rings from before (a reverb's tail when the DAW stopped, or what it played
// before it jumped) isn't the mix. Or it doesn't run the Capturer while stopped (a second without
// a block), or it never falls quiet (eight seconds).
constexpr float quietLevel = 1.0e-4f;
constexpr double quietSeconds = 0.25;
constexpr auto idleWait = std::chrono::seconds (1), longestWait = std::chrono::seconds (8);

// Default inactivity timeout once a capture is listening: 30 s after playback stalls, or 60 s
// if the DAW never starts playing at all (prevents hanging forever on a partial pass).
constexpr double defaultStallSeconds = 30.0;
constexpr double defaultStartSeconds = 60.0;

// The audio thread hands what it hears over in blocks of at most this many frames.
constexpr int64_t blockFrames = 512;

}  // namespace

// One capture: song samples [start, start + frames) of what the Capturer hears, as a float WAV
// written where each block belongs as it comes (the DAW may play the span in pieces, or twice),
// done once every frame has been heard. The audio thread puts blocks in a ring; a thread of
// its own writes them out.
struct Capture {
    std::string document, path, req;
    int channels { 2 };
    // Where each channel is heard, the file's in WAV's order: its channel c the DAW's from[c].
    SpeakerLayout layout;
    double rate { 44100 };
    double stallSeconds { defaultStallSeconds };
    double startSeconds { defaultStartSeconds };
    int64_t start { 0 }, frames { 0 };
    int64_t headerBytes { 0 };  // the file's header (RF64's is longer than RIFF's): its samples after it
    std::fstream file;  // the writer's alone, once it runs

    struct Block {
        int64_t at { 0 }, n { 0 };
    };
    size_t slots { 0 };
    std::vector<Block> blocks;
    std::vector<float> samples;
    std::atomic<uint64_t> head { 0 }, tail { 0 };

    // What has been heard: runs of frames, [from, to) keyed by from, none touching another. The
    // span as the DAW plays it is a run or a few, however long (a bit a frame would take 2 GB
    // for a day of 192 kHz).
    std::map<int64_t, int64_t> heard;
    int64_t heardCount { 0 }, heardAtStart { 0 };
    std::atomic<bool> cancel { false };
    std::atomic<bool> overflow { false };
    std::atomic<bool> sawPlaying { false };

    // Whether it keeps what the DAW plays yet (once the DAW stopped and fell quiet); till then,
    // how many frames the DAW has been stopped and quiet, and how many blocks it was given.
    std::atomic<bool> listening { false };
    std::atomic<int64_t> quiet { 0 };
    std::atomic<uint64_t> calls { 0 };

    // The audio thread's side while it doesn't listen yet: how long the DAW is stopped and quiet.
    void wait (const float* const* in, int inChannels, int64_t count, bool playing) noexcept
    {
        calls.fetch_add (1, std::memory_order_relaxed);
        float peak = 0;
        for (int c = 0; !playing && in && c < inChannels; ++c)
        {
            for (int64_t i = 0; in[c] && i < count; ++i)
            {
                const float s = in[c][i];
                // Treat non-finite samples (NaN/Inf from an upstream insert) as non-quiet.
                peak = std::isfinite (s) ? std::max (peak, std::abs (s)) : 1.0f;
            }
        }
        const int64_t q = quiet.load (std::memory_order_relaxed);
        quiet.store (playing || peak >= quietLevel ? 0 : q + count, std::memory_order_relaxed);
    }
    std::thread writer;

    // The audio thread's side: the part of [frames] at song sample [song] inside the span.
    void push (const float* const* in, int inChannels, int64_t count, int64_t song) noexcept
    {
        const int64_t first = std::max (song, start), last = std::min (song + count, start + frames);
        if (first < last)
            sawPlaying.store (true, std::memory_order_relaxed);
        for (int64_t s = first; s < last;)
        {
            const int64_t n = std::min (blockFrames, last - s);
            const uint64_t h = head.load (std::memory_order_relaxed);
            if (h - tail.load (std::memory_order_acquire) >= slots)
            {
                overflow.store (true, std::memory_order_release);
                return;
            }
            const size_t slot = static_cast<size_t> (h % slots);
            blocks[slot] = { s - start, n };
            float* out = samples.data () + slot * static_cast<size_t> (blockFrames * channels);
            const int64_t from = s - song;
            for (int64_t i = 0; i < n; ++i)
            {
                for (int c = 0; c < channels; ++c)
                {
                    // A channel the insert hasn't: its last one again (mono into stereo).
                    const int source = in && inChannels > 0 ? std::min<int> (layout.from[static_cast<size_t> (c)], inChannels - 1) : -1;
                    out[i * channels + c] = source < 0 || !in[source] ? 0.0f : in[source][from + i];
                }
            }
            head.store (h + 1, std::memory_order_release);
            s += n;
        }
    }

    // Marks frames [at, at + n) heard, one run with those it meets or touches (std::bad_alloc
    // where a run can't be had).
    void hear (int64_t at, int64_t n)
    {
        int64_t from = at, to = at + n;
        if (to <= from)
            return;
        auto run = heard.upper_bound (from);
        if (run != heard.begin () && std::prev (run)->second >= from)
            --run;
        for (; run != heard.end () && run->first <= to; run = heard.erase (run))
        {
            from = std::min (from, run->first);
            to = std::max (to, run->second);
            heardCount -= run->second - run->first;
        }
        heard.emplace_hint (run, from, to);
        heardCount += to - from;
    }
};

Capturer::Capturer () : id_ (randomId ()), client_ (LinkClient::retain ())
{
    {
        std::lock_guard<std::mutex> lock (registryMutex);
        registry.push_back (this);
    }
    listener_ = client_.listen ([this] (const Message& m) { onMessage (m); });
    publishAll ();
}

Capturer::~Capturer ()
{
    client_.unlisten (listener_);
    finish ();
    {
        std::lock_guard<std::mutex> lock (registryMutex);
        registry.erase (std::remove (registry.begin (), registry.end (), this), registry.end ());
    }
    publishAll ();
    LinkClient::release ();
}

bool Capturer::busy () noexcept { return capturing.load () > 0; }

bool Capturer::busy (const std::string& id) noexcept
{
    if (id.empty ())
        return busy ();
    std::lock_guard<std::mutex> lock (registryMutex);
    for (const auto* c : registry)
        if (c->id_ == id)
            return c->capturing_.load (std::memory_order_relaxed);
    return false;
}

std::string Capturer::id () const
{
    std::lock_guard<std::mutex> lock (registryMutex);
    return id_;
}

void Capturer::setId (const std::string& id)
{
    if (id.empty ())
        return;
    {
        std::lock_guard<std::mutex> lock (registryMutex);
        if (id == id_)
            return;
        // Another Capturer has it already: this one is a copy (a DAW copies an insert by its
        // state, the ID with it), and keeps the one it was made with. Both by the one ID, both
        // would take each capture asked of it, writing their buses into one file.
        for (const auto* c : registry)
            if (c != this && c->id_ == id)
                return;
        id_ = id;
    }
    publishAll ();
}

void Capturer::setName (const std::string& name)
{
    {
        std::lock_guard<std::mutex> lock (registryMutex);
        if (name == name_)
            return;
        name_ = name;
    }
    publishAll ();
}

void Capturer::prepare (double sampleRate, const SpeakerLayout& layout)
{
    bool changed = false;
    if (sampleRate > 0)
    {
        if (sampleRate_.exchange (sampleRate) != sampleRate)
            changed = true;
    }
    if (layout.channels > 0)
    {
        std::lock_guard<std::mutex> lock (registryMutex);
        if (layout_.channels != layout.channels || layout_.mask != layout.mask || layout_.from != layout.from)
            changed = true;
        layout_ = layout;
    }
    // If the bus format changed while a capture is running, cancel it cleanly instead of writing
    // mismatched sample-rate or channel data into the WAV.
    if (changed)
        requestStop ();
    publishAll ();
}

void Capturer::publishAll ()
{
    // Every Capturer of the process in one message, whichever publishes it.
    JsonWriter w;
    w.object ().field ("t", "capturers").key ("list").array ();
    {
        std::lock_guard<std::mutex> lock (registryMutex);
        for (const auto* c : registry)
            w.object ().field ("id", c->id_).field ("name", c->name_).field ("channels", static_cast<double> (c->layout_.channels)).field ("rate", c->sampleRate_.load ()).endObject ();
    }
    w.endArray ().endObject ();
    client_.publish ("capturers", w.text ());
}

void Capturer::process (const float* const* in, int channels, int64_t frames, bool playing, int64_t songSample) noexcept
{
    // (Both sequentially consistent, as the writer's two are: it lets the capture go once it has
    // taken it away and sees no block under way, and with anything weaker each side could miss
    // the other's word, this one then reading a capture already freed.)
    processing_.fetch_add (1);
    if (Capture* capture = live_.load (); capture && frames > 0)
    {
        if (!capture->listening.load (std::memory_order_acquire))
            capture->wait (in, channels, frames, playing);
        else if (playing)
            capture->push (in, channels, frames, songSample);
    }
    processing_.fetch_sub (1);
}

void Capturer::onMessage (const Message& message)
{
    auto field = [&] (const char* key) { return fieldOf (message, key); };
    const std::string *t = field ("t"), *capturer = field ("capturer"), *document = field ("document");
    // Curator gone: signal any capture under way to stop without blocking the network thread.
    if (t && *t == "disconnected")
        return requestStop ();
    if (!t || !capturer || *capturer != id () || !document)
        return;
    const std::string req = field ("req") ? *field ("req") : std::string ();
    if (*t == "capture" && field ("from") && field ("length"))
    {
        const double from = numberOf (message, "from", 0), length = numberOf (message, "length", 0);
        // What the DAW plays of it (`start`, `end`; the whole of it when unsaid).
        double played = numberOf (message, "start", from);
        double playedEnd = numberOf (message, "end", from + length);
        if (!std::isfinite (played) || !std::isfinite (playedEnd))
            played = from, playedEnd = from + length;
        const double timeout = numberOf (message, "timeout", 0);
        if (std::isfinite (from) && std::isfinite (length))
            start (*document, from, length, field ("name") ? *field ("name") : std::string (), played, playedEnd, req,
                   std::isfinite (timeout) && timeout > 0 ? timeout : 0);
    }
    else if (*t == "cancel")
    {
        requestStop (req);
    }
}

void Capturer::start (const std::string& document, double from, double length, const std::string& name, double played, double playedEnd,
                      const std::string& req, double timeoutSeconds)
{
    std::lock_guard<std::mutex> lock (mutex_);
    const std::string me = id ();
    auto reply = [this, document, me, req] (const char* key, const std::string& value) { client_.answer ("captured", document, "capturer", me, key, value, req); };

    // One at a time: one under way ends first.
    if (capture_)
    {
        capture_->cancel.store (true);
        if (capture_->writer.joinable ())
            capture_->writer.join ();
        capture_.reset ();
    }

    auto capture = std::make_unique<Capture> ();
    capture->document = document;
    capture->req = req;
    if (timeoutSeconds > 0)
    {
        capture->stallSeconds = timeoutSeconds;
        capture->startSeconds = timeoutSeconds;
    }
    {
        std::lock_guard<std::mutex> lock (registryMutex);
        capture->layout = layout_;
    }
    capture->channels = capture->layout.channels;
    capture->rate = sampleRate_.load ();
    capture->start = std::llround (from * capture->rate);
    // (Weighed before it is counted, which a length past any song would overflow; past 4 GB the
    // file is RF64.)
    if (length * capture->rate * capture->channels > static_cast<double> (maxFileSamples))
        return reply ("error", "too long");
    capture->frames = std::llround (length * capture->rate);
    if (capture->frames <= 0)
        return reply ("error", "empty");

    const std::string folder = nativePath (curatorCacheFolder () + "/DAW Link/Captures/" + hashOf (document + "/" + std::to_string (capture->start)));
    makeFolders (folder);
    capture->path = nativePath (folder + "/" + safeName (name.empty () ? "Mix" : name) + ".wav");
    const std::string partial = capture->path + ".part";
    // Its header, then as long as it will be (silence, which costs the disk nothing yet), then
    // open for each block where it belongs.
    std::error_code error;
    {
        std::ofstream made (fileOf (partial), std::ios::binary | std::ios::trunc);
        const std::string header = wavHeader (capture->channels, capture->rate, capture->frames, capture->layout.mask);
        capture->headerBytes = static_cast<int64_t> (header.size ());
        made.write (header.data (), static_cast<std::streamsize> (header.size ()));
        made.close ();
        if (made.fail ())
            error = std::make_error_code (std::errc::io_error);
    }
    if (!error && !setFileLength (partial, capture->headerBytes + capture->frames * capture->channels * 4))
        error = std::make_error_code (std::errc::io_error);
    if (!error)
        capture->file.open (fileOf (partial), std::ios::binary | std::ios::in | std::ios::out);
    if (error || !capture->file.is_open ())
    {
        removeFile (partial);
        return reply ("error", "unwritable");
    }

    // Four seconds of blocks between the audio thread and the file; before song time 0, heard
    // already (silence: no DAW plays there).
    // (Hundreds of megabytes at most: where they can't be had, the capture can't, and the DAW
    // goes on.)
    capture->slots = static_cast<size_t> (std::max<int64_t> (64, std::llround (capture->rate * 4) / blockFrames));
    try
    {
        capture->blocks.resize (capture->slots);
        capture->samples.resize (capture->slots * static_cast<size_t> (blockFrames * capture->channels));
        if (capture->start < 0)
            capture->hear (0, std::min (capture->frames, -capture->start));
        // Outside what the DAW plays (the recording's region), heard already: silence there, so
        // the capture is done once the region was heard, the file still lined up with the recording.
        const int64_t first = std::clamp<int64_t> (std::llround (played * capture->rate) - capture->start, 0, capture->frames);
        const int64_t last = std::clamp<int64_t> (std::llround (playedEnd * capture->rate) - capture->start, first, capture->frames);
        capture->hear (0, first);
        capture->hear (last, capture->frames - last);
    }
    catch (const std::bad_alloc&)
    {
        capture->file.close ();
        removeFile (partial);
        return reply ("error", "out of memory");
    }
    capture->heardAtStart = capture->heardCount;

    Capture* c = capture.get ();
    auto write = [this, c, reply, partial, me, req] {
        bool ok = true, memory = true, timedOut = false, overflowed = false;
        const auto begun = std::chrono::steady_clock::now ();
        auto said = begun, called = begun, lastProgress = begun;
        uint64_t calls = 0;
        int64_t lastHeard = c->heardCount;
        while (!c->cancel.load () && ok && c->heardCount < c->frames)
        {
            if (c->overflow.load (std::memory_order_acquire))
            {
                ok = false;
                overflowed = true;
                break;
            }
            const auto now = std::chrono::steady_clock::now ();
            if (!c->listening.load (std::memory_order_relaxed))
            {
                if (const uint64_t n = c->calls.load (std::memory_order_relaxed); n != calls)
                    calls = n, called = now;
                if (c->quiet.load (std::memory_order_relaxed) >= std::llround (quietSeconds * c->rate) || now - called > idleWait || now - begun > longestWait)
                {
                    // Curator has the DAW play once told.
                    c->listening.store (true, std::memory_order_release);
                    lastProgress = now;
                    JsonWriter ready;
                    ready.object ().field ("t", "ready").field ("document", c->document).field ("capturer", me);
                    if (!req.empty ())
                        ready.field ("req", req);
                    ready.endObject ();
                    client_.send (ready.text ());
                }
            }
            else
            {
                const double limit = c->sawPlaying.load (std::memory_order_relaxed) ? c->stallSeconds : c->startSeconds;
                if (std::chrono::duration<double> (now - lastProgress).count () >= limit)
                {
                    ok = false;
                    timedOut = true;
                    break;
                }
            }
            const uint64_t t = c->tail.load (std::memory_order_relaxed);
            if (t == c->head.load (std::memory_order_acquire))
            {
                std::this_thread::sleep_for (std::chrono::milliseconds (5));
            }
            else
            {
                const size_t slot = static_cast<size_t> (t % c->slots);
                const auto block = c->blocks[slot];
                const float* data = c->samples.data () + slot * static_cast<size_t> (blockFrames * c->channels);
                const size_t bytes = static_cast<size_t> (block.n * c->channels) * sizeof (float);
                c->file.seekp (static_cast<std::streamoff> (c->headerBytes + block.at * c->channels * 4));
                c->file.write (reinterpret_cast<const char*> (data), static_cast<std::streamsize> (bytes));
                ok = c->file.good ();
                try
                {
                    c->hear (block.at, block.n);
                    if (c->heardCount > lastHeard)
                    {
                        lastHeard = c->heardCount;
                        lastProgress = std::chrono::steady_clock::now ();
                    }
                }
                catch (const std::bad_alloc&)
                {
                    ok = memory = false;
                }
                c->tail.store (t + 1, std::memory_order_release);
            }
            if (std::chrono::steady_clock::now () - said > std::chrono::milliseconds (100))
            {
                said = std::chrono::steady_clock::now ();
                client_.progress (c->document, "capturer", me,
                                  static_cast<double> (c->heardCount - c->heardAtStart) / static_cast<double> (std::max<int64_t> (1, c->frames - c->heardAtStart)),
                                  req);
            }
        }
        // The audio thread lets go of it before it goes.
        live_.store (nullptr);
        while (processing_.load () != 0)
            std::this_thread::sleep_for (std::chrono::milliseconds (1));
        std::vector<float> ().swap (c->samples);
        c->file.close ();
        ok = !c->file.fail () && ok;
        const bool whole = ok && c->heardCount >= c->frames;
        if (const std::string put = whole ? putInPlace (partial, c->path) : std::string (); !put.empty ())
        {
            reply ("path", put);
        }
        else
        {
            removeFile (partial);
            reply ("error", c->cancel.load () ? "cancelled" : overflowed ? "overflow" : timedOut ? "timeout" : !memory ? "out of memory" : "unwritable");
        }
        capturing_.store (false, std::memory_order_relaxed);
        capturing.fetch_sub (1);
    };
    capturing_.store (true, std::memory_order_relaxed);
    capturing.fetch_add (1);
    live_.store (c);
    try
    {
        c->writer = std::thread (std::move (write));
    }
    catch (const std::exception&)
    {
        // No memory or thread to be had for it (std::thread throws either): the audio thread lets
        // go of it first, before it goes with [capture].
        live_.store (nullptr);
        while (processing_.load () != 0)
            std::this_thread::yield ();
        capturing_.store (false, std::memory_order_relaxed);
        capturing.fetch_sub (1);
        c->file.close ();
        removeFile (partial);
        return reply ("error", "out of memory");
    }
    capture_ = std::move (capture);
}

void Capturer::requestStop (const std::string& req)
{
    std::lock_guard<std::mutex> lock (mutex_);
    if (capture_ && (req.empty () || capture_->req == req))
        capture_->cancel.store (true);
}

void Capturer::finish ()
{
    std::unique_ptr<Capture> capture;
    {
        std::lock_guard<std::mutex> lock (mutex_);
        capture = std::move (capture_);
    }
    if (!capture)
        return;
    capture->cancel.store (true);
    if (capture->writer.joinable ())
        capture->writer.join ();
}

}  // namespace attacca
