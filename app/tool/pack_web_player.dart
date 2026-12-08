// Zips the web player `flutter build web -t lib/web_player/main.dart` made in build/web_player
// into assets/web_player/player.zip, which File ▸ Export to Web… copies beside a page. What a
// page never loads stays out: the renderers a JavaScript build doesn't use, debug symbols, and
// the app's own assets (the sample project, the player itself, the translations, Align's model,
// the desktop's sound engine, the licences of the desktop's libraries, Curator's own a second time,
// the desktop's Sky typefaces and its icons, which the font manifest then names none of, and what
// only the desktop reads: Attacca, the AI exam, the app's icon, the help, the Lua plugins, LilyPond's
// settings, the web plugins, a page carrying its own of each it has).
// Run from app/: `dart run tool/pack_web_player.dart` (`make web-player` does).
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';

const _left = [
  r'\.symbols$',
  r'^canvaskit/(skwasm|wimp)',
  r'^canvaskit/webparagraph/',
  r'^assets/assets/(demo|web_player|l10n|basic_pitch)/', // (the player is in English)
  r'^assets/assets/(daw_link|exam|icon|help|plugins|lilypond|licenses|web_plugins)/', // the desktop's alone
  r'^assets/packages/flutter_soloud/',
  r'^assets/packages/score_engine/assets/licenses/', // Verovio's and PDFium's: neither is in a page
  r'^assets/assets/LICENSE\.txt$', // Curator's: a page has it once, as LICENSE.txt (below)
  r'^assets/assets/fonts/(Jost|JetBrainsMono|MaterialSymbols)', // Sky's and the desktop's icons (a page's are Material's)
  r'^\.last_build_id$',
];

void main() {
  final build = Directory('build/web_player');
  if (!build.existsSync()) {
    stderr.writeln('No build/web_player: build the web player first (make web-player).');
    exit(1);
  }
  final left = [for (final p in _left) RegExp(p)];
  final archive = Archive();
  for (final file in build.listSync(recursive: true).whereType<File>()) {
    final name = file.path.substring(build.path.length + 1).replaceAll(r'\', '/');
    if (left.any((p) => p.hasMatch(name))) continue;
    final bytes = file.readAsBytesSync();
    archive.add(ArchiveFile.bytes(name, name == 'assets/FontManifest.json' ? _fontsKept(bytes, left) : bytes));
  }
  // Curator's licence goes with every page (the GPL asks that it go with the program); the
  // export writes where its source is (SOURCE.txt) beside it.
  archive.add(ArchiveFile.bytes('LICENSE.txt', File('../LICENSE').readAsBytesSync()));
  final out = File('assets/web_player/player.zip')..createSync(recursive: true);
  out.writeAsBytesSync(ZipEncoder().encodeBytes(archive));
  stdout.writeln('${out.path}: ${archive.length} files, ${(out.lengthSync() / (1 << 20)).toStringAsFixed(1)} MB');
}

/// The font manifest [manifest] without the files left out ([left]), nor a family left none: a
/// page loads every font its manifest names.
List<int> _fontsKept(List<int> manifest, List<RegExp> left) {
  final kept = [
    for (final family in (jsonDecode(utf8.decode(manifest)) as List<Object?>).cast<Map<String, Object?>>())
      if ([
        for (final font in (family['fonts'] as List<Object?>).cast<Map<String, Object?>>())
          if (!left.any((p) => p.hasMatch('assets/${font['asset']}'))) font,
      ] case final fonts when fonts.isNotEmpty)
        {...family, 'fonts': fonts},
  ];
  return utf8.encode(jsonEncode(kept));
}
