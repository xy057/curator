import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:score_engine/score_engine.dart';

import 'app_settings.dart';
import 'editor_controller.dart';
import 'file_names.dart';
import 'project_archive.dart' show ChangedOnDisk;
import 'project_file.dart';
import 'project_modules.dart';
import 'project_state.dart';
import 'project_watch.dart';
import 'score_replacement.dart';
import 'scratch_space.dart';
import 'l10n/l10n.dart';

/// The demo project, bundled with the app.
const sampleProjectAsset = 'assets/demo/WI275 - 01 Intro.ccs';

/// A blank MusicXML score: one treble staff named [part], 4/4, [bars] bars of rests.
String blankMusicXml({required String part, int bars = 4}) {
  String escape(String text) => text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<score-partwise version="4.0">\n'
      '<part-list><score-part id="P1"><part-name>${escape(part)}</part-name></score-part></part-list>\n<part id="P1">\n');
  for (var bar = 1; bar <= bars; bar++) {
    b.write('<measure number="$bar">');
    if (bar == 1) b.write('<attributes><divisions>1</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef></attributes>');
    b.write('<note><rest measure="yes"/><duration>4</duration><voice>1</voice><type>whole</type></note>');
    if (bar == bars) b.write('<barline location="right"><bar-style>light-heavy</bar-style></barline>');
    b.write('</measure>\n');
  }
  b.write('</part>\n</score-partwise>\n');
  return b.toString();
}

/// A reload given up: the project was edited here while it was read ([ProjectDocument.reload]).
class EditedMeanwhile implements Exception {
  const EditedMeanwhile();

  @override
  String toString() => 'The project was edited meanwhile.';
}

/// The open project: where it is saved, whether it has unsaved changes, and autosave.
class ProjectDocument extends ChangeNotifier {
  ProjectDocument(this.controller, this.settings) {
    controller.inTurn = _oneAtATime; // a recording replaced while a save embeds it would be gone
    controller.fileText = () => controller.source == null ? null : ProjectFile.text(_contents());
    controller.editRevision.addListener(_edited);
    settings.addListener(_settingsChanged);
    _settingsChanged();
  }

  final EditorController controller;
  final AppSettings settings;

  /// Called when an autosave fails (a manual save reports its error to the caller).
  void Function(Object error)? onAutosaveError;

  /// Called when autosaves are held back: by a change made elsewhere, not yet reloaded or set aside
  /// ([changedOnDisk]), once a change, from the autosave after the one that found it (asked about
  /// then: the page's to ask); or by the file [gone] from where it was saved (moved, renamed or
  /// deleted elsewhere: not made again there but by Save), once it goes. True: said; false: to be
  /// said by a later autosave.
  bool Function({required bool gone})? onAutosaveHeld;

  /// Where the project is saved; null until it has been saved once. Watched while it is
  /// ([changedOnDisk]).
  String? get path => _path;
  String? __path;
  String? get _path => __path;
  set _path(String? path) {
    __path = path;
    _watch.watch(path);
    if (path == null) _known = _seen = null;
  }

  int _savedRevision = 0;
  bool _dirty = false;

  /// True when there are changes since the last save (or since opening).
  bool get isDirty => _dirty;

  /// The name for the title bar: the project file, or the imported score.
  String? get title => _path != null ? fileNameOf(_path!) : controller.fileName;

  bool get isSaving => _saving != null;

  /// Completes once no save is under way (nor one started meanwhile: saves run one at a time).
  Future<void> get saved async {
    for (var saving = _saving; saving != null; saving = _saving) {
      await saving;
    }
  }

  /// True while the open project is as Curator 0.11.0-beta1 and before saved it ([OpenedProject.olderFormat]),
  /// not saved since: the next save (an autosave too) writes it in CuraScript, which they can't open.
  bool get isOlderFormat => _olderFormat;
  bool _olderFormat = false;

  /// True while the open project keeps a module a newer Curator wrote, of one this version has
  /// ([ProjectModules.keepsNewer]): changes to what it holds aren't saved.
  bool get keepsNewerModules => ProjectModules.keepsNewer(controller.foreign);

  /// True while the bundled demo is open: it can't be saved (Save and Save As are off) and
  /// its changes are never unsaved, so closing it asks nothing.
  bool get isSample => _isSample;
  bool _isSample = false;
  Future<void>? _saving;

