/// The score editor's galley: the score engraved a few bars at a time ([EditChunk]) so an edit
/// engraves only its own bars again, the chunks set side by side with every staff at one height
/// ([EditGalley]), drawn, and asked what is where.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'curated_scene.dart' show engineResourceDirectory;
import 'display_list.dart';
import 'engraving.dart';
import 'score_editing.dart';
import 'search.dart';

/// Bars [from] to [to] (exclusive) engraved with the bars around them ([lead] before, [trail]
/// after: [EditableScore.chunk]), of which it draws its own: what starts in them, whole (a tie
/// or slur into the next bar, a text wider than its bar), and nothing that starts in the others.
/// Chunks side by side so draw everything once, as one engraving of the whole score would.
class EditChunk {
  EditChunk._(this.from, this.to, this.lead, this.trail, this.data, this.list, this.left, this.right);

  final int from, to;

  /// How many bars before [from] and after [to] were engraved with it.
  final int lead, trail;
  final EngravingData data;
  final ScoreDisplayList list;

  /// Each staff's top in the engraving, by its number: looked up at every paint.
  late final Map<int, double> staffTops = {
    for (final s in data.staves.reversed) s.n: s.top, // the first of a number wins
  };

  /// How many bars a chunk holds in a score of [staves] staves: fewer the more there are, as a
  /// key typed engraves its chunk again and Verovio takes as long as the notes are many (two
  /// bars of an orchestra, six of a piano).
  static int barsFor(int staves) => (24 ~/ math.max(1, staves)).clamp(2, 6);

  /// Engraves bars [from] to [to] of [score] (Verovio runs on an isolate).
  static Future<EditChunk> engrave(EditableScore score, int from, int to, {String? resourceDirectory}) async {
    final (:xml, :lead, :trail) = score.chunk(from, to);
    final data = await Engraver.engrave(xml, resourceDirectory: resourceDirectory ?? engineResourceDirectory());
    final list = ScoreDisplayList.build(data, const RenderStyle(paper: ui.Color(0x00000000)), indexSources: true);
    final bars = data.measures;
    double left;
    if (lead > 0 && lead < bars.length) {
      // From the barline before its first bar: a key, a time signature or a repeat's start
      // between that and the bar's first note is the bar's.
      left = bars[lead - 1].right;
    } else {
      // The score's first bars: from where the staff lines start (the names and the brace left
      // of them are the editor's own column).
      final l = list.staves.fold(double.infinity, (m, s) => math.min(m, s.inkLeft ?? double.infinity));
      left = l.isFinite ? l : 0.0;
    }
    final last = math.min(bars.length, lead + (to - from)) - 1;
    final right = last < 0 ? data.width : bars[last].right;
    return EditChunk._(from, to, lead, trail, data, list, left, right);
  }

  /// Where its own bars start and end in its engraving: the barline before the first (the staff
  /// lines' left, for the score's first bars) and the last's right one.
  final double left, right;
  double get width => right - left;

  /// The engraving of bar [m] (one of its own).
  MeasureLayout? measure(int m) => m < from || m >= to || m - from + lead >= data.measures.length ? null : data.measures[m - from + lead];

  /// Whether [item] is its own to draw: one that starts in its bars. A barline between two
  /// chunks is the later one's (its left edge is before the bar by half its width). What is
  /// drawn in pieces (an ending) is the chunk's its first piece is, whole: an ending's closing
  /// hook lies on its last barline as that barline does.
  bool owns(DisplayItem item) => _wholes[item] ?? _startsHere(item);

  bool _startsHere(DisplayItem item) {
    final x = item.bounds.left + data.staffSpace * _seam;
    return (lead == 0 || x >= left) && (trail == 0 || x < right);
  }

  late final Map<DisplayItem, bool> _wholes = () {
    final out = Map<DisplayItem, bool>.identity();
    for (final items in list.wholes.values) {
      final own = _startsHere(items.reduce((a, b) => a.bounds.left <= b.bounds.left ? a : b));
      for (final item in items) {
        out[item] = own;
      }
    }
    return out;
  }();

