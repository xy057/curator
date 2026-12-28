import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';
import 'package:score_engine/score_engine.dart';

import 'app_colors.dart';
import 'app_icons.dart';
import 'code_view.dart';
import 'cura_code.dart';
import 'dialog_kit.dart';
import 'key_bindings.dart' show KeyCommand;
import 'lilypond_dialog.dart' show monospace;
import 'lua_language.dart';
import 'markdown_text.dart';
import 'menu_kit.dart';
import 'remote_ai.dart';
import 'ui_kit.dart';
import 'l10n/l10n.dart';

/// What a script editor shows at its right.
enum ScriptSide { none, reference, help, cura }

/// What a script editor shows that isn't one of the package's Lua files.
const scriptAbout = '\u0000about', scriptReadme = '\u0000readme';

/// A script editor's page, as the extension and plugin editors are opened: the package, and
/// what is done with it.
abstract class ScriptEditor<P extends PackageManifest> extends StatefulWidget {
  const ScriptEditor({super.key, required this.package, this.readOnly = false, this.onRun, this.problems, this.log, this.packageLog, this.cura});

  /// The package as it was opened.
  final P package;
  final bool readOnly;

  /// Run (⌘R): the package as it stands handed to what runs it, the editor staying open.
  final void Function(P package)? onRun;

  /// What went wrong as it ran, and what it printed: every package's, and each one's apart.
  final ValueListenable<List<ScriptProblem>>? problems;
  final ValueListenable<List<String>>? log;
  final PackageLog? packageLog;

  /// Cura's conversation over the package, in the panel at the right ([CuraPanel]); null: none
  /// (AI hidden).
  final CuraCodeRun? cura;
}

/// What the extension and plugin editors share: a package's Lua files edited together
/// ([CodeView], coloured and prompted by `lua_language.dart`), what its manifest says of it
/// (About), and its README; beside them the API's reference (a click puts a function in the
/// code) and a guide; under them what is wrong with it as it is written ([check], as it is
/// typed) and, once run, what it printed and what went wrong. Each editor gives what is its own.
abstract class ScriptEditorState<W extends ScriptEditor<P>, P extends PackageManifest> extends State<W> with DiscardGuard<W> {
  // MARK: What the editor is given ([ScriptEditor])

  P get original => widget.package;
  bool get readOnly => widget.readOnly;
  void Function(P package)? get onRun => widget.onRun;
  ValueListenable<List<ScriptProblem>>? get ranProblems => widget.problems;
  ValueListenable<List<String>>? get log => widget.log;
  PackageLog? get packageLog => widget.packageLog;
  /// Cura's conversation, while Cura's harness is on ([_harness]).
  CuraCodeRun? get cura => _harness ? widget.cura : null;

  /// Cura's harness on, as last drawn: the editor follows the switch (Bring your own agent) as
  /// its run tells it, Cura's panel, button and ⌘\ going and coming back.
  late bool _harness = RemoteAi.harness;
  void _curaFollowed() {
    if (RemoteAi.harness == _harness || !mounted) return;
    setState(() {
      _harness = RemoteAi.harness;
      if (!_harness && _side == ScriptSide.cura) _side = ScriptSide.none;
    });
  }

  // MARK: What each editor has of its own

  /// What is wrong with [package] as written.
  List<ScriptProblem> check(P package);

  /// The package as it stands, of [manifest], [sources] and [readme] (and what else the editor keeps).
  P packageOf({required Map<String, Object?> manifest, required Map<String, String> sources, required String? readme});

  /// The toolbar's title, and what Discard says stays as it was.
  String get title;
  String get discardText;

  /// What shows first, and once the file showing is deleted.
  String get firstShown;

  /// The manifest's file in the package ("plugin.json"), which a problem in it goes to About for.
  String get manifestFile;

  /// The guide Help shows, the bar over the side, and the Reference.
  String get guideAsset;
  Widget docsBar(String title);
  Widget reference(ValueChanged<String>? onInsert);

  /// The libraries offered as Lua is typed.
  List<ApiLibrary> get libraries;

  /// About's id field's note (what it should look like), and the line under About.
  String? get idHelper => null;
  String get aboutLine;

  /// The name in the toolbar.
  String get shownName => package.name;

  /// Files listed in order; whether one can be renamed and deleted.
  List<String> get sortedPaths => code.keys.toList()..sort();
  bool canChangeFile(String path) => true;

  /// What shows for a problem in [file] that isn't Lua; null: nothing.
  String? shownFor(String file) => file == manifestFile ? scriptAbout : null;

  /// A file renamed or deleted: what the editor keeps of it follows.
  void fileRenamed(String from, String to) {}
  void fileRemoved(String path) {}

