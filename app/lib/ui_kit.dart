import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'app_icons.dart';
import 'l10n/l10n.dart';

/// Keys as the platform writes them: [mac] on macOS ("⇧⌘Z", "⌥-drag"), [other] elsewhere, or
/// else [mac] spelled out the Windows way: "Ctrl+Shift+Z", "Alt+drag". Modifier symbols are
/// Mac-ordered (⌃⌥⇧⌘) and come out in Windows order (Ctrl, Alt, Shift); ⌫ is Backspace.
String shortcut(String mac, [String? other]) =>
    defaultTargetPlatform == TargetPlatform.macOS ? mac : (other ?? windowsKeys(mac));

const _windowsModifiers = {'⌘': 'Ctrl', '⌃': 'Ctrl', '⌥': 'Alt', '⇧': 'Shift'};

/// [shortcut]'s spelling off macOS: each run of modifier symbols ("⇧⌘", "⌥-") becomes
/// "Ctrl+Shift+", and a lone modifier ("⇧ adds") its name ("Shift adds").
String windowsKeys(String mac) => mac
    .replaceAllMapped(RegExp('([⌘⌃⌥⇧]+)(-?)(?=(.?))'), (m) {
      final names = [
        for (final name in const ['Ctrl', 'Alt', 'Shift'])
          if (m[1]!.split('').any((symbol) => _windowsModifiers[symbol] == name)) name,
      ].join('+');
      // "⇧⌘Z" and "⌥-drag" join what follows with +; "⇧ adds" or "(⇧ a beat)" stays apart.
      final joined = m[2]!.isNotEmpty || RegExp(r'[^\s)·,/]').hasMatch(m[3]!);
      return joined ? '$names+' : names;
    })
    .replaceAll('⌫', 'Backspace');

