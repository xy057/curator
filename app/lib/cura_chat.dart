/// A conversation with Cura, whatever it reaches ([CuraChat]: a project's tab, or the code in an
/// editor), and what shows one, the same wherever it is drawn: its lines, a question, the prompt.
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
import 'app_settings.dart';
import 'cura_prefs.dart';
import 'dialog_kit.dart';
import 'error_text.dart';
import 'l10n/l10n.dart';
import 'lilypond_dialog.dart' show monospace;
import 'markdown_text.dart';
import 'ui_kit.dart';

/// How Cura asks [provider] to keep what its requests send for the next ([CuraCaching]), for
/// [model]: Anthropic's own API marks, those on what stays kept an hour; another server of
/// Anthropic's format marks without a ttl (it may refuse one); OpenRouter's own a key it keeps a
/// conversation's requests on one provider by, and an hour's marks for a Claude (its others cache
/// on their own); OpenAI's own a key; any other nothing asked (DeepSeek's and Gemini's cache a
/// prefix sent again on their own, and an unknown field may be refused).
CuraCaching curaCaching(AiProvider provider, String model) {
  final own = provider.ownAddress ? provider.id : null, claude = model.startsWith('anthropic/');
  return switch ((provider.format, own)) {
    (AiFormat.anthropic, _) => (marks: true, hour: own == 'anthropic', key: false),
    (AiFormat.openai, 'openrouter') => (marks: claude, hour: claude, key: true),
    (AiFormat.openai, 'openai') => (marks: false, hour: false, key: true),
    _ => (marks: false, hour: false, key: false),
  };
}

/// A line of what shows a conversation: the user's [prompt] (or an answer to a question), the
/// model's words, a call, its plan, a question, a helper's report, how a run ended short of done,
/// what went wrong.
enum CuraLineKind { prompt, said, called, plan, asked, report, ended, failed }

typedef CuraLine = ({CuraLineKind kind, String text, int depth});

/// A conversation with Cura over [host], run in the background, so that what shows it may close
/// and the user go on; a question back is told ([onAsked]). The session is made at the first
/// prompt with the settings then (Settings ▸ Cura), and again at the next one after they change
/// (another model can't take the history). What it reaches, and what goes with a prompt, are its
/// kind's ([host], [selection]).
abstract class CuraChat extends ChangeNotifier {
  CuraChat({required this.settings, required this.confirmStop, this.onAsked, this.onFinished}) : _own = settings.curaOwnAgent {
    draft.addListener(_drafted);
    settings.addListener(_settingsChanged);
  }

  final AppSettings settings;

  /// Asks whether to stop a run under way (true: stop it): to quit when [closing] is false, else
  /// to close what it is of.
  final Future<bool> Function({required bool closing}) confirmStop;

  /// Cura asked the user something.
  final VoidCallback? onAsked;

  /// A prompt's run ended.
  final VoidCallback? onFinished;

  /// What Cura reaches, the same for the conversation's life.
  CuraHost get host;

  /// What is selected now, put before a prompt; null: nothing.
  String? get selection;

  /// What the host does for the run under way stopped (what it waits for).
  @protected
  void stopHost() {}

  /// What is typed and not yet sent.
  final draft = TextEditingController();

  /// The command the picker under or over the prompt has chosen ([typing]: ↑ and ↓ move it); -1:
  /// the picker closed (Esc) until what is typed changes.
  final pick = ValueNotifier(0);
  var _typed = '';

  void _drafted() {
    if (draft.text == _typed) return; // (the caret moved)
    _typed = draft.text;
    pick.value = 0;
  }