  /// Tiles over About in the sidebar, and what shows for one of them; null: not one of them.
  List<Widget> leadingTiles(BuildContext context) => const [];
  Widget? ownBody(BuildContext context) => null;

  /// Files of its own as Cura has them that aren't Lua, the manifest or the README
  /// ("connect.json"), each one's text, and one put in its place: null when done, else why not.
  List<String> get ownFiles => const [];
  String? ownText(String path) => null;
  String? putOwn(String path, String text) => 'there is no file $path';

  /// Its docs as Cura reads them: the guide's and the API's, and Curator's own as examples.
  String docsOf(String guide);
  List<PackageManifest> get examples;

  /// After Cura's Run: why it ran nothing; null: it ran.
  String? afterRun() => null;

  // MARK: State

  late Map<String, Object?> manifest = {...original.manifest};
  late final Map<String, CodeLineEditingController> code = {
    for (final MapEntry(key: path, value: source) in original.sources.entries) path: _file(source),
  };
  late final _readme = _watched(CuraCodeController(CodeLineEditingController.fromText(original.readme ?? '')));
  final _finds = <String, CodeFindController>{};
  final focus = FocusNode(debugLabel: 'script code');

  /// About's fields, by their key in the manifest.
  late final Map<String, TextEditingController> fields = {
    for (final key in const ['name', 'id', 'version', 'summary', 'author', 'url', 'keywords'])
      key: TextEditingController(text: switch (manifest[key]) { final String s => s, _ => '' }),
  };

  late String shown = firstShown;
  ScriptSide _side = ScriptSide.reference;

  /// What is wrong with it as written, found a moment after the last change.
  List<ScriptProblem> _problems = const [];
  Timer? _checking;

  CodeLineEditingController _watched(CodeLineEditingController c) => c..addListener(changed);
  CodeLineEditingController _file(String source) => _watched(luaCode(source));

