import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart';

import '../app_colors.dart';
import '../app_icons.dart';
import '../editor_controller.dart';
import '../lanes_common.dart';
import '../span_lane.dart';
import '../ui_kit.dart';
import '../l10n/l10n.dart';

/// A lane of an extension's (a `lane` node of its connector), pinned under the bar ruler in
/// both tabs. The app draws it and takes the mouse, as it does for its own lanes; the
/// extension says what is in it (`items`) and what a gesture does (`add`, `move`, `erase`,
/// `open`, `remove`). Its name carries the extension's commands for it as buttons.
///
/// Markers: each item wherever its music sounds ([markerSpans]), from where it starts to
/// where the next does. Edited with the Instruments tab's tool (the Audio tab selects).
/// Select: click one to select it (Delete removes it), drag it to move where it starts, never
/// past those either side, double-click it to open it; a click before the first moves the
/// playhead. Draw: click for a new one from the beat there. Erase: click one. ⌥ swaps the
/// tools, as in the lanes; a start snaps to beats (bars zoomed out), ⌘ places freely.
class ExtensionLane extends StatefulWidget {
  ExtensionLane({required this.controller, required this.runtime, required this.node}) : super(key: ValueKey('lane ${runtime.id} ${node.id}'));
  final EditorController controller;
  final ExtensionRuntime runtime;
  final GraphNode node;

  static const height = SpanLane.height;

  @override
  State<ExtensionLane> createState() => _ExtensionLaneState();
}

class _Drag {
  _Drag({required this.index, required this.downAt, required this.downQ, required this.pass, required this.from});

  /// The item held; null: the playhead (a press where no item is).
  final int? index;
  final Offset downAt;
  final double downQ;
  final int pass;

  /// Where the item started.
  final double from;
  bool moved = false;
}

class _ExtensionLaneState extends State<ExtensionLane> with SingleTickerProviderStateMixin, LaneCursor<ExtensionLane> {
  EditorController get c => widget.controller;
  ExtensionRuntime get runtime => widget.runtime;
  String get lane => widget.node.id;
  ScoreTimeline get tl => c.timeline;
  List<LaneItem> get items => c.extensions.items(runtime, widget.node);

  /// The least two items are apart, in score quarters.
  double get _gap => switch (widget.node.props['gap']) { final num n when n > 0 => n.toDouble(), _ => 0.25 };

  _Drag? _drag;

  /// Where the Draw tool was pressed: a new item's start, the extension's once let go.
  double? _drawAt;
  final _clicks = DoubleClicks();
  double _width = 800;
  late final _autoScroll = EdgeAutoScroll(this, viewport: c.viewport, onStep: _moveAt);
  late final _dragEscape = DragEscape(_cancelDrag);

  void _cancelDrag() {
    _drawAt = null;
    final drag = _drag;
    if (drag == null) return;
    _drag = null;
    _autoScroll.stop();
    if (drag.index == null) {
      c.playback.endScrub();
    } else {
      c.cancelEdit();
    }
    if (mounted) showCursor(SystemMouseCursors.basic);
  }

  /// Labels as laid out in the lane, kept: playback repaints it every frame.
  final _labels = LabelCache(limit: 64);

  @override
  void dispose() {
    _dragEscape.stop();
    _autoScroll.dispose();
    if (_drag case final drag?) {
      _drag = null;
      scheduleMicrotask(drag.index == null ? c.playback.endScrub : c.endEdit);
    }
    _labels.clear();
    super.dispose();
  }

  /// The items in time, the last to the end of what plays.
  List<MarkerSpan> get _spans => c.extensions.spans(runtime, widget.node, end: math.max(tl.endSeconds, c.playback.duration));

  /// The tool a press uses: the Instruments tab's, ⌥ swapping as in the lanes; the Audio tab selects.
  LaneTool get _tool => (c.tab != BottomTab.audio ? c.lanes.tool : LaneTool.select).withAlt(HardwareKeyboard.instance.isAltPressed);

  /// The item sounding under [x] (an index into the items).
  int? _hit(double x) {
    final seconds = c.viewport.seconds(x);
    for (final s in _spans) {
      if (seconds >= s.start && seconds < s.end) return s.marker < 0 ? null : s.marker;
    }
    return null;
  }

