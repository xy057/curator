import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:score_engine/score_engine.dart' show WordsFormatException;

import 'legacy_project.dart';
import 'project_archive.dart';
import 'project_modules.dart';
import 'project_state.dart';

/// A project's settings for other projects (.ccf, Project Settings ▸ Export… / Import…): a zip
/// archive in [ProjectArchive]'s layout, as a project is, holding only the score-wide modules
/// ([ProjectModules.settings]: fonts, with an added music font's file, engraving, display,
/// extensions), as [of] leaves them: what a page of Project Settings sets for the whole score,
/// not for one instrument (brackets, groups' members, pairs), which another score's differ in.
/// Kept in settings.cura, in CuraScript; one saved by Curator 0.7 to 0.11.0-beta1 has its modules in JSON,
/// and one saved before modules ([LegacyProject]) has them in settings.json, as a project's `state`.
abstract final class SettingsFile {
  static const extension = 'ccf';
  static const mimeType = 'application/x-curator-settings';

  static const _stub = 'settings.json';
  static const _notOurs = 'That doesn’t look like a Curator settings file.';
  static const _newer = 'These settings are from a newer Curator. Update to import them!';

  /// [edits]' score-wide settings, nothing else.
  static EditState of(EditState edits) => EditState(
        transition: edits.transition,
        scrollFollow: edits.scrollFollow,
        motion: edits.motion,
        typography: edits.typography,
        barNumbers: edits.barNumbers,
        playheadColor: edits.playheadColor,
        colorNames: edits.colorNames,
        nameColors: edits.nameColors,
        groupSections: edits.groupSections,
        captionFont: edits.captionFont,
        fonts: edits.fonts,
        embedFont: edits.embedFont,
        engraving: edits.engraving,
        extensions: edits.extensions,
        textDynamics: edits.textDynamics,
        rehearsalInRow: edits.rehearsalInRow,
        centeredLyrics: edits.centeredLyrics,
        dynamicsBetween: edits.dynamicsBetween,
      );

  /// Writes [settings] ([of] them), built beside [path] and moved into place at the end.
  static Future<void> write(String path, EditState settings) => Isolate.run(() => _write(path, of(settings)));

  /// Reads a settings file: its settings ([of]), and whether it was saved in an older format,
  /// before modules ([LegacyProject]: Curator 0.6.1 and before) or with its modules in JSON
  /// (Curator 0.7 to 0.11.0-beta1); it is never written so. Throws a [FormatException] saying what is
  /// wrong.
  static Future<({EditState settings, bool olderFormat})> read(String path) => Isolate.run(() => _read(path));

  static void _write(String path, EditState settings) {
    ProjectArchive.writeFile(path,
        (zip, _) => ProjectArchive.write(zip, ProjectState(edits: settings), mimeType: mimeType, stub: _stub, modules: ProjectModules.settings));
  }

  static ({EditState settings, bool olderFormat}) _read(String path) {
    final input = InputFileStream(path);
    try {
      final Archive archive;
      try {
        archive = ZipDecoder().decodeStream(input);
      } on Exception {
        throw const FormatException(_notOurs);
      }
      try {
        final (fields: _, :state, :layout) = ProjectArchive.load(archive,
            mimeType: mimeType, stub: _stub, modules: ProjectModules.settings, notOurs: _notOurs, newer: _newer, keepForeign: false);
        return (settings: of(state.edits), olderFormat: layout < ProjectArchive.layout);
      } on WordsFormatException {
        rethrow; // said in the app's language ("{file} is too big."), and of no project
      } on FormatException catch (e) {
        throw FormatException(e.message.replaceFirst('The project is damaged', 'The settings are damaged'));
      }
    } finally {
      input.closeSync();
    }
  }
}
