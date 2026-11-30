import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'app_icons.dart';
import 'ui_kit.dart';
import 'l10n/l10n.dart';

/// The space between a dialog's groups of fields (a field is [AppStyle.field] tall, its label
/// over it).
double dialogGap(BuildContext context) => 16;

/// A dialog's row ([AppCheckRow]): a list in a dialog is this many rows tall.
double dialogRowHeight(BuildContext context) => AppStyle.of(context).row;

/// A dialog body's width for [base] px of content: a fifth more, as a dialog's padding and text
/// are larger than Material's.
double dialogWidth(BuildContext context, double base) => (base * 1.2).roundToDouble();

/// A dialog for the app: always use it rather than [AlertDialog].
///
/// A title, a body that scrolls when the window is short, and a footer with [leading] buttons at
/// its left, a [status] (a problem in what was typed) beside them, and the [actions] at its
/// right, the default one last: Return presses it ([DialogKeys]). [divided] draws a hairline above the footer, for a body that is a
/// list or a table. [UiStyle.refined] sets it as a desktop editor does; [UiStyle.carbon] as
/// Carbon's modal: square, its footer's buttons 40 px tall and edge to edge at its right.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    this.content,
    this.leading = const [],
    this.status,
    required this.actions,
    this.divided = false,
    this.confirmsOnReturn = true,
    this.onEscape,
    this.maxWidth = 820,
  });

  final Widget title;
  final Widget? content;
  final List<Widget> leading;
  final Widget? status;
  final List<Widget> actions;
  final bool divided;

  /// Whether Return presses the default button. Not where that throws work away (Discard): a
  /// key pressed once too often must not.
  final bool confirmsOnReturn;

  /// Esc, in a dialog a click outside doesn't close (so Esc doesn't either); null: nothing more.
  final VoidCallback? onEscape;

  /// The widest it gets: more for a body that is a canvas (a macro's graph).
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final dialog = theme.dialogTheme;
    final carbon = AppStyle.of(context).isCarbon;
    final pad = carbon ? 16.0 : 24.0;
    final body = <Widget>[
      Padding(
        padding: carbon ? EdgeInsets.fromLTRB(pad, 16, 48, 0) : EdgeInsets.fromLTRB(pad, 22, pad, 6),
        child: DefaultTextStyle(style: dialog.titleTextStyle ?? theme.textTheme.titleLarge!, child: title),
      ),
      if (content != null)
        Flexible(
          child: SingleChildScrollView(
            // Carbon: 8 px under the heading, 48 over the footer.
            padding: carbon ? EdgeInsets.fromLTRB(pad, 8, pad, 48) : EdgeInsets.fromLTRB(pad, 10, pad, 18),
            child: DefaultTextStyle(style: dialog.contentTextStyle ?? theme.textTheme.bodyMedium!, child: content!),
          ),
        )
      else
        SizedBox(height: carbon ? 48 : 12),
      if (divided) Divider(height: 1, color: colors.line),
      if (carbon)
        _carbonFooter(context)
      else
        DialogButtons(
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, divided ? 16 : 0, pad, 20),
            child: Row(children: [
              ...leading,
              if (status != null)
                Expanded(child: _status(13, EdgeInsets.only(left: leading.isEmpty ? 0 : 12, right: 12)))
              else
                const Spacer(),
              for (final (i, action) in actions.indexed) ...[if (i > 0) const SizedBox(width: 8), action],
            ]),
          ),
        ),
    ];
    return DialogKeys(
      onReturn: confirmsOnReturn ? _defaultAction : null,
      onEscape: onEscape,
      child: Dialog(
        insetPadding: const EdgeInsets.all(32),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: 380, maxWidth: maxWidth),
          child: IntrinsicWidth(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
          ),
        ),
      ),
    );
  }

  /// What Return does ([DialogKeys]): the default button's press, the filled one last among the
  /// [actions], or the only one there is (an OK); null while it is greyed out.
  VoidCallback? get _defaultAction => switch (actions) {
        [final ButtonStyleButton only] => only.onPressed,
        [..., final FilledButton last] => last.onPressed,
        _ => null,
      };

  /// Carbon's modal footer, slim: [_footerHeight] tall, each action a quarter of the dialog wide
  /// (narrower when there are more than two beside [leading] or a [status], which take the rest),
  /// the default one at the right; [leading] as ghost buttons as tall as the footer.
  Widget _carbonFooter(BuildContext context) {
    final extras = leading.isNotEmpty || status != null;
    final slots = math.max(4, actions.length + (extras ? 2 : 0));
    final rest = slots - actions.length;
    return SizedBox(
      height: _footerHeight,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (rest > 0)
          Expanded(
            flex: rest,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ...leading.map((b) => _FooterButtons(ghost: true, child: b)),
              if (status != null) Expanded(child: Align(alignment: Alignment.centerLeft, child: _status(14, const EdgeInsets.symmetric(horizontal: 16)))),
            ]),
          ),
        for (final action in actions) Expanded(child: _FooterButtons(child: action)),
      ]),
    );
  }

  /// The [status], in [size] px text, cut short to one line.
  Widget _status(double size, EdgeInsets padding) => Padding(
        padding: padding,
        child: DefaultTextStyle.merge(style: TextStyle(fontSize: size), overflow: TextOverflow.ellipsis, child: status!),
      );
}