  /// The commands what is typed begins (`/` and part of a name), for the picker: each its name and
  /// what it does (the built-ins' in a word or two, the user's its prompt's first line); the one
  /// typed in full first, so that ↩ runs it (`/re` with a command `re` of the user's, not
  /// `/remember`), then the built-ins (`/remember` while memory is on), then the user's; none while
  /// Cura asks, or no model is chosen.
  List<({String name, String about})> get typing {
    if (!ready || question != null) return const [];
    final own = {for (final c in settings.curaCommands) c.name: c.text};
    final listed = CuraCommands.matching(draft.text, ['clear', if (settings.curaMemoryOn) 'remember', ...own.keys]) ?? const [];
    final typed = CuraCommands.of(draft.text)?.name;
    final names = [...listed.where((n) => n == typed), ...listed.where((n) => n != typed)];
    return [
      for (final n in names)
        (name: n, about: switch (n) { 'clear' => 'New Conversation'.tr, 'remember' => 'Add to memory'.tr, _ => own[n]!.split('\n').first }),
    ];
  }

  /// The prompt as command [name] begins it (`/name `), the caret after it.
  void complete(String name) => draft.value = TextEditingValue(text: '/$name ', selection: TextSelection.collapsed(offset: name.length + 2));

  /// What [typed] comes to, sent where it may be: the answer while Cura asks (as typed); a command
  /// run (`/clear` a new conversation, what follows it its first prompt; `/remember` a note kept,
  /// no model asked; the user's own sent as its prompt, what follows filling it); else the prompt.
  /// False where nothing went (nothing typed, no model, a run under way, a command unknown or that
  /// can't run now, said in a line), what is typed then kept.
  bool submit(String typed) {
    if (typed.trim().isEmpty) return false;
    if (_answer case final answer? when !answer.isCompleted) {
      unawaited(send(typed));
      return true;
    }
    if (_busy || !ready) return false;
    final command = CuraCommands.of(typed);
    if (command == null) {
      unawaited(send(typed));
      return true;
    }
    switch (command.name) {
      case 'clear':
        clear();
        if (command.rest.isNotEmpty) return submit(command.rest);
        return true;
      case 'remember':
        final note = CuraNotes.flat(command.rest);
        final refused = !settings.curaMemoryOn
            ? 'Memory is off.'.tr
            : note.isEmpty
                ? 'A note needs text.'.tr
                : note.length > CuraMemory.chars
                    ? 'A note is {n} characters at most.'.fill({'n': CuraMemory.chars})
                    : settings.keepCuraNote(null, command.rest) == null
                        ? null
                        : 'Memory is full.'.tr;
        if (refused != null) {
          _add(CuraLineKind.failed, refused);
          return false;
        }
        _add(CuraLineKind.prompt, typed.trim());
        _add(CuraLineKind.ended, 'Kept in memory.'.tr);
        return true;
    }
    final own = settings.curaCommands.where((c) => c.name == command.name).firstOrNull;
    if (own == null) {
      _add(CuraLineKind.failed, 'No command /{name}.'.fill({'name': command.name}));
      return false;
    }
    final prompt = CuraCommands.expand(own.text, command.rest);
    if (prompt.trim().isEmpty) {
      _add(CuraLineKind.failed, '/{name} needs text after it.'.fill({'name': command.name}));
      return false;
    }
    unawaited(send(prompt, shown: typed));
    return true;
  }

  /// The most lines kept: past them the oldest go.
  static const mostLines = 400;

  CuraSession? _session;
  ({String key, AiFormat format, int budget, bool helpers, bool helpersWrite, String instructions, String about, CuraPrefs prefs, bool memory, CuraCaching cache})? _made;
  AiClient? _client;
  final _lines = <CuraLine>[];
  var _busy = false, _disposed = false, _streaming = false;
  ({String question, List<String> choices})? _question;
  Completer<String?>? _answer;

  late final List<CuraLine> lines = UnmodifiableListView(_lines);
  bool get busy => _busy;

  /// What Cura asks now, waiting for the answer.
  ({String question, List<String> choices})? get question => _question;

  /// Whether a model is chosen to ask (Settings ▸ Cura), and no agent of the user's takes Cura's
  /// place (Bring your own agent).
  bool get ready => settings.curaAi != null && !settings.curaOwnAgent;

  /// Bring your own agent as last heard ([_settingsChanged]).
  bool _own;

