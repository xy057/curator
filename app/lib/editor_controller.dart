import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show Color, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:score_engine/score_engine.dart';

import 'audio_track.dart';
import 'daw_link.dart';
import 'downloader.dart' show DownloadCancel;
import 'edit_history.dart';
import 'error_text.dart';
import 'extensions/bundled.dart';
import 'extensions/extension.dart';
import 'extensions/extension_form.dart';
import 'extensions/extension_files.dart';
import 'extensions/extension_sheet.dart';
import 'extensions/extension_reader.dart';
import 'file_names.dart';
import 'image_patch.dart';
import 'lanes_common.dart' show beatInLanes, snapInLanes;
import 'latest.dart';
import 'lilypond.dart' show LilyPond, LilySource;
import 'project_modules.dart';
import 'project_state.dart';
import 'score_replacement.dart';
import 'time_viewport.dart';
import 'l10n/l10n.dart';
import 'media_converter.dart';
import 'scratch_space.dart';

part 'editor/automation_editing.dart';
part 'editor/caption_look.dart';
part 'editor/commands.dart';
part 'editor/daw_editing.dart';
part 'editor/extension_editing.dart';
part 'editor/image_editing.dart';
part 'editor/lane_editing.dart';
part 'editor/playback.dart';
part 'editor/player_map_editing.dart';
part 'editor/spacer_editing.dart';
part 'editor/stem_editing.dart';
part 'editor/sync_editing.dart';
part 'editor/text_editing.dart';

enum BottomTab { instruments, audio, video }

/// Where a MIDI tempo map just read took its warps from ([EditorController.loadMidiTempo]):
/// the file it replaced, the anchors set by hand, or the score's repeats.
enum MidiWarpsFrom { file, anchors, score }

/// The warps a MIDI tempo map just read took: from where, how many, and the file it replaced
/// (with [MidiWarpsFrom.file]).
typedef MidiWarpsTaken = ({MidiWarpsFrom from, int count, String? file});

/// The open score and everything done to it: the engraving, the recording, the curation
/// (when each instrument is shown), the sync (where the score sits in the recording), names
/// and texts. Loading, saving state and Undo (one history for all of it) live here; the rest
/// is split by job:
///
///  * [playback]: the clock, play / pause / seek;
///  * [lanes]: editing in the Instruments tab (tools, the region selection, tidying);
///  * [anchors]: editing in the Audio tab (tapping, the anchor selection);
///  * [images]: images on the score (the Attach Image extension);
///  * [captions]: how the captions under the score look (what they say is an extension's);
///  * [spacers]: room for images (the Attach Image extension): spacer staves, blanks between beats;
///  * [commands]: what the Edit menu and the keys do in the tab showing.
///
/// All of them notify through this controller, so a widget listens to one thing.
class EditorController extends ChangeNotifier {
  EditorController({required TickerProvider vsync}) {
    playback = Playback._(this, vsync);
    playback.time.addListener(automation._followTime);
  }

  late final Playback playback;
  late final lanes = LaneEditing._(this);
  late final anchors = SyncEditing._(this);
  late final images = ImageEditing._(this);
  late final captions = CaptionLook._(this);
  late final spacers = SpacerEditing._(this);
  late final playerMap = PlayerMapEditing._(this);
  late final automation = AutomationEditing._(this);
  late final extensions = ExtensionEditing._(this);
  late final commands = EditCommands._(this);
  late final daw = DawEditing._(this);
  late final stems = StemEditing._(this);
  late final text = TextEditing._(this);

  /// What an extension keeps for every project (the app's settings hold it), by its id, and
  /// keeping it; null: nowhere to.
  Object? Function(String id)? extensionSettings;
  void Function(String id, Object? json)? saveExtensionSettings;

  /// Zoom and scroll shared by both tabs of the bottom panel.
  final viewport = TimeViewport();

  LoadedScore? _score;

  /// Counts the scores put in ([_install]) or closed: a replacement made for one isn't another's.
  int _opened = 0;

  /// The edits the controller keeps itself: names, texts, pairs of players and condensing, the
  /// instruments' order, fonts, engraving options, and the MIDI tempo map (with the anchors set
  /// by hand kept behind it, as its anchors). The rest of a project's edits live in their models
  /// (the curation, the sync, the images, the captions); [_editState] takes them from there, so
  /// this state's own copies of those are never read.
  EditState _doc = const EditState();
  CuratedScene? _scene;
  Curation? _curation;
  SyncMap? _sync;
  bool _loading = false;
  double _staffSpace = 9;

  LoadedScore? get score => _score;
  CuratedScene? get scene {
    _applyTimeline();
    return _scene;
  }

  /// The sync changed since the scene last followed it: an anchor dragged changes it at every
  /// move, and the scene follows once, when next asked (painting, once a frame).
  bool _timelineStale = false;

  void _applyTimeline() {
    if (!_timelineStale) return;
    _timelineStale = false;
    if (_sync == null) return;
    _scene?.setTimeline(timeline);
    _rowsScene?.setTimeline(timeline);
  }

  // MARK: The MIDI view of a score

  /// Whether the open score's notes can be shown in rows where it is engraved (the MIDI view of
  /// a score that is notation, [LoadedScore.rows]: the toolbar's switch, the View lane's MIDI
  /// View, a web page's): it has notes, and isn't a MIDI project's rows already.
  bool get hasMidiView => _score?.hasRows ?? false;

  /// Whether the toolbar is on MIDI View (its switch, View ▸ Show MIDI View): the preview shows
  /// the rows throughout, but for the View lane's views while the music plays
  /// ([AutomationEditing.playsViews]). Not the project's: the window's.
  bool get showsMidiView => _showsMidiView && hasMidiView;
  bool _showsMidiView = false;
  set showsMidiView(bool on) {
    if (on == _showsMidiView) return;
    _showsMidiView = on;
    if (_score == null) return; // nothing shows either way: the next score opened finds it set
    _followRows();
    automation._followTime();
    playback._markDirty();
    notifyListeners();
  }

  /// The score's notes in rows as the preview draws them, beside [scene]: null while nothing
  /// shows the MIDI view, and until they are laid out (the score shows in their place).
  CuratedScene? get rowsScene {
    _applyTimeline();
    return _rowsScene;
  }

  CuratedScene? _rowsScene;

  /// The score's notes in rows as they are now ([midiLook]), for a video or a page that shows
  /// them: the preview's when it has them, else laid out here and now. Null without
  /// [hasMidiView].
  LoadedScore? get rows {
    final score = _score;
    if (score == null || !score.hasRows) return null;
    if (_rowsScene case final scene? when _rowsShown == (score, _doc.midiLook)) return scene.score;
    return score.rows(_doc.midiLook);
  }

  /// The score and look the rows are being laid out for (or were), and those [_rowsScene] is of.
  (LoadedScore, MidiLook)? _rowsOf, _rowsShown;
  final _rowsTurns = Latest();

  /// Keeps [_rowsScene] the open score's while something shows the MIDI view (the toolbar's
  /// switch, a stretch of the View lane): laid out again, off this isolate, when the score is
  /// engraved again or its look changes, the rows before showing until then. Once laid out
  /// they are kept while they are this score's, so the switch back finds them.
  void _followRows() {
    final score = _score;
    if (score == null || !score.hasRows) return _dropRows();
    final now = (score, _doc.midiLook);
    if (_rowsOf == now) return;
    if (!_showsMidiView && !automation.views.stretches.any((s) => s.value.kind.showsRows)) return _dropRows();
    _rowsOf = now;
    final turn = _rowsTurns.start();
    unawaited(() async {
      try {
        final rows = await score.rowsApart(now.$2);
        if (!turn.isLatest || _disposed) return;
        _rowsScene?.dispose();
        _rowsScene = _makeScene(rows);
        _rowsShown = now;
        playback._markDirty();
        notifyListeners();
      } catch (_) {
        // Notes that can't be read are no rows: the score shows in their place.
      }
    }());
  }

  void _dropRows() {
    _rowsTurns.cancel();
    _rowsOf = _rowsShown = null;
    _rowsScene?.dispose();
    _rowsScene = null;
  }

  /// When each instrument is shown. Edited in the Instruments tab; read by the preview.
  Curation? get curation => _curation;

  /// How the score lines up with the recording. Edited in the Audio tab.
  SyncMap? get sync => _sync;

  /// The musical-time ↔ seconds mapping everything uses.
  ScoreTimeline get timeline => _performed.timeline;

  /// Where the beats fall in each bar (from the time signatures): the finer grid, its bars
  /// counted from the project's [firstBar].
  BeatGrid get beats {
    final grid = _score!.beats, first = _doc.firstBar ?? 1;
    if (!identical(_counted?.of, grid) || _counted!.grid.firstBar != first) _counted = (of: grid, grid: grid.countedFrom(first));
    return _counted!.grid;
  }

  ({BeatGrid of, BeatGrid grid})? _counted;

  String? get fileName => _source?.name;
  bool get isLoading => _loading;
  double get staffSpace => _staffSpace;

  /// The range of the score size (the staff space, in logical pixels).
  static const minStaffSpace = 3.0, maxStaffSpace = 10.0;

  BottomTab _tab = BottomTab.instruments;
  BottomTab get tab => _tab;
  set tab(BottomTab value) {
    _tab = value;
    if (value != BottomTab.audio) anchors.tapArmed = false;
    // The View lane is the Video tab's: a stretch selected there isn't once it's out of sight
    // (Delete and ←/→ would act on it before the tab's own).
    if (value != BottomTab.video) automation._clearSelection();
    notifyListeners();
  }

  /// For the parts ([Playback], [LaneEditing], [SyncEditing], [ImageEditing], [CaptionLook]), which can't
  /// call the protected [notifyListeners] themselves.
  void _changed() => notifyListeners();

  // MARK: Loading

  /// The score file as opened, byte for byte: projects keep it so the source is never lost.
  ({String name, Uint8List bytes})? get source => _source;
  ({String name, Uint8List bytes})? _source;

  /// Opens (imports) a score file: MusicXML, or compressed .mxl. If it can't be read, what
  /// was open stays open.
  Future<void> openFile(String path) async {
    // Refused before it is read: a file of gigabytes that isn't a score would be held whole.
    if (await File(path).length() > ScoreFile.maxBytes) {
      throw const FormatException('That score is too big. Use one under 256 MB.');
    }
    await openMusicXml(fileNameOf(path), await File(path).readAsBytes());
  }

  /// Opens (imports) a MusicXML score's [bytes] (or compressed .mxl's) named [name]: as
  /// [openFile], from no file (File ▸ New Project's blank score).
  Future<void> openMusicXml(String name, Uint8List bytes) async {
    var edits = await _newProjectEdits();
    LoadedScore score;
    try {
      score = await _engrave(ScoreFile.decodeMusicXML(bytes), _requestFor(edits), measure: autoCurateImported);
    } on FormatException {
      if (edits.fonts == ScoreFonts.standard) rethrow;
      edits = edits.copyWith(fonts: ScoreFonts.standard); // a default font that can't be read: the standard ones
      score = await _engrave(ScoreFile.decodeMusicXML(bytes), _requestFor(edits), measure: autoCurateImported);
    }
    await _install(name, bytes, score, ProjectState(edits: edits));
  }

  /// Opens (imports) a PDF score: [bytes], open as [pages], read as [layout] (the PDF import's
  /// work). Its staves are drawn cropped from its pages. The pages are the controller's once it
  /// opens; where it fails they are still the caller's (the import is open on them, to try
  /// again), as [prepareReplacementWith]'s are.
  Future<void> openPdf(String name, Uint8List bytes, PdfPages pages, PdfScoreLayout layout) async {
    var edits = await _newProjectEdits();
    Future<LoadedScore> engrave() =>
        _engrave('', _requestFor(edits), pdf: PdfScoreArt(layout, PdfPagesSource(pages)), measure: autoCurateImported && autoCuratePdf);
    LoadedScore score;
    try {
      score = await engrave();
    } on FormatException {
      // A default font that can't be read: the standard ones, as a score's (the import's work
      // isn't lost to a setting).
      if (edits.fonts == ScoreFonts.standard) rethrow;
      edits = edits.copyWith(fonts: ScoreFonts.standard);
      score = await engrave();
    }
    await _install(name, bytes, score, ProjectState(edits: edits, pdf: layout), pages: pages);
  }

  /// Opens (imports) a LilyPond score: its main file, [bytes] named [name], with the files it
  /// includes and LilyPond's engraving of it ([lilypond]), which is what shows.
  Future<void> openLilyPond(String name, Uint8List bytes, LilyPondProject lilypond) async {
    final edits = await _newProjectEdits();
    final (:score, :cache) = await _readLilyPond(lilypond);
    final loaded = await _engrave('', _requestFor(edits), lilypond: score, measure: autoCurateImported);
    await _install(name, bytes, loaded, ProjectState(edits: edits, lilypond: lilypond.withCache(cache)));
  }

  /// Opens (imports) a MIDI file: [bytes], named [name]. Its notes are drawn in rows (the MIDI
  /// view), each in its instrument's colour, and it plays by its own tempo map.
  Future<void> openMidi(String name, Uint8List bytes) async {
    final (:score, :tempo) = await _startLoading(() => _readMidi(name, bytes, tempo: true));
    final edits = (await _newProjectEdits()).copyWith(colorNames: true, midi: tempo);
    final loaded = await _engrave('', _requestFor(edits, rows: true), midi: score, measure: autoCurateImported);
    await _install(name, bytes, loaded, ProjectState(edits: edits, kind: ProjectKind.midi));
  }

  /// The MIDI file [bytes] read as a score, and with [tempo] its tempo map, on another isolate
  /// (a closure of its own, so it takes nothing else along).
  static Future<({MidiScore score, MidiTempoMap? tempo})> _readMidi(String name, Uint8List bytes, {bool tempo = false}) => Isolate.run(
      () => (score: MidiScore.read(bytes, title: stemOf(name)), tempo: tempo ? MidiTempoMap.read(bytes, name: name) : null));

  /// Whether the open project is a MIDI file's ([openMidi], [ProjectKind.midi]): drawn as rows
  /// of its notes, with nothing engraved to set or edit.
  bool get isMidi => _score != null && _kind == ProjectKind.midi;

  /// How a MIDI project's rows are drawn (the MIDI menu's), and a score's in its MIDI view.
  MidiLook get midiLook => _doc.midiLook;

  /// Draws a MIDI project's rows, or a score's in its MIDI view, as [look] says: one Undo step.
  /// The future completes when a MIDI project's are laid out again (a score's follow,
  /// [_followRows]: its engraving is as it was).
  Future<void> setMidiLook(MidiLook look) async {
    if (!(isMidi || hasMidiView) || look == _doc.midiLook) return;
    _doc = _doc.copyWith(midiLook: look);
    final engraved = isMidi ? _reengrave() : null;
    _edited(); // one Undo step, right away
    await engraved;
  }

  /// Whether a MIDI project plays by its file's own tempo map, as it came: what
  /// [useFileTempo] puts back.
  bool get followsFileTempo {
    // Asked at every change (the menus'): compared once for each tempo map followed.
    final followed = _doc.midi, file = _fileTempo;
    if (!identical(followed, _followedTempo.$1) || !identical(file, _followedTempo.$2)) {
      _followedTempo = (followed, file, followed != null && followed == file);
    }
    return _followedTempo.$3;
  }

  (MidiTempoMap?, MidiTempoMap?, bool) _followedTempo = (null, null, false);

  /// The open MIDI project's file's tempo map; null for any other project, or when the file's
  /// can't be read.
  MidiTempoMap? get _fileTempo {
    final source = _source;
    if (!isMidi || source == null) return null;
    if (identical(_fileTempoOf, source.bytes)) return _fileTempoRead;
    _fileTempoOf = source.bytes;
    try {
      return _fileTempoRead = MidiTempoMap.read(source.bytes, name: source.name);
    } on FormatException {
      return _fileTempoRead = null;
    }
  }

  Uint8List? _fileTempoOf;
  MidiTempoMap? _fileTempoRead;

  /// Plays a MIDI project by its file's own tempo map again (MIDI ▸ Use the File’s Tempo), in
  /// place of whatever the sync is: one Undo step. False, changing nothing, when it does already.
  bool useFileTempo() {
    final tempo = _fileTempo;
    if (tempo == null || followsFileTempo) return false;
    useMidiTempo(tempo);
    return true;
  }