/// What a drag may come from ([GestureDetector.supportedDevices]): every pointer but a trackpad's
/// two-finger swipe, which scrolls (the view under it, or the page) and never moves what it
/// passes over. A trackpad's click and press-and-drag come as a mouse's, so they still drag.
const kDragDevices = {
  PointerDeviceKind.mouse,
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

/// Gives a widget that shows an overlay (a tooltip, a slider's value) a semantics node of its own.
///
/// Such widgets show their overlay through an [OverlayPortal], which ties the overlay to a
/// marker on the nearest semantics node above it. Where two markers reach the same node,
/// Flutter keeps only the first (flutter/flutter#182444, #190357), and the other overlay is
/// sent with no parent: the desktop engine rejects that update ("Failed to update ui::AXTree")
/// and its accessibility tree stays broken from then on. With a node each, no marker is lost.
class OverlaySemantics extends StatelessWidget {
  const OverlaySemantics({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(container: true, child: child);
}

/// A [Tooltip] for the app: always use it rather than [Tooltip] (see [OverlaySemantics]).
class Tip extends StatelessWidget {
  const Tip({super.key, required this.message, this.waitDuration, this.named = false, required this.child});
  final String message;
  final Duration? waitDuration;
  final bool named;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      OverlaySemantics(child: Tooltip(message: named ? message : message.tr, waitDuration: waitDuration, child: child));
}

/// [showDialog] for the app: always use it rather than [showDialog].
///
/// A [Slider] keeps its overlay (the value) shown for as long as it is built. A fade at
/// opacity 0 drops what it fades from the semantics tree, but not the slider's overlay,
/// which then has no parent (flutter/flutter#190357; see [OverlaySemantics]). The material
/// dialog fades in from 0, so this one keeps its dialog in the tree while it fades.
Future<T?> showAppDialog<T>({required BuildContext context, required WidgetBuilder builder, bool barrierDismissible = true}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(_DialogRoute<T>(
    context: context,
    builder: builder,
    barrierDismissible: barrierDismissible,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    duration: motion(context, 150),
  ));
}

class _DialogRoute<T> extends DialogRoute<T> {
  _DialogRoute({
    required super.context,
    required super.builder,
    super.barrierDismissible,
    super.themes,
    required this.duration,
  }) : super(traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop);

  final Duration duration;

  @override
  Duration get transitionDuration => duration;

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final fade = super.buildTransitions(context, animation, secondaryAnimation, child);
    return fade is FadeTransition
        ? FadeTransition(opacity: fade.opacity, alwaysIncludeSemantics: true, child: fade.child)
        : fade;
  }
}

/// Whether a text field has the keyboard, so its keys (a letter, an arrow, Return) are its own
/// and not a page's.
bool get textFieldFocused => switch (FocusManager.instance.primaryFocus?.context) {
      final context? => context.findAncestorWidgetOfExactType<EditableText>() != null || context.findAncestorWidgetOfExactType<TypingArea>() != null,
      null => false,
    };

/// Whether [controller] has an active non-collapsed IME composition range.
bool isComposing(TextEditingController controller) => controller.value.composing.isValid && !controller.value.composing.isCollapsed;

/// Something typed in that isn't a text field (a code editor in a page): while the keyboard is
/// in it, its keys are its own ([textFieldFocused]).
class TypingArea extends StatelessWidget {
  const TypingArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A dialog's keys while nothing in it has taken them: Return presses its default button, and Esc
/// closes one whose route doesn't close on it (not dismissed by a click outside).
///
/// A dialog that opens with no field has the keyboard in its route's focus scope, above
/// everything it shows, so a handler among its widgets never hears a key. This one is the
/// scope's own. A field with the keyboard keeps Return (it submits), and so does a button
/// reached with Tab (it is pressed).
class DialogKeys extends StatefulWidget {
  const DialogKeys({super.key, this.onReturn, this.onEscape, this.keys = const {}, required this.child});

  /// Return (Enter), with nothing in the dialog holding the keyboard; null: nothing.
  final VoidCallback? onReturn;

  /// Esc, which nothing in the dialog took; null: the route's own (it closes, if it can).
  final VoidCallback? onEscape;

  /// Other keys, which nothing in the dialog took, whatever holds the keyboard.
  final Map<ShortcutActivator, VoidCallback> keys;
  final Widget child;

  @override
  State<DialogKeys> createState() => _DialogKeysState();
}

class _DialogKeysState extends State<DialogKeys> {
  FocusScopeNode? _scope;
  FocusOnKeyEventCallback? _before; // the scope's own, if it had one: asked after this

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = FocusScope.of(context);
    if (scope == _scope) return;
    _release();
    _scope = scope;
    _before = scope.onKeyEvent;
    scope.onKeyEvent = _onKey;
  }

  void _release() {
    if (_scope?.onKeyEvent == _onKey) _scope!.onKeyEvent = _before;
    _scope = null;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      final key = event.logicalKey;
      final action = key == LogicalKeyboardKey.escape
          ? widget.onEscape
          : (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && node.hasPrimaryFocus
              ? widget.onReturn
              : null;
      if (action != null) {
        action();
        return KeyEventResult.handled;
      }
    }
    for (final MapEntry(key: activator, value: action) in widget.keys.entries) {
      if (activator.accepts(event, HardwareKeyboard.instance)) {
        action();
        return KeyEventResult.handled;
      }
    }
    return _before?.call(node, event) ?? KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// [ms] milliseconds of Material's motion, as the style has it ([AppStyle.duration]).
Duration motion(BuildContext context, int ms) => AppStyle.of(context).duration(ms);

/// A panel floating over the window (a settings window, Cura's bar, Find Phrase): Refined's with
/// [radius] corners, outlined in the line's colour; Sky's square, edged in ink, as 晴空's are.
ShapeBorder floatingShape(BuildContext context, {double radius = 12}) => switch (SkyColors.maybeOf(context)) {
      final k? => RoundedRectangleBorder(side: BorderSide(color: k.borderStrong)),
      null => RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: BorderSide(color: context.colors.line)),
    };

/// How high such a panel floats: [refined] in Refined; Sky's casts no shadow.
double floatingElevation(BuildContext context, double refined) => AppStyle.of(context).isSky ? 0 : refined;

/// A field with its [label] over it, as the app's dialogs label their fields (Sky: 晴空's label,
/// small capitals in a monospace).
class FieldLabel extends StatelessWidget {
  const FieldLabel({super.key, required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final k = SkyColors.maybeOf(context);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: EdgeInsets.only(bottom: k != null ? 7 : 6),
        child: Text(k != null ? skyLabel(label.tr) : label.tr,
            style: k?.label ?? TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: context.colors.textMuted)),
      ),
      child,
    ]);
  }
}

/// What a filled or outlined button with an icon (its `.icon`) takes over its own style: in Sky
/// the icon after the label (as 晴空 puts an arrow after a verb), a little nearer the edge than the
/// label is to the other; nothing in Refined, whose icon goes before the label. A text button
/// needs none.
ButtonStyle? withIconStyle(BuildContext context) =>
    AppStyle.of(context).isSky ? const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.fromLTRB(16, 0, 12, 0))) : null;

/// A toolbar's Undo and Redo buttons, [undo] or [redo] null when there is nothing to take back
/// or do again.
List<Widget> undoRedoButtons(BuildContext context, {required VoidCallback? undo, required VoidCallback? redo}) => [
      ToolbarButton(icon: AppIcon.undo.of(context), tooltip: 'Undo ({key})'.fill({'key': shortcut('⌘Z')}), onPressed: undo),
      ToolbarButton(icon: AppIcon.redo.of(context), tooltip: 'Redo ({key})'.fill({'key': shortcut('⇧⌘Z', 'Ctrl+Y')}), onPressed: redo),
    ];

/// The compact icon button used in every toolbar: [AppStyle.control] square, its label in the
/// tooltip; when selected a neutral fill under an accent icon (Sky: ink under a white one, as 晴空
/// shows what is on).
class ToolbarButton extends StatelessWidget {
  const ToolbarButton({
    super.key,
    this.icon,
    this.glyph,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.named = false,
    this.color,
  }) : assert((icon == null) != (glyph == null));