  @override
  bool get cursorHeld => _drag?.index != null;

  @override
  MouseCursor cursorAt(Offset local) => switch (_tool) {
        LaneTool.select => _hit(local.dx) == null ? SystemMouseCursors.basic : SystemMouseCursors.grab,
        _ => SystemMouseCursors.precise,
      };

  void _onDown(PointerDownEvent e) {
    if (_drag != null || e.buttons != kPrimaryButton) return;
    final p = e.localPosition, pass = c.lanePass(p.dx), q = c.laneQuarter(p.dx);
    final doubleClick = _clicks.press(e.timeStamp, p);
    final hit = _hit(p.dx);
    c.clearSelection();
    switch (_tool) {
      case LaneTool.draw:
        // From the beat pressed in: the one it is under way in.
        _drawAt = isCommandPressed ? q : beatInLanes(c, q, pass: pass).start;
      case LaneTool.erase:
        if (hit != null) runtime.fire(lane, 'erase', args: [hit + 1]);
      case LaneTool.select:
        if (hit == null) {
          _drag = _Drag(index: null, downAt: p, downQ: q, pass: pass, from: 0);
          _dragEscape.start();
          c.playback.scrub(c.viewport.seconds(p.dx));
          return;
        }
        c.extensions.select(runtime.id, lane, hit);
        if (doubleClick) {
          runtime.fire(lane, 'open', args: [hit + 1]);
          return;
        }
        c.beginEdit();
        _drag = _Drag(index: hit, downAt: p, downQ: q, pass: pass, from: items[hit].at);
        _dragEscape.start();
        showCursor(SystemMouseCursors.grabbing);
    }
  }

  void _onMove(PointerMoveEvent e) {
    final drag = _drag;
    if (drag == null || !mounted) return;
    final p = e.localPosition;
    if (drag.index != null) drag.moved |= (p - drag.downAt).distance >= dragStart;
    _moveAt(p);
    if (drag.index == null || drag.moved) {
      _autoScroll.update(p, Size(_width, ExtensionLane.height));
    }
  }

  void _moveAt(Offset p) {
    final drag = _drag;
    if (drag == null || !mounted) return;
    final i = drag.index;
    if (i == null) return c.playback.scrub(c.viewport.seconds(p.dx));
    final items = this.items;
    if (!drag.moved || i >= items.length) return;
    // Never past the items either side: which is which stays.
    final apart = _gap;
    final lo = i == 0 ? 0.0 : items[i - 1].at + apart;
    final hi = (i + 1 < items.length ? items[i + 1].at : tl.measureStarts.last) - apart;
    if (hi < lo) return;
    final at = snapInLanes(c, drag.from + c.laneQuarter(p.dx, pass: drag.pass) - drag.downQ, pass: drag.pass).clamp(lo, hi).toDouble();
    if (at != items[i].at) runtime.fire(lane, 'move', args: [i + 1, at]);
  }

