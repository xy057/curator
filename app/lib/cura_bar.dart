/// Cura in a project's tab: a conversation run in the background ([CuraRun], one a tab, a
/// [CuraChat]), and the bar it is asked from over the editor ([CuraBar]: Edit ▸ Cura…, `\`, the timeline's button),
/// slim, or opened out to the conversation.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart' show CuraTools;

import 'app_colors.dart';
import 'app_icons.dart';
import 'cura_chat.dart';
import 'cura_host.dart';
import 'editor_controller.dart';
import 'l10n/l10n.dart';
import 'remote_ai.dart';
import 'settings_dialog.dart';
import 'ui_kit.dart';

export 'cura_chat.dart' show CuraLine, CuraLineKind, confirmStopCura, curaPlain;

/// A tab's conversation with Cura over its project ([AppCuraHost]): run in the background, so
/// the bar may close and the user go on; a question back opens it.
class CuraRun extends CuraChat {
  CuraRun(this.controller,
      {required super.settings,
      required String Function() title,
      required VoidCallback? Function(String id) commandOf,
      bool Function()? free,
      required super.confirmStop,
      super.onAsked,
      super.onFinished}) {
    host = AppCuraHost(controller, settings: settings, title: title, commandOf: commandOf, onAsk: ask, free: free ?? () => true, onEnd: letGo);
    _runs[controller] = this;
  }

  final EditorController controller;
  @override
  late final AppCuraHost host;

  static final _runs = Expando<CuraRun>();

  /// [controller]'s tab's, once it has one.
  static CuraRun? of(EditorController controller) => _runs[controller];

  /// What is selected in the project, and in the script while its panel shows.
  @override
  String? get selection {
    final script = host.code.selection;
    final lines = script == null || script.text.trim().isEmpty
        ? null
        : '${script.path} ${script.from == script.to ? 'line ${script.from}' : 'lines ${script.from}-${script.to}'}:\n'
            '${script.text.length > 4000 ? '${CuraTools.clip(script.text, 4000)}…' : script.text}';
    return switch ((curaSelection(controller), lines)) {
      (null, null) => null,
      (final project?, null) => project,
      (null, final script?) => script,
      (final project?, final script?) => '$project\n$script',
    };
  }

  @override
  void stopHost() => host.stop();

  @override
  void dispose() {
    if (_runs[controller] == this) _runs[controller] = null;
    super.dispose();
  }
}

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
  /// while [focus]; nothing while Cura's own harness is off ([RemoteAi.harness]).
  static void show(CuraRun run, {bool focus = true}) {
    if (!RemoteAi.harness) return;
    // Hide any other tab's bar first without restoring its focus, so two portals never mount
    // sharing the static FocusNodes or race post-frame focus restoration.
    if (shown.value != null && shown.value != run) close(restoreFocus: false);
    shown.value = run;
    if (!focus) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        // No model chosen, no prompt: the bar itself, for Esc.
        if (shown.value == run) (run.ready ? _field : _focus).requestFocus();
      })
      ..scheduleFrame();
  }

  static bool _restoreFocus = true;

  static bool _ownsFocus(FocusNode node) => node == _focus || node == _field || _focus.descendants.contains(node);

  /// The toolbar's button: closes [run]'s bar, or shows it.
  static void toggle(CuraRun run) => shown.value == run ? close() : show(run);

  static void close({bool restoreFocus = true}) {
    _restoreFocus = restoreFocus;
    shown.value = null;
  }

  @override
  State<CuraBar> createState() => _CuraBarState();
}

/// Where [run]'s bar is drawn while it shows ([CuraBar.shown]): over [child], its tab's page, and
/// under a dialog opened over that (an entry of the bar's own in the overlay would be put back
/// over every dialog as one opens).
class CuraBarPortal extends StatefulWidget {
  const CuraBarPortal({super.key, required this.run, this.onClosed, required this.child});
  final CuraRun run;
  final VoidCallback? onClosed;
  final Widget child;

  @override
  State<CuraBarPortal> createState() => _CuraBarPortalState();
}

