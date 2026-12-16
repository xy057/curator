import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:score_engine/score_engine.dart' show LilyPondBook, LilyPondScore, TextFonts;

import 'app_folders.dart';
import 'downloader.dart';
import 'error_text.dart';
import 'file_names.dart';
import 'l10n/l10n.dart';
import 'project_state.dart';
import 'scratch_space.dart';

/// One of LilyPond's official builds: its file in the release, its size and SHA-256 (the
/// release's own), so what is downloaded is checked before it is unpacked.
class LilyPondPackage {
  const LilyPondPackage(this.file, this.size, this.sha256);
  final String file;
  final int size;
  final String sha256;

  Uri get url => Uri.https('gitlab.com', '/lilypond/lilypond/-/releases/v${LilyPond.version}/downloads/$file');
}

/// A problem LilyPond reported: where (a file of the score's, its line and column, both from 1)
/// when it said, and whether it stopped the score being engraved.
@immutable
class LilyProblem {
  const LilyProblem(this.message, {this.file, this.line, this.column, this.error = false});
  final String message;
  final String? file;
  final int? line, column;
  final bool error;

  @override
  bool operator ==(Object other) =>
      other is LilyProblem &&
      other.message == message &&
      other.file == file &&
      other.line == line &&
      other.column == column &&
      other.error == error;

  @override
  int get hashCode => Object.hash(message, file, line, column, error);
}

/// A LilyPond score's source: its main file's [text], named [name], in [folder] under the
/// score's root, and the files it includes ([files]), each by its path under that root (`/`
/// between folders). The root is the main file's folder, or one above it that an include
/// reaches (`\include "../global.ily"`). [origin]: the folder it was read from, where anything
/// it includes and isn't kept is looked for too; none for a project's.
@immutable
class LilySource {
  const LilySource({required this.name, required this.text, this.folder = '', this.files = const {}, this.origin, this.truncated = false});
  final String name;
  final String text;
  final String folder;
  final Map<String, Uint8List> files;
  final String? origin;

  /// True when [read] hit [LilyPondProject.maxFiles] or [LilyPondProject.maxIncluded] and left
  /// further included files out.
  final bool truncated;

  /// Whether [other] is the same score: its main file's name and text, its folder and files.
  bool sameAs(LilySource other) =>
      name == other.name &&
      text == other.text &&
      folder == other.folder &&
      files.length == other.files.length &&
      files.entries.every((e) => listEquals(other.files[e.key], e.value));

  /// A project's score: its main file, [name] and [text], with what it keeps ([project]).
  factory LilySource.of(String name, String text, LilyPondProject project) =>
      LilySource(name: name, text: text, folder: project.folder, files: project.files);

  /// A score to start from (File ▸ New LilyPond Score…) in a main file named [name]: a staff of
  /// a few bars, its instrument named [part].
  factory LilySource.blank(String name, {required String part}) => LilySource(name: name, text: '''
\\version "${LilyPond.version}"

global = {
  \\key c \\major
  \\time 4/4
}

melody = \\relative c'' {
  \\global
  c4 d e f | g2 g | a4 g f e | d1 \\bar "|."
}

\\score {
  \\new Staff \\with { instrumentName = ${quoted(part)} } \\melody
}
''');

  /// Its files' text, by path: the main file's at [path].
  Map<String, String> get texts => {
        path: text,
        for (final MapEntry(key: p, value: bytes) in files.entries) p: utf8.decode(bytes, allowMalformed: true),
      };

  /// It with the files of [changed] (by path, as [texts] names them) of that text.
  LilySource withTexts(Map<String, String> changed) => LilySource(
        name: name,
        text: changed[path] ?? text,
        folder: folder,
        origin: origin,
        files: {
          for (final MapEntry(key: p, value: bytes) in files.entries) p: switch (changed[p]) { final t? => utf8.encode(t), null => bytes },
        },
      );

  /// [text] as a LilyPond string, quoted: its `\` and `"` escaped.
  static String quoted(String text) => '"${text.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  /// The main file's path under the root, as LilyPond's links and problems name it: its name
  /// made safe as a file's (no folders, nothing a system refuses).
  String get path {
    final plain = name.replaceAll(RegExp(r'[/\\:\x00-\x1f]'), '_').trim();
    final file = plain.isEmpty || plain == '.' || plain == '..' ? 'score.ly' : plain;
    return folder.isEmpty ? file : '$folder/$file';
  }

  /// How many folders above the main file's an include may reach.
  static const maxUp = 3;

  /// Writes the main file and all included files under [directory], preserving [folder] structure.
  void exportTo(Directory directory) {
    directory.createSync(recursive: true);
    String at(String relative) => [directory.path, ...relative.split('/')].join(Platform.pathSeparator);
    File(at(path))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
    for (final MapEntry(key: p, value: bytes) in files.entries) {
      File(at(p))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    }
  }

