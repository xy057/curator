/// Curator as Cura reaches it in the app ([AppCuraHost]): the project showing, as its modules and
/// its lanes, its lanes script as code ([ScriptCode]), and the app's own settings and macros; and
/// what the user selected, as Cura is told of it with a prompt ([curaSelection]).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:score_engine/score_engine.dart';

import 'app_settings.dart';
import 'cura_code.dart' show CuraCodeKinds;
import 'cura_skills.dart';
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

  /// Every project's areas and source files, the same in every host: what the user's own agent is
  /// told of as it connects ([CuraMcp]), a project open or not.
  static List<CuraArea> get projectAreas => _areas;
  static Set<String> get projectSources => _sources;

  /// The lanes script as code, there whether or not its panel is open: the tools and what Cura is
  /// told stay the same as it opens and closes.
  @override
  late final ScriptCode code = ScriptCode(this);

  /// Each module's area is the project's source: `<area>.cura`, read only where the area is.
  @override
  Set<String> get sources => _sources;
  static final _sources = _modules.keys.toSet();

  /// Instruments' names are only those renamed: the score's own said, by part id; engraving's
  /// options only those set apart from the app's.
  @override
  List<String> note(String area) => switch (area) {
        'instruments' when _open => [
            "names: [name, abbreviation] by part id, only those renamed. The score's own:",
            for (final p in c.score!.metadata.parts) '${p.id} ${jsonEncode(p.name)} ${jsonEncode(p.abbreviation)}',
          ],
        'engraving' => const ["options: only those set apart from the app's (help engraving: each one, its default and range)"],
        'display' when _open => [
            if (read('display') case final Map shown) ...[
              if (shown['scrollFollow'] == null) 'scrollFollow not set: the default, ${c.scrollFollow}',
              if (shown['motion'] == null)
                'motion not set: the default, ${[for (final MapEntry(:key, :value) in c.motion.toJson().entries) '$key ${value is String ? jsonEncode(value) : value}'].join(', ')}',
            ],
          ],
        _ => const [],
      };

  EditorController get c => controller;
  bool get _open => c.score != null && c.curation != null && c.sync != null;

  @override
  String get status {
    if (!_open) return 'No score is open.';
    final kind = c.isPdf ? 'PDF' : c.isMidi ? 'MIDI' : c.isLilyPond ? 'LilyPond' : 'MusicXML';
    final bars = c.timeline.measureStarts.length - 1, t = c.playback.time.value;
    return '"${title()}" · $kind · $bars bars · ${c.laneRows.length} lanes · ${c.tab.name} tab · at ${_beat(c, t)} (${curaClock(t)})'
        '${c.playback.isPlaying ? ' · playing' : ''}${code.site != null ? ' · Script panel open' : ''}';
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

  /// The project in short: what changes only as it is edited (the tab and the playhead are in
  /// [status]), so that a prompt isn't given it again for nothing.
  Map<String, Object?> _project() => {
        'title': title(),
        'kind': c.isPdf ? 'PDF' : c.isMidi ? 'MIDI' : c.isLilyPond ? 'LilyPond' : 'MusicXML',
        'bars': c.timeline.measureStarts.length - 1,
        'seconds': double.parse(c.playback.duration.toStringAsFixed(2)),
        'parts': [
          for (final p in c.laneRows) {'id': p.id, 'name': c.laneName(p), 'staves': p.staffNumbers.length},
        ],
        'recording': c.track != null,
      };

  @override
  Future<String?> write(String area, Map<String, Object?> data) async {
    final stopped = _stoppedSince();
    if (area == 'settings') return Plugins.setSettings(settings, data);
    final module = _modules[area];
    if (module == null || _readOnly.contains(area)) return "$area can't be written";
    if (!_open) return 'No score is open.';
    if (!free()) return _covered;
    return _counted(() => c.applyModule(module, data, cancelled: stopped));
  }

  @override
  Future<({List<LaneScriptProblem> problems, bool changed})> lanes(String script, {bool check = false}) async {
    final stopped = _stoppedSince();
    if (!_open) throw const FormatException('No score is open.');
    if (check) return (problems: c.lanes.checkScript(script), changed: false);
    // Not inside the user's drag, whose next move would put the lanes back.
    return _counted(() async {
      await c.betweenGestures();
      if (stopped()) return (problems: const <LaneScriptProblem>[], changed: false);
      if (!_open) throw const FormatException('No score is open.');
      if (!free()) throw const FormatException(_covered);
      return c.lanes.runScriptReady(script, cancelled: stopped);
    });
  }

  @override
  Future<({List<MacroProblem> problems, bool changed})> macro(String name, {String? asked, bool check = false}) async {
    final stopped = _stoppedSince(), wanted = name.trim().toLowerCase();
    final macro = settings.macros.where((m) => macroName(m).trim().toLowerCase() == wanted).firstOrNull ??
        (throw ArgumentError('there is no macro "$name": read macros'));
    if (!_open) throw ArgumentError('no score is open');
    if (check) return (problems: c.lanes.checkMacro(macro, asked: asked), changed: false);
    await c.betweenGestures(); // not inside the user's drag
    if (stopped()) return (problems: const <MacroProblem>[], changed: false);
    if (!_open) throw ArgumentError('no score is open');
    if (!free()) throw ArgumentError(_covered);
    if (macro.onRecording && (c.anchors.aligning != null || c.isLoadingAudio)) throw ArgumentError('not now: an Align is under way, or a recording loads');
    return _counted(() => c.lanes.runMacroReady(macro, asked: asked, cancelled: stopped));
  }

  @override
  Future<String?> command(String id) async {
    final stopped = _stoppedSince();
    await c.betweenGestures(); // not inside the user's drag
    if (stopped()) return 'cancelled';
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
  CuraMemory? get memory => settings.curaMemoryView;

  @override
  List<CuraSkill> get skills => CuraSkills.project;

  @override
  String? help(String topic) => topic == 'settings'
      ? [for (final s in PluginApi.settings) '${s.name}: ${s.values}. ${s.summary}'].join('\n')
      : null;

  // MARK: One Undo step a prompt

  HistoryMark? _from;

  /// The Undo steps Cura's prompts recorded, ever (its first); and as a prompt began. The user's
  /// own agent's calls count theirs apart ([_callSteps]), so that neither joins the other's where
  /// the two are under way at once (one turned on as the other goes off), as with the user's.
  final _steps = [0];
  var _stepsFrom = 0;

  /// [change] made, the Undo steps it records (after its awaits too) counted as Cura's (a
  /// prompt's, or a call's of the user's own agent's: [CuraHost.calling]), not the user's own
  /// meanwhile ([EditorController.countingSteps]).
  T _counted<T>(T Function() change) => EditorController.countingSteps(CuraHost.calling ? _callSteps : _steps, change);

  /// Stopped (Stop, the user's own agent's call cancelled): a lanes script or macro still hearing
  /// the recording then changes nothing, the Script panel's run by Cura too. Counted, not a flag
  /// put back as the next begins: what begins after (an agent's call as Cura goes off) neither is
  /// stopped nor starts again what was.
  void stop() => _stops++;
  var _stops = 0;

  /// Whether [stop] came since now.
  bool Function() _stoppedSince() {
    final at = _stops;
    return () => _stops != at;
  }

  @override
  void begin() {
    _from = c.historyMark;
    _stepsFrom = _steps[0];
  }

  @override
  void end() {
    _join(_from, _stepsFrom, _steps);
    _from = null;
    onEnd?.call();
  }

  // The user's own agent's call: an Undo step of its own, as a prompt's, but never the prompt's
  // mark, nor its end (its question let go), nor its steps.
  HistoryMark? _callFrom;
  final _callSteps = [0];
  var _callStepsFrom = 0;

  @override
  void beginCall() {
    _callFrom = c.historyMark;
    _callStepsFrom = _callSteps[0];
  }

  @override
  void endCall() {
    _join(_callFrom, _callStepsFrom, _callSteps);
    _callFrom = null;
  }

  /// The steps since [from] made one: only while every step since was its own ([steps] counted
  /// from [stepsFrom]), the user's edits and the other's (a prompt's, a call's) keeping theirs.
  void _join(HistoryMark? from, int stepsFrom, List<int> steps) {
    if (from != null && c.historyMark.recorded - from.recorded == steps[0] - stepsFrom) c.joinSteps(from);
  }
}

// MARK: The script

/// The guide to the lanes' script, the docs of the project's file's `script` module.
const laneScriptGuideAsset = 'assets/help/script.md';

/// The Instruments tab's Script panel as Cura reaches it ([ScriptCode.site]): the project's file
/// as it shows it, put as Cura's changes are (a step of its own Undo), what is wrong with it,
/// applied as its Apply does, what is selected in it.
abstract class ScriptSite {
  String get text;

  /// [text] in the file's place: null when done, else why not.
  String? put(String text);
  ({String path, int from, int to, String text})? get selection;

  /// What is wrong with the text as it is, by line ([TextEditing.check]).
  List<TextProblem> check();

  /// What its last Apply found wrong, and whether the text has changed since; null: not applied.
  ({List<TextProblem> problems, bool stale})? get ran;

  /// Apply as its Apply does: why it didn't (null: it did), and what came of it.
  Future<({String? refused, String said})> run();
}

/// The project's file in CuraScript, `project.cura`, as Cura has it beside the project
/// ([AppCuraHost.code]): there, read, changed and applied only while the Script panel is open
/// ([site]), where its Undo is (the `<area>.cura` files are the project's whenever). Heard as
/// the panel opens or closes and as a selection in it begins or ends (the bar's With the
/// selection).
class ScriptCode extends CuraCode with ChangeNotifier {
  ScriptCode(this.host) {
    unawaited(_load());
  }
  final AppCuraHost host;

  /// Its file's name.
  static const file = 'project.cura';

  /// The Script panel, while it is open.
  ScriptSite? get site => _site;
  set site(ScriptSite? site) {
    if (site == _site) return;
    _site = site;
    scheduleMicrotask(notifyListeners); // set as the panel is built or goes: told after
  }

  ScriptSite? _site;

  /// A selection in the Script panel began or ended.
  void selected() => notifyListeners();

  static const _closed =
      'the Script panel is closed: ask the user to open it (Instruments tab, Script), where its Undo is; or edit the <area>.cura files';

  @override
  CuraCodeKind get kind => CuraCodeKinds.project;

  @override
  List<CuraFile> get files => site == null ? const [] : const [(path: file, writes: true)];
  @override
  String? get newFiles => null;
  @override
  bool isNewFile(String path) => false;

  @override
  String? missing(String path) => path == file && site == null ? _closed : null;

  /// The whole file, while it is there: the source files' text is in it too.
  @override
  bool get holdsSources => site != null;

  @override
  String? text(String path) => path != file ? null : site?.text;

  @override
  Future<String?> put(String path, String? text) async {
    final s = site;
    if (s == null) return _closed;
    if (path != file) return 'there is no file $path here: $file is the project';
    if (text == null) return "$file can't be taken out";
    if (!host.free()) return AppCuraHost._covered;
    return s.put(text);
  }

  @override
  ({String path, int from, int to, String text})? get selection => site?.selection;

  @override
  Future<List<CuraProblem>> check() async => host._open ? _problems(site?.check() ?? const []) : const [];

  static List<CuraProblem> _problems(List<TextProblem> problems) =>
      [for (final p in problems) (path: file, line: p.line, column: null, message: '${p.message}', warning: false)];

  @override
  ({List<CuraProblem> problems, bool stale})? get ran => switch (site?.ran) {
        final r? => (problems: _problems(r.problems), stale: r.stale),
        null => null,
      };

  /// What each Apply came to, the latest last.
  final _said = <String>[];
  var _runs = 0;

  @override
  List<String> get log => _said;
  @override
  int get logged => _runs;

  @override
  Future<String?> run() async {
    final s = site, stopped = host._stoppedSince();
    if (s == null) return _closed;
    if (!host._open) return 'No score is open.';
    await host.c.betweenGestures(); // not inside the user's drag
    if (stopped()) return 'cancelled';
    if (site != s) return _closed;
    if (!host.free()) return AppCuraHost._covered;
    final (:refused, :said) = await host._counted(s.run);
    if (refused != null) return refused;
    _runs++;
    _said.add(said);
    if (_said.length > 40) _said.removeAt(0);
    return null;
  }

  static List<({String topic, String text})> _docs = const [];
  static Future<void>? _loading;

  static Future<void> _load() => _loading ??= rootBundle.loadString(laneScriptGuideAsset).then<void>((guide) {
        _docs = CuraTools.sections(LaneScriptApi.docs(guide));
      }, onError: (Object _) {
        _loading = null;
      });

  @override
  Future<void> prepare() => _load();
  @override
  List<String> get topics => [for (final d in _docs) d.topic];
  @override
  Future<String?> doc(String topic) async => [for (final d in _docs) if (d.topic == topic) d.text].firstOrNull;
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
  return text.length <= most ? text : '${CuraTools.clip(text, most)}…';
}
