// Attacca's ARA side: a DAW document read for Curator, and its regions played back.
#pragma once

#include "ARA_Library/PlugIn/ARAPlug.h"
#include "link_files.h"

#include <array>
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace attacca {

class LinkClient;
class LinkDocumentController;

// A recording in the DAW: its samples read on demand into a memory-bounded page cache (served by
// the document controller's shared background loader, never one thread per source) so its regions
// play lock-free from any seek position without exhausting RAM, and exports stream directly
// through the host reader at any length.
class LinkAudioSource : public ARA::PlugIn::AudioSource {
public:
    static constexpr int64_t pageFrames = 65536;

    struct Page {
        std::vector<std::unique_ptr<float[]>> channels;
        int64_t frames { 0 };
        uint64_t lastUsed { 0 };
    };

    using ARA::PlugIn::AudioSource::AudioSource;
    ~LinkAudioSource () override;

    // Prepares sample access (on the model thread): creates the HostAudioReader and allocates the
    // lightweight page directory without loading the whole file into RAM.
    void openAccess (LinkDocumentController* controller);
    // Ends sample access (on the model thread): frees cached pages and destroys the HostAudioReader.
    void closeAccess (LinkDocumentController* controller);

    // Audio-thread lock-free access: [pageFor] returns the cached page for [index] (or null on a
    // miss), and [notePlaybackFrame] steers the shared background loader to prefetch ahead of it.
    const Page* pageFor (int64_t index) const noexcept
    {
        if (index < 0 || !pages_)
            return nullptr;
        const int64_t p = index / pageFrames;
        return p < pageCount_ ? pages_[static_cast<size_t> (p)].load (std::memory_order_acquire) : nullptr;
    }
    void notePlaybackFrame (int64_t index) noexcept;

    // Streams [count] frames from [at] into non-interleaved [out] buffers (on an exporter thread):
    // uses cached pages when resident, else reads directly from the HostAudioReader.
    bool readFrames (int64_t at, int64_t count, float* const* out) const;

    // Loader-thread helpers (called only by the controller's single background loader).
    int64_t pageCount () const noexcept { return pageCount_; }
    int64_t wantedPage () const noexcept { return wantedPage_.load (std::memory_order_relaxed); }
    bool isPageLoaded (int64_t page) const noexcept;
    std::unique_ptr<Page> loadPage (int64_t page, uint64_t tick);
    void installPage (int64_t page, std::unique_ptr<Page> data, size_t& totalBytes);
    std::unique_ptr<Page> evictPage (int64_t page, size_t& totalBytes);
    bool findOldestEvictable (int64_t& bestPage, uint64_t& bestTick, int64_t keepAhead) const;

    int channels () const noexcept { return channels_; }
    int64_t frames () const noexcept { return frames_; }
    // Cached speaker layout (computed on the model thread in openAccess so render() stays RT-safe).
    const SpeakerLayout& layout () const noexcept { return layout_; }
    // Why the samples can't be had (out of memory), or empty.
    const std::string& problem () const noexcept { return problem_; }

private:
    LinkDocumentController* controller_ { nullptr };
    int channels_ { 0 };
    int64_t frames_ { 0 };
    int64_t pageCount_ { 0 };
    SpeakerLayout layout_ {};
    std::unique_ptr<std::atomic<Page*>[]> pages_;
    // Owns installed pages (loader thread + closeAccess only, never touched on the audio thread).
    std::vector<std::unique_ptr<Page>> ownedPages_;
    std::atomic<int64_t> wantedPage_ { 0 };
    mutable std::mutex readerMutex_;
    std::unique_ptr<ARA::PlugIn::HostAudioReader> hostReader_;
    std::string problem_;
};

// Plays the regions the host gives an instance, from their sources' cached pages: at the source's
// speed (the plug-in stretches nothing, and says so), with windowed-sinc resampling and smooth
// de-click muting when the host edits the model.
class LinkPlaybackRenderer : public ARA::PlugIn::PlaybackRenderer {
public:
    using ARA::PlugIn::PlaybackRenderer::PlaybackRenderer;

    // On the audio thread: [frames] frames into the [channels] buffers of [out], as the host
    // gives them for this block at [sampleRate], the first at song sample [songSample].
    void render (float* const* out, int channels, double sampleRate, int64_t songSample, int64_t frames, bool playing) noexcept;

protected:
    // ARA 2 allows add/removePlaybackRegion outside beginEditing/endEditing while rendering:
    // isolate audio threads while _playbackRegions mutates.
    void willAddPlaybackRegion (ARA::PlugIn::PlaybackRegion*) noexcept override;
    void didAddPlaybackRegion (ARA::PlugIn::PlaybackRegion*) noexcept override;
    void willRemovePlaybackRegion (ARA::PlugIn::PlaybackRegion*) noexcept override;
    void didRemovePlaybackRegion (ARA::PlugIn::PlaybackRegion*) noexcept override;

private:
    std::array<float, 64> lastOut_ {};
    bool wasMuted_ { false };
};

// One DAW document as Curator sees it. After every edit the host makes it is read whole (the
// tempo map, bar and key signatures and chords of each musical context, the tracks, the
// recordings and the regions placing them in the song) and, when anything differs, published
// to Curator. Curator may ask for a recording as a file, or a track as the song plays it (a
// stem): either is written from the samples read.
class LinkDocumentController : public ARA::PlugIn::DocumentController {
public:
    LinkDocumentController (const ARA::PlugIn::PlugInEntry* entry, const ARA::ARADocumentControllerHostInstance* instance) noexcept;
    ~LinkDocumentController () override;

    static const ARA::ARAFactory* getARAFactory () noexcept;

    // The DAW asking for updates: ARA's library hears it (willNotifyModelUpdates) only from a DAW
    // that gives its model-update interface; this one hears it from every DAW (ARA has each ask).
    void notifyModelUpdates () noexcept override;

    // Renderers stay out of the model while the host edits it (and while samples or regions mutate).
    bool rendererWillAccessModel () noexcept;
    void rendererDidAccessModel () noexcept;
    void lockOutRenderers () noexcept;
    void letRenderersIn () noexcept;
    const std::string& id () const noexcept { return id_; }

    // Shared background page-loader coordination (audio thread calls [requestLoad] lock-free).
    void requestLoad () noexcept { loaderRequested_.store (true, std::memory_order_release); }
    void addActiveSource (LinkAudioSource* source);
    void removeActiveSource (LinkAudioSource* source);
    void noteFreedCacheBytes (size_t bytes);

protected:
    void willBeginEditing () noexcept override;
    void didEndEditing () noexcept override;
    void willNotifyModelUpdates () noexcept override;
    void doUpdateMusicalContextContent (ARA::PlugIn::MusicalContext* context, const ARA::ARAContentTimeRange* range, ARA::ContentUpdateScopes flags) noexcept override;

    ARA::PlugIn::AudioSource* doCreateAudioSource (ARA::PlugIn::Document* document, ARA::ARAAudioSourceHostRef hostRef) noexcept override;
    void doUpdateAudioSourceContent (ARA::PlugIn::AudioSource* source, const ARA::ARAContentTimeRange* range, ARA::ContentUpdateScopes flags) noexcept override;
    void willEnableAudioSourceSamplesAccess (ARA::PlugIn::AudioSource* source, bool enable) noexcept override;
    void didEnableAudioSourceSamplesAccess (ARA::PlugIn::AudioSource* source, bool enable) noexcept override;
    void willDeactivateAudioSourceForUndoHistory (ARA::PlugIn::AudioSource* source, bool deactivate) noexcept override;
    void didDeactivateAudioSourceForUndoHistory (ARA::PlugIn::AudioSource* source, bool deactivate) noexcept override;
    void willDestroyAudioSource (ARA::PlugIn::AudioSource* source) noexcept override;

    void willDestroyDocument (ARA::PlugIn::Document* document) noexcept override;

    bool doRestoreObjectsFromArchive (ARA::PlugIn::HostArchiveReader* reader, const ARA::PlugIn::RestoreObjectsFilter* filter) noexcept override;
    bool doStoreObjectsToArchive (ARA::PlugIn::HostArchiveWriter* writer, const ARA::PlugIn::StoreObjectsFilter* filter) noexcept override;

    ARA::PlugIn::PlaybackRenderer* doCreatePlaybackRenderer () noexcept override;

private:
    std::string snapshot ();
    void publish ();
    void onMessage (const std::map<std::string, std::string>& message);
    // A file Curator asked for: a recording (by persistent ID), or a track as the song plays
    // it ([stem]: by its ID, from song time [from] for [length] seconds), on connection [asked].
    struct ExportJob {
        bool stem { false };
        std::string id;
        std::string req;
        double from { 0 }, length { 0 };
        uint64_t asked { 0 };
    };
    void startPendingExport ();
    void startRecording (const ExportJob& job);
    void startStem (const ExportJob& job);
    void stopExport (const LinkAudioSource* source);
    void runLoader ();
    void stopLoader ();
    void reclaimRetired ();

    std::string id_;
    LinkClient& client_;
    int listener_ { 0 };

    // What Curator asked of the DAW's transport (`play`, `stop`, `seek`; `at`: where, or not a
    // number), noted on the connection's thread and asked of the DAW on its model thread as it
    // asks for updates (askTransport), the latest few in the order they came.
    struct TransportAsk {
        std::string what;
        double at;
    };
    void askTransport ();
    std::mutex transportMutex_;
    std::vector<TransportAsk> transport_;

    // Something changed outside an edit, to be published when the DAW next asks for model
    // updates.
    bool dirty_ { false };

    // Each musical context's tempo map, bar and key signatures and chords (JSON arrays), read
    // as each edit ends: ARA lets the DAW's content be read only then (or as that context is
    // made or updated), so a publish outside an edit says what was read last.
    struct ContextContent {
        std::string tempo { "[]" }, bars { "[]" }, keys { "[]" }, chords { "[]" };
    };
    void readContent ();
    std::map<const ARA::PlugIn::MusicalContext*, ContextContent> content_;

    // Files Curator asked for, and the one being written (one at a time): the recordings it
    // reads ([using_], set before it starts), and whether it is still at it.
    std::mutex exportMutex_;
    std::vector<ExportJob> pending_;
    std::thread exporter_;
    std::vector<const LinkAudioSource*> using_;
    std::atomic<bool> busy_ { false };
    std::atomic<bool> cancelExport_ { false };
    // The file being written, or last ("source:<id>", "track:<id>") and its optional request ID:
    // what Curator's `cancel` of a file ends. Under [exportMutex_].
    std::string exporting_;
    std::string exportingReq_;
    // Which of Curator's connections this is (raised as one ends): a file asked on one gone
    // meanwhile is no one's to write, though it was taken up before word came. Under [exportMutex_].
    uint64_t connection_ { 0 };


    // Shared background page loader for all active sources in this document (bounded total RAM).
    std::mutex loaderMutex_;
    std::condition_variable loaderWake_;
    std::condition_variable loaderIdle_;
    std::thread loader_;
    bool loaderStop_ { false };
    std::vector<LinkAudioSource*> activeSources_;
    LinkAudioSource* loadingSource_ { nullptr };
    size_t totalCachedBytes_ { 0 };
    bool prefetchDone_ { false };
    uint64_t lruTick_ { 1 };
    std::vector<std::unique_ptr<LinkAudioSource::Page>> retiredPages_;
    std::atomic<bool> loaderRequested_ { false };

    std::atomic<bool> renderersMayAccess_ { true };
    std::atomic<int> renderersAccessing_ { 0 };
    int lockouts_ { 0 };
};

}  // namespace attacca
