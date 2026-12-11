import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart' show FrictionSimulation, Tolerance;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart';

import 'app_colors.dart';
import 'app_icons.dart';
import 'time_viewport.dart';
import 'ui_kit.dart';
import 'editor_controller.dart';
import 'l10n/l10n.dart';

/// Intercepts Esc while a drag is active so it reverts and ends the drag without clearing
/// selection or dismissing an enclosing dialog.
class DragEscape {
  DragEscape(this.onEscape);
  final VoidCallback onEscape;
  bool _active = false;

  void start() {
    if (_active) return;
    _active = true;
    HardwareKeyboard.instance.addHandler(_handle);
  }

  void stop() {
    if (!_active) return;
    _active = false;
    HardwareKeyboard.instance.removeHandler(_handle);
  }

  bool _handle(KeyEvent event) {
    if (!_active || event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return false;
    stop();
    onEscape();
    return true;
  }
}

/// Smoothly pans [viewport] (and optionally scrolls [vScroll]) while a drag's pointer stays near
/// the viewport's edges, invoking [onStep] after each scroll so the active drag tracks it.
class EdgeAutoScroll {
  EdgeAutoScroll(TickerProvider vsync, {required this.viewport, this.vScroll, required this.onStep}) {
    _ticker = vsync.createTicker(_tick);
  }

  final TimeViewport viewport;
  final ScrollController? vScroll;
  final void Function(Offset local) onStep;

  late final Ticker _ticker;
  Duration _last = Duration.zero;
  Offset? _local;
  Size _size = Size.zero;

  static const _edge = 28.0, _hSpeed = 520.0, _vSpeed = 420.0;

  double _verticalDepth(Offset local) {
    final vs = vScroll;
    if (vs == null || !vs.hasClients) return 0;
    final pos = vs.position, vy = local.dy - pos.pixels, vh = pos.viewportDimension;
    return vy < _edge ? vy - _edge : vy > vh - _edge ? vy - (vh - _edge) : 0.0;
  }

  void update(Offset local, Size size) {
    _local = local;
    _size = size;
    final nearH = local.dx < _edge || local.dx > size.width - _edge;
    final nearV = _verticalDepth(local) != 0;
    if (nearH || nearV) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else {
      stop();
    }
  }

  void stop() {
    _local = null;
    if (_ticker.isActive) _ticker.stop();
  }

  void dispose() {
    _ticker.dispose();
  }

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;
    final local = _local;
    if (local == null || dt <= 0) return;
    var moved = false;
    final hx = local.dx < _edge
        ? local.dx - _edge
        : local.dx > _size.width - _edge
            ? local.dx - (_size.width - _edge)
            : 0.0;
    if (hx != 0) {
      final before = viewport.origin;
      viewport.pan((hx / _edge).clamp(-1.0, 1.0) * _hSpeed * dt);
      if (viewport.origin != before) moved = true;
    }
    var nextLocal = local;
    if (vScroll case final vs? when vs.hasClients) {
      final pos = vs.position, hy = _verticalDepth(local);
      if (hy != 0) {
        final to = (pos.pixels + (hy / _edge).clamp(-1.0, 1.0) * _vSpeed * dt).clamp(pos.minScrollExtent, pos.maxScrollExtent);
        if (to != pos.pixels) {
          final deltaY = to - pos.pixels;
          vs.jumpTo(to);
          nextLocal = Offset(local.dx, local.dy + deltaY);
          _local = nextLocal;
          moved = true;
        }
      }
    }
    if (moved) onStep(nextLocal);
  }
}

