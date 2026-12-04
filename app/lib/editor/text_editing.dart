part of '../editor_controller.dart';

/// What is wrong with the project's file as the user wrote it: its [line] (from 1), and what.
typedef TextProblem = ({int line, Words message});

/// The project's file in CuraScript as text, as the Script panel shows it and Cura edits it as
/// `project.cura`: what a save would write now ([now]), over the text as the user last had it
/// ([ProjectState.text]); and what they changed in it put into the project ([apply]).
class TextEditing {
  TextEditing._(this._editor);

  final EditorController _editor;

  /// The text the user changed in the Script panel and hasn't applied, with the file as it was
  /// given them ([apply]'s `shown`): kept while the panel is closed and taken up again as it
  /// opens, asked about before quitting or closing the project. Null: none. Not saved.
  final unapplied = ValueNotifier<({String shown, String text})?>(null);

  /// The file as a save would write it now ([EditorController.fileText]); null: no project.
  String? get now => _editor.fileText();

  /// The modules put in place elsewhere than from the file: those with files of their own, the
  /// recordings', the PDF's layout, the extensions' from packages.
  static final _elsewhere = {
    for (final m in [
      ProjectModules.pdf, ProjectModules.lilypond, ProjectModules.fonts, ProjectModules.images, ProjectModules.takes, //
      ProjectModules.stems, ProjectModules.packages, ProjectModules.extensionData,
    ])
      m.id,
  };

  /// [draft], the file as the user edited it from [shown] (as it was given them: [now]): its
  /// problems by line, found without changing anything.
  List<TextProblem> check(String draft, {required String shown}) => _read(draft, shown).problems;

  /// What the user changed from [shown] in [draft] put into the project: each module, all or
  /// nothing, the edits one Undo step (the script and the view as they are put, no step); [draft]
  /// then the file's text as the user last had it, which a save keeps where it still says the
  /// same. What the project changed since [shown] stays, but where the user changed the same
  /// ([CuraData.rebase]): [shown] may be a moment old. Its problems by line, else none; [changed]
  /// whether the project did (a comment alone changes only the text, which is saved).
  Future<({List<TextProblem> problems, bool changed})> apply(String draft, {required String shown}) async {
    String? current;
    try {
      current = now;
    } catch (_) {
      // (The file can't be written now, an image on the score missing: put over [shown].)
    }
    final read = _read(draft, shown, now: current);
    if (read.problems.isNotEmpty || draft == shown) return (problems: read.problems, changed: false);
    final c = _editor;
    final revision = c.editRevision.value;
    final edits = {
      for (final MapEntry(key: m, value: json) in read.modules.entries)
        if (m != ProjectModules.script && m != ProjectModules.view) m: json,
    };
    if (edits.isNotEmpty) {
      if (await c.applyModules(edits) case final problem?) {
        return (problems: [_problem(draft, problem)], changed: false);
      }
    }
    if (c.score == null) return (problems: const <TextProblem>[], changed: false);
    if (read.state.script != c.lanes._script && read.modules.containsKey(ProjectModules.script)) c.lanes.script = read.state.script;
    // The view: only what the user changed in it is there to put ([_read]).
    final viewed = (c.staffSpace, c.anchors.grid, c.anchors.snapToOnsets, c.playback.time.value);
    if (read.modules.containsKey(ProjectModules.view)) {
      final view = read.state.view;
      if (view.staffSpace case final space?) c.setStaffSpace(space.clamp(EditorController.minStaffSpace, EditorController.maxStaffSpace));
      c.anchors._restoreView(view);
      if ((c.anchors.grid, c.anchors.snapToOnsets) != (viewed.$2, viewed.$3)) c._changed();
      if (view.time case final time? when time != c.playback.time.value) c.playback.seek(time);
    }
    final edited = c.editRevision.value != revision;
    final before = c._text;
    c._text = draft;
    if (!edited && draft != before) c.editRevision.value++; // (the text alone: saved, as a change is)
    final changed = edited || viewed != (c.staffSpace, c.anchors.grid, c.anchors.snapToOnsets, c.playback.time.value);
    return (problems: const <TextProblem>[], changed: changed);
  }

