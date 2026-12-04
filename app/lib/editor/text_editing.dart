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
  /// ([CuraData.rebase] over each module as the project holds it now, not its file, which can't
  /// always be written): [shown] may be a moment old. Its problems by line, else none; [changed]
  /// whether the project did (a comment alone changes only the text, which is saved).
  Future<({List<TextProblem> problems, bool changed})> apply(String draft, {required String shown}) async {
    final read = _read(draft, shown, laid: true);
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
  /// out), the state as they would make it, and the problems. [laid]: each changed module's data
  /// the project's as it holds it now with what the user changed laid over it (else as [draft]
  /// has it).
  ({List<TextProblem> problems, Map<ProjectModule, Object?> modules, ProjectState state}) _read(String draft, String shown, {bool laid = false}) {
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
    final current = state.copyWith(edits: c._editState);
    // [m], the user's from [w], over [module] as the project holds it now.
    Object? over(ProjectModule module, CuraModule w, CuraModule m) {
      final Map<String, Object?> data;
      try {
        data = module.write(current, (_, _, {compress = true}) {});
      } catch (_) {
        return m.data; // (not met: only the modules put elsewhere write files)
      }
      CuraDocument one(CuraModule m) => (fields: const <String, Object?>{}, modules: [m]);
      final now = (id: m.id, version: module.version, optional: m.optional, data: data);
      return CuraData.rebase(one(w), one(m), one(now)).modules.firstOrNull?.data;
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
        modules[module] = laid && w != null && m != null ? over(module, w, m) : m?.data;
      }
    }
    // Each read as a project's is, in turn, to find what is wrong in it; and, written back, what
    // the user changed that it doesn't read as written (a name it doesn't know, a choice it
    // doesn't offer: left out; a number past its range: read as the nearest).
    state = state.copyWith(edits: c._editState);
    for (final m in ProjectModules.all) {
      if (!modules.containsKey(m)) continue;
      try {
        state = m.read(JsonReader(modules[m], m.id), state, (_, {required limit}) => null);
      } on FormatException catch (e) {
        problems.add(_problem(draft, e.message));
        continue;
      }
      final mine = mineModules[m.id];
      if (mine == null) continue;
      final Map<String, Object?> written;
      try {
        written = m.write(state, (_, _, {compress = true}) {});
      } catch (_) {
        continue; // (not met: what reads, writes)
      }
      for (final (path, readAs) in _unread(wasModules[m.id]?.data, mine.data, written, const [])) {
        final name = [m.id, ...path].join('.');
        problems.add((
          line: _lineIn(draft, m.id, path),
          message: readAs == null ? Words('{name} isn’t read.', {'name': name}) : Words('{name} is read as {value}.', {'name': name, 'value': '$readAs'}),
        ));
      }
    }
    return (problems: problems, modules: modules, state: state);
  }

  /// What of [mine] (a module's data, or a field's, as the user wrote it, changed from [was]) the
  /// module doesn't read as written ([written]: what it read, written back): each field by its
  /// path, with the number it is read as (null: left out). Only what the user changed, and only
  /// text, a number, on or off: a list may be put in order as it is read, a field of fields left
  /// out where it says only what is so anyway (the MIDI view's look as it always is), text
  /// written another way (a colour), a number a little rounded.
  static Iterable<(List<String>, num?)> _unread(Object? was, Map<String, Object?> mine, Map<String, Object?> written, List<String> path) sync* {
    final w = was is Map<String, Object?> ? was : const <String, Object?>{};
    for (final MapEntry(:key, :value) in mine.entries) {
      if (w.containsKey(key) && CuraData.same(w[key], value)) continue;
      final at = [...path, key];
      switch ((value, written[key])) {
        case (final Map<String, Object?> v, final Map<String, Object?> r):
          yield* _unread(w[key], v, r, at);
        case (String() || num() || bool(), null) when value != '':
          yield (at, null);
        case (final num v, final num r) when (v - r).abs() > 1e-3 * math.max(1, v.abs()):
          yield (at, r);
        default:
          break;
      }
    }
  }

  /// The line (from 1) in [draft] of the field at [path] in module [module], or of the deepest
  /// of its fields found there (its heading where none is).
  static int _lineIn(String draft, String module, List<String> path) {
    var line = CuraData.lineOf(draft, module: module, field: path.first);
    if (line == null) return CuraData.lineOf(draft, module: module) ?? 1;
    final lines = draft.split(RegExp(r'\r\n?|\n'));
    int indent(String l) => l.length - l.trimLeft().length;
    var depth = indent(lines[line - 1]);
    for (final key in path.skip(1)) {
      final named = RegExp('^(?:${RegExp.escape(key)}|${RegExp.escape(jsonEncode(key))})(?:[ \t]|\$)');
      int? found;
      for (var i = line!; i < lines.length; i++) {
        final text = lines[i].trimLeft();
        if (text.isEmpty || text.startsWith('#')) continue;
        if (indent(lines[i]) <= depth) break;
        if (named.hasMatch(text)) {
          found = i + 1;
          break;
        }
      }
      if (found == null) break;
      line = found;
      depth = indent(lines[found - 1]);
    }
    return line!;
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