  @override
  void initState() {
    super.initState();
    _problems = check(original);
    ranProblems?.addListener(_repaint);
    log?.addListener(_repaint);
    if (widget.cura case final cura?) {
      cura
        ..attach(_site)
        ..addListener(_curaFollowed);
      _ScriptSite.load(guideAsset, docsOf, examples);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
  }

  @override
  void dispose() {
    widget.cura
      ?..removeListener(_curaFollowed)
      ..detach(_site);
    _checking?.cancel();
    ranProblems?.removeListener(_repaint);
    log?.removeListener(_repaint);
    for (final c in [...code.values, _readme]) {
      c
        ..removeListener(changed)
        ..dispose();
    }
    for (final f in _finds.values) {
      f.dispose();
    }
    for (final f in fields.values) {
      f.dispose();
    }
    focus.dispose();
    super.dispose();
  }

  /// Shown again: now, or after the frame being built (a code view tells of its text as it is
  /// first laid out).
  void _repaint() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _repaint());
    } else {
      setState(() {});
    }
  }

  /// Something of it changed: the toolbar follows now, the check a moment later.
  void changed() {
    if (!mounted) return;
    _repaint();
    _checking?.cancel();
    _checking = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _problems = check(package));
    });
  }

  /// The package as it stands.
  P get package => packageOf(
        manifest: manifest,
        sources: {for (final MapEntry(key: path, value: c) in code.entries) path: c.text},
        readme: _readme.text.isEmpty && original.readme == null ? null : _readme.text,
      );

  bool get _edited => package != original;

  // MARK: Leaving

  @override
  bool get losesWork => !readOnly && _edited;

  @override
  String get discardContent => discardText;

  Future<void> _cancel() async {
    if (left || !await _curaMayClose()) return;
    if (!losesWork) return leave();
    if (await askToDiscard() && mounted) discard();
  }

  Future<void> _done() async {
    if (!left && await _curaMayClose()) leave(_edited ? package : null);
  }

  /// Cura's run asked to stop first, while there is one: it goes on until the editor leaves.
  Future<bool> _curaMayClose() async => await widget.cura?.mayClose() ?? true;

  /// Leaving (Done, Discard, quitting's too) stops Cura's run under way: what it changed after would
  /// be lost.
  @override
  void leave([Object? result]) {
    if (widget.cura case final cura? when cura.busy) cura.stop();
    super.leave(result);
  }

  void _run() {
    if (readOnly) return;
    setState(() => _problems = check(package));
    _ran = package;
    onRun?.call(package);
  }

  /// The package as it was last run; null: it hasn't been.
  P? _ran;

  // MARK: Files

  /// The Lua file [file] names (a problem's says src/ first).
  String codePath(String file) => file.startsWith('src/') ? file.substring(4) : file;

  /// Shows [file] at [line], or what a file that isn't Lua is shown in.
  void goTo(String? file, int? line) {
    final path = file == null ? null : codePath(file);
    final c = code[path];
    if (c == null) {
      final other = file == null ? null : shownFor(file);
      if (other != null) setState(() => shown = other);
      return;
    }
    setState(() => shown = path!);
    if (line == null) return;
    final index = (line - 1).clamp(0, c.codeLines.length - 1);
    c.selection = CodeLineSelection.collapsed(index: index, offset: 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      c.makeCursorCenterIfInvisible();
      focus.requestFocus();
    });
  }

  Future<void> _addFile() async {
    final path = await askLuaFileName(context, taken: code.containsKey);
    if (path == null || !mounted) return;
    setState(() {
      code[path] = _file('local M = {}\n\nreturn M\n');
      shown = path;
    });
    changed();
  }

  Future<void> _renameFile(String path) async {
    final to = await askLuaFileName(context, from: path, taken: code.containsKey);
    if (to == null || !mounted) return;
    setState(() {
      code[to] = code.remove(path)!;
      _finds.remove(path)?.dispose();
      fileRenamed(path, to);
      if (shown == path) shown = to;
    });
    changed();
  }

  void _removeFile(String path) {
    setState(() {
      code.remove(path)
        ?..removeListener(changed)
        ..dispose();
      _finds.remove(path)?.dispose();
      fileRemoved(path);
      if (shown == path) shown = firstShown;
    });
    changed();
  }

  /// Puts [text] in the code where the caret is (a function clicked in the Reference).
  void _insert(String text) {
    final c = code[shown];
    if (c == null || readOnly) return;
    c.replaceSelection(text);
    focus.requestFocus();
  }

  // MARK: Cura

  late final _site = _ScriptSite(this);

  /// The line (from 0) Cura last changed each file at, to show it there.
  final _curaChanged = <String, int>{};

  /// The package as Cura has it: its own files, the manifest, the Lua, the README; its
  /// translations to read.
  List<CuraFile> get _curaFiles => [
        for (final p in ownFiles) (path: p, writes: !readOnly),
        (path: manifestFile, writes: !readOnly),
        for (final p in sortedPaths) (path: 'src/$p', writes: !readOnly),
        (path: 'README.md', writes: !readOnly),
        for (final l in original.locales.keys.toList()..sort()) (path: 'locales/$l.json', writes: false),
      ];

  static const _json = JsonEncoder.withIndent('  ');

  String? _curaText(String path) {
    if (path.startsWith('src/')) return switch (code[path.substring(4)]) { final c? => codeText(c), null => null };
    if (path == 'README.md') return codeText(_readme);
    if (path == manifestFile) return '${_json.convert(manifest)}\n';
    if (ownFiles.contains(path)) return ownText(path);
    if (path.startsWith('locales/') && path.endsWith('.json')) {
      if (original.locales[path.substring(8, path.length - 5)] case final texts?) return '${_json.convert(texts)}\n';
    }
    return null;
  }

  /// [text] in [path]'s place (null: the file taken out), a Lua file's and the README's a step of
  /// their Undo, the wiring's and the manifest's undone by Cancel: null when done, else why not.
  String? _curaPut(String path, String? text) {
    if (readOnly) return "it is Curator's own, to read: Duplicate makes a copy to change";
    if (path.startsWith('src/')) {
      final file = path.substring(4), c = code[file];
      if (text == null) {
        if (c == null) return 'there is no file $path';
        if (!canChangeFile(file)) return '$path stays: it is the file that runs';
        _removeFile(file);
        return null;
      }
      if (c == null) {
        if (!_luaFileName.hasMatch(file)) return 'a new file is named src/<name>.lua';
        setState(() => code[file] = _file(text));
        _curaChanged[path] = 0;
        changed();
        return null;
      }
      _curaChanged[path] = putText(c, text) ?? _curaChanged[path] ?? 0;
      return null;
    }
    if (text == null) return "$path can't be taken out";
    if (path == 'README.md') {
      _curaChanged[path] = putText(_readme, text) ?? _curaChanged[path] ?? 0;
      return null;
    }
    if (path == manifestFile) return _putManifest(text);
    if (ownFiles.contains(path)) return putOwn(path, text);
    return 'there is no file $path';
  }

  /// The manifest as Cura wrote it: what About shows may change (and the API level); its id, its
  /// format and the rest stay.
  String? _putManifest(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (e) {
      return '$manifestFile: ${e.message}';
    }
    if (json is! Map<String, Object?>) return '$manifestFile holds an object';
    final next = json;
    const free = {'name', 'version', 'summary', 'author', 'url', 'keywords', 'api'};
    final kept = [
      for (final key in {...manifest.keys, ...json.keys})
        if (!free.contains(key) && jsonEncode(manifest[key]) != jsonEncode(json[key])) key,
    ];
    if (kept.isNotEmpty) return "$manifestFile: ${kept.join(', ')} can't be changed";
    setState(() {
      manifest = next;
      for (final MapEntry(key: key, value: field) in fields.entries) {
        final value = switch (next[key]) { final String s => s, _ => '' };
        if (field.text != value) field.text = value;
      }
    });
    changed();
    return null;
  }

  CuraProblem _curaProblem(ScriptProblem p) {
    final file = p.file;
    return (
      path: file == null ? null : code.containsKey(file) ? 'src/$file' : file,
      line: p.line,
      column: null,
      message: p.where != null && file == null ? '${p.message} (${p.where})' : p.message,
      warning: p.warning,
    );
  }

  ({String path, int from, int to, String text})? get _curaSelection {
    final c = code[shown] ?? (shown == scriptReadme ? _readme : null);
    if (c == null || c.selection.isCollapsed) return null;
    return (path: shown == scriptReadme ? 'README.md' : 'src/$shown', from: c.selection.startIndex + 1, to: c.selection.endIndex + 1, text: c.selectedText);
  }

  String get _curaStatus {
    final showing = code.containsKey(shown)
        ? 'src/$shown'
        : shown == scriptReadme
            ? 'README.md'
            : shown == scriptAbout
                ? manifestFile
                : ownFiles.firstOrNull ?? '';
    final errors = _problems.where((p) => !p.warning).length;
    return '${widget.cura?.host.code.kind.name ?? 'package'} "${package.name}" (${original.id})${readOnly ? ', read only' : ''} · showing $showing'
        '${errors == 0 ? '' : ' · $errors problem${errors == 1 ? '' : 's'}'}';
  }

  /// Shows [path] where Cura last changed it.
  void _curaReveal(String path) {
    final line = _curaChanged[path] ?? 0;
    if (path.startsWith('src/')) return goTo(path, line + 1);
    if (path == 'README.md') {
      setState(() => shown = scriptReadme);
      _readme.selection = CodeLineSelection.collapsed(index: line.clamp(0, _readme.codeLines.length - 1), offset: 0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _readme.makeCursorCenterIfInvisible();
        focus.requestFocus();
      });
      return;
    }
    if (shownFor(path) case final other?) setState(() => shown = other);
  }

  /// Run as its button does, given a moment to start (what it prints, what goes wrong); then
  /// why it ran nothing, if it didn't.
  Future<String?> _curaRun() async {
    if (readOnly || onRun == null) return "it doesn't run here: it is Curator's own, to read";
    _run();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return mounted ? afterRun() : 'the editor is closed';
  }

  /// ⌘\: Cura's panel shown and its prompt given the keyboard; from the prompt, the code.
  void _curaKey() => cura?.key(shown: _side == ScriptSide.cura, show: _showCura);

  void _showCura() {
    if (_side != ScriptSide.cura) setState(() => _side = ScriptSide.cura);
  }

  // MARK: The window

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DialogKeys(
      keys: {
        if (cura != null) for (final k in KeyCommand.codeCura.defaults) k.activator: _curaKey,
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): _run,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): _run,
      },
      child: PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _cancel();
      },
      child: Material(
          color: colors.surface,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _toolbar(context),
            Divider(height: 1, color: colors.line),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _files(context),
                VerticalDivider(width: 1, color: colors.line),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: _body(context)),
                    ...scriptOutput(context,
                        written: _problems, ran: [...?ranProblems?.value.where((p) => p.extension == package.id)], log: log?.value ?? const [], goTo: goTo),
                  ]),
                ),
                if (_side != ScriptSide.none) ...[
                  VerticalDivider(width: 1, color: colors.line),
                  SizedBox(
                    width: CuraPanel.width,
                    child: switch ((_side, cura)) {
                      (ScriptSide.cura, final cura?) => CuraPanel(run: cura, onClose: () => setState(() => _side = ScriptSide.none)),
                      _ => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          docsBar((_side == ScriptSide.reference ? 'Reference' : 'Help').tr),
                          Expanded(
                            child: _side == ScriptSide.reference
                                ? reference(code.containsKey(shown) && !readOnly ? _insert : null)
                                : ScriptGuide(guideAsset),
                          ),
                        ]),
                    },
                  ),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final colors = context.colors, style = AppStyle.of(context);
    final c = code[shown] ?? (shown == scriptReadme ? _readme : null);
    return Container(
      height: style.toolbar + 8,
      color: colors.chrome,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: colors.text)),
        const SizedBox(width: 10),
        Expanded(child: Text(shownName, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: colors.textMuted))),
        if (c != null) ...[
          if (!readOnly) ...undoRedoButtons(context, undo: c.canUndo ? c.undo : null, redo: c.canRedo ? c.redo : null),
          ToolbarButton(
              icon: AppIcon.search.of(context),
              tooltip: 'Find ({key})'.fill({'key': shortcut('⌘F')}),
              onPressed: () => _finds[shown]
                ?..findMode()
                ..focusOnFindInput()),
          const ToolbarDivider(),
        ],
        ToolbarButton(
          icon: AppIcon.code.of(context),
          tooltip: 'Reference'.tr,
          selected: _side == ScriptSide.reference,
          onPressed: () => setState(() => _side = _side == ScriptSide.reference ? ScriptSide.none : ScriptSide.reference),
        ),
        ToolbarButton(
          icon: AppIcon.website.of(context),
          tooltip: 'Help'.tr,
          selected: _side == ScriptSide.help,
          onPressed: () => setState(() => _side = _side == ScriptSide.help ? ScriptSide.none : ScriptSide.help),
        ),
        if (cura != null)
          ToolbarButton(
            icon: AppIcon.cura.of(context),
            tooltip: 'Cura ({key})'.fill({'key': shortcut('⌘\\')}),
            selected: _side == ScriptSide.cura,
            onPressed: () => _side == ScriptSide.cura ? setState(() => _side = ScriptSide.none) : _curaKey(),
          ),
        const ToolbarDivider(),
        if (readOnly)
          FilledButton(onPressed: _cancel, child: Text('Close'.tr))
        else ...[
          if (onRun != null) ...[
            Tip(
              message: 'Run ({key})'.fill({'key': shortcut('⌘R')}),
              child: OutlinedButton(onPressed: _run, child: Text('Run'.tr)),
            ),
            const ToolbarDivider(),
          ],
          OutlinedButton(onPressed: _cancel, child: Text('Cancel'.tr)),
          const SizedBox(width: 8),
          FilledButton(onPressed: _done, child: Text('Done'.tr)),
        ],
      ]),
    );
  }

  /// What the package is made of, to choose what shows: what the editor adds, what it says of
  /// itself, its files, its README.
  Widget _files(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: 210,
      color: colors.chrome,
      child: ListView(padding: const EdgeInsets.all(8), children: [
        ...leadingTiles(context),
        SidebarTile(icon: AppIcon.about.of(context), label: 'About'.tr, selected: shown == scriptAbout, onTap: () => setState(() => shown = scriptAbout)),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 14, 4, 4),
          child: Row(children: [
            Expanded(child: Text('Files'.trIn('heading'), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: colors.textMuted))),
            if (!readOnly)
              Tip(
                message: 'New File'.tr,
                child: IconButton(
                  iconSize: 15,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 24, height: 24),
                  padding: EdgeInsets.zero,
                  color: colors.textMuted,
                  onPressed: _addFile,
                  icon: Icon(AppIcon.add.of(context)),
                ),
              ),
          ]),
        ),
        for (final path in sortedPaths)
          SidebarTile(
            key: ValueKey(path),
            icon: AppIcon.code.of(context),
            label: path,
            selected: shown == path,
            onTap: () => setState(() => shown = path),
            trailing: readOnly || !canChangeFile(path)
                ? null
                : AppPopupMenuButton<VoidCallback>(
                    tooltip: 'File'.tr,
                    padding: EdgeInsets.zero,
                    iconSize: 14,
                    constraints: const BoxConstraints(minWidth: 140),
                    icon: Icon(AppIcon.more.of(context), color: code[path]!.text != original.sources[path] ? colors.accent : colors.textMuted),
                    onSelected: (action) => action(),
                    itemBuilder: (context) => [
                      menuItem(context, value: () => _renameFile(path), child: Text('Rename…'.tr)),
                      menuItem(context, value: () => _removeFile(path), child: Text('Delete'.tr)),
                    ],
                  ),
          ),
        const SizedBox(height: 6),
        SidebarTile(icon: AppIcon.copy.of(context), label: 'README', selected: shown == scriptReadme, onTap: () => setState(() => shown = scriptReadme)),
      ]),
    );
  }

  Widget _body(BuildContext context) {
    if (ownBody(context) case final own?) return own;
    if (shown == scriptAbout) return _aboutPage(context);
    final code = this.code[shown] ?? _readme;
    return KeyedSubtree(
      key: ValueKey(shown),
      child: CodeView(
        controller: code,
        findController: _finds[shown] ??= CodeFindController(code),
        focusNode: focus,
        readOnly: readOnly,
        prompts: shown == scriptReadme ? const NoPrompts() : LuaPrompts(() => code.text, libraries: libraries),
        kindOf: luaPromptKind,
      ),
    );
  }

  /// What the manifest says: its name, id, version, summary, who made it.
  Widget _aboutPage(BuildContext context) {
    final colors = context.colors;
    void set(String key, String value) {
      setState(() {
        final text = value.trim();
        manifest = {
          for (final MapEntry(key: k, value: v) in manifest.entries)
            if (k != key || text.isNotEmpty) k: k == key ? text : v,
          if (!manifest.containsKey(key) && text.isNotEmpty) key: text,
        };
      });
      changed();
    }

    Widget field(String key, String label, {String? hint, String? helper, bool locked = false}) {
      final frozen = readOnly || locked;
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: ExcludeFocus(
          excluding: frozen,
          child: IgnorePointer(
            ignoring: frozen,
            child: AppTextField(
                controller: fields[key]!, label: label, hint: hint, helper: helper, readOnly: frozen, onChanged: (v) => set(key, v)),
          ),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.fromLTRB(28, 22, 28, 28), children: [
      Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            field('name', 'Name'.tr),
            // Its id is what its switch and what it keeps are kept under: set once.
            field('id', 'ID'.tr, locked: true, helper: idHelper),
            field('version', 'Version'.tr, hint: '1.0.0'),
            field('summary', 'Summary'.tr),
            field('author', 'Author'.tr),
            field('url', 'Website'.tr, hint: 'https://'),
            field('keywords', 'Search Words'.tr),
            Text(aboutLine, style: TextStyle(fontSize: 12, color: colors.textMuted)),
          ]),
        ),
      ),
    ]);
  }
}

