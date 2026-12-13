// Attacca as an Audio Unit with ARA (Logic Pro).
#include "../link_capture.h"
#include "../link_client.h"
#include "../link_document.h"
#include "../link_view.h"

_Pragma ("GCC diagnostic push")
_Pragma ("GCC diagnostic ignored \"-Wimport-preprocessor-directive-pedantic\"")
#include <AudioUnitSDK/AUEffectBase.h>
_Pragma ("GCC diagnostic pop")

#include "ARA_API/ARAAudioUnit.h"

#include <AudioToolbox/AudioUnitProperties.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

namespace attacca {

namespace {

// A text kept under "attacca" in an Audio Unit's saved state (Attacca: the Capturer linked; a
// Capturer: its ID), and read back.
void saveText (CFPropertyListRef* data, const std::string& text)
{
    if (!data || !*data || CFGetTypeID (*data) != CFDictionaryGetTypeID ())
        return;
    CFStringRef value = CFStringCreateWithCString (kCFAllocatorDefault, text.c_str (), kCFStringEncodingUTF8);
    if (!value)
        return;
    CFDictionarySetValue (static_cast<CFMutableDictionaryRef> (const_cast<void*> (*data)), CFSTR ("attacca"), value);
    CFRelease (value);
}

bool restoredText (CFPropertyListRef data, std::string& text)
{
    if (!data || CFGetTypeID (data) != CFDictionaryGetTypeID ())
        return false;
    const void* value = CFDictionaryGetValue (static_cast<CFDictionaryRef> (data), CFSTR ("attacca"));
    char buffer[512];
    if (!value || CFGetTypeID (value) != CFStringGetTypeID () || !CFStringGetCString (static_cast<CFStringRef> (value), buffer, sizeof buffer, kCFStringEncodingUTF8))
        return false;
    text = buffer;
    return true;
}

}  // namespace

// What both Audio Units are: any layout, the same in as out, with a tail; their window, made
// by a class in Attacca's bundle (the factory tells a Capturer's by the name); the host's
// transport read; what comes in passed out.
class AttaccaEffect : public ausdk::AUEffectBase {
public:
    using AUEffectBase::AUEffectBase;

    UInt32 SupportedNumChannels (const AUChannelInfo** info) override
    {
        static const AUChannelInfo any { -1, -1 };
        if (info)
            *info = &any;
        return 1;
    }

    bool SupportsTail () override { return true; }

    OSStatus GetPropertyInfo (AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, UInt32& size, bool& writable) override
    {
        if (scope == kAudioUnitScope_Global && id == kAudioUnitProperty_CocoaUI)
        {
            writable = false;
            size = sizeof (AudioUnitCocoaViewInfo);
            return noErr;
        }
        return AUEffectBase::GetPropertyInfo (id, scope, element, size, writable);
    }

    OSStatus GetProperty (AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, void* data) override
    {
        if (scope == kAudioUnitScope_Global && id == kAudioUnitProperty_CocoaUI)
        {
            // The window: a class in this bundle that makes it (the host releases both).
            CFBundleRef bundle = CFBundleGetBundleWithIdentifier (CFSTR ("com.curatedscore.attacca.component"));
            if (!bundle)
                return kAudioUnitErr_InvalidProperty;
            auto* info = static_cast<AudioUnitCocoaViewInfo*> (data);
            info->mCocoaAUViewBundleLocation = CFBundleCopyBundleURL (bundle);
            info->mCocoaAUViewClass[0] = CFStringCreateWithCString (kCFAllocatorDefault, statusViewFactoryClass (), kCFStringEncodingUTF8);
            return noErr;
        }
        return AUEffectBase::GetProperty (id, scope, element, data);
    }

protected:
    // Whether the host is playing, and where: by its newer callback where it gives one (the SDK
    // asks only the older). Returns false if the host reports an error or provides no callback.
    bool readTransport (Boolean& playing, Float64& sample)
    {
        const HostCallbackInfo& host = GetHostCallbackInfo ();
        OSStatus status = kAudioUnitErr_NoConnection;
        if (host.transportStateProc2)
            status = host.transportStateProc2 (host.hostUserData, &playing, nullptr, nullptr, &sample, nullptr, nullptr, nullptr);
        else
            status = CallHostTransportState (&playing, nullptr, &sample, nullptr, nullptr, nullptr);
        if (status != noErr)
        {
            playing = false;
            sample = 0;
            return false;
        }
        return true;
    }

