import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart';

import 'app_colors.dart';
import 'editor_controller.dart';
import 'lanes_common.dart';
import 'ui_kit.dart' show LabelCache;

/// One stretch of the score in a [SpanLane], in score quarters.
typedef Span = ({double start, double end});

/// What a [SpanLane] edits: stretches of the score that never overlap (captions, horizontal
/// spacers, key areas), each its own Undo step or part of a gesture's.
abstract class SpanLaneModel {
  /// The stretches, in the order the lane keeps them.
  List<Span> get spans;

  /// The one selected (an index into [spans]); null: none.
  int? get selected;
  void select(int? index);

  /// Whether a drag changes it as it goes (one Undo step for the gesture); else it changes once,
  /// when the drag ends, drawn in the lane meanwhile.
  bool get live;

  /// Stretch [index] moved or trimmed to [start]–[end].
  void update(int index, double start, double end);

  /// A drag that may change the stretches begins: until the next, [replaceAll]'s pieces are of
  /// the stretches as they are now (a [live] model's have changed by then).
  void begin();

  /// Every stretch at once, after erasing: each a piece of stretch [from] (an index into [spans]
  /// as they were at [begin]).
  void replaceAll(List<({int from, double start, double end})> pieces);

  /// A new one drawn over [start]–[end].
  void drawn(double start, double end);

  /// Stretch [index] double-clicked.
  void open(int index);

  /// What stretch [index] shows in the lane; null: nothing.
  String? label(int index);

  /// [label] as drawn (its markup's faces, say): the text as it is.
  InlineSpan labelSpan(String label, TextStyle style) => TextSpan(text: label, style: style);

  /// Whether a stretch goes over the others as an instrument's region goes over its lane's
  /// (key areas): Draw takes the whole stretch dragged across, [drawn] painting it over what it
  /// covers; a move or a trim goes on into the stretches either side, [update] cutting them back
  /// (from the stretches as they were at [begin]). Else they stop at the stretches either side.
  bool get paints => false;

  /// Stretch [index]'s own colour (a key's), its label then white; null: a region's colours.
  Color? color(int index) => null;
}

/// A lane pinned under the bar ruler in both tabs, never scrolled, moved or unpinned, whose
/// stretches are edited the way an instrument's regions are, with the Instruments tab's tool
/// (the Audio tab selects):
///
/// Select: click a stretch to select it (Delete removes it), drag it to move it, drag an edge
/// to trim it, double-click it to open it; a click on empty space moves the playhead. Draw:
/// drag across bars (a click: one beat, or one bar zoomed out) for a new one. Erase: drag
/// across stretches to cut them back. ⌥ swaps the tools, as in the lanes; edges snap to beats
/// (bars zoomed out), ⌘ places freely. A model that [SpanLaneModel.paints] has its stretches go
/// over each other as regions do; else each stops at those either side. [header] is its name.
class SpanLane extends StatefulWidget {
  const SpanLane({super.key, required this.controller, required this.model, required this.header, this.tools = false});
  final EditorController controller;
  final SpanLaneModel model;
  final Widget header;

  /// Whether it takes the lanes' tool in the Audio tab too (the recordings' lanes do).
  final bool tools;

  static const height = 26.0;

  @override
  State<SpanLane> createState() => _SpanLaneState();
}

enum _Kind { draw, erase, move, start, end, scrub }

class _Drag {
  _Drag(this.kind, {required this.downAt, required this.downQ, required this.pass, this.index, this.from = const []});
  final _Kind kind;
  final Offset downAt;
  final double downQ; // snapped for draw / erase
  final int pass;
  final int? index; // move / trim: the stretch grabbed
  final List<Span> from; // the stretches as they were
  bool moved = false;
}

const _edgeGrab = 6.0;
const _minLength = 0.25;

class _SpanLaneState extends State<SpanLane> with SingleTickerProviderStateMixin, LaneCursor<SpanLane> {
  EditorController get c => widget.controller;
  SpanLaneModel get model => widget.model;
  ScoreTimeline get tl => c.timeline;

