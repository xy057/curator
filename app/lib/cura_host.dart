/// Curator as Cura reaches it in the app ([AppCuraHost]): the project showing, as its modules and
/// its lanes, and the app's own settings and macros; and what the user selected, as Cura is told
/// of it with a prompt ([curaSelection]).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:score_engine/score_engine.dart';

import 'app_settings.dart';
import 'edit_history.dart' show HistoryMark;
import 'editor_controller.dart';
import 'macros.dart' show macroName;
import 'project_modules.dart';
import 'plugins/plugins.dart';

/// Curator as Cura reaches it over [controller], the project of a tab: each area a module of the
/// project's (read as it would be saved, written as one Undo step), the lanes as a script, the
/// project in short, the app's settings ([Plugins.settingsOf]) and macros. What a prompt changes
/// is one Undo step, unless the user's own edits or an Undo came between ([begin], [end]).
class AppCuraHost extends CuraHost {
  AppCuraHost(this.controller,
      {required this.settings, required this.title, required this.commandOf, required this.onAsk, this.free = _always, this.onEnd});

  final EditorController controller;
  final AppSettings settings;

  /// The project's name, as its tab says it.
  final String Function() title;

  /// What app command [id] does now in the tab; null while it can't be done.
  final VoidCallback? Function(String id) commandOf;

  /// Asks the user (the Cura bar): their answer, null for none.
  final Future<String?> Function(String question, List<String> choices) onAsk;

  /// Whether the project is the user's to change now: not while a dialog is over it, whose own
  /// copy of what it edits would put back what Cura changed (or show it as it was).
  final bool Function() free;
  static bool _always() => true;

  /// A prompt's work ended: a question still asked is let go.
  final VoidCallback? onEnd;

  /// The areas that are modules of the project's, by name; written while [CuraArea.writes].
  static const _modules = <String, ProjectModule>{
    'instruments': ProjectModules.instruments,
    'display': ProjectModules.display,
    'engraving': ProjectModules.engraving,
    'video': ProjectModules.automation,
    'sync': ProjectModules.sync,
    'playermap': ProjectModules.playerMap,
    'captions': ProjectModules.captions,
    'chapters': ProjectModules.chapters,
    'tonality': ProjectModules.tonality,
    'texts': ProjectModules.texts,
    'spacers': ProjectModules.spacers,
    'midi': ProjectModules.midi,
    'stems': ProjectModules.stems,
    'takes': ProjectModules.takes,
    'extensions': ProjectModules.extensions,
    'fonts': ProjectModules.fonts,
    'pdf': ProjectModules.pdf,
  };

  /// Modules read but never written: their files are the project's (fonts), or they are the
  /// score's own (a PDF's layout), or media (takes, and stems, whose ids name their files).
  static const _readOnly = {'stems', 'takes', 'fonts', 'pdf'};

  static const List<CuraArea> _areas = [
    (name: 'project', about: 'the score, its bars, its parts by id and name, the recording', writes: false, core: true),
    (name: 'lanes', about: 'which staves show when, as a lanes script (change it with run lanes)', writes: false, core: true),
    (name: 'instruments', about: "the lanes' order, names, sections, groups, pairs condensed, spacing", writes: true, core: true),
    (name: 'display', about: 'transition, scrolling, motion, bar numbers, first bar, colours', writes: true, core: true),
    (name: 'engraving', about: 'how the score is engraved', writes: true, core: true),
    (name: 'video', about: "the Video tab's lanes: the views over time", writes: true, core: true),
    (name: 'sync', about: "the recording's sync: lead-in, anchors [quarter, seconds], MIDI tempo", writes: true, core: true),
    (name: 'settings', about: "the app's look and language", writes: true, core: true),
    (name: 'macros', about: "the app's macros (run macro)", writes: false, core: false),
    (name: 'playermap', about: 'the player map', writes: true, core: false),
    (name: 'captions', about: 'captions', writes: true, core: false),
    (name: 'chapters', about: 'chapters', writes: true, core: false),
    (name: 'tonality', about: 'keys over time', writes: true, core: false),
    (name: 'texts', about: "the score's texts as edited", writes: true, core: false),
    (name: 'spacers', about: 'space added between staves and bars', writes: true, core: false),
    (name: 'midi', about: "the MIDI view's look", writes: true, core: false),
    (name: 'stems', about: 'the stems: names, colours, the take each lines up with', writes: false, core: false),
    (name: 'takes', about: 'the recordings', writes: false, core: false),
    (name: 'extensions', about: 'extensions on and off', writes: true, core: false),
    (name: 'fonts', about: "the score's fonts", writes: false, core: false),
    (name: 'pdf', about: "a PDF score's layout", writes: false, core: false),
  ];