/// The cursor over a lane, which says what a press there would do ([cursorAt]). That changes as
/// the mouse moves, and as a key does with the mouse at rest: ⌥ swaps the tool, and V, D or E
/// chooses one. The lane's [MouseRegion] takes [laneCursor], [cursorHover] and [cursorExit].
mixin LaneCursor<T extends StatefulWidget> on State<T> {
  /// What a press at [local] (in the lane) would do now, as a cursor.
  MouseCursor cursorAt(Offset local);

  /// A drag is under way: the cursor it took (a hand closed on a region) stays.
  bool get cursorHeld => false;

  MouseCursor laneCursor = SystemMouseCursors.basic;

  /// Where the mouse is over the lane; null: not over it.
  Offset? _over;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_keyed);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keyed);
    super.dispose();
  }

  bool _keyed(KeyEvent _) {
    // Once the shortcuts have had the key: they choose the tool.
    scheduleMicrotask(() {
      final at = _over;
      if (mounted && at != null && !cursorHeld) showCursor(cursorAt(at));
    });
    return false; // only watching
  }

  void cursorHover(PointerHoverEvent e) {
    _over = e.localPosition;
    showCursor(cursorAt(e.localPosition));
  }

  void cursorExit(PointerExitEvent _) => _over = null;

  void showCursor(MouseCursor cursor) {
    if (cursor != laneCursor) setState(() => laneCursor = cursor);
  }
}

/// Width of the name column on the left of every lane (both tabs, so time lines up).
const kLaneHeaderWidth = 176.0;
const kRulerHeight = 26.0;

/// The platform's command key is held: ⌘ on macOS, Ctrl on Windows and Linux. It toggles
/// selections, places freely instead of snapping, and adds to box selections.
bool get isCommandPressed {
  final keys = HardwareKeyboard.instance;
  return defaultTargetPlatform == TargetPlatform.macOS ? keys.isMetaPressed : keys.isControlPressed;
}

/// Whether scrolling zooms the lanes' time axis instead: ⌘ on macOS, Ctrl elsewhere (either
/// on a Mac, where a Ctrl-scroll is otherwise unused).
bool get isZoomModifierPressed {
  final keys = HardwareKeyboard.instance;
  return keys.isMetaPressed || keys.isControlPressed;
}

/// A trackpad's two-finger swipe moving something sideways by hand (the lanes' time, the
/// score), as a scroll view would: it keeps to one axis, decided as it starts (a mostly
/// up-and-down one moves nothing sideways, and a sideways one holds lanes that scroll
/// vertically still: [SwipeAxisPhysics]), and once the fingers lift after a flick it glides on,
/// slowing, as Flutter's scroll views do themselves. Touching the trackpad again stops it.
class SideSwipe {
  SideSwipe(TickerProvider vsync, {required this.onMove, this.onEnd}) {
    _ticker = vsync.createTicker(_tick);
  }

  /// Moves by [dx] points, as the fingers went (left is negative); false when it can go no
  /// further that way, which ends a glide.
  final bool Function(double dx) onMove;

  /// The swipe, and its glide, are over.
  final VoidCallback? onEnd;

  /// The axis of the last swipe, kept after it ends (its scroll view's fling reads it then); null
  /// while it is too short to tell.
  final axis = ValueNotifier<Axis?>(null);

  late final Ticker _ticker;
  VelocityTracker? _velocity;
  Offset _travel = Offset.zero;
  FrictionSimulation? _glide;
  double _glided = 0;
  bool _active = false;

  /// How far a swipe goes before its axis is decided: less than a scroll view's slop, so the
  /// axis is known before the scroll view moves.
  static const _decide = 6.0;

  void start(PointerPanZoomStartEvent e) {
    stop();
    _active = true;
    _travel = Offset.zero;
    axis.value = null;
    _velocity = VelocityTracker.withKind(PointerDeviceKind.trackpad)..addPosition(e.timeStamp, Offset.zero);
  }

  void update(PointerPanZoomUpdateEvent e) {
    if (!_active) return;
    _velocity?.addPosition(e.timeStamp, e.localPan);
    _travel += e.localPanDelta;
    var dx = e.localPanDelta.dx;
    if (axis.value == null) {
      if (_travel.distance < _decide) return;
      axis.value = _travel.dx.abs() >= _travel.dy.abs() ? Axis.horizontal : Axis.vertical;
      dx = _travel.dx; // what went by while deciding
    }
    if (axis.value == Axis.horizontal && dx != 0) onMove(dx);
  }

  /// The fingers lift: a sideways flick glides on.
  void end() {
    if (!_active) return;
    final v = axis.value == Axis.horizontal ? _velocity?.getVelocity().pixelsPerSecond.dx ?? 0 : 0.0;
    _velocity = null;
    if (v.abs() < kMinFlingVelocity) return stop();
    // A UIScrollView's normal deceleration (0.998 a millisecond), at rest below 10 points a
    // second, as a scroll view comes to rest.
    _glide = FrictionSimulation(0.135, 0, v.clamp(-kMaxFlingVelocity, kMaxFlingVelocity),
        tolerance: const Tolerance(velocity: 10));
    _glided = 0;
    _ticker.start();
  }