  /// The user's own agent turned on: Cura is off, the run under way stopped; on or off, what
  /// shows the conversation drawn again.
  void _settingsChanged() {
    final own = settings.curaOwnAgent;
    if (own == _own) return;
    _own = own;
    if (own) stop();
    if (!_disposed) notifyListeners();
  }

  void _add(CuraLineKind kind, String text, [int depth = 0]) {
    // A plan is said whole: in place of the one just before it.
    if (kind == CuraLineKind.plan && _lines.lastOrNull?.kind == CuraLineKind.plan && _lines.last.depth == depth) _lines.removeLast();
    _lines.add((kind: kind, text: text, depth: depth));
    if (_lines.length > mostLines) _lines.removeRange(0, _lines.length - mostLines);
    if (!_disposed) notifyListeners();
  }

  /// Sends [prompt], what is selected told with it, and runs it until Cura answers: an answer
  /// to its question while it asks one; nothing while a run is under way or no model is chosen.
  /// The conversation shows it as [shown] where that is given (a command as typed).
  Future<void> send(String prompt, {String? shown}) async {
    final text = prompt.trim();
    if (text.isEmpty) return;
    if (_answer case final answer? when !answer.isCompleted) {
      _add(CuraLineKind.prompt, text);
      _question = null;
      answer.complete(text);
      return;
    }
    final ai = settings.curaAi;
    if (_busy || ai == null || settings.curaOwnAgent) return;
    final made = (
      key: AiModels.keyOf(ai),
      format: ai.provider.format,
      budget: settings.curaBudget(ai),
      helpers: settings.curaHelpers,
      helpersWrite: settings.curaHelpersWrite,
      instructions: settings.curaInstructions,
      about: settings.curaAbout,
      prefs: settings.curaPrefs,
      memory: settings.curaMemoryOn,
      cache: curaCaching(ai.provider, ai.model),
    );
    if (made != _made) {
      if (_session != null) _add(CuraLineKind.ended, 'New conversation: Cura’s settings changed.'.tr);
      _made = made;
      _session = CuraSession(host,
          wire: CuraWire.values.byName(ai.provider.format.name),
          model: ai.model,
          post: _post,
          postStream: _postStream,
          budget: made.budget,
          useHelpers: made.helpers,
          helpersWrite: made.helpersWrite,
          instructions: made.instructions,
          about: made.about,
          prefs: made.prefs,
          caching: made.cache,
          onEvent: _event);
    }
    final selection = this.selection;
    _add(CuraLineKind.prompt, shown?.trim() ?? text);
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
      _streaming = false;
      _client?.close();
      _client = null;
      QuitGuards.remove(_mayQuit);
      if (!_disposed) {
        notifyListeners();
        onFinished?.call();
      }
    }
  }

  AiClient _clientFor() {
    final ai = settings.curaAi;
    if (ai == null || AiModels.keyOf(ai) != _made?.key || ai.provider.format != _made?.format) {
      throw AiError('Cura’s model changed: send the prompt again.'.tr);
    }
    if (_client case final old? when old.provider != ai.provider) {
      old.close();
      _client = null;
    }
    return _client ??= AiClient(ai.provider, AiFeature.cura, timeout: const Duration(minutes: 8));
  }

  /// The model asked through a client of this prompt's, made at the first request; the
  /// provider as it is now (its key changed since, say), the model the session's.
  Future<Object?> _post(Map<String, Object?> body) => _clientFor().post(settings.curaAi!.model, body);

  Future<Object?> _postStream(Map<String, Object?> body, void Function(String delta) onText) =>
      _clientFor().postStream(settings.curaAi!.model, body, onText: onText);

  void _event(CuraEvent e) {
    if (e.kind == CuraEventKind.streaming) {
      if (_streaming && _lines.isNotEmpty && _lines.last.kind == CuraLineKind.said && _lines.last.depth == e.depth) {
        _lines.last = (kind: CuraLineKind.said, text: e.text, depth: e.depth);
        if (!_disposed) notifyListeners();
      } else {
        _streaming = true;
        _add(CuraLineKind.said, e.text, e.depth);
      }
      return;
    }
    if (e.kind == CuraEventKind.said && _streaming && _lines.isNotEmpty && _lines.last.kind == CuraLineKind.said && _lines.last.depth == e.depth) {
      _streaming = false;
      _lines.last = (kind: CuraLineKind.said, text: e.text, depth: e.depth);
      if (!_disposed) notifyListeners();
      return;
    }
    _streaming = false;
    if (e.use case final use? when e.kind == CuraEventKind.called) AiUsage.shared.called(use);
    if (e.kind == CuraEventKind.report) {
      // A helper's report: what it said, and that it didn't finish (stopped by the user, the run's
      // own line says so).
      if (e.text.trim().isNotEmpty) _add(CuraLineKind.report, e.text, e.depth);
      if (e.end case final end? when end != CuraEnd.done && end != CuraEnd.stopped) _add(CuraLineKind.ended, 'The helper didn’t finish.'.tr, e.depth);
      return;
    }
    final summed = e.kind == CuraEventKind.compacted;
    _add(switch (e.kind) {
      CuraEventKind.said || CuraEventKind.streaming => CuraLineKind.said,
      CuraEventKind.called => CuraLineKind.called,
      CuraEventKind.plan => CuraLineKind.plan,
      CuraEventKind.asked => CuraLineKind.asked,
      CuraEventKind.report => CuraLineKind.report,
      CuraEventKind.compacted => CuraLineKind.ended,
    }, summed ? 'Conversation summed up to make room.'.tr : e.text, e.depth);
  }

  /// Cura's question, the answer waited for: the host's way of asking.
  @protected
  Future<String?> ask(String question, List<String> choices) {
    // One asked before and not answered is let go (one answered stays so until the run ends).
    if (_answer case final before? when !before.isCompleted) before.complete(null);
    final answer = _answer = Completer<String?>();
    _question = (question: question, choices: [for (final c in choices) if (c.trim().isNotEmpty) c]);
    notifyListeners();
    onAsked?.call();
    return answer.future;
  }

  /// A prompt's work ended: a question still asked (stopped) is let go.
  @protected
  void letGo() {
    if (_answer case final answer? when !answer.isCompleted) answer.complete(null);
    _answer = null;
    if (_question == null) return;
    _question = null;
    if (!_disposed) notifyListeners();
  }

  /// Ends the run under way: no more requests or calls; what it changed stays.
  void stop() {
    stopHost();
    _session?.stop();
    _client?.close();
    _client = null;
    letGo();
  }

  /// A new conversation: what was said forgotten (not what changed).
  void clear() {
    if (_busy) return;
    _session = null;
    _made = null;
    _lines.clear();
    notifyListeners();
  }

  /// Whether what it is of may close: asked first while a run is under way, which goes on until it
  /// closes, stopped by what closes it ([stop]): a question after this one (Save?, Discard?) may keep
  /// it open.
  Future<bool> mayClose() async => !_busy || await confirm(closing: true);

  /// Stopped once quitting goes ahead ([QuitGuards.then]): a question after this one may keep the
  /// app open, the run going on (changing no project meanwhile: [QuitGuards.asking]).
  Future<bool> _mayQuit() async {
    if (!_busy) return true;
    if (!await confirm(closing: false)) return false;
    QuitGuards.then(() async {
      if (!_disposed) stop();
    });
    return true;
  }

  /// Asks whether to stop the run under way ([confirmStop], where its kind doesn't ask its own way).
  @protected
  Future<bool> confirm({required bool closing}) => confirmStop(closing: closing);

  @override
  void dispose() {
    _disposed = true;
    settings.removeListener(_settingsChanged);
    draft.removeListener(_drafted);
    pick.dispose();
    stop();
    QuitGuards.remove(_mayQuit);
    draft.dispose();
    super.dispose();
  }
}

