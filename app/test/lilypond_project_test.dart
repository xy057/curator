// A LilyPond project: opened as LilyPond engraved it (the engine's fixture), saved and opened
// again without LilyPond; one whose files are not where they should be is damaged; what LilyPond
// says in another encoding.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:curated_score/app_settings.dart';
import 'package:curated_score/editor_controller.dart';
import 'package:curated_score/lilypond.dart';
import 'package:curated_score/project_document.dart';
import 'package:curated_score/project_file.dart';
import 'package:curated_score/project_state.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:score_engine/score_engine.dart' show CuraData;

/// The engine's fixture: a score LilyPond 2.26.0 engraved with Curator's settings (its .ly, .svg
/// and .jsonl).
const _fixture = '../packages/score_engine/test/lilypond/fixture';

LilyPondProject _project({String folder = '', Map<String, Uint8List> files = const {}}) => LilyPondProject(
    folder: folder,
    files: files,
    svg: File('$_fixture.svg').readAsStringSync(),
    data: File('$_fixture.jsonl').readAsStringSync(),
    version: LilyPond.version);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('lilypond-project-'));
  tearDown(() {
    // Read again by the next test: the bundle keeps what it read as a future of this test's
    // clock, which nothing moves after it.
    rootBundle.evict(LilyPond.settingsAsset);
    dir.deleteSync(recursive: true);
  });

  test('a LilyPond project: opened as LilyPond engraved it, saved and opened again without LilyPond; put right as it was imported, unsaved; one naming a file outside its folder, or missing one, damaged', () async {
    // A LilyPond score opens as LilyPond engraved it, and saved, opens again without LilyPond.
    {
      final c = EditorController(vsync: const TestVSync());
      addTearDown(c.dispose);
      final project = _project(folder: 'score', files: {'global.ily': Uint8List.fromList(utf8.encode('x = 1\n'))});
      await c.openLilyPond('fixture.ly', File('$_fixture.ly').readAsBytesSync(), project);
      expect((c.isLilyPond, c.isPdf, c.projectState.kind), (true, false, ProjectKind.lilypond));
      expect(c.score!.lilypond, isNotNull);
      expect([for (final p in c.score!.metadata.parts) p.name], ['Flute', 'Clarinet in B♭', 'Piano', 'Voice', 'Drums']);
      // Its staves are LilyPond's: none for two players to share. Its notes are there to curate by.
      expect(c.condensable, isEmpty);
      expect(c.canAutoCurate, isTrue);
      expect(c.projectState.lilypond, same(project));

      final path = '${dir.path}/song.ccs';
      await ProjectFile.write(path, ProjectContents(scoreName: c.source!.name, scoreBytes: c.source!.bytes, state: c.projectState));
      final zip = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
      final document = CuraData.read(utf8.decode(zip.findFile('project.cura')!.content));
      expect(document.modules.firstWhere((m) => m.id == 'lilypond').data,
          {'version': LilyPond.version, 'settings': 1, 'folder': 'score', 'files': ['global.ily']});
      expect(utf8.decode(zip.findFile('lilypond/files/global.ily')!.content), 'x = 1\n');
      expect(zip.findFile('lilypond/score.svg'), isNotNull);

      final opened = await ProjectFile.read(path, mediaDirectory: '${dir.path}/media');
      expect(opened.state.kind, ProjectKind.lilypond);
      final again = EditorController(vsync: const TestVSync());
      addTearDown(again.dispose);
      await again.openProject(name: opened.scoreName, scoreBytes: opened.scoreBytes, state: opened.state);
      expect((again.isLilyPond, again.fileName), (true, 'fixture.ly'));
      expect((again.lilypond!.folder, again.lilypond!.svg == project.svg), ('score', true));
      expect(again.lilypond!.files.keys, ['global.ily']);
      expect(again.score!.timeline.measureStarts, c.score!.timeline.measureStarts);
    }

    // Imported as LilyPond engraved it, the file is all of it: saved; put right in the LilyPond
    // editor as it was imported, it is in no file: unsaved from the start.
    for (final edited in [false, true]) {
      final c = EditorController(vsync: const TestVSync());
      final doc = ProjectDocument(c, AppSettings.memory()..autosave = Duration.zero);
      addTearDown(() {
        doc.dispose();
        c.dispose();
      });
      await doc.importLilyPond('$_fixture.ly', File('$_fixture.ly').readAsBytesSync(), _project(), edited: edited);
      expect((c.isLilyPond, doc.isDirty), (true, edited));
    }
    // What the LilyPond editor gives back is edited where it differs (a file's bytes too), not
    // because it is another source.
    final files = {'a.ily': Uint8List.fromList(utf8.encode('x = 1\n'))};
    final read = LilySource(name: 'a.ly', text: 'b', files: files);
    expect([
      LilySource(name: 'a.ly', text: 'b', files: {'a.ily': Uint8List.fromList(utf8.encode('x = 1\n'))}).sameAs(read),
      LilySource(name: 'a.ly', text: 'c', files: files).sameAs(read),
      LilySource(name: 'a.ly', text: 'b', files: {'a.ily': Uint8List.fromList(utf8.encode('x = 2\n'))}).sameAs(read),
    ], [true, false, false]);

    // A project naming a LilyPond file outside its folder, or missing one, is damaged.
    {
      final path = '${dir.path}/files.ccs';
      await ProjectFile.write(
          path,
          ProjectContents(
              scoreName: 'a.ly', scoreBytes: Uint8List(1), state: ProjectState(lilypond: _project(files: {'a.ily': Uint8List(2)}))));
      final good = File(path).readAsBytesSync();
      for (final files in [
        ['../a.ily'],
        ['/a.ily'],
        ['b.ily'], // not in the project
      ]) {
        final archive = Archive();
        for (final f in ZipDecoder().decodeBytes(good).files) {
          if (f.name != 'project.cura') {
            archive.addFile(ArchiveFile.bytes(f.name, f.content));
            continue;
          }
          final (:fields, :modules) = CuraData.read(utf8.decode(f.content));
          archive.addFile(ArchiveFile.string(
              f.name,
              CuraData.write(fields, modules: [
                for (final m in modules) m.id == 'lilypond' ? (id: m.id, version: m.version, optional: m.optional, data: {'version': LilyPond.version, 'files': files}) : m,
              ])));
        }
        File(path).writeAsBytesSync(ZipEncoder().encodeBytes(archive));
        await expectLater(ProjectFile.read(path, mediaDirectory: '${dir.path}/media'),
            throwsA(isA<FormatException>().having((e) => e.message, 'message', startsWith('The project is damaged'))),
            reason: '$files');
      }
    }

    // What LilyPond says of a file that isn't UTF-8 (it quotes the line) is read, not thrown: the
    // problem comes with its file and line.
    if (!Platform.isWindows) {
      final script = File('${dir.path}/lilypond')
        ..writeAsStringSync("#!/bin/sh\nprintf 'parts/a.ily:3:5: error: syntax error\\n  caf\\351 = 4\\n' >&2\nexit 1\n");
      Process.runSync('chmod', ['+x', script.path]);
      LilyPond.debugExecutable = script;
      addTearDown(() => LilyPond.debugExecutable = null);
      final run = await LilyPond.engrave(LilySource(name: 'a.ly', text: 'c', files: {'parts/a.ily': Uint8List.fromList([99, 0xe9])}));
      expect(run.engraved, isFalse);
      expect([for (final p in run.problems) (p.file, p.line, p.column, p.message, p.error)], [('parts/a.ily', 3, 5, 'syntax error', true)]);
      expect(run.log, contains('caf\u{fffd} = 4'));
    }
  });
}
