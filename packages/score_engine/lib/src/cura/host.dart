/// Curator as Cura reaches it: the one way Cura's tools reach anything. The app gives one over
/// the project showing; the engine's test gives one of its own.
library;

import '../beat_grid.dart';
import '../curated_scene.dart';
import '../lane_macro.dart';
import '../lane_script.dart';
import '../scroll_map.dart';

/// A part of Curator Cura reads, and writes when [writes]: its [name] as the tools take it
/// ("playermap"), [about] it in a few words; [core]: named with [about] in the system text (the
/// rest by name, `read ?` saying what each holds).
typedef CuraArea = ({String name, String about, bool writes, bool core});

/// Curator as Cura reaches it, and the only way it reaches anything: a host takes no path, web
/// address, process or DAW from the model, never gives a key or a file's path, and refuses what
/// would reach past the project showing and the app's own settings. Each change it makes is all or
/// nothing.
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
  Future<({List<LaneScriptProblem> problems, bool changed})> lanes(String script, {bool check = false});

  /// Runs app command [id] (one of CuraTools.commands): null when done, else why not ("not now").
  Future<String?> command(String id);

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

  /// A prompt's work begins and ends: what changes in between may be one Undo step (the host's
  /// choice).
  void begin() {}
  void end() {}
}