  /// [lilypond]'s engraving read as a score ([LilyPondScore.read] or restored from its binary
  /// cache), on another isolate. Loading from here, [_engrave] next.
  Future<({LilyPondScore score, Uint8List cache})> _readLilyPond(LilyPondProject lilypond) {
    final (svg, data, cache) = (lilypond.svg, lilypond.data, lilypond.cache);
    return _startLoading(() => LilyPond.readAndCache(svg, data, cache: cache));
  }

  /// Loading from here: [read] runs with the window saying it reads; if it fails, loading ends
  /// ([failed] first). Loading goes on to engrave ([_engrave]).
  Future<T> _startLoading<T>(Future<T> Function() read, {VoidCallback? failed}) async {
    _loading = true;
    _loadStage.value = LoadStage.reading;
    notifyListeners();
    try {
      return await read();
    } on Object {
      failed?.call();
      _endLoading();
      rethrow;
    }
  }

  void _endLoading() {
    _loading = false;
    if (!_disposed) {
      _loadStage.value = null;
      notifyListeners();
    }
  }

  /// Whether the open project is a LilyPond score's ([openLilyPond], [ProjectKind.lilypond]):
  /// drawn as LilyPond engraved it, its source edited in the LilyPond editor.
  bool get isLilyPond => _score != null && _kind == ProjectKind.lilypond;

  /// The open LilyPond score's files and engraving; null for any other.
  LilyPondProject? get lilypond => _lilypond;
  LilyPondProject? _lilypond;

  /// LilyPond's engravings of the open score made since it opened (or was replaced), by the text
  /// font chosen for it: the one shown ([_lilypond]), and those a text font's Undo or Redo goes
  /// back to.
  final _lilyPondEngravings = <String, ({LilyPondProject project, LilyPondScore score})>{};
  DownloadCancel? _lilyPondCancel;

  /// LilyPond's engraving of the open score with its text in [fonts]' text font (one not
  /// installed here, Academico: [LilyPond.textFontFor]): one made already, else LilyPond
  /// engraves it now (selectively for the kept movement, cancelling any prior in-flight run).
  /// Throws what LilyPond found wrong (a [FormatException]), or a [StateError] without LilyPond.
  Future<({LilyPondProject project, LilyPondScore score})> _lilyPondIn(ScoreFonts fonts) async {
    if (_lilyPondEngravings[fonts.text] case final made?) return made;
    final lilypond = _lilypond!, source = _source!;
    final text = LilySource.of(fileName ?? source.name, utf8.decode(source.bytes, allowMalformed: true), lilypond); // as Edit… has it
    final picked = LilyPondBook.pickedIn(lilypond.data);
    final top = LilyPondBook.layoutPositionIn(lilypond.data);
    _lilyPondCancel?.cancel();
    final cancel = _lilyPondCancel = DownloadCancel();
    final fontName = await LilyPond.textFontFor(fonts.text);
    var run = await LilyPond.engrave(text, textFont: fontName, onlyScore: top, pickedIndex: picked, cancel: cancel);
    if (!run.engraved && !cancel.cancelled) {
      run = await LilyPond.engrave(text, textFont: fontName, cancel: cancel);
    }
    if (_lilyPondCancel == cancel) _lilyPondCancel = null;
    if (!run.engraved) {
      final error = run.problems.where((p) => p.error).firstOrNull;
      throw FormatException(error?.message ?? 'Nothing to engrave.');
    }
    final kept = run.keep(text, score: picked); // the same of a file's several
    final (:score, :cache) = await LilyPond.readAndCache(kept.svg, kept.data);
    final made = (project: kept.withCache(cache), score: score);
    if (identical(_source, source)) _lilyPondEngravings[fonts.text] = made; // else another score opened meanwhile
    return made;
  }

  /// Whether [partId] is a PDF score's blank lane ([PdfInstrument.blank]): no staff of the PDF
  /// is its, auto-curation leaves it be.
  bool isBlankLane(String partId) => _score?.isBlankPart(partId) ?? false;

  /// The PDF the open score is drawn from, read by PDFium; null for an engraved score.
  PdfPages? get pdfPages => _pdfPages;
  PdfPages? _pdfPages;

  /// Whether the open project is a PDF's ([openPdf], [ProjectKind.pdf]): no notes, nothing
  /// engraved; no Find Phrase, and no auto-curation unless [autoCuratePdf].
  bool get isPdf => _score != null && _kind == ProjectKind.pdf;

  /// Whether the score has notes to read (Find Phrase, Align, the player map's pulses): any but
  /// a PDF's ([LoadedScore.hasNotes]).
  bool get hasNotes => !isPdf;
  ProjectKind _kind = ProjectKind.score;

  /// Whether the open project's lanes can be auto-curated: a score's, or a PDF's while
  /// [autoCuratePdf] is on.
  bool get canAutoCurate => !isPdf || autoCuratePdf;

  /// The fonts a newly imported score starts with (Save as default), by name.
  ({String music, String text, bool embed}) newProjectFonts =
      (music: MusicFont.bravura.name, text: TextFonts.academico, embed: true);

  /// [newProjectFonts] as found here: a music font not installed is kept by name, Bravura
  /// standing in (as for a project naming one); a text font not installed is Academico.
  Future<({ScoreFonts fonts, bool embed})> defaultFonts() async {
    final wanted = newProjectFonts;
    final music = await findInstalledMusicFont(wanted.music) ?? MusicFont.missing(wanted.music);
    final text = wanted.text == TextFonts.academico || await TextFonts.faces(wanted.text) != null ? wanted.text : TextFonts.academico;
    return (fonts: ScoreFonts(music: music, text: text), embed: wanted.embed);
  }

  Future<EditState> _newProjectEdits() async {
    final (:fonts, :embed) = await defaultFonts();
    return EditState(fonts: fonts, embedFont: embed && !fonts.music.isMissing); // a missing one can't be
  }

  /// The music font installed here as [name]; null when there is none, or it can't be read
  /// (Bravura stands in, as for one not installed).
  Future<MusicFont?> findInstalledMusicFont(String name) async {
    try {
      return await MusicFont.findInstalled(name);
    } on Exception {
      return null;
    }
  }

  /// Opens a saved project: the source score with its edits, then the recording at
  /// [mediaPath] (if any).
  ///
  /// Either the project opens or nothing changes: the score is engraved before anything is
  /// replaced. A recording that can't be loaded doesn't stop it; the reason is returned.
  /// [installing]: called once it is engraved, before anything is replaced (what it throws stops
  /// it, nothing replaced); [installed]: once the score is in place, before its recordings load.
  /// [again]: the same project read again from its file ([_install]'s).
  Future<String?> openProject({
    required String name,
    required Uint8List scoreBytes,
    required ProjectState state,
    String? mediaPath,
    Map<String, String> takePaths = const {},
    Map<String, String> stemPaths = const {},
    VoidCallback? installing,
    VoidCallback? installed,
    bool again = false,
  }) async {
    // Each extension checks what it saved: one that can't read its data stops the project here.
    state = checkedExtensionData(state);
    var edits = state.edits;
    // A font the project only names is looked for here; not found, Bravura stands in.
    if (edits.fonts.music.isMissing) {
      if (await findInstalledMusicFont(edits.fonts.music.name) case final found?) {
        edits = edits.copyWith(fonts: edits.fonts.copyWith(music: found));
        state = state.copyWith(edits: edits);
      }
    }
    final PdfPages? pages;
    final LoadedScore score;
    var resolvedState = state;
    if (state.pdf case final layout?) {
      pages = await PdfPages.open(scoreBytes);
      try {
        score = await _engrave('', _requestFor(edits), pdf: PdfScoreArt(layout, PdfPagesSource(pages)));
      } on Object {
        pages.close();
        rethrow;
      }
    } else if (state.lilypond case final lilypond?) {
      pages = null;
      final (score: lpScore, :cache) = await _readLilyPond(lilypond);
      resolvedState = state.copyWith(lilypond: () => lilypond.withCache(cache));
      score = await _engrave('', _requestFor(edits), lilypond: lpScore);
    } else if (state.kind == ProjectKind.midi) {
      pages = null;
      score = await _engrave('', _requestFor(edits, rows: true), midi: (await _startLoading(() => _readMidi(name, scoreBytes))).score);
    } else {
      pages = null;
      score = await _engrave(ScoreFile.decodeMusicXML(scoreBytes), _requestFor(edits));
    }
    final arts = await ImageEditing._decodeAll(state.images);
    try {
      installing?.call();
    } catch (_) {
      score.pdf?.dispose();
      if (pages != _pdfPages) pages?.close();
      arts.values.forEach(ImageEditing._dispose);
      rethrow;
    }
    // Loading from the moment the score shows until its recordings are read.
    _loadingAudio = mediaPath != null || takePaths.isNotEmpty;
    try {
      await _install(name, scoreBytes, score, resolvedState, arts: arts, pages: pages, again: again);
      installed?.call();
      stems._opened(stemPaths);
      if (_disposed) return null; // nothing to play it in: the window closed
      return await _loadTakes(mediaPath, takePaths);
    } finally {
      _loadingAudio = false;
      _tab = BottomTab.instruments;
      if (!_disposed) notifyListeners();
    }
  }

  /// Project Info ▸ Score ▸ Replace… with a score file: [prepareReplacementWith] for the file at
  /// [path], refused before it is read when it is too big (as [openFile]).
  Future<ScoreReplacement> prepareReplacement(String path) async {
    if (await File(path).length() > ScoreFile.maxBytes) {
      throw const FormatException('That score is too big. Use one under 256 MB.');
    }
    return prepareReplacementWith(fileNameOf(path), await File(path).readAsBytes());
  }

  /// Engraves a score's [bytes] (the score editor's, a file's), named [name], with this
  /// project's edits carried over to it ([ScoreSwap]), and says what differs; or, with [pdf],
  /// [bytes] as a PDF read as that layout: [pages], another PDF set out in its import (Replace…),
  /// else the open one (its import edited again); or, with [lilypond], [bytes] as a LilyPond
  /// score's main file, as LilyPond engraved it. Nothing changes until [replaceScore]; a
  /// replacement not used is let go by [discardReplacement]. [pages] stay the caller's if this
  /// fails.
  Future<ScoreReplacement> prepareReplacementWith(String name, Uint8List bytes,
      {PdfScoreLayout? pdf, PdfPages? pages, LilyPondProject? lilypond, bool midi = false, Map<int, int>? barMap}) async {
    final before = _score!, opened = _opened;
    final source = pdf == null ? null : pages ?? _pdfPages!;
    final art = pdf == null ? null : PdfScoreArt(pdf, PdfPagesSource(source!));
    // Read once for what it holds (its texts as written: the edits are carried by them), and
    // once more as engraved.
    // (On another isolate: a large score takes a while.)
    final (:xml, :metadata, :texts, :drawn, :drawnCache, :rows) = await _startLoading(
        () => _readApart(pdf, bytes, lilypond == null ? null : (lilypond.svg, lilypond.data, lilypond.cache), midi ? name : null),
        failed: () => art?.dispose());
    final swap = ScoreSwap(before: before.metadata, after: metadata, textsBefore: before.texts, textsAfter: texts, barMap: barMap);
    final LoadedScore score;
    try {
      score = await _engrave(
          xml, _requestFor(_editState.copyWith(textEdits: swap.textEdits(_doc.textEdits), pairs: swap.pairs(_doc.pairs)), rows: midi),
          pdf: art,
          lilypond: drawn,
          midi: rows);
    } on Object {
      art?.dispose();
      rethrow;
    }
    // Edits made as it was engraved are carried (read here, with the revision they make: an edit
    // engraved anew, [_install] engraves the replacement as they are).
    if (_opened != opened) {
      art?.dispose();
      throw StateError('Another score was opened meanwhile.');
    }
    final replacing = _score!, revision = editRevision.value;
    final state = projectState.copyWith(
        pdf: () => pdf,
        lilypond: () => lilypond?.withCache(drawnCache),
        kind: pdf != null
            ? ProjectKind.pdf
            : lilypond != null
                ? ProjectKind.lilypond
                : midi
                    ? ProjectKind.midi
                    : ProjectKind.score);
    final measures = (before: before.timeline.measureStarts, after: score.timeline.measureStarts);
    // A PDF's import edited (the same pages, Edit…): what is placed goes by where it is printed,
    // not by bar and quarters, so a barline added, taken away or moved, or a time signature
    // changed, leaves each anchor, region and extension's mark where it was on the page.
    final printed = pdf != null && pages == null ? projectState.pdf : null;
    double? at(double q) => printed != null ? pdf!.quarterLike(printed, q) : ScoreSwap.quarterAt(q, measures.before, measures.after, barMap: barMap);
    final (state: placed, lost: gone) =
        swap.carry(state,
            condensable: condensable,
            measuresBefore: measures.before,
            measuresAfter: measures.after,
            place: at,
            curate: pdf == null || autoCuratePdf);
    // What the extensions keep goes with it: each moves its own (`project.replaced`).
    final (state: carried, lost: lostByExtensions) = carriedExtensionData(placed, at, end: measures.after.last);
    final Lost lost = (regions: gone.regions, anchors: gone.anchors, warps: gone.warps, extensions: lostByExtensions);
    return ScoreReplacement(
      name: name,
      bytes: bytes,
      score: score,
      state: carried,
      differences: swap.differences(
          measuresBefore: measures.before, measuresAfter: measures.after, edits: _doc.textEdits, lost: lost, firstBar: _doc.firstBar ?? 1),
      replacing: replacing,
      opened: opened,
      revision: revision,
      pages: source,
    );
  }

  /// A replacement score read on another isolate (a closure of its own, so it takes nothing
  /// else along): the score LilyPond drew ([lilypond]: its SVG and data) as [LilyPondScore], or
  /// [pdf]'s score, or [bytes] as a MIDI file named [midi] ([MidiScore]), or [bytes]'.
  static Future<({String xml, ScoreMetadata metadata, List<ScoreText> texts, LilyPondScore? drawn, Uint8List? drawnCache, MidiScore? rows})>
      _readApart(PdfScoreLayout? pdf, Uint8List bytes, (String, String, Uint8List?)? lilypond, String? midi) => Isolate.run(() {
        final restored = lilypond == null ? null : LilyPondScore.fromBytes(lilypond.$3);
        final drawn = lilypond == null ? null : (restored ?? LilyPondScore.read(lilypond.$1, lilypond.$2));
        final drawnCache = drawn == null ? null : (restored != null ? lilypond!.$3 : drawn.toBytes());
        final rows = midi == null ? null : MidiScore.read(bytes, title: stemOf(midi));
        final xml = drawn?.musicXML ?? pdf?.musicXML() ?? rows?.musicXML ?? ScoreFile.decodeMusicXML(bytes), doc = ScoreMetadata.parse(xml);
        final metadata = ScoreMetadata.fromDocument(doc);
        return (
          xml: xml,
          metadata: metadata,
          texts: PreparedScore.prepare(doc, const {}, metadata: metadata).texts,
          drawn: drawn,
          drawnCache: drawnCache,
          rows: rows,
        );
      });

  /// Puts [replacement] in place of the score, keeping the recording; Undo starts again from
  /// here. True once it is in; false if [gone] says it was let go meanwhile (an editor's work
  /// Discarded on quitting: asked last, nothing waited for after it), or the score was closed
  /// (its tab with it). Another score opened since it was made, or this one engraved again for an
  /// edit (Undo too), throws, as making it does ([prepareReplacementWith]): what is in it would
  /// undo what was done meanwhile ([_stillFor]).
  Future<bool> replaceScore(ScoreReplacement replacement, {Future<bool> Function()? gone}) async {
    bool current() => _stillFor(replacement.replacing, replacement.opened, replacement.revision);
    final arts = current() ? await ImageEditing._decodeAll(replacement.state.images) : null;
    final letGo = await gone?.call() ?? false;
    if (letGo || arts == null || !current()) {
      discardReplacement(replacement);
      arts?.values.forEach(ImageEditing._dispose);
      if (letGo || _score == null) return false;
      throw StateError('Another score was opened meanwhile.');
    }
    // A PDF read again is the same PDF: its pages stay open. Another PDF's take their place.
    await _install(replacement.name, replacement.bytes, replacement.score, replacement.state,
        arts: arts, keepRecording: true, pages: replacement.pages, again: true);
    _edited(); // unsaved
    return true;
  }