  /// How far before a bar's left barline what is drawn there is still the bar's, staff spaces.
  static const _seam = 0.5;

  /// How far right of [right] its own ink runs (a slur or hairpin into the bars after).
  late final double spill = () {
    var reach = 0.0;
    for (final layer in [...list.staves, list.barlines]) {
      for (final item in layer.itemsIn(right - data.staffSpace * 40, 1e12)) {
        if (owns(item)) reach = math.max(reach, item.bounds.right - right);
      }
    }
    return reach;
  }();

  /// How far left of [left] its own ink runs (accidentals, grace notes, or centred markings).
  late final double leftSpill = () {
    var reach = 0.0;
    for (final layer in [...list.staves, list.barlines]) {
      for (final item in layer.itemsIn(-1e12, left + data.staffSpace * 40)) {
        if (owns(item)) reach = math.max(reach, left - item.bounds.left);
      }
    }
    return reach;
  }();

  /// Cached ink overhang above the top staff and below the bottom staff, so rebuilding
  /// [EditGalley] as chunks finish engraving stays O(N) instead of rescanning every display list.
  late final double inkAboveFirst = list.staves.where((l) => l.info.n == 1).firstOrNull?.maxInk(left, right).above ?? 0.0;
  late final double inkBelowLast = () {
    final last = data.staves.length;
    return last == 0 ? 0.0 : (list.staves.where((l) => l.info.n == last).firstOrNull?.maxInk(left, right).below ?? 0.0);
  }();

  /// Each tagged element's outline per staff, in the chunk's units: of what it draws.
  late final Map<String, List<({int staff, ui.Rect rect})>> outlines = () {
    final out = <String, List<({int staff, ui.Rect rect})>>{};
    for (final MapEntry(key: source, value: items) in list.sourced.entries) {
      final byStaff = <int, ui.Rect>{};
      for (final (:staff, :item) in items) {
        if (!owns(item)) continue;
        byStaff[staff] = byStaff[staff]?.expandToInclude(item.bounds) ?? item.bounds;
      }
      if (byStaff.isNotEmpty) (out[_elementOf(source)] ??= []).addAll([for (final MapEntry(key: staff, value: rect) in byStaff.entries) (staff: staff, rect: rect)]);
    }
    return out;
  }();

  /// The element [source] is drawn for: a rehearsal mark is drawn as its direction's id and
  /// "-reh" (patched Verovio), and is its direction.
  static String _elementOf(String source) => source.endsWith(_reh) ? source.substring(0, source.length - _reh.length) : source;
  static const _reh = '-reh';

  /// What is drawn for [id]: its own items, and its rehearsal mark's.
  Iterable<({int staff, DisplayItem item})> _drawnFor(String id) => [...?list.sourced[id], ...?list.sourced['$id$_reh']];

  void dispose() => list.dispose();
}

