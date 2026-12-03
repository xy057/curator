/// Cura beside a code editor: a conversation over the code it holds ([CuraCodeRun], kept for what
/// the editor is of, so that opening it again carries on), the panel at the editor's right
/// ([CuraPanel]), and how Cura's changes land in the code ([putText]: a step of the editor's own
/// Undo, the user's caret kept, the typing after it a step of its own).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';
import 'package:score_engine/score_engine.dart';

import 'app_colors.dart';
import 'app_icons.dart';
import 'app_settings.dart';
import 'cura_chat.dart';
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

/// [text] in [code]'s place as one step of its Undo: the least that makes it (what both begin and
/// end with kept), the user's caret and selection kept with the text around them, nothing
/// focused; the typing after it a step of its own ([CuraCodeController]). The line (from 0) the
/// change begins on; null: nothing changed.
int? putText(CodeLineEditingController code, String text) {
  text = text.replaceAll('\r\n', '\n');
  final before = codeText(code);
  if (before == text) return null;
  final lines = code.codeLines;
  var folded = false;
  for (var i = 0; i < lines.length && !folded; i++) {
    folded = lines[i].chunkParent;
  }
  if (folded) {
    // Folded lines aren't the text's: put whole.
    code.text = text;
    if (code is CuraCodeController) code._split = true;
    return 0;
  }
  bool low(String s, int i) => i >= 0 && i < s.length && (s.codeUnitAt(i) & 0xFC00) == 0xDC00;
  var start = 0, end = 0;
  while (start < before.length && start < text.length && before.codeUnitAt(start) == text.codeUnitAt(start)) {
    start++;
  }
  if (low(before, start) || low(text, start)) start--; // a character of two units kept whole
  while (end < before.length - start && end < text.length - start && before.codeUnitAt(before.length - 1 - end) == text.codeUnitAt(text.length - 1 - end)) {
    end++;
  }
  if (end > 0 && (low(before, before.length - end) || low(text, text.length - end))) end--;
  final put = text.substring(start, text.length - end), grows = text.length - before.length;
  // The user's selection, its ends moved with the text around them.
  final starts = _starts(before), keep = code.selection;
  int at(int index, int offset) => (index < starts.length ? starts[index] : before.length) + offset;
  int moved(int i) => i <= start ? i : i >= before.length - end ? i + grows : start + put.length;
  final base = moved(at(keep.baseIndex, keep.baseOffset)), extent = moved(at(keep.extentIndex, keep.extentOffset));
  final from = _position(starts, start), to = _position(starts, before.length - end);
  code.replaceSelection(put, CodeLineSelection(baseIndex: from.$1, baseOffset: from.$2, extentIndex: to.$1, extentOffset: to.$2));
  final after = _starts(text), b = _position(after, base), e = _position(after, extent);
  code.selection = CodeLineSelection(baseIndex: b.$1, baseOffset: b.$2, extentIndex: e.$1, extentOffset: e.$2);
  if (code is CuraCodeController) code._split = true;
  return from.$1;
}

/// Where each line of [text] starts.
List<int> _starts(String text) => [0, for (var i = 0; i < text.length; i++) if (text.codeUnitAt(i) == 10) i + 1];

/// [at] as a line and an offset in it.
(int, int) _position(List<int> starts, int at) {
  var lo = 0, hi = starts.length - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    starts[mid] <= at ? lo = mid : hi = mid - 1;
  }
  return (lo, at - starts[lo]);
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
        'own files. The docs say what Curator reads of a score, its settings (curator.ly), the Scheme you may write, and LilyPond\'s '
        'words.',
    runs: false,
  );
  static const lanes = (
    name: 'script',
    language: 'a lanes script',
    about: "Its editor is the Instruments tab's Script panel: the script changes and runs only while that is open, where its Undo "
        "is (run lanes changes the lanes whenever). It says which instruments' staves show when, a statement a line. Run, it "
        "changes the project's lanes, one step of the project's Undo. The docs are its guide and every statement.",
    runs: true,
  );
}

// MARK: Cura over code

/// Cura's host over a code editor: no project's areas, only the code of the editor [site] is
/// (none while it is closed), and Lua over [controller]'s score where the code is a tab's.
class AppCodeHost extends CuraHost {
  AppCodeHost(CuraCodeKind kind, {this.controller, required this.onAsk}) : code = AttachedCode(kind);

  final EditorController? controller;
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
  List<String> get topics => site?.topics ?? const [];
  @override
  Future<String?> doc(String topic) async => await site?.doc(topic);
}

/// A conversation with Cura over the code of what an editor is of ([AppCodeHost]): its editor
/// attaches itself as it opens ([attach]) and goes as it closes, the conversation staying.
class CuraCodeRun extends CuraChat {
  CuraCodeRun(CuraCodeKind kind, {required super.settings, EditorController? controller})
      : super(confirmStop: ({required closing}) async => true) {
    host = AppCodeHost(kind, controller: controller, onAsk: ask);
  }

  @override
  late final AppCodeHost host;

  /// The prompt's field, given the keyboard by ⌘\ ([key]).
  final field = FocusNode(debugLabel: 'Cura code prompt');

  CodeSite? get site => host.site;

  /// [site] open on the code: the one Cura reaches.
  void attach(CodeSite site) {
    host.code.site = site;
    notifyListeners();
  }

  /// [site] closed (its Cancel or Done asked [mayClose] first).
  void detach(CodeSite site) {
    if (host.code.site != site) return;
    host.code.site = null;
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
    final text = s.text.length > 4000 ? '${s.text.substring(0, 4000)}…' : s.text;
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
  /// hidden.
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

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      _run.site?.focusCode();
      return KeyEventResult.handled;
    }
    return CuraPromptField.onKey(_run, event);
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
        Row(children: [
          Expanded(
            child: ready
                ? Focus(onKeyEvent: _key, child: CuraPromptField(chat: _run, focusNode: _run.field, maxLines: 8))
                : Text('Choose Cura’s model in Settings ▸ Cura.'.tr, style: TextStyle(fontSize: 13, color: colors.textMuted)),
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