  /// [path]'s score with the files it includes (`\include "…"` and relative assets in `\epsfile`,
  /// `\image`, `\verbatim-file`), each found from the folder of the file that names it, else from
  /// the main file's, rooted where the highest of them is.
  static LilySource read(String path) {
    final file = File(path).absolute;
    final origin = file.parent.path;
    final mainName = file.uri.pathSegments.last;
    final text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
    // Each file found, by its path from the main file's folder ("parts/flute.ily", "../global.ily").
    final found = <String, Uint8List>{};
    final seen = <String>{mainName};
    var total = 0;
    var full = false;
    late void Function(String text, List<String> from) include;
    void take(String name, List<String> from, {required bool recurse}) {
      if (full) return;
      final clean = name.replaceAll(r'\', '/');
      if (clean.startsWith('/') || clean.contains(':')) return; // absolute path or drive letter
      for (final segments in [_resolved([...from, ...clean.split('/')]), if (from.isNotEmpty) _resolved(clean.split('/'))]) {
        final up = segments.takeWhile((s) => s == '..').length;
        // Assets (\verbatim-file, \epsfile, \image) stay inside the main file's folder to avoid
        // bundling unrelated parent-directory files from an untrusted .ly import.
        final limitUp = recurse ? maxUp : 0;
        if (up > limitUp || up == segments.length) continue;
        final relative = segments.join('/');
        if (seen.contains(relative)) break;
        final includedPath = [origin, ...segments].join(Platform.pathSeparator);
        // Reject symlinks and check size before reading so huge or linked files aren't read into RAM.
        if (FileSystemEntity.typeSync(includedPath, followLinks: false) != FileSystemEntityType.file) continue;
        final included = File(includedPath);
        final size = included.lengthSync();
        if (total + size > LilyPondProject.maxIncluded || found.length >= LilyPondProject.maxFiles) {
          full = true;
          return;
        }
        final bytes = included.readAsBytesSync();
        total += bytes.length;
        if (total > LilyPondProject.maxIncluded) {
          full = true;
          return;
        }
        seen.add(relative);
        found[relative] = bytes;
        if (recurse) include(utf8.decode(bytes, allowMalformed: true), segments.sublist(0, segments.length - 1));
        break;
      }
    }

    include = (String text, List<String> from) {
      final clean = _withoutComments(text);
      for (final m in _includes.allMatches(clean)) {
        if (full) return;
        take(m.group(1)!, from, recurse: true);
      }
      for (final m in _assets.allMatches(clean)) {
        if (full) return;
        take(m.group(1)!, from, recurse: false);
      }
    };

    include(text, const []);
    // The folders between the root and the main file's: as many as the files reach up, while
    // there are folders above it.
    final reach = found.keys.map((k) => k.split('/').takeWhile((s) => s == '..').length).fold(0, (a, b) => a > b ? a : b);
    final above = <String>[];
    for (var dir = Directory(origin); above.length < reach && dir.parent.path != dir.path; dir = dir.parent) {
      above.insert(0, dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty));
    }
    return LilySource(
      name: file.uri.pathSegments.last,
      text: text,
      folder: above.join('/'),
      files: {
        for (final MapEntry(key: relative, value: bytes) in found.entries)
          ?_rooted(relative, above): bytes,
      },
      origin: origin,
      truncated: full,
    );
  }

  /// [segments] with `.` and `..` taken out where they can be: those left lead (`../..`).
  static List<String> _resolved(List<String> segments) {
    final out = <String>[];
    for (final s in segments) {
      if (s.isEmpty || s == '.') continue;
      if (s == '..' && out.isNotEmpty && out.last != '..') {
        out.removeLast();
      } else {
        out.add(s);
      }
    }
    return out;
  }

  /// [relative] (from the main file's folder) as a path under the root, [above] the folders
  /// between them; null when it reaches higher.
  static String? _rooted(String relative, List<String> above) {
    final segments = relative.split('/');
    final up = segments.takeWhile((s) => s == '..').length;
    if (up > above.length) return null;
    return [...above.take(above.length - up), ...segments.skip(up)].join('/');
  }

  static final _includes = RegExp(r'\\include\s*"([^"]+)"');
  static final _assets = RegExp(r'''\\(?:verbatim-file\s*#?|epsfile\s+#\S+\s+#\S+\s*#?|image\s+#\S+\s+(?:#'\([^)]*\)|#\S+)\s*#?)\s*"([^"]+)"''');

  /// [read] on another isolate. Called from a static function, so its closure takes nothing else
  /// along: one made beside code that uses an object's state would take that too, which can't be
  /// sent.
  static Future<LilySource> readApart(String path) => Isolate.run(() => read(path));

  /// [text] without its `%` comments (`%{ … %}` too), so an include commented out isn't kept: read
  /// from the start, as LilyPond does (a `%{` in a line's comment starts none).
  static String _withoutComments(String text) => text.replaceAll(_comment, '');

  static final _comment = RegExp(r'%\{[\s\S]*?%\}|%[^\n]*');
}

/// What a run of LilyPond gave: its SVG, a page for each score of the file, and the data file
/// Curator's settings wrote (none when it engraved nothing), and what it reported.
class LilyPondRun {
  LilyPondRun({this.pages = const [], this.data, this.problems = const [], this.log = '', this.kept = false});

  /// A project's engraving, as it keeps it: one score.
  LilyPondRun.of(LilyPondProject project) : this(pages: [project.svg], data: project.data, kept: true);

  /// Whether it is a project's score alone, as kept ([LilyPondRun.of]): not every score of its file.
  final bool kept;

  final List<String> pages;
  final String? data;
  final List<LilyProblem> problems;

  /// Everything it said, as it said it.
  final String log;

  bool get engraved => pages.isNotEmpty && data != null;

  /// The scores it engraved: more than one where the file has several (`\score`s, a `\book`'s).
  late final LilyPondBook book = LilyPondBook.read(engraved ? pages : const [], data ?? '');

  /// The score at [index] in its file (the first, where it has none there), as a project keeps it
  /// ([LilyPondBook.pick]); its first page and the whole data file where no page could be told to
  /// be a score's; null when it engraved nothing.
  ({String svg, String data, int index})? score(int index) =>
      book.pick(index) ?? (engraved ? (svg: pages.first, data: data!, index: 0) : null);

  /// What a project keeps of [source] as this run engraved it ([engraved]): the score at [score]
  /// in its file.
  LilyPondProject keep(LilySource source, {int score = 0}) {
    final kept = this.score(score)!;
    return LilyPondProject(
        folder: source.folder, files: source.files, svg: kept.svg, data: kept.data, version: LilyPond.version, settings: LilyPond.settingsVersion);
  }
}