/// Carbon's md button height, the modal footer's (its own spec has 64, which sits heavy here).
const _footerHeight = 40.0;

/// A Carbon modal's footer button: filling its slot, [_footerHeight] tall, its label at the left; a
/// secondary one ($button-secondary) for a text or outlined button, or with [ghost] a ghost one
/// as wide as its label.
class _FooterButtons extends StatelessWidget {
  const _FooterButtons({required this.child, this.ghost = false});
  final Widget child;
  final bool ghost;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final k = CarbonColors.maybeOf(context)!;
    final footer = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(ghost ? const Size(0, _footerHeight) : const Size.fromHeight(_footerHeight)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
      alignment: Alignment.centerLeft,
    );
    final secondary = footer.merge(_carbonSecondary(k)).merge(theme.filledButtonTheme.style);
    return Theme(
      data: theme.copyWith(
        filledButtonTheme: FilledButtonThemeData(style: footer.merge(theme.filledButtonTheme.style)),
        textButtonTheme:
            TextButtonThemeData(style: ghost ? footer.merge(theme.textButtonTheme.style) : secondary),
        outlinedButtonTheme: OutlinedButtonThemeData(style: secondary),
      ),
      child: child,
    );
  }
}

/// Carbon's secondary button: white on $button-secondary.
ButtonStyle _carbonSecondary(CarbonColors k) => ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
          ? k.buttonDisabled
          : s.contains(WidgetState.pressed)
              ? k.secondaryActive
              : s.contains(WidgetState.hovered)
                  ? k.secondaryHover
                  : k.secondary),
      foregroundColor:
          WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? k.onColorDisabled : Colors.white),
      side: const WidgetStatePropertyAll(BorderSide.none),
    );

/// A dialog's button: Refined's 34 px with a 14 px label (the theme's, which names the font);
/// Carbon's medium (40 px) button at the normal density.
ButtonStyle dialogButtonStyle(BuildContext context) {
  final label = Theme.of(context).textTheme.labelLarge!;
  if (AppStyle.of(context).isCarbon) {
    return ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
      padding: const WidgetStatePropertyAll(EdgeInsets.fromLTRB(15, 0, 63, 0)),
      textStyle: WidgetStatePropertyAll(label.copyWith(fontSize: 14, fontWeight: FontWeight.w400, letterSpacing: 0.16)),
    );
  }
  return ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(76, 34)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18)),
    textStyle: WidgetStatePropertyAll(label.copyWith(fontSize: 14, fontWeight: FontWeight.w500, letterSpacing: 0)),
  );
}

/// A dialog's footer buttons: [dialogButtonStyle]'s size, and a text button (Cancel, an extra
/// action) outlined in Refined, so every button's edge, not its label, is where the dialog's
/// content starts and ends; Carbon's secondary button in Carbon.
class DialogButtons extends StatelessWidget {
  const DialogButtons({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final size = dialogButtonStyle(context);
    final k = CarbonColors.maybeOf(context);
    final outlined = k != null
        ? size.merge(_carbonSecondary(k)).merge(theme.filledButtonTheme.style)
        : size.merge(theme.outlinedButtonTheme.style);
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: k != null
              ? outlined
              : outlined.copyWith(
                  side: WidgetStateProperty.resolveWith((s) => BorderSide(
                      color: s.contains(WidgetState.disabled) ? colors.line.withValues(alpha: 0.6) : colors.line)),
                ),
        ),
        filledButtonTheme: FilledButtonThemeData(style: size.merge(theme.filledButtonTheme.style)),
        outlinedButtonTheme: OutlinedButtonThemeData(style: outlined),
      ),
      child: child,
    );
  }
}