  final IconData? icon;

  /// Drawn instead of an [icon] (none fits), in the [IconTheme]'s colour and size.
  final Widget? glyph;

  /// Its tip; null: none (one around it says what it is).
  final String? tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final bool named;

  /// The icon's colour when not selected (default: the text colour).
  final Color? color;

  /// The look of a toolbar's icon button, for one made elsewhere (a menu's): [AppStyle.control]
  /// square made compact (8 px less each way, as toolbar buttons have always been; a fixed size
  /// would keep the whole square), and its icon as [ToolbarButton]'s, with [selected] and
  /// [color] as there.
  static ButtonStyle styleOf(BuildContext context, {bool selected = false, Color? color}) {
    final colors = context.colors;
    final style = AppStyle.of(context);
    final sky = SkyColors.maybeOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = sky?.selectedInverse ?? (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.1 : 0.05);
    return (sky == null ? IconButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: style.radius(5))) : const ButtonStyle()).copyWith(
      minimumSize: WidgetStatePropertyAll(Size.square(style.control)),
      maximumSize: WidgetStatePropertyAll(Size.square(style.control)),
      visualDensity: VisualDensity.compact,
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
          ? null
          : selected
              ? (sky?.textInverse ?? (dark ? colors.accent : colors.accentStrong))
              : color ??
                  // Refined: an icon at rest a little softer than text (a glyph is heavier than
                  // the words beside it), full strength under the pointer.
                  (sky != null || s.contains(WidgetState.hovered) || s.contains(WidgetState.pressed)
                      ? colors.text
                      : Color.lerp(colors.text, colors.textMuted, 0.35))),
      backgroundColor: selected ? WidgetStatePropertyAll(fill) : null,
      animationDuration: motion(context, 150),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = AppStyle.of(context).control;
    return OverlaySemantics(
      child: IconButton(
        tooltip: named ? tooltip : tooltip?.tr,
        onPressed: onPressed,
        isSelected: selected,
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        constraints: BoxConstraints.tightFor(width: size, height: size),
        padding: EdgeInsets.zero,
        style: styleOf(context, selected: selected, color: color),
        icon: glyph ?? Icon(icon),
      ),
    );
  }
}

/// Mutually exclusive toolbar buttons (tools, tabs) in one rounded outline.
class ToolGroup extends StatelessWidget {
  const ToolGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          border: Border.all(color: context.colors.line),
          borderRadius: AppStyle.of(context).radius(7),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );
}

/// A thin vertical rule between groups of toolbar buttons.
class ToolbarDivider extends StatelessWidget {
  const ToolbarDivider({super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        height: 18,
        margin: const EdgeInsets.symmetric(horizontal: 8),
        color: context.colors.line,
      );
}

/// A small dot that breathes: something is recording (tap mode) or busy.
class PulsingDot extends StatefulWidget {
  const PulsingDot({super.key, required this.color, this.size = 10});
  final Color color;
  final double size;

  @override
  State<PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<PulsingDot> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  // Pulses unless the interface keeps still (Reduce motion), then a steady dot.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppStyle.of(context).still) {
      _pulse.value = 0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) {
          final t = Curves.easeInOut.transform(_pulse.value);
          return SizedBox.square(
            dimension: widget.size * 1.8,
            child: Center(
              child: Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  color: widget.color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(color: widget.color.withValues(alpha: 0.45 * (1 - t)), blurRadius: 2, spreadRadius: widget.size * 0.4 * t),
                  ],
                ),
              ),
            ),
          );
        },
      );
}

/// Fades and slides [child] in when it appears (e.g. selection-only buttons).
class FadeSlideSwitcher extends StatelessWidget {
  const FadeSlideSwitcher({super.key, required this.child, this.offset = const Offset(0.15, 0), this.alignment = Alignment.centerLeft});
  final Widget child;
  final Offset offset;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => AnimatedSize(
        duration: motion(context, 180),
        curve: Curves.easeOutCubic,
        alignment: alignment,
        child: AnimatedSwitcher(
          duration: motion(context, 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, previous) => Stack(alignment: alignment, children: [...previous, ?current]),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(position: Tween(begin: offset, end: Offset.zero).animate(animation), child: child),
          ),
          child: child,
        ),
      );
}

/// A slider's value bubble that hangs below the thumb, pointing up at it: for sliders in the
/// top toolbar, where the usual bubble above would run off the top of the window. Its [corner] the
/// style's ([AppStyle.corner]: square in Sky).
class BelowValueIndicatorShape extends SliderComponentShape {
  const BelowValueIndicatorShape({this.corner = 6});

  final double corner;

