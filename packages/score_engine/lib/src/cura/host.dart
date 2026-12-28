/// Curator as Cura reaches it: the one way Cura's tools reach anything. The app gives one over
/// the project showing; the engine's test gives one of its own.
library;

import 'dart:async';

import '../beat_grid.dart';
import '../curated_scene.dart';
import '../lane_macro.dart';
import '../lane_script.dart';
import '../scroll_map.dart';

/// A part of Curator Cura reads, and writes when [writes]: its [name] as the tools take it
/// ("playermap"), [about] it in a few words; [core]: named with [about] in the system text (the
/// rest by name, `read ?` saying what each holds).
typedef CuraArea = ({String name, String about, bool writes, bool core});

/// A file of a host's code ([CuraCode]): its [path] as the tools take it ("src/main.lua"), and
/// whether Cura may change it.
typedef CuraFile = ({String path, bool writes});

/// What is wrong in code: its file, line and column (from 1) where known, what, and whether it is
/// only a warning.
typedef CuraProblem = ({String? path, int? line, int? column, String message, bool warning});

/// What a host's code is, the same in every session of a build (the cached system text says it):
/// its [name] as Curator's statistics count it ("extension"), its [language] as the user knows it
/// ("Lua: a Curator extension"), [about] it in a paragraph (what it is, how it runs, what the docs
/// hold, what is the user's to do), and whether Cura may run it ([runs]).
typedef CuraCodeKind = ({String name, String language, String about, bool runs});

/// A recipe for a kind of task, the same in every session of a build (the system text lists each
/// [name] with [when]): its [name] as read takes it (`read skill instruments`), [when] it fits in
/// a few words, and its [text]: what to change where, the syntax, a worked example or two, what to
/// check.
typedef CuraSkill = ({String name, String when, String text});

/// How the user would have Cura answer and work (Settings ▸ Cura), fixed for a session (the system
/// text says it): in [language] (its name in English; null: the user's own), in full where
/// [detailed] (else briefly), and a change said and agreed before it is made where [askFirst] (the
/// session refusing one before the user has answered).
typedef CuraPrefs = ({String? language, bool detailed, bool askFirst});

/// The user's memory: notes they keep for every conversation, in any project, given first with a
/// conversation's first prompt (and again where they changed); the host's while it is on.
abstract class CuraMemory {
  /// Notes at most (the host's to keep to, those off counted too), and characters a note.
  static const most = 40, chars = 300;

  /// The notes that are on, in order: each its [id] (kept while it is there) and its [text], a
  /// line.
  List<({int id, String text})> get notes;

  /// [text] (a line, [chars] at most) as note [id], or a new one after the others where [id] is
  /// null; note [id] taken out where [text] is null. Null when done, else why not (for the model:
  /// "there is no note m5", "memory is full…").
  String? put(int? id, String? text);
}

/// Code a host has Cura work on, as its editor holds it (not yet saved): the same object for a
/// session's life, the editor behind it coming and going (while it is closed, no files, and
/// [put] and [run] refuse). It reaches no file but its own, and no shell or network.
abstract class CuraCode {
  CuraCodeKind get kind;

  /// The files, in the order the editor lists them.
  List<CuraFile> get files;

  /// How a new file is named, for the model (`src/<name>.lua`); null: none can be made.
  String? get newFiles => null;

  /// Whether [path] is a free name a new file may take.
  bool isNewFile(String path) => false;

  /// Why [path] isn't one of its files now, where it can say (its editor is closed); null: it
  /// isn't one.
  String? missing(String path) => null;

  /// Whether its files hold the host's source files' text too (the project's whole file): a find
  /// in no one file leaves the source files out, which would say each thing twice.
  bool get holdsSources => false;

  /// [path]'s text, lines between \n; null: no such file.
  String? text(String path);

  /// [text] in [path]'s place (a new path: a file made; null: the file taken out), a step of the
  /// editor's own Undo where it has one: null when done, else why not (in English, for the model).
  Future<String?> put(String path, String? text);

  /// What the user selected in the code, said with a prompt; null: nothing.
  ({String path, int from, int to, String text})? get selection => null;

  /// What is wrong with the code as it stands, found without running anything.
  Future<List<CuraProblem>> check();

  /// What running it found, as it last ran (engraved, was read in); [stale]: the code changed
  /// since. Null: it hasn't.
  ({List<CuraProblem> problems, bool stale})? get ran => null;

  /// What running printed, the latest last; [logged]: lines ever printed (so that a run's own are
  /// told apart from the log's last ones).
  List<String> get log => const [];
  int get logged => log.length;

  /// Runs it as the editor's Run does (only asked where [CuraCodeKind.runs]): null when done,
  /// else why not.
  Future<String?> run() async => "it doesn't run here";