/// Under the user's prompts and Cura's question: the accent's wash, which in the dark is the work
/// area's, darker than the panels Cura is on (a dialog's, the chrome), so there the text's lightest
/// touch lifts them off whichever it is.
Color curaWash(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? context.colors.text.withValues(alpha: 0.07) : context.colors.accentWash;

/// [text]'s first line that says something, Markdown's marks taken out: a line of Cura's in
/// short, where Markdown isn't drawn (the slim bar, under the tab).
String curaPlain(String text) {
  final line = text.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty && !l.startsWith('```'), orElse: () => '');
  return line.replaceFirst(RegExp(r'^(#{1,6}\s+|[-*+]\s+|\d+[.)]\s+|>\s*)'), '').replaceAll(RegExp(r'\*\*|__|`'), '').replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!);
}

/// Whether to stop Cura's run to quit, or to close what it is of ([closing]): a project, [name]d
/// (which one, where several may be asked about), or an editor (on screen: no name).
Future<bool> confirmStopCura(BuildContext context, {required bool closing, String? name}) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(switch ((closing, name)) {
          (true, null) => 'Stop Cura and Close?'.tr,
          (false, null) => 'Stop Cura and Quit?'.tr,
          (true, final name?) => 'Stop Cura and Close “{name}”?'.fill({'name': name}),
          (false, final name?) => 'Stop Cura on “{name}” and Quit?'.fill({'name': name}),
        }),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Keep Working'.tr)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(closing ? 'Stop and Close'.tr : 'Stop and Quit'.tr)),
        ],
        confirmsOnReturn: false,
      ),
    ) ==
    true;