  static const _padding = EdgeInsets.symmetric(horizontal: 8, vertical: 4);
  static const _gap = 17.0; // from the thumb's centre to the tip of the pointer, clear of its halo
  static const _pointer = 5.0;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete, {TextPainter? labelPainter, double? textScaleFactor}) {
    final label = labelPainter?.size ?? Size.zero;
    return Size(label.width + _padding.horizontal, label.height + _padding.vertical + _gap + _pointer);
  }

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final scale = activationAnimation.value;
    if (scale <= 0) return;
    final label = labelPainter.size;
    final tip = center + const Offset(0, _gap);
    final box = Rect.fromLTWH(
      tip.dx - label.width / 2 - _padding.left,
      tip.dy + _pointer,
      label.width + _padding.horizontal,
      label.height + _padding.vertical,
    );
    final bubble = Path()
      ..addRRect(RRect.fromRectAndRadius(box, Radius.circular(corner)))
      ..moveTo(tip.dx - _pointer, box.top + 0.5)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(tip.dx + _pointer, box.top + 0.5)
      ..close();
    final canvas = context.canvas
      ..save()
      ..translate(tip.dx, tip.dy)
      ..scale(scale)
      ..translate(-tip.dx, -tip.dy);
    canvas.drawPath(bubble, Paint()..color = sliderTheme.valueIndicatorColor ?? Colors.black87);
    labelPainter.paint(canvas, box.topLeft + Offset(_padding.left, _padding.top));
    canvas.restore();
  }
}

/// Rebuilds with what [select] reads from [listenable] when that changes ([equals], by
/// default ==), not at every notification: an editor notifies at every move of a drag, and
/// most of the window shows nothing that moved.
class Select<T> extends StatefulWidget {
  const Select({super.key, required this.listenable, required this.select, required this.builder, this.equals});
  final Listenable listenable;
  final T Function() select;
  final Widget Function(BuildContext context, T value) builder;
  final bool Function(T a, T b)? equals;

  @override
  State<Select<T>> createState() => _SelectState<T>();
}

class _SelectState<T> extends State<Select<T>> {
  late T _value = widget.select();

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(Select<T> old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable) {
      old.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
    _value = widget.select(); // built again by its parent: read afresh
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final value = widget.select();
    if (widget.equals?.call(value, _value) ?? value == _value) return;
    setState(() => _value = value);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}

/// A line of text that fades in when there is some and out when there is none, and otherwise
/// changes at once: a status that changes at every move of a drag must not flicker.
class FadingText extends StatefulWidget {
  const FadingText(this.text, {super.key, this.style});
  final String? text;
  final TextStyle? style;

  @override
  State<FadingText> createState() => _FadingTextState();
}

class _FadingTextState extends State<FadingText> {
  late String _shown = widget.text ?? ''; // the last text, while it fades out

  @override
  Widget build(BuildContext context) {
    if (widget.text case final text?) _shown = text;
    return AnimatedOpacity(
      opacity: widget.text == null ? 0 : 1,
      duration: motion(context, 180),
      alwaysIncludeSemantics: true,
      child: Text(_shown, overflow: TextOverflow.ellipsis, maxLines: 1, style: widget.style),
    );
  }
}

/// True during the frame the appearance (light / dark, accent) changes.
bool _appearanceChanging = false;

/// The window's appearance is about to change (main.dart): for that frame, [stateDuration]s
/// are none.
void appearanceChanging() {
  _appearanceChanging = true;
  WidgetsBinding.instance.addPostFrameCallback((_) => _appearanceChanging = false);
}

/// How long a widget's own change of colour (a hover, a selection) takes: [duration], but none
/// in the frame the theme changes. The window shows that change by fading a still of itself
/// out over it; a colour animated under the still would trail it, and rebuild every frame.
Duration stateDuration(Duration duration) => _appearanceChanging ? Duration.zero : duration;

/// The app's on/off switch: always use it rather than [Switch]. Drawn alike on every platform:
/// in [UiStyle.refined] a small track in the accent with a white knob that slides; in
/// [UiStyle.sky] a square frame of ink with an ink disc in it, the frame filled with the accent
/// when on.
class AppSwitch extends StatefulWidget {
  const AppSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  /// The track: Refined's, or Sky's frame.
  static Size sizeOf(AppStyle style) => style.isSky ? const Size(32, 16) : const Size(34, 20);

  @override
  State<AppSwitch> createState() => _AppSwitchState();
}

class _AppSwitchState extends State<AppSwitch> {
  bool _hovered = false, _focused = false;

