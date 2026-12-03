/// Cura in a project's tab: a conversation run in the background ([CuraRun], one a tab), and the
/// bar it is asked from over the editor ([CuraBar]: Edit ▸ Cura…, `\`, the timeline's button),
/// slim, or opened out to the conversation.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart';

import 'ai_providers.dart';
import 'ai_usage.dart';
import 'app_colors.dart';
import 'app_icons.dart';
import 'app_settings.dart';
import 'cura_host.dart';
import 'dialog_kit.dart';
import 'editor_controller.dart';
import 'error_text.dart';
import 'l10n/l10n.dart';
import 'markdown_text.dart';
import 'settings_dialog.dart';
import 'ui_kit.dart';

/// A line of what the bar shows of a conversation: the user's [prompt] (or an answer to a
/// question), the model's words, a call, its plan, a question, a helper's report, how a run
/// ended short of done, what went wrong.
enum CuraLineKind { prompt, said, called, plan, asked, report, ended, failed }

typedef CuraLine = ({CuraLineKind kind, String text, int depth});

/// A tab's conversation with Cura over its project ([AppCuraHost]): run in the background, so
/// the bar may close and the user go on; a question back opens it. The session is made at the
/// first prompt with the settings then (Settings ▸ Cura), and again at the next one after they
/// change (another model can't take the history).
class CuraRun extends ChangeNotifier {
  CuraRun(this.controller,
      {required this.settings,
      required String Function() title,
      required VoidCallback? Function(String id) commandOf,
      bool Function()? free,
      required this.confirmStop,
      this.onAsked,
      this.onFinished}) {
    host = AppCuraHost(controller, settings: settings, title: title, commandOf: commandOf, onAsk: _ask, free: free ?? () => true, onEnd: _letGo);
    _runs[controller] = this;
  }

  final EditorController controller;
  final AppSettings settings;
  late final AppCuraHost host;

  /// Asks whether to stop a run under way (true: stop it): to quit when [closing] is false,
  /// else to close the tab.
  final Future<bool> Function({required bool closing}) confirmStop;

  /// Cura asked the user something.
  final VoidCallback? onAsked;

  /// A prompt's run ended.
  final VoidCallback? onFinished;

  static final _runs = Expando<CuraRun>();

  /// [controller]'s tab's, once it has one.
  static CuraRun? of(EditorController controller) => _runs[controller];

  /// What is typed and not yet sent.
  final draft = TextEditingController();

  /// The most lines kept: past them the oldest go.
  static const mostLines = 400;

  CuraSession? _session;
  ({String key, int budget, bool helpers, bool helpersWrite, String instructions})? _made;
  AiClient? _client;
  final _lines = <CuraLine>[];
  var _busy = false, _disposed = false;
  ({String question, List<String> choices})? _question;
  Completer<String?>? _answer;

  late final List<CuraLine> lines = UnmodifiableListView(_lines);
  bool get busy => _busy;

  /// What Cura asks now, waiting for the answer.
  ({String question, List<String> choices})? get question => _question;

  /// Whether a model is chosen to ask (Settings ▸ Cura).
  bool get ready => settings.curaAi != null;

  void _add(CuraLineKind kind, String text, [int depth = 0]) {
    // A plan is said whole: in place of the one just before it.
    if (kind == CuraLineKind.plan && _lines.lastOrNull?.kind == CuraLineKind.plan && _lines.last.depth == depth) _lines.removeLast();
    _lines.add((kind: kind, text: text, depth: depth));
    if (_lines.length > mostLines) _lines.removeRange(0, _lines.length - mostLines);
    if (!_disposed) notifyListeners();
  }

