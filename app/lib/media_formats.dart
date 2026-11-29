import 'audio_format.dart';
import 'file_names.dart';

// Apart from the converter (media_converter.dart), which runs afconvert and FFmpeg and reads a
// recording's channel layout through AudioToolbox (dart:ffi): the web player reads projects
// (project_file.dart) and is built for the web, where dart:ffi can't be compiled.

/// The recordings the app takes, by what it does with them. The one list every part of the
/// app (the player, the file picker, drag and drop) goes by.
abstract final class MediaFormats {
  /// Audio the player reads as it is (but an Ogg of Opus: [readsAsIs]).
  static const playable = {'wav', 'mp3', 'flac', 'ogg'};

  /// Audio converted to FLAC first (`MediaConverter`). Opus too: SoLoud plays it, but its
  /// waveform reader has no Opus, so it never opened.
  static const convertedAudio = {'m4a', 'aac', 'aif', 'aiff', 'caf', 'opus'};

  /// Video: only its soundtrack is used, converted to FLAC.
  static const video = {'mp4', 'mov', 'm4v', 'mkv', 'webm', 'avi'};

  /// Everything that can be loaded as the recording.
  static const all = {...playable, ...convertedAudio, ...video};

  static bool isPlayable(String path) => playable.contains(extensionOf(path));

  /// Whether the player reads the file at [path] as it is: [isPlayable] by its name, and no Ogg
  /// of Opus by what it holds, which a `.ogg` may be as an `.opus` is (SoLoud reads a file by
  /// what it holds, and its waveform reader has no Opus).
  static bool readsAsIs(String path) => isPlayable(path) && !AudioFormat.isOggOpus(path);
  static bool isVideo(String path) => video.contains(extensionOf(path));
  static bool isRecording(String path) => all.contains(extensionOf(path));

  /// FFmpeg's readers for [all] (`mov,mp4,…` is one reader, by FFmpeg's name for it). Given
  /// before a recording's `-i`, FFmpeg reads it with one of these or not at all: never as a
  /// playlist or anything else that would have it open other files or addresses.
  static const ffmpegReaders = ['-format_whitelist', 'mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,aac,aiff,caf,mp3,wav,flac,ogg'];

  /// MIDI files: not a recording, but a tempo map the sync can follow.
  static const midi = {'mid', 'midi', 'smf', 'rmi'};
  static bool isMidi(String path) => midi.contains(extensionOf(path));
}