  /// Whether a replacement made for [score] (the [opened]th score put in, the project's edits at
  /// [revision]) can still go in: that score open, nothing edited since (engraved again, the
  /// app's defaults changed: [_install] engraves it anew as they are now), or only what engraves
  /// nothing (an edit engraved anew, done or under way, would be undone: no). Under way is asked
  /// as such: a drawn score's request never holds its text edits or pairs.
  bool _stillFor(LoadedScore score, int opened, int revision) =>
      _opened == opened && (editRevision.value == revision || identical(_score, score) && !_reengraving);

  /// Lets go of a [replacement] not put in place (declined, or another score opened): its PDF's
  /// drawing, and its pages unless they are the open score's.
  void discardReplacement(ScoreReplacement replacement) {
    replacement.score.pdf?.dispose();
    if (replacement.pages != _pdfPages) replacement.pages?.close();
  }

  /// [edits] as they are kept for [score], what of them it hasn't got left out: as a project
  /// opens, and as a module is put in place ([applyModule]).
  static EditState _fitted(EditState edits, LoadedScore score) => edits.copyWith(
        partNames: Map.unmodifiable(edits.partNames),
        textEdits: Map.unmodifiable(edits.textEdits),
        pairs: List.unmodifiable({for (final p in edits.pairs) ?score.condensing.pair(p.first, p.second)}),
        partOrder: _orderedPartIds(score, edits.partOrder, edits.spacers),
        sections: Map.unmodifiable(edits.sections),
        spacing: Map.unmodifiable(edits.spacing),
        split: Set.unmodifiable({
          for (final id in edits.split)
            if ((score.metadata.parts.where((p) => p.id == id).firstOrNull?.staffNumbers.length ?? 0) > 1) id,
        }),
        gaps: Spacers.fitted(edits.gaps, score.timeline.measureStarts),
      );

  /// Engraves a score (the slow part, and the one that can fail) without touching what is open.
  /// [measure]: what each bar plays worked out too ([LoadedScore.salience]), for a new score's
  /// auto-curation.
  Future<LoadedScore> _engrave(String musicXML, EngraveRequest request,
      {PdfScoreArt? pdf, LilyPondScore? lilypond, MidiScore? midi, bool measure = false}) async {
    _loading = true;
    notifyListeners();
    try {
      return await LoadedScore.engrave(musicXML, request, pdf: pdf, lilypond: lilypond, midi: midi, measure: measure, onStage: (s) {
        if (!_disposed) _loadStage.value = s;
      });
    } finally {
      _endLoading();
    }
  }

  /// How far opening (or replacing) a score has got, while [isLoading]; null before it is read.
  ValueListenable<LoadStage?> get loadStage => _loadStage;
  final _loadStage = ValueNotifier<LoadStage?>(null);

  /// Replaces what is open with [score] and the edits and view in [state], all at once
  /// (the recording too, unless [keepRecording]). Nothing in here fails, so a project is
  /// never left half open.
  /// [again]: the same project, read again from its file ([openProject]'s) or its score replaced:
  /// what the Script panel holds unapplied stays, to take it in ([TextEditing.unapplied]).
  Future<void> _install(String name, Uint8List bytes, LoadedScore score, ProjectState state,
      {Map<String, PatchArt> arts = const {}, bool keepRecording = false, PdfPages? pages, bool again = false}) async {
    if (_disposed) {
      // The window closed while engraving.
      score.pdf?.dispose();
      if (pages != _pdfPages) pages?.close();
      return arts.values.forEach(ImageEditing._dispose);
    }
    playback.pause();
    final tab = _tab;
    if (!keepRecording) {
      await audio.unload();
      stems._reset(); // the recordings' stems go with them
    }
    final art = _score?.pdf;
    _closeDocument();
    if (!again) text.unapplied.value = null;
    if (art != score.pdf) art?.dispose();
    if (_pdfPages != pages) _pdfPages?.close();
    _pdfPages = pages;
    if (keepRecording) _tab = tab;
    final edits = state.edits, view = state.view;
    _foreign = state.foreign;
    _text = state.text;
    lanes._script = state.script;
    extensions._load(state);
    _score = score;
    _opened++;
    _kind = state.kind;
    _lilypond = state.lilypond;
    _lilyPondEngravings.clear();
    // Engraved in the project's text font.
    if ((state.lilypond, score.lilypond) case (final project?, final engraved?)) {
      _lilyPondEngravings[state.edits.fonts.text] = (project: project, score: engraved);
    }
    _source = (name: name, bytes: bytes);
    _staffSpace = (view.staffSpace ?? _staffSpace).clamp(minStaffSpace, maxStaffSpace);
    _doc = _fitted(edits, score);
    // The pairs that can condense follow the score and the pairs just taken on.
    _doc = _doc.copyWith(condensed: Set.unmodifiable({for (final g in condensable) if (edits.condensed.contains(g.id)) g.id}));
    if (_doc.fonts.music case final music when music.isAdded && !_addedFonts.contains(music)) _addedFonts = [..._addedFonts, music];
    images._load(state.images, arts);
    _sync = SyncMap(measureStarts: score.timeline.measureStarts, defaultTempo: score.metadata.tempo ?? 100, beats: score.beats)
      ..load(_doc.midi?.anchors(start: edits.leadIn, totalQuarters: score.timeline.measureStarts.last) ?? edits.anchors,
          leadIn: edits.leadIn)
      ..addListener(_syncChanged);
    // A spacer keeps its lane while it isn't engraved (Attach Image off).
    final parts = [for (final p in score.metadata.parts) p.id, for (final s in edits.spacers) s.id];
    final throughout = [Region(0, score.timeline.measureStarts.last)];
    _curation = Curation({...parts})
      ..load(
          edits.lanes ??
              (!canAutoCurate
                  ? {for (final id in parts) id: const <Region>[]} // a PDF's, drawn by hand
                  : autoCurateImported
                      ? {
                          ...Curation.autoCuratedLanes(parts, score.metadata.activeMeasures, score.timeline.measureStarts),
                          // A blank lane plays nothing, and is there to be shown.
                          for (final id in parts) if (score.isBlankPart(id)) id: throughout,
                        }
                      : {for (final id in parts) id: throughout}),
          transition: edits.transition ?? defaultTransition);
    _joinLanes();
    _curation!.setSplit(_splitCounts);
    _scene = _makeScene(score);
    _followRows();
    // A new score's lanes fit the video's frame (before anyone listens: it's no edit).
    if (edits.lanes == null && autoCurateImported && canAutoCurate) {
      _curation!.setLanes(lanes._curated([for (final p in laneParts) if (!isBlankLane(p.id)) p.id])!);
    }
    _curation!.addListener(_curationEdited);
    // Last: working out their style can notify at once, and listeners must find all of it open.
    captions._load(edits.captionFont);
    // Saved before each project kept its own: one it uses that the app had on stays on.
    _doc = _doc.copyWith(extensions: Map.unmodifiable({
      ..._doc.extensions,
      for (final e in Extensions.of(this))
        if (!extensionChosen(e.id) && (legacyExtensions[e.id] ?? false) && e.isUsedBy(this)) e.id: true,
    }));
    _applyExtensions();
    // Engraved with what it held: again where opening changed that (a switch it had on in the
    // app's old settings came on, with its spacers; spacers fitted to the score's bars).
    if (_wanted != score.request) unawaited(_reengrave());
    _history.clear();
    _committed = _editState; // a fresh document: nothing to undo
    anchors._restoreView(view);
    playback._seekHere(view.time ?? 0);
    automation._followTime(); // (this project's views, where the playhead was before too)
    viewport.requestFit();
    notifyListeners();
  }

  /// Closes the score (File ▸ Close): stops playback, lets go of the recording and every
  /// edit, and leaves nothing open.
  Future<void> close() async {
    playback.pause();
    await audio.unload();
    stems._reset();
    _closeDocument();
    text.unapplied.value = null;
    playback.time.value = 0;
    notifyListeners();
  }

  /// Lets go of the score and everything edited in it.
  void _closeDocument() {
    _engravings.cancel(); // an edit still engraving is for this document: drop it
    _reengraving = false;
    engravingFailure.value = null;
    _history.clear();
    _committed = null;
    _text = null;
    _gestures = 0;
    _gesturesOver();
    _syncedTake = null;
    _performance = null;
    _takeSelected = null;
    anchors._reset();
    lanes._reset();
    images._reset();
    captions._reset();
    extensions._reset();
    automation._clearSelection(); // (an index: another project's stretch by the same number)
    _scene?.dispose();
    _scene = null;
    _dropRows();
    _curation?.removeListener(_curationEdited);
    _curation?.dispose();
    _curation = null;
    _sync?.removeListener(_syncChanged);
    _sync?.dispose();
    _sync = null;
    _score = null;
    _opened++;
    _kind = ProjectKind.score;
    _lilyPondCancel?.cancel();
    _lilyPondCancel = null;
    _lilypond = null;
    _lilyPondEngravings.clear();
    _source = null;
    _doc = const EditState();
    _previewSections = null;
    _tab = BottomTab.instruments;
  }

  /// Whether a newly imported score's lanes are auto-curated; else each is whole (every staff
  /// shown throughout).
  bool autoCurateImported = true;

  /// Whether a PDF's project is auto-curated too (Settings ▸ General): off, its lanes are
  /// only drawn by hand, empty to begin with. Changed, Auto-curate comes or goes at once.
  bool get autoCuratePdf => _autoCuratePdf;
  bool _autoCuratePdf = false;
  set autoCuratePdf(bool value) {
    if (value == _autoCuratePdf) return;
    _autoCuratePdf = value;
    if (isPdf) notifyListeners();
  }

  /// How far ⌥←/→ move the playhead, seconds (Settings ▸ General ▸ Fine seek).
  double fineSeek = 0.1;

  /// How far ←/→ nudge the selected anchors, seconds (Settings ▸ General ▸ Anchor nudge).
  double anchorNudge = 0.01;

  /// The staff transition a newly imported score starts with (the one saved by Project
  /// Settings ▸ Display ▸ Save as default).
  double defaultTransition = 0.3;

  /// How closely the scroll follows the notes in a project that hasn't set its own (the one
  /// saved by Save as default).
  double get defaultScrollFollow => _defaultScrollFollow;
  double _defaultScrollFollow = 0.4;
  set defaultScrollFollow(double value) {
    if (value == _defaultScrollFollow) return;
    _defaultScrollFollow = value;
    if (_doc.scrollFollow == null) _scrollChanged();
  }

  /// How closely the scroll follows the notes, 0–1 (Project Settings ▸ Display; see
  /// [ScrollMap.follow]).
  double get scrollFollow => _doc.scrollFollow ?? _defaultScrollFollow;

  /// Sets [scrollFollow]: an Undo step (one for a whole drag, inside [beginEdit] / [endEdit]).
  void setScrollFollow(double value) {
    if (value == _doc.scrollFollow) return;
    _showEdit(_doc.copyWith(scrollFollow: value));
  }

  /// How the score moves in a project that hasn't set its own (the one saved by Project
  /// Settings ▸ Animation ▸ Save as default).
  ScoreMotion get defaultMotion => _defaultMotion;
  ScoreMotion _defaultMotion = ScoreMotion.standard;
  set defaultMotion(ScoreMotion value) {
    if (value == _defaultMotion) return;
    _defaultMotion = value;
    if (_doc.motion == null) _scrollChanged();
  }

  /// How the score moves (Project Settings ▸ Animation; see [CuratedScene.motion]).
  ScoreMotion get motion => _doc.motion ?? _defaultMotion;

  /// Sets [motion]: an Undo step.
  void setMotion(ScoreMotion value) {
    if (value == _doc.motion) return;
    _showEdit(_doc.copyWith(motion: value));
  }

  /// How the score's texts look in a project that hasn't set its own (the one saved by Project
  /// Settings ▸ Typography ▸ Save as default). Not an edit: changing it redraws, and re-engraves
  /// when an engraved text's look changes.
  ScoreTypography get defaultTypography => _defaultTypography;
  ScoreTypography _defaultTypography = ScoreTypography.standard;
  set defaultTypography(ScoreTypography value) {
    if (value == _defaultTypography) return;
    final engraved = _wanted;
    _defaultTypography = value;
    if (_doc.typography != null) return;
    if (_score != null && _wanted != engraved) unawaited(_reengrave());
    _scrollChanged();
  }

  /// How the score's texts look (Project Settings ▸ Typography): its own, else the app's.
  ScoreTypography get typography => _doc.typography ?? _defaultTypography;

  /// Sets [typography]: an Undo step. A drawn text's look only redraws; an engraved one's
  /// engraves again, and the future completes when it is engraved.
  Future<void> setTypography(ScoreTypography value) async {
    if (_score == null || value == _doc.typography) return;
    final before = _wanted;
    _doc = _doc.copyWith(typography: value);
    final engraved = _wanted != before ? _reengrave() : null;
    _showSettings();
    _edited();
    await engraved;
  }

  void _scrollChanged() {
    _showSettings();
    playback._markDirty(); // only the score shows it: nothing to rebuild
    notifyListeners();
  }

  CuratedScene _makeScene(LoadedScore score) {
    final scene = CuratedScene(score, style: RenderStyle(staffSpace: _staffSpace))
      ..settings = sceneSettings
      ..holdBarRow = _gestures > 0 || _staffSpaceChanged;
    if (_sync != null) scene.setTimeline(timeline);
    return scene;
  }

  /// What the scene shows besides the score, the time, the curation and the sync: the names,
  /// condensing, order, scroll, motion, typography, sections, bar numbers, the names' colours, and the extensions'
  /// images, captions and key areas (none while off).
  SceneSettings get sceneSettings => SceneSettings(
      names: _doc.partNames,
      condensed: _doc.condensed,
      partOrder: _doc.partOrder,
      scrollFollow: scrollFollow,
      motion: motion,
      typography: typography,
      patches: images._scenePatches,
      captions: extensions.captions,
      captionStyle: captions._style,
      sections: _doc.groupSections,
      sectionOverrides: {..._doc.sections, ...?_previewSections},
      instrumentSpacing: _doc.spacing,
      barNumbers: _doc.barNumbers,
      firstBar: _doc.firstBar,
      rehearsalInRow: rehearsalInRow,
      nameColors: _nameColors,
      pointerColor: _doc.playheadColor,
      spacers: extensions.hasSpacers ? _doc.spacers : const [],
      bands: extensions.bands);

  /// Gives the scene [sceneSettings] again (and the MIDI view's), after a change of any of them.
  void _showSettings() {
    final settings = sceneSettings;
    _scene?.settings = settings;
    _rowsScene?.settings = settings;
  }

  /// [next] as the document, shown at once: one Undo step (its setter has checked it is new).
  void _showEdit(EditState next) {
    _doc = next;
    _showSettings();
    _edited();
  }

  /// [part]'s section (Project Settings ▸ Sections, see [CuratedScene.sectionOf]): the user's
  /// choice, else its family's name; null: none, standing alone.
  String? sectionOf(ScorePart part) =>
      _doc.sections.containsKey(part.id) ? _doc.sections[part.id] : part.section?.name;

  /// Deprecated: the extensions the app once switched on for every project
  /// ([AppSettings.legacyExtensions]). A project that never chose one it uses takes it from here
  /// when it opens, if on, so it shows as it was made; nothing else reads them.
  Map<String, bool> legacyExtensions = const {};

  /// Whether the extension named [name] is on in this project (each project keeps its own; one
  /// it never chose is off).
  bool extensionOn(String name) => _doc.extensions[name] ?? false;

  /// Whether this project chose to have the extension named [name] on or off.
  bool extensionChosen(String name) => _doc.extensions.containsKey(name);

  /// Turns an extension on or off in this project: one Undo step, saved with it.
  void setExtension(String name, bool on) => setExtensions({name: on});

  /// Turns several extensions on or off in this project at once: one Undo step.
  void setExtensions(Map<String, bool> choices) {
    final next = {..._doc.extensions, ...choices};
    if (mapEquals(next, _doc.extensions)) return;
    final engraved = _wanted;
    _doc = _doc.copyWith(extensions: Map.unmodifiable(next));
    if (_score != null && _wanted != engraved) unawaited(_reengrave()); // spacers come or go
    _applyExtensions();
    _edited();
  }

