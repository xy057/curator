import 'dart:convert';
import 'dart:io';
import 'audio_format.dart';
import 'channel_order.dart';
import 'file_names.dart';
import 'l10n/l10n.dart';

/// The recordings the app takes, by what it does with them. The one list every part of the
/// app (the player, the file picker, drag and drop) goes by.
abstract final class MediaFormats {
  /// Audio the player reads as it is (but an Ogg of Opus: [readsAsIs]).
  static const playable = {'wav', 'mp3', 'flac', 'ogg'};

  /// Audio converted to FLAC first ([MediaConverter]). Opus too: SoLoud plays it, but its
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

/// Turns recordings SoLoud can't read (videos, AAC/M4A, AIFF, CAF, Opus…) into FLAC audio.
///
/// FLAC is lossless, so sound that is already compressed (a video's AAC) isn't degraded a
/// second time, and SoLoud plays it directly on every platform.
///
/// Tools, tried in order (but an Ogg of Opus by FFmpeg first, where there is one):
///  * macOS: the built-in `afconvert` (MP4, MOV, M4A, AIFF, CAF, Opus…);
///  * FFmpeg, anywhere: bundled next to the app, on PATH, or where winget, Scoop,
///    Chocolatey or Homebrew put it (see [findFfmpeg]). Windows and Linux rely on it.
abstract final class MediaConverter {
  /// Converts [input] (its first sound track) to `<directory>/<name>.flac` and returns that path.
  static Future<String> toFlac(String input, String directory) async {
    await Directory(directory).create(recursive: true);
    final output = '$directory${Platform.pathSeparator}${stemOf(fileNameOf(input))}.flac';

    final problems = <String>[];
    final ffmpeg = findFfmpeg();
    Future<bool> afconvert() async {
      final r = await Process.run('/usr/bin/afconvert', afconvertArguments(input, output, ChannelOrder.coreAudioLayout(input)));
      if (r.exitCode != 0) problems.add('afconvert: ${'${r.stderr}'.trim()}');
      return r.exitCode == 0;
    }

    Future<bool> byFfmpeg() async {
      // What FFmpeg reads the channels as, from what it says of the file given nothing to write.
      final said = await Process.run(ffmpeg!, ['-nostdin', '-hide_banner', ...MediaFormats.ffmpegReaders, '-i', input],
          stderrEncoding: const Utf8Codec(allowMalformed: true));
      final r = await Process.run(ffmpeg, ffmpegArguments(input, output, ChannelOrder.ffmpegChannels('${said.stderr}')));
      if (r.exitCode != 0) problems.add('ffmpeg: ${_lastLines('${r.stderr}')}');
      return r.exitCode == 0;
    }

    // Opus by FFmpeg first where there is one: afconvert leaves out the output gain its header
    // may give (RFC 7845), which FFmpeg puts in, as it does exporting the recording, and stops
    // at the end of a chained file's first link, where FFmpeg reads on through links of the same
    // channels.
    final opusByFfmpeg = ffmpeg != null && AudioFormat.isOggOpus(input);
    if (opusByFfmpeg && await byFfmpeg()) return output;
    if (Platform.isMacOS && await afconvert()) return output;
    if (ffmpeg == null) {
      if (problems.isEmpty) throw MediaConversionException(missingFfmpegHelp(), input);
      problems.add(missingFfmpegHelp()); // afconvert failed; FFmpeg reads more formats
    } else if (!opusByFfmpeg && await byFfmpeg()) {
      return output;
    }
    throw MediaConversionException('Couldn’t read audio from this file.\n{error}'.fill({'error': problems.join('\n')}), input);
  }

  /// afconvert: FLAC of every channel of a recording CoreAudio labels so ([layout]), in FLAC's
  /// order for their count ([ChannelOrder.afconvertMap]).
  static List<String> afconvertArguments(String input, String output, CoreAudioLayout? layout) =>
      ['-f', 'flac', '-d', 'flac', if (ChannelOrder.afconvertMap(layout) case final map?) ...['-m', for (final c in map) '$c'], input, output];

  /// FFmpeg: the first sound track only (no video), its [channels] (as FFmpeg names them) in
  /// FLAC's order ([ChannelOrder.ffmpegFilter]), as FLAC, overwriting, never waiting for input.
  static List<String> ffmpegArguments(String input, String output, [List<String>? channels]) => [
        ...['-nostdin', '-hide_banner', '-loglevel', 'error', '-y', ...MediaFormats.ffmpegReaders, '-i', input, '-map', '0:a:0', '-vn'],
        if (ChannelOrder.ffmpegFilter(channels) case final filter?) ...['-af', filter],
        ...['-c:a', 'flac', output],
      ];

  /// Where FFmpeg is, or null. A GUI app doesn't see the PATH a terminal has (macOS), and on
  /// Windows a fresh `winget install` only reaches new processes' PATH, so the usual install
  /// locations are checked too. Parameters are for tests; they default to this machine.
  static String? findFfmpeg({
    bool? windows,
    Map<String, String>? environment,
    String? appDirectory,
    bool Function(String path)? exists,
  }) {
    final win = windows ?? Platform.isWindows;
    final env = environment ?? Platform.environment;
    final isFile = exists ?? (p) => File(p).existsSync();
    final exe = win ? 'ffmpeg.exe' : 'ffmpeg';
    final sep = win ? r'\' : '/';
    String? variable(String name) =>
        env[name] ?? env.entries.where((e) => e.key.toUpperCase() == name.toUpperCase()).firstOrNull?.value;
    String inDir(String dir) => dir.endsWith(sep) ? '$dir$exe' : '$dir$sep$exe';

    final candidates = <String>[
      // Shipped with the app (e.g. a Windows build with windows/ffmpeg/ffmpeg.exe).
      inDir(appDirectory ?? File(Platform.resolvedExecutable).parent.path),
      for (final dir in (variable('PATH') ?? '').split(win ? ';' : ':'))
        if (dir.trim().isNotEmpty) inDir(dir.trim()),
      if (win) ...[
        if (variable('LOCALAPPDATA') case final local?) '$local\\Microsoft\\WinGet\\Links\\$exe',
        if (variable('USERPROFILE') case final home?) '$home\\scoop\\shims\\$exe',
        '${variable('ProgramData') ?? r'C:\ProgramData'}\\chocolatey\\bin\\$exe',
        'C:\\ffmpeg\\bin\\$exe',
      ] else ...[
        '/opt/homebrew/bin/ffmpeg',
        '/usr/local/bin/ffmpeg',
        '/usr/bin/ffmpeg',
      ],
    ];
    return candidates.where(isFile).firstOrNull;
  }

  /// What to tell someone who needs FFmpeg, for their platform: [lead], then how to install it.
  static String missingFfmpegHelp({
    String? lead,
    bool? windows,
    bool? linux,
  }) {
    lead ??= 'Videos and AAC/M4A audio need FFmpeg (free). Install it, then add the recording again:'.tr;
    if (windows ?? Platform.isWindows) return '$lead\n  winget install Gyan.FFmpeg';
    if (linux ?? Platform.isLinux) return '$lead\n  sudo apt install ffmpeg   ${'(or your distribution\'s package)'.tr}';
    return '$lead\n  brew install ffmpeg';
  }

  static String _lastLines(String text) => text.trim().split('\n').reversed.take(3).toList().reversed.join('\n');
}

class MediaConversionException implements Exception {
  const MediaConversionException(this.message, this.path);
  final String message;
  final String path;

  @override
  String toString() => message;
}