  /// The stretches as drawn: a drag's, while one that isn't [SpanLaneModel.live] lasts.
  List<Span> get spans => _working ?? model.spans;
  List<Span>? _working;

  /// Erasing what isn't live: which stretch each piece is of.
  List<({int from, double start, double end})>? _pieces;

  _Drag? _drag;

  /// The stretch being drawn or erased (score quarters), drawn as a band.
  final _band = ValueNotifier<({double q0, double q1, bool draw})?>(null);
  final _clicks = DoubleClicks();
  double _width = 800;
  late final _autoScroll = EdgeAutoScroll(this, viewport: c.viewport, onStep: _moveAt);
  late final _dragEscape = DragEscape(_cancelDrag);

  void _cancelDrag() {
    final drag = _drag;
    if (drag == null) return;
    _drag = null;
    _working = null;
    _pieces = null;
    _autoScroll.stop();
    if (mounted) _band.value = null;
    if (drag.kind == _Kind.scrub) {
      c.playback.endScrub();
    } else if (model.live && drag.kind != _Kind.draw) {
      c.cancelEdit();
    } else if (mounted) {
      setState(() {});
    }
    if (mounted) showCursor(SystemMouseCursors.basic);
  }

  @override
  void dispose() {
    _dragEscape.stop();
    _autoScroll.dispose();
    if (_drag case final drag?) {
      _drag = null;
      if (drag.kind == _Kind.scrub) {
        scheduleMicrotask(c.playback.endScrub);
      } else if (model.live && drag.kind != _Kind.draw) {
        scheduleMicrotask(c.endEdit);
      }
    }
    _band.dispose();
    _labels.clear();
    super.dispose();
  }

  /// Labels as laid out in the lane, kept: playback repaints it every frame.
  final _labels = LabelCache(limit: 64);

  TextPainter _label(String text, double maxWidth, Color color, AppColors colors) => _labels.of(
      (text, maxWidth, color, colors.font),
      () => TextPainter(
            text: model.labelSpan(text, colors.typeface(TextStyle(fontSize: 11, color: color))),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: maxWidth));

  /// The tool a drag uses: the Instruments (and Video) tab's, ⌥ swapping as in the lanes; in the
  /// Audio tab it selects, unless it takes the tools there ([SpanLane.tools]).
  LaneTool get _tool => (c.tab != BottomTab.audio || widget.tools ? c.lanes.tool : LaneTool.select).withAlt(HardwareKeyboard.instance.isAltPressed);

  double get _total => tl.measureStarts.last;

  /// The stretch under [x] and which part of it: an edge or its middle. The one drawn on top
  /// (the later) wins.
  ({int index, _Kind kind})? _hit(double x) {
    for (var i = spans.length - 1; i >= 0; i--) {
      final s = spans[i];
      for (final (:x0, :x1, :ownStart, :ownEnd) in c.laneXs(s.start, s.end)) {
        if (x < x0 || x > x1) continue;
        final inner = math.min(_edgeGrab, (x1 - x0) / 3);
        if (ownStart && x - x0 <= inner) return (index: i, kind: _Kind.start);
        if (ownEnd && x1 - x <= inner) return (index: i, kind: _Kind.end);
        return (index: i, kind: _Kind.move);
      }
    }
    for (var i = spans.length - 1; i >= 0; i--) {
      final s = spans[i];
      for (final (:x0, :x1, :ownStart, :ownEnd) in c.laneXs(s.start, s.end)) {
        if (ownStart && (x - x0).abs() <= _edgeGrab) return (index: i, kind: _Kind.start);
        if (ownEnd && (x - x1).abs() <= _edgeGrab) return (index: i, kind: _Kind.end);
      }
    }
    return null;
  }

  @override
  bool get cursorHeld => _drag != null;

  @override
  MouseCursor cursorAt(Offset local) {
    final tool = _tool;
    final hit = tool == LaneTool.select ? _hit(local.dx) : null;
    return switch (hit?.kind) {
      _Kind.start || _Kind.end => SystemMouseCursors.resizeLeftRight,
      _Kind.move => SystemMouseCursors.grab,
      _ => tool == LaneTool.select ? SystemMouseCursors.basic : SystemMouseCursors.precise,
    };
  }

