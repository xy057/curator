// What Attacca's ARA side and its Capturer both need for the files they write Curator.
#pragma once

#include "link_system.h"

#if defined(__APPLE__)
#include <AudioToolbox/AudioFormat.h>
#endif

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <functional>
#include <iterator>
#include <random>
#include <string>
#include <system_error>
#include <vector>

namespace attacca {

// An ID no other has (a document's, a Capturer's): 16 hex digits.
inline std::string randomId ()
{
    std::random_device device;
    char buffer[24];
    std::snprintf (buffer, sizeof buffer, "%08x%08x", device (), device ());
    return buffer;
}

// A file name of [text]: letters, digits, spaces and a few marks; at most 60 bytes, of whole
// characters (a name cut inside one isn't UTF-8, and macOS makes no file by such a name), a
// byte that is no character's left out. Never one of the names Windows keeps for its devices
// ("CON", "COM1", "COM¹": a file so named, whatever follows its dot, is the device there).
inline std::string safeName (const std::string& text)
{
    std::string out;
    for (size_t i = 0; i < text.size ();)
    {
        const unsigned char c = static_cast<unsigned char> (text[i]);
        // The character here: one byte, or a UTF-8 lead byte and those that follow it.
        const size_t n = c < 0x80 ? 1 : c < 0xc2 ? 0 : c < 0xe0 ? 2 : c < 0xf0 ? 3 : c < 0xf5 ? 4 : 0;
        bool whole = n > 0 && i + n <= text.size ();
        for (size_t k = 1; whole && k < n; ++k)
            whole = (static_cast<unsigned char> (text[i + k]) & 0xc0) == 0x80;
        // No character's either: written longer than it need be, or a UTF-16 surrogate's (as a
        // name converted naively from UTF-16 has them), or past U+10FFFF. Windows can't name a
        // file by one.
        if (whole && n > 2)
        {
            const unsigned char second = static_cast<unsigned char> (text[i + 1]);
            whole = !(c == 0xe0 && second < 0xa0) && !(c == 0xed && second >= 0xa0) && !(c == 0xf0 && second < 0x90) && !(c == 0xf4 && second >= 0x90);
        }
        if (!whole)
        {
            ++i;
            continue;
        }
        if (out.size () + n > 60)
            break;
        if (n > 1 || std::isalnum (c) || c == ' ' || c == '-' || c == '_' || c == '.')
            out.append (text, i, n);
        i += n;
    }
    while (!out.empty () && (out.front () == '.' || out.front () == ' '))
        out.erase (out.begin ());
#if defined(_WIN32)
    std::string stem = out.substr (0, out.find ('.'));
    while (!stem.empty () && stem.back () == ' ')
        stem.pop_back ();
    for (char& c : stem)
    {
        if (c >= 'a' && c <= 'z')
            c = static_cast<char> (c - 'a' + 'A');
    }
    // COM and LPT with a digit, or with a superscript one, two or three (two bytes in UTF-8).
    const bool port = stem.compare (0, 3, "COM") == 0 || stem.compare (0, 3, "LPT") == 0;
    const bool numbered = port && ((stem.size () == 4 && stem[3] >= '0' && stem[3] <= '9') ||
                                   (stem.size () == 5 && (stem.compare (3, 2, "\xc2\xb9") == 0 || stem.compare (3, 2, "\xc2\xb2") == 0 || stem.compare (3, 2, "\xc2\xb3") == 0)));
    if (stem == "CON" || stem == "PRN" || stem == "AUX" || stem == "NUL" || numbered)
        out.insert (out.begin (), '_');
#endif
    return out.empty () ? std::string ("Recording") : out;
}

// [path] and every folder above it made, where they aren't there.
inline void makeFolders (const std::string& path)
{
    std::error_code error;
    std::filesystem::create_directories (fileOf (path), error);
}

// The file [from] put in place as [to], instead of any there: where it is now, or empty when it
// can't be put. Windows lets no file take the place of one a program has open (Curator plays a
// recording from the file the plug-in wrote, and may ask for it again): it then goes by the same
// name into a folder beside [to]'s ("<folder> 2", "<folder> 3", …), the first that takes it.
inline std::string putInPlace (const std::string& from, const std::string& to)
{
    const std::filesystem::path file = fileOf (from), wanted = fileOf (to);
    std::error_code error;
    std::filesystem::rename (file, wanted, error);
    if (!error)
        return to;
    // Nothing to put in place (another writer's took it): no folders beside [to]'s are made for it.
    if (!std::filesystem::exists (file, error))
        return {};
    for (int i = 2; i <= 50 && std::filesystem::exists (wanted, error); ++i)
    {
        std::filesystem::path folder = wanted.parent_path ();
        folder += " " + std::to_string (i);
        const std::filesystem::path beside = folder / wanted.filename ();
        std::filesystem::create_directories (folder, error);
        std::filesystem::rename (file, beside, error);
        if (!error)
            return pathOf (beside);
    }
    return {};
}

inline void removeFile (const std::string& path)
{
    std::error_code error;
    std::filesystem::remove (fileOf (path), error);
}

// 16 hex digits naming [text] in a folder's name.
inline std::string hashOf (const std::string& text)
{
    char hash[24];
    std::snprintf (hash, sizeof hash, "%016llx", static_cast<unsigned long long> (std::hash<std::string> {} (text)));
    return hash;
}

// The most samples a file written for Curator holds (a stem, a capture): a day of eight channels
// at 192 kHz (531 GB), far past any song and short of overflowing what counts its bytes.
constexpr int64_t maxFileSamples = int64_t { 24 } * 3600 * 192000 * 8;

// Where each channel of a file is heard, as a WAV says it (WAVE_FORMAT_EXTENSIBLE's
// dwChannelMask): a bit a speaker (front left 0x1, front right 0x2, centre 0x4, LFE 0x8, back
// left 0x10 and right 0x20, left and right of centre 0x40 and 0x80, back centre 0x100, side left
// 0x200 and right 0x400, top centre 0x800, top front left, centre and right 0x1000 to 0x4000, top
// back left, centre and right 0x8000 to 0x20000), the file's channels on those it has in the
// order of their bits, any after them on none (one WAV has no bit for: VST3's top sides, a second
// LFE, an ambisonic one). VST3's speakers are these bits (Steinberg made them so), Core Audio's
// labels these bits and one (kAudioChannelLabel_Left is 1).
struct SpeakerLayout {
    int channels { 0 };
    uint32_t mask { 0 };
    // The file's channel c is the host's from[c] (a host may give them in another order: an Audio
    // Unit's 5.0 is L R Ls Rs C, a WAV's L R C Ls Rs).
    std::array<uint8_t, 64> from {};