/// What a LilyPond project keeps, as this Curator has it.
extension LilyPondKept on LilyPondProject {
  /// Whether it was engraved by an older LilyPond, or with older settings than this Curator's:
  /// engraved again, it reads what they didn't (a form, hairpins, titles, the order it is played
  /// in). Not by a newer one (a newer Curator's), which this LilyPond may not read.
  bool get outdated => LilyPond.isOlder(version) || settings < LilyPond.settingsVersion;
}

/// LilyPond, which engraves a LilyPond project's score: the official build of [version],
/// downloaded from Settings ▸ Download Hub (or when a LilyPond file is opened) into the app's
/// data folder ([folder]).
///
/// A LilyPond file is a program (its Scheme can do anything the user can; LilyPond has no
/// safe mode any more), so a score is engraved as the file says, like running a script.
abstract final class LilyPond {
  static const version = '2.26.0';

  /// The revision of Curator's settings ([settingsAsset]) a project's engraving was made with:
  /// one older than this build's can be engraved again from its source. 9: auto-height one-line
  /// breaking, uncompressed multi-measure rests, selective single-score engraving, TextSpanner,
  /// LyricText, tempoWholesPerMinute, and per-staff staff-space; 8: a line a score however
  /// the score's own \paper breaks its pages; 7: the order it is played
  /// in written, as LilyPond unfolds it (a percent repeat's copy, a cadenza's bars, where a repeat
  /// is written too); 6: titles written; 5:
  /// hairpins written; 4: the score's form written (repeats' times, segni, codas, D.S., D.C. and
  /// Fine); 3: text set in the project's text font ([engrave]); 2 in Academico; 1 in the system's
  /// serif.
  static const settingsVersion = 9;

  /// [svg] and [data] (a run's, or a project's) read as a score on another isolate: a long
  /// score's takes a while. Uses [cache] ([LilyPondScore.toBytes]) when valid to skip XML/JSONL
  /// parsing. Static, so its closure takes nothing else along ([LilySource.readApart]).
  static Future<LilyPondScore> readScore(String svg, String data, {Uint8List? cache}) =>
      Isolate.run(() => LilyPondScore.fromBytes(cache) ?? LilyPondScore.read(svg, data));

  /// Reads [svg]/[data] (or restores from [cache]) on another isolate, returning both the parsed
  /// [LilyPondScore] and its binary cache bytes for saving.
  static Future<({LilyPondScore score, Uint8List cache})> readAndCache(String svg, String data, {Uint8List? cache}) =>
      Isolate.run(() {
        if (LilyPondScore.fromBytes(cache) case final restored?) return (score: restored, cache: cache!);
        final score = LilyPondScore.read(svg, data);
        return (score: score, cache: score.toBytes());
      });

  /// This computer's build; null where LilyPond makes none (Linux on Arm). Windows on Arm runs
  /// the x86-64 build.
  static LilyPondPackage? get package => switch (Abi.current()) {
        Abi.macosArm64 => const LilyPondPackage(
            'lilypond-2.26.0-darwin-arm64.tar.gz', 40823655, '18ffc454fef3753c26a015d95a3c232f89b22f052b897c046e0198740a1221be'),
        Abi.macosX64 => const LilyPondPackage(
            'lilypond-2.26.0-darwin-x86_64.tar.gz', 41539857, '6dcbca34b13ad6d4ba3606a0b48edd02688284fcd52e9c00141242df1996a148'),
        Abi.linuxX64 => const LilyPondPackage(
            'lilypond-2.26.0-linux-x86_64.tar.gz', 42590078, 'cd8a097a9f52cb2b9f4e7914774786f203f4fc61fcd299afcbb63c23fa5c6b24'),
        Abi.windowsX64 || Abi.windowsArm64 => const LilyPondPackage(
            'lilypond-2.26.0-mingw-x86_64.zip', 45581453, '14ddddc233b469ef60d4ffc1c7f35520f15ac6b58e38cab458c60bdcc3af650c'),
        _ => null,
      };

  /// User-configured LilyPond executable path (Settings ▸ Download Hub); empty uses Curator's
  /// downloaded build in [folder].
  static String customExecutable = '';

  /// Extra `--include` directories (e.g. openLilyLib, custom style libraries) passed to LilyPond.
  static List<String> extraIncludes = const [];

  /// Where it is installed: `LilyPond/<version>` in the app's data folder.
  static Directory get folder => Directory([AppFolders.data.path, 'LilyPond', version].join(Platform.pathSeparator));

  /// The downloaded official build's binary, if present.
  static File? get bundledExecutable {
    final file = File([folder.path, 'bin', Platform.isWindows ? 'lilypond.exe' : 'lilypond'].join(Platform.pathSeparator));
    return file.existsSync() ? file : null;
  }

  static bool get bundledInstalled => bundledExecutable != null;

  /// Whether a valid custom LilyPond executable is configured.
  static bool get usingCustom => customExecutable.isNotEmpty && File(customExecutable).existsSync();

  /// Its program, when installed (custom path if configured and present, else the downloaded build).
  static File? get executable {
    if (customExecutable.isNotEmpty) {
      final custom = File(customExecutable);
      if (custom.existsSync()) return custom;
    }
    return bundledExecutable;
  }

  static bool get installed => executable != null;