/// [chat]'s lines, the latest brought in sight as one comes (a plan said again too), and at
/// nothing else (a question, Stop), so that what the user scrolled back to read stays. A line
/// with [onTap] for it is clicked.
class CuraLines extends StatefulWidget {
  const CuraLines({super.key, required this.chat, this.shrinkWrap = false, this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 12), this.onTap});
  final CuraChat chat;
  final bool shrinkWrap;
  final EdgeInsets padding;
  final VoidCallback? Function(CuraLine line)? onTap;

  @override
  State<CuraLines> createState() => _CuraLinesState();
}

class _CuraLinesState extends State<CuraLines> {
  final _scroll = ScrollController();

  /// The lines as last seen.
  (int, CuraLine?)? _seen;

  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_changed);
    _seen = (widget.chat.lines.length, widget.chat.lines.lastOrNull);
    _end();
  }

  @override
  void didUpdateWidget(CuraLines old) {
    super.didUpdateWidget(old);
    if (old.chat == widget.chat) return;
    old.chat.removeListener(_changed);
    widget.chat.addListener(_changed);
    _seen = (widget.chat.lines.length, widget.chat.lines.lastOrNull);
    _end();
  }

  @override
  void dispose() {
    widget.chat.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final pinned = !_scroll.hasClients || _scroll.position.maxScrollExtent - _scroll.offset <= 36;
    setState(() {});
    final seen = (widget.chat.lines.length, widget.chat.lines.lastOrNull);
    if (seen == _seen) return;
    _seen = seen;
    if (pinned || seen.$2?.kind == CuraLineKind.prompt) _end();
  }

  void _end() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });

  @override
  Widget build(BuildContext context) {
    final lines = widget.chat.lines;
    return ListView.builder(
      controller: _scroll,
      shrinkWrap: widget.shrinkWrap,
      padding: widget.padding,
      itemCount: lines.length,
      itemBuilder: (context, i) => curaLineView(context, lines[i], onTap: widget.onTap?.call(lines[i])),
    );
  }
}