  /// The project keeps the extensions named [names] as they are: one it never chose is stored
  /// off, so opening it doesn't ask again. Nothing shows differently, so it is no Undo step, but
  /// the project has changed (it is saved with it).
  void keepExtensions(Iterable<String> names) {
    final unchosen = {for (final name in names) if (!extensionChosen(name)) name: false};
    if (_score == null || unchosen.isEmpty) return;
    Map<String, bool> kept(EditState state) => Map.unmodifiable({...state.extensions, ...unchosen});
    _doc = _doc.copyWith(extensions: kept(_doc));
    if (_committed case final committed?) _committed = committed.copyWith(extensions: kept(committed));
    editRevision.value++;
  }

  /// Turns each extension's part of the editor on or off as the project says.
  void _applyExtensions() => extensions._sync();

  /// Whether the score groups its instruments in sections, as printed (Project Settings ▸
  /// Sections; see [CuratedScene.sections]).
  bool get groupSections => _doc.groupSections;

  /// Groups the instruments in sections, or stops: one Undo step.
  void setGroupSections(bool on) {
    if (on == _doc.groupSections) return;
    _showEdit(_doc.copyWith(groupSections: on));
  }

  /// Whether every bar's number is shown under the staves (Project Settings ▸ Engraving; see
  /// [CuratedScene.barNumbers]).
  bool get barNumbers => _doc.barNumbers;

  /// Shows the bar numbers, or hides them: one Undo step.
  void setBarNumbers(bool on) {
    if (on == _doc.barNumbers) return;
    _showEdit(_doc.copyWith(barNumbers: on));
  }

  /// The number the first bar counts as (Project Settings ▸ Display): the score's printed
  /// numbers start at it ([CuratedScene.firstBar]), and the ruler, Go to and every bar typed
  /// count from it ([beats]); null: the score's own numbers, and a count from 1.
  int? get firstBar => _doc.firstBar;

  /// The first bar's number as the score shows it: [firstBar], else the score's own.
  int get shownFirstBar => _doc.firstBar ?? _score?.metadata.firstBarNumber ?? 1;

  /// Sets [firstBar] (null: the score's own again): one Undo step.
  void setFirstBar(int? number) {
    final first = number?.clamp(0, EditState.maxFirstBar);
    if (first == _doc.firstBar) return;
    _showEdit(_doc.copyWith(firstBar: first));
  }

  /// The playback line's colour (Project Settings ▸ Instruments); null: the score's own blue ([RenderStyle.pointer]).
  Color? get playheadColor => _doc.playheadColor;

  /// Colours the playback line, or gives it back its own blue (null): one Undo step.
  void setPlayheadColor(Color? color) {
    if (color == _doc.playheadColor) return;
    _showEdit(_doc.copyWith(playheadColor: color));
  }

  /// Whether the instruments are named in their family's colour (Project Settings ▸
  /// Instruments; see [CuratedScene.nameColors]).
  bool get colorNames => _doc.colorNames;

  /// Colours the names by family, or puts them back in the ink: one Undo step.
  void setColorNames(bool on) {
    if (on == _doc.colorNames) return;
    _showEdit(_doc.copyWith(colorNames: on));
  }

  /// The groups instruments can be named in the colour of: the families' (which can't be
  /// removed), then the user's own.
  List<NameGroupInfo> get nameGroups => [
        for (final MapEntry(key: f, value: color) in defaultNameColors.entries)
          (id: f.name, name: f.label, color: _doc.nameColors[f] ?? color, family: f),
        for (final g in _doc.nameGroups) (id: g.id, name: g.name, color: g.color, family: null),
      ];

  /// The group [id], if there is one.
  NameGroupInfo? nameGroup(String id) => nameGroups.where((g) => g.id == id).firstOrNull;

  /// The group [part]'s family puts it in; null for one with none (named in the ink).
  String? _familyGroup(ScorePart part) => defaultNameColors.containsKey(part.family) ? part.family.name : null;

  /// The group [part] is named in the colour of: the user's choice, else its family's; null: none.
  String? nameGroupOf(ScorePart part) {
    if (!_doc.nameGroupOf.containsKey(part.id)) return _familyGroup(part);
    final group = _doc.nameGroupOf[part.id];
    return group == null || nameGroup(group) != null ? group : _familyGroup(part);
  }

  /// Whether the user put [part] in a group other than its family's.
  bool ownNameGroup(ScorePart part) => nameGroupOf(part) != _familyGroup(part);

  /// Puts [part] in [group] (null: none); its family's takes it back to that. One Undo step.
  void setNameGroup(ScorePart part, String? group) {
    final next = {..._doc.nameGroupOf};
    if (group == _familyGroup(part)) {
      next.remove(part.id);
    } else {
      next[part.id] = group;
    }
    _setNameGroups(nameGroupOf: next);
  }

  /// Puts [part] back in its family's group. One Undo step.
  void resetNameGroup(ScorePart part) => setNameGroup(part, _familyGroup(part));

  /// Gives group [id] [color]; for a family's, null is its own again. One Undo step.
  void setNameGroupColor(String id, Color? color) {
    final family = InstrumentFamily.values.asNameMap()[id];
    if (family != null) {
      final colors = {..._doc.nameColors};
      if (color == null || color == defaultNameColors[family]) {
        colors.remove(family);
      } else {
        colors[family] = color;
      }
      _setNameGroups(nameColors: colors);
    } else if (color != null) {
      _setNameGroups(groups: [for (final g in _doc.nameGroups) g.id == id ? g.copyWith(color: color) : g]);
    }
  }

  /// Whether the user changed family group [id]'s colour.
  bool ownNameGroupColor(String id) => _doc.nameColors.containsKey(InstrumentFamily.values.asNameMap()[id]);

  /// Adds a group of the user's called [name], in a colour the others don't have yet; its id.
  /// One Undo step.
  String addNameGroup(String name) {
    var n = 1;
    while (_doc.nameGroups.any((g) => g.id == 'group-$n')) {
      n++;
    }
    final used = {for (final g in nameGroups) g.color};
    final color = _extraGroupColors.firstWhere((c) => !used.contains(c),
        orElse: () => _extraGroupColors[_doc.nameGroups.length % _extraGroupColors.length]);
    _setNameGroups(groups: [..._doc.nameGroups, NameGroup('group-$n', name, color)]);
    return 'group-$n';
  }

  static const _extraGroupColors = [
    Color(0xFF2A9D8F), // teal
    Color(0xFFD0507A), // pink
    Color(0xFFE07B24), // orange
    Color(0xFF5C7A99), // slate
    Color(0xFF7F8F2E), // olive
  ];

  /// Renames the user's group [id]. One Undo step.
  void renameNameGroup(String id, String name) {
    if (name.trim().isEmpty) return;
    _setNameGroups(groups: [for (final g in _doc.nameGroups) g.id == id ? g.copyWith(name: name.trim()) : g]);
  }

  /// Removes the user's group [id]; its instruments go back to their families'. One Undo step.
  void removeNameGroup(String id) => _setNameGroups(
        groups: [for (final g in _doc.nameGroups) if (g.id != id) g],
        nameGroupOf: {
          for (final MapEntry(key: part, value: g) in _doc.nameGroupOf.entries) if (g != id) part: g,
        },
      );

  void _setNameGroups(
      {Map<InstrumentFamily, Color>? nameColors, List<NameGroup>? groups, Map<String, String?>? nameGroupOf}) {
    final next = _doc.copyWith(
      nameColors: nameColors == null ? null : Map.unmodifiable(nameColors),
      nameGroups: groups == null ? null : List.unmodifiable(groups),
      nameGroupOf: nameGroupOf == null ? null : Map.unmodifiable(nameGroupOf),
    );
    if (next == _doc) return;
    _showEdit(next);
  }

  /// Each instrument's name colour, by part id, while [colorNames]; those in no group left out.
  Map<String, Color> get _nameColors {
    if (!_doc.colorNames) return const {};
    final colors = {for (final g in nameGroups) g.id: g.color};
    return {
      for (final part in _score?.metadata.parts ?? const <ScorePart>[])
        if (nameGroupOf(part) case final g?) part.id: colors[g]!,
    };
  }

  /// Whether the user chose any instrument's section.
  bool get hasOwnSections => _doc.sections.isNotEmpty;

  /// Puts instruments (part id → section, null: none) in their sections: one Undo step. One
  /// put back in its own family's is no longer the user's choice.
  void setSections(Map<String, String?> sections) {
    final parts = {for (final p in _score!.metadata.parts) p.id: p};
    final next = {..._doc.sections};
    sections.forEach((id, section) {
      if (parts[id] case final part?) {
        if (section == part.section?.name) {
          next.remove(id);
        } else {
          next[id] = section;
        }
      }
    });
    _previewSections = null;
    if (mapEquals(next, _doc.sections)) return _showSettings();
    _showEdit(_doc.copyWith(sections: Map.unmodifiable(next)));
  }

  /// Every instrument back in its own family's section: one Undo step.
  void resetSections() {
    _previewSections = null;
    if (_doc.sections.isEmpty) return _showSettings();
    _showEdit(_doc.copyWith(sections: const {}));
  }

  /// The room the user gave [partId] above and below (staff spaces; see [EditState.spacing]).
  ({double above, double below}) spacingOf(String partId) => _doc.spacing[partId] ?? (above: 0, below: 0);

  /// Gives [partId] room of its own above and below (staff spaces, negative takes some away):
  /// one Undo step. Both 0: none of its own.
  void setSpacing(String partId, ({double above, double below}) room) {
    final next = {..._doc.spacing};
    if (room.above == 0 && room.below == 0) {
      next.remove(partId);
    } else {
      next[partId] = room;
    }
    if (mapEquals(next, _doc.spacing)) return;
    _showEdit(_doc.copyWith(spacing: Map.unmodifiable(next)));
  }

  /// Shows instruments in other sections (as [setSections] takes them) without an edit, while
  /// a bracket is dragged; null: as they are.
  void previewSections(Map<String, String?>? sections) {
    _previewSections = sections;
    _showSettings();
    playback._markDirty();
  }

  Map<String, String?>? _previewSections;

  // MARK: Editing names and texts

  String partName(ScorePart part) => switch (Curation.staffOfLane(part.id)) {
        // A staff's lane of an instrument split ([laneRows]).
        (final id, final n) => '${partNameOf(id)} · $n',
        null => _doc.partNames[part.id]?.name ?? part.name,
      };
  String partAbbreviation(ScorePart part) => _doc.partNames[part.id]?.abbreviation ?? part.abbreviation;

  /// Renames an instrument (shown in the name column and the lanes). Empty values fall back
  /// to the names in the file.
  void renamePart(ScorePart part, {required String name, required String abbreviation}) {
    final next = {..._doc.partNames};
    if (name.trim().isEmpty && abbreviation.trim().isEmpty) {
      next.remove(part.id);
    } else {
      next[part.id] = (
        name: name.trim().isEmpty ? part.name : name.trim(),
        abbreviation: abbreviation.trim().isEmpty ? part.abbreviation : abbreviation.trim(),
      );
    }
    _showEdit(_doc.copyWith(partNames: Map.unmodifiable(next)));
  }

  /// The latest engraving asked for (a text edit, a pair, fonts or options changed): the one
  /// whose result is shown.
  final _engravings = Latest();
  bool _reengraving = false;

  /// True while a text edit (a new pair of players, new engraving options, new fonts) is being
  /// engraved, fonts being got ready included.
  bool get isReengraving => _reengraving || _preparingFonts > 0;
  int _preparingFonts = 0;

  /// The Verovio options scores are engraved with (the app's defaults, from Project Settings ▸
  /// Engraving ▸ Save as default; under [projectEngraving]). Not
  /// an edit: changing them re-engraves what is open, and the project stays as it was.
  EngravingOptions get engravingOptions => _engravingOptions;
  EngravingOptions _engravingOptions = const EngravingOptions();
  set engravingOptions(EngravingOptions value) {
    if (value == _engravingOptions) return;
    _engravingOptions = value;
    if (_score != null) unawaited(_reengrave());
  }

  /// Whether dynamics written as text ("f" in a music font) are engraved as dynamics in a
  /// project that hasn't chosen ([TextDynamics]; the app's, from Project Settings ▸ Flags ▸
  /// Save as default). Not an edit: changing it re-engraves what is open.
  bool get defaultTextDynamics => _defaultTextDynamics;
  bool _defaultTextDynamics = true;
  set defaultTextDynamics(bool value) {
    if (value == _defaultTextDynamics) return;
    _defaultTextDynamics = value;
    if (_score != null && _doc.textDynamics == null) unawaited(_reengrave());
  }

  /// Whether this project engraves dynamics written as text as dynamics (Project Settings ▸
  /// Flags): its own choice, else the app's.
  bool get textDynamics => _doc.textDynamics ?? _defaultTextDynamics;

  /// Sets [textDynamics] for this project: one Undo step, re-engraving the score.
  Future<void> setTextDynamics(bool on) async {
    if (_score == null || on == _doc.textDynamics) return;
    _doc = _doc.copyWith(textDynamics: on);
    final engraved = _reengrave();
    _edited();
    await engraved;
  }

  /// Whether, while bar numbers are shown, rehearsal marks show at their bars in that row
  /// ([CuratedScene.rehearsalInRow]) in a project that hasn't chosen: the app's, from Project
  /// Settings ▸ Flags ▸ Save as default. Not an edit.
  bool get defaultRehearsalInRow => _defaultRehearsalInRow;
  bool _defaultRehearsalInRow = true;
  set defaultRehearsalInRow(bool value) {
    if (value == _defaultRehearsalInRow) return;
    _defaultRehearsalInRow = value;
    _showSettings();
  }

  /// This project's choice (Project Settings ▸ Flags), else the app's.
  bool get rehearsalInRow => _doc.rehearsalInRow ?? _defaultRehearsalInRow;

  /// Sets [rehearsalInRow] for this project: one Undo step, only redrawing.
  void setRehearsalInRow(bool on) {
    if (_score == null || on == _doc.rehearsalInRow) return;
    _showEdit(_doc.copyWith(rehearsalInRow: on));
  }

  /// Whether syllables are centred under their noteheads ([EngraveRequest.centeredLyrics]) in a
  /// project that hasn't chosen: the app's, from Project Settings ▸ Flags ▸ Save as default.
  /// Not an edit: changing it re-engraves what is open.
  bool get defaultCenteredLyrics => _defaultCenteredLyrics;
  bool _defaultCenteredLyrics = false;
  set defaultCenteredLyrics(bool value) {
    if (value == _defaultCenteredLyrics) return;
    _defaultCenteredLyrics = value;
    if (_score != null && _doc.centeredLyrics == null) unawaited(_reengrave());
  }

  /// This project's choice (Project Settings ▸ Flags), else the app's.
  bool get centeredLyrics => _doc.centeredLyrics ?? _defaultCenteredLyrics;

  /// Sets [centeredLyrics] for this project: one Undo step, re-engraving the score.
  Future<void> setCenteredLyrics(bool on) async {
    if (_score == null || on == _doc.centeredLyrics) return;
    _doc = _doc.copyWith(centeredLyrics: on);
    final engraved = _reengrave();
    _edited();
    await engraved;
  }

  /// Whether dynamics between a part's staves are centred there ([EngraveRequest.dynamicsBetween])
  /// in a project that hasn't chosen: the app's, from Project Settings ▸ Flags ▸ Save as default.
  /// Not an edit: changing it re-engraves what is open.
  bool get defaultDynamicsBetween => _defaultDynamicsBetween;
  bool _defaultDynamicsBetween = false;
  set defaultDynamicsBetween(bool value) {
    if (value == _defaultDynamicsBetween) return;
    _defaultDynamicsBetween = value;
    if (_score != null && _doc.dynamicsBetween == null) unawaited(_reengrave());
  }

  /// This project's choice (Project Settings ▸ Flags), else the app's.
  bool get dynamicsBetween => _doc.dynamicsBetween ?? _defaultDynamicsBetween;

  /// Sets [dynamicsBetween] for this project: one Undo step, re-engraving the score.
  Future<void> setDynamicsBetween(bool on) async {
    if (_score == null || on == _doc.dynamicsBetween) return;
    _doc = _doc.copyWith(dynamicsBetween: on);
    final engraved = _reengrave();
    _edited();
    await engraved;
  }