  /// Sends [prompt], what is selected told with it, and runs it until Cura answers: an answer
  /// to its question while it asks one; nothing while a run is under way or no model is chosen.
  Future<void> send(String prompt) async {
    final text = prompt.trim();
    if (text.isEmpty) return;
    if (_answer case final answer? when !answer.isCompleted) {
      _add(CuraLineKind.prompt, text);
      _question = null;
      answer.complete(text);
      return;
    }
    final ai = settings.curaAi;
    if (_busy || ai == null) return;
    final made = (
      key: AiModels.keyOf(ai),
      budget: settings.curaBudget(ai),
      helpers: settings.curaHelpers,
      helpersWrite: settings.curaHelpersWrite,
      instructions: settings.curaInstructions,
    );
    if (made != _made) {
      if (_session != null) _add(CuraLineKind.ended, 'New conversation: Cura’s settings changed.'.tr);
      _made = made;
      _session = CuraSession(host,
          wire: CuraWire.values.byName(ai.provider.format.name),
          model: ai.model,
          post: _post,
          budget: made.budget,
          useHelpers: made.helpers,
          helpersWrite: made.helpersWrite,
          instructions: made.instructions,
          onEvent: _event);
    }
    final selection = curaSelection(controller);
    _add(CuraLineKind.prompt, text);
    _busy = true;
    QuitGuards.add(_mayQuit);
    notifyListeners();
    try {
      final reply = await _session!.send(selection == null ? text : '[selected]\n$selection\n\n$text');
      if (reply.end != CuraEnd.done) {
        if (reply.text.trim().isNotEmpty && _lines.lastOrNull?.text != reply.text) _add(CuraLineKind.said, reply.text);
        _add(CuraLineKind.ended, switch (reply.end) {
          CuraEnd.stopped => 'Stopped.'.tr,
          CuraEnd.cut => 'The answer was cut off.'.tr,
          CuraEnd.refused => 'The model refused.'.tr,
          CuraEnd.steps => 'Out of requests for this prompt.'.tr,
          CuraEnd.room => 'Out of room: start a new conversation.'.tr,
          CuraEnd.done => '',
        });
      }
    } on AiError catch (e) {
      _add(CuraLineKind.failed, [e.message, ?e.whereFor(ai)].join(' '));
    } on Object catch (e) {
      _add(CuraLineKind.failed, describeError(e));
    } finally {
      _busy = false;
      _client?.close();
      _client = null;
      QuitGuards.remove(_mayQuit);
      if (!_disposed) {
        notifyListeners();
        onFinished?.call();
      }
    }
  }

  /// The model asked through a client of this prompt's, made at the first request; the
  /// provider as it is now (its key changed since, say), the model the session's.
  Future<Object?> _post(Map<String, Object?> body) {
    final ai = settings.curaAi;
    if (ai == null || AiModels.keyOf(ai) != _made?.key) throw AiError('Cura’s model changed: send the prompt again.'.tr);
    return (_client ??= AiClient(ai.provider, AiFeature.cura, timeout: const Duration(minutes: 8))).post(ai.model, body);
  }

  void _event(CuraEvent e) {
    if (e.use case final use? when e.kind == CuraEventKind.called) AiUsage.shared.called(use);
    _add(switch (e.kind) {
      CuraEventKind.said => CuraLineKind.said,
      CuraEventKind.called => CuraLineKind.called,
      CuraEventKind.plan => CuraLineKind.plan,
      CuraEventKind.asked => CuraLineKind.asked,
      CuraEventKind.report => CuraLineKind.report,
    }, e.text, e.depth);
  }

  Future<String?> _ask(String question, List<String> choices) {
    // One asked before and not answered is let go (one answered stays so until the run ends).
    if (_answer case final before? when !before.isCompleted) before.complete(null);
    final answer = _answer = Completer<String?>();
    _question = (question: question, choices: choices);
    notifyListeners();
    onAsked?.call();
    return answer.future;
  }

  /// A question still asked as a prompt's work ends (stopped) is let go.
  void _letGo() {
    if (_answer case final answer? when !answer.isCompleted) answer.complete(null);
    _answer = null;
    if (_question == null) return;
    _question = null;
    if (!_disposed) notifyListeners();
  }

  /// Ends the run under way: no more requests or calls; what it changed stays.
  void stop() {
    host.stop();
    _session?.stop();
    _client?.close();
    _client = null;
    _letGo();
  }

  /// A new conversation: what was said forgotten (not what changed in the project).
  void clear() {
    if (_busy) return;
    _session = null;
    _made = null;
    _lines.clear();
    notifyListeners();
  }

  /// Whether the tab may close: asked first while a run is under way, then stopped.
  Future<bool> mayClose() async {
    if (!_busy) return true;
    if (!await confirmStop(closing: true)) return false;
    stop();
    return true;
  }