  void _onDown(PointerDownEvent e) {
    if (_drag != null || e.buttons != kPrimaryButton) return;
    final p = e.localPosition, q = c.laneQuarter(p.dx), pass = c.lanePass(p.dx);
    final doubleClick = _clicks.press(e.timeStamp, p);

    final tool = _tool;
    if (tool != LaneTool.select) {
      c.clearSelection();
      final draw = tool == LaneTool.draw;
      if (!draw && model.live) c.beginEdit();
      model.begin();
      _drag = _Drag(draw ? _Kind.draw : _Kind.erase, downAt: p, downQ: snapInLanes(c, q, pass: pass), pass: pass, from: model.spans);
      _dragEscape.start();
      return;
    }

    final hit = _hit(p.dx);
    if (hit == null) {
      c.clearSelection();
      _drag = _Drag(_Kind.scrub, downAt: p, downQ: q, pass: pass);
      _dragEscape.start();
      c.playback.scrub(c.viewport.seconds(p.dx));
      return;
    }
    c.clearSelection();
    model.select(hit.index);
    if (doubleClick) {
      model.open(hit.index);
      return;
    }
    if (model.live) c.beginEdit();
    model.begin();
    _drag = _Drag(hit.kind, downAt: p, downQ: q, pass: pass, index: hit.index, from: model.spans);
    _dragEscape.start();
    if (hit.kind == _Kind.move) showCursor(SystemMouseCursors.grabbing);
  }

  void _onMove(PointerMoveEvent e) {
    final drag = _drag;
    if (drag == null || !mounted) return;
    final p = e.localPosition;
    drag.moved |= (p - drag.downAt).distance >= dragStart;
    _moveAt(p);
    if (drag.moved || drag.kind == _Kind.scrub || drag.kind == _Kind.draw) {
      _autoScroll.update(p, Size(_width, SpanLane.height));
    }
  }

  void _moveAt(Offset p) {
    final drag = _drag;
    if (drag == null || !mounted) return;
    final q = c.laneQuarter(p.dx, pass: drag.pass);
    switch (drag.kind) {
      case _Kind.scrub:
        c.playback.scrub(c.viewport.seconds(p.dx));
      case _Kind.draw:
        // Up to the stretches either side, which it never overlaps, or over them when it paints.
        final edge = snapInLanes(c, q, pass: drag.pass);
        final room = model.paints ? (from: 0.0, to: _total) : _room(drag.from, drag.downQ + (edge < drag.downQ ? -1e-6 : 1e-6));
        _band.value = room == null
            ? null
            : (q0: math.max(math.min(drag.downQ, edge), room.from), q1: math.min(math.max(drag.downQ, edge), room.to), draw: true);
      case _Kind.erase:
        final edge = snapInLanes(c, q, pass: drag.pass);
        final band = (q0: math.min(drag.downQ, edge), q1: math.max(drag.downQ, edge), draw: false);
        _band.value = band;
        _erase(drag.from, band.q0, band.q1);
      case _Kind.move || _Kind.start || _Kind.end:
        if (!drag.moved) return;
        // Never into the stretches either side, unless it paints over them.
        final was = drag.from[drag.index!];
        final room = model.paints ? (from: 0.0, to: _total) : _room(drag.from, was.start, except: drag.index)!;
        final Span next = switch (drag.kind) {
          _Kind.start => (
              start: snapInLanes(c, was.start + q - drag.downQ, pass: drag.pass).clamp(room.from, math.max(room.from, was.end - _minLength)).toDouble(),
              end: was.end,
            ),
          _Kind.end => (
              start: was.start,
              end: snapInLanes(c, was.end + q - drag.downQ, pass: drag.pass).clamp(math.min(room.to, was.start + _minLength), room.to).toDouble(),
            ),
          _ => () {
              final length = was.end - was.start;
              final start =
                  snapInLanes(c, was.start + q - drag.downQ, pass: drag.pass).clamp(room.from, math.max(room.from, room.to - length)).toDouble();
              return (start: start, end: start + length);
            }(),
        };
        if (model.live) {
          model.update(drag.index!, next.start, next.end);
        } else {
          setState(() => _working = [...drag.from]..[drag.index!] = next);
        }
    }
  }