  /// A press (a click, a touch): a glide stops, and the drag that may follow is no swipe.
  void press() {
    stop();
    axis.value = null;
  }

  /// Ends the swipe or its glide now (another gesture, a turn of the wheel).
  void stop() {
    if (_ticker.isActive) _ticker.stop();
    _glide = null;
    _velocity = null;
    if (!_active) return;
    _active = false;
    onEnd?.call();
  }

  void _tick(Duration elapsed) {
    final glide = _glide;
    if (glide == null) return;
    final t = elapsed.inMicroseconds / 1e6, x = glide.x(t), dx = x - _glided;
    _glided = x;
    // The first frame (no time gone) moves nothing, and isn't the end of the way.
    if ((dx != 0 && !onMove(dx)) || glide.isDone(t)) stop();
  }

  /// Ends a swipe or glide under way first ([onEnd]): the score's, left running as the preview
  /// is hidden, kept the music waiting for its end.
  void dispose() {
    stop();
    _ticker.dispose();
    axis.dispose();
  }
}

/// Scroll physics for lanes that scroll vertically under [ViewportGestures]: still while its
/// swipe runs sideways ([SideSwipe.axis]), so a sideways swipe moves only the time.
class SwipeAxisPhysics extends ScrollPhysics {
  const SwipeAxisPhysics(this.swipe, {super.parent});
  final ValueListenable<Axis?> swipe;

  bool get _sideways => swipe.value == Axis.horizontal;

  @override
  SwipeAxisPhysics applyTo(ScrollPhysics? ancestor) => SwipeAxisPhysics(swipe, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) =>
      _sideways ? 0 : super.applyPhysicsToUserOffset(position, offset);

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) =>
      super.createBallisticSimulation(position, _sideways && !position.outOfRange ? 0 : velocity);
}

/// Trackpad / wheel navigation for the lanes: two-finger swipe or shift-scroll pans (a
/// swipe glides on after a flick: [SideSwipe]), pinch or ⌘-scroll (wheel or two-finger
/// swipe) zooms around the pointer. Zooming is horizontal only: lanes that scroll vertically
/// lock while ⌘ is held, and while a swipe runs sideways ([ViewportGestures.swipeAxisOf]).
class ViewportGestures extends StatefulWidget {
  const ViewportGestures({super.key, required this.controller, required this.child});
  final EditorController controller;
  final Widget child;

  /// The axis of the swipe in the lanes, for their vertical scroll's [SwipeAxisPhysics].
  static ValueListenable<Axis?> swipeAxisOf(BuildContext context) =>
      context.findAncestorStateOfType<_ViewportGesturesState>()!._swipe.axis;

  /// [child] with its scrolls, swipes and pinches left to itself: something in the lanes' place
  /// that scrolls by itself (the script). It hears each event first, and says so.
  static Widget apart({Key? key, required Widget child}) => Builder(
        key: key,
        builder: (context) {
          void mine(PointerEvent e) => context.findAncestorStateOfType<_ViewportGesturesState>()?._apart = e.original ?? e;
          return Listener(onPointerSignal: mine, onPointerPanZoomStart: mine, onPointerPanZoomUpdate: mine, onPointerPanZoomEnd: mine, child: child);
        },
      );

  @override
  State<ViewportGestures> createState() => _ViewportGesturesState();
}

class _ViewportGesturesState extends State<ViewportGestures> with SingleTickerProviderStateMixin {
  double _lastScale = 1;

  /// The swipe has zoomed too (a pinch): it doesn't glide.
  bool _pinched = false;

  /// The event something under it kept for itself ([ViewportGestures.apart]).
  PointerEvent? _apart;
  bool _kept(PointerEvent e) => identical(e.original ?? e, _apart);

  late final _swipe = SideSwipe(this, onMove: (dx) {
    final v = widget.controller.viewport, from = v.origin;
    v.pan(-dx);
    return v.origin != from;
  });

