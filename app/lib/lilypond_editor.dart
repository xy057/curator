import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals, mapEquals;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';
import 'package:score_engine/score_engine.dart';

import 'app_colors.dart';
import 'app_icons.dart';
import 'code_view.dart';
import 'cura_code.dart';
import 'dialog_kit.dart';
import 'downloader.dart';
import 'error_text.dart';
import 'key_bindings.dart' show KeyCommand;
import 'l10n/l10n.dart';
import 'lilypond.dart';
import 'lilypond_cura.dart';
import 'lilypond_dialog.dart';
import 'lilypond_language.dart';
import 'menu_kit.dart';
import 'project_state.dart' show LilyPondProject;
import 'remote_ai.dart';
import 'ui_kit.dart';

/// What the LilyPond editor gives back: the score as edited, LilyPond's engraving of it, and
/// which of the file's scores is the one (its place in the file: 0 the first, or the only one).
typedef LilyPondEdit = ({LilySource source, LilyPondRun run, int score});

/// A LilyPond score's source in an editor of its own, over the window: its files (the main one
/// and those it includes) as code, highlighted, what can be typed offered as it is; under them the
/// score as LilyPond last engraved it (a click on something drawn goes to where it is written, and
/// what the caret's line wrote is marked), and what LilyPond said was wrong (a click goes there).
/// Engrave (⌘R) engraves it again. Done gives back the source with its engraving, engraving it
/// first when it changed since (and staying, its errors shown, when LilyPond found any); null when
/// nothing changed. [run]: an engraving of [source] made already, shown as it opens ([outdated]:
/// made by an older Curator, so Done engraves it again). Of a file of several scores, the one at
/// [score] is shown, another chosen above the code. Written for an older LilyPond, Update Syntax
/// updates it with LilyPond's convert-ly. [changed]: the source or its engraving isn't the
/// project's (updated so already, [notes] what convert-ly said of it; or engraved again), so Done
/// gives it back unchanged too. Its text is set
/// and drawn in [textFont] (see [LilyPond.textFontFor]). Without LilyPond, Engrave asks for it,
/// [downloadHub] opening Settings ▸ Download Hub over the editor. With [cura], Cura works on the
/// source beside it, never engraving it.
Future<LilyPondEdit?> showLilyPondEditor(BuildContext context, LilySource source,
        {LilyPondRun? run,
        int score = 0,
        bool outdated = false,
        bool changed = false,
        List<LilyProblem> notes = const [],
        String textFont = TextFonts.academico,
        required VoidCallback downloadHub,
        CuraCodeRun? cura}) =>
    Navigator.of(context, rootNavigator: true).push<LilyPondEdit>(PageRouteBuilder(
      opaque: true,
      transitionDuration: motion(context, 200),
      reverseTransitionDuration: motion(context, 160),
      pageBuilder: (_, _, _) =>
          LilyPondEditor(
              source: source,
              run: run,
              score: score,
              outdated: outdated,
              changed: changed,
              notes: notes,
              textFont: textFont,
              downloadHub: downloadHub,
              cura: cura),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic), child: child),
    ));

class LilyPondEditor extends StatefulWidget {
  const LilyPondEditor(
      {super.key,
      required this.source,
      this.run,
      this.score = 0,
      this.outdated = false,
      this.changed = false,
      this.notes = const [],
      this.textFont = TextFonts.academico,
      required this.downloadHub,
      this.cura});
  final LilySource source;
  final LilyPondRun? run;
  final int score;
  final bool outdated, changed;
  final List<LilyProblem> notes;
  final String textFont;
  final VoidCallback downloadHub;

  /// Cura's conversation over the source, in a panel at the right; null: none (AI hidden).
  final CuraCodeRun? cura;

  @override
  State<LilyPondEditor> createState() => _LilyPondEditorState();
}

class _LilyPondEditorState extends State<LilyPondEditor> with DiscardGuard<LilyPondEditor> {
  LilySource get _source => widget.source;

  /// The score's files by their path under its root, the main one first.
  late final List<String> _paths = [_source.path, ...(_source.files.keys.toList()..sort())];
  late final Map<String, CodeLineEditingController> _code = {
    for (final p in _paths) p: lilyPondCode(p == _source.path ? _source.text : utf8.decode(_source.files[p]!, allowMalformed: true)),
  };

  /// Each file's text as it opened.
  late final Map<String, String> _opened = _texts();
  late String _shown = _paths.first;

  /// The latest engraving, what it engraved, and its drawing (once read): of a file of several
  /// scores, the one at [_score].
  LilyPondRun? _run;
  late int _score = widget.score;
  Map<String, String>? _runTexts;
  LilyPondDrawing? _drawing;

  /// Why the latest engraving couldn't be read (LilyPond drew something Curator doesn't know).
  String? _unreadable;

  /// The engraving under way.
  DownloadCancel? _engraving;

  /// Whether convert-ly is updating the syntax ([_updateSyntax]): the files kept as they are
  /// meanwhile (not typed in, undone or changed by Cura), each to take what it gives; what it
  /// said, until the score is engraved again.
  bool _updating = false;
  late List<LilyProblem> _notes = widget.notes;

  /// The files written for an older LilyPond, each with the version ([LilyPond.olderIn]): known
  /// until a file changes.
  Map<String, String> get _older => _olderKnown ??= LilyPond.olderIn(_texts(), _source.path);
  Map<String, String>? _olderKnown;

  final _editorFocus = FocusNode(debugLabel: 'LilyPond code');
  final _hScroll = ScrollController(), _vScroll = ScrollController();

  /// Where what the caret's line wrote is drawn (engraving units).
  final _marked = ValueNotifier<List<Rect>>(const []);

  /// The preview's size (height when stacked, width when side-by-side) and zoom factor.
  double _previewHeight = 220;
  double _previewWidth = 440;
  double _zoom = 1.0;
  bool _sideBySide = false;
  bool _showFiles = false;

  /// Optional debounced live auto-engrave (only while LilyPond is installed and not updating syntax).
  bool _autoEngrave = false;
  Timer? _autoTimer;
  bool _curaEditing = false;
  bool _userEditedSinceEngrave = false;

