import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';
import 'package:score_engine/score_engine.dart' show CuraData;

import 'app_colors.dart';
import 'app_icons.dart';
import 'code_view.dart';
import 'cura_bar.dart' show CuraBar, CuraRun;
import 'cura_code.dart' show codeText, putText;
import 'cura_host.dart' show ScriptCode, ScriptSite;
import 'curascript_language.dart';
import 'editor_controller.dart';
import 'error_text.dart';
import 'key_bindings.dart' show KeyCommand;
import 'l10n/l10n.dart';
import 'remote_ai.dart' show RemoteAi;
import 'ui_kit.dart';

/// The Instruments tab's Script: the project's whole file in CuraScript, `project.cura`, as a
/// save would write it now ([TextEditing.now]): its text as the user keeps it (comments, layout,
/// order), each field changed since written again as the save writes it. What is wrong with it is
/// listed under it as it is typed ([TextEditing.check]), a click going to its line; Apply (⌘R)
/// puts what the user changed into the project ([TextEditing.apply]), their text the file's from
/// then on; Revert takes the project's back. The project changed meanwhile is taken in a field at
/// a time, what the user changed kept ([CuraData.rebase]). While it shows, Cura reaches it as
/// `project.cura` ([ScriptCode]), and ⌘\ opens the tab's bar.
class ProjectTextView extends StatefulWidget {
  const ProjectTextView({super.key, required this.controller});
  final EditorController controller;

  @override
  State<ProjectTextView> createState() => _ProjectTextViewState();
}

class _ProjectTextViewState extends State<ProjectTextView> {
  /// The file as it was last taken from the project: what the user changes is told from it.
  late String _shown;
  late final CodeLineEditingController _code;
  late final _find = CodeFindController(_code);
  final _focus = FocusNode(debugLabel: 'Script');

  /// The project as it was when [_shown] was taken from it: its edits' revision and its score.
  (int, Object?)? _seen;

  /// Whether the text is changed from [_shown]: Apply and Revert are on.
  bool _changed = false;

  /// The text as it was last heard: a change of the caret alone isn't typing.
  late String _last;

  /// What the check finds wrong with the text as it is typed, or what Apply did.
  List<TextProblem> _problems = const [];

  /// What the last Apply came to, until the text is typed in again.
  String? _said;

  /// Why the project's file can't be written now (an image on the score missing): said in place
  /// of what Apply came to.
  String? _unwritten;
  bool _applying = false;
  Timer? _checking, _refreshing;

  /// The text as it was last applied, and what that found wrong: for Cura.
  String? _appliedText;
  List<TextProblem> _appliedProblems = const [];

  /// The tab's script as Cura has it, reaching this while it shows.
  ScriptCode? _script;
  late final _site = _Site(this);