  void _toggle() => widget.onChanged?.call(!widget.value);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = AppStyle.of(context);
    // The app's palette, or where there is none (a dialog shown on its own) the theme's.
    final colors = theme.extension<AppColors>();
    final sky = SkyColors.maybeOf(context);
    final dark = theme.brightness == Brightness.dark;
    final enabled = widget.onChanged != null;
    final accent = colors?.accent ?? theme.colorScheme.primary;
    final on = dark ? accent : (colors?.accentStrong ?? accent);
    final off = dark ? RefinedGreys.dark600 : RefinedGreys.g300;
    final hoverShade = (dark ? Colors.white : Colors.black).withValues(alpha: _hovered && enabled ? 0.07 : 0);
    CustomPainter painter(double t) => sky == null
        ? _SwitchPainter(
            t: t,
            track: Color.alphaBlend(hoverShade, Color.lerp(off, on, t)!),
            focus: _focused ? accent.withValues(alpha: 0.45) : null,
          )
        // Off, the frame empty (the accent's tint under the pointer); on, the accent, the disc
        // ink on it (晴空 puts ink, never white, on a colour). Disabled, drawn faint, not faded.
        : _SkySwitchPainter(
            t: t,
            track: enabled
                ? Color.lerp(_hovered ? sky.layerHover : sky.toggleOn.withValues(alpha: 0), sky.toggleOn, t)!
                : Colors.transparent,
            edge: enabled ? Color.lerp(sky.borderStrong, sky.onColor, t)! : sky.textDisabled,
            knob: enabled ? Color.lerp(sky.textPrimary, sky.onColor, t)! : sky.textDisabled,
            focus: _focused ? (sky.focus, sky.focusInset) : null,
          );
    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      onTap: enabled ? _toggle : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _toggle())},
        child: GestureDetector(
          onTap: enabled ? _toggle : null,
          child: Opacity(
            opacity: enabled || sky != null ? 1 : 0.45,
            // The tap area is a little larger than the track, as a Material switch's is.
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: widget.value ? 1 : 0),
                duration: motion(context, 160),
                curve: style.curve,
                builder: (context, t, _) => CustomPaint(size: AppSwitch.sizeOf(style), painter: painter(t)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  _SwitchPainter({required this.t, required this.track, required this.focus});
  final double t;
  final Color track;
  final Color? focus;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.height / 2;
    final rect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(r));
    if (focus case final focus?) {
      canvas.drawRRect(rect.inflate(2.5), Paint()..color = focus..style = PaintingStyle.stroke..strokeWidth = 2);
    }
    canvas.drawRRect(rect, Paint()..color = track);
    const inset = 2.0;
    final knob = Offset(r + (size.width - 2 * r) * t, r);
    final knobRadius = r - inset;
    canvas.drawCircle(knob.translate(0, 0.6), knobRadius + 0.3,
        Paint()..color = const Color(0x40000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2));
    canvas.drawCircle(knob, knobRadius, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SwitchPainter old) => old.t != t || old.track != track || old.focus != focus;
}

/// Sky's switch: a 32 × 16 frame, a hairline of [edge], filled with [track]; a 10 px disc 3 px in
/// that slides across it; focused, a 1 px gap and a 2 px ring round it.
class _SkySwitchPainter extends CustomPainter {
  _SkySwitchPainter({required this.t, required this.track, required this.edge, required this.knob, required this.focus});
  final double t;
  final Color track, edge, knob;
  final (Color, Color)? focus;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (focus case (final ring, final inset)) {
      canvas.drawRect(rect.inflate(2), Paint()..color = ring..style = PaintingStyle.stroke..strokeWidth = 2);
      canvas.drawRect(rect.inflate(0.5), Paint()..color = inset..style = PaintingStyle.stroke..strokeWidth = 1);
    }
    canvas.drawRect(rect, Paint()..color = track);
    canvas.drawRect(rect.deflate(0.5), Paint()..color = edge..style = PaintingStyle.stroke..strokeWidth = 1);
    const inset = 3.0, knobSize = 10.0;
    final knobCentre = Offset(inset + knobSize / 2 + (size.width - 2 * inset - knobSize) * t, size.height / 2);
    canvas.drawCircle(knobCentre, knobSize / 2, Paint()..color = knob);
  }

  @override
  bool shouldRepaint(_SkySwitchPainter old) =>
      old.t != t || old.track != track || old.edge != edge || old.knob != knob || old.focus != focus;
}

/// Painted in the window, but not in the still a change of appearance fades from (main.dart)
/// while [moving]: something that moves meanwhile, which the still would hold where it was,
/// fading out there. Still, it is in the still, and cross-fades to its new colours as the rest
/// of the window does.
class LeftOutOfStills extends SingleChildRenderObjectWidget {
  const LeftOutOfStills({super.key, required this.moving, super.child});

  /// Asked as the still is taken.
  final bool Function() moving;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLeftOutOfStills(moving);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderLeftOutOfStills).moving = moving;
}

class _RenderLeftOutOfStills extends RenderProxyBox {
  _RenderLeftOutOfStills(this.moving);
  bool Function() moving;

  static final _attached = <_RenderLeftOutOfStills>{};

  OpacityLayer? get _opacity => layer as OpacityLayer?;

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _attached.add(this);
  }

  @override
  void detach() {
    _attached.remove(this);
    super.detach();
  }

  // Its own layer, fully opaque but for the moment a still is taken.
  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) {
      layer = null;
      return;
    }
    layer = context.pushOpacity(offset, 255, super.paint, oldLayer: layer as OpacityLayer?);
  }
}

/// [capture] (a still of the window) with every [LeftOutOfStills] that is moving hidden.
T withoutLeftOut<T>(T Function() capture) {
  final layers = [for (final r in _RenderLeftOutOfStills._attached) if (r.moving()) ?r._opacity];
  for (final l in layers) {
    l.alpha = 0;
  }
  try {
    return capture();
  } finally {
    for (final l in layers) {
      l.alpha = 255;
    }
  }
}