  @override
  List<CuraArea> get areas => _areas;

  EditorController get c => controller;
  bool get _open => c.score != null && c.curation != null && c.sync != null;

  @override
  String get status {
    if (!_open) return 'No score is open.';
    final kind = c.isPdf ? 'PDF' : c.isMidi ? 'MIDI' : c.isLilyPond ? 'LilyPond' : 'MusicXML';
    final bars = c.timeline.measureStarts.length - 1, t = c.playback.time.value;
    return '"${title()}" · $kind · $bars bars · ${c.laneRows.length} lanes · ${c.tab.name} tab · at ${_beat(c, t)} (${curaClock(t)})'
        '${c.playback.isPlaying ? ' · playing' : ''}';
  }

  @override
  LoadedScore? get score => _open ? c.score : null;

  @override
  ScoreTimeline? get timeline => _open ? c.timeline : null;

  @override
  BeatGrid? get beats => _open ? c.beats : null;

  @override
  bool get drivesDaw => c.daw.following != null;

  @override
  Object? read(String area) {
    switch (area) {
      case 'settings':
        return Plugins.settingsOf(settings);
      case 'macros':
        return [
          for (final m in settings.macros)
            {'name': macroName(m), 'steps': m.steps.length, 'on': m.onLanes && m.onRecording ? 'both' : m.onLanes ? 'lanes' : 'recording', 'asks bars': m.asks},
        ];
    }
    if (!_open) return null;
    if (area == 'lanes') return c.lanes.asScript;
    if (area == 'project') return _project();
    final module = _modules[area];
    if (module == null) return null;
    if (area == 'pdf' && !c.isPdf) return null;
    return ProjectModules.toJson(c.projectState, [module])[module.id];
  }

  Map<String, Object?> _project() => {
        'title': title(),
        'kind': c.isPdf ? 'PDF' : c.isMidi ? 'MIDI' : c.isLilyPond ? 'LilyPond' : 'MusicXML',
        'bars': c.timeline.measureStarts.length - 1,
        'seconds': double.parse(c.playback.duration.toStringAsFixed(2)),
        'parts': [
          for (final p in c.laneRows) {'id': p.id, 'name': c.laneName(p), 'staves': p.staffNumbers.length},
        ],
        'recording': c.track != null,
        'tab': c.tab.name,
        'playhead': double.parse(c.playback.time.value.toStringAsFixed(2)),
      };

  @override
  Future<String?> write(String area, Map<String, Object?> data) async {
    if (area == 'settings') return Plugins.setSettings(settings, data);
    final module = _modules[area];
    if (module == null || _readOnly.contains(area)) return "$area can't be written";
    if (!_open) return 'No score is open.';
    if (!free()) return _covered;
    return _counted(() => c.applyModule(module, data));
  }

  @override
  Future<({List<LaneScriptProblem> problems, bool changed})> lanes(String script, {bool check = false}) async {
    if (!_open) throw const FormatException('No score is open.');
    if (check) return (problems: c.lanes.checkScript(script), changed: false);
    // Not inside the user's drag, whose next move would put the lanes back.
    return _counted(() async {
      await c.betweenGestures();
      if (!_open) throw const FormatException('No score is open.');
      if (!free()) throw const FormatException(_covered);
      return c.lanes.runScriptReady(script, cancelled: () => _stopped);
    });
  }

  @override
  Future<({List<MacroProblem> problems, bool changed})> macro(String name, {String? asked, bool check = false}) async {
    final wanted = name.trim().toLowerCase();
    final macro = settings.macros.where((m) => macroName(m).trim().toLowerCase() == wanted).firstOrNull ??
        (throw ArgumentError('there is no macro "$name": read macros'));
    if (!_open) throw ArgumentError('no score is open');
    if (check) return (problems: c.lanes.checkMacro(macro, asked: asked), changed: false);
    await c.betweenGestures(); // not inside the user's drag
    if (!_open) throw ArgumentError('no score is open');
    if (!free()) throw ArgumentError(_covered);
    if (macro.onRecording && (c.anchors.aligning != null || c.isLoadingAudio)) throw ArgumentError('not now: an Align is under way, or a recording loads');
    return _counted(() => c.lanes.runMacroReady(macro, asked: asked, cancelled: () => _stopped));
  }