    // The host's channel the file's [c] is: past the 64 a layout holds, as they come.
    int hostChannel (int c) const noexcept { return c < channels ? from[static_cast<size_t> (c)] : c; }

    // [channels] (at most 64) whose speakers are [speakers] (each one's bit, or -1 for none WAV
    // has): one said twice is on none after the first.
    static SpeakerLayout of (const int* speakers, int channels)
    {
        SpeakerLayout layout;
        layout.channels = std::clamp (channels, 0, 64);
        int bit[64];
        for (int c = 0; c < layout.channels; ++c)
        {
            const int b = speakers[c];
            bit[c] = b >= 0 && b < 18 && (layout.mask & (1u << b)) == 0 ? b : -1;
            if (bit[c] >= 0)
                layout.mask |= 1u << b;
        }
        int n = 0;
        for (int b = 0; b < 18; ++b)
        {
            for (int c = 0; c < layout.channels; ++c)
            {
                if (bit[c] == b)
                    layout.from[static_cast<size_t> (n++)] = static_cast<uint8_t> (c);
            }
        }
        for (int c = 0; c < layout.channels; ++c)
        {
            if (bit[c] < 0)
                layout.from[static_cast<size_t> (n++)] = static_cast<uint8_t> (c);
        }
        return layout;
    }

    // [channels] the host says nothing of: mono the centre, stereo left and right; more on none,
    // as they come (a reader then takes them in its own order for so many).
    static SpeakerLayout plain (int channels)
    {
        int speakers[64];
        for (int c = 0; c < 64; ++c)
            speakers[c] = channels == 1 ? 2 : channels == 2 ? c : -1;
        return of (speakers, channels);
    }