  @override
  void dispose() {
    _swipe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.controller.viewport;
    return Listener(
      onPointerDown: (_) => _swipe.press(),
      onPointerSignal: (e) {
        if (_kept(e)) return;
        if (e is PointerScrollInertiaCancelEvent) return _swipe.stop();
        if (e is! PointerScrollEvent) return;
        _swipe.stop();
        final keys = HardwareKeyboard.instance;
        final anchorX = (e.localPosition.dx - kLaneHeaderWidth).clamp(0.0, v.width).toDouble();
        if (isZoomModifierPressed) {
          v.zoom(math.exp(-e.scrollDelta.dy / 300), anchorX);
        } else if (keys.isShiftPressed || e.scrollDelta.dx != 0) {
          v.pan(e.scrollDelta.dx != 0 ? e.scrollDelta.dx : e.scrollDelta.dy);
        }
      },
      onPointerPanZoomStart: (e) {
        if (_kept(e)) return;
        _lastScale = 1;
        _pinched = false;
        _swipe.start(e);
      },
      onPointerPanZoomUpdate: (e) {
        if (_kept(e)) return;
        final anchorX = (e.localPosition.dx - kLaneHeaderWidth).clamp(0.0, v.width).toDouble();
        if (e.scale != _lastScale) {
          _swipe.stop();
          v.zoom(e.scale / _lastScale, anchorX);
          _lastScale = e.scale;
          _pinched = true;
        }
        if (isZoomModifierPressed) {
          // ⌘ + two-finger swipe zooms like ⌘-scroll (swiping up = scrolling up = zoom in).
          if (e.localPanDelta.dy != 0) v.zoom(math.exp(e.localPanDelta.dy / 300), anchorX);
        } else if (!_pinched) {
          _swipe.update(e);
        }
      },
      onPointerPanZoomEnd: (e) => _kept(e) || _pinched || isZoomModifierPressed ? _swipe.stop() : _swipe.end(),
      child: widget.child,
    );
  }
}

/// Bar numbers at the times they sound (so a tempo change is visible as uneven bars), time
/// ticks, and the playhead. Click or drag to move the playhead (the selection stays). In the
/// Instruments tab, while what the preview shows (the score, or its MIDI view; never the player
/// map) runs off the video's frame, it is red there, and a warning by its name says at which bars.
class BarRuler extends StatefulWidget {
  const BarRuler({super.key, required this.controller});
  final EditorController controller;

  @override
  State<BarRuler> createState() => _BarRulerState();
}

class _BarRulerState extends State<BarRuler> with SingleTickerProviderStateMixin {
  EditorController get c => widget.controller;
  late final _autoScroll = EdgeAutoScroll(this, viewport: c.viewport, onStep: (p) => c.playback.scrub(c.viewport.seconds(p.dx)));
  late final _escape = DragEscape(() {
    if (!_scrubbing) return;
    setState(() => _scrubbing = false);
    _autoScroll.stop();
    c.playback.endScrub();
  });
  bool _scrubbing = false;
  double _width = 0;

  @override
  void dispose() {
    _escape.stop();
    _autoScroll.dispose();
    if (_scrubbing) {
      _scrubbing = false;
      scheduleMicrotask(c.playback.endScrub);
    }
    super.dispose();
  }