  EditorController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _run = CuraRun.of(_c)?..addListener(_curaFollowed);
    // What was left unapplied as it last closed, taken up again: the project as it is now
    // taken in ([_refresh]), as it is where the file couldn't be written; that, as read from the
    // file, with \n between its lines as the code has them, so that a file with CRLF isn't
    // changed before anything is typed.
    final kept = _c.text.unapplied.value;
    _shown = kept?.shown ?? _now() ?? (_c.projectState.text ?? '').replaceAll(RegExp(r'\r\n?'), '\n');
    _code = curaScriptCode(kept?.text ?? _shown);
    _last = codeText(_code);
    _changed = _last != _shown;
    _seen = kept == null && _unwritten == null ? (_c.editRevision.value, _c.score) : null;
    if (_seen == null) _refreshSoon();
    if (_changed) _checkSoon();
    _code.addListener(_typed);
    _c.addListener(_projectChanged);
    _c.editRevision.addListener(_projectChanged);
    _focus.addListener(_keyboardMoved);
    _script = CuraRun.of(_c)?.host.code?..site = _site;
  }

  /// The code's editor lets the keyboard go on a click outside it, which leaves it with the
  /// route, above the window's shortcuts: Space, the arrows and ⌃1–9 would stop until the
  /// text was clicked again. Where nothing else took it, it goes to what is around this (the
  /// window's own node, as a text field's does: its keys are heard from there).
  void _keyboardMoved() {
    if (!mounted || _focus.hasFocus || FocusManager.instance.primaryFocus is! FocusScopeNode) return;
    for (var node = Focus.maybeOf(context, createDependency: false); node != null && node is! FocusScopeNode; node = node.parent) {
      if (node.canRequestFocus) return node.requestFocus();
    }
  }

  @override
  void dispose() {
    _run?.removeListener(_curaFollowed);
    if (_script?.site == _site) _script!.site = null;
    _checking?.cancel();
    _refreshing?.cancel();
    _c.removeListener(_projectChanged);
    _c.editRevision.removeListener(_projectChanged);
    _code.removeListener(_typed);
    _focus.removeListener(_keyboardMoved);
    _find.dispose();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Checked a moment after the last key: what is wrong is said once the line is written. The
  /// project changed while the text didn't read is taken in once it does.
  void _typed() {
    _moved();
    final text = codeText(_code);
    if (text == _last) return; // the caret moved
    _last = text;
    _settle(text, said: null);
    if (_seen == null) _refreshSoon();
  }

  /// [text] told from [_shown] again (Apply and Revert on or off; kept as unapplied), [said]
  /// said, checked soon.
  void _settle(String text, {required String? said}) {
    final changed = text != _shown;
    _c.text.unapplied.value = changed ? (shown: _shown, text: text) : null;
    if (changed != _changed || said != _said) {
      setState(() {
        _changed = changed;
        _said = said;
      });
    }
    _checkSoon();
  }

  /// Whether what is selected goes with Cura's prompt ([_Site.selection]: not blanks alone), as
  /// its bar last heard ([ScriptCode.selected]).
  bool _selecting = false;

  void _moved() {
    final selecting = _site.selection != null;
    if (selecting == _selecting) return;
    _selecting = selecting;
    _script?.selected();
  }

  void _checkSoon() {
    _checking?.cancel();
    _checking = Timer(const Duration(milliseconds: 350), () {
      if (!mounted || _applying) return;
      final text = codeText(_code);
      final problems = text == _shown ? const <TextProblem>[] : _c.text.check(text, shown: _shown);
      if (_listed(problems) != _listed(_problems)) setState(() => _problems = problems);
    });
  }

  static String _listed(List<TextProblem> problems) => [for (final p in problems) '${p.line} ${p.message}'].join('\n');

  /// The project edited, opened again or another opened: taken in once it settles.
  void _projectChanged() {
    if (_seen != (_c.editRevision.value, _c.score)) _refreshSoon();
  }

  void _refreshSoon() {
    _refreshing?.cancel();
    _refreshing = Timer(const Duration(milliseconds: 300), () => unawaited(_refresh()));
  }

  /// The file as a save would write it now ([TextEditing.now]); null where there is no project,
  /// or where it can't be written now (an image on the score missing: [_unwritten] says why).
  String? _now() {
    try {
      final now = _c.text.now;
      _unwritten = null;
      return now;
    } catch (e) {
      _unwritten = describeError(e);
      return null;
    }
  }

  /// The file as the project has it now in [_shown]'s place: in the text, what the user
  /// changed in it kept, a field at a time; where it doesn't read, once it does.
  Future<void> _refresh() async {
    if (!mounted || _applying) return;
    await _c.betweenGestures();
    if (!mounted || _applying) return;
    final seen = (_c.editRevision.value, _c.score), unwritten = _unwritten;
    final now = _now();
    if (_unwritten != unwritten) setState(() {});
    if (now == null) return;
    final text = codeText(_code);
    var next = now;
    if (text != _shown) {
      try {
        final r = CuraData.rebase(CuraData.read(_shown), CuraData.read(text), CuraData.read(now));
        next = CuraData.merge(text, r.fields, modules: r.modules);
      } on FormatException {
        _seen = null;
        return;
      }
    }
    _seen = seen;
    _shown = now;
    if (next != text) putText(_code, next);
    _settle(codeText(_code), said: _said);
  }

  /// Apply: what the user changed put into the project. Why it wasn't (null: it was), and what
  /// came of it, for Cura.
  Future<({String? refused, String said})> _apply() async {
    if (_applying) return (refused: 'not now: it is applying already', said: '');
    _checking?.cancel();
    final text = codeText(_code), shown = _shown;
    if (text == shown) {
      setState(() => _said = 'Nothing changed'.tr);
      return (refused: null, said: 'nothing changed');
    }
    setState(() => _applying = true);
    final ({List<TextProblem> problems, bool changed}) done;
    try {
      done = await _c.text.apply(text, shown: shown);
    } finally {
      _applying = false;
    }
    _appliedText = text;
    _appliedProblems = done.problems;
    if (done.problems.isNotEmpty) {
      if (mounted) setState(() => _problems = done.problems);
      return (refused: 'it found problems: ${_listed(done.problems)}', said: '');
    }
    final said = done.changed ? 'the project changed' : 'only the text changed: it is saved with the project';
    if (!mounted) return (refused: null, said: said);
    // Theirs is the file's text now: what the project made of it taken back.
    _shown = text;
    _c.text.unapplied.value = null;
    _seen = null;
    await _refresh();
    if (mounted) setState(() => _said = 'Done'.trIn('status')); // (a comment alone too: it is the file's now, saved)
    return (refused: null, said: said);
  }

  /// The project's file back in the text's place, as one step of the code's own Undo.
  void _revert() {
    final now = _now();
    if (now == null) return setState(() {}); // (why said)
    _shown = now;
    _seen = (_c.editRevision.value, _c.score);
    putText(_code, now);
    _settle(codeText(_code), said: null);
    _focus.requestFocus();
  }

  /// ⌘\: the tab's Cura bar, the prompt given the keyboard (what is selected here goes with it).
  void _cura() {
    if (CuraRun.of(_c) case final run? when RemoteAi.harness && _c.score != null) CuraBar.show(run);
  }

  /// Cura's harness on, as last built: ⌘\ is bound only while it is (off, the key goes on to
  /// whatever else has it, a menu's or a plugin's command), and this is built again as the switch
  /// turns (Bring your own agent), as the tab's run tells it ([CuraChat] notifies then), which
  /// nothing else does.
  late bool _harness = RemoteAi.harness;
  CuraRun? _run;
  void _curaFollowed() {
    if (RemoteAi.harness == _harness || !mounted) return;
    setState(() => _harness = RemoteAi.harness);
  }

  void _goTo(int line) {
    final index = (line - 1).clamp(0, _code.lineCount - 1);
    _code.selection = CodeLineSelection.collapsed(index: index, offset: _code.codeLines[index].length);
    _code.makeCursorVisible();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): _apply,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): _apply,
        if (_harness)
          for (final k in KeyCommand.codeCura.defaults) k.activator: _cura,
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _bar(context),
        Divider(height: 1, color: colors.line),
        Expanded(
          child: TypingArea(
            child: CodeView(controller: _code, findController: _find, focusNode: _focus, prompts: const _NoPrompts()),
          ),
        ),
        if (_problems.isNotEmpty) ...[
          Divider(height: 1, color: colors.line),
          CodeProblemList(problems: [
            for (final p in _problems) (text: '${p.line}: ${p.message.tr}', error: true, onTap: () => _goTo(p.line)),
          ]),
        ],
      ]),
    );
  }

  Widget _bar(BuildContext context) {
    final colors = context.colors;
    final compact = ButtonStyle(
      visualDensity: VisualDensity.compact,
      minimumSize: const WidgetStatePropertyAll(Size(0, 26)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
      textStyle: WidgetStatePropertyAll(colors.typeface(const TextStyle(fontSize: 12.5))),
    );
    return Container(
      height: 36,
      color: colors.chrome,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(children: [
        Tip(
          message: 'Apply ({key})'.fill({'key': shortcut('⌘R')}),
          child: FilledButton(style: compact, onPressed: _changed && _problems.isEmpty && !_applying ? _apply : null, child: Text('Apply'.tr)),
        ),
        const SizedBox(width: 8),
        OutlinedButton(style: compact, onPressed: _changed && !_applying ? _revert : null, child: Text('Revert'.tr)),
        const SizedBox(width: 12),
        Expanded(
          child: _unwritten != null
              ? Text(_unwritten!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: colors.textMuted))
              : FadingText(_said ?? '', style: TextStyle(fontSize: 12, color: colors.textMuted)),
        ),
        ToolbarButton(
            icon: AppIcon.search.of(context),
            tooltip: 'Find ({key})'.fill({'key': shortcut('⌘F')}),
            onPressed: () => _find
              ..findMode()
              ..focusOnFindInput()),
      ]),
    );
  }
}