/// A text field for a dialog: [AppStyle.field] tall under its label, a [helper] beneath it.
///
/// [bad] outlines it in red with no message (Carbon adds its warning icon): the usual way to say
/// a field doesn't read yet. An empty [label] draws none (a field in a row that names it).
class AppTextField extends StatelessWidget {
  const AppTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.helper,
    this.bad = false,
    this.autofocus = false,
    this.maxLength,
    this.keyboardType,
    this.inputFormatters,
    this.onChanged,
    this.onSubmitted,
    this.onTap,
    this.focusNode,
    this.obscureText = false,
    this.suffix,
    this.lines = 1,
    this.textStyle,
    this.readOnly = false,
  });

  final TextEditingController controller;

  /// Shown and selectable, not typed in.
  final bool readOnly;

  /// Lines shown: more than one, a field that takes them (Return starts one), as tall as they
  /// are and growing with what is typed up to three times as many.
  final int lines;

  /// Over the field's own text style (monospace, for code).
  final TextStyle? textStyle;

  /// Dots for what is typed (a key).
  final bool obscureText;

  /// A small button at the field's right end (show what [obscureText] hides).
  final Widget? suffix;
  final FocusNode? focusNode;
  final String label;
  final String? hint, helper;
  final bool bad;
  final bool autofocus;
  final int? maxLength;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = AppStyle.of(context);
    final k = CarbonColors.maybeOf(context);
    final borders = fieldBorders(context, bad: bad);
    final fill = fieldFill(context);
    final text = (k == null ? const TextStyle(fontSize: 14) : TextStyle(fontSize: 14, letterSpacing: 0.16, color: k.textPrimary))
        .merge(textStyle);
    final multiline = lines > 1;
    final field = SizedBox(
        height: multiline ? null : style.field,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: autofocus,
          readOnly: readOnly,
          maxLength: maxLength,
          obscureText: obscureText,
          autocorrect: !obscureText && !multiline,
          enableSuggestions: !obscureText && !multiline,
          minLines: multiline ? lines : null,
          maxLines: multiline ? lines * 3 : 1,
          keyboardType: multiline ? TextInputType.multiline : keyboardType,
          inputFormatters: inputFormatters,
          onTap: onTap,
          // Proportional figures: a tabular 1 stands in a wide slot, its text looking indented.
          style: text,
          decoration: InputDecoration(
            isDense: true,
            filled: fill != null,
            fillColor: fill,
            hoverColor: k?.fieldHover,
            hintText: hint?.tr,
            hintStyle: text.copyWith(color: k?.textPlaceholder ?? colors.textMuted.withValues(alpha: 0.6)),
            counterText: '',
            contentPadding: EdgeInsets.symmetric(horizontal: style.fieldInset, vertical: k == null ? 8 : 11),
            enabledBorder: borders.rest,
            focusedBorder: borders.focused,
            border: borders.rest,
            // Carbon's invalid field: its warning icon at the right.
            suffixIcon: suffix ?? (k != null && bad ? Icon(AppIcon.invalid.of(context), size: 16, color: k.error) : null),
            suffixIconConstraints:
                suffix != null ? BoxConstraints.tightFor(width: style.field, height: style.field) : const BoxConstraints.tightFor(width: 32, height: 16),
          ),
          onChanged: onChanged,
          onSubmitted: onSubmitted,
        ),
      );
    if (label.isEmpty && helper == null) return field;
    return FieldLabel(
      label: label,
      child: helper == null
          ? field
          : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              field,
              Padding(
                padding: EdgeInsets.only(top: k == null ? 5 : 4),
                child: Text(helper!.tr,
                    style: k == null
                        ? TextStyle(fontSize: 12.5, color: colors.textMuted)
                        : TextStyle(fontSize: 12, height: 16 / 12, letterSpacing: 0.32, color: k.textHelper)),
              ),
            ]),
    );
  }
}