/// A line of a conversation as it is drawn; a call's clicked with [onTap].
Widget curaLineView(BuildContext context, CuraLine line, {VoidCallback? onTap}) {
  final colors = context.colors;
  final indent = EdgeInsets.only(left: 14.0 * line.depth, bottom: 6);
  final muted = TextStyle(fontSize: 12.5, color: colors.textMuted);
  final mono = muted.copyWith(fontFamily: 'Menlo', fontFamilyFallback: const ['Consolas', 'monospace']);
  return Padding(
    padding: indent,
    child: switch (line.kind) {
      CuraLineKind.prompt => Align(
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.only(left: 48, top: 4, bottom: 2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: curaWash(context), borderRadius: BorderRadius.circular(AppStyle.of(context).isSky ? 0 : 8)),
            child: SelectableText(line.text, style: TextStyle(fontSize: 13.5, color: colors.text)),
          ),
        ),
      CuraLineKind.said => SelectionArea(child: MarkdownText(line.text)),
      CuraLineKind.called when onTap != null => Align(
          alignment: Alignment.centerLeft,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onTap,
              child: Text('· ${line.text}', style: mono.copyWith(decoration: TextDecoration.underline, decorationColor: colors.line)),
            ),
          ),
        ),
      CuraLineKind.called => Text('· ${line.text}', style: mono),
      CuraLineKind.plan => Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(border: Border.all(color: colors.line), borderRadius: BorderRadius.circular(AppStyle.of(context).isSky ? 0 : 6)),
          child: Text(line.text, style: muted),
        ),
      CuraLineKind.asked => Text(line.text, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: colors.text)),
      CuraLineKind.report => Text(line.text, style: muted),
      CuraLineKind.ended => Text(line.text, style: muted.copyWith(fontStyle: FontStyle.italic)),
      CuraLineKind.failed => SelectableText(line.text, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error)),
    },
  );
}

/// Cura's question [q] in [chat], and the answers it offers: one clicked is sent, or the user's
/// own words.
class CuraQuestionView extends StatelessWidget {
  const CuraQuestionView({super.key, required this.chat, required this.q});
  final CuraChat chat;
  final ({String question, List<String> choices}) q;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ColoredBox(
      color: curaWash(context),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(q.question, style: TextStyle(fontSize: 13.5, color: colors.text)),
          if (q.choices.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final choice in q.choices) OutlinedButton(onPressed: () => unawaited(chat.send(choice)), child: Text(choice)),
            ]),
          ],
        ]),
      ),
    );
  }
}

/// [chat]'s prompt as it is typed: ↩ sends it (not while a character is being composed), ⇧↩ is a
/// new line; an answer while Cura asks.
class CuraPromptField extends StatelessWidget {
  const CuraPromptField({super.key, required this.chat, required this.focusNode, this.maxLines = 6});
  final CuraChat chat;
  final FocusNode focusNode;
  final int maxLines;

  /// Sends what [chat]'s prompt holds ([CuraChat.submit]), where it may be sent; it is cleared
  /// once it went.
  static void sendDraft(CuraChat chat) {
    if (chat.submit(chat.draft.text)) chat.draft.clear();
  }