  void _end() {
    if (!_scrubbing) return;
    if (mounted) setState(() => _scrubbing = false);
    _scrubbing = false;
    _escape.stop();
    _autoScroll.stop();
    c.playback.endScrub();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final warn = Theme.of(context).colorScheme.error;
    // (The panel builds it again as its tab changes.)
    final warns = c.tab == BottomTab.instruments;
    return SizedBox(
      height: kRulerHeight,
      child: Row(children: [
        Container(
          width: kLaneHeaderWidth,
          // Aligned, so it fills the ruler's height rather than its row's.
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 12, right: 8),
          decoration: BoxDecoration(
            color: colors.chrome,
            border: Border(bottom: BorderSide(color: colors.line), right: BorderSide(color: colors.line)),
          ),
          child: Row(children: [
            Text('Bar'.tr, style: TextStyle(fontSize: 11, color: colors.textMuted)),
            const Spacer(),
            Select(
              listenable: Listenable.merge([c, c.curation]),
              select: () => warns ? overflowBars(c, shown: true) : null,
              equals: listEquals,
              builder: (context, bars) => bars == null
                  ? const SizedBox.shrink()
                  : Tip(
                      message: 'Notation runs off the video frame: {bars}'.fill({'bars': bars.join(', ')}),
                      child: Icon(AppIcon.warning.of(context), size: 14, color: warn),
                    ),
            ),
          ]),
        ),
        Expanded(
          child: LayoutBuilder(builder: (context, constraints) {
            _width = constraints.maxWidth;
            return MouseRegion(
              cursor: _scrubbing ? SystemMouseCursors.grabbing : SystemMouseCursors.click,
              child: Listener(
                // The primary button only, as in the lanes: a right-click leaves the playhead be.
                // What is selected stays so: the playhead is put where the selection is then
                // trimmed to ([ and ]), or where what was copied is pasted into the lane selected.
                onPointerDown: (e) {
                  if (_scrubbing || e.buttons != kPrimaryButton) return;
                  setState(() => _scrubbing = true);
                  _escape.start();
                  c.playback.scrub(c.viewport.seconds(e.localPosition.dx));
                },
                onPointerMove: (e) {
                  if (!_scrubbing || e.buttons != kPrimaryButton) return;
                  c.playback.scrub(c.viewport.seconds(e.localPosition.dx));
                  _autoScroll.update(e.localPosition, Size(_width, kRulerHeight));
                },
                onPointerUp: (_) => _end(),
                onPointerCancel: (_) => _end(),
                child: WithPlayhead(
                  controller: c,
                  handle: true,
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _RulerPainter(c, colors, warns ? warn : null),
                  ),
                ),
              ),
            );
          }),
        ),
      ]),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.c, this.colors, this.warn) : super(repaint: Listenable.merge([c.viewport, c, c.curation]));
  final EditorController c;
  final AppColors colors;

  /// Where notation runs off the video's frame; null where the ruler doesn't warn.
  final Color? warn;

  @override
  void paint(Canvas canvas, Size size) {
    if (c.score == null) return;
    final v = c.viewport, tl = c.timeline;
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.chrome);
    canvas.drawLine(Offset(0, size.height - 0.5), Offset(size.width, size.height - 0.5), Paint()..color = colors.line);
    if (warn case final warn?) {
      for (final o in c.overflowingShown) {
        final x0 = math.max(v.x(o.start), -1.0), x1 = math.min(v.x(o.end), size.width + 1);
        if (x1 <= x0) continue;
        canvas
          ..drawRect(Rect.fromLTRB(x0, 0, x1, size.height), Paint()..color = warn.withValues(alpha: 0.18))
          ..drawRect(Rect.fromLTRB(x0, size.height - 2, x1, size.height), Paint()..color = warn);
      }
    }

    final starts = tl.measureStarts;
    final tick = Paint()..color = colors.activity;
    final jump = Paint()..color = colors.accentStrong;
    var lastLabel = double.negativeInfinity;
    // Bar by bar through each pass: after a warp the numbers start again where it jumps to.
    for (final (k, bars) in _barsByPass(tl).indexed) {
      double xOf(int j) => v.x(tl.secondsAtQuarter(starts[bars[j]], pass: k));
      // Along a pass the bars go left to right: from the last left of the ruler, to its right end.
      for (var j = math.max(0, lastAtOrBefore(bars.length, -40, xOf)); j < bars.length; j++) {
        final i = bars[j], x = xOf(j);
        if (x > size.width + 40) break;
        if (x < -40) continue;
        final warped = k > 0 && j == 0 && (starts[i] - tl.passes[k].start).abs() < 1e-9;
        final labelled = (warped || x - lastLabel >= 30) && i < starts.length - 1;
        canvas.drawLine(Offset(x, labelled ? 8 : 17), Offset(x, size.height), warped ? jump : tick);
        if (labelled) {
          lastLabel = x;
          _numbers.text('${c.beats.barNumber(i)}', colors.typeface(TextStyle(fontSize: 11, color: warped ? colors.accentStrong : colors.textMuted)))
              .paint(canvas, Offset(x + 4, 3));
        }
      }
    }
  }

  /// The bar numbers, laid out once.
  static final _numbers = LabelCache();

  @override
  bool shouldRepaint(_RulerPainter old) => true;
}

