#include "link_client.h"

#include "json.h"
#include "link_config.h"
#include "link_socket.h"
#include "link_system.h"
#include "link_view.h"

#include <chrono>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <fstream>
#include <sstream>

namespace attacca {

namespace {

std::mutex sharedMutex;
int sharedCount = 0;
LinkClient* shared = nullptr;

// The most a line from Curator may be: its messages are a few hundred bytes.
constexpr size_t maxInbox = 1 << 20;

using Clock = std::chrono::steady_clock;

struct ViewHostEntry {
    std::function<int ()> bound;
    std::function<std::string ()> capturerId;
};
std::mutex viewHostMutex;
std::map<void*, ViewHostEntry> viewHosts;

}  // namespace

void registerViewHost (void* key, std::function<int ()> bound, std::function<std::string ()> capturerId)
{
    if (!key)
        return;
    std::lock_guard<std::mutex> lock (viewHostMutex);
    viewHosts[key] = { std::move (bound), std::move (capturerId) };
}

void unregisterViewHost (void* key)
{
    if (!key)
        return;
    std::lock_guard<std::mutex> lock (viewHostMutex);
    viewHosts.erase (key);
}

int queryViewHostBound (void* key)
{
    std::lock_guard<std::mutex> lock (viewHostMutex);
    const auto it = viewHosts.find (key);
    return it != viewHosts.end () && it->second.bound ? it->second.bound () : -1;
}

std::string queryViewHostCapturerId (void* key)
{
    std::lock_guard<std::mutex> lock (viewHostMutex);
    const auto it = viewHosts.find (key);
    return it != viewHosts.end () && it->second.capturerId ? it->second.capturerId () : std::string ();
}

struct LinkClient::WakerHolder {
    net::Waker waker;
};

LinkClient& LinkClient::retain ()
{
    std::lock_guard<std::mutex> lock (sharedMutex);
    // Counted once it is made: one that couldn't be (out of memory) leaves none counted.
    if (sharedCount == 0)
        shared = new LinkClient ();
    ++sharedCount;
    return *shared;
}

void LinkClient::release ()
{
    LinkClient* gone = nullptr;
    {
        std::lock_guard<std::mutex> lock (sharedMutex);
        if (--sharedCount == 0)
        {
            gone = shared;
            shared = nullptr;
        }
    }
    delete gone;
}

LinkClient::LinkClient ()
{
    net::begin ();
    waker_ = std::make_unique<WakerHolder> ();
    waker_->waker.open ();
    // Where no thread can be had, no connection: the plug-in goes on without Curator rather than
    // throw into the DAW's call (a document controller's is noexcept), and is made again (and
    // tries again) once every instance has let go of it.
    try
    {
        thread_ = std::thread ([this] { run (); });
    }
    catch (const std::exception&)
    {
    }
}

LinkClient::~LinkClient ()
{
    {
        std::lock_guard<std::mutex> lock (mutex_);
        stop_ = true;
    }
    wakeThread ();
    if (thread_.joinable ())
        thread_.join ();
    if (waker_)
        waker_->waker.closeAll ();
    net::end ();
}

void LinkClient::wakeThread () noexcept
{
    wake_.notify_all ();
    if (waker_)
        waker_->waker.wake ();
}

void LinkClient::publish (const std::string& key, std::string message)
{
    {
        std::lock_guard<std::mutex> lock (mutex_);
        auto& kept = states_[key];
        if (kept == message)
            return;
        kept = message;
        if (fd_.load () >= 0 && !sendAll_)
            outbox_.push_back (std::move (message));
    }
    wakeThread ();
}

void LinkClient::retract (const std::string& key, std::string message)
{
    {
        std::lock_guard<std::mutex> lock (mutex_);
        states_.erase (key);
        if (fd_.load () >= 0 && !sendAll_)
            outbox_.push_back (std::move (message));
    }
    wakeThread ();
}

void LinkClient::answer (const char* type, const std::string& document, const char* kind, const std::string& id, const char* key,
                         const std::string& value, const std::string& req)
{
    JsonWriter w;
    w.object ().field ("t", type).field ("document", document).field (kind, id).field (key, value);
    if (!req.empty ())
        w.field ("req", req);
    w.endObject ();
    send (w.text ());
}

void LinkClient::progress (const std::string& document, const char* kind, const std::string& id, double done, const std::string& req)
{
    JsonWriter w;
    w.object ().field ("t", "progress").field ("document", document).field (kind, id).field ("done", done);
    if (!req.empty ())
        w.field ("req", req);
    w.endObject ();
    send (w.text ());
}

void LinkClient::send (std::string message)
{
    {
        std::lock_guard<std::mutex> lock (mutex_);
        if (fd_.load () < 0)
            return;
        outbox_.push_back (std::move (message));
    }
    wakeThread ();
}

void LinkClient::setTransport (bool playing, double seconds, double quarters, double tempo, const char* document) noexcept
{
    // Wait-free try-lock: if another audio worker core is writing transport right now, skip
    // rather than spinning on a real-time audio thread.
    if (transportWriteLock_.test_and_set (std::memory_order_acquire))
        return;
    char doc[24] {};
    if (document)
        std::strncpy (doc, document, sizeof (doc) - 1);
    uint64_t d0 = 0, d1 = 0, d2 = 0;
    std::memcpy (&d0, doc, 8);
    std::memcpy (&d1, doc + 8, 8);
    std::memcpy (&d2, doc + 16, 8);
    auto sameDouble = [] (double a, double b) noexcept {
        return a == b || (std::isnan (a) && std::isnan (b));
    };
    const bool same = transport_.playing.load (std::memory_order_relaxed) == playing &&
                      sameDouble (transport_.seconds.load (std::memory_order_relaxed), seconds) &&
                      sameDouble (transport_.quarters.load (std::memory_order_relaxed), quarters) &&
                      sameDouble (transport_.tempo.load (std::memory_order_relaxed), tempo) &&
                      transport_.doc0.load (std::memory_order_relaxed) == d0 &&
                      transport_.doc1.load (std::memory_order_relaxed) == d1 &&
                      transport_.doc2.load (std::memory_order_relaxed) == d2;
    if (!same)
    {
        const uint64_t seq = transportSeq_.load (std::memory_order_relaxed);
        transportSeq_.store (seq + 1, std::memory_order_release);
        std::atomic_thread_fence (std::memory_order_release);
        transport_.playing.store (playing, std::memory_order_relaxed);
        transport_.seconds.store (seconds, std::memory_order_relaxed);
        transport_.quarters.store (quarters, std::memory_order_relaxed);
        transport_.tempo.store (tempo, std::memory_order_relaxed);
        transport_.doc0.store (d0, std::memory_order_relaxed);
        transport_.doc1.store (d1, std::memory_order_relaxed);
        transport_.doc2.store (d2, std::memory_order_relaxed);
        transportSeq_.store (seq + 2, std::memory_order_release);
        transportPlaying_.store (playing, std::memory_order_relaxed);
        transportStamp_.fetch_add (1, std::memory_order_release);
    }
    transportWriteLock_.clear (std::memory_order_release);
}

namespace {

std::vector<std::string> linesOf (const std::string& text)
{
    std::vector<std::string> lines;
    size_t at = 0;
    while (!text.empty () && at <= text.size ())
    {
        const size_t end = text.find ('\n', at);
        lines.push_back (text.substr (at, end == std::string::npos ? std::string::npos : end - at));
        if (end == std::string::npos)
            break;
        at = end + 1;
    }
    return lines;
}

}  // namespace

std::string LinkClient::linkedCapturer ()
{
    std::lock_guard<std::mutex> lock (mutex_);
    return linkedCapturer_;
}

void LinkClient::setLinkedCapturer (const std::string& id)
{
    {
        std::lock_guard<std::mutex> lock (mutex_);
        linkedCapturer_ = id;
    }
    JsonWriter w;
    w.object ().field ("t", "link").field ("capturer", id).endObject ();
    publish ("link", w.text ());
}

std::string LinkClient::toldOf (const char* type, const char* key) const
{
    const auto said = told_.find (type);
    const std::string* field = said == told_.end () ? nullptr : fieldOf (said->second, key);
    return field ? *field : std::string ();
}

std::vector<std::pair<std::string, std::string>> LinkClient::inserts ()
{
    std::lock_guard<std::mutex> lock (mutex_);
    const auto ids = linesOf (toldOf ("inserts", "ids")), names = linesOf (toldOf ("inserts", "names"));
    std::vector<std::pair<std::string, std::string>> out;
    for (size_t i = 0; i < ids.size (); ++i)
        out.emplace_back (ids[i], i < names.size () ? names[i] : ids[i]);
    return out;
}

int LinkClient::linked (const std::string& id)
{
    std::lock_guard<std::mutex> lock (mutex_);
    if (!told_.count ("linked") || fd_.load () < 0)
        return -1;
    for (const auto& linked : linesOf (toldOf ("linked", "ids")))
    {
        if (linked == id)
            return 1;
    }
    return 0;
}

std::string LinkClient::followers ()
{
    std::lock_guard<std::mutex> lock (mutex_);
    return toldOf ("followers", "names");
}

int LinkClient::listen (std::function<void (const Message&)> handler)
{
    auto kept = std::make_shared<const Handler> (std::move (handler));
    std::lock_guard<std::mutex> lock (handlersMutex_);
    const int id = nextHandler_++;
    handlers_[id] = std::move (kept);
    return id;
}

void LinkClient::unlisten (int id)
{
    std::shared_ptr<const Handler> gone;  // let go of once the lock is (it may hold anything)
    std::unique_lock<std::mutex> lock (handlersMutex_);
    if (const auto found = handlers_.find (id); found != handlers_.end ())
    {
        gone = std::move (found->second);
        handlers_.erase (found);
    }
    // Inside a handler, on the connection's thread, the call under way is this one's caller (or
    // none is of [id]): waiting would be waiting on itself.
    if (std::this_thread::get_id () != thread_.get_id ())
        handlerDone_.wait (lock, [&] { return calling_ != id; });
}

std::string LinkClient::transportMessage ()
{
    bool playing = false;
    double seconds = 0, quarters = 0, tempo = 0;
    uint64_t d0 = 0, d1 = 0, d2 = 0;
    bool consistent = false;
    for (int tries = 0; tries < 64; ++tries)
    {
        const uint64_t s1 = transportSeq_.load (std::memory_order_acquire);
        if (s1 & 1)
        {
            std::this_thread::yield ();
            continue;
        }
        playing = transport_.playing.load (std::memory_order_relaxed);
        seconds = transport_.seconds.load (std::memory_order_relaxed);
        quarters = transport_.quarters.load (std::memory_order_relaxed);
        tempo = transport_.tempo.load (std::memory_order_relaxed);
        d0 = transport_.doc0.load (std::memory_order_relaxed);
        d1 = transport_.doc1.load (std::memory_order_relaxed);
        d2 = transport_.doc2.load (std::memory_order_relaxed);
        std::atomic_thread_fence (std::memory_order_acquire);
        if (transportSeq_.load (std::memory_order_acquire) == s1)
        {
            consistent = true;
            break;
        }
    }
    if (!consistent)
        return {};
    char document[24] {};
    std::memcpy (document, &d0, 8);
    std::memcpy (document + 8, &d1, 8);
    std::memcpy (document + 16, &d2, 8);
    document[sizeof (document) - 1] = '\0';
    JsonWriter w;
    w.object ()
        .field ("t", "transport")
        .field ("playing", playing)
        .field ("seconds", seconds)
        .field ("quarters", quarters)
        .field ("tempo", tempo);
    if (document[0] != '\0')
        w.field ("document", document);
    w.endObject ();
    return w.text ();
}

bool LinkClient::tryConnect ()
{
    // Curator writes where it listens when it starts, and removes the file when it quits.
    std::ifstream file (fileOf (curatorDataFolder () + "/daw-link.json"));
    if (!file)
        return false;
    std::stringstream text;
    text << file.rdbuf ();
    Message found;
    if (!readFlatObject (text.str (), found))
        return false;
    const long port = std::strtol (found["port"].c_str (), nullptr, 10);
    if (port <= 0 || port > 65535 || found["token"].empty ())
        return false;
    // A Curator that went without removing its file (it crashed): its port may be another
    // program's by now, which would be told the token and held as Curator for good.
    const long curator = std::strtol (found["pid"].c_str (), nullptr, 10);
    if (curator > 0 && processGone (curator))
        return false;

    // A Curator that stops reading (paused in a debugger) mustn't hold this thread for long:
    // two seconds a send at most.
    const net::Socket fd = net::open (2);
    if (fd < 0)
        return false;
    if (!net::connect (fd, static_cast<uint16_t> (port)))
    {
        net::close (fd);
        return false;
    }

    bundledVersion_.store (static_cast<int> (std::strtol (found["build"].c_str (), nullptr, 10)));
    std::lock_guard<std::mutex> lock (mutex_);
    token_ = found["token"];
    inbox_.clear ();
    outbox_.clear ();
    sendAll_ = true;
    sentStamp_ = transportStamp_.load () - 1;  // where the DAW is, said at once
    fd_.store (fd);
    return true;
}

void LinkClient::disconnect ()
{
    const net::Socket fd = fd_.exchange (net::none);
    if (fd >= 0)
        net::close (fd);
    {
        std::lock_guard<std::mutex> lock (mutex_);
        told_.clear ();
        outbox_.clear ();
    }
    // What Curator asked and no longer waits for (it failed it as `disconnected`) is let go: a
    // capture would else wait for the DAW to play its span, its Capturer saying it captures.
    if (fd >= 0)
        deliver ({ { "t", "disconnected" } });
}

void LinkClient::deliver (const Message& message)
{
    // The handlers as they are now, in the order they came (by ID), each called with no lock
    // held, so one may listen, send or let go of handlers, and one let go of on another thread
    // (a DAW closing a document or an instance) holds up no other. One let go of before its turn
    // isn't called; one let go of during its call, from another thread, is waited for there.
    std::vector<std::pair<int, std::shared_ptr<const Handler>>> now;
    {
        std::lock_guard<std::mutex> lock (handlersMutex_);
        now.assign (handlers_.begin (), handlers_.end ());
    }
    for (const auto& [id, handler] : now)
    {
        {
            std::lock_guard<std::mutex> lock (handlersMutex_);
            if (!handlers_.count (id))
                continue;
            calling_ = id;
        }
        // One that throws (out of memory, no thread to be had) has failed what it was asked; on
        // this thread it would end the DAW, and leave unlisten waiting for it.
        try
        {
            (*handler) (message);
        }
        catch (...)
        {
        }
        {
            std::lock_guard<std::mutex> lock (handlersMutex_);
            calling_ = 0;
        }
        handlerDone_.notify_all ();
    }
}

bool LinkClient::sendLine (const std::string& line)
{
    const net::Socket fd = fd_.load ();
    if (fd < 0)
        return false;
    std::string data = line;
    data += '\n';
    size_t sent = 0;
    while (sent < data.size ())
    {
        const long long n = net::send (fd, data.data () + sent, data.size () - sent);
        if (n <= 0)
            return false;
        sent += static_cast<size_t> (n);
    }
    return true;
}

void LinkClient::receive ()
{
    char buffer[4096];
    const long long n = net::receive (fd_.load (), buffer, sizeof buffer);
    if (n <= 0)
    {
        disconnect ();
        return;
    }
    inbox_.append (buffer, static_cast<size_t> (n));
    size_t end;
    while ((end = inbox_.find ('\n')) != std::string::npos)
    {
        const std::string line = inbox_.substr (0, end);
        inbox_.erase (0, end + 1);
        Message message;
        if (!readFlatObject (line, message))
            continue;
        // A state told: kept, for what asks after it.
        if (const std::string* t = fieldOf (message, "t"); t && (*t == "followers" || *t == "linked" || *t == "inserts"))
        {
            std::lock_guard<std::mutex> lock (mutex_);
            told_[*t] = std::move (message);
            continue;
        }
        deliver (message);
    }
    if (inbox_.size () > maxInbox)
        disconnect ();
}

void LinkClient::run ()
{
    Clock::time_point nextTry {};
    Clock::time_point lastTransport {};
    const std::string host = processName ();
    while (true)
    {
        // Told to stop, what is waiting is still sent (a document's "closed" as it goes).
        bool stopping;
        {
            std::lock_guard<std::mutex> lock (mutex_);
            stopping = stop_;
        }

        if (fd_.load () < 0)
        {
            if (stopping)
                break;
            if (Clock::now () >= nextTry)
            {
                nextTry = Clock::now () + std::chrono::seconds (1);
                tryConnect ();
            }
            if (fd_.load () < 0)
            {
                std::unique_lock<std::mutex> lock (mutex_);
                wake_.wait_for (lock, std::chrono::milliseconds (200), [this] { return stop_; });
                continue;
            }
        }

        std::deque<std::string> lines;
        {
            std::lock_guard<std::mutex> lock (mutex_);
            if (sendAll_)
            {
                JsonWriter hello;
                hello.object ()
                    .field ("t", "hello")
                    .field ("protocol", static_cast<double> (LINK_PROTOCOL))
                    .field ("token", token_)
                    .field ("build", static_cast<double> (LINK_VERSION))
                    .field ("host", host)
                    .field ("pid", static_cast<double> (processId ()))
                    .endObject ();
                lines.push_back (hello.text ());
                for (auto& state : states_)
                    lines.push_back (state.second);
                outbox_.clear ();
                sendAll_ = false;
            }
            else
            {
                lines.swap (outbox_);
            }
        }
        bool ok = true;
        for (auto& line : lines)
        {
            if (!(ok = sendLine (line)))
                break;
        }
        if (stopping)
            break;

        const uint32_t stamp = transportStamp_.load (std::memory_order_acquire);
        const auto now = Clock::now ();
        const auto sinceTransport = std::chrono::duration_cast<std::chrono::milliseconds> (now - lastTransport);
        if (ok && stamp != sentStamp_ && sinceTransport >= std::chrono::milliseconds (33))
        {
            const std::string msg = transportMessage ();
            if (!msg.empty ())
            {
                ok = sendLine (msg);
                sentStamp_ = stamp;
                lastTransport = now;
            }
        }
        if (!ok)
        {
            disconnect ();
            continue;
        }

        // Event-driven wait: wakes immediately via [waker_] on publish/send/stop; uses a short
        // timeout only while playing or waiting for the 33 ms transport throttle, and backs off
        // when idle to avoid constant CPU wakeups.
        int waitMs = 200;
        if (stamp != sentStamp_)
            waitMs = std::max (1, 33 - static_cast<int> (sinceTransport.count ()));
        else if (transportPlaying_.load (std::memory_order_relaxed) || sinceTransport < std::chrono::seconds (1))
            waitMs = 33;
        if (const net::Socket fd = fd_.load (); fd >= 0 && net::waitReadable (fd, waker_->waker, waitMs))
            receive ();
    }
    disconnect ();
}

}  // namespace attacca