final _luaFileName = RegExp(r'^[A-Za-z0-9_]+(/[A-Za-z0-9_]+)*\.lua$');

/// Asks for a Lua file's name in a package ([from]: the one it has, renamed), one no file of it
/// has ([taken]); null: cancelled.
Future<String?> askLuaFileName(BuildContext context, {String? from, required bool Function(String path) taken}) {
  final name = TextEditingController(text: from ?? '');
  return showAppDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(builder: (context, setState) {
      final text = name.text.trim();
      final problem = text.isEmpty || text == from
          ? ''
          : !_luaFileName.hasMatch(text)
              ? 'Use letters, digits and _, ending in .lua'.tr
              : taken(text)
                  ? 'Another file has this name'.tr
                  : null;
      return AppDialog(
        title: Text(from == null ? 'New File'.tr : 'Rename File'.tr),
        content: SizedBox(
          width: dialogWidth(context, 340),
          child: AppTextField(
            controller: name,
            label: 'Name',
            hint: 'util.lua',
            autofocus: true,
            bad: problem != null && problem.isNotEmpty,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => problem == null ? Navigator.pop(context, text) : null,
          ),
        ),
        status: problem == null || problem.isEmpty ? null : Text(problem, style: TextStyle(color: context.colors.erase)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
          FilledButton(onPressed: problem == null ? () => Navigator.pop(context, text) : null, child: Text(from == null ? 'Add'.tr : 'Rename'.tr)),
        ],
      );
    }),
  ).whenComplete(name.dispose);
}