/// The bars where notation runs off the video's frame ([EditorController.overflowing], or
/// [EditorController.overflowingShown] when [shown]), as runs ("12–18", or "30" alone), each
/// pass its own; only those [within] a stretch of the performance, when given. Null where they
/// all fit.
List<String>? overflowBars(EditorController c, {({double start, double end})? within, bool shown = false}) {
  final stretches = shown ? c.overflowingShown : c.overflowing;
  if (stretches.isEmpty || c.score == null) return null;
  final tl = c.timeline, lastBar = tl.measureStarts.length - 2;
  final (start, end) = (math.max(0.0, within?.start ?? 0), math.min(tl.endSeconds, within?.end ?? double.infinity));
  int bar(double seconds) => c.beats.barNumber(c.beats.measureAt(tl.quarterAtSeconds(seconds)).clamp(0, lastBar));
  final runs = <String>[];
  for (final o in stretches) {
    final from = math.max(o.start, start), to = math.min(o.end, end);
    if (to - from <= 1e-6) continue;
    // A warp jumps elsewhere in the score: the bars of each pass are a run of their own.
    for (var k = tl.passAt(from); k <= tl.passAt(to - 1e-6); k++) {
      final p = tl.passes[k];
      final lo = math.max(from, tl.secondsAtQuarter(p.start, pass: k));
      final hi = math.min(to, tl.secondsAtQuarter(p.end, pass: k));
      if (hi - lo <= 1e-6) continue;
      final (a, b) = (bar(lo), bar(hi - 1e-6));
      runs.add(a == b ? '$a' : '$a–$b');
    }
  }
  return runs.isEmpty ? null : runs;
}

/// [child] (a lane's painting) with the playhead over it, on a layer of its own: playback
/// moves the playhead every frame and repaints only it, never the lanes under it.
class WithPlayhead extends StatelessWidget {
  const WithPlayhead({super.key, required this.controller, required this.child, this.handle = false});
  final EditorController controller;
  final Widget child;

  /// The ruler's: a handle at the bottom instead of a line.
  final bool handle;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.passthrough, children: [
        RepaintBoundary(child: child),
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(painter: _PlayheadPainter(controller, context.colors, handle: handle)),
            ),
          ),
        ),
      ]);
}

class _PlayheadPainter extends CustomPainter {
  _PlayheadPainter(this.c, this.colors, {required this.handle}) : super(repaint: Listenable.merge([c.playback.time, c.viewport]));
  final EditorController c;
  final AppColors colors;
  final bool handle;

  @override
  void paint(Canvas canvas, Size size) {
    if (c.score == null) return;
    canvas.clipRect(Offset.zero & size);
    _paintPlayhead(canvas, size, c, colors, handle: handle);
  }

  @override
  bool shouldRepaint(_PlayheadPainter old) => old.c != c || old.colors != colors || old.handle != handle;
}

/// The playhead line (and a handle at the bottom of the ruler).
void _paintPlayhead(Canvas canvas, Size size, EditorController c, AppColors colors, {bool handle = false}) {
  final px = c.viewport.x(c.playback.time.value);
  if (handle) {
    final path = Path()
      ..moveTo(px - 6, size.height - 9)
      ..lineTo(px + 6, size.height - 9)
      ..lineTo(px, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = colors.accentStrong);
  } else {
    canvas.drawRect(Rect.fromLTWH(px - 0.75, 0, 1.5, size.height), Paint()..color = colors.accentStrong);
  }
}

/// Beats narrower than this (on screen) are too fine to draw, snap to or click one by one.
const kMinBeatWidth = 14.0;

/// Whether the beat at [quarter] is wide enough on screen to work beat by beat (as it
/// sounds in [pass]).
bool beatsFit(EditorController c, double quarter, {int pass = 0}) {
  final beat = c.beats.beatAt(quarter);
  final tl = c.timeline;
  return (tl.secondsAtQuarter(beat.end, pass: pass) - tl.secondsAtQuarter(beat.start, pass: pass)) * c.viewport.pxPerSec >=
      kMinBeatWidth;
}