/// The chunks side by side as one endless system (Dorico's galley view), in Verovio's units:
/// staff [n] (1-based in score order) at [staffTop] for all of them.
class EditGalley {
  /// [bars]: how many bars a chunk not engraved yet holds (its width is a guess).
  EditGalley(List<EditChunk?> chunks, {double margin = 0, int bars = 4}) : chunks = List.unmodifiable(chunks) {
    // Staves: each gap the most any chunk needs.
    final count = chunks.fold(0, (m, c) => math.max(m, c?.data.staves.length ?? 0));
    _staffCount = count;
    final tops = <int, double>{};
    var y = margin;
    double? spaceAbove;
    for (var n = 1; n <= count; n++) {
      var gap = 0.0, height = 0.0;
      for (final c in chunks) {
        if (c == null) continue;
        final staves = c.data.staves;
        final here = staves.where((s) => s.n == n).firstOrNull;
        if (here == null) continue;
        height = math.max(height, here.height);
        final above = n == 1 ? null : staves.where((s) => s.n == n - 1).firstOrNull;
        if (above != null) gap = math.max(gap, here.top - above.top);
        if (n == 1) {
          // Room above the top staff: as much ink as rises over it anywhere.
          spaceAbove = math.max(spaceAbove ?? 0, c.inkAboveFirst);
        }
      }
      if (n == 1) y += spaceAbove ?? 0;
      y += n == 1 ? 0 : gap;
      tops[n] = y;
      _heights[n] = height;
    }
    _tops.addAll(tops);
    // Room below the last staff.
    var below = 0.0;
    for (final c in chunks) {
      if (c != null && c.data.staves.length == count) below = math.max(below, c.inkBelowLast);
    }
    height = (tops[count] ?? margin) + (_heights[count] ?? 0) + below + margin;
    // Chunks: one after another; one not engraved yet is as wide as its bars at a guess.
    final space = staffSpace;
    var x = margin;
    for (final c in chunks) {
      _lefts.add(x);
      x += c?.width ?? bars * space * 14;
    }
    width = x + margin;
  }

  final List<EditChunk?> chunks;
  int _staffCount = 0;
  final _tops = <int, double>{}, _heights = <int, double>{};
  final _lefts = <double>[];
  late final double width;
  late final double height;

  /// Device units a staff space: the engraving's.
  double get staffSpace => chunks.firstWhere((c) => c != null, orElse: () => null)?.data.staffSpace ?? 90;

  double? staffTop(int n) => _tops[n];
  double staffHeight(int n) => _heights[n] ?? staffSpace * 4;

  /// Chunk [k]'s left edge in the galley.
  double chunkLeft(int k) => k >= 0 && k < _lefts.length ? _lefts[k] : 0.0;

  int _chunkAtX(double x) => _lefts.isEmpty ? 0 : math.max(0, lastAtOrBefore(_lefts.length, x, (k) => _lefts[k])); // they go left to right

  /// How far chunk [k]'s staff [n] moves to its place.
  ui.Offset _shift(int k, int n) {
    final c = chunks[k]!;
    return ui.Offset(_lefts[k] - c.left, (_tops[n] ?? 0) - (c.staffTops[n] ?? 0));
  }

  /// Which of [chunks] bar [m] is in, if it is engraved.
  int? _chunkIndexOf(int m) {
    if (m < 0) return null;
    // Where it is when every chunk holds as many bars as the first.
    final first = chunks.isEmpty ? null : chunks.first;
    if (first != null && first.from == 0 && first.to > 0 && m ~/ first.to < chunks.length) {
      final k = m ~/ first.to, c = chunks[k];
      if (c != null && m >= c.from && m < c.to) return k;
    }
    for (final (k, c) in chunks.indexed) {
      if (c != null && m >= c.from && m < c.to) return k;
    }
    return null;
  }

  /// Whether chunk [k] has anything to draw between [left] and [right] (galley units): its own
  /// bars, or what runs on from them either side.
  bool _inView(int k, double left, double right) {
    final c = chunks[k];
    return c != null && _lefts[k] - c.leftSpill <= right && _lefts[k] + c.width + c.spill >= left;
  }

