// What Attacca asks of the system it runs on (macOS, Windows), in one place: where Curator
// keeps its files, which process this is, and files by their UTF-8 names.
#pragma once

#include <cstdint>
#include <filesystem>
#include <string>

namespace attacca {

// Curator's data folder (AppFolders.data) and cache folder (AppFolders.cache) on this system,
// found as Curator finds them (app/lib/app_folders.dart). UTF-8, as every path here is.
std::string curatorDataFolder ();
std::string curatorCacheFolder ();

// The DAW's name (its process's, without Windows' ".exe") and its process's number.
std::string processName ();
long processId ();

// Whether no process is numbered [process] any longer (false when it can't be told).
bool processGone (long process);

// Makes the file at [path] [bytes] long, what it gains silence (zeros) that costs the disk nothing
// yet (Windows: a sparse file, where the file system has them); false when it can't. (Windows: not
// by std::filesystem's resize_file, which llvm-mingw's libc++ gives a length cut to 32 bits, so a
// file past 2 GiB couldn't be made.)
bool setFileLength (const std::string& path, int64_t bytes);

// [path] as the system names files: Windows in UTF-16, and none (so nothing is opened) when
// [path] isn't UTF-8 there, which the conversion throws for.
inline std::filesystem::path fileOf (const std::string& path)
{
#if defined(_WIN32)
    try
    {
        return std::filesystem::path (std::u8string (path.begin (), path.end ()));
    }
    catch (const std::exception&)
    {
        return {};
    }
#else
    return std::filesystem::path (path);
#endif
}

// What the system calls [file], as UTF-8.
inline std::string pathOf (const std::filesystem::path& file)
{
    const std::u8string text = file.u8string ();
    return std::string (text.begin (), text.end ());
}

// [path], written with `/`, with the system's own separator (Windows: `\`): what Curator is
// told is a path as the system writes one.
inline std::string nativePath (std::string path)
{
#if defined(_WIN32)
    for (char& c : path)
    {
        if (c == '/')
            c = '\\';
    }
#endif
    return path;
}

}  // namespace attacca