  @override
  Future<String?> command(String id) async {
    await c.betweenGestures(); // not inside the user's drag
    final action = _open ? commandOf(id) : null;
    if (action == null) return "not now: it can't be done as things are, a dialog is open, or the project's tab isn't showing";
    _counted(() => action());
    return null;
  }

  static const _covered = 'not now: a dialog is open over the project (the user can close it)';

  @override
  Future<String?> ask(String question, List<String> choices) => onAsk(question, choices);

  @override
  List<String> get topics => const ['settings'];

  @override
  String? help(String topic) => topic == 'settings'
      ? [for (final s in PluginApi.settings) '${s.name}: ${s.values}. ${s.summary}'].join('\n')
      : null;

  // MARK: One Undo step a prompt

  HistoryMark? _from;

  /// The Undo steps Cura's changes recorded, ever (its first); and as a prompt began.
  final _steps = [0];
  var _stepsFrom = 0;

  /// [change] made, the Undo steps it records (after its awaits too) counted as Cura's, not
  /// the user's own meanwhile ([EditorController.countingSteps]).
  T _counted<T>(T Function() change) => EditorController.countingSteps(_steps, change);

  /// Stopped (Stop): a lanes script or macro still hearing the recording then changes nothing.
  void stop() => _stopped = true;
  var _stopped = false;

  @override
  void begin() {
    _stopped = false;
    _from = c.historyMark;
    _stepsFrom = _steps[0];
  }

  @override
  void end() {
    // Only Cura's steps since it began: the user's own edits meanwhile keep theirs.
    if (_from case final from? when c.historyMark.recorded - from.recorded == _steps[0] - _stepsFrom) c.joinSteps(from);
    _from = null;
    onEnd?.call();
  }
}

/// [seconds] as a clock: 1:05.3.
String curaClock(double seconds) {
  final s = math.max(0.0, seconds), m = s ~/ 60;
  return '$m:${(s - m * 60).toStringAsFixed(1).padLeft(4, '0')}';
}

/// Where [seconds] falls, as bar.beat.
String _beat(EditorController c, double seconds) {
  final q = c.timeline.quarterAtSeconds(seconds).clamp(0.0, c.timeline.measureStarts.last);
  return c.beats.format(c.beats.beatAt(q.toDouble()).start);
}

/// What the user has selected in [c], as Cura is told of it with a prompt (English, a kind a
/// line, at most [most] characters); null for nothing.
String? curaSelection(EditorController c, {int most = 1500}) {
  if (c.score == null || c.curation == null || c.sync == null) return null;
  String name(String partId) => c.laneName(c.laneRowOf(partId));
  String beats(double q) => c.beats.format(q);
  String some(Iterable<String> all, int shown) {
    final list = all.toList();
    return list.length <= shown ? list.join('; ') : '${list.take(shown).join('; ')}; and ${list.length - shown} more';
  }

  final lines = <String>[];
  final regions = c.lanes.selection;
  if (regions.isNotEmpty) {
    lines.add('regions: ${some([
      for (final MapEntry(key: r, value: edges) in regions.entries)
        '"${name(r.partId)}" ${switch (edges) {
          RegionEdges.both => 'beats ${beats(r.region.start)}-${beats(r.region.end)}',
          RegionEdges.start => 'the start at ${beats(r.region.start)}',
          RegionEdges.end => 'the end at ${beats(r.region.end)}',
        }}',
    ], 16)}');
  }
  final lanes = c.lanes.selectedPartIds.difference({for (final r in regions.keys) r.partId});
  if (lanes.isNotEmpty) lines.add('lanes: ${some([for (final id in lanes) '"${name(id)}"'], 24)}');
  final anchors = c.sync!.anchors, picked = [for (final i in c.anchors.selected) if (i >= 0 && i < anchors.length) anchors[i]];
  if (picked.isNotEmpty) lines.add('anchors: ${some([for (final a in picked) 'beat ${beats(a.quarter)} at ${curaClock(a.seconds)}'], 16)}');
  if (c.anchors.selectedTempo != null) lines.add('a MIDI tempo change');
  if (c.takeSelection case final take?) lines.add('region ${take.index + 1} of recording "${take.take}"');
  if (c.automation.selectedStretch case final s?) lines.add('a view in the Video tab, ${curaClock(s.start)} to ${curaClock(s.end)}');
  if (c.images.selected != null) lines.add('an image on the score');
  if (c.spacers.hasSelection) lines.add('a spacer');
  if (lines.isEmpty) return null;
  final text = lines.join('\n');
  return text.length <= most ? text : '${text.substring(0, most)}…';
}