  // MARK: Changed elsewhere

  /// The project's file watched for changes made elsewhere: each looked at in turn ([checkDisk]).
  late final _watch = ProjectWatch(_looked);

  /// The project's file as this document last read or wrote it (or set aside: [keepMine]).
  FileMark? _known;

  /// The file as it was found changed elsewhere since, as last looked at ([changedOnDisk]); null:
  /// it hasn't been. [_failed]: as it was when reading it again failed ([reloadFailed]).
  FileMark? _seen, _failed;

  /// What autosaves were last said held back by ([onAutosaveHeld]): the change's digest (or its
  /// mark), or [_gone].
  Object? _heldSaid;
  static final _gone = Object();

  /// Whether a look is waiting.
  var _looking = false;

  /// Told when the project's file is found changed elsewhere (by its folder's watch, or an
  /// autosave that wouldn't write over it), and again only when it changes again: a question put
  /// off is the page's to ask again.
  VoidCallback? onChangedOnDisk;

  /// True while the project's file has changed elsewhere since this document last read or wrote
  /// it, not yet reloaded ([reload]) or set aside ([keepMine]): an autosave doesn't write over it.
  bool get changedOnDisk => _seen != null;

  /// True while the change found ([changedOnDisk]) couldn't be read again ([reload] threw: a newer
  /// Curator's, or locked): not tried again by itself until it changes again, and still not
  /// written over by an autosave.
  bool get reloadFailed => _seen != null && _seen == _failed;

  void _looked() {
    if (_looking) return;
    _looking = true;
    unawaited(_oneAtATime(_look).then((news) {
      if (news == true) onChangedOnDisk?.call();
    }, onError: (Object _) {}).whenComplete(() => _looking = false));
  }

  /// How long a file found changed must stay as it is before it is taken as written.
  static const settling = Duration(milliseconds: 250);

  /// Whether the project's file has changed elsewhere ([changedOnDisk]), looked at in turn with
  /// opening and saving (so that this document's own save is never taken for a change).
  /// [writing]: about to be written over (Save), so that one still being written elsewhere counts
  /// as changed.
  Future<bool> checkDisk({bool writing = false}) => _oneAtATime(() async {
        final news = await _look();
        return changedOnDisk || writing && news == null;
      });

  /// Looks at the file: true when it is found changed elsewhere, since this document last read or
  /// wrote it, or since it was last found so ([_seen]); false: not; null: it can't be told yet.
  /// Told apart by its size or time, then its contents' digest (a file written back the same is
  /// the same). One gone (moved away) isn't a change; one still being written (or gone, or put
  /// back, as it was looked at) can't be told yet, and is looked at again once it settles.
  Future<bool?> _look() async {
    final path = _path, against = _seen ?? _known;
    if (path == null || against == null || _isSample) return false;
    final now = await fileMarkOf(path, print: false);
    if (now != null && sameStat(now, against)) return false;
    await Future<void>.delayed(settling);
    final settled = await fileMarkOf(path);
    if (now == null && settled == null) return false;
    if (now == null || settled == null || !sameStat(settled, now)) {
      _watch.soon();
      return null;
    }
    if (settled.print != null && settled.print == against.print) {
      if (_seen != null) {
        _seen = settled;
      } else {
        _known = settled;
      }
      return false;
    }
    _seen = settled;
    notifyListeners();
    return true;
  }

  /// The file as it is now set aside, the project kept as it is here (Keep Mine): the next save
  /// writes over it.
  Future<void> keepMine() => _oneAtATime(() async {
        if (_path case final path?) _known = await fileMarkOf(path) ?? _known;
        _seen = null;
        notifyListeners();
      });