  Future<bool> _mayQuit() async {
    if (!_busy) return true;
    if (!await confirmStop(closing: false)) return false;
    stop();
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    QuitGuards.remove(_mayQuit);
    if (_runs[controller] == this) _runs[controller] = null;
    draft.dispose();
    super.dispose();
  }
}

/// [text]'s first line that says something, Markdown's marks taken out: a line of Cura's in
/// short, where Markdown isn't drawn (the slim bar, under the tab).
String curaPlain(String text) {
  final line = text.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty && !l.startsWith('```'), orElse: () => '');
  return line.replaceFirst(RegExp(r'^(#{1,6}\s+|[-*+]\s+|\d+[.)]\s+|>\s*)'), '').replaceAll(RegExp(r'\*\*|__|`'), '').replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!);
}

/// Whether to stop Cura's run to quit, or to close its tab ([closing]).
Future<bool> confirmStopCura(BuildContext context, {required bool closing}) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(closing ? 'Stop Cura and Close?'.tr : 'Stop Cura and Quit?'.tr),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Keep Working'.tr)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(closing ? 'Stop and Close'.tr : 'Stop and Quit'.tr)),
        ],
        confirmsOnReturn: false,
      ),
    ) ==
    true;

/// Cura's bar over the editor, for a tab's [run]: a prompt typed (↩ sends, ⇧↩ a new line), what
/// is selected said to go with it, and the run's latest line; opened out, the conversation.
/// Not modal: the editor goes on under it, and the run goes on with it closed (Esc). Drawn by the
/// tab's [CuraBarPortal] while [shown] is its run.
class CuraBar extends StatefulWidget {
  const CuraBar({super.key, required this.run, required this.onClose});
  final CuraRun run;
  final VoidCallback onClose;

  static final _focus = FocusNode(debugLabel: 'Cura');
  static final _field = FocusNode(debugLabel: 'Cura prompt');

  /// The run whose bar is showing, if any: the toolbar's button shows it.
  static final shown = ValueNotifier<CuraRun?>(null);

  /// Opened out to the conversation.
  static final _expanded = ValueNotifier(false);

  /// Shows [run]'s bar (in place of another's), the prompt given the keyboard once it's drawn
  /// while [focus].
  static void show(CuraRun run, {bool focus = true}) {
    shown.value = run;
    if (!focus) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        // No model chosen, no prompt: the bar itself, for Esc.
        if (shown.value == run) (run.ready ? _field : _focus).requestFocus();
      })
      ..scheduleFrame();
  }

  /// The toolbar's button: closes [run]'s bar, or shows it.
  static void toggle(CuraRun run) => shown.value == run ? close() : show(run);

  static void close() => shown.value = null;

  @override
  State<CuraBar> createState() => _CuraBarState();
}

/// Where [run]'s bar is drawn while it shows ([CuraBar.shown]): over [child], its tab's page, and
/// under a dialog opened over that (an entry of the bar's own in the overlay would be put back
/// over every dialog as one opens).
class CuraBarPortal extends StatefulWidget {
  const CuraBarPortal({super.key, required this.run, required this.child});
  final CuraRun run;
  final Widget child;

  @override
  State<CuraBarPortal> createState() => _CuraBarPortalState();
}

class _CuraBarPortalState extends State<CuraBarPortal> {
  final _portal = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    CuraBar.shown.addListener(_shown);
    _shown();
  }

  @override
  void dispose() {
    CuraBar.shown.removeListener(_shown);
    super.dispose();
  }

  void _shown() {
    final shows = CuraBar.shown.value == widget.run;
    if (shows == _portal.isShowing) return;
    shows ? _portal.show() : _portal.hide();
  }

  @override
  Widget build(BuildContext context) =>
      OverlayPortal(controller: _portal, overlayChildBuilder: (_) => CuraBar(run: widget.run, onClose: CuraBar.close), child: widget.child);
}

class _CuraBarState extends State<CuraBar> {
  static const _width = 640.0, _logHeight = 380.0;
  final _scroll = ScrollController();

  CuraRun get _run => widget.run;

  @override
  void initState() {
    super.initState();
    _listen(_run);
  }

  /// [run]'s lines heard, and its project for what is selected ("With the selection"); not what
  /// is typed, which its field shows by itself.
  void _listen(CuraRun run, {bool on = true}) {
    if (on) {
      run.addListener(_changed);
      run.controller.addListener(_selected);
    } else {
      run.removeListener(_changed);
      run.controller.removeListener(_selected);
    }
  }