  /// Sets every flag for this project at once (Flags ▸ Reset to Default): one Undo step,
  /// re-engraving unless only [rehearsalInRow] changes.
  Future<void> setFlags(
      {required bool textDynamics, required bool rehearsalInRow, required bool centeredLyrics, required bool dynamicsBetween}) async {
    if (_score == null) return;
    final next = _doc.copyWith(
        textDynamics: textDynamics, rehearsalInRow: rehearsalInRow, centeredLyrics: centeredLyrics, dynamicsBetween: dynamicsBetween);
    if (next == _doc) return;
    final engrave = textDynamics != _doc.textDynamics || centeredLyrics != _doc.centeredLyrics || dynamicsBetween != _doc.dynamicsBetween;
    _doc = next;
    _showSettings();
    final engraved = engrave ? _reengrave() : null;
    _edited();
    await engraved;
  }

  /// The options this project sets over [engravingOptions] (Project Settings ▸ Engraving):
  /// an edit, saved with the project.
  EngravingOptions get projectEngraving => _doc.engraving;

  /// Engraves the score with [options] over the app's: one Undo step. The future completes
  /// when it is engraved.
  Future<void> setProjectEngraving(EngravingOptions options) async {
    if (_score == null || options == _doc.engraving) return;
    _doc = _doc.copyWith(engraving: options);
    final engraved = _reengrave();
    _edited(); // one Undo step, right away
    await engraved;
  }

  /// Changes score texts (id → new text; '' removes it; null restores the original) and
  /// re-engraves. Curation and sync are kept: text never changes the bars.
  Future<void> editTexts(Map<String, String?> changes) async {
    final score = _score;
    if (score == null || changes.isEmpty) return;
    final originals = {for (final t in score.texts) t.id: t.text};
    final edits = {..._doc.textEdits};
    for (final MapEntry(:key, :value) in changes.entries) {
      if (value == null || value == originals[key]) {
        edits.remove(key);
      } else {
        edits[key] = value;
      }
    }
    if (mapEquals(edits, _doc.textEdits)) return;
    _doc = _doc.copyWith(textEdits: Map.unmodifiable(edits));
    final engraved = _reengrave();
    _edited(); // one Undo step, right away
    await engraved;
  }

  /// Engraves the score again with the texts and pairs of players edited so far, and the
  /// engraving options. Only the latest request is shown when several overlap (quick Undos).
  ///
  /// Never throws: a failure leaves the score as it was engraved before and is told through
  /// [engravingFailure] (several callers don't wait for it, Undo and the engraving options).
  Future<void> _reengrave() async {
    final score = _score!;
    final turn = _engravings.start();
    _reengraving = true;
    notifyListeners();
    try {
      final edited = await engraveAgain(score);
      if (!turn.isLatest) return; // superseded, or another score was opened
      _score = edited;
      // The LilyPond engraving shown is the one the project keeps.
      for (final made in _lilyPondEngravings.values) {
        if (identical(made.score, edited.lilypond)) _lilypond = made.project;
      }
      _scene?.dispose();
      _scene = _makeScene(edited);
      _followRows();
      playback._markDirty();
      engravingFailure.value = null;
    } catch (e) {
      if (turn.isLatest && !_disposed) engravingFailure.value = e;
    } finally {
      if (turn.isLatest) {
        _reengraving = false;
        notifyListeners();
      }
    }
  }

  /// [score] engraved with the edits made so far and the engraving options ([_wanted]); a
  /// LilyPond score's, as LilyPond engraved it with its text in their text font ([_lilyPondIn]).
  /// Without LilyPond, a text font it hasn't set the score in (from a settings file) is drawn
  /// as the text was spaced before.
  @protected
  @visibleForTesting
  Future<LoadedScore> engraveAgain(LoadedScore score) async {
    final request = _wanted;
    if (score.lilypond != null && _lilypond != null) {
      final cached = _lilyPondEngravings[request.fonts.text];
      if (cached != null) _lilyPondCancel?.cancel();
      final made = cached ?? (LilyPond.installed ? await _lilyPondIn(request.fonts) : null);
      if (made != null && !identical(made.score, score.lilypond)) {
        return LoadedScore.engrave(score.musicXML, request, tempo: score.metadata.tempo, lilypond: made.score);
      }
    }
    return score.withRequest(request);
  }

  /// What a score with [edits] is engraved with: their texts, pairs of players, fonts and
  /// engraving options (over the app's), and flags and typography (the project's, else the app's);
  /// with [rows] (a MIDI project's), how its rows are drawn. A score's own look in its MIDI
  /// view is no part of its engraving.
  EngraveRequest _requestFor(EditState edits, {bool rows = false}) => EngraveRequest(
      textEdits: edits.textEdits,
      pairs: edits.pairs,
      fonts: edits.fonts,
      options: edits.engraving.over(_engravingOptions),
      textDynamics: edits.textDynamics ?? _defaultTextDynamics,
      typography: edits.typography ?? _defaultTypography,
      centeredLyrics: edits.centeredLyrics ?? _defaultCenteredLyrics,
      dynamicsBetween: edits.dynamicsBetween ?? _defaultDynamicsBetween,
      // Only while an extension that turns them on is (Attach Image).
      spacers: socketOn(edits, extensions._carried, 'spacers') ? edits.spacers : const [],
      gaps: socketOn(edits, extensions._carried, 'spacers') ? edits.gaps : const [],
      midi: rows ? edits.midiLook : const MidiLook());

  /// What the score is to be engraved with now (an engraving may still be catching up).
  EngraveRequest get _wanted => _requestFor(_doc, rows: _kind == ProjectKind.midi);

  /// Why the latest re-engraving failed, the score showing as it was before; null once one
  /// succeeds. Undo can step back from the edit that caused it.
  final engravingFailure = ValueNotifier<Object?>(null);

  Future<void> editText(String id, String? text) => editTexts({id: text});

  /// The text with [id] as the file has it, and as it is shown now.
  ({ScoreText original, String current})? textById(String id) {
    final text = _score?.texts.where((t) => t.id == id).firstOrNull;
    if (text == null) return null;
    return (original: text, current: currentText(text));
  }

  /// A text as it reads with the edits made so far.
  String currentText(ScoreText text) => _doc.textEdits[text.id] ?? text.text;

  // MARK: Fonts

  /// The music and text fonts the score is engraved in (Project Settings ▸ Engraving). The engraving
  /// catches up a moment later ([isReengraving]).
  ScoreFonts get fonts => _doc.fonts;

  /// Music fonts the user added in this session, or that came with a project: offered beside
  /// the bundled ones.
  List<MusicFont> get addedFonts => _addedFonts;
  List<MusicFont> _addedFonts = const [];

  /// Engraves the score in [fonts]: one Undo step. The future completes when it is engraved.
  /// A font that can't be read throws, and changes nothing: a project never keeps a font it
  /// couldn't be engraved in (it would not open again). A LilyPond score's text is LilyPond's
  /// to set: LilyPond engraves it in the new text font first ([_lilyPondIn]), and where it can't
  /// (not installed, or finding the score wrong) that throws, and nothing changes either.
  ///
  /// With [embed], whether the font is embedded is set too, in the same step.
  Future<void> setFonts(ScoreFonts fonts, {bool? embed}) async {
    final score = _score;
    if (score == null) return;
    if (fonts == _doc.fonts) {
      if (embed != null) embedFont = embed;
      return;
    }
    await _prepareFonts(score, fonts);
    if (_score != score || fonts == _doc.fonts) return; // closed, or another score opened, meanwhile
    _keepAdded(fonts);
    _doc = _doc.copyWith(fonts: fonts, embedFont: embed);
    if (!canEmbedFont) _doc = _doc.copyWith(embedFont: false); // as it will be saved
    final engraved = _reengrave();
    _edited(); // one Undo step, right away
    await engraved;
  }

  /// Gets [fonts] ready to engrave [score] with, and a LilyPond score's text set in them by
  /// LilyPond (when [lilyPond]), the window saying it engraves meanwhile.
  Future<void> _prepareFonts(LoadedScore score, ScoreFonts fonts, {bool lilyPond = true}) async {
    _preparingFonts++;
    notifyListeners();
    try {
      await LoadedScore.prepareFonts(fonts);
      if (lilyPond && score.lilypond != null && _lilypond != null) await _lilyPondIn(fonts);
    } finally {
      _preparingFonts--;
      if (!_disposed) notifyListeners();
    }
  }

  /// [fonts]' music font kept among those added, when it is one.
  void _keepAdded(ScoreFonts fonts) {
    if (fonts.music.isAdded && !_addedFonts.contains(fonts.music)) _addedFonts = [..._addedFonts, fonts.music];
  }

  /// Whether an added music font is saved inside the project (Project Settings ▸ Engraving): an
  /// edit. Off, only its name is saved and the font is looked for where the project opens.
  /// A missing font has nothing to embed: it can't be switched on ([canEmbedFont]).
  bool get embedFont => _doc.embedFont;

  bool get canEmbedFont => !_doc.fonts.music.isMissing;

  set embedFont(bool value) {
    if (value == _doc.embedFont || _score == null || (value && !canEmbedFont)) return;
    _doc = _doc.copyWith(embedFont: value);
    _edited();
  }

  // MARK: Settings files

  /// Project Settings ▸ Export…: the score-wide settings as the score shows them, the app's
  /// defaults filled in where the project has none of its own, so another project takes them as
  /// they look here ([SettingsFile.of] keeps only these).
  EditState get exportedSettings => _doc.copyWith(
        transition: _curation!.transition,
        scrollFollow: scrollFollow,
        motion: motion,
        typography: typography,
        captionFont: captions.font ?? (captions.defaultFont.isEmpty ? null : captions.defaultFont),
        engraving: _doc.engraving.over(_engravingOptions),
        extensions: {..._doc.extensions, for (final e in Extensions.all) e.id: extensionOn(e.id)},
        textDynamics: textDynamics,
        rehearsalInRow: rehearsalInRow,
        centeredLyrics: centeredLyrics,
        dynamicsBetween: dynamicsBetween,
      );

  /// File ▸ Export to Web…: the project as a page shows it ([WebPage]): [exportedSettings], with
  /// the lanes, the images and captions, the syncs as anchors ([syncsAsAnchors]), the music font
  /// kept with it, and what the score is engraved with as it was engraved.
  EditState get pageState {
    final score = _score!, synced = syncsAsAnchors, spacers = socketOn(_doc, extensions._carried, 'spacers');
    return exportedSettings.copyWith(
      lanes: _curation!.lanes,
      anchors: synced.anchors,
      leadIn: _sync!.leadIn,
      midi: null,
      takes: synced.takes,
      crossfade: crossfade,
      embedFont: true,
      textEdits: score.textEdits,
      pairs: score.pairs,
      fonts: score.fonts,
      engraving: score.options,
      textDynamics: score.textDynamics,
      centeredLyrics: score.centeredLyrics,
      dynamicsBetween: score.dynamicsBetween,
      spacers: spacers ? _doc.spacers : const [],
      gaps: spacers ? _doc.gaps : const [],
    );
  }

  /// Each instrument's name colour, by part id (see [colorNames]).
  Map<String, Color> get nameColors => _nameColors;

  /// Project Settings ▸ Import…: [settings] (a settings file's) in place of the project's
  /// score-wide settings, one Undo step; each instrument's own (brackets, groups, pairs) stay. A
  /// music font only named is looked for here, Bravura standing in; one that can't be read
  /// throws, and nothing changes. A LilyPond score's text is set in the text font by LilyPond
  /// first, where it is here, as [setFonts] has it (else drawn in it: [engraveAgain]). The
  /// future completes when the score is engraved.
  Future<void> importSettings(EditState settings) async {
    final score = _score;
    if (score == null) return;
    var fonts = settings.fonts;
    if (fonts.music.isMissing) {
      if (await findInstalledMusicFont(fonts.music.name) case final found?) fonts = fonts.copyWith(music: found);
    }
    await _prepareFonts(score, fonts, lilyPond: LilyPond.installed);
    if (_score != score) return; // closed, or another score opened, meanwhile
    _keepAdded(fonts);
    final engraved = _wanted;
    beginEdit(); // the transition is the curation's: one step with the rest
    try {
      _doc = _doc.copyWith(
        scrollFollow: settings.scrollFollow,
        motion: settings.motion,
        typography: settings.typography,
        barNumbers: settings.barNumbers,
        playheadColor: settings.playheadColor,
        colorNames: settings.colorNames,
        nameColors: Map.unmodifiable(settings.nameColors),
        groupSections: settings.groupSections,
        fonts: fonts,
        embedFont: settings.embedFont && !fonts.music.isMissing,
        engraving: settings.engraving,
        extensions: Map.unmodifiable({..._doc.extensions, ...settings.extensions}),
        textDynamics: settings.textDynamics,
        rehearsalInRow: settings.rehearsalInRow,
        centeredLyrics: settings.centeredLyrics,
        dynamicsBetween: settings.dynamicsBetween,
      );
      if (settings.transition case final seconds?) _curation!.transition = seconds;
      if (settings.captionFont != captions._font) {
        captions._font = settings.captionFont;
        unawaited(captions._applyStyle());
      }
      _applyExtensions();
      _showSettings();
    } finally {
      endEdit();
    }
    final engraving = _wanted != engraved ? _reengrave() : null;
    _edited();
    await engraving;
  }

  // MARK: Condensing

  /// The pairs of players that can share a staff: the score's own (Flute 1 and 2, Horn 3
  /// and 4…) and those the user made ([pairs]), which win over them. Known at once; the
  /// shared staff of a new pair is engraved a moment later ([isReengraving]).
  ///
  /// Worked out once for each score and [pairs] (both are replaced, never changed): the lanes
  /// ask for every instrument at every paint, through [condensedGroupOf] and [laneParts].
  List<PlayerPair> get condensable {
    final score = _score;
    // A PDF's staves are printed ones, a LilyPond score's engraved by LilyPond: none to share.
    if (score == null || score.isDrawn) return const [];
    if (_condensable case (final s, final p, final pairs) when identical(s, score) && identical(p, _doc.pairs)) return pairs;
    final pairs = List<PlayerPair>.unmodifiable(score.condensing.pairs(_doc.pairs));
    _condensable = (score, _doc.pairs, pairs);
    return pairs;
  }

  (LoadedScore, List<PlayerPair>, List<PlayerPair>)? _condensable;

  /// The pairs the user made (Flute 1 + Oboe 1), in score order.
  List<PlayerPair> get pairs => _doc.pairs;

  /// The pairs that do: their shared staff is shown while both players are.
  Set<String> get condensed => _doc.condensed;

  /// Who could share a staff with [partId]: single-staff players with the same clefs, keys
  /// and transposition.
  Set<String> partnersOf(String partId) => _score?.condensing.partners[partId] ?? const {};

  /// The pair [partId] belongs to, if it can condense.
  PlayerPair? condensingGroupOf(String partId) => condensable.where((g) => g.contains(partId)).firstOrNull;

  /// Pairs [first] and [second] (who must be [partnersOf] each other) and condenses them:
  /// one Undo step. A pair either was in goes; the score is engraved again (the future
  /// completes when it is).
  Future<void> addPair(String first, String second) async {
    final pair = _score?.condensing.pair(first, second);
    if (pair == null) return;
    if (condensable.contains(pair)) {
      setCondensed([pair.id], on: true);
      return;
    }
    _doc = _doc.copyWith(
      pairs: List.unmodifiable([for (final p in _doc.pairs) if (!p.contains(pair.first) && !p.contains(pair.second)) p, pair]),
      condensed: Set.unmodifiable({..._doc.condensed, pair.id}),
    );
    await _pairsChanged();
  }

  /// Removes a pair the user made: one Undo step. Built-in pairs it took players from come
  /// back.
  Future<void> removePair(PlayerPair pair) async {
    if (!_doc.pairs.contains(pair)) return;
    _doc = _doc.copyWith(
      pairs: List.unmodifiable([for (final p in _doc.pairs) if (p != pair) p]),
      condensed: Set.unmodifiable({..._doc.condensed}..remove(pair.id)),
    );
    await _pairsChanged();
  }

  Future<void> _pairsChanged() {
    lanes._clear();
    _joinLanes();
    final engraved = _reengrave();
    _edited(); // one Undo step, right away
    return engraved;
  }

  /// The pair [partId] belongs to, while it is condensed.
  PlayerPair? condensedGroupOf(String partId) {
    final group = condensingGroupOf(partId);
    return group != null && _doc.condensed.contains(group.id) ? group : null;
  }