    // What comes in, passed out as it is; an output channel nothing comes in for, silent rather
    // than what its buffer last held.
    static void passThrough (const AudioBufferList& in, AudioBufferList& out, UInt32 frames)
    {
        for (UInt32 c = 0; c < out.mNumberBuffers; ++c)
        {
            void* to = out.mBuffers[c].mData;
            const void* from = c < in.mNumberBuffers ? in.mBuffers[c].mData : nullptr;
            if (!to || to == from)
                continue;
            if (from)
                std::memcpy (to, from, sizeof (float) * frames);
            else
                std::memset (to, 0, sizeof (float) * frames);
        }
    }
};

// The audio side: plays the regions it is given (as an ARA playback renderer), else passes
// what comes in; tells Curator where the DAW is playing.
class LinkAudioUnit : public AttaccaEffect {
public:
    explicit LinkAudioUnit (AudioComponentInstance component) : AttaccaEffect (component), client_ (LinkClient::retain ())
    {
        CreateElements ();
        registerViewHost (component, [this] { return extension_.isBoundToARA () ? 1 : 0; }, {});
    }
    ~LinkAudioUnit () override
    {
        unregisterViewHost (GetComponentInstance ());
        LinkClient::release ();
    }

    OSStatus GetPropertyInfo (AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, UInt32& size, bool& writable) override
    {
        if (scope == kAudioUnitScope_Global)
        {
            switch (id)
            {
                case ARA::kAudioUnitProperty_ARAFactory:
                    writable = false;
                    size = sizeof (ARA::ARAAudioUnitFactory);
                    return noErr;
                case ARA::kAudioUnitProperty_ARAPlugInExtensionBindingWithRoles:
                    writable = false;
                    size = sizeof (ARA::ARAAudioUnitPlugInExtensionBinding);
                    return noErr;
                case audioUnitPropertyBoundToARA:
                    writable = false;
                    size = sizeof (UInt32);
                    return noErr;
                default:
                    break;
            }
        }
        return AttaccaEffect::GetPropertyInfo (id, scope, element, size, writable);
    }

    OSStatus GetProperty (AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, void* data) override
    {
        if (scope == kAudioUnitScope_Global)
        {
            switch (id)
            {
                case ARA::kAudioUnitProperty_ARAFactory:
                {
                    auto* factory = static_cast<ARA::ARAAudioUnitFactory*> (data);
                    // The magic number tells this from another use of the same property ID.
                    if (factory->inOutMagicNumber != ARA::kARAAudioUnitMagic)
                        return kAudioUnitErr_InvalidProperty;
                    factory->outFactory = LinkDocumentController::getARAFactory ();
                    return noErr;
                }
                case ARA::kAudioUnitProperty_ARAPlugInExtensionBindingWithRoles:
                {
                    auto* binding = static_cast<ARA::ARAAudioUnitPlugInExtensionBinding*> (data);
                    if (binding->inOutMagicNumber != ARA::kARAAudioUnitMagic)
                        return kAudioUnitErr_InvalidProperty;
                    binding->outPlugInExtension = extension_.bindToARA (binding->inDocumentControllerRef, binding->knownRoles, binding->assignedRoles);
                    if (!binding->outPlugInExtension)
                        return kAudioUnitErr_CannotDoInCurrentContext;
                    return noErr;
                }
                case audioUnitPropertyBoundToARA:
                    // For its window: an instance never bound is on an insert only.
                    *static_cast<UInt32*> (data) = extension_.isBoundToARA () ? 1 : 0;
                    return noErr;
                default:
                    break;
            }
        }
        return AttaccaEffect::GetProperty (id, scope, element, data);
    }