  /// Whether Cura is allowed to run Engrave to verify edits (only allowed when [curaLilyPondIsSafe]).
  bool _curaCanEngrave = false;

  late final _prompts = LilyPondPrompts(() => [for (final c in _code.values) c.text].join('\n'));

  @override
  void initState() {
    super.initState();
    _showFiles = _paths.length > 1;
    for (final c in _code.values) {
      c.addListener(_codeChanged);
    }
    if (widget.cura case final cura?) {
      cura
        ..attach(_site)
        ..addListener(_curaFollowed);
      unawaited(_LilyPondSite.load());
    }
    if (widget.run case final run?) {
      _run = run;
      if (!widget.outdated) _runTexts = _opened; // (else stale: Done engraves it again)
      _drawn = run.book.scores;
      _drawnWhole = !run.kept;
      if (run.engraved) _read(run);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editorFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    widget.cura
      ?..removeListener(_curaFollowed)
      ..detach(_site);
    _engraving?.cancel();
    for (final f in _findControllers.values) {
      f.dispose();
    }
    for (final c in _code.values) {
      c
        ..removeListener(_codeChanged)
        ..dispose();
    }
    _drawing?.dispose();
    _editorFocus.dispose();
    _hScroll.dispose();
    _vScroll.dispose();
    _marked.dispose();
    super.dispose();
  }

  Map<String, String> _texts() => {for (final MapEntry(:key, :value) in _code.entries) key: value.text};

  bool get _edited => !mapEquals(_texts(), _opened);

  /// Whether another score of the file is chosen than the one it opened on.
  bool get _rechosen => _score != widget.score;

  @override
  bool get losesWork => _edited || _rechosen;

  @override
  String get discardContent => 'The score stays as it was.'.tr;

  /// Whether the source changed since it was last engraved (or never was).
  bool get _stale => _runTexts == null || !mapEquals(_texts(), _runTexts);

  /// The source as it is now: a file not edited as it came, byte for byte.
  LilySource _current() => LilySource(
        name: _source.name,
        text: _code[_source.path]!.text,
        folder: _source.folder,
        origin: _source.origin,
        files: {
          for (final p in _paths.skip(1))
            p: _opened.containsKey(p) && _code[p]!.text == _opened[p] && _source.files.containsKey(p)
                ? _source.files[p]!
                : utf8.encode(_code[p]!.text),
        },
      );

  Map<String, String>? _lastAutoTexts;

  void _scheduleAutoEngrave() {
    if (!_autoEngrave || !LilyPond.installed || _updating || !_stale) return;
    _autoTimer?.cancel();
    _autoTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted && _autoEngrave && _stale && _engraving == null && !_updating) unawaited(_engrave());
    });
  }

  /// A file's text or caret moved: the page shows it (Undo, Redo, the file's edited dot, the
  /// caret's notes marked). The editor tells this when it takes a file's controller too, as it is
  /// built: then after that frame.
  void _codeChanged() {
    _olderKnown = null;
    final nowTexts = _texts();
    if (!mapEquals(nowTexts, _lastAutoTexts)) {
      _lastAutoTexts = nowTexts;
      if (!_curaEditing) {
        _userEditedSinceEngrave = true;
        _scheduleAutoEngrave();
      }
    }
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) return _showChange();
    if (_changePending) return;
    _changePending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _showChange());
  }

  bool _changePending = false;

  void _showChange() {
    _changePending = false;
    if (!mounted) return;
    _markCaretLine();
    setState(() {});
  }

  // MARK: Engraving

  /// Engraves the source as it is now (where LilyPond isn't here, it is asked for: see
  /// [engraveWithLilyPond]); its problems shown, its drawing once read. Not while Update Syntax is
  /// at work (⌘R): it engraves what it gives. The score chosen of a file's several (meanwhile too)
  /// stays chosen where the scores moved ([followLilyPondScore]), an engraving that failed between
  /// passed over; [_lost] where which it is can't be told.
  Future<void> _engrave({bool safeOnly = false}) async {
    _autoTimer?.cancel();
    if (_engraving != null || _updating) return;
    final source = _current(), texts = _texts();
    _userEditedSinceEngrave = false;
    LilyPondRun run;
    if (!LilyPond.installed) {
      final got = await engraveWithLilyPond(context, source, textFont: widget.textFont, downloadHub: widget.downloadHub)
          .then<LilyPondRun?>((r) => r,
          onError: (Object e) => LilyPondRun(problems: [LilyProblem(describeError(e), error: true)]));
      if (got == null || !mounted) return;
      run = got;
    } else {
      final got = await _engraveHere(source);
      if (got == null || !mounted) return;
      run = got;
    }
    final scores = run.book.scores;
    var before = _drawn, whole = _drawnWhole;
    if (!whole && scores.length > 1 && followLilyPondScore(before, scores, _score, whole: false) == null) {
      // The project's kept score alone, as the editor opened on it, its name not telling which of
      // several it is: the file's scores as it opened tell it, as each engraving's tell the next's
      // (the text as it opened: these; else engraved as it was, a score added before it, say).
      final opened = mapEquals(texts, _opened)
          ? run
          : (LilyPond.installed && (!safeOnly || curaLilyPondIsSafe(_opened)) ? await _engraveHere(_source) : null);
      if (!mounted) return;
      if (opened != null && opened.book.scores.isNotEmpty) (before, whole) = (opened.book.scores, true);
    }
    setState(() {
      _run = run;
      _runTexts = texts;
      _unreadable = null;
      _notes = const [];
      if (scores.isNotEmpty) {
        final followed = followLilyPondScore(before, scores, _score, whole: whole);
        _lost = scores.length > 1 && (_lost || followed == null);
        _score = followed ?? _score;
        _drawn = scores;
        _drawnWhole = true;
      }
    });
    if (run.engraved) await _read(run);
    // If user edits arrived while this engraving was running, schedule a follow-up auto-engrave.
    if (mounted && _autoEngrave && _userEditedSinceEngrave && _stale && _engraving == null && !_updating) _scheduleAutoEngrave();
  }

  /// [source] engraved by LilyPond here, Cancel stopping it ([_engraving]): what LilyPond said where
  /// it failed; null where cancelled.
  Future<LilyPondRun?> _engraveHere(LilySource source) async {
    final cancel = _engraving = DownloadCancel();
    setState(() {});
    LilyPondRun run;
    try {
      run = await LilyPond.engrave(source, textFont: widget.textFont, cancel: cancel);
    } on DownloadException {
      return null; // cancelled
    } on Object catch (e) {
      run = LilyPondRun(problems: [LilyProblem(describeError(e), error: true)]);
    } finally {
      if (_engraving == cancel) _engraving = null;
      if (mounted) setState(() {});
    }
    return cancel.cancelled ? null : run;
  }

  /// The scores of the latest engraving that drew any, [_score] one of them: from which the score
  /// chosen is followed to the next's ([_engrave]).
  List<LilyPondEntry> _drawn = const [];

  /// Whether [_drawn] is every score of the file (not a project's kept one alone, as the editor
  /// opened it).
  bool _drawnWhole = true;

  /// Whether which score was chosen couldn't be told at an engraving ([_engrave]), and none has
  /// been chosen in the Score menu since (nor has the file but one now).
  bool _lost = false;

  /// [run]'s engraving read (on another isolate) and drawn, in place of the one before: the score
  /// chosen, or the first where the file no longer has it; why not where it can't be. Read again
  /// meanwhile (another chosen), the latest is drawn.
  Future<void> _read(LilyPondRun run) => _reading = _readNow(run);

  /// The latest reading ([_read]), which Done waits for.
  Future<void>? _reading;

  Future<void> _readNow(LilyPondRun run) async {
    final picked = run.score(_score);
    if (picked == null) return;
    _score = picked.index;
    final read = ++_reads;
    bool current() => mounted && run == _run && read == _reads;
    try {
      final score = await LilyPond.readScore(picked.svg, picked.data);
      if (!current()) return;
      setState(() {
        _unreadable = null;
        _drawing?.dispose();
        _drawing = LilyPondDrawing(score, textFontFamily: TextFonts.familyOf(widget.textFont));
      });
      _markCaretLine();
    } on Object catch (e) {
      // not the score before it drawn in its place
      if (current()) {
        setState(() {
          _unreadable = describeError(e);
          _drawing?.dispose();
          _drawing = null;
        });
      }
    }
  }

  int _reads = 0;

  /// Update Syntax: the files written for an older LilyPond updated to this one's by its convert-ly
  /// ([LilyPond.convert]), each a step of its file's Undo, none of them changed meanwhile (one
  /// typed in would drop its conversion while the main file's went in, and an included file with
  /// no \version of its own then took the new one, never offered again); then engraved, what
  /// convert-ly said listed with what LilyPond says.
  Future<void> _updateSyntax() async {
    if (_updating || _engraving != null) return;
    final before = _texts();
    setState(() => _updating = true);
    ({Map<String, String> texts, List<LilyProblem> problems}) done;
    try {
      done = await LilyPond.convert(before, _source.path);
    } on Object catch (e) {
      done = (texts: const {}, problems: [LilyProblem(describeError(e), error: true)]);
    } finally {
      if (mounted) setState(() => _updating = false);
    }
    if (!mounted) return;
    for (final MapEntry(key: path, value: text) in done.texts.entries) {
      if (_code[path] case final c? when c.text == before[path]) putText(c, text);
    }
    await _engrave();
    if (mounted) setState(() => _notes = done.problems);
  }

  /// Where in [path] what convert-ly couldn't convert ([note]) is first written: its line (from 1)
  /// and column (from 0); the file's top where it doesn't say.
  ({int line, int column}) _whereNoted(String path, String note) {
    final term = RegExp(r'^Not smart enough to convert (.+?)\.(?:\s|$)').firstMatch(note)?[1];
    final text = _code[path]?.text ?? '';
    final at = term == null ? -1 : text.indexOf(term);
    if (at < 0) return (line: 1, column: 0);
    final before = text.substring(0, at);
    return (line: '\n'.allMatches(before).length + 1, column: at - (before.lastIndexOf('\n') + 1));
  }

  /// Shows the score at [index] of the file's, which Done keeps.
  void _choose(int index) {
    if (_run == null) return;
    if (index == _score) return setState(() => _lost = false);
    setState(() {
      _score = index;
      _lost = false;
    });
    unawaited(_read(_run!));
  }

  // MARK: Going to the source

  /// Shows file [path] (one of the score's; another, LilyPond's own, stays unseen) with the caret
  /// on [line] (from 1) at [offset] (characters from its start).
  void _goTo(String? path, int line, int offset) {
    final file = path ?? _shown;
    final c = _code[file];
    if (c == null) return;
    setState(() => _shown = file);
    final index = (line - 1).clamp(0, c.codeLines.length - 1);
    c.selection = CodeLineSelection.collapsed(index: index, offset: offset.clamp(0, c.codeLines[index].length));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      c.makeCursorCenterIfInvisible();
      _editorFocus.requestFocus();
    });
  }

  /// Marks what the caret's line wrote in the preview, and brings the first of it into view.
  void _markCaretLine() {
    final drawing = _drawing, c = _code[_shown]!;
    if (drawing == null) return;
    final line = c.selection.extentIndex + 1;
    final rects = drawing.score.linksOnLine(_shown, line);
    if (listEquals(rects, _marked.value)) return;
    _marked.value = rects;
    if (rects.isEmpty || !_hScroll.hasClients) return;
    final extent = _extent(drawing);
    final x = (rects.first.left - extent.left) * _scale, view = _hScroll.position.viewportDimension;
    if (x < _hScroll.offset || x > _hScroll.offset + view - 40) {
      _hScroll.animateTo((x - view / 3).clamp(0, _hScroll.position.maxScrollExtent),
          duration: motion(context, 240), curve: Curves.easeOutCubic);
    }
  }

  // MARK: Leaving

  Future<void> _done() async {
    if (left || !await _curaMayClose()) return;
    // What it takes is the text as it is now: Cura's run stops (its errors may keep it open after).
    if (widget.cura case final cura? when cura.busy) cura.stop();
    if (!_edited && !_rechosen && !widget.outdated && !widget.changed && (widget.run?.engraved ?? false)) return leave();
    final asked = questionsAsked;
    if (_stale) {
      await _engrave();
      // Cancel's question put meanwhile (or quitting's, the same), or left: its answer decides
      // (Done again takes it).
      if (!undisturbed(asked)) return;
      // Engraved just now: its errors are seen before it is taken (Done again takes it).
      if (_stale || (_run?.problems.any((p) => p.error) ?? false)) return;
    }
    // Its drawing read (⌘R's may still be): one Curator can't read isn't taken, why shown instead
    // (only staves are read: chord names alone, say).
    await _reading;
    if (!undisturbed(asked) || _unreadable != null) return;
    // Which score of the file to keep couldn't be told at its latest engraving, now or by ⌘R
    // before: one is chosen in the Score menu first, as the problem list says.
    if (_lost) return;
    final run = _run;
    if (run == null || !run.engraved) return; // LilyPond's errors say why
    leave((source: _current(), run: run, score: _score));
  }

  @override
  void discard() {
    _autoTimer?.cancel();
    _engraving?.cancel();
    super.discard();
  }

  Future<void> _cancel() async {
    _autoTimer?.cancel();
    if (left || !await _curaMayClose()) return;
    if (!losesWork) return discard();
    if (await askToDiscard() && mounted) {
      discard();
    } else if (mounted && !left) {
      _editorFocus.requestFocus();
    }
  }

  // MARK: Cura

  /// Cura's run asked to stop first, while there is one: it goes on until the editor leaves, or Done
  /// begins.
  Future<bool> _curaMayClose() async => await widget.cura?.mayClose() ?? true;

  /// Leaving (Done, Discard, quitting's too) stops Cura's run under way: what it changed after would
  /// be lost.
  @override
  void leave([Object? result]) {
    if (widget.cura case final cura? when cura.busy) cura.stop();
    super.leave(result);
  }

  late final _site = _LilyPondSite(this);

  /// Cura's panel shown.
  bool _curaShown = false;

  /// The line (from 0) Cura last changed each file at, to show it there.
  final _curaChanged = <String, int>{};

  /// [text] in [path]'s place, as the guard lets it ([curaLilyPondGuard]): one step of the
  /// file's Undo; creates new `.ily`/`.ly` files when asked; null when done, else why not.
  String? _curaPut(String path, String? text) {
    if (_updating) return 'not while Update Syntax updates the score’s files: change $path once it is done';
    final existing = _code[path];
    if (text == null) return '$path stays: removing score files is the user’s';
    if (existing == null) {
      if (!LilyPondProject.isPath(path) || (!path.endsWith('.ily') && !path.endsWith('.ly')) || _pathReserved(path)) {
        return '$path is not a valid LilyPond file path (.ily or .ly)';
      }
      if (_pathCollision(path) != null) return '$path collides with an existing file or folder in this score';
      if (_paths.length >= LilyPondProject.maxFiles) return 'the score already has the maximum number of files';
      final others = _texts();
      if (curaLilyPondGuard('', text, path: path, files: {..._paths, path}, others: others) case final refused?) return refused;
      final c = lilyPondCode(text)..addListener(_codeChanged);
      setState(() {
        _paths.add(path);
        _code[path] = c;
        _showFiles = true;
      });
      _olderKnown = null;
      _curaChanged[path] = 0;
      return null;
    }
    final others = {for (final p in _paths) if (p != path) p: codeText(_code[p]!)};
    if (curaLilyPondGuard(codeText(existing), text, path: path, files: {..._paths}, others: others) case final refused?) return refused;
    _curaEditing = true;
    try {
      _curaChanged[path] = putText(existing, text) ?? _curaChanged[path] ?? 0;
    } finally {
      _curaEditing = false;
    }
    return null;
  }

  /// Invoked by Cura's `run` tool when the user enabled auto-check and the score passes
  /// [curaLilyPondIsSafe]. Returns null once engraved, else why not.
  Future<String?> _engraveFromCura() async {
    if (!_curaCanEngrave) return 'LilyPond engraves only as the user chooses Engrave (or turns on Cura Verify for safe scores)';
    if (!LilyPond.installed) return 'LilyPond is not installed';
    if (_updating) return 'Update Syntax is currently running';
    if (_engraving != null) return 'an engraving is already running';
    if (!curaLilyPondIsSafe(_texts())) {
      if (mounted) setState(() => _curaCanEngrave = false);
      return 'the score now contains custom Scheme or external file commands outside the safe subset, so engraving is the user’s';
    }
    await _engrave(safeOnly: true);
    if (_stale) return 'engraving was cancelled or did not finish for the current text';
    return null;
  }

  // MARK: Included file management

  Future<void> _addFile() async {
    if (_paths.length >= LilyPondProject.maxFiles) return;
    final name = await _askFileName(title: 'New File'.tr, initial: 'part.ily');
    if (name == null || !mounted) return;
    final c = lilyPondCode('')..addListener(_codeChanged);
    setState(() {
      _paths.add(name);
      _code[name] = c;
      _shown = name;
      _showFiles = true;
    });
    _olderKnown = null;
    _editorFocus.requestFocus();
  }

  Future<void> _renameFile(String oldPath) async {
    if (oldPath == _source.path) return;
    final name = await _askFileName(title: 'Rename File'.tr, initial: oldPath, excluding: oldPath);
    if (name == null || name == oldPath || !mounted) return;
    setState(() {
      final idx = _paths.indexOf(oldPath);
      if (idx >= 0) _paths[idx] = name;
      final c = _code.remove(oldPath)!;
      _code[name] = c;
      if (_findControllers.remove(oldPath) case final f?) _findControllers[name] = f;
      if (_curaChanged.remove(oldPath) case final n?) _curaChanged[name] = n;
      if (_shown == oldPath) _shown = name;
    });
    _olderKnown = null;
  }

  bool _pathReserved(String path) => path.split('/').any((s) => s.startsWith('.curator-'));

  String? _pathCollision(String path, {String? excluding}) {
    final low = path.toLowerCase();
    for (final existing in _code.keys) {
      if (existing == excluding) continue;
      final eLow = existing.toLowerCase();
      if (low == eLow || low.startsWith('$eLow/') || eLow.startsWith('$low/')) return existing;
    }
    return null;
  }

  Future<void> _deleteFile(String path) async {
    if (path == _source.path) return;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text('Delete “{name}”?'.fill({'name': path})),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel'.tr)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text('Delete'.tr)),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_code.containsKey(path)) return;
    setState(() {
      _paths.remove(path);
      _code.remove(path)
        ?..removeListener(_codeChanged)
        ..dispose();
      _findControllers.remove(path)?.dispose();
      _curaChanged.remove(path);
      if (_shown == path) _shown = _paths.first;
    });
    _olderKnown = null;
  }

  Future<String?> _askFileName({required String title, required String initial, String? excluding}) async {
    final field = TextEditingController(text: initial);
    String? error;
    final result = await showAppDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          void submit() {
            final clean = field.text.trim().replaceAll(r'\', '/');
            if (!LilyPondProject.isPath(clean) || _pathReserved(clean)) {
              setLocal(() => error = 'Enter a relative file path (e.g. parts/flute.ily).'.tr);
              return;
            }
            if (_pathCollision(clean, excluding: excluding) != null) {
              setLocal(() => error = 'A file with that name already exists.'.tr);
              return;
            }
            Navigator.pop(context, clean);
          }

          return AppDialog(
            title: Text(title),
            content: SizedBox(
              width: dialogWidth(context, 380),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                TextField(
                  controller: field,
                  autofocus: true,
                  decoration: InputDecoration(hintText: 'parts/flute.ily', errorText: error),
                  onSubmitted: (_) => submit(),
                ),
              ]),
            ),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
              FilledButton(onPressed: submit, child: Text('OK'.tr)),
            ],
          );
        },
      ),
    );
    field.dispose();
    return result;
  }

  ({String path, int from, int to, String text})? get _curaSelection {
    final c = _code[_shown]!;
    if (c.selection.isCollapsed) return null;
    return (path: _shown, from: c.selection.startIndex + 1, to: c.selection.endIndex + 1, text: c.selectedText);
  }

  String get _curaStatus {
    final errors = _problems.where((p) => p.error).length;
    final engraved = _run == null ? 'not engraved yet' : _stale ? 'changed since it was engraved' : 'as last engraved';
    return 'LilyPond score "${_source.name}" · showing $_shown · $engraved'
        '${errors == 0 ? '' : ' · $errors error${errors == 1 ? '' : 's'} from LilyPond'}'
        '${_curaCanEngrave ? ' · Cura Verify on' : ' · Cura Verify off'}';
  }

  CuraProblem _curaProblem(LilyProblem p) => (path: p.file, line: p.line, column: p.column, message: p.message, warning: !p.error);

  /// ⌘\: Cura's panel shown and its prompt given the keyboard; from the prompt, the code.
  void _curaKey() => _cura?.key(shown: _curaShown, show: _showCura);

  /// Cura's conversation, while Cura's harness is on ([_harness]).
  CuraCodeRun? get _cura => _harness ? widget.cura : null;

  /// Cura's harness on, as last drawn: the editor follows the switch (Bring your own agent) as
  /// its run tells it, Cura's panel, button and ⌘\ going and coming back.
  late bool _harness = RemoteAi.harness;
  void _curaFollowed() {
    if (RemoteAi.harness == _harness || !mounted) return;
    setState(() {
      _harness = RemoteAi.harness;
      if (!_harness) _curaShown = false;
    });
  }

  void _showCura() {
    if (!_curaShown) setState(() => _curaShown = true);
  }

  // MARK: Building

  /// Points a staff space in the preview, scaled by [_zoom].
  double get _scale => (5.5 * _zoom) / LilyPondScore.unit;

  void _setZoom(double next) => setState(() => _zoom = next.clamp(0.5, 2.5));

  /// What the preview shows of [drawing]: its ink, and a margin (with room for bar numbers above).
  static Rect _extent(LilyPondDrawing drawing) =>
      Rect.fromLTRB(drawing.bounds.left - 2 * LilyPondScore.unit, drawing.bounds.top - 3.5 * LilyPondScore.unit,
          drawing.bounds.right + 2 * LilyPondScore.unit, drawing.bounds.bottom + 2 * LilyPondScore.unit);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors, cura = _cura;
    return DialogKeys(
      keys: {
        if (cura != null) for (final k in KeyCommand.codeCura.defaults) k.activator: _curaKey,
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): _engrave,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): _engrave,
        const SingleActivator(LogicalKeyboardKey.equal, meta: true): () => _setZoom(_zoom + 0.2),
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () => _setZoom(_zoom + 0.2),
        const SingleActivator(LogicalKeyboardKey.minus, meta: true): () => _setZoom(_zoom - 0.2),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () => _setZoom(_zoom - 0.2),
        const SingleActivator(LogicalKeyboardKey.digit0, meta: true): () => _setZoom(1.0),
        const SingleActivator(LogicalKeyboardKey.digit0, control: true): () => _setZoom(1.0),
      },
      child: PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _cancel();
      },
      child: Material(
          color: colors.surface,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _toolbar(context),
            Divider(height: 1, color: colors.line),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_showFiles || _paths.length > 1) ...[_files(context), VerticalDivider(width: 1, color: colors.line)],
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      if (_sideBySide && constraints.maxWidth >= 600) {
                        final preview = _previewWidth.clamp(220.0, math.max(220.0, constraints.maxWidth - 260)).toDouble();
                        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Expanded(
                            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              Expanded(child: _editor(context)),
                              _vDivider(context, constraints.maxWidth),
                              SizedBox(width: preview, child: _previewPane(context)),
                            ]),
                          ),
                          if (_problems.isNotEmpty || _lost) ...[Divider(height: 1, color: colors.line), _problemList(context)],
                        ]);
                      }
                      final preview = _previewHeight.clamp(110.0, math.max(110.0, constraints.maxHeight - 120)).toDouble();
                      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(child: _editor(context)),
                        _divider(context, constraints.maxHeight),
                        SizedBox(height: preview, child: _previewPane(context)),
                        if (_problems.isNotEmpty || _lost) ...[Divider(height: 1, color: colors.line), _problemList(context)],
                      ]);
                    },
                  ),
                ),
                if (cura != null && _curaShown) ...[
                  VerticalDivider(width: 1, color: colors.line),
                  SizedBox(width: CuraPanel.width, child: CuraPanel(run: cura, onClose: () => setState(() => _curaShown = false))),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final colors = context.colors, style = AppStyle.of(context);
    final c = _code[_shown]!;
    return Container(
      height: style.toolbar + 8,
      color: colors.chrome,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        Text('Edit Score'.tr, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: colors.text)),
        const SizedBox(width: 10),
        Expanded(
          child: Row(children: [
            Flexible(
                child: Text(_source.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: colors.textMuted))),
            const SizedBox(width: 12),
            if (_engraving != null || _updating) PulsingDot(color: colors.accent, size: 8),
          ]),
        ),
        if (_run?.engraved ?? false)
          if (_run!.book.scores case final scores when scores.length > 1) ...[
            ToolbarValueMenu<int>(
              tooltip: 'Score'.tr,
              label: lilyPondScoreName(scores.firstWhere((e) => e.index == _score, orElse: () => scores.first)),
              items: (context) => [
                for (final e in scores) checkedMenuItem(context, value: e.index, checked: e.index == _score, child: Text(lilyPondScoreName(e))),
              ],
              onSelected: _choose,
            ),
            const ToolbarDivider(),
          ],
        ...undoRedoButtons(context, undo: c.canUndo && !_updating ? c.undo : null, redo: c.canRedo && !_updating ? c.redo : null),
        ToolbarButton(icon: AppIcon.search.of(context), tooltip: 'Find ({key})'.fill({'key': shortcut('⌘F')}), onPressed: _find),
        ToolbarButton(
          icon: AppIcon.code.of(context),
          tooltip: 'Files'.tr,
          selected: _showFiles || _paths.length > 1,
          onPressed: _paths.length > 1 ? null : () => setState(() => _showFiles = !_showFiles),
        ),
        if (_cura != null) ...[
          ToolbarButton(
            icon: AppIcon.cura.of(context),
            tooltip: 'Cura ({key})'.fill({'key': shortcut('⌘\\')}),
            selected: _curaShown,
            onPressed: () => _curaShown ? setState(() => _curaShown = false) : _curaKey(),
          ),
          if (_curaShown && LilyPond.installed)
            ToolbarButton(
              icon: AppIcon.check.of(context),
              tooltip: 'Allow Cura to engrave (safe scores only)'.tr,
              selected: _curaCanEngrave,
              onPressed: () {
                if (_curaCanEngrave) {
                  setState(() => _curaCanEngrave = false);
                } else if (curaLilyPondIsSafe(_texts())) {
                  setState(() => _curaCanEngrave = true);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Score contains custom Scheme; only you can engrave it.'.tr)));
                }
              },
            ),
        ],
        const ToolbarDivider(),
        if (LilyPond.installed) ...[
          ToolbarButton(
            icon: AppIcon.fetch.of(context),
            tooltip: 'Auto-engrave as you type'.tr,
            selected: _autoEngrave,
            onPressed: () {
              setState(() => _autoEngrave = !_autoEngrave);
              if (!_autoEngrave) _autoTimer?.cancel();
            },
          ),
          const SizedBox(width: 4),
        ],
        if (LilyPond.canConvert && _older.isNotEmpty) ...[
          Tip(
            message: 'Written for LilyPond {version}'.fill({'version': _older[_source.path] ?? _older.values.first}),
            child: OutlinedButton(onPressed: _engraving == null && !_updating ? _updateSyntax : null, child: Text('Update Syntax'.tr)),
          ),
          const SizedBox(width: 8),
        ],
        Tip(
          message: 'Engrave ({key})'.fill({'key': shortcut('⌘R')}),
          child: OutlinedButton(onPressed: _engraving == null && !_updating ? _engrave : null, child: Text('Engrave'.tr)),
        ),
        const ToolbarDivider(),
        OutlinedButton(onPressed: _cancel, child: Text('Cancel'.tr)),
        const SizedBox(width: 8),
        FilledButton(onPressed: _engraving == null && !_updating ? _done : null, child: Text('Done'.tr)),
      ]),
    );
  }

  /// The files the score is made of, to choose the one shown: the main one first, with controls
  /// to create, rename, or delete included `.ily` files.
  Widget _files(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: 210,
      color: colors.chrome,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 4),
          child: Row(children: [
            Expanded(child: Text('Files'.tr, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colors.textMuted))),
            ToolbarButton(
              icon: AppIcon.add.of(context),
              tooltip: 'New File'.tr,
              onPressed: _updating || _paths.length >= LilyPondProject.maxFiles ? null : _addFile,
            ),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), children: [
            for (final p in _paths)
              SidebarTile(
                icon: AppIcon.code.of(context),
                label: p,
                selected: p == _shown,
                onTap: () => setState(() => _shown = p),
                trailing: Row(mainAxisSize: MainAxisSize.min, spacing: 2, children: [
                  if (_code[p]!.text != _opened[p]) Text('•', style: TextStyle(color: colors.accent)),
                  if (p != _source.path) ...[
                    Tip(
                      message: 'Rename'.tr,
                      child: InkWell(
                        onTap: _updating ? null : () => _renameFile(p),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(AppIcon.draw.of(context), size: 13, color: colors.textMuted),
                        ),
                      ),
                    ),
                    Tip(
                      message: 'Delete'.tr,
                      child: InkWell(
                        onTap: _updating ? null : () => _deleteFile(p),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(AppIcon.delete.of(context), size: 13, color: colors.textMuted),
                        ),
                      ),
                    ),
                  ],
                ]),
              ),
          ]),
        ),
      ]),
    );
  }

  final _findControllers = <String, CodeFindController>{};

  void _find() {
    _findControllers[_shown]?.findMode();
    _findControllers[_shown]?.focusOnFindInput();
  }

  Widget _editor(BuildContext context) {
    final code = _code[_shown]!;
    return KeyedSubtree(
      key: ValueKey(_shown),
      child: CodeView(
        controller: code,
        findController: _findControllers[_shown] ??= CodeFindController(code),
        focusNode: _editorFocus,
        prompts: _prompts,
        kindOf: _kind,
        comments: lilyPondComments,
        readOnly: _updating,
      ),
    );
  }

  /// What a word offered is, as shown beside it: LilyPond's own terms.
  static String? _kind(CodePrompt prompt) => prompt is! LilyPondPrompt
      ? null
      : switch (prompt.kind) {
          LilyPondKind.context => 'context'.trIn('lilypond'),
          LilyPondKind.clef => 'clef'.trIn('lilypond'),
          LilyPondKind.repeat => 'repeat'.trIn('lilypond'),
          LilyPondKind.barline => 'barline'.trIn('lilypond'),
          LilyPondKind.language => 'language'.trIn('lilypond'),
          LilyPondKind.property => 'property'.trIn('lilypond'),
          LilyPondKind.grob => 'grob'.trIn('lilypond'),
          LilyPondKind.variable => 'variable'.trIn('lilypond'),
          LilyPondKind.command => 'command'.trIn('lilypond'),
        };

  /// The preview's top edge (stacked): dragged, the preview is taller or shorter.
  Widget _divider(BuildContext context, double height) {
    final colors = context.colors;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (d) =>
            setState(() => _previewHeight = (_previewHeight - d.delta.dy).clamp(110.0, math.max(110.0, height - 120)).toDouble()),
        child: SizedBox(height: 7, child: Center(child: Divider(height: 1, color: colors.line))),
      ),
    );
  }

  /// The preview's left edge (side-by-side): dragged, the preview is wider or narrower.
  Widget _vDivider(BuildContext context, double width) {
    final colors = context.colors;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) =>
            setState(() => _previewWidth = (_previewWidth - d.delta.dx).clamp(220.0, math.max(220.0, width - 260)).toDouble()),
        child: SizedBox(width: 7, child: Center(child: VerticalDivider(width: 1, color: colors.line))),
      ),
    );
  }

  /// Compact preview header (zoom controls + split layout toggle) over [_preview].
  Widget _previewPane(BuildContext context) {
    final colors = context.colors;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        height: 28,
        color: colors.chrome,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(children: [
          Text('Preview'.tr, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: colors.textMuted)),
          const Spacer(),
          Tip(
            message: 'Zoom Out'.tr,
            child: InkWell(
              onTap: _zoom > 0.5 ? () => _setZoom(_zoom - 0.2) : null,
              child: Padding(padding: const EdgeInsets.all(4), child: Icon(AppIcon.zoomOut.of(context), size: 15, color: colors.textMuted)),
            ),
          ),
          InkWell(
            onTap: _zoom != 1.0 ? () => _setZoom(1.0) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text('${(_zoom * 100).round()}%', style: TextStyle(fontSize: 11.5, color: colors.textMuted)),
            ),
          ),
          Tip(
            message: 'Zoom In'.tr,
            child: InkWell(
              onTap: _zoom < 2.5 ? () => _setZoom(_zoom + 0.2) : null,
              child: Padding(padding: const EdgeInsets.all(4), child: Icon(AppIcon.zoomIn.of(context), size: 15, color: colors.textMuted)),
            ),
          ),
          const SizedBox(width: 6),
          Tip(
            message: _sideBySide ? 'Stack Preview Below'.tr : 'Show Preview Beside'.tr,
            child: InkWell(
              onTap: () => setState(() => _sideBySide = !_sideBySide),
              child: Padding(padding: const EdgeInsets.all(4), child: Icon(AppIcon.timeline.of(context), size: 15, color: colors.textMuted)),
            ),
          ),
        ]),
      ),
      Divider(height: 1, color: colors.line),
      Expanded(child: _preview(context)),
    ]);
  }

  Widget _preview(BuildContext context) {
    final colors = context.colors;
    final drawing = _drawing;
    if (drawing == null) {
      final note = _engraving != null
          ? 'Engraving…'.tr
          : _unreadable ??
              (_run == null
                  ? 'Engrave to see the score.'.tr
                  : _run!.engraved
                      ? ''
                      : 'Nothing to show yet.'.tr);
      return ColoredBox(
        color: colors.scorePaper,
        child: Center(child: Text(note, style: TextStyle(color: colors.textMuted))),
      );
    }
    final extent = _extent(drawing);
    final size = Size(extent.width * _scale, extent.height * _scale);
    return ColoredBox(
      color: colors.scorePaper,
      child: LayoutBuilder(
        builder: (context, constraints) => Scrollbar(
          controller: _vScroll,
          child: SingleChildScrollView(
            controller: _vScroll,
            child: Scrollbar(
              controller: _hScroll,
              notificationPredicate: (n) => n.depth == 0,
              child: SingleChildScrollView(
                controller: _hScroll,
                scrollDirection: Axis.horizontal,
                child: GestureDetector(
                  onTapUp: (d) => _clicked(drawing, extent.topLeft + d.localPosition / _scale),
                  child: CustomPaint(
                    key: const ValueKey('LilyPond preview'),
                    size: size,
                    painter: _PreviewPainter(
                      drawing: drawing,
                      extent: extent,
                      scale: _scale,
                      ink: colors.scoreInk,
                      ruler: colors.textMuted,
                      mark: colors.accent.withValues(alpha: 0.28),
                      marked: _marked,
                      horizontal: _hScroll,
                      vertical: _vScroll,
                      viewport: constraints.biggest,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A click on the preview at [point] (engraving units): to where what is drawn there is written.
  void _clicked(LilyPondDrawing drawing, Offset point) {
    const near = 4 * LilyPondScore.unit;
    final staff = drawing.score.engraving.staves
        .where((s) => point.dy >= s.top - near && point.dy <= s.top + s.height + near)
        .fold<StaffInfo?>(null, (best, s) => best == null || (point.dy - s.top).abs() < (point.dy - best.top).abs() ? s : best);
    final link = drawing.score.linkAt(point, staff: staff?.n ?? 0);
    if (link != null) _goTo(link.file, link.line, link.column);
  }

  /// LilyPond's problems with the latest engraving, and what convert-ly said updating the syntax
  /// for it: errors first.
  List<LilyProblem> get _problems => [
        ...?_run?.problems.where((p) => p.error),
        ..._notes.where((p) => p.error),
        ..._notes.where((p) => !p.error),
        ...?_run?.problems.where((p) => !p.error),
      ];

  Widget _problemList(BuildContext context) => CodeProblemList(problems: [
        // which score Done keeps, where it can't be told ([_lost]): the one shown, or one chosen
        if (_lost) (text: 'Choose the score to keep.'.tr, error: true, onTap: null),
        for (final p in _problems)
          (
            text: describeLilyProblem(p),
            error: p.error,
            onTap: switch (p) {
              LilyProblem(:final line?) => () => _goTo(p.file, line, (p.column ?? 1) - 1),
              LilyProblem(:final file?) when _code.containsKey(file) => () {
                  final at = _whereNoted(file, p.message);
                  _goTo(file, at.line, at.column);
                },
              _ => null,
            },
          ),
      ]);
}

/// Draws the score LilyPond engraved, of it what the preview shows (scrolled to [horizontal] and
/// [vertical]), [marked] under it.
class _PreviewPainter extends CustomPainter {
  _PreviewPainter({
    required this.drawing,
    required this.extent,
    required this.scale,
    required this.ink,
    required this.ruler,
    required this.mark,
    required this.marked,
    required this.horizontal,
    required this.vertical,
    required this.viewport,
  }) : super(repaint: Listenable.merge([horizontal, vertical, marked]));

  final LilyPondDrawing drawing;
  final Rect extent;
  final double scale;
  final Color ink, ruler, mark;
  final ValueListenable<List<Rect>> marked;
  final ScrollController horizontal, vertical;
  final Size viewport;

  @override
  void paint(Canvas canvas, Size size) {
    final x = horizontal.hasClients ? horizontal.offset : 0.0, y = vertical.hasClients ? vertical.offset : 0.0;
    final visible = Rect.fromLTWH(extent.left + x / scale, extent.top + y / scale, viewport.width / scale, viewport.height / scale);
    canvas
      ..save()
      ..scale(scale)
      ..translate(-extent.left, -extent.top);
    final paint = Paint()..color = mark;
    const pad = LilyPondScore.unit * 0.35;
    for (final r in marked.value) {
      if (r.overlaps(visible)) canvas.drawRRect(RRect.fromRectAndRadius(r.inflate(pad), const Radius.circular(pad)), paint);
    }
    drawing.paint(canvas, visible.inflate(2 * LilyPondScore.unit), ink);
    // Bar number ruler in the reserved margin above drawing.bounds.top for visible measures.
    final measures = drawing.score.engraving.measures;
    final topY = extent.top + 1.5 * LilyPondScore.unit;
    if (measures.isNotEmpty && topY + 2 * LilyPondScore.unit >= visible.top && topY <= visible.bottom) {
      final firstMeasure = RegExp(r'<measure\b[^>]*>').firstMatch(drawing.score.musicXML)?.group(0) ?? '';
      final pickup = firstMeasure.contains('implicit="yes"') || firstMeasure.contains('number="0"');
      final fontSize = 10.5 / scale;
      for (var i = 0; i < measures.length; i++) {
        final m = measures[i];
        if (m.right < visible.left) continue;
        if (m.left > visible.right) break;
        final label = pickup ? '$i' : '${i + 1}';
        final tp = TextPainter(
          text: TextSpan(text: label, style: TextStyle(fontSize: fontSize, color: ruler, fontFeatures: const [FontFeature.tabularFigures()])),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(m.left + 0.25 * LilyPondScore.unit, topY - tp.height / 2));
        tp.dispose();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.drawing != drawing ||
      old.scale != scale ||
      old.ink != ink ||
      old.ruler != ruler ||
      old.mark != mark ||
      old.viewport != viewport ||
      old.extent != extent;
}

/// What the LilyPond editor gives Cura ([CodeSite]): the score's files, put through the guard
/// ([curaLilyPondGuard]); what LilyPond said as the user last engraved it; never Engrave.
class _LilyPondSite extends CodeSite {
  _LilyPondSite(this.s);
  final _LilyPondEditorState s;

  /// The docs ([curaLilyPondDocs]), made once.
  static List<({String topic, String text})>? _docs;
  static Future<void>? _loading;

  static Future<void> load() {
    if (_docs != null) return Future.value();
    return _loading ??= rootBundle.loadString(LilyPond.settingsAsset).then<void>((settings) {
      _docs = curaLilyPondDocs(settings);
    }, onError: (Object _) {
      _loading = null;
    });
  }

  @override
  BuildContext get context => s.context;
  @override
  String get status => s._curaStatus;
  @override
  void reveal(String path) => s._goTo(path, (s._curaChanged[path] ?? 0) + 1, 0);
  @override
  void focusCode() => s._editorFocus.requestFocus();
  @override
  void showCura() => s._showCura();
  @override
  void stop() => s._engraving?.cancel();

  @override
  List<CuraFile> get files => [for (final p in s._paths) (path: p, writes: true)];
  @override
  String? get newFiles => 'included .ily or .ly files (relative paths)';
  @override
  bool isNewFile(String path) =>
      !s._code.containsKey(path) &&
      LilyPondProject.isPath(path) &&
      (path.endsWith('.ily') || path.endsWith('.ly')) &&
      !s._pathReserved(path) &&
      s._pathCollision(path) == null;
  @override
  String? text(String path) => switch (s._code[path]) { final c? => codeText(c), null => null };
  @override
  Future<String?> put(String path, String? text) async => s._curaPut(path, text);
  @override
  ({String path, int from, int to, String text})? get selection => s._curaSelection;
  @override
  Future<List<CuraProblem>> check() async => [
        for (final p in s._paths)
          for (final f in curaLilyPondShape(s._code[p]!.text)) (path: p, line: f.line, column: null, message: f.message, warning: false),
      ];
  @override
  ({List<CuraProblem> problems, bool stale})? get ran =>
      s._run == null ? null : (problems: [for (final p in s._problems) s._curaProblem(p)], stale: s._stale);
  @override
  List<String> get log => const [];
  @override
  int get logged => 0;
  @override
  Future<String?> run() => s._engraveFromCura();
  @override
  Future<void> prepare() => load();
  @override
  List<String> get topics => [for (final d in _docs ?? const <({String topic, String text})>[]) d.topic];
  @override
  Future<String?> doc(String topic) async => [for (final d in _docs ?? const <({String topic, String text})>[]) if (d.topic == topic) d.text].firstOrNull;
}