  void _onUp(PointerEvent e) {
    final drag = _drag;
    _drag = null;
    _dragEscape.stop();
    _autoScroll.stop();
    final band = mounted ? _band.value : null, working = _working;
    if (mounted) _band.value = null;
    if (drag == null) return;
    switch (drag.kind) {
      case _Kind.draw:
        // A click draws one beat (one bar zoomed out), the beat clicked (where the pointer went
        // down, not that place snapped: in a beat's second half the nearest edge is the next
        // beat's start), as far as there's room.
        final clicked = c.laneQuarter(drag.downAt.dx, pass: drag.pass);
        var (q0, q1) = band != null && band.q1 - band.q0 > 1e-9 ? (band.q0, band.q1) : _beatAt(clicked, drag.pass);
        if ((band == null || band.q1 - band.q0 <= 1e-9) && !model.paints) {
          final room = _room(drag.from, clicked);
          if (room != null) {
            (q0, q1) = (math.max(q0, room.from), math.min(q1, room.to));
            if (q1 - q0 > 1e-9) model.drawn(q0, q1);
          }
        } else if (q1 - q0 > 1e-9) {
          model.drawn(q0, q1);
        }
      case _Kind.erase:
        if (band == null || band.q1 - band.q0 <= 1e-9) {
          // A click erases the beat (bar) under it.
          final (q0, q1) = _beatAt(c.laneQuarter(drag.downAt.dx), drag.pass);
          _erase(drag.from, q0, q1);
        }
        _end(pieces: _pieces);
      case _Kind.move || _Kind.start || _Kind.end:
        final i = drag.index!;
        _end(moved: working == null ? null : (i, working[i]));
      case _Kind.scrub:
        c.playback.endScrub();
    }
    if (mounted) showCursor(cursorAt(e.localPosition)); // what is under the pointer now: an edge trimmed, its arrows
  }

  /// A gesture that changed stretches is over: one Undo step, live or not.
  void _end({(int, Span)? moved, List<({int from, double start, double end})>? pieces}) {
    _working = null;
    _pieces = null;
    if (model.live) return c.endEdit();
    if (moved case (final i, final s)) model.update(i, s.start, s.end);
    if (pieces != null) model.replaceAll(pieces);
    if (mounted) setState(() {});
  }

  /// [from] with [q0]–[q1] cut out of every stretch: covered ones go, others are trimmed or
  /// split in two, as erasing does to regions.
  void _erase(List<Span> from, double q0, double q1) {
    final pieces = [
      for (final (i, s) in from.indexed)
        if (s.end <= q0 || s.start >= q1)
          (from: i, start: s.start, end: s.end)
        else ...[
          if (s.start < q0 - _minLength / 2) (from: i, start: s.start, end: q0),
          if (s.end > q1 + _minLength / 2) (from: i, start: q1, end: s.end),
        ],
    ];
    if (model.live) return model.replaceAll(pieces);
    setState(() {
      _pieces = pieces;
      _working = [for (final p in pieces) (start: p.start, end: p.end)];
    });
  }

  /// The free stretch around [q] (leaving out stretch [except]); null inside one.
  ({double from, double to})? _room(List<Span> spans, double q, {int? except}) {
    final at = q.clamp(0.0, _total);
    var from = 0.0, to = _total;
    for (final (i, s) in spans.indexed) {
      if (i == except) continue;
      if (at >= s.start - 1e-9 && at < s.end - 1e-9) return null;
      if (s.end <= at + 1e-9) {
        from = math.max(from, s.end);
      } else {
        to = math.min(to, s.start);
      }
    }
    return (from: from, to: to);
  }