    OSStatus ProcessBufferLists (AudioUnitRenderActionFlags&, const AudioBufferList& in, AudioBufferList& out, UInt32 frames) override
    {
        Boolean playing = false;
        Float64 sample = 0;
        const bool hasTransport = readTransport (playing, sample);
        Float64 beat = -1, tempo = 0;
        if (CallHostBeatAndTempo (&beat, &tempo) != noErr)
            beat = -1, tempo = 0;
        const double rate = GetSampleRate ();
        if (hasTransport)
        {
            const auto* controller = extension_.getDocumentController<LinkDocumentController> ();
            client_.setTransport (playing, rate > 0 ? sample / rate : 0, beat, tempo, controller ? controller->id ().c_str () : nullptr);
        }

        const UInt32 channels = out.mNumberBuffers;
        float* outputs[64];
        const UInt32 n = std::min<UInt32> (channels, 64);
        for (UInt32 c = 0; c < n; ++c)
            outputs[c] = static_cast<float*> (out.mBuffers[c].mData);
        if (auto* renderer = extension_.getPlaybackRenderer<LinkPlaybackRenderer> ())
        {
            renderer->render (outputs, static_cast<int> (n), rate, std::llround (sample), frames, playing);
        }
        else
        {
            passThrough (in, out, frames);
        }
        return noErr;
    }

    OSStatus Render (AudioUnitRenderActionFlags& flags, const AudioTimeStamp& time, UInt32 frames) override
    {
        // A playback renderer has no input to pull: the regions are its sound.
        if (!HasInput (0) && extension_.getPlaybackRenderer<LinkPlaybackRenderer> ())
        {
            AudioBufferList none {};
            none.mNumberBuffers = 0;
            return ProcessBufferLists (flags, none, Output (0).GetBufferList (), frames);
        }
        return AUEffectBase::Render (flags, time, frames);
    }

    // The Attacca Capturer linked (in its window's Capturer menu) kept in the DAW's project.
    OSStatus SaveState (CFPropertyListRef* data) override
    {
        const OSStatus result = AUEffectBase::SaveState (data);
        if (result == noErr)
            saveText (data, client_.linkedCapturer ());
        return result;
    }

    OSStatus RestoreState (CFPropertyListRef data) override
    {
        const OSStatus result = AUEffectBase::RestoreState (data);
        if (std::string id; restoredText (data, id) && !id.empty ())
            client_.setLinkedCapturer (id);
        return result;
    }

private:
    LinkClient& client_;
    ARA::PlugIn::PlugInExtension extension_;
};

// Attacca Capturer: an insert, no ARA, usually the last on the DAW's output. It passes what it
// hears through untouched and keeps it for Curator by song time (link_capture.h).
class CaptureAudioUnit : public AttaccaEffect {
public:
    explicit CaptureAudioUnit (AudioComponentInstance component) : AttaccaEffect (component)
    {
        CreateElements ();
        registerViewHost (component, {}, [this] { return capturer_.id (); });
    }
    ~CaptureAudioUnit () override { unregisterViewHost (GetComponentInstance ()); }

    OSStatus Initialize () override
    {
        const OSStatus result = AUEffectBase::Initialize ();
        prepare ();
        return result;
    }

