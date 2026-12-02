import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'ui_kit.dart';

/// The band at the top of Settings ▸ About: the app icon's lanes carried on across the page, as
/// the timeline the icon is a look at, its playhead standing through [child] (the icon, [iconSize]
/// square, in the middle). The rows are the icon's own (its pitch and its thickness), the lanes
/// [seed]'s (the build's, so each build has its score). They arrive gliding to a stop under the
/// playhead, and follow the pointer over the band, as a timeline scrubbed.
class AboutTimeline extends StatefulWidget {
  const AboutTimeline({super.key, required this.seed, required this.iconSize, required this.height, required this.child});
  final int seed;
  final double iconSize, height;
  final Widget child;

  @override
  State<AboutTimeline> createState() => _AboutTimelineState();
}

class _AboutTimelineState extends State<AboutTimeline> {
  late List<List<_Bar>> _lanes = _lanesOf(widget.seed);

  /// Where the pointer is over the band, from its left; null while it is elsewhere.
  double? _pointer;

  @override
  void didUpdateWidget(AboutTimeline old) {
    super.didUpdateWidget(old);
    if (old.seed != widget.seed) _lanes = _lanesOf(widget.seed);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MouseRegion(
      onHover: (e) => setState(() => _pointer = e.localPosition.dx),
      onExit: (_) => setState(() => _pointer = null),
      child: SizedBox(
        height: widget.height,
        child: LayoutBuilder(
          builder: (context, box) {
            final pointer = _pointer;
            // Scrubbed, the lanes move against the pointer, a third as far.
            final rest = pointer == null ? 0.0 : (box.maxWidth / 2 - pointer) * _scrub;
            return Stack(alignment: Alignment.center, children: [
              Positioned.fill(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: -_arrival, end: rest),
                  duration: motion(context, pointer == null ? 900 : 240),
                  curve: Curves.easeOutCubic,
                  builder: (context, shift, _) => CustomPaint(
                    painter: _LanesPainter(
                      lanes: _lanes,
                      shift: shift,
                      unit: widget.iconSize,
                      accent: colors.accent,
                      playhead: colors.text,
                    ),
                  ),
                ),
              ),
              widget.child,
            ]);
          },
        ),
      ),
    );
  }
}

/// How far the lanes glide in as the page arrives, and how far they follow the pointer for each
/// point it moves.
const _arrival = 140.0, _scrub = 0.34;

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
  const _LanesPainter({required this.lanes, required this.shift, required this.unit, required this.accent, required this.playhead});
  final List<List<_Bar>> lanes;
  final double shift, unit;
  final Color accent, playhead;

  /// The icon's three blues, as the accent at these strengths.
  static const _tints = [1.0, 0.62, 0.36];

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    // As the icon is drawn (256 a side): its rows 34 apart, its bars 22 thick, its playhead 5 wide.
    final pitch = unit * 34 / 256, thick = unit * 22 / 256, span = _span * unit;
    final paint = Paint();
    canvas.saveLayer(Offset.zero & size, Paint());
    for (final (i, lane) in lanes.indexed) {
      final row = i - _reach;
      final y = middle.dy + row * pitch;
      final near = 1 - row.abs() / (_reach + 1.5); // the outer rows fainter
      for (final bar in lane) {
        final left = middle.dx - span / 2 + (bar.start * unit - shift) % span;
        final right = left + bar.length * unit;
        if (right < 0 || left > size.width) continue;
        paint.color = accent.withValues(alpha: accent.a * _tints[bar.tint] * near);
        canvas.drawRRect(
          RRect.fromLTRBR(left, y - thick / 2, right, y + thick / 2, Radius.circular(thick / 2)),
          paint,
        );
      }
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
    final reach = (_reach + 0.6) * pitch;
    canvas.drawLine(
      middle.translate(0, -reach),
      middle.translate(0, reach),
      Paint()
        ..color = playhead
        ..strokeWidth = unit * 5 / 256
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_LanesPainter old) =>
      old.shift != shift || old.lanes != lanes || old.unit != unit || old.accent != accent || old.playhead != playhead;
}