/// The app's segmented control: always use it rather than [SegmentedButton]. A row of segments
/// whose chosen one's fill slides to the segment clicked, each label taking the chosen colour as
/// the fill passes under it: in [UiStyle.refined] a clear track and a light tint of the accent;
/// in [UiStyle.sky] 晴空's segmented control, a frame of ink with ink between the segments, the
/// chosen one ink, its label white. A click chooses at once ([onChanged]); the fill is
/// [LeftOutOfStills], so a change of appearance it makes (Theme, Style) fades from a still
/// without it, not one holding it where it started. Segments are as wide as the widest, or
/// share the width given with [expand].
class AppSegmented<T> extends StatefulWidget {
  const AppSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand = false,
  });
  final List<ButtonSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool expand;

  @override
  State<AppSegmented<T>> createState() => _AppSegmentedState<T>();
}

class _AppSegmentedState<T> extends State<AppSegmented<T>> with SingleTickerProviderStateMixin {
  /// Where the tint is, in segments: 0 over the first, 1 over the second, and between while it slides.
  late final _at = AnimationController.unbounded(vsync: this, value: math.max(_indexOf(widget.selected), 0).toDouble());

  int _indexOf(T value) => widget.segments.indexWhere((s) => s.value == value);

  /// A click is choosing: the tint is about to slide, though it hasn't started yet.
  bool _choosing = false;

  void _choose(T value) {
    if (value == widget.selected) return;
    _choosing = true;
    try {
      widget.onChanged(value);
    } finally {
      _choosing = false;
    }
  }

  /// Out of a still while it slides, or is about to (a click on Theme takes the still before the
  /// tint sets off); in it otherwise, so a change of accent cross-fades it as the rest.
  bool _moving() => _choosing || _at.isAnimating;

