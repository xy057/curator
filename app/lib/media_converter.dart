import 'dart:convert';
import 'dart:io';
import 'audio_format.dart';
import 'channel_order.dart';
import 'file_names.dart';
import 'l10n/l10n.dart';
import 'media_formats.dart';

export 'media_formats.dart';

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
      if (r.exitCode != 0) problems.add('ffmpeg: ${_said('${r.stderr}')}');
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
    // Of the file added, whatever it is (a video, AAC, AIFF, Opus…): only FFmpeg reads it here.
    lead ??= 'This file needs FFmpeg (free) to be read. Install it, then add the recording again:'.tr;
    if (windows ?? Platform.isWindows) return '$lead\n  winget install Gyan.FFmpeg';
    if (linux ?? Platform.isLinux) return '$lead\n  sudo apt install ffmpeg   ${'(or your distribution\'s package)'.tr}';
    return '$lead\n  brew install ffmpeg';
  }

  /// What a tool said of its failure, in three lines at most: its first (why, where FFmpeg says
  /// it), then its last two ("Nothing was written…" after it).
  static String _said(String text) {
    final lines = [for (final l in text.trim().split('\n')) if (l.trim().isNotEmpty) l.trimRight()];
    return (lines.length <= 3 ? lines : [lines.first, ...lines.sublist(lines.length - 2)]).join('\n');
  }
}

class MediaConversionException implements Exception {
  const MediaConversionException(this.message, this.path);
  final String message;
  final String path;

  @override
  String toString() => message;
}