  /// Draws what of it lies in [visible] (galley units), in [ink], and [selected] in [accent].
  void paint(ui.Canvas canvas, ui.Rect visible, {required ui.Color ink, Set<String> selected = const {}, ui.Color? accent}) {
    canvas.saveLayer(visible, ui.Paint()..colorFilter = ui.ColorFilter.mode(ink, ui.BlendMode.srcIn));
    final linePaint = ui.Paint()..color = const ui.Color(0xFF000000);
    for (var k = 0; k < chunks.length; k++) {
      if (!_inView(k, visible.left, visible.right)) continue;
      final c = chunks[k]!;
      final staffLayers = c.list.staves;
      for (var s = 0; s < staffLayers.length; s++) {
        final layer = staffLayers[s];
        final shift = _shift(k, layer.info.n);
        final top = layer.info.top + shift.dy;
        final bottom = top + layer.info.height;
        if (top - staffSpace * 20 > visible.bottom || bottom + staffSpace * 20 < visible.top) continue;
        canvas
          ..save()
          ..translate(shift.dx, shift.dy);
        final left = visible.left - shift.dx, right = visible.right - shift.dx;
        // The staff's lines over its own bars.
        final from = math.max(left - 10, c.left), to = math.min(right + 10, c.right);
        for (final line in layer.lines) {
          final a = math.max(line.left, from), b = math.min(line.right, to);
          if (a >= b) continue;
          linePaint.strokeWidth = line.thickness;
          canvas.drawLine(ui.Offset(a, line.y), ui.Offset(b, line.y), linePaint);
        }
        for (final item in layer.itemsIn(left, right)) {
          if (c.owns(item)) item.paint(canvas);
        }
        // The system's barlines, the stretch over this staff's lines.
        canvas.clipRect(ui.Rect.fromLTRB(left, layer.info.top - 0.5, right, layer.info.top + layer.info.height + 0.5));
        for (final item in c.list.barlines.itemsIn(left, right)) {
          if (c.owns(item)) item.paint(canvas);
        }
        canvas.restore();
        // Continuous connecting barlines between staves of a grand staff or bracketed group,
        // stretched to match the galley's unified inter-staff gap.
        if (s + 1 < staffLayers.length) {
          final next = staffLayers[s + 1];
          final chunkBottom = layer.info.top + layer.info.height;
          final chunkGap = next.info.top - chunkBottom;
          final nextGalleyTop = _tops[next.info.n];
          if (chunkGap > 0.5 && nextGalleyTop != null) {
            final galleyGap = nextGalleyTop - bottom;
            if (galleyGap > 0.5 && bottom <= visible.bottom && nextGalleyTop >= visible.top) {
              final bridging = [
                for (final item in c.list.barlines.itemsIn(left, right))
                  if (c.owns(item) && item.bounds.top < chunkBottom + 1 && item.bounds.bottom > next.info.top - 1) item,
              ];
              if (bridging.isNotEmpty) {
                canvas
                  ..save()
                  ..clipRect(ui.Rect.fromLTRB(visible.left, bottom - 0.5, visible.right, nextGalleyTop + 0.5))
                  ..translate(shift.dx, bottom)
                  ..scale(1.0, galleyGap / chunkGap)
                  ..translate(0, -chunkBottom);
                for (final item in bridging) {
                  item.paint(canvas);
                }
                canvas.restore();
              }
            }
          }
        }
      }
    }
    canvas.restore();
    if (accent != null) paintOnly(canvas, visible, selected, accent);
  }

  /// Draws what [ids] are, of what lies in [visible], in [color]: [by] from where it is (what a
  /// drag carries).
  void paintOnly(ui.Canvas canvas, ui.Rect visible, Set<String> ids, ui.Color color, {ui.Offset by = ui.Offset.zero}) {
    if (ids.isEmpty) return;
    canvas.saveLayer(visible, ui.Paint()..colorFilter = ui.ColorFilter.mode(color, ui.BlendMode.srcIn));
    canvas.translate(by.dx, by.dy);
    final left = visible.left - by.dx, right = visible.right - by.dx;
    final topCull = visible.top - by.dy - staffSpace * 20, bottomCull = visible.bottom - by.dy + staffSpace * 20;
    for (var k = 0; k < chunks.length; k++) {
      if (!_inView(k, left, right)) continue;
      final c = chunks[k]!;
      void paint(Iterable<({int staff, DisplayItem item})> drawn) {
        for (final (:staff, :item) in drawn) {
          if (!c.owns(item)) continue;
          final sTop = _tops[staff];
          if (sTop != null && (sTop > bottomCull || sTop + staffHeight(staff) < topCull)) continue;
          final shift = _shift(k, staff);
          canvas
            ..save()
            ..translate(shift.dx, shift.dy);
          item.paint(canvas);
          canvas.restore();
        }
      }

      // The fewer asked: each of [ids] in the chunk, or (every note of a symphony selected)
      // each thing the chunk draws in [ids]. One colour, so the order doesn't show.
      if (ids.length <= c.list.sourced.length) {
        for (final id in ids) {
          paint(c._drawnFor(id));
        }
      } else {
        for (final MapEntry(key: source, value: drawn) in c.list.sourced.entries) {
          if (ids.contains(EditChunk._elementOf(source))) paint(drawn);
        }
      }
    }
    canvas.restore();
  }

