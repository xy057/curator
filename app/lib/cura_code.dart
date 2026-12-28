/// Cura beside a code editor: a conversation over the code it holds ([CuraCodeRun], kept for what
/// the editor is of, so that opening it again carries on), the panel at the editor's right
/// ([CuraPanel]), and how Cura's changes land in the code ([putText]: a step of the editor's own
/// Undo, the user's caret kept, the typing after it a step of its own).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';
import 'package:score_engine/score_engine.dart';

import 'app_colors.dart';
import 'app_icons.dart';
import 'app_settings.dart';
import 'cura_chat.dart';
import 'cura_skills.dart';
import 'editor_controller.dart';
import 'l10n/l10n.dart';
import 'remote_ai.dart';
import 'settings_dialog.dart';
import 'ui_kit.dart';

// MARK: The code's text

/// A code editor's controller whose first typing after Cura's change ([putText]) starts a step
/// of its Undo of its own: re_editor would make it one step with Cura's while it is on the line
/// the caret was on.
class CuraCodeController extends CodeLineEditingControllerDelegate {
  CuraCodeController(CodeLineEditingController code) : super(delegate: code);

  var _split = false;

  @override
  void edit(TextEditingValue newValue) {
    // Only what changes the text: the caret moved isn't typing.
    if (_split && (!selection.isSameLine || newValue.text != startLine.text)) {
      _split = false;
      runRevocableOp(() => super.edit(newValue));
    } else {
      super.edit(newValue);
    }
  }
}

/// [code]'s text, its lines between \n whatever breaks it had.
String codeText(CodeLineEditingController code) {
  final lines = code.codeLines;
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].chunkParent) return code.text.replaceAll('\r\n', '\n');
  }
  return [for (var i = 0; i < lines.length; i++) lines[i].text].join('\n');
}