  /// The docs' topics ("reference/libraries/score", "examples/chapters/src/main.lua"), and each.
  /// [prepare] waits for bundled docs to finish loading on cold start before [topics] is read.
  Future<void> prepare() async {}
  List<String> get topics => const [];
  Future<String?> doc(String topic) async => null;
}

/// Curator as Cura reaches it, and the only way it reaches anything: a host takes no path, web
/// address, process or DAW from the model (a path only when it names one of its own [code]'s
/// files), never gives a key or a file's path on the disk, and refuses what would reach past the
/// project showing, the app's own settings and the code in the editor. Each change it makes is all
/// or nothing.
abstract class CuraHost {
  /// The areas, the same in every session of a build: they are in the system text, which is
  /// cached.
  List<CuraArea> get areas;

  /// What is open now, in a line under 200 characters (the project, its kind, bars, parts, the
  /// tab, the playhead, what is selected): put before each prompt.
  String get status;

  /// What Lua's `score` library reads; null while no score is open.
  LoadedScore? get score;
  ScoreTimeline? get timeline;
  BeatGrid? get beats;

  /// Area [area] as it is now: JSON's values (shown as CuraScript), or text (the lanes as a
  /// script); null: none in this project.
  Object? read(String area);

  /// [data] put in area [area] in place of what [read] gave (Cura merged the change into it), all
  /// or nothing: null when done, else what is wrong, in English, for the model.
  Future<String?> write(String area, Map<String, Object?> data);

  /// Lanes [script] checked, then run unless [check], all or nothing (one that hears the
  /// recording waits for it): its problems by line; [changed] whether the lanes did.
  Future<({List<LaneScriptProblem> problems, bool changed})> lanes(String script, {bool check = false}) async =>
      throw const FormatException('there is no project here');

  /// Runs app command [id] (one of CuraTools.commands): null when done, else why not ("not now").
  Future<String?> command(String id) async => 'there is no project here';

  /// Whether it is a project's (its areas, lanes, commands and macros); else only [code]'s.
  bool get project => true;

  /// The code Cura works on in an editor; null: none.
  CuraCode? get code => null;

  /// The areas that are the project's source, as its file saves them, the same in every session
  /// of a build (the system text names them): each that holds fields ([read] a map) is a file Cura
  /// reads, finds in and edits as text, `<area>.cura`, put back as [write] puts the area.
  Set<String> get sources => const {};

  /// What [area]'s source file says first, as comments, a line each: what isn't in the file and
  /// where it is (the score's own names, a help topic).
  List<String> note(String area) => const [];

  /// Whether Curator drives a DAW's transport now (Attacca): then none of CuraTools.transport is
  /// run, which would move it.
  bool get drivesDaw => false;

  /// Macro [name] run as ⌃1–9 runs one, [asked] the bars it asks for; with [check], only its
  /// problems. An ArgumentError for a macro there isn't.
  Future<({List<MacroProblem> problems, bool changed})> macro(String name, {String? asked, bool check = false}) async =>
      throw ArgumentError('there are no macros');

  /// Asks the user [question], offering [choices] (none: their own words); null when they give
  /// no answer.
  Future<String?> ask(String question, List<String> choices);

  /// The help topics the host has of its own ("settings": each setting's values), and each one;
  /// null: none.
  List<String> get topics => const [];
  String? help(String topic) => null;

  /// The host's skills, the same in every session of a build: the system text lists them.
  List<CuraSkill> get skills => const [];

  /// The user's memory, the same in every conversation and project; null while it is off (the
  /// session made then has no memory tool, no note of it in its system text).
  CuraMemory? get memory => null;

  /// A prompt's work begins and ends: what changes in between may be one Undo step (the host's
  /// choice).
  void begin() {}
  void end() {}

  /// A call of the user's own agent's begins and ends ([CuraMcp]): what changes in between may be
  /// one Undo step, as a prompt's work; by default [begin] and [end]. A host keeping a prompt's
  /// own (its mark, a question it lets go at its end) keeps a call's apart: a call may come while
  /// a prompt is still under way, one turned on as the other goes off.
  void beginCall() => begin();
  void endCall() => end();

  /// Whether what runs now is a call of the user's own agent's: [CuraMcp] makes each in a zone of
  /// its own ([inCall]), so that a host counts the steps a call records apart from a prompt's,
  /// the two under way at once (as the switch turns) each joining only its own.
  static bool get calling => Zone.current[_callKey] == true;

  /// [body] run as a call of the user's own agent's ([calling]), its awaits too.
  static R inCall<R>(R Function() body) => runZoned(body, zoneValues: {_callKey: true});
  static final _callKey = Object();
}