  /// The tagged element at [p] (galley units): the smallest outline around it, else the nearest
  /// within [pad] + [reach] staff spaces. Searches every chunk whose own ink (including spill)
  /// reaches [p], and scores outside hits by distance to the rect's nearest edge rather than its
  /// centre.
  String? hitTest(ui.Offset p, {double pad = 0.25, double reach = 0.75}) {
    String? best;
    double bestScore = double.infinity;
    final margin = staffSpace * (pad + reach);
    for (var j = 0; j < chunks.length; j++) {
      if (!_inView(j, p.dx - margin, p.dx + margin)) continue;
      for (final MapEntry(key: id, value: outlines) in chunks[j]!.outlines.entries) {
        for (final (:staff, :rect) in outlines) {
          final r = rect.shift(_shift(j, staff)).inflate(staffSpace * pad);
          if (!r.inflate(staffSpace * reach).contains(p)) continue;
          final inside = r.contains(p);
          final double distance;
          if (inside) {
            distance = 0.0;
          } else {
            final dx = p.dx < r.left ? r.left - p.dx : p.dx > r.right ? p.dx - r.right : 0.0;
            final dy = p.dy < r.top ? r.top - p.dy : p.dy > r.bottom ? p.dy - r.bottom : 0.0;
            distance = math.sqrt(dx * dx + dy * dy);
          }
          final score = inside ? r.width * r.height : 1e12 + distance;
          if (score < bestScore) {
            bestScore = score;
            best = id;
          }
        }
      }
    }
    return best;
  }

  /// The tagged elements drawn in [area] or across its edge (galley units).
  Set<String> idsIn(ui.Rect area) {
    final out = <String>{};
    for (var k = 0; k < chunks.length; k++) {
      if (!_inView(k, area.left, area.right)) continue;
      for (final MapEntry(key: id, value: outlines) in chunks[k]!.outlines.entries) {
        for (final (:staff, :rect) in outlines) {
          if (rect.shift(_shift(k, staff)).overlaps(area)) {
            out.add(id);
            break;
          }
        }
      }
    }
    return out;
  }

  /// Where [id] is drawn (the union over its staves), galley units.
  ui.Rect? boundsOf(String id) {
    ui.Rect? out;
    for (var k = 0; k < chunks.length; k++) {
      for (final (:staff, :rect) in chunks[k]?.outlines[id] ?? const <({int staff, ui.Rect rect})>[]) {
        final r = rect.shift(_shift(k, staff));
        out = out?.expandToInclude(r) ?? r;
      }
    }
    return out;
  }

  /// The staff nearest [y] (its number).
  int staffAtY(double y) {
    var best = 1;
    var bestDistance = double.infinity;
    for (var n = 1; n <= _staffCount; n++) {
      final top = _tops[n]!, bottom = top + staffHeight(n);
      final d = y < top ? top - y : y > bottom ? y - bottom : 0.0;
      if (d < bestDistance) {
        bestDistance = d;
        best = n;
      }
    }
    return best;
  }