  /// Reads the project's file again in place ([changedOnDisk]): the tab, the playhead, the
  /// score's and the timeline's zoom and whether it plays kept; its Undo history and what is
  /// selected go, as opening's do. Either it reloads, or (it throws and) nothing changes. Returns
  /// what went wrong with the recording, as [open]. [revision]: the edits it may replace, as they
  /// were when it was decided ([EditorController.editRevision]); edited since (a gesture ending,
  /// an edit as it is read), it throws [EditedMeanwhile], the edits kept. An edit made as its
  /// recordings load is unsaved after.
  Future<String?> reload(int revision) => _oneAtATime(() async {
        final path = _path;
        if (path == null || _isSample) return null;
        final c = controller;
        await c.betweenGestures();
        if (c.editRevision.value != revision) throw const EditedMeanwhile();
        final tab = c.tab, time = c.playback.time.value, timeline = c.viewport.view, playing = c.playback.isPlaying && !c.playback.followsDaw;
        final String? problem;
        try {
          problem = await _open(path, reloading: revision);
        } catch (e) {
          if (e is! EditedMeanwhile) _failed = _seen;
          rethrow;
        }
        c.tab = tab;
        c.viewport.keep(timeline, duration: c.playback.duration);
        if ((c.playback.time.value - time).abs() > 1e-6) c.playback.seek(time);
        if (playing) c.playback.play();
        return problem;
      });

  // MARK: One at a time

  /// Opening, importing, closing, saving (autosaves too) and loading a recording
  /// ([EditorController.inTurn]) run one at a time, in the order asked. Interleaved, a second
  /// open could replace the score while the first was still loading its recording, and leave
  /// one project's score under the other's path for the next save; an autosave in the middle
  /// of an open would write the new project over the old one's file; a recording loaded during
  /// a save would delete the converted file it embeds.
  Future<void> _queue = Future.value();