  /// One lane per instrument, top to bottom as in the preview ([partOrder]), except that a
  /// condensed pair is one lane: its first player's, standing for both (the second's always
  /// holds the same regions).
  ///
  /// Worked out again only when the score, the order, the pairs or what is condensed is
  /// replaced (none is ever changed in place): the lanes read it for every lane they paint.
  List<ScorePart> get laneParts {
    final key = (_score, _doc.partOrder, _doc.condensed, condensable);
    if (_laneParts case (final k, final lanes) when identical(k.$1, key.$1) && identical(k.$2, key.$2) &&
        identical(k.$3, key.$3) && identical(k.$4, key.$4)) {
      return lanes;
    }
    final parts = {for (final p in _score?.metadata.parts ?? const <ScorePart>[]) p.id: p};
    final lanes = List<ScorePart>.unmodifiable([
      for (final id in _doc.partOrder)
        if (condensedGroupOf(id)?.partIds.last != id) ?parts[id], // a spacer not engraved (yet) has none
    ]);
    _laneParts = (key, lanes);
    return lanes;
  }

  ((LoadedScore?, List<String>, Set<String>, List<PlayerPair>), List<ScorePart>)? _laneParts;

  // MARK: Split lanes

  /// The Instruments tab's lanes, top to bottom: [laneParts], but an instrument whose lane is
  /// split ([isSplit]) has a lane a staff, each its staff's ([Curation.staffLaneId]: "P2/1"),
  /// named "Piano · 1". Worked out again only when [laneParts] or the split are replaced.
  List<ScorePart> get laneRows {
    final parts = laneParts, split = _doc.split;
    if (_laneRows case (final p, final s, final rows) when identical(p, parts) && identical(s, split)) return rows;
    final rows = List<ScorePart>.unmodifiable([
      for (final p in parts)
        if (split.contains(p.id) && p.staffNumbers.length > 1)
          for (final (k, n) in p.staffNumbers.indexed)
            ScorePart(
                id: Curation.staffLaneId(p.id, k + 1),
                name: p.name,
                abbreviation: p.abbreviation,
                sound: p.sound,
                staffNumbers: [n],
                bracketed: p.bracketed)
        else
          p,
    ]);
    _laneRows = (parts, split, rows);
    return rows;
  }

  (List<ScorePart>, Set<String>, List<ScorePart>)? _laneRows;

  /// Lane [id] of [laneRows] (or the score's part of that id).
  ScorePart laneRowOf(String id) =>
      laneRows.where((p) => p.id == id).firstOrNull ?? _score!.metadata.parts.firstWhere((p) => p.id == id);

  /// The instrument a lane is: its own, or the one a staff's lane is of.
  String instrumentOfLane(String laneId) => Curation.staffOfLane(laneId)?.$1 ?? laneId;

  /// Whether [partId]'s lane is split into one a staff.
  bool isSplit(String partId) => _doc.split.contains(partId);

  /// Whether [partId] is on several staves, so its lane can be split.
  bool canSplit(String partId) =>
      (_score?.metadata.parts.where((p) => p.id == partId).firstOrNull?.staffNumbers.length ?? 0) > 1;

  /// Splits [partId]'s lane into a lane a staff, each shown and spaced on its own (or, with
  /// [on] false, joins them back, their staves' own room gone): one Undo step. Nothing shown
  /// changes.
  void setSplit(String partId, {required bool on}) {
    if (on && !canSplit(partId) || on == isSplit(partId)) return;
    _doc = _doc.copyWith(
      split: Set.unmodifiable(on ? {..._doc.split, partId} : ({..._doc.split}..remove(partId))),
      spacing: on
          ? null
          : Map.unmodifiable({
              for (final MapEntry(:key, :value) in _doc.spacing.entries)
                if (Curation.staffOfLane(key)?.$1 != partId) key: value,
            }),
    );
    lanes._clear();
    _curation?.setSplit(_splitCounts);
    _showSettings(); // the staves' room
    _edited();
  }

  /// The split instruments with their staves' count ([Curation.setSplit]).
  Map<String, int> get _splitCounts => {
        for (final p in _score?.metadata.parts ?? const <ScorePart>[])
          if (_doc.split.contains(p.id)) p.id: p.staffNumbers.length,
      };

  // MARK: Instrument order

  /// Every instrument (part id), top to bottom: the score's order unless the user moved some.
  List<String> get partOrder => _doc.partOrder;

  /// Whether the instruments are in the score's own order.
  bool get isScoreOrder => listEquals(_doc.partOrder, [for (final p in _score!.metadata.parts) p.id]);

  /// Moves [partId]'s lane (and its staff) to lane [to] of [laneParts] (0: the top), one
  /// Undo step. A condensed pair moves as one: its second player goes along with the first.
  void moveLane(String partId, int to) => moveLanes([partId], to);

  /// Moves the lanes [partIds] (and their staves), in their order and next to each other, to
  /// just before the [to]th of the other lanes (their count: after the last): one Undo step.
  void moveLanes(Iterable<String> partIds, int to) {
    partIds = {for (final id in partIds) instrumentOfLane(id)}; // a staff's lane moves with its instrument
    final lanes = [for (final p in laneParts) p.id];
    final block = [for (final id in lanes) if (partIds.contains(id)) id];
    if (block.isEmpty) return;
    final others = [for (final id in lanes) if (!block.contains(id)) id];
    to = to.clamp(0, others.length);
    final moving = [for (final id in block) ...(condensedGroupOf(id)?.partIds ?? [id])];
    final order = [for (final id in _doc.partOrder) if (!moving.contains(id)) id];
    final at = to < others.length ? order.indexOf(others[to]) : order.length;
    _setPartOrder(order..insertAll(at, moving));
  }

  /// Puts every instrument back in the score's order: one Undo step.
  void restoreScoreOrder() => _setPartOrder(const []);

  void _setPartOrder(List<String> ids) {
    final next = _orderedPartIds(_score!, ids, _doc.spacers);
    if (listEquals(next, _doc.partOrder)) return;
    _showEdit(_doc.copyWith(partOrder: next));
  }

  /// Every part of [score] and spacer of [spacers] once (a spacer is in the order while it isn't
  /// engraved too: Attach Image off, or engraving): those in [ids] in that order, then the
  /// score's others in its order, then the other spacers.
  static List<String> _orderedPartIds(LoadedScore score, List<String> ids, List<VerticalSpacer> spacers) {
    final known = {for (final p in score.metadata.parts) p.id, for (final s in spacers) s.id};
    final ordered = <String>{for (final id in ids) if (known.contains(id)) id};
    return List.unmodifiable([...ordered, for (final id in known) if (!ordered.contains(id)) id]);
  }

  /// A lane's name: the instrument's, or a condensed pair's shared one ("Flute 1.2").
  String laneName(ScorePart part) {
    final group = condensedGroupOf(part.id);
    return group == null ? partName(part) : pairName(group);
  }

  /// A pair's shared name: "Flute 1.2", "Flute 1 + Oboe 1".
  String pairName(PlayerPair pair) => CondensedGroup.nameFor(partNameOf(pair.first), partNameOf(pair.second));

  /// [partName] by part id.
  String partNameOf(String partId) => partName(_score!.metadata.parts.firstWhere((p) => p.id == partId));

  /// Makes each condensed pair's lanes one (see [Curation.join]).
  void _joinLanes() => _curation?.join({
        for (final g in condensable)
          if (_doc.condensed.contains(g.id)) g.second: g.first,
      });

  /// Condenses the pairs [ids] (or stops, with [on] false): one Undo step. Nothing is
  /// engraved again; the shared staves are always there. A condensed pair is one lane,
  /// shown wherever either player was.
  void setCondensed(Iterable<String> ids, {required bool on}) {
    final next = {..._doc.condensed};
    for (final id in ids) {
      if (!condensable.any((g) => g.id == id)) continue;
      on ? next.add(id) : next.remove(id);
    }
    if (setEquals(next, _doc.condensed)) return;
    _doc = _doc.copyWith(condensed: Set.unmodifiable(next));
    _showSettings();
    lanes._clear();
    _joinLanes();
    _edited();
  }

  /// Seconds for a staff to glide in or out, in this project.
  void setTransition(double seconds) => _curation?.transition = seconds;

  void _syncChanged() {
    _performanceChanged();
    _edited();
  }

  /// The score's size. While [dragging] (the slider) only the view follows; the project
  /// counts it as one change when the drag ends.
  void setStaffSpace(double value, {bool dragging = false}) {
    value = value.clamp(minStaffSpace, maxStaffSpace);
    if (value != _staffSpace) {
      _staffSpace = value;
      _scene?.setStaffSpace(value);
      _rowsScene?.setStaffSpace(value);
      _staffSpaceChanged = true;
      _holdBarRow();
      playback._markDirty();
      notifyListeners();
    }
    if (!dragging && _staffSpaceChanged) {
      _staffSpaceChanged = false;
      _holdBarRow();
      _edited();
    }
  }

  bool _staffSpaceChanged = false;

  /// The points a video's frame is laid out in (its ratio's, `VideoFormat.layoutOf`): what
  /// [overflowing] checks the staves against, whatever the preview shows.
  Size get videoLayout => _videoLayout;
  Size _videoLayout = const Size(960, 540);
  double get videoAspect => _videoLayout.height > 0 ? _videoLayout.width / _videoLayout.height : PlayerMap.defaultAspect;
  set videoLayout(Size value) {
    if (value == _videoLayout) return;
    _videoLayout = value;
    notifyListeners();
  }

  /// When notation runs off the video's frame, in playback time
  /// ([CuratedScene.overflowing]). Working it out plans the whole piece (tens of milliseconds
  /// in a long score), so while a gesture lasts (a region dragged, the score size slid) it is
  /// the answer from before: it catches up as the gesture ends.
  List<({double start, double end})> get overflowing => _overflowingOf(scene);

  /// [overflowing] of what the preview shows: the MIDI view's rows while the toolbar has them
  /// (the score's until they are laid out, as they show then), nothing while the player map
  /// shows in the score's place.
  List<({double start, double end})> get overflowingShown {
    if (_showsPlayerMap) return const [];
    return _overflowingOf(showsMidiView ? rowsScene ?? scene : scene);
  }

  List<({double start, double end})> _overflowingOf(CuratedScene? scene) {
    final curation = _curation;
    if (scene == null || curation == null) return const [];
    if (_overflowing[scene] case final held? when _gestures > 0 || _staffSpaceChanged) return held;
    return _overflowing[scene] = scene.overflowing(curation, _videoLayout);
  }

  /// Each scene's answer, held while a gesture lasts.
  final _overflowing = Expando<List<({double start, double end})>>();

  /// Whether the toolbar is on Player Map (its switch, View ▸ Show Player Map): the map shows
  /// in the score's place, but for the View lane's views while the music plays
  /// ([AutomationEditing.playsViews]). The window's, as [showsMidiView] is.
  bool get showsPlayerMap => _showsPlayerMap;
  bool _showsPlayerMap = false;
  set showsPlayerMap(bool on) {
    if (on == _showsPlayerMap) return;
    _showsPlayerMap = on;
    automation._followTime();
    notifyListeners();
  }

  /// Whether the toolbar is on Score (its switch: neither MIDI View nor Player Map; a MIDI
  /// project's rows are its score). Images and spacers are put in and handled on this page
  /// alone ([AutomationEditing.scoreInPlace]): the others are for looking.
  bool get onScorePage => !_showsPlayerMap && !showsMidiView;

  // MARK: MIDI tempo map


  /// The MIDI file whose tempo map the sync follows, instead of anchors set by hand.
  MidiTempoMap? get midiTempo => _doc.midi;

  /// Whether the sync follows a MIDI tempo map: its anchors are then derived, and tapping and
  /// editing them is off (the Audio tab shows the tempo map, edited instead, see [editMidiTempo]).
  bool get usesMidiTempo => _doc.midi != null;

  /// The anchors set by hand, whether in use or kept behind a MIDI tempo map.
  List<SyncAnchor> get _ownAnchors => _doc.midi == null ? _sync!.anchors : _doc.anchors;

  /// The largest MIDI file read: a long piece's, every instrument in it, is a few megabytes.
  static const maxMidiBytes = 64 << 20;

  /// Reads the tempo map of the MIDI file at [path] and follows it ([useMidiTempo]). Throws
  /// a [FormatException] (changing nothing) when it isn't a MIDI file with a tempo map. It
  /// keeps the warps the sync has (see [MidiTempoMap.warps]); with none, a file as long as the
  /// score played with its repeats gets the score's ([scoreWarps]). Returns where the warps
  /// came from, so the window can say so: null when it has none.
  Future<MidiWarpsTaken?> loadMidiTempo(String path) async {
    if (await File(path).length() > maxMidiBytes) throw const FormatException('That MIDI file is too big.');
    final bytes = await File(path).readAsBytes();
    final read = MidiTempoMap.read(bytes, name: fileNameOf(path));
    final sync = _sync;
    if (sync == null) return null;
    // The score's form stays: the warps of the file it replaces, or those set by hand.
    final replaced = _doc.midi;
    final kept = replaced?.warps ?? MidiTempoMap.warpsOf(sync.anchors);
    final MidiWarpsTaken? taken = kept.isNotEmpty
        ? (from: replaced == null ? MidiWarpsFrom.anchors : MidiWarpsFrom.file, count: kept.length, file: replaced?.name)
        : _playsRepeats(MidiTempoMap.lengthOf(bytes))
            ? (from: MidiWarpsFrom.score, count: scoreWarps.length, file: null)
            : null;
    useMidiTempo(read.withWarps(switch (taken?.from) { MidiWarpsFrom.score => scoreWarps, _ => kept }));
    _tab = BottomTab.audio;
    notifyListeners();
    return taken;
  }

  /// The warps a MIDI file playing the score's repeats, endings and jumps needs (none when it
  /// is played straight through).
  List<MidiWarp> get scoreWarps {
    final score = _score;
    return score == null ? const [] : score.metadata.form.warps(score.timeline.measureStarts);
  }

  /// Whether a MIDI file [quarters] long is nearer the score played with its repeats than
  /// straight through.
  bool _playsRepeats(double quarters) {
    final score = _score;
    if (score == null || scoreWarps.isEmpty) return false;
    final starts = score.timeline.measureStarts;
    return (quarters - score.metadata.form.playedQuarters(starts)).abs() < (quarters - starts.last).abs();
  }

  /// Gives the MIDI tempo map being followed the score's warps ([scoreWarps]) in place of its
  /// own: one Undo step. False, changing nothing, without a MIDI tempo map or score warps.
  bool useScoreWarps() {
    final warps = scoreWarps;
    return warps.isNotEmpty && setMidiWarps(warps);
  }

  /// Makes the sync follow [map] (null: the anchors set by hand again, as they were): one
  /// Undo step. The file's start sounds where bar 1 does now (Starts at).
  void useMidiTempo(MidiTempoMap? map) {
    daw.stop();
    final sync = _sync;
    if (sync == null || map == _doc.midi) return;
    final start = sync.startSeconds, own = _ownAnchors;
    _doc = _doc.copyWith(midi: map, anchors: own); // the anchors set by hand, kept behind the map
    anchors._reset();
    if (map == null) {
      sync.load(own, leadIn: sync.leadIn);
    } else {
      _followMidi(start);
    }
    notifyListeners();
  }

  /// Convert to Tempo Map: follows the tempo the anchors set by hand play by
  /// ([MidiTempoMap.ofSync]; under two, the score's own), to edit as a tempo map; the anchors
  /// stay behind it, as behind a file's. One Undo step.
  void convertToTempoMap() {
    final sync = _sync;
    if (sync == null || _doc.midi != null) return;
    useMidiTempo(MidiTempoMap.ofSync(sync, name: 'Tempo Map'.tr));
  }

  /// Convert to Anchors: the MIDI tempo map followed becomes anchors set by hand (those
  /// kept behind it go), to tap over and nudge. One Undo step.
  void convertToAnchors() {
    daw.stop();
    final sync = _sync;
    if (sync == null || _doc.midi == null) return;
    final derived = sync.anchors;
    _doc = _doc.copyWith(midi: null, anchors: derived);
    anchors._reset();
    sync.load(derived, leadIn: sync.leadIn);
    notifyListeners();
  }

  /// Follows [map], an edit of the MIDI tempo map being followed (its points dragged or
  /// drawn), from where it starts now. Inside [beginEdit] / [endEdit], one Undo step.
  void editMidiTempo(MidiTempoMap map) {
    if (_doc.midi == null || _sync == null || map == _doc.midi) return;
    daw.stop(); // edited here, it is no longer the DAW's
    _doc = _doc.copyWith(midi: map);
    _followMidi(_sync!.startSeconds);
  }