/// What a word offered as Lua is typed is, shown beside it: an API function's signature, else
/// its kind.
String? luaPromptKind(CodePrompt prompt) => prompt is! LuaPrompt
    ? null
    : prompt.function?.signature ??
        switch (prompt.kind) {
          LuaKind.keyword => 'keyword'.trIn('lua'),
          LuaKind.function => 'function'.trIn('lua'),
          LuaKind.library => 'library'.trIn('lua'),
          LuaKind.value => 'value'.trIn('lua'),
          LuaKind.local => null,
        };

/// Under an editor's code: what is wrong with the package as [written] and as it [ran] (a
/// click goes to the place, [goTo]), then the lines it printed ([log]).
List<Widget> scriptOutput(BuildContext context,
    {required List<ScriptProblem> written, required List<ScriptProblem> ran, required List<String> log, required void Function(String? file, int? line) goTo}) {
  final colors = context.colors;
  final all = [...written.where((p) => !p.warning), ...ran, ...written.where((p) => p.warning)];
  return [
    if (all.isNotEmpty) ...[
      Divider(height: 1, color: colors.line),
      CodeProblemList(problems: [
        for (final p in all)
          (
            text: [if (p.file != null) '${p.file}${p.line == null ? '' : ':${p.line}'}: ', p.message, if (p.where != null && p.file == null) ' (${p.where})'].join(),
            error: !p.warning,
            onTap: p.file == null ? null : () => goTo(p.file, p.line),
          ),
      ]),
    ],
    if (log.isNotEmpty) ...[
      Divider(height: 1, color: colors.line),
      Container(
        height: 92,
        color: colors.chrome,
        child: ListView(
          reverse: true,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          children: [
            for (final line in log.reversed) Text(line, style: monospace.copyWith(fontSize: 12, height: 1.4, color: colors.text)),
          ],
        ),
      ),
    ],
  ];
}