  void _onUp(PointerEvent e) {
    final drag = _drag, drawAt = _drawAt;
    _drag = null;
    _drawAt = null;
    _dragEscape.stop();
    _autoScroll.stop();
    if (drawAt != null && e is PointerUpEvent) runtime.fire(lane, 'add', args: [drawAt]);
    if (drag == null) return;
    if (drag.index == null) return c.playback.endScrub();
    c.endEdit();
    if (mounted) showCursor(e is PointerCancelEvent ? SystemMouseCursors.basic : cursorAt(e.localPosition));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      height: ExtensionLane.height,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: kLaneHeaderWidth, child: ExtensionLaneName(controller: c, runtime: runtime, node: widget.node)),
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
                onPointerCancel: _onUp,
                child: DecoratedBox(
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: colors.line))),
                  child: WithPlayhead(
                    controller: c,
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: _MarkersPainter(this, colors, AppStyle.of(context).rounded, Listenable.merge([c, c.viewport])),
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

String _text(Object? value) => value is String ? value : '';

/// An extension's lane's name, with the extension's commands for the lane as buttons.
class ExtensionLaneName extends StatefulWidget {
  const ExtensionLaneName({super.key, required this.controller, required this.runtime, required this.node});
  final EditorController controller;
  final ExtensionRuntime runtime;
  final GraphNode node;

  @override
  State<ExtensionLaneName> createState() => _ExtensionLaneNameState();
}

class _ExtensionLaneNameState extends State<ExtensionLaneName> {
  final _clicks = DoubleClicks();
  bool _primaryDown = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, runtime = widget.runtime, node = widget.node;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final commands = c.extensions.commands(runtime, lane: node.id).toList();
        final title = Text(runtime.translate(_text(node.props['title'])), style: const TextStyle(fontWeight: FontWeight.w500));
        // Double-click the name for everything in the lane (`details`).
        final details = runtime.wired(node.id, 'details');
        return LaneLabel(
          height: ExtensionLane.height,
          padding: EdgeInsets.zero,
          color: context.colors.accentWash,
          // Its buttons; a lane without any shows that it is pinned, as the app's own do.
          trailing: commands.isEmpty
              ? Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Tip(message: 'Pinned'.tr, child: Icon(AppIcon.pin.of(context), size: 13, color: context.colors.textMuted)),
                )
              : Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    for (final command in commands)
                      LaneButton(
                        icon: extensionIcon(command.props['icon']),
                        tooltip: runtime.translate(_text(command.props['title'])),
                        named: true,
                        onPressed: c.extensions.canRun(runtime, command) ? () => runtime.fire(command.id, 'run') : null,
                      ),
                  ]),
                ),
          child: details
              ? Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) => _primaryDown = e.buttons == kPrimaryButton,
                  onPointerCancel: (_) => _primaryDown = false,
                  onPointerUp: (e) {
                    final primary = _primaryDown;
                    _primaryDown = false;
                    if (primary && _clicks.press(e.timeStamp, e.position)) runtime.fire(node.id, 'details');
                  },
                  child: Container(
                    height: ExtensionLane.height,
                    padding: const EdgeInsets.only(left: 12),
                    alignment: Alignment.centerLeft,
                    child: title,
                  ),
                )
              : Padding(padding: const EdgeInsets.only(left: 12), child: title),
        );
      },
    );
  }
}

/// A lane of an extension's whose kind is spans: a [SpanLane] of the stretches its `items`
/// gives, each in its own colour when it names one, edited as an instrument's regions are.
/// The extension is told what a gesture did (`draw`, `begin`, `change`, `cut`, `open`) and
/// keeps the stretches; with `paint` on they go over each other, else each stops at the next.
class ExtensionSpanLane extends StatefulWidget {
  ExtensionSpanLane({required this.controller, required this.runtime, required this.node}) : super(key: ValueKey('lane ${runtime.id} ${node.id}'));
  final EditorController controller;
  final ExtensionRuntime runtime;
  final GraphNode node;

  @override
  State<ExtensionSpanLane> createState() => _ExtensionSpanLaneState();
}

class _ExtensionSpanLaneState extends State<ExtensionSpanLane> {
  late var _model = ExtensionSpans(widget.controller, widget.runtime, widget.node);

  @override
  void didUpdateWidget(ExtensionSpanLane old) {
    super.didUpdateWidget(old);
    // Run again from its files (its code was edited): the same lane of a new runtime.
    if (!identical(old.runtime, widget.runtime) || !identical(old.node, widget.node)) _model = ExtensionSpans(widget.controller, widget.runtime, widget.node);
  }

  @override
  Widget build(BuildContext context) => SpanLane(
        controller: widget.controller,
        model: _model,
        header: ExtensionLaneName(controller: widget.controller, runtime: widget.runtime, node: widget.node),
      );
}

/// What a [SpanLane] edits for an extension's spans lane: the stretches its `items` gives, and
/// its ports for what a gesture does.
class ExtensionSpans extends SpanLaneModel {
  ExtensionSpans(this.c, this.runtime, this.node);
  final EditorController c;
  final ExtensionRuntime runtime;
  final GraphNode node;

  String get _lane => node.id;
  List<LaneStretch> get _items => c.extensions.stretches(runtime, node);

  /// How many stretches a drag found: `change` is of those.
  int _before = 0;