/// [text] in [code]'s place as one step of its Undo, the user's caret and selection kept where
/// they were in the text: on a line Cura's change keeps, on it as it is now; in what it changed,
/// with what both begin and end with there, else at the change's end. A fold whose lines it keeps
/// stays folded where re_editor keeps it, the next line shown closing it; nothing focused, nothing
/// scrolled to; the typing after it a step of its own
/// ([CuraCodeController]). The line (from 0, as shown) the change begins on; null: nothing
/// changed.
int? putText(CodeLineEditingController code, String text) {
  text = text.replaceAll('\r\n', '\n');
  // The lines as the text has them, folds open: where each line shown is in them, and each fold,
  // those in a fold too (a line, those under it hidden), where it begins and how many lines it takes.
  final lines = code.codeLines, was = <String>[], shown = <int>[], folds = <({int at, int length, CodeLine line})>[];
  void open(CodeLine line) {
    final at = was.length;
    was.add(line.text);
    for (final under in line.chunks) {
      open(under);
    }
    if (line.chunkParent) folds.add((at: at, length: was.length - at, line: line));
  }
  for (var i = 0; i < lines.length; i++) {
    shown.add(was.length);
    open(lines[i]);
  }
  if (was.join('\n') == text) return null;
  final now = text.split('\n'), kept = _kept(was, now);
  bool whole(({int at, int length, CodeLine line}) fold) {
    for (var k = 0; k < fold.length; k++) {
      if (kept[fold.at + k] < 0 || kept[fold.at + k] != kept[fold.at] + k) return false;
    }
    return true;
  }
  // One in a fold that opens is kept by itself where it is whole (re_editor keeps it so as one opens).
  final folding = {for (final f in folds) if (whole(f)) kept[f.at]: f.line};
  // Each line of the text's place among those shown. As the code changes re_editor reads its
  // chunks from the lines shown (CodeChunkController) and opens each fold on a line where none
  // begins, or one that ends past the next line, and again till none is: opened here first, so the
  // rows are those it shows.
  var out = <CodeLine>[];
  final row = List.filled(now.length, 0);
  while (true) {
    out = [];
    final heads = <int>[];
    for (var j = 0; j < now.length;) {
      row[j] = out.length;
      heads.add(j);
      if (folding[j] case final fold?) {
        final length = 1 + _under(fold);
        for (var k = 1; k < length; k++) {
          row[j + k] = out.length;
        }
        out.add(fold);
        j += length;
      } else {
        out.add(CodeLine(now[j++]));
      }
    }
    final chunks = {for (final c in const DefaultCodeChunkAnalyzer().run(CodeLines.of(out))) c.index: c};
    final opens = [for (var r = 0; r < out.length; r++) if (out[r].chunkParent && (chunks[r]?.canCollapse ?? true)) heads[r]];
    if (opens.isEmpty) break;
    opens.forEach(folding.remove);
  }
  (int, int) moved(int line, int offset) {
    if (kept[line] >= 0) return (kept[line], math.min(offset, now[kept[line]].length));
    // In what changed: from the line kept before it to the one after.
    var lo = line, hi = line;
    while (lo >= 0 && kept[lo] < 0) {
      lo--;
    }
    while (hi < was.length && kept[hi] < 0) {
      hi++;
    }
    final newLo = lo < 0 ? 0 : kept[lo] + 1, newHi = hi < was.length ? kept[hi] : now.length;
    if (newLo == newHi) return newHi < now.length ? (newHi, 0) : (now.length - 1, now.last.length);
    final old = was.sublist(lo + 1, hi).join('\n'), put = now.sublist(newLo, newHi).join('\n');
    var at = offset;
    for (var i = lo + 1; i < line; i++) {
      at += was[i].length + 1;
    }
    at = _across(old, put, at);
    var l = newLo;
    while (l < newHi - 1 && at > now[l].length) {
      at -= now[l++].length + 1;
    }
    return (l, at);
  }
  final keep = code.selection, base = moved(shown[keep.baseIndex], keep.baseOffset), extent = moved(shown[keep.extentIndex], keep.extentOffset);
  // Set whole, one step: replaceSelection would scroll to where it ends.
  code.runRevocableOp(() => code.value = CodeLineEditingValue(
        codeLines: CodeLines.of(out),
        selection: keep.copyWith(baseIndex: row[base.$1], baseOffset: base.$2, extentIndex: row[extent.$1], extentOffset: extent.$2),
      ));
  if (code is CuraCodeController) code._split = true;
  // The first line where the two part: one taken out, or lines put in, there.
  var same = 0;
  while (same < was.length && kept[same] == same) {
    same++;
  }
  return row[math.min(same, now.length - 1)];
}

/// How many lines [line] hides, folds in it with theirs.
int _under(CodeLine line) => line.chunks.fold(0, (n, under) => n + 1 + _under(under));

/// [at] in [old] where [put] took its place: what both begin and end with kept, so in it the
/// same; in what changed, its end (a character of two units kept whole).
int _across(String old, String put, int at) {
  bool low(String s, int i) => i >= 0 && i < s.length && (s.codeUnitAt(i) & 0xFC00) == 0xDC00;
  var start = 0, end = 0;
  while (start < old.length && start < put.length && old.codeUnitAt(start) == put.codeUnitAt(start)) {
    start++;
  }
  if (low(old, start) || low(put, start)) start--;
  while (end < old.length - start && end < put.length - start && old.codeUnitAt(old.length - 1 - end) == put.codeUnitAt(put.length - 1 - end)) {
    end++;
  }
  if (end > 0 && (low(old, old.length - end) || low(put, put.length - end))) end--;
  return at <= start ? at : at >= old.length - end ? at + put.length - old.length : put.length - end;
}