    // The layouts a host may say its channels are in: any (the AudioUnitSDK takes
    // kAudioChannelLayoutTag_UseChannelDescriptions among them to mean so), Core Audio's usual
    // ones named for a host looking for its own. Unless one says, the Capturer can't tell where a
    // channel of more than two is heard.
    std::vector<AudioChannelLayoutTag> GetChannelLayoutTags (AudioUnitScope scope, AudioUnitElement element) override
    {
        if ((scope != kAudioUnitScope_Input && scope != kAudioUnitScope_Output) || element != 0)
            return AUEffectBase::GetChannelLayoutTags (scope, element);
        std::vector<AudioChannelLayoutTag> tags {
            kAudioChannelLayoutTag_UseChannelDescriptions, kAudioChannelLayoutTag_Mono, kAudioChannelLayoutTag_Stereo, kAudioChannelLayoutTag_StereoHeadphones,
            kAudioChannelLayoutTag_Quadraphonic, kAudioChannelLayoutTag_AudioUnit_4, kAudioChannelLayoutTag_AudioUnit_5, kAudioChannelLayoutTag_AudioUnit_6,
            kAudioChannelLayoutTag_AudioUnit_8, kAudioChannelLayoutTag_AudioUnit_5_0, kAudioChannelLayoutTag_AudioUnit_6_0, kAudioChannelLayoutTag_AudioUnit_7_0,
            kAudioChannelLayoutTag_AudioUnit_7_0_Front, kAudioChannelLayoutTag_AudioUnit_5_1, kAudioChannelLayoutTag_AudioUnit_6_1, kAudioChannelLayoutTag_AudioUnit_7_1,
            kAudioChannelLayoutTag_AudioUnit_7_1_Front, kAudioChannelLayoutTag_MPEG_3_0_A, kAudioChannelLayoutTag_MPEG_3_0_B, kAudioChannelLayoutTag_MPEG_4_0_A,
            kAudioChannelLayoutTag_MPEG_4_0_B, kAudioChannelLayoutTag_MPEG_5_0_A, kAudioChannelLayoutTag_MPEG_5_0_B, kAudioChannelLayoutTag_MPEG_5_0_C,
            kAudioChannelLayoutTag_MPEG_5_0_D, kAudioChannelLayoutTag_MPEG_5_1_A, kAudioChannelLayoutTag_MPEG_5_1_B, kAudioChannelLayoutTag_MPEG_5_1_C,
            kAudioChannelLayoutTag_MPEG_5_1_D, kAudioChannelLayoutTag_MPEG_6_1_A, kAudioChannelLayoutTag_MPEG_7_1_A, kAudioChannelLayoutTag_MPEG_7_1_B,
            kAudioChannelLayoutTag_MPEG_7_1_C, kAudioChannelLayoutTag_Atmos_5_1_2, kAudioChannelLayoutTag_Atmos_5_1_4, kAudioChannelLayoutTag_Atmos_7_1_2,
            kAudioChannelLayoutTag_Atmos_7_1_4, kAudioChannelLayoutTag_Atmos_9_1_6, kAudioChannelLayoutTag_Logic_4_0_A, kAudioChannelLayoutTag_Logic_4_0_B,
            kAudioChannelLayoutTag_Logic_4_0_C, kAudioChannelLayoutTag_Logic_5_0_A, kAudioChannelLayoutTag_Logic_5_0_B, kAudioChannelLayoutTag_Logic_5_0_C,
            kAudioChannelLayoutTag_Logic_5_0_D, kAudioChannelLayoutTag_Logic_5_1_A, kAudioChannelLayoutTag_Logic_5_1_B, kAudioChannelLayoutTag_Logic_5_1_C,
            kAudioChannelLayoutTag_Logic_5_1_D, kAudioChannelLayoutTag_Logic_6_0_A, kAudioChannelLayoutTag_Logic_6_0_B, kAudioChannelLayoutTag_Logic_6_0_C,
            kAudioChannelLayoutTag_Logic_6_1_A, kAudioChannelLayoutTag_Logic_6_1_B, kAudioChannelLayoutTag_Logic_6_1_C, kAudioChannelLayoutTag_Logic_6_1_D,
            kAudioChannelLayoutTag_Logic_7_1_A, kAudioChannelLayoutTag_Logic_7_1_B, kAudioChannelLayoutTag_Logic_7_1_C, kAudioChannelLayoutTag_Logic_7_1_SDDS_A,
            kAudioChannelLayoutTag_Logic_7_1_SDDS_B, kAudioChannelLayoutTag_Logic_7_1_SDDS_C, kAudioChannelLayoutTag_Logic_Atmos_5_1_2, kAudioChannelLayoutTag_Logic_Atmos_5_1_4,
            kAudioChannelLayoutTag_Logic_Atmos_7_1_2, kAudioChannelLayoutTag_Logic_Atmos_7_1_4_A, kAudioChannelLayoutTag_Logic_Atmos_7_1_4_B, kAudioChannelLayoutTag_Logic_Atmos_7_1_6,
        };
        // (Some are others' names too.)
        std::sort (tags.begin (), tags.end ());
        tags.erase (std::unique (tags.begin (), tags.end ()), tags.end ());
        return tags;
    }

    // A layout said (or taken back) once it is set up: the Capturer told.
    OSStatus SetAudioChannelLayout (AudioUnitScope scope, AudioUnitElement element, const AudioChannelLayout* layout) override
    {
        const OSStatus result = AUEffectBase::SetAudioChannelLayout (scope, element, layout);
        if (result == noErr && IsInitialized ())
            prepare ();
        return result;
    }