/// Nothing is offered as the README is typed.
class NoPrompts implements CodeAutocompletePromptsBuilder {
  const NoPrompts();
  @override
  CodeAutocompleteEditingValue? build(BuildContext context, CodeLine codeLine, CodeLineSelection selection) => null;
}

/// A guide an editor's Help shows: the one at [asset] (to writing an extension,
/// `extensionGuideAsset`, or a plugin).
class ScriptGuide extends StatefulWidget {
  const ScriptGuide(this.asset, {super.key});
  final String asset;
  @override
  State<ScriptGuide> createState() => _ScriptGuideState();
}

class _ScriptGuideState extends State<ScriptGuide> {
  static final _texts = <String, String>{};
  late final Future<String> _loading =
      _texts[widget.asset] != null ? Future.value(_texts[widget.asset]) : rootBundle.loadString(widget.asset).then((t) => _texts[widget.asset] = shortcut(t)); // its keys as written here

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: context.colors.chrome,
        child: FutureBuilder(
          future: _loading,
          builder: (context, guide) => guide.data == null
              ? const SizedBox.shrink()
              : SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), child: MarkdownText(guide.data!)),
        ),
      );
}

/// One more part of a reference, under a heading: what isn't a library's (a plugin's events,
/// the app's commands), each row as it is shown, what it says, and what a click puts in the code.
typedef ReferenceSection = ({String title, String? summary, List<({String signature, String summary, String insert})> rows});