    // A VST3 bus's (Steinberg::Vst::SpeakerArrangement: a bit a speaker, its channels in the order
    // of their bits): mono (kSpeakerM, bit 19) the centre.
    static SpeakerLayout ofVst3 (uint64_t arrangement, int channels)
    {
        int speakers[64];
        int c = 0;
        for (int b = 0; b < 64 && c < 64; ++b)
        {
            if ((arrangement >> b) & 1)
                speakers[c++] = b < 18 ? b : b == 19 ? 2 : -1;
        }
        for (; c < 64; ++c)
            speakers[c] = -1;
        return of (speakers, channels);
    }

#if defined(__APPLE__)
    // A Core Audio layout's (an Audio Unit host's, or ARA's in Logic): by its channels' labels,
    // as it describes them or as Core Audio does for its tag or bitmap (Core Audio's bitmap bits
    // are WAV's). Its labels are WAV's bits and one; a rear pair (Rls Rrs) is the back, and the
    // surround pair beside it (Ls Rs) then the sides, as Core Audio's 7.0, 7.1 and Atmos layouts
    // have them (L R C LFE Ls Rs Rls Rrs: WAV's 7.1); mono the centre; a matrixed, binaural or
    // headphones pair the front.
    static SpeakerLayout ofCoreAudio (const AudioChannelLayout& layout, int channels)
    {
        int speakers[64];
        std::fill (std::begin (speakers), std::end (speakers), -1);
        if (layout.mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelBitmap)
        {
            int c = 0;
            for (int b = 0; b < 32 && c < 64; ++b)
            {
                if ((layout.mChannelBitmap >> b) & 1)
                    speakers[c++] = b < 18 ? b : -1;
            }
            return of (speakers, channels);
        }
        const AudioChannelLayout* described = &layout;
        std::vector<AudioChannelLayout> expanded;
        if (layout.mChannelLayoutTag != kAudioChannelLayoutTag_UseChannelDescriptions)
        {
            const AudioChannelLayoutTag tag = layout.mChannelLayoutTag;
            UInt32 size = 0;
            described = nullptr;
            if (AudioFormatGetPropertyInfo (kAudioFormatProperty_ChannelLayoutForTag, sizeof tag, &tag, &size) == noErr && size >= sizeof (AudioChannelLayout))
            {
                expanded.resize (size / sizeof (AudioChannelLayout) + 1);
                if (AudioFormatGetProperty (kAudioFormatProperty_ChannelLayoutForTag, sizeof tag, &tag, &size, expanded.data ()) == noErr)
                    described = expanded.data ();
            }
        }
        if (!described)
            return of (speakers, channels);
        const int n = static_cast<int> (std::min<UInt32> (described->mNumberChannelDescriptions, 64));
        bool rear = false;
        for (int c = 0; c < n; ++c)
        {
            const AudioChannelLabel label = described->mChannelDescriptions[c].mChannelLabel;
            rear = rear || label == kAudioChannelLabel_RearSurroundLeft || label == kAudioChannelLabel_RearSurroundRight;
        }
        for (int c = 0; c < n; ++c)
        {
            const AudioChannelLabel label = described->mChannelDescriptions[c].mChannelLabel;
            int b = label >= kAudioChannelLabel_Left && label <= kAudioChannelLabel_TopBackRight ? static_cast<int> (label) - 1 : -1;
            if (rear && (label == kAudioChannelLabel_LeftSurround || label == kAudioChannelLabel_RightSurround))
                b = label == kAudioChannelLabel_LeftSurround ? 9 : 10;
            switch (label)
            {
                case kAudioChannelLabel_RearSurroundLeft:
                case kAudioChannelLabel_LeftBackSurround: b = 4; break;
                case kAudioChannelLabel_RearSurroundRight:
                case kAudioChannelLabel_RightBackSurround: b = 5; break;
                case kAudioChannelLabel_LeftSideSurround: b = 9; break;
                case kAudioChannelLabel_RightSideSurround: b = 10; break;
                case kAudioChannelLabel_Mono: b = 2; break;
                case kAudioChannelLabel_CenterSurroundDirect: b = 8; break;
                case kAudioChannelLabel_LeftTopRear: b = 15; break;
                case kAudioChannelLabel_CenterTopRear: b = 16; break;
                case kAudioChannelLabel_RightTopRear: b = 17; break;
                case kAudioChannelLabel_LeftTotal:
                case kAudioChannelLabel_BinauralLeft:
                case kAudioChannelLabel_HeadphonesLeft: b = 0; break;
                case kAudioChannelLabel_RightTotal:
                case kAudioChannelLabel_BinauralRight:
                case kAudioChannelLabel_HeadphonesRight: b = 1; break;
                default: break;
            }
            speakers[c] = b;
        }
        return of (speakers, channels);
    }
#endif
};

// A 32-bit float WAV's header for [frames] frames of [channels] at [rate], each channel where
// [mask] says ([SpeakerLayout]; 0: unsaid); its samples follow it. WAVE_FORMAT_EXTENSIBLE (a
// format chunk of 40 bytes, IEEE float its subformat) as a WAV of more than two channels or 16
// bits is to be, so a reader knows where each channel is heard. A RIFF file (RIFF, fmt, fact,
// data: 80 bytes) while its sizes fit RIFF's 32 bits (4 GB); past that RF64 (EBU Tech 3306: a
// ds64 chunk after WAVE holds the sizes, RF64's, fact's and data's own all ones: 116 bytes),
// which Curator plays (SoLoud, patches/flutter_soloud/open-rf64.patch) and reads (miniaudio) as
// it does a WAV.
inline std::string wavHeader (int channels, double rate, int64_t frames, uint32_t mask)
{
    std::string h;
    auto put16 = [&h] (uint32_t v) { h += static_cast<char> (v & 0xff); h += static_cast<char> ((v >> 8) & 0xff); };
    auto put32 = [&] (uint32_t v) { put16 (v & 0xffff); put16 (v >> 16); };
    auto put64 = [&] (uint64_t v) { put32 (static_cast<uint32_t> (v)); put32 (static_cast<uint32_t> (v >> 32)); };
    const uint64_t dataBytes = static_cast<uint64_t> (frames) * static_cast<uint64_t> (channels) * 4;
    // What follows RIFF's size: WAVE, fmt, fact, data's header, the samples.
    const uint64_t riffBytes = 4 + (8 + 40) + (8 + 4) + 8 + dataBytes;
    const bool rf64 = riffBytes > 0xffffffffu;
    const uint32_t unsaid = 0xffffffffu;  // RF64's word for "in ds64"
    h += rf64 ? "RF64" : "RIFF";
    put32 (rf64 ? unsaid : static_cast<uint32_t> (riffBytes));
    h += "WAVE";
    if (rf64)
    {
        h += "ds64";
        put32 (28);
        put64 (riffBytes + 8 + 28);  // ds64 itself is in RF64's size
        put64 (dataBytes);
        put64 (static_cast<uint64_t> (frames));  // fact's
        put32 (0);  // no table of other chunks' sizes
    }
    h += "fmt ";
    put32 (40);
    put16 (0xfffe);  // WAVE_FORMAT_EXTENSIBLE
    put16 (static_cast<uint32_t> (channels));
    put32 (static_cast<uint32_t> (std::lround (rate)));
    put32 (static_cast<uint32_t> (std::lround (rate)) * static_cast<uint32_t> (channels) * 4);
    put16 (static_cast<uint32_t> (channels * 4));
    put16 (32);
    put16 (22);  // what follows
    put16 (32);  // every bit valid
    put32 (mask);
    // KSDATAFORMAT_SUBTYPE_IEEE_FLOAT: 00000003-0000-0010-8000-00AA00389B71.
    put32 (3);
    put16 (0);
    put16 (0x10);
    h.append ("\x80\x00\x00\xaa\x00\x38\x9b\x71", 8);
    h += "fact";
    put32 (4);
    put32 (rf64 ? unsaid : static_cast<uint32_t> (frames));
    h += "data";
    put32 (rf64 ? unsaid : static_cast<uint32_t> (dataBytes));
    return h;
}

// A plug-in instance's saved state, kept in the DAW's project: a short text (Attacca: the
// Capturer linked; a Capturer: its ID) as "Atca", its length (4 bytes, little-endian), its bytes.
inline std::string stateOf (const std::string& text)
{
    std::string out = "Atca";
    const uint32_t n = static_cast<uint32_t> (text.size ());
    for (int i = 0; i < 4; ++i)
        out += static_cast<char> ((n >> (8 * i)) & 0xff);
    return out + text;
}

// The text in [state] ([stateOf]); false when it isn't one.
inline bool textOfState (const std::string& state, std::string& text)
{
    if (state.size () < 8 || state.compare (0, 4, "Atca") != 0)
        return false;
    uint32_t n = 0;
    for (int i = 0; i < 4; ++i)
        n |= static_cast<uint32_t> (static_cast<unsigned char> (state[4 + static_cast<size_t> (i)])) << (8 * i);
    if (state.size () < 8 + static_cast<size_t> (n) || n > 4096)
        return false;
    text = state.substr (8, n);
    return true;
}

}  // namespace attacca