  /// ↩ sends (once, however long it is held), ⇧↩ and ⌥↩ are new lines: for a Focus over the field,
  /// before what else its keys do.
  /// While the picker shows ([CuraCommandList]; not while a word is being composed): ↑ and ↓ move in
  /// it, ⇥ takes the command chosen, ↩ too where what is typed isn't it already, Esc closes it; only
  /// while [field] (the prompt's, where the Focus is over more than it) has the keyboard.
  static KeyEventResult onKey(CuraChat chat, KeyEvent event, {FocusNode? field}) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey, keys = HardwareKeyboard.instance;
    final composing = isComposing(chat.draft);
    final enter = (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && !keys.isShiftPressed && !keys.isAltPressed;
    // A held ↩ does nothing past its first press: one that took a command would run it.
    if (enter && event is KeyRepeatEvent) return composing ? KeyEventResult.ignored : KeyEventResult.handled;
    final typing = composing || chat.pick.value < 0 || (field != null && !field.hasPrimaryFocus) ? const <({String name, String about})>[] : chat.typing;
    if (typing.isNotEmpty) {
      final at = chat.pick.value.clamp(0, typing.length - 1), chosen = typing[at].name;
      if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
        chat.pick.value = (at + (key == LogicalKeyboardKey.arrowDown ? 1 : typing.length - 1)) % typing.length;
        return KeyEventResult.handled;
      }
      if ((key == LogicalKeyboardKey.tab && !keys.isShiftPressed) || (enter && CuraCommands.of(chat.draft.text)?.name != chosen)) {
        chat.complete(chosen);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape && event is KeyDownEvent) {
        chat.pick.value = -1;
        return KeyEventResult.handled;
      }
    }
    // Not from a button in the bar ([field] not focused): its own ↩ presses it.
    if (enter && !composing && (field == null || field.hasPrimaryFocus)) {
      sendDraft(chat);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return TextField(
      controller: chat.draft,
      focusNode: focusNode,
      minLines: 1,
      maxLines: maxLines,
      keyboardType: TextInputType.multiline,
      style: TextStyle(fontSize: 14, color: colors.text),
      decoration: InputDecoration.collapsed(
        hintText: chat.question != null ? 'Answer Cura'.tr : 'Ask Cura'.tr,
        hintStyle: TextStyle(fontSize: 14, color: colors.textMuted),
      ),
    );
  }
}

/// The commands the prompt begins to type ([CuraChat.typing]), six at most in view, the one ⇥ or ↩
/// takes marked as a sidebar's chosen row; a click takes one, the keyboard staying in the prompt.
/// Nothing while there are none, or Esc closed it.
class CuraCommandList extends StatelessWidget {
  const CuraCommandList({super.key, required this.chat});
  final CuraChat chat;

  static const _row = 26.0, _rows = 6;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([chat.draft, chat.pick, chat.settings, chat]),
        builder: (context, _) {
          final typing = chat.pick.value < 0 ? const <({String name, String about})>[] : chat.typing;
          if (typing.isEmpty) return const SizedBox.shrink();
          final colors = context.colors, dark = Theme.of(context).brightness == Brightness.dark, k = SkyColors.maybeOf(context);
          final at = chat.pick.value.clamp(0, typing.length - 1), first = (at - _rows + 1).clamp(0, math.max<int>(0, typing.length - _rows));
          // A sidebar's chosen row: the accent's light tint, its text the accent (Sky: ink, its text white).
          final chosen = k?.selectedInverse ?? colors.accentSoft, onChosen = k?.textInverse ?? colors.accentOn(colors.accentSoft, dark: dark);
          return TextFieldTapRegion(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, c) in typing.indexed.skip(first).take(_rows))
                  _CommandRow(
                    name: c.name,
                    about: c.about,
                    selected: i == at,
                    chosenFill: chosen,
                    chosenInk: onChosen,
                    onTap: () => chat.complete(c.name),
                  ),
              ]),
            ),
          );
        },
      );
}

class _CommandRow extends StatefulWidget {
  const _CommandRow({
    required this.name,
    required this.about,
    required this.selected,
    required this.chosenFill,
    required this.chosenInk,
    required this.onTap,
  });
  final String name, about;
  final bool selected;
  final Color chosenFill, chosenInk;
  final VoidCallback onTap;

  @override
  State<_CommandRow> createState() => _CommandRowState();
}

class _CommandRowState extends State<_CommandRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors, k = SkyColors.maybeOf(context);
    final selected = widget.selected;
    final hoverFill = k?.layerHover ?? colors.line.withValues(alpha: 0.45);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: CuraCommandList._row,
          decoration: BoxDecoration(
            color: selected ? widget.chosenFill : _hovered ? hoverFill : null,
            borderRadius: AppStyle.of(context).radius(4),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            Text('/${widget.name}', style: monospace.copyWith(fontSize: 13, color: selected ? widget.chosenInk : colors.text)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(widget.about,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12.5, color: selected && k != null ? widget.chosenInk.withValues(alpha: 0.75) : colors.textMuted)),
            ),
          ]),
        ),
      ),
    );
  }
}
