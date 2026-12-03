import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// The band at the top of Settings ▸ About: the app icon's lanes carried on across the page, as
/// the timeline the icon is a look at, its playhead standing through [child] (the icon, [iconSize]
/// square, in the middle). The rows are the icon's own (its pitch and its thickness), the lanes
/// [seed]'s (the build's, so each build has its score).
///
/// It plays: the lanes glide in as the page arrives and go on slowly under the playhead, those
/// still to come fainter, each lit as it is played and for a while after, the light behind the
/// icon rising with each one that starts. Over the band the pointer scrubs it instead (the lanes
/// follow it, and the icon leans to it), and a press on the icon sends it on a little. With the
/// style still (Reduce motion) it stands, and moves only as far as the pointer takes it.
class AboutTimeline extends StatefulWidget {
  const AboutTimeline({super.key, required this.seed, required this.iconSize, required this.height, required this.child});
  final int seed;
  final double iconSize, height;
  final Widget child;

  @override
  State<AboutTimeline> createState() => _AboutTimelineState();
}

class _AboutTimelineState extends State<AboutTimeline> with SingleTickerProviderStateMixin {
  late List<List<_Bar>> _lanes = _lanesOf(widget.seed);
  late final Ticker _ticker = createTicker(_tick);

  /// How far along the timeline the playhead is, in points.
  final _at = ValueNotifier(-_arrival);

  /// Which way the icon leans, and how far (−1 … 1 each way): to the pointer.
  final _lean = ValueNotifier(Offset.zero);

  /// Where the pointer is over the band; null while it is elsewhere.
  Offset? _pointer;

  /// Where the playhead would be with the pointer at the band's middle, while it scrubs.
  double _anchor = 0;

  /// How far the lanes have yet to glide on their own: the arrival's, a press's.
  double _glide = _arrival;

  Duration _last = Duration.zero;
  bool _still = false;

  @override
  void initState() {
    super.initState();
    _wake();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = AppStyle.of(context).still;
    _wake(); // moving again, if it had come to rest while still
  }

  /// The ticker running again, if it had come to rest ([_tick]): from now, not from when it stopped.
  void _wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  @override
  void didUpdateWidget(AboutTimeline old) {
    super.didUpdateWidget(old);
    if (old.seed != widget.seed) setState(() => _lanes = _lanesOf(widget.seed));
  }

  @override
  void dispose() {
    _ticker.dispose();
    _at.dispose();
    _lean.dispose();
    super.dispose();
  }

  /// How far the pointer at [x] holds the playhead from [_anchor]: the lanes go with the pointer.
  double _scrubbed(double x) => ((context.size?.width ?? 0) / 2 - x) * _scrub;

  void _tick(Duration elapsed) {
    final dt = math.min((elapsed - _last).inMicroseconds / 1e6, 0.05);
    _last = elapsed;
    final size = context.size;
    if (size == null || size.isEmpty) return;
    // How much of the way there this frame goes, at [rate] a second; all of it when still.
    double toward(double rate) => _still ? 1 : 1 - math.exp(-dt * rate);
    if (_pointer case final pointer?) {
      _at.value += (_anchor + _scrubbed(pointer.dx) - _at.value) * toward(12);
      final to = Offset(pointer.dx / size.width * 2 - 1, pointer.dy / size.height * 2 - 1);
      _lean.value += (to - _lean.value) * toward(10);
    } else {
      final step = _glide * toward(3.2);
      _glide -= step;
      _at.value += step + (_still ? 0 : _cruise * dt);
      // (Settled, so that nothing is laid out again each frame for a lean no one can see.)
      _lean.value = _lean.value.distance < 0.002 ? Offset.zero : _lean.value * (1 - toward(7));
    }
    // Still (Reduce motion), a frame goes all the way there: nothing moves again until the
    // pointer or a press does ([_wake]), and no frame is asked for meanwhile.
    if (_still) _ticker.stop();
  }

  void _enter(Offset pointer) {
    if (_pointer == null) {
      // From where it is: the playhead doesn't jump to the pointer.
      _anchor = _at.value - _scrubbed(pointer.dx);
      _glide = 0;
    }
    _pointer = pointer;
    _wake();
  }