class _CuraBarPortalState extends State<CuraBarPortal> {
  final _portal = OverlayPortalController();
  FocusNode? _before;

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
    if (shows) {
      final current = FocusManager.instance.primaryFocus;
      _before = current != null && !CuraBar._ownsFocus(current) ? current : null;
      _portal.show();
    } else {
      final restore = CuraBar._restoreFocus;
      CuraBar._restoreFocus = true;
      final hadFocus = CuraBar._focus.hasFocus;
      final before = _before;
      _before = null;
      _portal.hide();
      if (restore && hadFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (before != null &&
              before.context != null &&
              before.canRequestFocus &&
              before is! FocusScopeNode &&
              (ModalRoute.of(before.context!)?.isCurrent ?? true)) {
            before.requestFocus();
          } else {
            widget.onClosed?.call();
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      OverlayPortal(controller: _portal, overlayChildBuilder: (_) => CuraBar(run: widget.run, onClose: CuraBar.close), child: widget.child);
}

class _CuraBarState extends State<CuraBar> {
  static const _width = 640.0, _logHeight = 380.0;

  CuraRun get _run => widget.run;

  @override
  void initState() {
    super.initState();
    _listen(_run);
  }

  /// [run]'s lines heard, and its project and Script panel for what is selected ("With the
  /// selection"); not what is typed, which its field shows by itself.
  void _listen(CuraRun run, {bool on = true}) {
    if (on) {
      run.addListener(_changed);
      run.controller.addListener(_selected);
      run.host.code.addListener(_selected);
    } else {
      run.removeListener(_changed);
      run.controller.removeListener(_selected);
      run.host.code.removeListener(_selected);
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
    super.dispose();
  }

  bool _hasSelection = false;

  void _selected() {
    final has = _run.selection != null;
    if (has != _hasSelection && mounted) setState(() => _hasSelection = has);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// The prompt's keys first (↩ sends it; the commands' picker), then Esc closes.
  KeyEventResult _key(FocusNode _, KeyEvent event) {
    // The bar's Focus hears its conversation's text and buttons too: the picker only the prompt's.
    if (CuraPromptField.onKey(_run, event, field: CuraBar._field) == KeyEventResult.handled) return KeyEventResult.handled;
    if (CuraBar._field.hasPrimaryFocus && isComposing(_run.draft)) return KeyEventResult.ignored;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onClose();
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
                elevation: floatingElevation(context, 16),
                shadowColor: Colors.black.withValues(alpha: 0.2),
                animationDuration: Duration.zero,
                shape: floatingShape(context),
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
                          child: _run.lines.isEmpty ? const SizedBox(height: 48) : CuraLines(chat: _run, shrinkWrap: true),
                        ),
                      ),
                      Divider(height: 1, color: colors.line),
                    ],
                    if (_run.question case final q?) Flexible(child: CuraQuestionView(chat: _run, q: q)),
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
  /// Close; under it, the commands being typed, what is selected, said to go with the prompt; no
  /// model, where to choose one.
  Widget _prompt(BuildContext context, bool expanded) {
    final colors = context.colors;
    final asking = _run.question != null, ready = _run.ready;
    final selected = ready && !asking && (_hasSelection = _run.selection != null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Icon(AppIcon.cura.of(context), size: 18, color: colors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: ready
                ? CuraPromptField(chat: _run, focusNode: CuraBar._field)
                : Text(_run.settings.curaOwnAgent ? 'Your own agent is on.'.tr : 'Choose Cura’s model in Settings ▸ Cura.'.tr,
                    style: TextStyle(fontSize: 13, color: colors.textMuted)),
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
        Padding(padding: const EdgeInsets.only(left: 20, right: 8), child: CuraCommandList(chat: _run)),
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
    return InkWell(
      onTap: () => CuraBar._expanded.value = true,
      hoverColor: colors.line.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(42, 2, 16, 10),
        child: Text(
          curaPlain(last.text),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: failed ? Theme.of(context).colorScheme.error : colors.textMuted),
        ),
      ),
    );
  }
}