/// Each of [was]'s lines' place in [now], -1 where it changed: what both begin and end with,
/// and between them the most lines both have in the same order (where that is worth finding).
List<int> _kept(List<String> was, List<String> now) {
  final kept = List.filled(was.length, -1);
  var p = 0, q = 0;
  while (p < was.length && p < now.length && was[p] == now[p]) {
    kept[p] = p;
    p++;
  }
  while (q < was.length - p && q < now.length - p && was[was.length - 1 - q] == now[now.length - 1 - q]) {
    kept[was.length - 1 - q] = now.length - 1 - q;
    q++;
  }
  final n = was.length - p - q, m = now.length - p - q, w = m + 1;
  if (n == 0 || m == 0 || n * m > 1 << 20) return kept;
  final most = Uint32List((n + 1) * w); // most[i * w + j]: lines kept of was[p + i…] and now[p + j…]
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      most[i * w + j] = was[p + i] == now[p + j] ? most[(i + 1) * w + j + 1] + 1 : math.max(most[(i + 1) * w + j], most[i * w + j + 1]);
    }
  }
  for (var i = 0, j = 0; i < n && j < m;) {
    if (was[p + i] == now[p + j]) {
      kept[p + i++] = p + j++;
    } else if (most[(i + 1) * w + j] >= most[i * w + j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  return kept;
}

// MARK: What an editor gives

/// What an open code editor gives Cura: its code as [CuraCode] has it (its kind is the run's),
/// and how the editor shows it.
abstract class CodeSite extends CuraCode {
  @override
  CuraCodeKind get kind => throw UnsupportedError("the run's");

  /// Where its dialogs are asked from.
  BuildContext get context;

  /// What is open, in a line (put before each prompt).
  String get status;

  /// Whether nothing is over the editor (a dialog): Cura's changes and runs wait for none, they
  /// are refused.
  bool get free => ModalRoute.of(context)?.isCurrent ?? true;

  /// Shows [path] where Cura last changed it.
  void reveal(String path);

  /// Gives the code the keyboard.
  void focusCode();

  /// Shows Cura's panel, the keyboard left where it is: a question asked.
  void showCura();

  /// Stops a long run under way (LilyPond engraving, say) when Cura is stopped.
  void stop() {}
}

/// What each code Cura works on is, as its system text says it.
abstract final class CuraCodeKinds {
  static const extension = (
    name: 'extension',
    language: 'Lua: a Curator extension',
    about: 'An extension runs in the project open: its Lua (src/*.lua), and its connector (connect.json) wiring the sockets Curator '
        'calls (the project opening, a command, a lane, an export…) to the files\' functions: a function runs only when it is wired. '
        'extension.json says what it is. The docs are the guide to writing one and the API: sockets, ports, libraries; and the '
        "examples, Curator's own extensions. Run runs it in the project as it stands, not saved; Done keeps it and Cancel puts back "
        'what there was: both are the user\'s.',
    runs: true,
  );
  static const plugin = (
    name: 'plugin',
    language: 'Lua: a Curator plugin',
    about: 'A plugin runs in the app, whatever project is open: src/main.lua runs as it starts, adding commands, listening to the '
        "app's events, and reading and changing its settings and the project showing. plugin.json says what it is. The docs are the "
        "guide to writing one and the API: libraries, events, commands, settings; and the examples, Curator's own plugins. Run keeps "
        "it as it stands and starts it again, turned on; Done keeps it and Cancel puts back what there was: both are the user's.",
    runs: true,
  );
  static const lilyPond = (
    name: 'lilypond',
    language: 'LilyPond: a score Curator engraves',
    about: 'The score is its LilyPond: the main file and those it includes. Curator engraves it to show and play it. Its Scheme runs '
        'as LilyPond engraves, so only plain values and the functions docs/scheme lists are yours to add, and \\include only of its '
        'own files. Run engraves the score to verify edits when the user has enabled Cura Verify on a safe score; otherwise the user '
        'engraves it. The docs say what Curator reads of a score, its settings (curator.ly), the Scheme you may write, and LilyPond\'s '
        'words.',
    runs: true,
  );
  static const project = (
    name: 'project',
    language: "CuraScript: the project's file",
    about: "It is project.cura, the project's whole file as a save writes it, in the Instruments tab's Script panel: there, and "
        "changed, only while that is open, where its Undo is. Comments, layout and order are the user's and kept; each field the "
        "project changes is written again in its place. Run, it applies what was changed: each module changed goes into the "
        "project, all or nothing, one step of the project's Undo (script and view with no step); kind, score and recordings, and "
        "the pdf, lilypond, fonts, images, takes, stems, packages and extensiondata modules, aren't changed here. The <area>.cura "
        "files change the project at once, panel open or not. The docs are the lanes script's (the script module's text).",
    runs: true,
  );
}

// MARK: Cura over code

/// Cura's host over a code editor: no project's areas, only the code of the editor [site] is
/// (none while it is closed), and Lua over [controller]'s score where the code is a tab's.
class AppCodeHost extends CuraHost {
  AppCodeHost(CuraCodeKind kind, {this.controller, required this.onAsk, this.settings}) : code = AttachedCode(kind);

  final EditorController? controller;

  /// Where the user's memory is kept; null: none given.
  final AppSettings? settings;

  @override
  CuraMemory? get memory => settings?.curaMemoryView;
  final Future<String?> Function(String question, List<String> choices) onAsk;

  @override
  final AttachedCode code;

  /// The editor open on the code; null: none.
  CodeSite? get site => code.site;

  @override
  bool get project => false;
  @override
  List<CuraArea> get areas => const [];
  @override
  String get status => site?.status ?? '${code.kind.language}: its editor is closed';

  bool get _open => controller != null && controller!.score != null && controller!.curation != null && controller!.sync != null;
  @override
  LoadedScore? get score => _open ? controller!.score : null;
  @override
  ScoreTimeline? get timeline => _open ? controller!.timeline : null;
  @override
  BeatGrid? get beats => _open ? controller!.beats : null;

  @override
  List<CuraSkill> get skills => CuraSkills.of(code.kind);

  @override
  Object? read(String area) => null;
  @override
  Future<String?> write(String area, Map<String, Object?> data) async => 'there is no project here';
  @override
  Future<String?> ask(String question, List<String> choices) => onAsk(question, choices);
}

/// The code of the editor attached ([site]), of [kind]; nothing, and changes refused, while none
/// is (or a dialog is over it).
class AttachedCode extends CuraCode {
  AttachedCode(this.kind);
  @override
  final CuraCodeKind kind;
  CodeSite? site;

  /// Why nothing may change now; null: it may.
  String? get _closed => switch (site) {
        null => 'the editor is closed',
        final s when !s.free => 'not while a dialog is open over the editor: ask the user to close it',
        _ => null,
      };

  @override
  List<CuraFile> get files => site?.files ?? const [];
  @override
  String? get newFiles => site?.newFiles;
  @override
  bool isNewFile(String path) => site?.isNewFile(path) ?? false;
  @override
  String? text(String path) => site?.text(path);
  @override
  Future<String?> put(String path, String? text) async => _closed ?? await site!.put(path, text);
  @override
  ({String path, int from, int to, String text})? get selection => site?.selection;
  @override
  Future<List<CuraProblem>> check() async => await site?.check() ?? const [];
  @override
  ({List<CuraProblem> problems, bool stale})? get ran => site?.ran;
  @override
  List<String> get log => site?.log ?? const [];
  @override
  int get logged => site?.logged ?? 0;
  @override
  Future<String?> run() async => _closed ?? await site!.run();
  @override
  Future<void> prepare() => site?.prepare() ?? Future.value();
  @override
  List<String> get topics => site?.topics ?? const [];
  @override
  Future<String?> doc(String topic) async => await site?.doc(topic);
}

/// A conversation with Cura over the code of what an editor is of ([AppCodeHost]): its editor
/// attaches itself as it opens ([attach]) and goes as it closes, the conversation staying.
class CuraCodeRun extends CuraChat {
  CuraCodeRun(CuraCodeKind kind, {required super.settings, EditorController? controller})
      : super(confirmStop: ({required closing}) async => true) {
    host = AppCodeHost(kind, controller: controller, onAsk: ask, settings: settings);
  }

  @override
  late final AppCodeHost host;

  /// The prompt's field, given the keyboard by ⌘\ ([key]).
  final field = FocusNode(debugLabel: 'Cura code prompt');

  CodeSite? get site => host.site;

  @override
  void stopHost() => site?.stop();

  /// [site] open on the code: the one Cura reaches; its panel shown while a question waits.
  void attach(CodeSite site) {
    host.code.site = site;
    if (question != null) site.showCura();
    notifyListeners();
  }

  /// [site] closed (its Cancel or Done asked [mayClose] first, or quitting did): the run under way
  /// stops, reaching nothing now.
  void detach(CodeSite site) {
    if (host.code.site != site) return;
    host.code.site = null;
    if (busy) stop();
    if (_ending) return dispose();
    if (!_disposed) notifyListeners();
  }

  /// What it is over gone: it ends, once its editor has closed too (its panel is still drawn as
  /// the editor fades out).
  void end() {
    if (_disposed) return;
    site == null ? dispose() : _ending = true;
  }

  var _ending = false;

  /// A question shown where its editor is, its panel opened (closed, the question would wait
  /// unseen).
  @override
  Future<String?> ask(String question, List<String> choices) {
    final answer = super.ask(question, choices);
    site?.showCura();
    return answer;
  }

  /// Asked over its editor; none open, stopped.
  @override
  Future<bool> confirm({required bool closing}) async {
    final c = site?.context;
    return c == null || !c.mounted || await confirmStopCura(c, closing: closing);
  }

  @override
  String? get selection {
    final s = site?.selection;
    if (s == null || s.text.trim().isEmpty) return null;
    final text = s.text.length > 4000 ? '${CuraTools.clip(s.text, 4000)}…' : s.text;
    return '${s.path} ${s.from == s.to ? 'line ${s.from}' : 'lines ${s.from}-${s.to}'}:\n$text';
  }

  /// ⌘\ in its editor: the panel shown ([show]) and the prompt given the keyboard; from the
  /// prompt, the code.
  void key({required bool shown, required VoidCallback show}) {
    if (!shown) show();
    if (shown && field.hasFocus) return site?.focusCode();
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (field.context != null) field.requestFocus();
      })
      ..scheduleFrame();
  }

  var _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    host.code.site = null;
    field.dispose();
    super.dispose();
  }
}