/// An API to look things up in: every socket with its ports and properties, every library
/// with its functions, then [sections], searched as typed. A click on a function puts its call
/// in the code ([onInsert]); on a port, a function for it. The extensions' ([ExtensionApi])
/// unless another's [sockets] and [libraries] are given (the plugins').
class ExtensionReference extends StatefulWidget {
  const ExtensionReference({super.key, this.onInsert, this.sockets = ExtensionApi.sockets, this.libraries = ExtensionApi.libraries, this.sections = const []});
  final ValueChanged<String>? onInsert;
  final List<ApiSocket> sockets;
  final List<ApiLibrary> libraries;
  final List<ReferenceSection> sections;

  @override
  State<ExtensionReference> createState() => _ExtensionReferenceState();
}

class _ExtensionReferenceState extends State<ExtensionReference> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  /// A function's call as it would be typed: its signature up to what it gives.
  static String callOf(ApiFunction f) => f.signature.split(' → ').first;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final words = _query.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    bool matches(Iterable<String> texts) {
      final all = texts.join(' ').toLowerCase();
      return words.every(all.contains);
    }

    final mono = monospace.copyWith(fontSize: 12.5, color: colors.text, fontWeight: FontWeight.w600);
    final muted = TextStyle(fontSize: 12, height: 1.4, color: colors.textMuted);
    Widget heading(String text, String? summary) => Padding(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: colors.text)),
            if (summary != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(summary, style: muted)),
          ]),
        );
    Widget entry(String signature, String summary, {String? example, VoidCallback? onTap, int since = 1}) => InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(TextSpan(children: [
                TextSpan(text: signature, style: mono),
                if (since > 1) TextSpan(text: '  API $since', style: muted.copyWith(fontSize: 11)),
              ])),
              const SizedBox(height: 2),
              Text(summary, style: muted),
              if (example != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: colors.surface, borderRadius: AppStyle.of(context).radius(6)),
                  child: Text(example, style: monospace.copyWith(fontSize: 12, height: 1.4, color: colors.text)),
                ),
            ]),
          ),
        );

    final insert = widget.onInsert;
    final rows = <Widget>[];
    for (final socket in widget.sockets) {
      final ports = [for (final p in socket.ports) if (matches([socket.type, socket.title, p.name, p.signature, p.summary])) p];
      final props = [for (final p in socket.props) if (matches([socket.type, socket.title, p.name, p.summary])) p];
      if (ports.isEmpty && props.isEmpty) continue;
      rows.add(heading('${socket.title} · socket', socket.summary));
      for (final p in ports) {
        rows.add(entry(p.signature, p.summary,
            since: p.since, onTap: insert == null ? null : () => insert('-- ${socket.type}.${p.name}\nfunction M.${p.signature.split(' → ').first}\nend\n')));
      }
      for (final p in props) {
        rows.add(entry('${p.name}  (${p.type.name}${p.fallback == null ? '' : ', ${p.fallback}'})', p.summary, since: p.since));
      }
    }
    for (final library in widget.libraries) {
      final functions = [for (final f in library.functions) if (matches([f.name, f.signature, f.summary])) f];
      final values = [for (final v in library.values) if (matches(['${library.name}.${v.$1}', v.$2])) v];
      if (functions.isEmpty && values.isEmpty) continue;
      rows.add(heading(library.name, library.summary));
      for (final f in functions) {
        rows.add(entry(f.signature, f.summary, example: f.example, since: f.since, onTap: insert == null ? null : () => insert(callOf(f))));
      }
      for (final (name, summary) in values) {
        rows.add(entry('${library.name}.$name', summary, onTap: insert == null ? null : () => insert('${library.name}.$name')));
      }
    }
    for (final section in widget.sections) {
      final found = [for (final r in section.rows) if (matches([section.title, r.signature, r.summary])) r];
      if (found.isEmpty) continue;
      rows.add(heading(section.title, section.summary));
      for (final r in found) {
        rows.add(entry(r.signature, r.summary, onTap: insert == null ? null : () => insert(r.insert)));
      }
    }
    return ColoredBox(
      color: colors.chrome,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: AppTextField(controller: _query, label: 'Search'.tr, onChanged: (_) => setState(() {})),
        ),
        Expanded(
          child: rows.isEmpty
              ? Center(child: Text('No results'.tr, style: muted))
              : ListView(padding: const EdgeInsets.only(bottom: 20), children: rows),
        ),
      ]),
    );
  }
}