/// A [DropdownMenu] (a select that filters as it is typed in) as a dialog's field: an
/// [AppTextField]'s measures and borders, with the select's arrow. Build the menu with the
/// [decoration], [textStyle] and [arrow] given.
Widget dialogMenuField(
  BuildContext context, {
  required Widget Function(InputDecorationTheme decoration, TextStyle textStyle, Widget arrow) menu,
}) {
  final colors = context.colors;
  final style = AppStyle.of(context);
  final borders = fieldBorders(context);
  final fill = fieldFill(context);
  return IconButtonTheme(
    // The menu's arrow button no bigger than the field, so it sits in its middle.
    data: IconButtonThemeData(
      style: IconButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(24, 24),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    ),
    child: menu(
      InputDecorationTheme(
        isDense: true,
        filled: fill != null,
        fillColor: fill,
        contentPadding: EdgeInsets.symmetric(horizontal: style.fieldInset, vertical: style.isCarbon ? 11 : 8),
        constraints: BoxConstraints.tightFor(height: style.field),
        suffixIconConstraints: BoxConstraints.tightFor(width: style.field, height: style.field),
        border: borders.rest,
        enabledBorder: borders.rest,
        focusedBorder: borders.focused,
      ),
      TextStyle(fontSize: 14, letterSpacing: style.isCarbon ? 0.16 : null),
      Icon(AppIcon.select.of(context), size: 16, color: style.isCarbon ? colors.text : colors.textMuted),
    ),
  );
}

/// A row of a list of choices: a checkbox and its [label], a [trailing] widget at the right;
/// [dialogRowHeight] tall, flush with the dialog's other content. With no [onChanged], greyed
/// out: a choice that is always as it shows.
class AppCheckRow extends StatelessWidget {
  const AppCheckRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    this.named = false,
    this.tristate = false,
    this.bold = false,
    this.trailing,
  });

  /// Null is the middle state of a [tristate] row.
  final bool? value;
  final ValueChanged<bool?>? onChanged;
  final String label;

  /// The label is a name the score or the user gave (an instrument's, a recording's): shown as
  /// it is, not as a word of the interface it may happen to read as.
  final bool named;
  final bool tristate;
  final bool bold;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final style = TextStyle(fontWeight: bold ? FontWeight.w600 : null, color: onChanged == null ? context.colors.textMuted : null);
    final carbon = AppStyle.of(context).isCarbon;
    Widget box = IgnorePointer(child: Checkbox(tristate: tristate, value: value, onChanged: onChanged == null ? null : (_) {}));
    // Carbon's checkbox is 16 px; Material's 18.
    if (carbon) box = Transform.scale(scale: 16 / 18, child: box);
    // Flush with the dialog's other content: no inset, and no hover tint that would need one.
    return InkWell(
      hoverColor: Colors.transparent,
      highlightColor: Colors.transparent,
      // As a checkbox goes: off, on, then (tristate) the middle, then off.
      onTap: onChanged == null ? null : () => onChanged(switch (value) { false => true, true => tristate ? null : false, null => false }),
      child: SizedBox(
        height: dialogRowHeight(context),
        child: Row(children: [
          SizedBox.square(dimension: 18, child: box),
          SizedBox(width: carbon ? 8 : 10),
          Expanded(child: Text(named ? label : label.tr, style: style, overflow: TextOverflow.ellipsis)),
          ?trailing,
        ]),
      ),
    );
  }
}

/// A small button that puts something in a field (a symbol): a [dialogRowHeight] outlined button;
/// focused, in Carbon, its edge is the focus ring (2 px of $focus), as a button's is.
class AppChip extends StatefulWidget {
  const AppChip({super.key, required this.label, required this.tooltip, required this.onPressed});
  final String label, tooltip;
  final VoidCallback onPressed;

  @override
  State<AppChip> createState() => _AppChipState();
}

class _AppChipState extends State<AppChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final style = AppStyle.of(context);
    final k = CarbonColors.maybeOf(context);
    // Ringed as the keyboard moves the focus to it, not as a click does.
    final ringed = _focused && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    final edge = k == null
        ? BorderSide(color: context.colors.line)
        : ringed
            ? BorderSide(color: k.focus, width: 2)
            : BorderSide(color: k.borderSubtle);
    return Tip(
      message: widget.tooltip,
      child: InkWell(
        borderRadius: style.radius(8),
        onTap: widget.onPressed,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: Container(
          width: 40,
          height: dialogRowHeight(context),
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border.fromBorderSide(edge), borderRadius: style.radius(8)),
          child: Text(widget.label, style: const TextStyle(fontSize: 16)),
        ),
      ),
    );
  }
}

/// Asks whether to throw away what was changed (an editor's Cancel or Esc, and quitting while it
/// is open: [DiscardGuard]), [content] saying what stays as it was, [title] in place of the
/// question's own (naming whose changes). True: discard.
Future<bool> confirmDiscard(BuildContext context, {String? title, String? content}) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(title ?? 'Discard Your Changes?'.tr),
        content: content == null ? null : Text(content),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Keep Editing'.tr)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text('Discard'.tr)),
        ],
        confirmsOnReturn: false,
      ),
    ) ==
    true;