  @override
  List<Span> get spans => [for (final s in _items) (start: s.start, end: s.end)];

  @override
  int? get selected => c.extensions.selectedIn(runtime.id, _lane);

  @override
  void select(int? index) => c.extensions.select(runtime.id, _lane, index);

  @override
  bool get live => node.props['live'] != false;

  @override
  bool get paints => node.props['paint'] == true;

  @override
  void begin() {
    _before = _items.length;
    runtime.fire(_lane, 'begin');
  }

  @override
  void update(int index, double start, double end) {
    if (index < _before) runtime.fire(_lane, 'change', args: [index + 1, start, end]);
  }

  @override
  void replaceAll(List<({int from, double start, double end})> pieces) => runtime.fire(_lane, 'cut', args: [
        LuaTable.list([for (final p in pieces) LuaTable.map({'of': p.from + 1, 'from': p.start, 'to': p.end})]),
      ]);

  @override
  void drawn(double start, double end) => runtime.fire(_lane, 'draw', args: [start, end]);

  @override
  void open(int index) => runtime.fire(_lane, 'open', args: [index + 1]);

  @override
  String? label(int index) => _items[index].label;

  @override
  InlineSpan labelSpan(String label, TextStyle style) => node.props['markup'] != true
      ? TextSpan(text: label, style: style)
      // Its *italic* and **bold** as a caption's are drawn.
      : TextSpan(style: style, children: [
          for (final run in captionRuns(label))
            TextSpan(
              text: run.text,
              style: TextStyle(fontStyle: run.italic ? FontStyle.italic : null, fontWeight: run.bold ? FontWeight.bold : null),
            ),
        ]);

  @override
  Color? color(int index) => _items[index].color;
}

/// The icon a connector names ([ExtensionApi.icons]); one it doesn't know is the extensions'.
AppIcon extensionIcon(Object? name) => _icons[name] ?? AppIcon.extensions;

/// The app's icon an extension names; null when it names none.
AppIcon? extensionIconOrNull(Object? name) => _icons[name];
final _icons = AppIcon.values.asNameMap();

/// The items as the lanes' regions are drawn, each rounded where it starts and square where
/// the next takes over; the selected one filled.
class _MarkersPainter extends CustomPainter {
  _MarkersPainter(this.s, this.colors, this.rounded, Listenable repaint) : super(repaint: repaint);
  final _ExtensionLaneState s;
  final AppColors colors;
  final bool rounded;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final c = s.c;
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.accentWash);
    paintBarGrid(canvas, size, c, colors);
    final selected = c.extensions.selectedIn(s.runtime.id, s.lane), items = s.items;
    final round = Radius.circular(rounded ? 4 : 0);
    for (final span in s._spans) {
      final x0 = c.viewport.x(span.start), x1 = c.viewport.x(span.end) - 1;
      if (x1 < 0 || x0 > size.width || span.marker < 0 || span.marker >= items.length) continue;
      final on = span.marker == selected;
      final rect = RRect.fromLTRBAndCorners(x0, 4, math.max(x0 + 2, x1), size.height - 5, topLeft: round, bottomLeft: round);
      canvas.drawRRect(rect, Paint()..color = on ? colors.accent : colors.surface);
      canvas.drawRRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = on ? 1.5 : 1
          ..color = on ? colors.accentStrong : colors.textMuted.withValues(alpha: 0.5),
      );
      if (x1 - x0 < 16) continue;
      // Kept in view while its item is: the name stays readable scrolled past its start.
      // Its width in whole steps then, so a scroll finds the same one laid out.
      final left = math.max(x0, 0.0), room = x1 - left - 12;
      final width = (x0 < 0 ? (room / 16).floorToDouble() * 16 : room.floorToDouble()).clamp(0.0, 400.0).toDouble();
      if (width < 8) continue;
      final text = s._labels.text(items[span.marker].label, TextStyle(fontSize: 11, color: on ? colors.surface : colors.text), maxWidth: width);
      text.paint(canvas, Offset(left + 6, rect.center.dy - text.height / 2));
    }
  }

  @override
  bool shouldRepaint(_MarkersPainter old) => true;
}