  /// The system took the pointer: nothing is drawn; what a drag changed so far stays, as one
  /// Undo step.
  void _onCancel(PointerCancelEvent e) {
    final drag = _drag;
    _drag = null;
    _dragEscape.stop();
    _autoScroll.stop();
    if (mounted) _band.value = null;
    switch (drag?.kind) {
      case _Kind.erase:
        _end(pieces: _pieces);
      case _Kind.move || _Kind.start || _Kind.end:
        final working = _working;
        _end(moved: working == null ? null : (drag!.index!, working[drag.index!]));
      case _Kind.scrub:
        c.playback.endScrub();
      case _Kind.draw || null:
        break;
    }
    if (mounted) showCursor(SystemMouseCursors.basic);
  }

  (double, double) _beatAt(double q, int pass) {
    final beat = beatInLanes(c, q, pass: pass);
    return (beat.start, beat.end);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      height: SpanLane.height,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: kLaneHeaderWidth, child: widget.header),
        Expanded(
          child: LayoutBuilder(builder: (context, constraints) {
            _width = constraints.maxWidth;
            return MouseRegion(
              cursor: laneCursor,
              onHover: cursorHover,
              onExit: cursorExit,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onDown,
                onPointerMove: _onMove,
                onPointerUp: _onUp,
                onPointerCancel: _onCancel,
                child: DecoratedBox(
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: colors.line))),
                  child: WithPlayhead(
                    controller: c,
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: _SpanLanePainter(this, colors, AppStyle.of(context).rounded, Listenable.merge([c, c.viewport, _band])),
                    ),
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

/// The stretches as regions, the way the instruments' are drawn: rounded where one starts or
/// ends, square where a warp cuts it; the selected one filled.
class _SpanLanePainter extends CustomPainter {
  _SpanLanePainter(this.s, this.colors, this.rounded, Listenable repaint) : super(repaint: repaint);
  final _SpanLaneState s;
  final AppColors colors;
  final bool rounded;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final c = s.c;
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.accentWash);
    paintBarGrid(canvas, size, c, colors);
    final selected = s.model.selected;
    final working = s._working != null;
    for (final (i, span) in s.spans.indexed) {
      final on = i == selected, own = working ? null : s.model.color(i);
      for (final (:x0, :x1, :ownStart, :ownEnd) in s.c.laneXs(span.start, span.end)) {
        if (x1 < 0 || x0 > size.width) continue;
        final round = Radius.circular(rounded ? 4 : 0);
        final rect = RRect.fromLTRBAndCorners(x0, 4, x1, size.height - 5,
            topLeft: ownStart ? round : Radius.zero,
            bottomLeft: ownStart ? round : Radius.zero,
            topRight: ownEnd ? round : Radius.zero,
            bottomRight: ownEnd ? round : Radius.zero);
        // In its own colour (a key's) the selected one is outlined, not filled.
        canvas.drawRRect(rect, Paint()..color = own ?? (on ? colors.accent : colors.surface));
        if (own == null || on) {
          canvas.drawRRect(
            own == null ? rect : rect.deflate(0.75),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = on ? 1.5 : 1
              ..color = on ? colors.accentStrong : colors.textMuted.withValues(alpha: 0.5),
          );
        }
        // A drag not yet put in shows the stretches only: which is which is the model's.
        final label = working ? null : s.model.label(i);
        if (label == null || x1 - x0 < 16) continue;
        // Whole points, so a scroll (which moves both ends) finds the same one.
        final text = s._label(label, (x1 - x0 - 12).floorToDouble(), own != null ? const Color(0xFFFFFFFF) : (on ? colors.surface : colors.text), colors);
        text.paint(canvas, Offset(x0 + 6, rect.center.dy - text.height / 2));
      }
    }
    final band = s._band.value;
    if (band != null) {
      final color = band.draw ? colors.accentStrong : colors.erase;
      for (final (:x0, :x1, ownStart: _, ownEnd: _) in s.c.laneXs(band.q0, band.q1)) {
        final rect = Rect.fromLTRB(x0, 1, x1, size.height - 2);
        canvas.drawRect(rect, Paint()..color = color.withValues(alpha: 0.08));
        canvas.drawRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = color.withValues(alpha: 0.6),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SpanLanePainter old) => true;
}