  /// A press on the icon sends the timeline on.
  void _push() {
    if (_pointer == null) {
      _glide += _pushed;
    } else {
      _anchor += _pushed;
    }
    _wake();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      onEnter: (e) => _enter(e.localPosition),
      onHover: (e) => _enter(e.localPosition),
      onExit: (_) {
        _pointer = null;
        _wake(); // the icon leans back
      },
      child: SizedBox(
        height: widget.height,
        child: Stack(alignment: Alignment.center, children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _LanesPainter(
                  at: _at,
                  lanes: _lanes,
                  unit: widget.iconSize,
                  accent: colors.accent,
                  lit: dark ? Color.lerp(colors.accent, Colors.white, 0.45)! : colors.accentStrong,
                  playhead: _playhead,
                  dark: dark,
                ),
              ),
            ),
          ),
          Listener(
            onPointerDown: (_) => _push(),
            child: ValueListenableBuilder(
              valueListenable: _lean,
              child: widget.child,
              builder: (context, lean, child) => Transform(
                alignment: Alignment.center,
                // In perspective, the side under the pointer away.
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.0016)
                  ..rotateX(lean.dy * _leans)
                  ..rotateY(-lean.dx * _leans),
                child: child,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// The playhead's colour, whatever the theme and its accent: the first accent's blue, which is
/// the playback line's in a score too until a project chooses its own (RenderStyle.pointer).
const _playhead = Color(0xFF4DA8F0);

/// How far the lanes glide in as the page arrives, how far they go each second after, how far
/// they follow the pointer for each point it moves, and how far a press on the icon sends them.
const _arrival = 150.0, _cruise = 13.0, _scrub = 0.34, _pushed = 64.0;

/// How far the icon leans with the pointer at the band's edge, in radians.
const _leans = 0.3;

/// The lanes repeat after this many icon widths: more than any page is wide, so that a bar
/// wraps round out of sight.
const _span = 22.0;

/// How many rows over and under the icon's middle one; the icon's own three are the inner ones.
const _reach = 4;

/// A bar of a lane, in icon widths along the timeline; [tint] is which of the icon's three blues.
typedef _Bar = ({double start, double length, int tint});

/// [seed]'s lanes, a row each from the top: runs of bars as an orchestra's parts come and go,
/// the outer rows resting more.
List<List<_Bar>> _lanesOf(int seed) {
  final random = math.Random(seed);
  return [
    for (var row = -_reach; row <= _reach; row++)
      () {
        final bars = <_Bar>[];
        final rests = 0.16 + 0.1 * row.abs();
        var x = random.nextDouble() * 0.6;
        while (x < _span - 1.2) {
          final length = 0.2 + random.nextDouble() * 0.62;
          bars.add((start: x, length: length, tint: random.nextInt(3)));
          x += length + rests + random.nextDouble() * random.nextDouble() * 1.5;
        }
        return bars;
      }(),
  ];
}

class _LanesPainter extends CustomPainter {
  const _LanesPainter({
    required this.at,
    required this.lanes,
    required this.unit,
    required this.accent,
    required this.lit,
    required this.playhead,
    required this.dark,
  }) : super(repaint: at);
  final ValueNotifier<double> at;
  final List<List<_Bar>> lanes;
  final double unit;
  final Color accent, lit, playhead;
  final bool dark;

  /// The icon's three blues, as the accent at these strengths; and how much of that a bar has
  /// before it is played.
  static const _tints = [1.0, 0.62, 0.36];
  static const _toCome = 0.55;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    // As the icon is drawn (256 a side): its rows 34 apart, its bars 22 thick, its playhead 5 wide.
    final pitch = unit * 34 / 256, thick = unit * 22 / 256, span = _span * unit;

    // Each bar in sight: where it is, how lit (1 under the playhead, fading as it goes on past),
    // and how near the middle row (the outer rows fainter). [beat] is the newest start's: 1 as a
    // bar reaches the playhead, gone a quarter of the icon later.
    final bars = <(RRect, _Bar, double lit, double near)>[];
    var beat = 0.0;
    for (final (i, lane) in lanes.indexed) {
      final row = i - _reach;
      final y = middle.dy + row * pitch;
      final near = 1 - row.abs() / (_reach + 1.5);
      for (final bar in lane) {
        final left = middle.dx - span / 2 + (bar.start * unit - at.value) % span;
        final right = left + bar.length * unit;
        if (right < 0 || left > size.width) continue;
        final past = middle.dx - right, begun = middle.dx - left;
        final light = begun < 0 ? 0.0 : past <= 0 ? 1.0 : math.exp(-past / (unit * 0.8));
        if (begun >= 0) beat = math.max(beat, math.exp(-begun / (unit * 0.24)));
        bars.add((RRect.fromLTRBR(left, y - thick / 2, right, y + thick / 2, Radius.circular(thick / 2)), bar, light, near));
      }
    }

    // The light behind the icon, out past the band over the name under it.
    final reach = unit * 1.9, glow = (dark ? 0.2 : 0.1) + (dark ? 0.16 : 0.09) * beat;
    canvas.drawCircle(
      middle,
      reach,
      Paint()
        ..shader = RadialGradient(colors: [accent.withValues(alpha: glow), accent.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: middle, radius: reach)),
    );

    canvas.saveLayer(Offset.zero & size, Paint());
    final halo = Paint()..maskFilter = MaskFilter.blur(BlurStyle.normal, thick * 0.9);
    final paint = Paint();
    for (final (shape, bar, light, near) in bars) {
      final toCome = shape.left > middle.dx;
      if (light > 0.03) canvas.drawRRect(shape, halo..color = lit.withValues(alpha: (dark ? 0.7 : 0.4) * light * near));
      paint.color = Color.lerp(
        accent.withValues(alpha: _tints[bar.tint] * (toCome ? _toCome : 1) * near),
        lit.withValues(alpha: math.min(1, near + 0.3)),
        light,
      )!;
      canvas.drawRRect(shape, paint);
    }
    // Faded out to both sides.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const LinearGradient(
          colors: [Color(0x00000000), Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
          stops: [0, 0.2, 0.8, 1],
        ).createShader(Offset.zero & size),
    );
    canvas.restore();

    // The playhead, the icon's carried on over and under it.
    final ends = (_reach + 0.6) * pitch;
    canvas.drawLine(
      middle.translate(0, -ends),
      middle.translate(0, ends),
      Paint()
        ..color = playhead
        ..strokeWidth = unit * 5 / 256
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_LanesPainter old) =>
      old.at != at ||
      old.lanes != lanes ||
      old.unit != unit ||
      old.accent != accent ||
      old.lit != lit ||
      old.playhead != playhead ||
      old.dark != dark;
}