  /// [draft] read against [shown]: the modules the user changed, each one's data (null: taken
  /// out), the state as they would make it, and the problems. Each changed module's data is the
  /// project's as [now] has it with what the user changed laid over it (null: as [draft] has it).
  ({List<TextProblem> problems, Map<ProjectModule, Object?> modules, ProjectState state}) _read(String draft, String shown, {String? now}) {
    final c = _editor;
    var state = c.projectState;
    final problems = <TextProblem>[];
    final CuraDocument mine, was;
    try {
      mine = CuraData.read(draft);
      was = CuraData.read(shown);
    } on FormatException catch (e) {
      return (problems: [_problem(draft, e.message)], modules: const {}, state: state);
    }
    Map<String, CuraModule>? laid;
    if (now != null && now != shown) {
      try {
        laid = {for (final m in CuraData.rebase(was, mine, CuraData.read(now)).modules) m.id: m};
      } on FormatException {
        // (Not met: Curator writes what reads.)
      }
    }
    // What the file is, its score and recordings: the project's own (which wrote it: any).
    for (final key in {...was.fields.keys, ...mine.fields.keys}) {
      if (key == 'writer' || was.fields.containsKey(key) == mine.fields.containsKey(key) && CuraData.same(was.fields[key], mine.fields[key])) continue;
      problems.add((line: CuraData.lineOf(draft, field: key) ?? 1, message: Words('{name} can’t be changed here.', {'name': key})));
    }
    final known = {for (final m in ProjectModules.all) m.id: m};
    final wasModules = {for (final m in was.modules) m.id: m}, mineModules = {for (final m in mine.modules) m.id: m};
    final modules = <ProjectModule, Object?>{};
    for (final id in {...wasModules.keys, ...mineModules.keys}) {
      final (w, m) = (wasModules[id], mineModules[id]);
      // (Whether it may go unread is a save's to write.)
      if (w != null && m != null && w.version == m.version && CuraData.same(w.data, m.data)) continue;
      final line = CuraData.lineOf(draft, module: id) ?? 1;
      final module = known[id];
      if (module == null) {
        problems.add((line: line, message: w == null ? Words('There is no module {name}.', {'name': id}) : Words('{name} is a newer Curator’s.', {'name': id})));
      } else if (_elsewhere.contains(id) || c.foreign.containsKey(id)) {
        problems.add((line: line, message: Words('{name} can’t be changed here.', {'name': id})));
      } else if (m != null && m.version != module.version) {
        problems.add((line: line, message: Words('{name} is version {version}.', {'name': id, 'version': module.version})));
      } else if (module == ProjectModules.view && w != null && m != null) {
        // The view the user changed, no more: the playhead and the grid move with no edit, so
        // the file's may be a moment old, and putting it all would move them back.
        modules[module] = {
          for (final MapEntry(:key, :value) in m.data.entries)
            if (!w.data.containsKey(key) || !CuraData.same(w.data[key], value)) key: value,
        };
      } else {
        modules[module] = laid == null ? m?.data : laid[id]?.data;
      }
    }
    // Each read as a project's is, in turn, to find what is wrong in it.
    state = state.copyWith(edits: c._editState);
    for (final m in ProjectModules.all) {
      if (!modules.containsKey(m)) continue;
      try {
        state = m.read(JsonReader(modules[m], m.id), state, (_, {required limit}) => null);
      } on FormatException catch (e) {
        problems.add(_problem(draft, e.message));
      }
    }
    return (problems: problems, modules: modules, state: state);
  }

  /// [message], CuraScript's ("line 4: …") or a module's ("The project is damaged: display.transition
  /// is …"), as a problem at its line in [draft]: the field it names (the module's heading where
  /// it names none there).
  static TextProblem _problem(String draft, String message) {
    if (RegExp(r'^line (\d+): (.*)$', dotAll: true).firstMatch(message) case final m?) return (line: int.parse(m[1]!), message: Words(m[2]!));
    final said = message.replaceFirst('The project is damaged: ', '');
    final path = RegExp(r'^([a-z][a-z0-9-]*)\.([^.\[\s]+)').firstMatch(said);
    final line = path == null ? null : CuraData.lineOf(draft, module: path[1], field: path[2]) ?? CuraData.lineOf(draft, module: path[1]);
    return (line: line ?? 1, message: Words(said));
  }
}