    OSStatus RemoveAudioChannelLayout (AudioUnitScope scope, AudioUnitElement element) override
    {
        const OSStatus result = AUEffectBase::RemoveAudioChannelLayout (scope, element);
        if (result == noErr && IsInitialized ())
            prepare ();
        return result;
    }

    OSStatus GetPropertyInfo (AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, UInt32& size, bool& writable) override
    {
        if (scope == kAudioUnitScope_Global && id == audioUnitPropertyCapturerID)
        {
            writable = false;
            size = sizeof (CFStringRef);
            return noErr;
        }
        return AttaccaEffect::GetPropertyInfo (id, scope, element, size, writable);
    }

    OSStatus GetProperty (AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, void* data) override
    {
        if (scope == kAudioUnitScope_Global && id == audioUnitPropertyCapturerID)
        {
            // For its window (whether it is linked); the caller releases it.
            *static_cast<CFStringRef*> (data) = CFStringCreateWithCString (kCFAllocatorDefault, capturer_.id ().c_str (), kCFStringEncodingUTF8);
            return noErr;
        }
        return AttaccaEffect::GetProperty (id, scope, element, data);
    }

    // The DAW's channel/bus name ("Stereo Out"): shown in Attacca's Capturer menu.
    OSStatus SetProperty (AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, const void* data, UInt32 size) override
    {
        if (scope == kAudioUnitScope_Global && id == kAudioUnitProperty_ContextName && data && size >= sizeof (CFStringRef))
        {
            const CFStringRef name = *static_cast<const CFStringRef*> (data);
            if (name && CFGetTypeID (name) == CFStringGetTypeID ())
            {
                char buffer[512];
                if (CFStringGetCString (name, buffer, sizeof buffer, kCFStringEncodingUTF8))
                    capturer_.setName (buffer);
            }
            else if (!name)
            {
                capturer_.setName ("");
            }
        }
        return AttaccaEffect::SetProperty (id, scope, element, data, size);
    }

    // Its ID kept in the DAW's project, so the Attacca it was linked to finds it again.
    OSStatus SaveState (CFPropertyListRef* data) override
    {
        const OSStatus result = AUEffectBase::SaveState (data);
        if (result == noErr)
            saveText (data, capturer_.id ());
        return result;
    }

    OSStatus RestoreState (CFPropertyListRef data) override
    {
        const OSStatus result = AUEffectBase::RestoreState (data);
        if (std::string id; restoredText (data, id))
            capturer_.setId (id);
        return result;
    }

    OSStatus ProcessBufferLists (AudioUnitRenderActionFlags&, const AudioBufferList& in, AudioBufferList& out, UInt32 frames) override
    {
        Boolean playing = false;
        Float64 sample = 0;
        const bool hasTransport = readTransport (playing, sample);
        const float* inputs[64];
        const UInt32 n = std::min<UInt32> (in.mNumberBuffers, 64);
        for (UInt32 c = 0; c < n; ++c)
            inputs[c] = static_cast<const float*> (in.mBuffers[c].mData);
        if (hasTransport)
            capturer_.process (inputs, static_cast<int> (n), frames, playing, std::llround (sample));
        passThrough (in, out, frames);
        return noErr;
    }

private:
    // The Capturer told its rate, its channels and where the host says each is heard: by the
    // layout said of what comes in, else of what goes out (the same channels), else none.
    void prepare ()
    {
        const int channels = static_cast<int> (GetNumberOfChannels ());
        for (const ausdk::AUChannelLayout* layout : { &Input (0).ChannelLayout (), &Output (0).ChannelLayout () })
        {
            if (layout->IsValid () && static_cast<int> (layout->NumberChannels ()) == channels)
                return capturer_.prepare (GetSampleRate (), SpeakerLayout::ofCoreAudio (layout->Layout (), channels));
        }
        capturer_.prepare (GetSampleRate (), SpeakerLayout::plain (channels));
    }

    Capturer capturer_;
};

}  // namespace attacca

// The factory functions Info.plist names: AttaccaFactory, AttaccaCapturerFactory.
using Attacca = attacca::LinkAudioUnit;
AUSDK_COMPONENT_ENTRY (ausdk::AUBaseFactory, Attacca)
using AttaccaCapturer = attacca::CaptureAudioUnit;
AUSDK_COMPONENT_ENTRY (ausdk::AUBaseFactory, AttaccaCapturer)