/// Asks whether to quit while an export is written ([QuitGuards]): the export stops. True: quit.
Future<bool> confirmStopExport(BuildContext context) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text('Stop Exporting and Quit?'.tr),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Keep Exporting'.tr)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text('Stop and Quit'.tr)),
        ],
        confirmsOnReturn: false,
      ),
    ) ==
    true;

/// What quitting asks first: an editor open over the window that would lose what was done in it
/// puts its question here while it is open (what its Cancel asks: [DiscardGuard]), and the app
/// asks them, the newest first, before its projects (main.dart's `_exitRequested`).
abstract final class QuitGuards {
  static final _guards = <Future<bool> Function()>[];

  /// How many are there now, told as it changes: while any is, quitting may ask.
  static final count = ValueNotifier(0);

  /// [guard] asked before quitting until [remove]d: true lets the app quit.
  static void add(Future<bool> Function() guard) {
    _guards.add(guard);
    count.value = _guards.length;
  }

  static void remove(Future<bool> Function() guard) {
    _guards.remove(guard);
    count.value = _guards.length;
  }

  /// Asks each, the newest first: false as soon as one keeps the app open.
  static Future<bool> mayQuit() async {
    for (final guard in _guards.reversed.toList()) {
      if (!await guard()) return false;
    }
    return true;
  }
}

/// An editor over the window whose Cancel asks before what was done in it goes ([confirmDiscard]):
/// quitting while it is open asks the same ([QuitGuards]), one question at a time, and it leaves
/// once, by its own route ([leave]).
mixin DiscardGuard<T extends StatefulWidget> on State<T> {
  /// Whether leaving now loses anything: Cancel and quitting ask first.
  bool get losesWork;

  /// What the question says stays as it was (none: nothing said).
  String? get discardContent => null;

  Future<bool>? _asking;

  /// Questions put so far ([undisturbed]).
  int _questions = 0;

  /// Whether the question is up (Cancel's, or quitting's: the same).
  bool get asking => _asking != null;

  /// The question ([confirmDiscard]): asked again while it is up, the answer is that one's. True:
  /// discard.
  Future<bool> askToDiscard() => _asking ??= _ask();

  Future<bool> _ask() {
    _questions++;
    return confirmDiscard(context, content: discardContent).then((discard) => _discarded |= discard).whenComplete(() => _asking = null);
  }

  bool _discarded = false;

  /// Whether Discard was answered (Cancel's or quitting's): final, asked no more.
  bool get discarded => _discarded;

  /// Once a question up is answered, whether Discard was ([discarded]): what is made meanwhile
  /// (the PDF import's score) waits for it.
  Future<bool> settled() async {
    await _asking;
    return _discarded;
  }

  /// What Done notes before it waits (an engraving, a measuring), to ask [undisturbed] after.
  int get questionsAsked => _questions;

  /// Whether Done may go on after waiting: still here and not left, and no question put since
  /// [asked] ([questionsAsked] before it waited), whatever its answer was (Done again takes it).
  bool undisturbed(int asked) => mounted && !_left && _questions == asked;

  bool _left = false;

  /// Whether it has left ([leave]).
  bool get left => _left;

  /// What Discard does, Cancel's or quitting's alike: leaves with nothing, and whoever opened it
  /// puts back what it kept meanwhile (what a plugin's Run kept); with anything over it (a dialog
  /// of its own, LilyPond's, Settings, another project's question), once nothing is, each answered
  /// as its asker decides. An editor with more to stop first (an engraving), or that can't go yet
  /// (the PDF import making the score), says so here.
  void discard() {
    if (_left) return;
    if (ModalRoute.isCurrentOf(context) ?? true) return leave();
    _leaveOnTop = true; // [didChangeDependencies]
  }

  bool _leaveOnTop = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_leaveOnTop || _left || !(ModalRoute.isCurrentOf(context) ?? true)) return;
    _leaveOnTop = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) leave();
    });
  }

  /// Asked before the app quits: what Cancel asks, Discard discarding there and then ([discard]),
  /// whatever is asked next; once answered Discard, asked no more. True: it may go.
  Future<bool> _mayQuit() async {
    if (!mounted || _left || _discarded || !losesWork) return true;
    if (!await askToDiscard()) return false;
    if (mounted) discard();
    return true;
  }

  @override
  void initState() {
    super.initState();
    QuitGuards.add(_mayQuit);
  }

  @override
  void dispose() {
    QuitGuards.remove(_mayQuit);
    super.dispose();
  }

  /// Leaves with [result] (none: cancelled), once, by its own route whatever is over it
  /// ([closeRoute]): from then on quitting has nothing of its to ask (not even while it fades out).
  void leave([Object? result]) {
    if (_left) return;
    _left = true;
    QuitGuards.remove(_mayQuit);
    closeRoute(ModalRoute.of(context)!, result);
  }
}