/// What a script editor gives Cura ([CodeSite]): the package as its files, put through the
/// editor; its docs, the guide's and the API's in topics, Curator's own as examples.
class _ScriptSite extends CodeSite {
  _ScriptSite(this.s);
  final ScriptEditorState s;

  /// The docs of each guide, made once.
  static final _docs = <String, List<({String topic, String text})>>{};

  /// [guide]'s docs made, if they aren't: [docsOf] its text, and [examples]' files.
  static void load(String guide, String Function(String guide) docsOf, List<PackageManifest> examples) {
    if (_docs.containsKey(guide)) return;
    _docs[guide] = const [];
    unawaited(rootBundle.loadString(guide).then((text) => _docs[guide] = [
          ...CuraTools.sections(docsOf(text)),
          for (final p in examples)
            for (final MapEntry(key: path, value: bytes) in p.files.entries)
              if (!path.startsWith('assets/')) (topic: 'examples/${p.id}/$path', text: utf8.decode(bytes, allowMalformed: true)),
        ]).catchError((Object _) => _docs.remove(guide) ?? const []));
  }

  List<({String topic, String text})> get _topics => _docs[s.guideAsset] ?? const [];

  @override
  BuildContext get context => s.context;
  @override
  String get status => s._curaStatus;
  @override
  void reveal(String path) => s._curaReveal(path);
  @override
  void showCura() => s._showCura();

  @override
  void focusCode() {
    // No code shown (the wiring, About): the prompt lets go, and the page has the keys.
    s.code.containsKey(s.shown) || s.shown == scriptReadme ? s.focus.requestFocus() : s.cura?.field.unfocus();
  }

  @override
  List<CuraFile> get files => s._curaFiles;
  @override
  String? get newFiles => s.readOnly ? null : 'src/<name>.lua';
  @override
  bool isNewFile(String path) => !s.readOnly && path.startsWith('src/') && _luaFileName.hasMatch(path.substring(4)) && !s.code.containsKey(path.substring(4));
  @override
  String? text(String path) => s._curaText(path);
  @override
  Future<String?> put(String path, String? text) async => s._curaPut(path, text);
  @override
  ({String path, int from, int to, String text})? get selection => s._curaSelection;
  @override
  Future<List<CuraProblem>> check() async => [for (final p in s.check(s.package)) s._curaProblem(p)];
  @override
  ({List<CuraProblem> problems, bool stale})? get ran => s._ran == null
      ? null
      : (problems: [for (final p in s.ranProblems?.value ?? const <ScriptProblem>[]) if (p.extension == s.original.id) s._curaProblem(p)], stale: s.package != s._ran);
  @override
  List<String> get log => s.packageLog?.of(s.original.id) ?? const [];
  @override
  int get logged => s.packageLog?.printed(s.original.id) ?? 0;
  @override
  Future<String?> run() => s._curaRun();
  @override
  List<String> get topics => [for (final d in _topics) d.topic];
  @override
  Future<String?> doc(String topic) async => [for (final d in _topics) if (d.topic == topic) d.text].firstOrNull;
}