  /// Gives the MIDI tempo map being followed [warps] instead (one Undo step). False, changing
  /// nothing, when they don't all fit the score (see [MidiTempoMap.arrivals]).
  bool setMidiWarps(List<MidiWarp> warps) {
    final midi = _doc.midi, sync = _sync;
    if (midi == null || sync == null) return false;
    final map = midi.withWarps(warps);
    if (!map.fits(sync.totalQuarters)) return false;
    editMidiTempo(map);
    return true;
  }

  /// Makes the sync follow [map] with its start at [start] seconds in the recording, the anchors
  /// set by hand kept behind it: a DAW's tempo map ([DawEditing]), taken again each time the DAW
  /// changes it. One Undo step; nothing when it follows that already.
  void followTempoMap(MidiTempoMap map, {required double start}) {
    final sync = _sync;
    if (sync == null || (map == _doc.midi && (sync.startSeconds - math.max(0, start)).abs() < 1e-6)) return;
    final own = _ownAnchors;
    _doc = _doc.copyWith(midi: map, anchors: own);
    anchors._reset();
    _followMidi(start);
    notifyListeners();
  }

  /// Puts the derived anchors of the MIDI tempo map in the sync, with its start at [start].
  void _followMidi(double start) {
    start = math.max(0, start);
    _sync!.load(_doc.midi!.anchors(start: start, totalQuarters: _sync!.totalQuarters), leadIn: start);
  }

  // MARK: Audio

  final audio = AudioEngine();
  bool _loadingAudio = false;
  bool get isLoadingAudio => _loadingAudio;

  /// The focus's recording: the one whose sync the Audio tab edits.
  AudioTrack? get track => audio.track;

  /// Every recording of the score, a lane each, top to bottom ([EditState.takes]).
  List<Take> get takes => _doc.takes;

  /// The take whose recording Attacca took from a DAW: one a project at most, for now.
  Take? get attaccaTake => _doc.attaccaTake;

  /// Whether Export Video… and Export to Web… may run: a score engraved, and no [attaccaTake].
  /// That take is an ARA clip, the DAW's recording as it lies, not what the DAW plays of it;
  /// Record from DAW… puts the DAW's mix in its place, an ordinary recording.
  bool get canExport => score != null && !isReengraving && attaccaTake == null;

  /// The take whose sync is [sync]; null when there is no recording.
  String? get focus => _doc.focus;

  /// The take [id]; null when there is none.
  Take? take(String id) => _doc.take(id);

  /// The [focus]'s take.
  Take? get focusTake => switch (focus) {
        final id? => _doc.take(id),
        _ => null,
      };

  /// The take heard alone, in its own time ([editSyncOf]); null: the lanes say what is heard.
  String? get syncedTake => _syncedTake;
  String? _syncedTake;

  /// Whether the Audio tab edits [sync]: it is the time everything follows (one recording, or
  /// the focus picked). With more, the performance is spliced from them ([TakeSplice]).
  bool get editsSync => _doc.takes.length < 2 || _syncedTake != null;

  /// Seconds one recording fades into the next where a region sets none of its own.
  double get crossfade => _doc.crossfade ?? EditState.defaultCrossfade;

  /// Runs work that replaces a file the document saves (the recording, converted into scratch
  /// space and deleted with it) when nothing is reading it: [ProjectDocument] makes it its
  /// queue, so a save embedding the recording finishes first. At once without a document.
  Future<void> Function(Future<void> Function() job) inTurn = (job) => job();

  /// The project's file in CuraScript as a save would write it now ([ProjectFile.text]): set by
  /// the document that saves it ([ProjectDocument]); null without one, or with no score open.
  String? Function() fileText = () => null;

  /// The performance as played: its timeline, and the recordings' sound in it.
  ({ScoreTimeline timeline, List<PlayChunk> chunks})? _performance;

  ({ScoreTimeline timeline, List<PlayChunk> chunks}) get _performed => _performance ??= _perform(_sync);

  /// The performance as [timeline] and the sound are now, on syncs of its own that nothing
  /// edited later changes (video export's), with each recording's file by take id. With [take],
  /// that recording alone, heard whole in its own time (as when it is picked).
  ({ScoreTimeline timeline, List<PlayChunk> chunks, Map<String, String> files}) performedCopy({String? take}) {
    final own = take == null || take == _doc.focus ? null : _doc.takes.firstWhere((t) => t.id == take);
    final (:timeline, :chunks) = _perform(own == null ? _syncCopy() : _syncOf(own), whole: take);
    return (
      timeline: timeline,
      chunks: chunks,
      files: {for (final t in _doc.takes) if (audio.trackOf(t.id) case final track?) t.id: track.file},
    );
  }

  /// The takes, each with the anchors its sync has (a MIDI tempo map's made into anchors), the
  /// focus's as the state keeps them ([EditState.anchors]); as a page that can't read tempo maps
  /// plays them.
  EditState get syncsAsAnchors {
    final focus = _syncCopy();
    return _doc.copyWith(
      anchors: focus?.anchors ?? _doc.anchors,
      midi: null,
      takes: [for (final t in _doc.takes) t.copyWith(anchors: _syncOf(t).anchors, midi: null)],
    );
  }

  /// What [timeline] and the sound are with the focus's sync [sync]. A recording picked (or
  /// [whole]) is heard whole, in its own time; one alone, in its own time where its lane has
  /// regions; several, spliced by their lanes.
  ({ScoreTimeline timeline, List<PlayChunk> chunks}) _perform(SyncMap? sync, {String? whole}) {
    if (sync == null) return (timeline: _score!.timeline, chunks: const []);
    PlayChunk? all(String id) {
      final track = audio.trackOf(id);
      return track == null ? null : (take: id, from: 0, at: 0, end: track.length, fadeIn: 0, fadeOut: 0);
    }

    if ((whole ?? _syncedTake) case final id?) return (timeline: sync, chunks: [?all(id)]);
    final takes = _doc.takes;
    if (takes.isEmpty) return (timeline: sync, chunks: const []);
    final splice = TakeSplice(
      takes: [for (final t in takes) t.id == _doc.focus ? sync : _syncOf(t)],
      lanes: [for (final t in takes) t.regions],
      crossfade: crossfade,
    );
    final chunks = <PlayChunk>[
      for (final c in splice.chunks)
        if (audio.trackOf(takes[c.take].id) case final track?)
          (
            take: takes[c.take].id,
            from: c.from,
            at: c.at,
            end: math.min(c.at + c.length, c.at + track.length - c.from),
            fadeIn: c.fadeIn,
            fadeOut: c.fadeOut,
          ),
    ];
    return (timeline: takes.length == 1 ? sync : splice, chunks: chunks);
  }

  /// The focus's sync as it is now, on a map of its own.
  SyncMap? _syncCopy() => _sync == null ? null : _syncOf(Take('', '', anchors: _ownAnchors, leadIn: _sync!.leadIn, midi: _doc.midi));

  /// Take [take]'s sync, as its own.
  SyncMap _syncOf(Take take) {
    final sync = _sync!;
    return SyncMap(measureStarts: sync.measureStarts, defaultTempo: sync.defaultTempo, beats: sync.beats)
      ..load(take.midi?.anchors(start: take.leadIn, totalQuarters: sync.totalQuarters) ?? take.anchors, leadIn: take.leadIn);
  }

  /// The takes, their lanes or a sync changed: the performance is made again when next asked,
  /// and what plays follows it.
  void _performanceChanged() {
    _performance = null;
    _timelineStale = true;
    if (_score == null) return;
    // Tapping along changes the sync while it plays: what sounds starts again only if it moved.
    if (audio.setChunks(_performed.chunks) && playback.isPlaying && !playback._scrubbing) audio.play(playback.time.value);
  }

  /// Take [id]'s recording as the project keeps it: the one heard, or the one that couldn't be
  /// read ([AudioEngine.unreadOf]); null when it has none.
  ({String name, String path})? recordingOf(String id) {
    if (audio.trackOf(id) case final track?) return (name: track.name, path: track.file);
    if (audio.unreadOf(id) case final path?) return (name: fileNameOf(path), path: path);
    return null;
  }

  /// When the last sound ends (0 with none).
  double get soundEnd => _performed.chunks.fold(0.0, (end, c) => math.max(end, c.end));

  /// Loads the recording from [path] (dropped or picked) in place of the focus's, keeping its
  /// sync and lane, in turn ([inTurn]); with none yet, the score's first.
  ///
  /// A video's soundtrack becomes the track (and so what a project embeds).
  ///
  /// [daw] says Attacca took it from a DAW: it goes into the project's Attacca take if it has
  /// one (one a project, for now), marked so; else a file's recording leaves the take unmarked.
  /// [intoAttacca] puts a file's there all the same, unmarked (a DAW's mix recorded: an ordinary
  /// recording from then on).
  Future<void> loadAudio(String path, {TakeDaw? daw, bool intoAttacca = false}) => inTurn(() => _loadAudio(path, daw: daw, intoAttacca: intoAttacca));

  /// Adds the recording at [path] as another take of the score, in a lane of its own (empty:
  /// draw where it is heard) with a sync of its own (none yet: Align it), picked. Not an Undo
  /// step, like loading one. In turn ([inTurn]).
  Future<void> addRecording(String path) => inTurn(() async {
    if (_doc.focus == null) return _loadAudio(path);
    await _reading(() async => _addTake(await audio.read(path)));
  });

  Future<void> _addTake(AudioTrack track) async {
    final id = _newTakeId(), first = _doc.takes.isEmpty;
    await audio.put(id, track);
    if (_disposed) return; // (let go of: its window closed as it was read)
    // The first is heard throughout; another, nowhere until its lane says so.
    _everywhere((s) => s.adding(Take(id, stemOf(track.name), regions: first ? [Region(0, _sync!.totalQuarters)] : const [])));
    if (!first) editSyncOf(id);
    audio.focus = _doc.focus;
    _performanceChanged();
  }

  /// Adds [track] as another take of the score, as [addRecording] does with a file read.
  @visibleForTesting
  Future<void> debugAddTake(AudioTrack track) async {
    await _addTake(track);
    _edited();
  }

  /// Takes the focus's recording out of the project (Project Settings ▸ Project Info ▸ Remove),
  /// in turn ([inTurn]). Not an Undo step, like loading one.
  Future<void> removeAudio() => inTurn(() async {
    if (_doc.focus case final id?) await _removeTake(id);
  });

  /// Takes the recording of take [id] out of the project, with its lane, in turn ([inTurn]).
  /// See [removeAudio].
  Future<void> removeTake(String id) => inTurn(() => _removeTake(id));

  Future<void> _removeTake(String id) async {
    if (_doc.take(id) == null) return;
    playback.pause();
    if (_syncedTake == id) _syncedTake = null;
    if (id == _doc.focus) {
      if (_doc.takes.where((t) => t.id != id).firstOrNull case final next?) _focusOn(next.id);
    }
    // The focus removed last leaves its sync to the score, as one recording removed did.
    _everywhere((s) => s.removing(id));
    await audio.remove(id);
    if (_doc.takes.length < 2) _syncedTake = null;
    audio.focus = _doc.focus;
    _performanceChanged();
    _edited();
    notifyListeners();
  }

  /// The sync becomes [id]'s (no Undo step).
  void _focusOn(String id) {
    if (id == _doc.focus) return;
    _everywhere((s) => s.focusing(id));
    anchors._reset();
    _loadSync(_doc);
    audio.focus = id;
  }

  /// A recording picked (a click on its lane’s name): [id] heard alone and whole, in its own
  /// time, its sync edited in the Audio tab; again, the lanes once more. The playhead stays at
  /// the same place in the score ([ScoreTimelinePasses.carriedTo]). Not an Undo step. Only with
  /// two recordings or more.
  void editSyncOf(String id) {
    if (_sync == null || _doc.take(id) == null || _doc.takes.length < 2 || _gestures > 0) return;
    // On a copy: switching the focus loads another's anchors into the sync the timeline uses.
    final before = _perform(_syncCopy()).timeline, t = playback.time.value;
    if (_syncedTake == id) {
      _syncedTake = null;
    } else {
      _focusOn(id);
      _syncedTake = id;
    }
    _performanceChanged();
    playback._seekHere(before.carriedTo(timeline, t)); // (the same moment: a DAW driven isn't moved)
    notifyListeners();
  }

  /// The region selected in a recording's lane (an index into its take's regions); null: none.
  ({String take, int index})? get takeSelection {
    final selected = _takeSelected;
    if (selected == null || selected.index >= (_doc.take(selected.take)?.regions.length ?? 0)) return null;
    return selected;
  }

  ({String take, int index})? _takeSelected;

  void selectTakeRegion(String take, int? index) {
    _takeSelected = index == null ? null : (take: take, index: index);
    notifyListeners();
  }

  /// Delete in a recording's lane: the region selected goes (silence there): one Undo step.
  void removeTakeRegion() {
    final selected = takeSelection;
    if (selected == null) return;
    final regions = [..._doc.take(selected.take)!.regions]..removeAt(selected.index);
    _takeSelected = null;
    setTakeRegions(selected.take, regions);
  }

  /// Names take [id] [label]: one Undo step.
  void renameTake(String id, String label) {
    label = label.trim();
    final take = _doc.take(id);
    if (take == null || label.isEmpty || label == take.label) return;
    _doc = _doc.copyWith(takes: [for (final t in _doc.takes) t.id == id ? t.copyWith(label: label) : t]);
    _edited();
  }

  /// Gives take [id]'s lane [regions] (sorted, merged), the stretches they cover taken out of
  /// the other lanes: one Undo step.
  void setTakeRegions(String id, List<Region> regions) {
    if (_doc.take(id) == null) return;
    final c = Curation(const ['lane'])..setLane('lane', regions);
    final merged = c.lane('lane');
    c.dispose();
    _doc = _doc.withTakeRegions(id, merged);
    _performanceChanged();
    _edited();
  }

  /// The crossfade where a region sets none ([crossfade]), or with [region] (an index into take
  /// [id]'s lane) that region's at both its edges (null: the project's again): one Undo step.
  void setCrossfade(double? seconds, {String? id, int? region}) {
    final take = id == null ? null : _doc.take(id);
    if (take != null && region != null && region < take.regions.length) {
      final regions = [...take.regions];
      regions[region] = regions[region].withTransition(seconds);
      _doc = _doc.copyWith(takes: [for (final t in _doc.takes) t.id == id ? t.copyWith(regions: regions) : t]);
    } else {
      _doc = _doc.copyWith(crossfade: seconds);
    }
    _performanceChanged();
    _edited();
  }

  /// A take id no take has: `take-1`, `take-2`…
  String _newTakeId() {
    var n = 1;
    while (_doc.take('take-$n') != null) {
      n++;
    }
    return 'take-$n';
  }

  /// Changes the document and every state Undo keeps alike, so the change is no Undo step and
  /// Undo after it finds the takes as they are now.
  void _everywhere(EditState Function(EditState) change) {
    final now = change(_editState);
    _history.rewrite(now, change);
    if (_committed case final committed?) _committed = change(committed);
    _doc = now;
  }

  /// The sync follows [state]'s: the anchors set by hand, or its MIDI tempo map.
  void _loadSync(EditState state) => _sync!.load(
      state.midi?.anchors(start: state.leadIn, totalQuarters: _sync!.totalQuarters) ?? state.anchors,
      leadIn: state.leadIn);

  Future<void> _reading(Future<void> Function() job) async {
    playback.pause();
    _loadingAudio = true;
    notifyListeners();
    try {
      await job();
      if (_disposed) return; // the window closed as it was read: the engine let it go
      _edited();
      _tab = BottomTab.audio;
      viewport.requestFit();
    } finally {
      _loadingAudio = false;
      if (!_disposed) notifyListeners();
    }
  }


  Future<void> _loadAudio(String path, {TakeDaw? daw, bool intoAttacca = false}) =>
      _reading(() async => _putTrack(await audio.read(path), daw: daw, intoAttacca: intoAttacca));

  /// [track] loaded as [loadAudio] loads a file's, without reading one.
  @visibleForTesting
  Future<void> debugLoadTrack(AudioTrack track, {TakeDaw? daw, bool intoAttacca = false}) =>
      _reading(() => _putTrack(track, daw: daw, intoAttacca: intoAttacca));