/// Closes [route] with [result], whatever is over it: popped when it is on top, else taken from
/// under what is (a question put meanwhile, quitting's, stays up for its answer); nothing once it
/// has gone. A dialog that closes itself when its work ends closes so, not by popping the top.
void closeRoute<T>(Route<T> route, [T? result]) {
  final navigator = route.navigator;
  if (navigator == null || !route.isActive) return;
  route.isCurrent ? navigator.pop(result) : navigator.removeRoute(route, result);
}

/// [job] run while a dialog titled [title] shows how far it has got (the 0–1 it is told; at 0
/// the bar runs unmeasured), [note] under the bar, Cancel calling [onCancel] when given. Nothing
/// else closes it; it goes when the job ends, however it ends.
Future<T> withProgress<T>(BuildContext context, String title, Future<T> Function(void Function(double done) progress) job,
    {String? note, VoidCallback? onCancel}) async {
  final done = ValueNotifier<double>(0);
  Route<void>? route; // the dialog's, once built
  final dialog = showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      route ??= ModalRoute.of(context);
      return _Progress(title: title, done: done, note: note, onCancel: onCancel);
    },
  );
  try {
    return await job((d) => done.value = d);
  } finally {
    // Its own route, not what is on top: quitting's question may have been put over it.
    if (route case final route?) {
      closeRoute(route);
    } else if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop(); // not built yet: on top still
    }
    await dialog;
    done.dispose();
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.title, required this.done, this.note, this.onCancel});
  final String title;
  final ValueNotifier<double> done;
  final String? note;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => AppDialog(
        title: Text(title),
        content: SizedBox(
          width: dialogWidth(context, 320),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            ValueListenableBuilder<double>(
              valueListenable: done,
              builder: (context, d, _) => LinearProgressIndicator(value: d > 0 ? d : null),
            ),
            if (note case final note?) ...[
              const SizedBox(height: 10),
              Text(note, style: TextStyle(fontSize: 12, color: context.colors.textMuted)),
            ],
          ]),
        ),
        actions: [if (onCancel case final cancel?) TextButton(onPressed: cancel, child: Text('Cancel'.tr))],
      );
}

/// A message with only OK: what went wrong, or what happened.
Future<void> showNotice(BuildContext context, String title, String message) => showAppDialog<void>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(title),
        content: SizedBox(width: dialogWidth(context, 380), child: Text(message)),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text('OK'.tr))],
      ),
    );

/// A search field over a list (a settings window's sidebar): Esc with something typed clears it;
/// Esc again, or with nothing typed, is the window's.
class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.controller, required this.hint});
  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final carbon = CarbonColors.maybeOf(context);
    return SizedBox(
      height: carbon == null ? 30 : 32,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape || controller.text.isEmpty) {
            return KeyEventResult.ignored;
          }
          controller.clear();
          return KeyEventResult.handled;
        },
        child: TextField(
          controller: controller,
          style: TextStyle(fontSize: carbon == null ? 13 : 14),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            prefixIcon: Icon(AppIcon.search.of(context), size: 16, color: carbon?.textSecondary ?? colors.textMuted),
            prefixIconConstraints: BoxConstraints(minWidth: carbon == null ? 30 : 40),
            filled: true,
            fillColor: carbon?.field ?? colors.line.withValues(alpha: 0.6),
            contentPadding: EdgeInsets.symmetric(vertical: carbon == null ? 7 : 8),
            border: carbon != null
                ? fieldBorders(context).rest
                : OutlineInputBorder(borderRadius: BorderRadius.circular(7), borderSide: BorderSide.none),
            enabledBorder: carbon != null ? fieldBorders(context).rest : null,
            focusedBorder: carbon != null
                ? fieldBorders(context).focused
                : OutlineInputBorder(
                    borderRadius: BorderRadius.circular(7),
                    borderSide: BorderSide(color: colors.accent.withValues(alpha: 0.6)),
                  ),
          ),
        ),
      ),
    );
  }
}