  // The tint follows what is chosen, from wherever it is.
  @override
  void didUpdateWidget(AppSegmented<T> old) {
    super.didUpdateWidget(old);
    final index = _indexOf(widget.selected);
    if (widget.segments.length != old.segments.length) {
      _at.value = math.max(index, 0).toDouble();
    } else if (widget.selected != old.selected && index >= 0) {
      _at.animateTo(index.toDouble(), duration: motion(context, 320), curve: Curves.fastOutSlowIn);
    }
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = AppStyle.of(context);
    final sky = SkyColors.maybeOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final segments = widget.segments;
    final n = segments.length;
    final index = _indexOf(widget.selected);
    final shown = index >= 0;
    // Refined's chosen segment: the accent's light tint, edged with the accent, its label the
    // accent reading on the tint (AppColors.accentOn). Sky's: ink, its label white; the others ink.
    final chosen = sky?.selectedInverse ?? colors.accentSoft;
    final onChosen = sky?.textInverse ?? colors.accentOn(chosen, dark: dark);
    final unchosen = sky?.textPrimary ?? colors.textMuted;
    final inner = sky == null ? 2.0 : 0.0;
    final control = Container(
      height: 32,
      padding: EdgeInsets.all(inner),
      // Clear: the track takes the colour of what it is on, its edge marking it out.
      decoration: BoxDecoration(
          border: Border.all(color: sky?.borderStrong ?? colors.line), borderRadius: style.radius(7)),
      child: AnimatedBuilder(
        animation: _at,
        builder: (context, _) {
          final at = _at.value;
          // How much of segment i the fill covers.
          double covered(int i) => shown ? (1 - (at - i).abs()).clamp(0, 1).toDouble() : 0;
          return Stack(fit: StackFit.expand, children: [
            if (shown)
              Align(
                alignment: Alignment(n == 1 ? 0 : -1 + 2 * at / (n - 1), 0),
                child: FractionallySizedBox(
                  widthFactor: 1 / n,
                  heightFactor: 1,
                  child: LeftOutOfStills(
                    moving: _moving,
                    child: DecoratedBox(
                      decoration: sky != null
                          ? BoxDecoration(color: chosen)
                          : BoxDecoration(
                              color: chosen,
                              border: Border.all(color: colors.accent.withValues(alpha: dark ? 0.5 : 0.45)),
                              borderRadius: style.radius(5),
                              boxShadow: [
                                BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.2 : 0.06), blurRadius: 2, offset: const Offset(0, 1)),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            // Sky: a line of ink between two segments, the whole height, gone where the fill is.
            if (sky != null)
              for (var i = 1; i < n; i++)
                Align(
                  alignment: Alignment(-1 + 2 * i / n, 0),
                  child: Container(
                    width: 1,
                    color: sky.borderStrong.withValues(alpha: 1 - math.max(covered(i - 1), covered(i))),
                  ),
                ),
            Material(
              type: MaterialType.transparency,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, s) in segments.indexed)
                  Expanded(
                    child: _Segment(
                      segment: s,
                      chosen: s.value == widget.selected,
                      sliding: _at.isAnimating,
                      // As much of the chosen colour as the fill covers of this segment.
                      color: !s.enabled
                          ? (sky?.textDisabled ?? colors.textMuted.withValues(alpha: 0.5))
                          : Color.lerp(unchosen, onChosen, covered(i))!,
                      onTap: () => _choose(s.value),
                    ),
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
    return Semantics(
        container: true, explicitChildNodes: true, child: widget.expand ? control : IntrinsicWidth(child: control));
  }
}

class _Segment extends StatefulWidget {
  const _Segment({
    required this.segment,
    required this.chosen,
    required this.sliding,
    required this.color,
    required this.onTap,
  });
  final ButtonSegment<Object?> segment;
  final bool chosen;

  /// The tint is on its way: no shade under the mouse, so only the tint and the labels change.
  final bool sliding;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_Segment> createState() => _SegmentState();
}

class _SegmentState extends State<_Segment> {
  bool _hovered = false, _pressed = false, _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final style = AppStyle.of(context);
    final sky = SkyColors.maybeOf(context);
    final dark = theme.brightness == Brightness.dark;
    final s = widget.segment;
    // Not chosen: a faint shade while hovered (Sky: the accent's tint), and held down a faint
    // tint of the accent, so a press already looks like the chosen one (Sky: a stronger tint);
    // none while the fill slides. Drawn here, not as the ink's overlay, so it fades out as the
    // slide starts and back in when it lands (the ink would change colour in one frame). None is
    // the hover's shade at no opacity: from another colour at none, the fade passes through that
    // colour (the text's, near black or white, at half the shade's opacity).
    final none = (sky?.layerHover ?? colors.text).withValues(alpha: 0);
    final shade = widget.chosen || widget.sliding || !s.enabled
        ? none
        : _pressed
            ? sky?.backgroundActive ?? colors.accent.withValues(alpha: dark ? 0.2 : 0.14)
            : _hovered
                ? sky?.layerHover ?? colors.text.withValues(alpha: dark ? 0.06 : 0.045)
                : none;
    // Sky: 晴空's, medium and spaced 0.08 em.
    final label = sky != null
        ? theme.textTheme.labelLarge!.copyWith(fontSize: 14, fontWeight: FontWeight.w500, letterSpacing: 1.1, color: widget.color)
        : theme.textTheme.labelLarge!.copyWith(fontSize: 13, fontWeight: FontWeight.w500, letterSpacing: 0, color: widget.color);
    final radius = style.radius(5);
    Widget button = Semantics(
      button: true,
      selected: widget.chosen,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        borderRadius: radius,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        onFocusChange: (v) => setState(() => _focused = v),
        onTap: s.enabled ? widget.onTap : null,
        onHover: (v) => setState(() => _hovered = v),
        onHighlightChanged: (v) => setState(() => _pressed = v),
        child: AnimatedContainer(
          duration: stateDuration(motion(context, 150)),
          curve: style.curve,
          decoration: BoxDecoration(color: shade, borderRadius: radius),
          foregroundDecoration: _focused
              ? BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: sky != null ? (widget.chosen ? sky.textInverse : sky.focus) : colors.accent,
                    width: sky != null ? 2 : 1.5,
                  ),
                )
              : null,
          child: IconTheme.merge(
            data: IconThemeData(color: widget.color, size: sky != null ? 16 : 15),
            child: DefaultTextStyle.merge(
              style: label,
              maxLines: 1,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: sky != null ? 16 : 12),
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ?s.icon,
                      if (s.icon != null && s.label != null) SizedBox(width: sky != null ? 8 : 6),
                      if (s.label case final label?) Flexible(child: label),
                    ]),
              ),
            ),
          ),
        ),
      ),
    );
    if (s.tooltip case final tip?) button = Tip(message: tip, child: button);
    return button;
  }
}

/// A field's borders as the style draws them, at rest and focused: Refined's outline (the
/// accent's when focused, red when [bad]); Sky's square frame, a hairline of ink, 2 px of it
/// when focused (of the error's crimson when [bad]).
({InputBorder rest, InputBorder focused}) fieldBorders(BuildContext context, {bool bad = false, double radius = 8}) {
  final colors = context.colors;
  if (SkyColors.maybeOf(context) case final k?) {
    return (
      rest: SkyFieldBorder(borderSide: bad ? BorderSide(color: k.error, width: 2) : BorderSide(color: k.borderStrong)),
      focused: SkyFieldBorder(borderSide: BorderSide(color: bad ? k.error : k.focus, width: 2)),
    );
  }
  // No gap: it is room for a floating label (labels are over the field), and it moves the text
  // further in than [AppStyle.fieldInset].
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(gapPadding: 0, borderRadius: BorderRadius.circular(radius), borderSide: BorderSide(color: color, width: width));
  return (rest: border(bad ? colors.erase : colors.line), focused: border(bad ? colors.erase : colors.accent, 1.5));
}

/// A field's fill: Sky's (white on paper), none in Refined.
Color? fieldFill(BuildContext context) => SkyColors.maybeOf(context)?.field;

/// A row of a sidebar's list, as Settings' pages are: in the refined style the chosen one in the
/// accent's light tint, its label semibold; in Sky's, ink with its label white, as 晴空 marks the
/// page it is on. [label] is shown as given: translated, or a name.
class SidebarTile extends StatefulWidget {
  const SidebarTile({super.key, required this.icon, required this.label, required this.selected, required this.onTap, this.trailing});