  Future<void> _putTrack(AudioTrack track, {TakeDaw? daw, bool intoAttacca = false}) async {
    final into = daw == null && !intoAttacca ? _doc.focus : _doc.attaccaTake?.id ?? _doc.focus;
    if (into case final id?) {
      // In place of the focus's: a name still its file's follows the new file.
      final take = _doc.take(id)!;
      final before = audio.trackOf(id);
      await audio.put(id, track);
      if (_disposed) return; // (let go of: its window closed as it was read)
      final label = before == null || take.label == stemOf(before.name) ? stemOf(track.name) : take.label;
      _everywhere((s) => s.copyWith(takes: [for (final t in s.takes) t.id == id ? t.copyWith(label: label, daw: daw) : t]));
      _performanceChanged();
    } else {
      await _addTake(track);
      if (daw != null) _everywhere((s) => s.copyWith(takes: [for (final t in s.takes) t.id == s.focus ? t.copyWith(daw: daw) : t]));
    }
  }

  /// Loads the recordings of a project opened: the focus's at [focusPath], the others at
  /// [paths] (by take id). One that can't be read is reported and kept as it came, silent
  /// ([AudioEngine.keepUnread]): its take, its sync and its file stay in the project; the others
  /// still load.
  Future<String?> _loadTakes(String? focusPath, Map<String, String> paths) async {
    String? problem;
    Future<void> load(String id, String path) async {
      try {
        await audio.put(id, await audio.read(path));
      } catch (e) {
        audio.keepUnread(id, path);
        problem ??= 'Couldn’t load the recording.\n{error}'.fill({'error': describeError(e)});
      }
    }

    // A project saved before takes: its recording is its first, heard throughout.
    if (_doc.focus == null && focusPath != null) {
      _everywhere((s) => s.adding(Take(_newTakeId(), stemOf(fileNameOf(focusPath)), regions: [Region(0, _sync!.totalQuarters)])));
    }
    if (_doc.focus case final id? when focusPath != null) await load(id, focusPath);
    for (final t in _doc.takes) {
      if (_disposed) break; // (the window closed: the rest aren't read)
      if (t.id != _doc.focus && paths[t.id] != null) await load(t.id, paths[t.id]!);
    }
    if (_disposed) return null;
    // The Audio tab edits a recording heard, if any is.
    final silent = [for (final t in _doc.takes) if (audio.trackOf(t.id) == null) t.id];
    if (silent.contains(_doc.focus)) {
      if (_doc.takes.where((t) => !silent.contains(t.id)).firstOrNull case final next?) _focusOn(next.id);
    }
    audio.focus = _doc.focus;
    _performanceChanged();
    if (focusPath != null || paths.isNotEmpty) viewport.requestFit();
    return problem;
  }

  // MARK: Selection and Undo (both tabs)

  /// Nothing selected in either tab.
  void clearSelection() {
    if (lanes._selected.isEmpty &&
        lanes._lanes.isEmpty &&
        anchors._isEmpty &&
        images._selected == null &&
        spacers._selected == null &&
        extensions._selection.isEmpty &&
        automation._selected == null &&
        _takeSelected == null) {
      return;
    }
    _clearOtherSelections();
    notifyListeners();
  }

  /// Clears selections outside the kept domain (for clicks on lanes or anchors so Delete hits what was clicked).
  void clearOtherSelections({bool keepLanes = false, bool keepAnchors = false}) {
    if (_clearOtherSelections(keepLanes: keepLanes, keepAnchors: keepAnchors)) notifyListeners();
  }

  bool _clearOtherSelections({bool keepLanes = false, bool keepAnchors = false}) {
    final changed = _takeSelected != null ||
        automation._selected != null ||
        images._selected != null ||
        spacers._selected != null ||
        extensions._selection.isNotEmpty ||
        (!keepLanes && (lanes._selected.isNotEmpty || lanes._lanes.isNotEmpty)) ||
        (!keepAnchors && !anchors._isEmpty);
    if (!changed) return false;
    _takeSelected = null;
    automation._clearSelection();
    images._deselect();
    spacers._selected = null;
    extensions._selection.clear();
    if (!keepLanes) lanes._clear();
    if (!keepAnchors) anchors._deselect();
    return true;
  }

  // One history for the whole document: every edit a project saves ([EditState]). After
  // every change the document's state is compared with the last one recorded; a difference
  // is one Undo step. A gesture (a drag) records only when it ends.

  final _history = EditHistory();

  /// The state as of the last Undo step (what Undo returns to from the next edit).
  EditState? _committed;
  int _gestures = 0;
  bool _restoring = false;

  EditState get _editState => _doc.copyWith(
        lanes: _curation!.lanes,
        transition: _curation!.transition,
        anchors: _ownAnchors,
        leadIn: _sync!.leadIn,
        captionFont: captions._font,
      );

  /// How many steps Undo can go back.
  int get undoLimit => _history.limit;
  set undoLimit(int value) {
    if (value == _history.limit) return;
    _history.limit = value;
    notifyListeners();
  }

  bool get canUndo => _history.canUndo;
  bool get canRedo => _history.canRedo;

  /// Starts a gesture (a drag): everything it changes becomes one Undo step at [endEdit].
  void beginEdit() {
    _gestures++;
    _holdBarRow();
  }

  /// Ends a gesture: merges what it left overlapping, and records it.
  void endEdit() {
    if (_gestures == 0 || _disposed) return;
    _gestures--;
    _curation?.normalize();
    _holdBarRow();
    if (_record()) notifyListeners();
    if (_gestures == 0) _gesturesOver();
  }

  /// Aborts the gesture under way and puts back the last recorded state without adding an Undo step.
  void cancelEdit() {
    if (_gestures == 0 || _disposed) return;
    _gestures--;
    _holdBarRow();
    if (_gestures == 0) {
      if (_committed case final committed? when _score != null) _restore(committed);
      _gesturesOver();
    }
  }

  /// Done once no gesture lasts (at once where none does): what waited for something (a script
  /// that heard the recording) is done between the user's gestures, never inside one, where
  /// it would be undone by the gesture's next move and folded into its Undo step.
  Future<void> betweenGestures() => _betweenGestures();

  Future<void> _betweenGestures() async {
    while (_gestures > 0 && !_disposed) {
      await (_noGesture ??= Completer<void>()).future;
    }
  }

  Completer<void>? _noGesture;

  void _gesturesOver() {
    _noGesture?.complete();
    _noGesture = null;
  }

  /// The bar numbers' row keeps its rises while a gesture lasts ([CuratedScene.holdBarRow]),
  /// as [overflowing] keeps its answer, and catches up in the next frame once it ends.
  void _holdBarRow() {
    final scene = _scene, hold = _gestures > 0 || _staffSpaceChanged;
    if (scene == null || scene.holdBarRow == hold) return;
    scene.holdBarRow = hold;
    _rowsScene?.holdBarRow = hold;
    if (!hold) playback._markDirty();
  }

  /// Records an Undo step if the document changed since the last (not inside a gesture);
  /// whether it did.
  bool _record() {
    if (_restoring || _gestures > 0 || _score == null) return false;
    final now = _editState, before = _committed;
    if (before == null || now == before) return false;
    _history.record(before);
    _committed = now;
    if (Zone.current[_stepsKey] case final List<int> steps) steps[0]++;
    return true;
  }

  static final _stepsKey = Object();

  /// [work] done, the Undo steps it records counted into [steps] (its first): those recorded
  /// after its awaits too, never the user's own meanwhile (a drag ending, an edit while it
  /// waits), which aren't done in its zone. Cura's, so that a prompt's steps are told from them.
  static T countingSteps<T>(List<int> steps, T Function() work) => runZoned(work, zoneValues: {_stepsKey: steps});

  /// Where Undo stands now, for [joinSteps]; its [HistoryMark.recorded] counts every step.
  HistoryMark get historyMark => _history.mark;

  /// The steps recorded since [from] made one Undo step (Cura's, a prompt's), unless Undo moved
  /// otherwise meanwhile.
  void joinSteps(HistoryMark from) {
    if (!_disposed && _history.join(from)) notifyListeners(); // (a run let go as its tab closed)
  }

  /// [json] in place of what [module] holds, as [ProjectModules.toJson] gives it ([applyModules]).
  Future<String?> applyModule(ProjectModule module, Object? json, {bool Function()? cancelled}) =>
      applyModules({module: json}, cancelled: cancelled);

  /// Each module's JSON in place of what it holds, as [ProjectModules.toJson] gives it (null: as a
  /// project without the module has it): put in place once no gesture lasts, all or nothing, one
  /// Undo step; null when done (or it changed nothing), else what is wrong with it, in English.
  /// For modules of the project's edits alone: none with files of its own (fonts, images,
  /// packages), nor the PDF's layout, the view or the script. Each module's JSON is made from it
  /// as it is when this is called: what the user's gesture changes as it waits stays theirs,
  /// field by field; a field both changed is refused ("not now").
  Future<String?> applyModules(Map<ProjectModule, Object?> modules, {bool Function()? cancelled}) async {
    Map<String, Object?> held() => ProjectModules.toJson(projectState, [...modules.keys]);
    final seen = _gestures > 0 && _score != null ? held() : null;
    await _betweenGestures();
    if (cancelled?.call() ?? false) return 'cancelled';
    final score = _score;
    if (score == null || _disposed) return 'No score is open.';
    final put = {...modules};
    if (seen != null) {
      final after = held();
      for (final MapEntry(key: module, value: json) in modules.entries) {
        if ((seen[module.id], after[module.id], json) case (final Map<String, Object?> before, final Map<String, Object?> now, final Map<String, Object?> mine)
            when !_sameJson(before, now)) {
          final merged = <String, Object?>{};
          for (final key in {...before.keys, ...mine.keys, ...now.keys}) {
            final ours = _sameJson(mine[key], before[key]) || _sameJson(mine[key], now[key]);
            if (!ours && !_sameJson(now[key], before[key])) return 'not now: the user changed $key meanwhile: read it again';
            final take = ours ? now : mine;
            if (take.containsKey(key)) merged[key] = take[key];
          }
          put[module] = merged;
        }
      }
    }
    // A motion given in part where the project has none of its own: the rest as it is now (the
    // user's default), as Project Settings ▸ Animation changes one value, not the house style's.
    if (put[ProjectModules.display] case final Map<String, Object?> display when display['motion'] is Map && _doc.motion == null) {
      put[ProjectModules.display] = {...display, 'motion': {...motion.toJson(), ...display['motion'] as Map}};
    }
    final committed = _committed, now = _editState;
    final EditState next;
    try {
      var state = projectState.copyWith(edits: now);
      for (final m in ProjectModules.all) {
        if (put.containsKey(m)) state = m.read(JsonReader(put[m], m.id), state, (_, {required limit}) => null);
      }
      // What Undo's states always have, as a project opened without them has it ([_install]): a
      // transition left out the default; lanes left out the lanes as they are.
      var read = state.edits;
      if (read.transition == null) read = read.copyWith(transition: defaultTransition);
      if (read.lanes == null) read = read.copyWith(lanes: now.lanes);
      // An extension's own data (captions, chapters, keys) as its project.load takes it, as the
      // project opening does ([checkedExtensionData]): what it refuses refused here, not as the
      // project next opens.
      if (put.keys.any(ProjectModules.ownData.containsValue)) {
        try {
          read = checkedExtensionData(state.copyWith(edits: read)).edits;
        } on FormatException catch (e) {
          return e.message.replaceFirst('The project is damaged: ', '');
        }
      }
      next = _fitted(read, score);
    } on FormatException catch (e) {
      return e.message;
    }
    if (next == now) return null;
    // Restored as Undo restores, then recorded as one step from where Undo stood; what the user
    // selected kept (Undo's clears it): the lanes' as they are (what the write took away left
    // out, [LaneEditing.selection]), the anchors' and a view's by index where it didn't write them.
    final regions = lanes._selected, named = lanes._lanes;
    final picked = anchors._selected, tempo = anchors._selectedTempo, view = automation._selected;
    beginEdit();
    try {
      _restore(next);
      _committed = committed;
      lanes
        .._selected = regions
        .._lanes = named;
      if (!put.containsKey(ProjectModules.sync)) {
        anchors
          .._selected = picked
          .._selectedTempo = tempo;
      }
      if (!put.containsKey(ProjectModules.automation)) automation._selected = view;
    } finally {
      endEdit();
    }
    return null;
  }

  /// Whether JSON's values [a] and [b] are the same, fields in any order.
  static bool _sameJson(Object? a, Object? b) => switch ((a, b)) {
        (final Map x, final Map y) => x.length == y.length && x.keys.every((k) => y.containsKey(k) && _sameJson(x[k], y[k])),
        (final List x, final List y) => x.length == y.length && Iterable.generate(x.length).every((i) => _sameJson(x[i], y[i])),
        _ => a == b,
      };

  // Nothing open (⌘Z on the start screen) has no state to step from.
  void undo() {
    if (_score != null && _gestures == 0) _restore(_history.undo(_editState));
  }

  void redo() {
    if (_score != null && _gestures == 0) _restore(_history.redo(_editState));
  }

  void _restore(EditState? state) {
    if (state == null || _score == null) return;
    _restoring = true;
    try {
      final engraved = _wanted, before = _doc;
      _doc = state;
      if (_wanted != engraved) unawaited(_reengrave());
      _joinLanes(); // before the lanes, which fit it
      _curation!.load(state.lanes!, transition: state.transition!); // Undo's states have both
      _curation!.setSplit(_splitCounts);
      _loadSync(state);
      _performanceChanged(); // the lanes too
      images._restore();
      captions._restore(state.captionFont);
      _applyExtensions();
      extensions._restored(before, state);
      _previewSections = null; // a bracket's drag ends with an edit or none: not under Undo
      _showSettings();
    } finally {
      _restoring = false;
    }
    _committed = state;
    lanes._clear();
    anchors._deselect();
    automation._clearSelection();
    _edited();
    automation._followTime();
  }

  // MARK: Projects

  /// Increases with every change that a project saves (not with playback, zoom or selection).
  final editRevision = ValueNotifier<int>(0);

  /// Something a project saves changed: counts it, repaints, records an Undo step (see
  /// [_record]) and tells the listeners. Without [notify] (a model telling its own listeners,
  /// at every move of a drag) they are told only of a step recorded.
  void _edited({bool notify = true}) {
    editRevision.value++;
    _followRows(); // (the look, or the View lane's first MIDI View)
    playback._markDirty();
    if (_record() || notify) notifyListeners();
  }

  void _curationEdited() => _edited(notify: false);

  /// Every edit made in the app, and the view: what a project stores next to the source score.
  ProjectState get projectState => ProjectState(
        edits: isScoreOrder ? _editState.copyWith(partOrder: const []) : _editState,
        images: images._kept,
        view: ViewState(
          staffSpace: _staffSpace,
          grid: anchors.grid,
          snapTapsToOnsets: anchors.snapToOnsets,
          time: playback.time.value,
        ),
        foreign: _foreign,
        packages: extensions._carried,
        dataVersions: extensions._savedVersions,
        script: lanes._script,
        text: _text,
        pdf: _score?.pdf?.layout,
        lilypond: _lilypond,
        kind: _kind,
      );

  /// What the open project holds that this version can't read but keeps ([ProjectState.foreign]).
  Map<String, ForeignModule> get foreign => _foreign;
  Map<String, ForeignModule> _foreign = const {};

  /// The project's file in CuraScript as the user last had it ([ProjectState.text]): as read, or
  /// as applied in the Script panel.
  String? _text;

  bool _disposed = false;
  bool get isDisposed => _disposed;

  @override
  void dispose() {
    daw.stop();
    stems._reset();
    _disposed = true;
    _loadStage.dispose();
    _engravings.cancel(); // an engraving still running finds nothing to update
    _lilyPondCancel?.cancel();
    _lilyPondCancel = null;
    playback._dispose();
    _dropRows();
    _scene?.dispose();
    _score?.pdf?.dispose();
    _pdfPages?.close();
    _curation?.dispose();
    _sync?.dispose();
    unawaited(audio.close()); // (a recording still being read is let go of once it is)
    editRevision.dispose();
    text.unapplied.dispose();
    automation._dispose();
    engravingFailure.dispose();
    viewport.dispose();
    super.dispose();
  }
}