/// Score time ↔ lane x, as every lane widget measures it (the score's [ScoreTimeline] on the
/// controller's viewport).
extension LaneTime on EditorController {
  /// The score position under [x]; with [pass], kept inside that pass (a drag stays in the
  /// pass it began in, rather than leaping with a warp).
  double laneQuarter(double x, {int? pass}) {
    final tl = timeline;
    final seconds = viewport.seconds(x);
    final here = tl.passAt(seconds);
    if (pass == null || here == pass) return tl.quarterAtSeconds(seconds);
    return here < pass ? tl.passes[pass].start : tl.passes[pass].end;
  }

  /// The pass playing at [x].
  int lanePass(double x) => timeline.passAt(viewport.seconds(x));

  /// Where the stretch [q0]–[q1] of the score is on screen: once in every pass that plays
  /// it (a repeat shows it again). An end is the stretch's own, or where a warp cuts it.
  Iterable<({double x0, double x1, bool ownStart, bool ownEnd})> laneXs(double q0, double q1) sync* {
    for (final s in timeline.spans(q0, q1)) {
      yield (
        x0: viewport.x(s.startSeconds),
        x1: viewport.x(s.endSeconds),
        ownStart: (s.start - q0).abs() < 1e-9,
        ownEnd: (s.end - q1).abs() < 1e-9,
      );
    }
  }
}

/// [quarter] snapped as the lanes snap: to the time signature's nearest beat, or the nearest
/// barline when beats are too close together on screen (as they sound in [pass]); ⌘: free.
/// Inside the score.
double snapInLanes(EditorController c, double quarter, {required int pass}) {
  final starts = c.timeline.measureStarts;
  final q = quarter.clamp(0.0, starts.last).toDouble();
  if (isCommandPressed) return q;
  if (beatsFit(c, q, pass: pass)) {
    final beat = c.beats.beatAt(q);
    return q - beat.start <= beat.end - q ? beat.start : beat.end;
  }
  var i = c.beats.measureAt(q);
  if (i + 1 < starts.length && (starts[i + 1] - q) < (q - starts[i])) i++;
  return starts[i];
}

/// What a click in the lanes takes: the beat at [quarter] as it sounds in [pass], or its bar
/// when beats are too close together on screen (a dotted crotchet in 6/8).
({double start, double end}) beatInLanes(EditorController c, double quarter, {required int pass}) {
  final starts = c.timeline.measureStarts;
  final q = quarter.clamp(0.0, starts.last - 1e-9).toDouble();
  if (beatsFit(c, q, pass: pass)) return c.beats.beatAt(q);
  final m = c.beats.measureAt(q);
  return (start: starts[m], end: starts[math.min(m + 1, starts.length - 1)]);
}

/// How far a press moves before it is a drag, not a click (in a lane, or a spacer's handle on
/// the preview): a click only selects.
const dragStart = 3.0;

/// Tells a double-click from two clicks: a second press within [interval] of the first and
/// [slop] pixels of where it was. A double-click starts the count again, so a third press is a
/// first one.
class DoubleClicks {
  static const interval = Duration(milliseconds: 350), slop = 6.0;

  Duration? _last;
  Offset _at = Offset.zero;

  /// Counts a press at [time] (the pointer event's `timeStamp`) and [position]: whether it is a
  /// double-click's second.
  bool press(Duration time, Offset position) {
    final last = _last;
    final second = last != null && time - last < interval && (position - _at).distance < slop;
    _last = second ? null : time;
    _at = position;
    return second;
  }
}

/// For each pass (see [ScoreTimeline.passes]), the bars whose barline it plays, in order. A
/// pass's end is the next one's start, so only the last pass has the final barline. Kept until
/// the passes or the bars are others (the ruler asks at every paint); a timeline made again
/// (another take's, at every change of the performance) has its own lists of the same.
List<List<int>> _barsByPass(ScoreTimeline tl) {
  final starts = tl.measureStarts;
  final passes = tl.passes;
  if (_passBars case (final p, final s, final bars) when listEquals(p, passes) && listEquals(s, starts)) {
    _passBars = (passes, starts, bars);
    return bars;
  }
  final bars = _barsOf(starts, passes);
  _passBars = (passes, starts, bars);
  return bars;
}

(List<ScorePass>, List<double>, List<List<int>>)? _passBars;