/// The conversations Cura has over code, kept for what each editor is of: an extension's and the
/// LilyPond score's by its tab, a plugin's by the app's plugins.
abstract final class CuraCodeRuns {
  /// The app's settings, set as it starts; none (tests), no conversation.
  static AppSettings? settings;

  static final _runs = Expando<Map<String, CuraCodeRun>>();

  /// [owner]'s conversation [key] over code of [kind], made the first time; null while AI is
  /// hidden. Made while the user's own agent takes Cura's place too, for an editor open as it is
  /// turned off: the editors show it only while Cura's harness is on ([RemoteAi.harness]), as it
  /// tells them ([CuraChat] notifies as the switch turns).
  static CuraCodeRun? of(Object owner, String key, CuraCodeKind kind, {EditorController? controller}) {
    final settings = CuraCodeRuns.settings;
    if (settings == null || RemoteAi.hidden) return null;
    return (_runs[owner] ??= {})[key] ??= CuraCodeRun(kind, settings: settings, controller: controller);
  }

  /// [owner] gone: its conversations end ([CuraCodeRun.end]).
  static void forget(Object owner) {
    for (final run in _runs[owner]?.values ?? const <CuraCodeRun>[]) {
      run.end();
    }
    _runs[owner] = null;
  }
}

// MARK: The panel