  @override
  void didUpdateWidget(CuraBar old) {
    super.didUpdateWidget(old);
    if (old.run == widget.run) return;
    _listen(old.run, on: false);
    _listen(_run);
  }

  @override
  void dispose() {
    _listen(_run, on: false);
    _scroll.dispose();
    super.dispose();
  }

  bool _hasSelection = false;

  void _selected() {
    final has = curaSelection(_run.controller) != null;
    if (has != _hasSelection && mounted) setState(() => _hasSelection = has);
  }

  /// The lines as last seen: one added (or a plan said again) brings the latest in sight, and
  /// nothing else does (a question, Stop), so what the user scrolled back to read stays.
  (int, CuraLine?)? _seen;

  void _changed() {
    if (!mounted) return;
    setState(() {});
    final seen = (_run.lines.length, _run.lines.lastOrNull);
    if (seen == _seen) return;
    _seen = seen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _send() {
    final text = _run.draft.text;
    if (text.trim().isEmpty || (_run.busy && _run.question == null) || !_run.ready) return;
    _run.draft.clear();
    unawaited(_run.send(text));
  }

  /// ↩ sends (not while a character is being composed), ⇧↩ is a new line; Esc closes.
  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey, keys = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) &&
        !keys.isShiftPressed &&
        !keys.isAltPressed &&
        !_run.draft.value.composing.isValid) {
      _send();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors, size = MediaQuery.sizeOf(context);
    final width = math.min(_width, size.width - 32);
    return Positioned(
      left: (size.width - width) / 2,
      top: 64,
      width: width,
      // Inside the window, however long the conversation, the question and the prompt: the
      // conversation and the question give way, the prompt kept whole.
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: math.max(120, size.height - 80)),
        child: Focus(
          focusNode: CuraBar._focus,
          onKeyEvent: _key,
          child: FocusScope(
            // Apart from the editor's frames: playback repaints the score under it every frame.
            child: RepaintBoundary(
              child: Material(
                color: Theme.of(context).dialogTheme.backgroundColor,
                elevation: 16,
                shadowColor: Colors.black.withValues(alpha: 0.2),
                animationDuration: Duration.zero,
                shape: AppStyle.of(context).isCarbon
                    ? const RoundedRectangleBorder()
                    : RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: colors.line)),
                clipBehavior: Clip.antiAlias,
                child: ValueListenableBuilder(
                  valueListenable: CuraBar._expanded,
                  builder: (context, expanded, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (expanded) ...[
                      _head(context),
                      Divider(height: 1, color: colors.line),
                      Flexible(
                        flex: 2,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: _logHeight),
                          child: _run.lines.isEmpty
                              ? const SizedBox(height: 48)
                              : ListView.builder(
                                  controller: _scroll,
                                  shrinkWrap: true,
                                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                                  itemCount: _run.lines.length,
                                  itemBuilder: (context, i) => _line(context, _run.lines[i]),
                                ),
                        ),
                      ),
                      Divider(height: 1, color: colors.line),
                    ],
                    if (_run.question case final q?) Flexible(child: _question(context, q)),
                    _prompt(context, expanded),
                    if (!expanded) ?_latest(context),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Opened out: its name, a new conversation, folding down, Close.
  Widget _head(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 16, right: 6),
      child: Row(children: [
        Text('Cura'.tr, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: colors.text)),
        const Spacer(),
        ToolbarButton(icon: AppIcon.add.of(context), tooltip: 'New Conversation'.tr, onPressed: _run.busy || _run.lines.isEmpty ? null : _run.clear),
        ToolbarButton(icon: AppIcon.collapse.of(context), tooltip: 'Collapse'.tr, onPressed: () => CuraBar._expanded.value = false),
        ToolbarButton(icon: AppIcon.close.of(context), tooltip: 'Close'.tr, onPressed: widget.onClose),
      ]),
    );
  }

  /// The prompt, and what goes with it: Cura's icon, the field, Stop while it runs, opening out,
  /// Close; under it, what is selected, said to go with the prompt; no model, where to choose one.
  Widget _prompt(BuildContext context, bool expanded) {
    final colors = context.colors;
    final asking = _run.question != null, ready = _run.ready;
    final selected = ready && !asking && (_hasSelection = curaSelection(_run.controller) != null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Icon(AppIcon.cura.of(context), size: 18, color: colors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: ready
                ? TextField(
                    controller: _run.draft,
                    focusNode: CuraBar._field,
                    minLines: 1,
                    maxLines: 6,
                    keyboardType: TextInputType.multiline,
                    style: TextStyle(fontSize: 14, color: colors.text),
                    decoration: InputDecoration.collapsed(
                      hintText: asking ? 'Answer Cura'.tr : 'Ask Cura'.tr,
                      hintStyle: TextStyle(fontSize: 14, color: colors.textMuted),
                    ),
                  )
                : Text('Choose Cura’s model in Settings ▸ Cura.'.tr, style: TextStyle(fontSize: 13, color: colors.textMuted)),
          ),
          const SizedBox(width: 6),
          if (!ready)
            TextButton(
              onPressed: () => unawaited(showSettingsDialog(context, _run.settings, controller: _run.controller, page: 'Cura')),
              child: Text('Settings…'.tr),
            ),
          if (_run.busy) ...[
            SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: colors.textMuted)),
            const SizedBox(width: 4),
            TextButton(onPressed: _run.stop, child: Text('Stop'.tr)),
          ],
          if (!expanded) ToolbarButton(icon: AppIcon.expand.of(context), tooltip: 'Expand'.tr, onPressed: () => CuraBar._expanded.value = true),
          if (!expanded) ToolbarButton(icon: AppIcon.close.of(context), tooltip: 'Close'.tr, onPressed: widget.onClose),
        ]),
        if (selected)
          Padding(
            padding: const EdgeInsets.only(left: 28, top: 4),
            child: Text('With the selection'.tr, style: TextStyle(fontSize: 12, color: colors.textMuted)),
          ),
      ]),
    );
  }

  /// Folded down: the run's latest line, a click opening the conversation.
  Widget? _latest(BuildContext context) {
    final last = _run.lines.lastOrNull;
    if (last == null || last.kind == CuraLineKind.prompt) return null;
    final colors = context.colors;
    final failed = last.kind == CuraLineKind.failed;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => CuraBar._expanded.value = true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(42, 0, 16, 10),
        child: Text(
          curaPlain(last.text),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: failed ? Theme.of(context).colorScheme.error : colors.textMuted),
        ),
      ),
    );
  }

  /// Cura's question, and the answers it offers: one clicked is sent, or the user's own words.
  Widget _question(BuildContext context, ({String question, List<String> choices}) q) {
    final colors = context.colors;
    return ColoredBox(
      color: colors.accentWash,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(q.question, style: TextStyle(fontSize: 13.5, color: colors.text)),
          if (q.choices.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final choice in q.choices) OutlinedButton(onPressed: () => unawaited(_run.send(choice)), child: Text(choice)),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget _line(BuildContext context, CuraLine line) {
    final colors = context.colors;
    final indent = EdgeInsets.only(left: 14.0 * line.depth, bottom: 6);
    final muted = TextStyle(fontSize: 12.5, color: colors.textMuted);
    return Padding(
      padding: indent,
      child: switch (line.kind) {
        CuraLineKind.prompt => Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(left: 48, top: 4, bottom: 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: colors.accentWash, borderRadius: BorderRadius.circular(AppStyle.of(context).isCarbon ? 0 : 8)),
              child: SelectableText(line.text, style: TextStyle(fontSize: 13.5, color: colors.text)),
            ),
          ),
        CuraLineKind.said => SelectionArea(child: MarkdownText(line.text)),
        CuraLineKind.called => Text('· ${line.text}', style: muted.copyWith(fontFamily: 'Menlo', fontFamilyFallback: const ['Consolas', 'monospace'])),
        CuraLineKind.plan => Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(border: Border.all(color: colors.line), borderRadius: BorderRadius.circular(AppStyle.of(context).isCarbon ? 0 : 6)),
            child: Text(line.text, style: muted),
          ),
        CuraLineKind.asked => Text(line.text, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: colors.text)),
        CuraLineKind.report => Text(line.text, style: muted),
        CuraLineKind.ended => Text(line.text, style: muted.copyWith(fontStyle: FontStyle.italic)),
        CuraLineKind.failed => SelectableText(line.text, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error)),
      },
    );
  }
}