  /// Before the label; null: the label alone (a list of names, Licenses').
  final IconData? icon;
  final String label;
  final bool selected;

  /// Null: greyed out, and not chosen by a click (a page with nothing for the project open).
  final VoidCallback? onTap;

  /// At the row's end, after the label (a file's edited dot).
  final Widget? trailing;

  @override
  State<SidebarTile> createState() => _SidebarTileState();
}

class _SidebarTileState extends State<SidebarTile> {
  bool _hover = false, _focus = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final selected = widget.selected;
    final style = AppStyle.of(context);
    final k = SkyColors.maybeOf(context);
    // Refined: the accent's light tint, as a chosen segment's, the label in the accent and
    // semibold (the solid accent is left for the default button). Sky: ink, the label white and
    // medium; a row under the pointer the accent's tint.
    final tinted = k == null && selected;
    // Greyed out: no hover, its label and icon faint.
    final off = widget.onTap == null, hover = _hover && !off;
    final fill = k != null
        ? (selected ? k.selectedInverse : hover ? k.layerHover : k.layerHover.withValues(alpha: 0))
        : tinted
            ? colors.accentSoft
            : hover
                ? colors.line.withValues(alpha: 0.45)
                : colors.line.withValues(alpha: 0);
    final ink = off
        ? k?.textDisabled ?? colors.textMuted.withValues(alpha: 0.45)
        : k != null
            ? (selected ? k.textInverse : k.textPrimary)
            : tinted
                ? colors.accentOn(fill, dark: Theme.of(context).brightness == Brightness.dark)
                // The rows not chosen a step quieter, so the chosen one stands out without more weight.
                : hover
                    ? colors.text
                    : Color.lerp(colors.text, colors.textMuted, 0.4)!;
    final label = Text(widget.label,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: TextStyle(
          fontSize: k != null ? 14 : 13,
          color: ink,
          fontWeight: selected ? (k != null ? FontWeight.w500 : FontWeight.w600) : FontWeight.w400,
        ));
    return Padding(
      padding: EdgeInsets.only(bottom: k != null ? 0 : 1),
      child: Semantics(
        button: true,
        enabled: !off,
        selected: selected,
        child: FocusableActionDetector(
          enabled: !off,
          mouseCursor: off ? SystemMouseCursors.basic : SystemMouseCursors.click,
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          actions: off ? null : {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap!())},
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: stateDuration(motion(context, 120)),
              curve: style.curve,
              height: k != null ? 32 : 30,
              padding: EdgeInsets.only(left: k != null ? 12 : 8, right: 8),
              decoration: BoxDecoration(color: fill, borderRadius: style.radius(5)),
              foregroundDecoration: _focus
                  ? BoxDecoration(
                      borderRadius: style.radius(5),
                      border: Border.all(color: k != null ? (selected ? k.textInverse : k.focus) : colors.accent, width: k != null ? 2 : 1.5),
                    )
                  : null,
              child: Row(children: [
                if (widget.icon case final icon?) ...[
                  Icon(icon, size: 16, color: k != null || tinted || off ? ink : colors.textMuted),
                  SizedBox(width: k != null ? 8 : 10),
                ],
                if (widget.trailing case final trailing?) ...[
                  Expanded(child: label),
                  const SizedBox(width: 6),
                  trailing,
                ] else
                  Flexible(child: label),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Text laid out for a painter and kept: a lane or a ruler paints at every frame of playback, a
/// drag or a zoom, and laying its labels out again each time is most of its work. Up to [limit]
/// are kept; past it, the one asked for least lately is let go, so one asked for during a paint
/// stays until [limit] others have been asked for since.
class LabelCache {
  LabelCache({this.limit = 128});
  final int limit;
  final _kept = <Object, TextPainter>{};

  /// What [key] names, laid out by [make] the first time it is asked for.
  TextPainter of(Object key, TextPainter Function() make) {
    if (_kept.remove(key) case final kept?) return _kept[key] = kept; // the latest asked for goes last
    if (_kept.length >= limit) _kept.remove(_kept.keys.first)!.dispose();
    return _kept[key] = make();
  }

  /// [text] in [style] on one line, laid out up to [maxWidth] (cut with an ellipsis past it).
  TextPainter text(String text, TextStyle style, {double maxWidth = double.infinity}) => of(
      (text, style, maxWidth),
      () => TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: TextDirection.ltr,
            maxLines: maxWidth.isFinite ? 1 : null,
            ellipsis: maxWidth.isFinite ? '…' : null,
          )..layout(maxWidth: maxWidth));

  void clear() {
    for (final p in _kept.values) {
      p.dispose();
    }
    _kept.clear();
  }
}