  /// The bars drawn between [left] and [right] (galley units): the first and the one after
  /// the last, of those engraved.
  ({int from, int to})? barsIn(double left, double right) {
    int? from, to;
    for (var k = _chunkAtX(left); k < chunks.length && _lefts[k] <= right; k++) {
      final c = chunks[k];
      if (c == null) continue;
      from ??= c.from;
      to = c.to;
    }
    return from == null ? null : (from: from, to: to!);
  }

  /// The bar and the time in it nearest [x]: a note's start, or a bar's.
  ({int measure, Frac time})? timeAtX(double x) {
    final at = _barAtX(x);
    if (at == null) return null;
    final (:bar, :m, :local) = at;
    final points = _points(m);
    var best = points.first;
    for (final pt in points) {
      if (pt.time >= m.duration - 1e-9) continue;
      if ((pt.x - local).abs() < (best.x - local).abs()) best = pt;
    }
    return (measure: bar, time: _frac(best.time));
  }

  /// The bar at [x], its layout and where [x] is in it (in its chunk's drawing); null: none.
  ({int bar, MeasureLayout m, double local})? _barAtX(double x) {
    if (chunks.isEmpty) return null;
    final k = _chunkAtX(x);
    final c = chunks[k];
    if (c == null) return null;
    final local = x - _lefts[k] + c.left;
    for (var bar = c.from; bar < c.to; bar++) {
      final m = c.measure(bar);
      if (m == null) break;
      if (local >= m.right && bar < c.to - 1 && c.measure(bar + 1) != null) continue;
      return (bar: bar, m: m, local: local);
    }
    return null;
  }

  /// The bar at [x] and how far into it [x] is, in quarters: between the notes either side as
  /// [x] is between where they are drawn (where no note starts, as [timeAtX] can't say).
  ({int measure, double quarters})? timeNearX(double x) {
    final at = _barAtX(x);
    if (at == null) return null;
    final (:bar, :m, :local) = at;
    final points = _points(m);
    if (local <= points.first.x) return (measure: bar, quarters: points.first.time);
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      if (local > b.x) continue;
      return (measure: bar, quarters: b.x <= a.x ? a.time : a.time + (b.time - a.time) * (local - a.x) / (b.x - a.x));
    }
    return (measure: bar, quarters: m.duration);
  }

  /// Where in bar [m] time [t] is drawn: at a note starting then, else between its neighbours.
  double? xOf(int m, Frac t) {
    final k = _chunkIndexOf(m), c = k == null ? null : chunks[k], layout = c?.measure(m);
    if (c == null || layout == null) return null;
    final time = t.toDouble();
    final points = _points(layout);
    var x = points.last.x;
    for (var i = 0; i < points.length; i++) {
      if ((points[i].time - time).abs() < 1e-6) {
        x = points[i].x;
        break;
      }
      if (points[i].time > time && i > 0) {
        final a = points[i - 1], b = points[i];
        x = a.x + (b.x - a.x) * (time - a.time) / (b.time - a.time);
        break;
      }
    }
    return x - c.left + _lefts[k!];
  }

  /// A bar's left and right barlines, galley units.
  ({double left, double right})? barOf(int m) {
    final k = _chunkIndexOf(m), c = k == null ? null : chunks[k], layout = c?.measure(m);
    if (c == null || layout == null) return null;
    final shift = _lefts[k!] - c.left;
    return (left: layout.left + shift, right: layout.right + shift);
  }

  static List<({double time, double x})> _points(MeasureLayout m) {
    final points = <({double time, double x})>[];
    for (var i = 0; i < m.onsetTimes.length; i++) {
      points.add((time: m.onsetTimes[i], x: m.onsetXs[i]));
    }
    if (points.isEmpty || points.first.time > 1e-9) points.insert(0, (time: 0, x: points.isEmpty ? m.left + (m.right - m.left) * 0.15 : m.left + (points.first.x - m.left) * 0.5));
    points.add((time: m.duration, x: m.right));
    return points;
  }

  static Frac _frac(double quarters) => Frac((quarters * 3840).round(), 3840);
}