/// Cura's panel at a code editor's right, for [run]: the conversation, a question, the prompt (↩
/// sends, ⇧↩ a new line, Esc goes back to the code), what is selected said to go with it; a call
/// that changed a file clicked shows the change.
class CuraPanel extends StatefulWidget {
  const CuraPanel({super.key, required this.run, this.onClose});
  final CuraCodeRun run;
  final VoidCallback? onClose;

  /// As wide as the editors' Reference and Help.
  static const width = 340.0;

  @override
  State<CuraPanel> createState() => _CuraPanelState();
}

class _CuraPanelState extends State<CuraPanel> {
  CuraCodeRun get _run => widget.run;

  @override
  void initState() {
    super.initState();
    _run.addListener(_changed);
  }

  @override
  void didUpdateWidget(CuraPanel old) {
    super.didUpdateWidget(old);
    if (old.run == widget.run) return;
    old.run.removeListener(_changed);
    _run.addListener(_changed);
  }

  @override
  void dispose() {
    _run.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// An edit's line: shows the file it changed.
  VoidCallback? _tap(CuraLine line) {
    if (line.kind != CuraLineKind.called || !line.text.startsWith('edit ')) return null;
    final path = line.text.substring(5).trim(), site = _run.site;
    if (site == null || !site.files.any((f) => f.path == path)) return null;
    return () => site.reveal(path);
  }

  /// The prompt's keys first (↩ sends it; the commands' picker), then Esc goes back to the code.
  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (CuraPromptField.onKey(_run, event) == KeyEventResult.handled) return KeyEventResult.handled;
    if (isComposing(_run.draft)) return KeyEventResult.ignored;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      _run.site?.focusCode();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        height: 40,
        color: colors.chrome,
        padding: const EdgeInsets.only(left: 14, right: 4),
        child: Row(children: [
          Text('Cura'.tr, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: colors.text)),
          const Spacer(),
          ToolbarButton(icon: AppIcon.add.of(context), tooltip: 'New Conversation'.tr, onPressed: _run.busy || _run.lines.isEmpty ? null : _run.clear),
          if (widget.onClose case final close?) ToolbarButton(icon: AppIcon.close.of(context), tooltip: 'Close'.tr, onPressed: close),
        ]),
      ),
      Divider(height: 1, color: colors.line),
      Expanded(child: CuraLines(chat: _run, onTap: _tap)),
      if (_run.question case final q?) ...[
        Divider(height: 1, color: colors.line),
        Flexible(child: CuraQuestionView(chat: _run, q: q)),
      ],
      Divider(height: 1, color: colors.line),
      _prompt(context),
    ]);
  }

  Widget _prompt(BuildContext context) {
    final colors = context.colors, ready = _run.ready;
    final selected = ready && _run.question == null && _run.selection != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Over the prompt, as the panel's foot is the window's: the commands being typed.
        CuraCommandList(chat: _run),
        Row(children: [
          Expanded(
            child: ready
                ? Focus(onKeyEvent: _key, child: CuraPromptField(chat: _run, focusNode: _run.field, maxLines: 8))
                : Text(_run.settings.curaOwnAgent ? 'Your own agent is on.'.tr : 'Choose Cura’s model in Settings ▸ Cura.'.tr,
                    style: TextStyle(fontSize: 13, color: colors.textMuted)),
          ),
          if (!ready)
            TextButton(onPressed: () => unawaited(showSettingsDialog(context, _run.settings, page: 'Cura')), child: Text('Settings…'.tr)),
          if (_run.busy) ...[
            const SizedBox(width: 6),
            SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: colors.textMuted)),
            const SizedBox(width: 4),
            TextButton(onPressed: _run.stop, child: Text('Stop'.tr)),
          ],
        ]),
        if (selected)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('With the selection'.tr, style: TextStyle(fontSize: 12, color: colors.textMuted)),
          ),
      ]),
    );
  }
}