  /// Looks for a system-installed LilyPond binary (Homebrew, /usr/local, PATH); null when none.
  static String? detectSystemLilyPond() {
    final name = Platform.isWindows ? 'lilypond.exe' : 'lilypond';
    final candidates = <String>[
      if (Platform.isMacOS) ...['/opt/homebrew/bin/lilypond', '/usr/local/bin/lilypond'],
      if (Platform.isLinux) ...['/usr/bin/lilypond', '/usr/local/bin/lilypond'],
      for (final dir in (Platform.environment['PATH'] ?? '').split(Platform.isWindows ? ';' : ':'))
        if (dir.isNotEmpty) '$dir${Platform.pathSeparator}$name',
    ];
    for (final p in candidates) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  /// The file names LilyPond scores have (a score, a file one includes).
  static const extensions = ['ly', 'ily'];

  static bool isLilyPond(String path) => extensions.contains(extensionOf(path));

  /// Curator's settings for LilyPond (`assets/lilypond/curator.ly`): the piece on one line, its
  /// drawing tagged, what it is written to a data file.
  static const settingsAsset = 'assets/lilypond/curator.ly';

  /// Academico's files, the engine's: LilyPond is given them to set text in it.
  static final textFontAssets = [
    for (final face in ['Regular', 'Italic', 'Bold', 'BoldItalic']) 'packages/score_engine/assets/fonts/Academico-$face.otf',
  ];

  /// The font LilyPond sets the text of a score whose text font is [family] in, as that score
  /// draws it: [family] when it is installed here (made ready to draw), else Academico.
  static Future<String> textFontFor(String family) async {
    if (family == TextFonts.academico) return family;
    final faces = await TextFonts.faces(family);
    if (faces == null) return TextFonts.academico;
    await TextFonts.load(family, faces);
    return family;
  }

  /// Default maximum duration for a single LilyPond run (guards against runaway Scheme/macros).
  static const defaultTimeout = Duration(minutes: 2);

  /// Persistent cache of extracted Academico OTF files so every engraving doesn't recopy them.
  /// Written atomically via a temp file and verified against the bundled asset's exact byte length.
  static Future<Set<String>> _cachedAcademicoFonts() async {
    final dir = AppFolders.folder('LilyPondFonts', cached: true);
    final paths = <String>{};
    for (final asset in textFontAssets) {
      final file = File('${dir.path}${Platform.pathSeparator}${asset.split('/').last}');
      final data = await rootBundle.load(asset);
      final bytes = Uint8List.sublistView(data);
      if (!file.existsSync() || file.lengthSync() != bytes.length) {
        final tmp = File('${file.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}');
        try {
          tmp.writeAsBytesSync(bytes, flush: true);
          tmp.renameSync(file.path);
        } catch (_) {
          try {
            if (tmp.existsSync()) tmp.deleteSync();
          } catch (_) {}
          if (!file.existsSync() || file.lengthSync() != bytes.length) {
            file.writeAsBytesSync(bytes, flush: true);
          }
        }
      }
      paths.add(file.path);
    }
    return paths;
  }

  /// Engraves [source] with Curator's settings, its text in [textFont] (Academico, or a family
  /// installed here: see [textFontFor]), from the very files Curator draws it with, so that it
  /// is spaced as it is drawn; [onlyScore] (0-based layout-score position) engraves only that
  /// score of a multi-score file ([pickedIndex] preserves its original index in the data file);
  /// [cancel] stops it; [timeout] kills runaway runs. Throws a [StateError] when LilyPond isn't
  /// installed.
  static Future<LilyPondRun> engrave(LilySource source,
      {String textFont = TextFonts.academico,
      int? onlyScore,
      int? pickedIndex,
      Duration timeout = defaultTimeout,
      DownloadCancel? cancel}) async {
    if (cancel?.cancelled ?? false) throw const DownloadException(DownloadProblem.cancelled);
    final program = executable;
    if (program == null) throw StateError('LilyPond is not installed.');
    final work = ScratchSpace.folder('lilypond');
    try {
      String at(String relative) => [work.path, ...relative.split('/')].join(Platform.pathSeparator);
      for (final MapEntry(key: path, value: bytes) in source.files.entries) {
        File(at(path))
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes);
      }
      final main = File(at(source.path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(source.text);
      final settings = File(at('.curator-settings.ly'))
        ..writeAsStringSync(await rootBundle.loadString(settingsAsset));
      // The text font's files: an installed family's own, else cached Academico files.
      final faces = textFont == TextFonts.academico ? null : await TextFonts.faces(textFont);
      final serif = faces == null ? TextFonts.academico : textFont;
      final fonts = faces == null
          ? await _cachedAcademicoFonts()
          : <String>{for (final face in faces.values) face.path};
      if (cancel?.cancelled ?? false) throw const DownloadException(DownloadProblem.cancelled);
      final dataFile = File(at('.curator-data.jsonl'));
      final output = at('.curator-out');
      final origin = source.origin;
      final process = await Process.start(
        program.path,
        [
          '--loglevel=WARN',
          '-dbackend=svg',
          '-fsvg',
          '-dinclude-settings=${settings.path}',
          // What a file includes is looked for from its own folder, then from the main file's, as
          // where LilyPond is run from it; first the score's own, as the project keeps them.
          '--include=${main.parent.path}',
          if (origin != null && Directory(origin).existsSync()) '--include=$origin',
          for (final dir in extraIncludes)
            if (dir.isNotEmpty && Directory(dir).existsSync()) '--include=$dir',
          '-o',
          output,
          main.path,
        ],
        workingDirectory: work.path,
        environment: {
          'CURATOR_LILYPOND_DATA': dataFile.path,
          'CURATOR_LILYPOND_FONTS': fonts.join('\n'),
          'CURATOR_LILYPOND_SERIF': serif,
          if (onlyScore != null) 'CURATOR_LILYPOND_SCORE': '$onlyScore',
        },
      );
      Timer? killTimer;
      void terminate() {
        process.kill();
        killTimer ??= Timer(const Duration(seconds: 2), () => process.kill(ProcessSignal.sigkill));
      }

      cancel?.whenCancelled(terminate);
      var timedOut = false;
      final timer = Timer(timeout, () {
        timedOut = true;
        terminate();
      });
      final log = StringBuffer();
      // (What it says isn't always UTF-8: it quotes the line of a file in another encoding.)
      const decoder = Utf8Decoder(allowMalformed: true);
      final out = process.stdout.transform(decoder).forEach(log.write);
      final err = process.stderr.transform(decoder).forEach(log.write);
      final int code;
      try {
        code = await process.exitCode;
        await Future.wait([out, err]).timeout(const Duration(seconds: 2), onTimeout: () => const []);
      } finally {
        timer.cancel();
        killTimer?.cancel();
      }
      if (cancel?.cancelled ?? false) throw const DownloadException(DownloadProblem.cancelled);
      if (timedOut) throw TimeoutException('LilyPond took too long.', timeout);
      final text = log.toString();
      final problems = parseProblems(text, workPath: work.path);
      final pages = _pages(output);
      var data = dataFile.existsSync() ? dataFile.readAsStringSync() : null;
      if (code != 0 && problems.every((p) => !p.error)) {
        problems.add(LilyProblem(text.trim().split('\n').lastOrNull ?? 'LilyPond stopped.', error: true));
      }
      final engraved = pages.isNotEmpty && data != null;
      if (engraved && onlyScore != null && ((pickedIndex ?? onlyScore) != 0)) {
        final idx = pickedIndex ?? onlyScore;
        final header = idx == onlyScore ? '{"t":"picked","s":-1,"index":$idx}\n' : '{"t":"picked","s":-1,"index":$idx,"top":$onlyScore}\n';
        data = '$header$data';
      }
      return LilyPondRun(
        pages: engraved ? [for (final page in pages) relativeLinks(page, work.path)] : const [],
        data: engraved ? relativeData(data!, work.path) : null,
        problems: problems,
        log: text.replaceAll('${work.path}${Platform.pathSeparator}', ''),
      );
    } finally {
      ScratchSpace.release(work);
    }
  }

  /// The pages LilyPond drew the scores on, one a score, in the file's order: `<output>.svg`, or
  /// of several pages (several scores, a page of words) `<output>-<n>.svg`; each `\book` after the
  /// first as `<output>-curator-book<k>` (Curator's settings name it so). Those with anything the
  /// settings tagged.
  static List<String> _pages(String output) {
    final name = output.split(Platform.pathSeparator).last;
    final page = RegExp('^${RegExp.escape(name)}(?:-curator-book(\\d{1,6}))?(?:-(\\d{1,6}))?\\.svg\$');
    final found = <(int, int, File)>[
      for (final f in File(output).parent.listSync().whereType<File>())
        if (page.firstMatch(f.path.split(Platform.pathSeparator).last) case final m?) (int.parse(m[1] ?? '0'), int.parse(m[2] ?? '0'), f),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return [
      for (final (_, _, f) in found)
        if (f.readAsStringSync() case final svg when svg.contains('data-c=')) svg,
    ];
  }

  /// [svg] with its point-and-click links naming each file by its path in the score's folder
  /// ([workPath]'s), not where it was engraved: what the editor finds them by, and no path of
  /// this computer's saved in a project.
  @visibleForTesting
  static String relativeLinks(String svg, String workPath) {
    final prefix = workPath.replaceAll(r'\', '/');
    final forms = {
      for (final p in [prefix, '/$prefix']) ...{p, _percentEncoded(p), _percentEncoded(p, capitals: true)},
    }.where((p) => !p.startsWith('//')).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    var out = svg;
    for (final p in forms) {
      out = out.replaceAll('textedit://$p/', 'textedit://');
    }
    // A file found through `..` is named so (`score/../global.ily`): named as it is.
    return out.replaceAllMapped(RegExp(r'textedit://([^":]+)'), (m) => 'textedit://${_normalized(m[1]!)}');
  }

  /// [data], what Curator's settings wrote beside an engraving in [workPath], with the file each
  /// repeat is written in (its "span") named from the score's root, as its links are
  /// ([relativeLinks]); one elsewhere (LilyPond's own, or an import's beyond what the project keeps)
  /// by its name alone: a project keeps no folder of this computer's.
  static String relativeData(String data, String workPath) {
    final prefix = '${workPath.replaceAll(r'\', '/').toLowerCase()}/';
    return data.replaceAllMapped(RegExp(r'"span":\["((?:[^"\\]|\\.)*)"'), (m) {
      final file = (jsonDecode('"${m[1]}"') as String).replaceAll(r'\', '/');
      final named = file.toLowerCase().startsWith(prefix)
          ? _normalized(file.substring(prefix.length))
          : file.startsWith('/') || RegExp('^[A-Za-z]:/').hasMatch(file)
              ? file.split('/').last
              : _normalized(file);
      return '"span":[${jsonEncode(named)}';
    });
  }

  /// [path] with its `.` and `..` folders taken out where they can be (a leading `/` kept).
  static String _normalized(String path) {
    if (!path.contains('.')) return path;
    final out = <String>[];
    for (final s in path.split('/')) {
      if (s.isEmpty || s == '.') continue;
      if (s == '..' && out.isNotEmpty && out.last != '..') {
        out.removeLast();
      } else {
        out.add(s);
      }
    }
    return '${path.startsWith('/') ? '/' : ''}${out.join('/')}';
  }

  /// [path] as LilyPond (2.26) writes it in a link: every byte but letters, digits and `-._/`
  /// as `%xx`, in lowercase (or, [capitals], `%XX`).
  static String _percentEncoded(String path, {bool capitals = false}) {
    final out = StringBuffer();
    for (final b in utf8.encode(path)) {
      final c = String.fromCharCode(b), hex = b.toRadixString(16).padLeft(2, '0');
      out.write(RegExp(r'[A-Za-z0-9\-._/]').hasMatch(c) ? c : '%${capitals ? hex.toUpperCase() : hex}');
    }
    return out.toString();
  }

  /// The problems in what LilyPond said ([log]): `file:line:column: error: message` and the
  /// like (a file in [workPath] named by its path there).
  @visibleForTesting
  static List<LilyProblem> parseProblems(String log, {String? workPath}) {
    final out = <LilyProblem>[];
    final located = RegExp(r'^(.+?):(\d+):(\d+): (warning|error|fatal error|programming error): (.*)$');
    final plain = RegExp(r'^(warning|error|fatal error|programming error): (.*)$');
    for (final line in const LineSplitter().convert(log)) {
      if (located.firstMatch(line) case final m?) {
        var file = m.group(1)!;
        if (workPath != null && file.startsWith(workPath)) {
          file = _normalized(file.substring(workPath.length).replaceAll(r'\', '/').replaceFirst(RegExp(r'^/+'), ''));
        }
        out.add(LilyProblem(m.group(5)!.trim(),
            file: file, line: int.parse(m.group(2)!), column: int.parse(m.group(3)!), error: m.group(4) != 'warning'));
      } else if (plain.firstMatch(line) case final m?) {
        out.add(LilyProblem(m.group(2)!.trim(), error: m.group(1) != 'warning'));
      }
    }
    return out;
  }

  // MARK: Updating the syntax

  /// [text]'s `\version` (`"2.18.2"` as `[2, 18, 2]`), as LilyPond reads it: none a comment takes
  /// (`% …`, `%{ … %}`); null where it has none.
  static List<int>? versionOf(String text) => switch (_version.firstMatch(LilySource._withoutComments(text))) {
        final m? => [for (final n in m[1]!.split('.')) int.parse(n)],
        null => null,
      };

  static final _version = RegExp(r'\\version\s*"(\d{1,4}(?:\.\d{1,4})*)"');

  /// Whether LilyPond [version] (`2.24.4`) is older than this one; one that can't be read is.
  static bool isOlder(String version) {
    final v = [for (final n in version.split('.')) int.tryParse(n)];
    return v.contains(null) || _older([for (final n in v) n!]);
  }

  /// Whether [v] is a LilyPond older than this one.
  static bool _older(List<int> v) {
    final now = [for (final n in version.split('.')) int.parse(n)];
    for (var i = 0; i < now.length; i++) {
      final n = i < v.length ? v[i] : 0;
      if (n != now[i]) return n < now[i];
    }
    return false;
  }

  /// Which of a score's files ([texts], by path; the main one at [main]) are written for an older
  /// LilyPond than this one, each with the version it is from: its own `\version`, or (an included
  /// file with none) the main file's; none convert-ly can't read ([_convertible]) but where
  /// [unread] (to be given to it, which says why: an included file with none of its own is
  /// converted from the main file's then).
  static Map<String, String> olderIn(Map<String, String> texts, String main, {bool unread = false}) {
    final mainText = texts[main] ?? '', mainVersion = unread || _convertible(mainText) ? versionOf(mainText) : null;
    return {
      for (final MapEntry(key: path, value: text) in texts.entries)
        if (versionOf(text) ?? (path == main ? null : mainVersion) case final v? when _older(v) && (unread || _convertible(text))) path: v.join('.'),
    };
  }

  /// Whether convert-ly reads [text]'s version, as it does whatever version it is told to convert
  /// from: the first `\version` in it, a comment's too, of three numbers, or of two with an even
  /// second (a stable LilyPond); it stops at any other. A text with none it reads. Its string is
  /// read after any space, as it is given ([_converted]).
  static bool _convertible(String text) {
    final strict = RegExp(r'\\version\s*"([0-9]+(?:[.]([0-9]+))([.][0-9]+)?)"').firstMatch(text);
    if (strict != null && (strict[3] != null || (int.tryParse(strict[2]!)?.isEven ?? false))) return true;
    return !RegExp(r'\\version\s*"[0-9.]+"').hasMatch(text);
  }

  /// Its convert-ly, which updates a score written for an older LilyPond to this one's syntax, as
  /// a command (on Windows its script, run by the Python it comes with); null when it isn't here.
  static List<String>? get _convertLy {
    final exe = executable;
    if (exe == null) return null;
    final binDir = exe.parent.path;
    String at(String name) => [binDir, name].join(Platform.pathSeparator);
    final command = Platform.isWindows ? [at('python.exe'), at('convert-ly.py')] : [at('convert-ly')];
    return command.every((p) => File(p).existsSync()) ? command : null;
  }

  /// Whether [convert] can be run here.
  static bool get canConvert => _convertLy != null;

  /// The files of [texts] written for an older LilyPond ([olderIn]) updated to this one's syntax
  /// by its convert-ly, each `\version` this LilyPond's: those it changed, by path, and what it
  /// said (what it couldn't convert, and why). Throws a [StateError] when it isn't here.
  static Future<({Map<String, String> texts, List<LilyProblem> problems})> convert(Map<String, String> texts, String main) async {
    final command = _convertLy;
    if (command == null) throw StateError('convert-ly is not installed.');
    // those it can't read too, for what it says of them
    final older = olderIn(texts, main, unread: true), files = older.entries.toList();
    // a few at a time: a score of many files, each convert-ly holding three of the app's pipes
    final done = List<({String? text, List<LilyProblem> problems})?>.filled(files.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < files.length) {
        final i = next++;
        final MapEntry(key: path, value: from) = files[i];
        done[i] = await _converted(command, path, texts[path]!, from);
      }
    }

    await Future.wait([for (var i = 0; i < Platform.numberOfProcessors.clamp(1, 8); i++) worker()]);
    return (
      texts: convertedTexts(texts, main, older, [for (final d in done) d!.text]),
      problems: [for (final d in done) ...d!.problems],
    );
  }

  /// Of [texts] (the main file at [main]), those [convert] changed: of the files it was run on
  /// ([older], [olderIn]'s, each with the version it is from), what convert-ly gave ([results], in
  /// turn: the text as it was where it changed nothing, null where it stopped). An included file
  /// with no `\version` (converted from the main file's) gets its own, as convert-ly writes one:
  /// this LilyPond's where it is converted (changed or not), the one it is from where it is left
  /// and the main file isn't, so whatever comes of the main file's (left, its conversion not put
  /// in, undone) it isn't converted again, nor taken for converted.
  @visibleForTesting
  static Map<String, String> convertedTexts(Map<String, String> texts, String main, Map<String, String> older, List<String?> results) {
    final files = older.entries.toList();
    bool changed(int i) => results[i] != null && results[i] != texts[files[i].key];
    final mainConverted = files.indexed.any((f) => f.$2.key == main && changed(f.$1));
    String? converted(int i) {
      final MapEntry(key: path, value: from) = files[i];
      final text = results[i], was = texts[path] ?? '';
      if (path == main || versionOf(was) != null) return changed(i) ? text : null;
      if (text != null) return '\\version "$version"\n$text';
      return mainConverted ? '\\version "$from"\n$was' : null;
    }

    return {for (final (i, f) in files.indexed) f.key: ?converted(i)};
  }

  /// [text], the file at [path], updated by convert-ly ([command]) from LilyPond [from]: as it was
  /// where convert-ly changed nothing, null where it stopped; what it said.
  static Future<({String? text, List<LilyProblem> problems})> _converted(List<String> command, String path, String text, String from) async {
    final process = await Process.start(
      command.first,
      // from the version read here: convert-ly's own is the first `\version` in the text, one a
      // comment takes too; none added where there is none (an included file)
      [...command.skip(1), '-c', '-n', '--from=$from', '-'],
      environment: {'PYTHONIOENCODING': 'utf-8'},
    );
    const decoder = Utf8Decoder(allowMalformed: true);
    final out = process.stdout.transform(decoder).join(), err = process.stderr.transform(decoder).join();
    // its `\version` read and rewritten as LilyPond reads it, after any space: convert-ly's only
    // after spaces (one after a tab or a line break kept as it was, the file's syntax updated)
    process.stdin.add(utf8.encode(text.replaceAllMapped(RegExp(r'\\version(\s+)"'), (m) => m[1]!.replaceAll(' ', '').isEmpty ? m[0]! : r'\version "')));
    await process.stdin.close();
    final code = await process.exitCode;
    final converted = (await out).replaceAll('\r\n', '\n');
    final problems = conversionProblems(await err, path);
    if (code != 0 && problems.every((p) => !p.error)) problems.add(LilyProblem('convert-ly stopped.', file: path, error: true));
    return (text: code == 0 && (converted.isNotEmpty || text.isEmpty) ? converted : null, problems: problems);
  }

  /// What convert-ly said of the file at [path] ([said]): what it can't convert, each with what
  /// it says after (why, or what to do), its warnings and errors; not how far it got. It names
  /// itself as it was run: `convert-ly`, on Windows `convert-ly.py`.
  @visibleForTesting
  static List<LilyProblem> conversionProblems(String said, String path) {
    final out = <LilyProblem>[];
    final progress = RegExp(r'^(?:Applying conversion:\s*)?(?:\d+(?:\.\d+)+,?\s*)*');
    const name = r'convert-ly(?:\.py)?';
    final own = RegExp('^$name(?: \\(|: Processing)'), done = RegExp(r'There (?:was|were) \d+ errors?\.$');
    // an error about a file names it first, none from stdin: `error: : Invalid version string`
    final tagged = RegExp('^(?:$name: )?(warning|error|programming error):(?:\\s*:)? (.*)\$');
    var open = false; // the last line's message goes on in this one
    for (final line in const LineSplitter().convert(said)) {
      final text = line.replaceFirst(progress, '').trim();
      if (text.isEmpty || own.hasMatch(text) || done.hasMatch(text)) {
        open = false;
      } else if (tagged.firstMatch(text) case final m?) {
        out.add(LilyProblem(m[2]!.trim(), file: path, error: m[1] != 'warning'));
        open = true; // its second line: `Stopping at last successful rule`
      } else if (open) {
        final last = out.removeLast();
        out.add(LilyProblem('${last.message} $text', file: path, error: last.error));
      } else {
        out.add(LilyProblem(text, file: path));
        open = true;
      }
    }
    return out;
  }
}

/// What to tell the user about LilyPond's failed download ([LilyPondInstaller.failure]).
String describeLilyPondFailure(Object? failure) => switch (failure) {
      DownloadException(problem: DownloadProblem.network) => 'Can’t reach GitLab. Is the internet connected?'.tr,
      DownloadException(problem: DownloadProblem.disk) => 'Couldn’t write the download.'.tr,
      DownloadException(problem: DownloadProblem.corrupt || DownloadProblem.tooBig) => 'The download was damaged. Try again.'.tr,
      DownloadException(problem: DownloadProblem.status, :final status) => 'GitLab answered {status}.'.fill({'status': '${status ?? ''}'}),
      UnsupportedError() => 'Not available for this computer.'.tr,
      final FileSystemException e => describeError(e),
      _ => 'Couldn’t download LilyPond.'.tr,
    };

/// Where downloading LilyPond has got ([LilyPondInstaller.stage]).
enum LilyPondStage { idle, downloading, unpacking, failed }

/// Downloads LilyPond and unpacks it into place ([LilyPond.folder]), one install at a time,
/// for everything that shows it (Settings ▸ Download Hub, the prompt when a LilyPond file is
/// opened); or removes it.
class LilyPondInstaller extends ChangeNotifier {
  LilyPondInstaller._();
  static final instance = LilyPondInstaller._();

  LilyPondStage get stage => _stage;
  LilyPondStage _stage = LilyPondStage.idle;

  /// Bytes downloaded so far, of [total].
  int get received => _received;
  int _received = 0;
  int get total => LilyPond.package?.size ?? 0;

  /// Why the last install failed ([stage] failed).
  Object? get failure => _failure;
  Object? _failure;

  bool get busy => _stage == LilyPondStage.downloading || _stage == LilyPondStage.unpacking;

  DownloadCancel? _cancel;
  Future<bool>? _running;

  /// Downloads and installs it (the same install while one is under way); true once it is
  /// installed.
  Future<bool> install() => _running ??= _install().whenComplete(() => _running = null);

  void cancel() => _cancel?.cancel();

  Future<bool> _install() async {
    if (LilyPond.bundledInstalled) return true;
    final package = LilyPond.package;
    if (package == null) {
      _set(LilyPondStage.failed, failure: UnsupportedError('LilyPond has no build for this computer.'));
      return false;
    }
    final cancel = _cancel = DownloadCancel();
    _received = 0;
    _set(LilyPondStage.downloading);
    final downloads = AppFolders.folder('Downloads', cached: true);
    final archive = File('${downloads.path}${Platform.pathSeparator}${package.file}');
    try {
      await Downloader().fetch(HttpsSource(package.url), archive,
          sha256: package.sha256, size: package.size, maxBytes: package.size, cancel: cancel, onProgress: (received, _) {
        _received = received;
        notifyListeners();
      });
      if (cancel.cancelled) throw const DownloadException(DownloadProblem.cancelled);
      _set(LilyPondStage.unpacking);
      await unpack(archive, LilyPond.folder);
      ScratchSpace.release(archive); // installed: the download isn't needed
      _set(LilyPondStage.idle);
      return LilyPond.installed;
    } on DownloadException catch (e) {
      _set(e.problem == DownloadProblem.cancelled ? LilyPondStage.idle : LilyPondStage.failed, failure: e);
      return false;
    } on Exception catch (e) {
      _set(LilyPondStage.failed, failure: e);
      return false;
    } finally {
      _cancel = null;
    }
  }

  /// Unpacks [archive] (the release's, its files in `lilypond-<version>/`) into [into], whole or
  /// not at all: into a folder beside it, then renamed into place. The system's tar reads both
  /// a .tar.gz and a .zip (Windows 10's too), keeping the files' modes and links.
  @visibleForTesting
  static Future<void> unpack(File archive, Directory into) async {
    final parent = into.parent..createSync(recursive: true);
    final temp = Directory('${parent.path}${Platform.pathSeparator}.unpacking-${DateTime.now().microsecondsSinceEpoch}');
    try {
      temp.createSync();
      final result = await Process.run('tar', ['-xf', archive.path, '-C', temp.path]);
      if (result.exitCode != 0) throw FileSystemException('Couldn’t unpack LilyPond: ${result.stderr}'.trim(), archive.path);
      final top = Directory('${temp.path}${Platform.pathSeparator}lilypond-${LilyPond.version}');
      if (!top.existsSync()) throw FileSystemException('LilyPond’s download holds no lilypond-${LilyPond.version}', archive.path);
      if (into.existsSync()) into.deleteSync(recursive: true);
      top.renameSync(into.path);
    } finally {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    }
  }

  /// Removes the installed LilyPond.
  Future<void> remove() async {
    if (busy) return;
    final folder = LilyPond.folder;
    if (folder.existsSync()) await folder.delete(recursive: true);
    _set(LilyPondStage.idle);
  }

  void _set(LilyPondStage stage, {Object? failure}) {
    _stage = stage;
    _failure = failure;
    notifyListeners();
  }
}

/// Watches a LilyPond score on disk (its main `.ly` file and surrounding folder) for saves from
/// external editors (Frescobaldi, VS Code, Neovim) and calls [onChanged] with the freshly read
/// [LilySource] whenever its main file or any included file changes.
class LilySourceWatcher {
  LilySourceWatcher({required this.filePath, required this.onChanged, this.debounce = const Duration(milliseconds: 400)});

  final String filePath;
  final void Function(LilySource source) onChanged;
  final Duration debounce;

  StreamSubscription<FileSystemEvent>? _sub;
  Timer? _timer;
  LilySource? _last;
  bool _disposed = false;
  int _gen = 0;

  Future<void> start({LilySource? initial}) async {
    _last = initial;
    final dir = File(filePath).absolute.parent;
    if (!dir.existsSync()) return;
    _sub = dir.watch(recursive: true).listen(_onEvent, onError: (_) {});
  }

  void _onEvent(FileSystemEvent event) {
    if (_disposed) return;
    final lower = event.path.toLowerCase();
    if (!lower.endsWith('.ly') && !lower.endsWith('.ily')) return;
    _timer?.cancel();
    _timer = Timer(debounce, _check);
  }

  Future<void> _check() async {
    if (_disposed || !File(filePath).existsSync()) return;
    final gen = ++_gen;
    try {
      final fresh = await LilySource.readApart(filePath);
      if (_disposed || gen != _gen) return;
      if (_last != null && fresh.sameAs(_last!)) return;
      _last = fresh;
      onChanged(fresh);
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _sub?.cancel();
  }
}