List<List<int>> _barsOf(List<double> starts, List<ScorePass> passes) {
  return [
    for (final (k, p) in passes.indexed)
      [
        for (var i = 0; i < starts.length; i++)
          if (starts[i] >= p.start - 1e-9 && (starts[i] < p.end - 1e-9 || (k == passes.length - 1 && starts[i] <= p.end + 1e-9)))
            i,
      ],
  ];
}

/// Faint bar lines (and the time signature's beats when there is room) at their synced times,
/// once in every pass that plays them.
void paintBarGrid(Canvas canvas, Size size, EditorController c, AppColors colors) {
  final v = c.viewport, tl = c.timeline;
  final starts = tl.measureStarts;
  final grid = Paint()..color = colors.grid;
  final beat = Paint()..color = colors.grid.withValues(alpha: 0.5);
  final passes = tl.passes;
  final left = v.seconds(-1), right = v.seconds(size.width + 1); // a line a pixel past the lanes still shows
  for (final (k, p) in passes.indexed) {
    double x(double q) => v.x(tl.secondsAtQuarter(q, pass: k));
    final last = k == passes.length - 1;
    // The passes go on one after another: one over before the lanes' left draws nothing, nor
    // does any after one beginning past their right.
    final startsAt = tl.secondsAtQuarter(p.start, pass: k), endsAt = tl.secondsAtQuarter(p.end, pass: k);
    if (startsAt > right) break;
    if (endsAt < left) continue;
    // From the bar the pass starts in (a warp may land mid-bar), or the one at the lanes' left
    // when the pass started before it, to the one it ends in.
    final from = left > startsAt && left < endsAt
        ? math.max(c.beats.measureAt(p.start), c.beats.measureAt(tl.quarterAtSeconds(left)))
        : c.beats.measureAt(p.start);
    for (var m = from; m < starts.length && (starts[m] < p.end - 1e-9 || last); m++) {
      final bx = x(starts[m]);
      if (bx > size.width + 1) break;
      if (starts[m] >= p.start - 1e-9 && bx >= -1) canvas.drawLine(Offset(bx, 0), Offset(bx, size.height), grid);
      if (m + 1 >= starts.length || x(starts[m + 1]) < 0 || !beatsFit(c, starts[m], pass: k)) continue;
      for (final q in c.beats.beatsIn(m).skip(1)) {
        if (q <= p.start + 1e-9 || q >= p.end - 1e-9) continue;
        final qx = x(q);
        if (qx >= 0 && qx <= size.width) canvas.drawLine(Offset(qx, 0), Offset(qx, size.height), beat);
      }
    }
  }
}

/// A lane's name cell in the left column: on the [AppColors.chrome] (in the refined style a
/// column apart from the lanes, as a desktop editor's track headers are), [color] over it.
class LaneLabel extends StatelessWidget {
  const LaneLabel({super.key, required this.height, required this.child, this.trailing, this.color, this.padding = const EdgeInsets.only(left: 12)});
  final double height;
  final Widget child;
  final Widget? trailing;
  final Color? color;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
        duration: stateDuration(motion(context, 120)),
        height: height,
        padding: padding,
        decoration: BoxDecoration(
          color: Color.alphaBlend(color ?? Colors.transparent, colors.chrome),
          border: Border(right: BorderSide(color: colors.line), bottom: BorderSide(color: colors.line)),
        ),
        child: Row(children: [
          Expanded(
            child: DefaultTextStyle.merge(
              style: TextStyle(fontSize: 12.5, color: colors.text),
              overflow: TextOverflow.ellipsis,
              child: child,
            ),
          ),
          ?trailing,
        ]),
      );
  }
}

/// A small button in a lane's name.
class LaneButton extends StatelessWidget {
  const LaneButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.named = false});
  final AppIcon icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool named;

  @override
  Widget build(BuildContext context) => OverlaySemantics(
        child: IconButton(
          tooltip: named ? tooltip : tooltip.tr,
          onPressed: onPressed,
          iconSize: 14,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 22, height: 22),
          color: context.colors.textMuted,
          style: IconButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: AppStyle.of(context).radius(5))),
          icon: Icon(icon.of(context)),
        ),
      );
}