/// Nothing offered as the file is typed.
class _NoPrompts implements CodeAutocompletePromptsBuilder {
  const _NoPrompts();

  @override
  CodeAutocompleteEditingValue? build(BuildContext context, CodeLine codeLine, CodeLineSelection selection) => null;
}

/// The panel as Cura reaches it ([ScriptSite]): its text, put as Cura's changes are (a step of
/// its own Undo, the caret kept), what is selected in it, what is wrong with it, and its Apply.
class _Site implements ScriptSite {
  _Site(this.s);
  final _ProjectTextViewState s;

  @override
  String get text => codeText(s._code);
  @override
  String? put(String text) {
    if (!s.mounted) return 'the Script panel is closed';
    putText(s._code, text);
    return null;
  }

  /// What is selected, none while it is only blanks.
  @override
  ({String path, int from, int to, String text})? get selection {
    final c = s._code;
    if (c.selection.isCollapsed) return null;
    final text = c.selectedText;
    return text.trim().isEmpty ? null : (path: ScriptCode.file, from: c.selection.startIndex + 1, to: c.selection.endIndex + 1, text: text);
  }

  @override
  List<TextProblem> check() {
    final text = codeText(s._code);
    return text == s._shown ? const [] : s._c.text.check(text, shown: s._shown);
  }

  @override
  ({List<TextProblem> problems, bool stale})? get ran =>
      s._appliedText == null ? null : (problems: s._appliedProblems, stale: codeText(s._code) != s._appliedText);
  @override
  Future<({String? refused, String said})> run() => s._apply();
}