  Future<T> _oneAtATime<T>(Future<T> Function() job) {
    final run = _queue.then((_) => job());
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  // MARK: Opening

  /// Opens a .ccs project. Either it opens and becomes this document, or (it throws and)
  /// nothing changes. Returns what went wrong with the recording, if anything: the project
  /// still opens without it.
  Future<String?> open(String path) => _oneAtATime(() => _open(path));

  /// [reloading]: the file read again in place ([reload]), over the edits as they were at that
  /// revision: the view as it is here, not as saved, and not counted as opened again among the
  /// recent.
  Future<String?> _open(String path, {int? reloading}) async {
    final String? recordingProblem;
    final Map<String, String>? unreadTakes, unreadStems;
    final MissingMedia? missingMedia;
    final previousMedia = _mediaDirectory;
    final mediaDirectory = ScratchSpace.folder('project');
    // Marked before it is read: a change meanwhile is a change since.
    final mark = await fileMarkOf(path);
    void still() {
      if (reloading != null && controller.editRevision.value != reloading) throw const EditedMeanwhile();
    }

    var installed = -1;
    try {
      final project = await ProjectFile.read(path, mediaDirectory: mediaDirectory.path);
      still();
      final problem = await controller.openProject(
        name: project.scoreName,
        scoreBytes: project.scoreBytes,
        state: reloading != null ? project.state.copyWith(view: controller.projectState.view) : project.state,
        mediaPath: project.media?.path,
        takePaths: project.takes,
        stemPaths: project.stems,
        installing: still,
        installed: () => installed = controller.editRevision.value,
        again: reloading != null,
      );
      final missing = project.media?.missingPath;
      recordingProblem = problem ?? (missing == null ? null : 'Can’t find the linked recording:\n{file}'.fill({'file': missing}));
      _olderFormat = project.olderFormat;
      missingMedia = project.media?.link;
      unreadTakes = project.state.foreign.containsKey(ProjectModules.takes.id) ? project.takes : null;
      unreadStems = project.state.foreign.containsKey(ProjectModules.stems.id) ? project.stems : null;
    } catch (_) {
      ScratchSpace.release(mediaDirectory);
      rethrow;
    }
    _mediaDirectory = mediaDirectory;
    _unreadTakes = unreadTakes;
    _unreadStems = unreadStems;
    _missingMedia = missingMedia;
    ScratchSpace.release(previousMedia);
    _path = path;
    _known = mark;
    _seen = null;
    _isSample = false;
    // Read again while the user works on: an edit made as its recordings load is theirs.
    _markSaved(reloading != null ? installed : controller.editRevision.value);
    if (reloading == null) settings.addRecent(path);
    return recordingProblem;
  }

  /// A score file at [path] as a new project, in no project file yet (Open… with a MusicXML
  /// score): the file is all of it, so nothing is unsaved.
  Future<void> importScore(String path) => _oneAtATime(() async {
    await controller.openFile(path);
    _imported(path);
  });

  /// A PDF score at [path] ([bytes], open as [pages]) as a new project, read as [layout]
  /// ([EditorController.openPdf]; failing, the pages are still the caller's). What the import set
  /// out is in no file, so it has unsaved changes from the start.
  Future<void> importPdf(String path, Uint8List bytes, PdfPages pages, PdfScoreLayout layout) => _oneAtATime(() async {
    await controller.openPdf(fileNameOf(path), bytes, pages, layout);
    _imported(path, unsaved: true);
  });

  /// A LilyPond score at [path] as a new project: its main file's [bytes], with the files it
  /// includes and LilyPond's engraving of it ([lilypond]; [EditorController.openLilyPond]).
  /// [edited]: put right in the LilyPond editor as it was imported, so in no file: it has unsaved
  /// changes from the start.
  Future<void> importLilyPond(String path, Uint8List bytes, LilyPondProject lilypond, {bool edited = false}) => _oneAtATime(() async {
    await controller.openLilyPond(fileNameOf(path), bytes, lilypond);
    _imported(path, unsaved: edited);
  });

  /// A MIDI file at [path] as a new project, shown as rows of its notes
  /// ([EditorController.openMidi]). Refused before it is read when it is too big.
  Future<void> importMidi(String path) => _oneAtATime(() async {
    if (await File(path).length() > EditorController.maxMidiBytes) throw const FormatException('That MIDI file is too big.');
    await controller.openMidi(fileNameOf(path), await File(path).readAsBytes());
    _imported(path);
  });

  /// A new LilyPond score, written in the LilyPond editor: its main file [name] and [bytes],
  /// with LilyPond's engraving of it ([lilypond]). A new project whose score is in no file, so
  /// it has unsaved changes from the start.
  Future<void> newLilyPond(String name, Uint8List bytes, LilyPondProject lilypond) => _oneAtATime(() async {
    await controller.openLilyPond(name, bytes, lilypond);
    _imported(null);
  });

  /// File ▸ New Project: a blank score ([blankMusicXml]: one staff, [part], a few empty bars)
  /// as a new project, named [name], to write in the score editor or replace (Project Info ▸
  /// Score ▸ Replace…); in no file, so it has unsaved changes from the start.
  Future<void> newScore(String name, String part) => _oneAtATime(() async {
    await controller.openMusicXml(name, utf8.encode(blankMusicXml(part: part)));
    _imported(null);
  });

  /// A score opened as a new project, from the file at [path] (null: from none): nothing of the
  /// one before kept, nothing saved yet. [unsaved]: the file isn't all of it (a PDF's layout, a
  /// score put right as it was imported), so it has unsaved changes from the start, as a score
  /// from no file has.
  void _imported(String? path, {bool unsaved = false}) {
    ScratchSpace.release(_mediaDirectory); // the project before had its recording unpacked there
    _mediaDirectory = null;
    _unreadTakes = null;
    _unreadStems = null;
    _missingMedia = null;
    _path = null;
    _isSample = false;
    _olderFormat = false;
    // A score from no file, or more than its file, has nothing kept anywhere yet: closing asks to save it.
    _markSaved(path == null || unsaved ? -1 : controller.editRevision.value);
    if (path != null) settings.addRecent(path);
  }

  /// Project Info ▸ Score ▸ Replace… with the score file at [path]: engraved with this project's
  /// edits carried over ([EditorController.prepareReplacement]); nothing changes yet.
  Future<ScoreReplacement> prepareReplacement(String path) =>
      _oneAtATime(() => controller.prepareReplacement(path));

  /// A score's [bytes] (the score editor's, or the PDF import's [pdf], of [pages] or the open
  /// PDF, or a LilyPond score's main file, as LilyPond engraved it: [lilypond]) engraved with
  /// this project's edits carried over ([EditorController.prepareReplacementWith]); nothing
  /// changes yet.
  Future<ScoreReplacement> prepareReplacementWith(String name, Uint8List bytes,
          {PdfScoreLayout? pdf, PdfPages? pages, LilyPondProject? lilypond, bool midi = false, Map<int, int>? barMap}) =>
      _oneAtATime(() => controller.prepareReplacementWith(name, bytes, pdf: pdf, pages: pages, lilypond: lilypond, midi: midi, barMap: barMap));

  /// Puts [replacement] in place of the score: the project, its path and recording stay,
  /// with unsaved changes. True once it is in, false let go ([EditorController.replaceScore]:
  /// the score changed meanwhile throws).
  Future<bool> replaceScore(ScoreReplacement replacement, {Future<bool> Function()? gone}) =>
      _oneAtATime(() => controller.replaceScore(replacement, gone: gone));

  /// Opens the demo project to try things in; it can't be saved ([isSample]). Returns the
  /// same as [open].
  Future<String?> openSample() => _oneAtATime(() async {
    final data = await rootBundle.load(sampleProjectAsset);
    final folder = ScratchSpace.folder('sample');
    final file = File('${folder.path}${Platform.pathSeparator}${sampleProjectAsset.split('/').last}');
    await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    try {
      final missing = await _open(file.path);
      settings.removeRecent(file.path); // a temporary copy: nothing to reopen
      _path = null;
      _isSample = true;
      _olderFormat = false; // never saved
      _markSaved(controller.editRevision.value);
      return missing;
    } finally {
      ScratchSpace.release(folder); // its score and recording are unpacked by now
    }
  });

  /// Closes the project (File ▸ Close); unsaved changes are the caller's to ask about.
  Future<void> close() => _oneAtATime(() async {
    await controller.close();
    ScratchSpace.release(_mediaDirectory);
    _mediaDirectory = null;
    _unreadTakes = null;
    _unreadStems = null;
    _missingMedia = null;
    _path = null;
    _isSample = false;
    _olderFormat = false;
    _markSaved(controller.editRevision.value);
  });

  // MARK: Saving

  /// Saves to [path] (Save As…), or to where the project already is (Save). The file found
  /// changed elsewhere as it is written over ([ChangedOnDisk]) is left, and that thrown: the
  /// page's to ask about; one only written back the same is written over.
  Future<void> save([String? path]) => _oneAtATime(() async {
        try {
          await _save(path);
        } on ChangedOnDisk {
          await _look();
          if (changedOnDisk) rethrow;
          await _save(path);
        }
      });

  /// One save at a time ([_oneAtATime]); each picks up the edits made until it starts.
  Future<void> _save(String? path) async {
    if (_isSample) throw StateError('The sample can’t be saved.');
    final target = path ?? _path;
    if (target == null) throw StateError('The project has not been saved yet: choose where to save it.');
    final completer = Completer<void>();
    _saving = completer.future;
    notifyListeners();
    try {
      final revision = controller.editRevision.value;
      final contents = _contents();
      // Over the file as this document last read or wrote it: one put there meanwhile is left.
      final over = target == _path ? _known : null;
      final wrote = await ProjectFile.write(target, contents, over: over == null ? null : (size: over.size, modified: over.modified));
      if (contents.media != null) _missingMedia = null; // it has a recording now: the one it couldn't find is forgotten
      _path = target;
      // As written: one put there since it was moved in is a change.
      final now = await fileMarkOf(target);
      _known = now != null && now.size == wrote.size && now.modified == wrote.modified ? now : (size: wrote.size, modified: wrote.modified, print: null);
      _seen = null;
      _olderFormat = false;
      _markSaved(revision);
      if (path != null) settings.addRecent(target);
    } finally {
      _saving = null;
      completer.complete();
      notifyListeners();
    }
  }

  ProjectContents _contents() {
    final source = controller.source!;
    final track = controller.track, focus = controller.focus;
    // A recording that couldn't be read is saved as it came.
    ProjectMedia? media(String id) => switch (controller.recordingOf(id)) {
          final r? => ProjectMedia(name: r.name, embedFrom: r.path),
          null => null,
        };
    return ProjectContents(
      scoreName: source.name,
      scoreBytes: source.bytes,
      state: controller.projectState,
      media: track != null ? ProjectMedia(name: track.name, embedFrom: track.file) : focus == null ? null : media(focus),
      missingMedia: _missingMedia,
      takes: _unreadTakes != null
          ? {for (final MapEntry(key: id, value: path) in _unreadTakes!.entries) id: ProjectMedia(name: fileNameOf(path), embedFrom: path)}
          : {
              for (final t in controller.takes)
                if (t.id != focus) t.id: ?media(t.id),
            },
      stems: {
        for (final MapEntry(key: id, value: path) in (_unreadStems ?? {for (final s in controller.stems.list) s.id: ?controller.stems.fileOf(s.id)}).entries)
          id: ProjectMedia(name: fileNameOf(path), embedFrom: path),
      },
    );
  }

  /// A name for Save As…: the project's, or the score's with .ccs.
  String get suggestedFileName {
    if (_path != null) return fileNameOf(_path!);
    final name = controller.source?.name ?? 'Untitled'.tr;
    return '${stemOf(name)}.${ProjectFile.extension}';
  }

  // MARK: Unsaved changes and autosave

  void _edited() {
    final dirty = !_isSample && controller.score != null && controller.editRevision.value != _savedRevision;
    if (dirty == _dirty) return;
    _dirty = dirty;
    notifyListeners();
  }

  void _markSaved(int revision) {
    _savedRevision = revision;
    _dirty = !_isSample && controller.editRevision.value != revision;
    notifyListeners();
  }

  Timer? _autosaveTimer;
  Duration? _autosaveInterval;

  /// Whether autosave waits ([holdAutosave]).
  bool _autosaveHeld = false;

  /// Holds autosave, or lets it go on: held while the project's Save? is asked, its Don't Save
  /// the project as last saved, and from its answer as the project goes (closed, the app quit),
  /// what was let go not saved on the way out. An autosave already under way finishes ([saved]).
  void holdAutosave(bool hold) {
    if (hold == _autosaveHeld || _disposed) return;
    _autosaveHeld = hold;
    _restartAutosave();
  }

  void _settingsChanged() {
    if (settings.autosave != _autosaveInterval) _restartAutosave();
  }

  void _restartAutosave() {
    _autosaveInterval = settings.autosave;
    _autosaveTimer?.cancel();
    _autosaveTimer = settings.autosave > Duration.zero && !_autosaveHeld ? Timer.periodic(settings.autosave, (_) => autosave()) : null;
  }

  /// Saves if the project has a file and unsaved changes. An untitled project is left alone:
  /// autosave never asks where to save.
  @visibleForTesting
  Future<void> autosave() => _oneAtATime(() async {
    // Asked after whatever ran before it: an open may have changed the answers.
    final path = _path;
    if (path == null || !_dirty || _isSample || _autosaveHeld) return;
    // Never over a change made elsewhere (that is asked first), nor a file still being written
    // (the next autosave tries again).
    final news = await _look();
    if (news == true) onChangedOnDisk?.call();
    if (news == null) return;
    // Nor made again where it went from (moved, renamed or deleted elsewhere: Save does). Off until
    // the change is reloaded or set aside, or the file is back: said, once each.
    final gone = !changedOnDisk && _known != null && await fileMarkOf(path, print: false) == null;
    if (changedOnDisk || gone) {
      final held = gone ? _gone : _seen?.print ?? _seen;
      if (news != true && held != _heldSaid && (onAutosaveHeld?.call(gone: gone) ?? false)) _heldSaid = held;
      return;
    }
    _heldSaid = null;
    if (_autosaveHeld) return; // asked about meanwhile
    try {
      await _save(null);
    } on ChangedOnDisk {
      // Put there as it was written: told; written back the same, the next autosave writes.
      if (await _look() == true) onChangedOnDisk?.call();
    } catch (e) {
      onAutosaveError?.call(e);
    }
  });

  // MARK: Housekeeping

  /// Where the open project's embedded recording is unpacked.
  Directory? _mediaDirectory;

  /// The recordings besides the focus's when the project's takes module is a newer build's,
  /// kept unread with it ([ProjectState.foreign]) and saved as they came, by take id.
  Map<String, String>? _unreadTakes;

  /// The stems' files when the project's stems module is a newer build's, as [_unreadTakes].
  Map<String, String>? _unreadStems;

  /// The recording the open project links to and couldn't find (one saved before recordings were
  /// always embedded): a save keeps the link while the project has no recording.
  MissingMedia? _missingMedia;


  var _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _watch.dispose();
    _autosaveTimer?.cancel();
    controller.editRevision.removeListener(_edited);
    settings.removeListener(_settingsChanged);
    ScratchSpace.release(_mediaDirectory);
    super.dispose();
  }
}
