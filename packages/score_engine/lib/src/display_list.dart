import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'engraving.dart';
import 'native/constants.dart';

/// One drawable thing from the engraving, in Verovio device units (y down).
sealed class DisplayItem {
  DisplayItem(this.bounds);
  final ui.Rect bounds;
  void paint(ui.Canvas canvas);
}

class ShapeItem extends DisplayItem {
  ShapeItem(this.path, super.bounds, {this.fill, this.stroke});
  final ui.Path path;
  final ui.Paint? fill;
  final ui.Paint? stroke;

  @override
  void paint(ui.Canvas canvas) {
    if (fill != null) canvas.drawPath(path, fill!);
    if (stroke != null) canvas.drawPath(path, stroke!);
  }
}

/// A SMuFL glyph or a run of text, laid out once as a paragraph.
class ParagraphItem extends DisplayItem {
  ParagraphItem(this.paragraph, this.offset, super.bounds, {this.sourceId});
  final ui.Paragraph paragraph;
  final ui.Offset offset;

  /// For editable text: the id of the MusicXML text it shows (see ScoreText).
  final String? sourceId;

  @override
  void paint(ui.Canvas canvas) => canvas.drawParagraph(paragraph, offset);
}

/// A glyph or run of text turned about its origin (arpeggio/glissando wiggles, rotated LilyPond text).
class RotatedGlyphItem extends DisplayItem {
  RotatedGlyphItem(this.paragraph, this.origin, this.radians, super.bounds, {this.dx = 0, this.sourceId});
  final ui.Paragraph paragraph;
  final ui.Offset origin;
  final double radians;
  final double dx;
  final String? sourceId;

  @override
  void paint(ui.Canvas canvas) {
    canvas
      ..save()
      ..translate(origin.dx, origin.dy)
      ..rotate(radians)
      ..drawParagraph(paragraph, ui.Offset(dx, -paragraph.alphabeticBaseline))
      ..restore();
  }
}

/// A picture a [PictureItem] draws a piece of (a PDF score's staff in one system), which may not
/// be ready yet: it is read when first asked for.
abstract class PictureSource {
  /// The picture, or null while it is being read (asking starts that).
  ui.Image? get image;
}

/// A piece [src] (pixels) of a [PictureSource]'s picture drawn into [dst] (device units), a
/// PDF score's bar of one staff; [bounds] is where its ink is.
class PictureItem extends DisplayItem {
  PictureItem(this.source, this.src, this.dst, super.bounds);
  final PictureSource source;
  final ui.Rect src, dst;

  static final _paint = ui.Paint()
    ..filterQuality = ui.FilterQuality.medium
    // Neighbouring bars meet on whole pixels: no seam where both would half cover one.
    ..isAntiAlias = false;

  /// Whether its picture isn't ready yet: drawn, it draws nothing.
  bool get pending => source.image == null;

  @override
  void paint(ui.Canvas canvas) {
    final image = source.image;
    if (image != null) canvas.drawImageRect(image, src, dst, _paint);
  }
}

/// A staff line, run on through every measure it continues into, in device units.
typedef StaffLine = ({double y, double left, double right, double thickness});

/// Everything drawn for one staff, bucketed by x so a tile only touches nearby items.
/// The staff lines are kept apart ([lines]): they are drawn each frame, so they start exactly
/// where the frozen zone's lines stop.
class StaffLayer {
  StaffLayer(this.info, this.items, {required double binWidth, this.lines = const [], this.reach = 0}) : _binWidth = binWidth {
    final maxX = items.fold<double>(0, (m, i) => math.max(m, i.bounds.right));
    final count = (maxX / binWidth).floor() + 1;
    _bins = List.generate(count, (_) => <int>[]);
    _binTop = List.filled(count, 0);
    _binBottom = List.filled(count, info.height);
    for (var i = 0; i < items.length; i++) {
      final b = items[i].bounds;
      final bin = math.max(0, (b.left / binWidth).floor());
      _bins[bin].add(i);
      _binTop[bin] = math.min(_binTop[bin], b.top - info.top);
      _binBottom[bin] = math.max(_binBottom[bin], b.bottom - info.top);
      _maxItemWidth = math.max(_maxItemWidth, b.width);
    }
  }

  final StaffInfo info;
  final List<DisplayItem> items;
  final List<StaffLine> lines;

  /// Room kept above the top line and below the bottom one as if ink were there, device units
  /// (a vertical spacer taller than its lines).
  final double reach;
  final double _binWidth;
  late final List<List<int>> _bins;
  late final List<double> _binTop, _binBottom; // ink extent per bin, relative to the top line
  double _maxItemWidth = 0;

  /// Where the staff's ink begins (its staff lines, which start before the first barline);
  /// null for an empty staff.
  late final double? inkLeft = items.isEmpty && lines.isEmpty
      ? null
      : math.min(items.fold<double>(double.infinity, (m, i) => math.min(m, i.bounds.left)),
          lines.fold<double>(double.infinity, (m, l) => math.min(m, l.left)));

  /// Whether a staff line runs anywhere in [left, right].
  bool hasLinesIn(double left, double right) => lines.any((l) => l.right >= left && l.left <= right);

  /// Items whose bounds may intersect [left, right].
  Iterable<DisplayItem> itemsIn(double left, double right) sync* {
    if (_bins.isEmpty) return;
    final first = math.max(0, ((left - _maxItemWidth) / _binWidth).floor());
    final last = math.min(_bins.length - 1, (right / _binWidth).floor());
    for (var bin = first; bin <= last; bin++) {
      for (final i in _bins[bin]) {
        final b = items[i].bounds;
        if (b.right >= left && b.left <= right) yield items[i];
      }
    }
  }

  /// How far ink reaches above the top line and below the bottom line anywhere in an x range,
  /// in device units. Used ahead of time by the spacing plan, never per frame.
  ({double above, double below}) maxInk(double left, double right) {
    var above = reach, below = reach;
    if (_bins.isEmpty) return (above: above, below: below);
    final first = math.max(0, ((left - _maxItemWidth) / _binWidth).floor());
    final last = math.min(_bins.length - 1, (right / _binWidth).floor());
    for (var bin = first; bin <= last; bin++) {
      above = math.max(above, -_binTop[bin]);
      below = math.max(below, _binBottom[bin] - info.height);
    }
    return (above: above, below: below);
  }
}

class RenderStyle {
  const RenderStyle({
    this.paper = const ui.Color(0xFFFFFFFF),
    this.ink = const ui.Color(0xFF14171A),
    this.pointer = const ui.Color(0xFF4DA8F0),
    this.staffSpace = 9,
    this.pointerFraction = 0.3,
    this.pointerWidth = 1.5,
    this.headerWidth = 132,
    this.musicFontFamily = 'packages/score_engine/Bravura',
    this.textFontFamily = 'packages/score_engine/Academico',
    this.labelFontSize = 13,
  });

  final ui.Color paper;
  final ui.Color ink;
  final ui.Color pointer;

  /// Logical pixels per staff space. 8–10 reads like a printed full score.
  final double staffSpace;

  /// Fixed pointer position as a fraction of the frame width.
  final double pointerFraction;
  final double pointerWidth;

  /// Width of the sticky header holding instrument names.
  final double headerWidth;
  final String musicFontFamily;
  final String textFontFamily;
  final double labelFontSize;

  /// What music glyphs a font lacks are drawn with (Verovio placed them with its metrics).
  static const musicFontFallback = ['packages/score_engine/Bravura'];

  /// [text] in the music font at [size] in [ink], laid out [width] wide; the caller keeps it.
  ui.Paragraph musicParagraph(String text, double size, {required double width}) =>
      (ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: musicFontFamily, fontSize: size))
            ..pushStyle(ui.TextStyle(color: ink, fontFamily: musicFontFamily, fontFamilyFallback: musicFontFallback, fontSize: size))
            ..addText(text))
          .build()
        ..layout(ui.ParagraphConstraints(width: width));

  RenderStyle copyWith({ui.Color? paper, double? staffSpace, String? musicFontFamily, String? textFontFamily}) => RenderStyle(
        paper: paper ?? this.paper,
        ink: ink,
        pointer: pointer,
        staffSpace: staffSpace ?? this.staffSpace,
        pointerFraction: pointerFraction,
        pointerWidth: pointerWidth,
        headerWidth: headerWidth,
        musicFontFamily: musicFontFamily ?? this.musicFontFamily,
        textFontFamily: textFontFamily ?? this.textFontFamily,
        labelFontSize: labelFontSize,
      );
}

/// The engraving converted to drawable items, one layer per staff.
class ScoreDisplayList {
  ScoreDisplayList._(this.data, this.staves, this.barlines, this.apart, [this.sourced = const {}, this.wholes = const {}]) : strokes = null;

  /// Staves drawn from what isn't an engraving (a PDF score's parts): [strokes], the barlines
  /// that run on between the staves of a section, as each barline's centre and width.
  /// [apart]: marks of texts that aren't drawn here, for where they are.
  ScoreDisplayList.of(this.data, this.staves, {List<({double x, double width})> this.strokes = const [], this.apart = const []})
      : barlines = StaffLayer(const StaffInfo(n: 0, top: 0, height: 0, lines: 0), const [], binWidth: data.staffSpace * 16),
        sourced = const {},
        wholes = const {};

  /// The barlines between staves when they aren't [barlines]' (see [ScoreDisplayList.of]).
  final List<({double x, double width})>? strokes;

  final EngravingData data;
  final List<StaffLayer> staves;

  /// System barlines; each staff draws the slice that crosses its own lines.
  final StaffLayer barlines;

  /// The texts [build] was asked to set apart (by source id), each as drawn on one staff,
  /// left to right: not in any staff's layer. [baseline]: its first text's (a box's height is
  /// the music font's line, far taller than its ink).
  final List<({String id, List<DisplayItem> items, ui.Rect bounds, double baseline})> apart;

  /// With [build]'s `indexSources`: the items drawn for each element the score editor tagged (by
  /// id, `cxe…`), each with its staff. They are in the staves' layers too.
  final Map<String, List<({int staff, DisplayItem item})>> sourced;

  /// With [build]'s `indexSources`: the items drawn for each element the editor has no id for but
  /// that is drawn in pieces (an ending: its hooks, line and number), by Verovio's id: a chunk of
  /// the editor draws them all or none. They are in the staves' layers too.
  final Map<String, List<DisplayItem>> wholes;

  /// Releases the laid-out text and glyphs (glyphs are shared between items).
  void dispose() {
    final paragraphs = <ui.Paragraph>{
      for (final items in [...staves.map((s) => s.items), barlines.items, ...apart.map((a) => a.items)])
        for (final item in items)
          if (item case ParagraphItem(:final paragraph) || RotatedGlyphItem(:final paragraph)) paragraph,
    };
    for (final paragraph in paragraphs) {
      paragraph.dispose();
    }
  }

  /// [withoutKeySignatures]: staff numbers (unpitched percussion) whose key signatures are
  /// dropped: Verovio draws a key change on every staff of the system, percussion included.
  /// [hiddenCommands]: recorded commands to leave out (the opening clefs and keys, which the
  /// frozen zone shows instead). [apart]: texts kept out of the staves ([ScoreDisplayList.apart]),
  /// source id → the id they are kept by (a copy of a text drawn by the same).
  /// [spacers]: staff numbers of vertical spacers, each with its height in staff spaces and
  /// whether its lines are drawn: with them, room kept about the lines to that height (at
  /// least theirs); without, nothing drawn, a staff that tall about the lines' middle.
  static ScoreDisplayList build(EngravingData data, RenderStyle style,
      {Set<int> withoutKeySignatures = const {},
      Set<int> hiddenCommands = const {},
      Map<String, String> apart = const {},
      Map<int, ({double height, bool lines})> spacers = const {},
      bool indexSources = false}) {
    final builder = _ItemBuilder(data, style);
    final sourced = <String, List<({int staff, DisplayItem item})>>{};
    final wholes = <String, List<DisplayItem>>{};
    final byStaff = <int, List<DisplayItem>>{};
    final barlineItems = <DisplayItem>[];
    final lines = <int, List<StaffLine>>{};
    final barLineClass = data.classNames.indexOf('barLine');
    final staffClass = data.classNames.indexOf('staff');
    final staffInfo = {for (final info in data.staves) info.n: info};
    final keyClasses = {
      for (final (i, name) in data.classNames.indexed)
        if (name == 'keySig' || name == 'keyAccid') i,
    };
    final apartSources = {
      for (final (i, id) in data.sourceIds.indexed)
        i: ?apart[id],
    };
    final apartItems = <String, ({int staff, List<DisplayItem> items})>{};
    for (var i = 0; i < data.commandCount; i++) {
      if (hiddenCommands.contains(i)) continue;
      final staff = data.commandInts[i * Cmd.words + Cmd.staff];
      final isBarline = data.commandInts[i * Cmd.words + Cmd.classIndex] == barLineClass;
      if (staff == 0 && !isBarline) continue; // brackets, system labels: the header replaces them
      if (withoutKeySignatures.contains(staff) && keyClasses.contains(data.commandInts[i * Cmd.words + Cmd.classIndex])) {
        continue;
      }
      if (data.commandInts[i * Cmd.words + Cmd.classIndex] == staffClass) {
        final line = _staffLine(data, i, staffInfo[staff]);
        if (line != null) {
          lines.putIfAbsent(staff, () => []).add(line);
          continue;
        }
      }
      final source = data.commandInts[i * Cmd.words + Cmd.source];
      if (apartSources[source] case final id?) {
        // One staff's drawing of it: a pair's shared staff draws its player's again.
        final kept = apartItems.putIfAbsent(id, () => (staff: staff, items: []));
        if (kept.staff == staff) {
          if (builder.item(i) case final item?) kept.items.add(item);
        }
        continue;
      }
      final item = builder.item(i);
      if (item == null) continue;
      (staff == 0 ? barlineItems : byStaff.putIfAbsent(staff, () => [])).add(item);
      if (indexSources && source >= 0 && source < data.sourceIds.length) {
        final id = data.sourceIds[source];
        if (id.startsWith('cxe')) {
          sourced.putIfAbsent(id, () => []).add((staff: staff, item: item));
        } else {
          wholes.putIfAbsent(id, () => []).add(item);
        }
      }
    }
    final binWidth = data.staffSpace * 16;
    return ScoreDisplayList._(
      data,
      [
        for (final info in data.staves)
          switch (spacers[info.n]) {
            null => StaffLayer(info, byStaff[info.n] ?? [], binWidth: binWidth, lines: _joined(lines[info.n] ?? const [])),
            (:final height, lines: true) => StaffLayer(info, byStaff[info.n] ?? [],
                binWidth: binWidth,
                lines: _joined(lines[info.n] ?? const []),
                reach: math.max(0.0, height * data.staffSpace - info.height) / 2),
            (:final height, lines: false) => StaffLayer(
                StaffInfo(
                    n: info.n,
                    top: info.top + (info.height - height * data.staffSpace) / 2,
                    height: height * data.staffSpace,
                    lines: 0),
                const [],
                binWidth: binWidth),
          }
      ],
      StaffLayer(const StaffInfo(n: 0, top: 0, height: 0, lines: 0), barlineItems, binWidth: binWidth),
      [
        for (final MapEntry(key: id, value: (:items, staff: _)) in apartItems.entries)
          if (items.isNotEmpty)
            (
              id: id,
              items: items,
              bounds: items.map((i) => i.bounds).reduce((a, b) => a.expandToInclude(b)),
              baseline: switch (items.whereType<ParagraphItem>().firstOrNull) {
                final p? => p.offset.dy + p.paragraph.alphabeticBaseline,
                null => items.first.bounds.bottom,
              },
            ),
      ]..sort((a, b) => a.bounds.left.compareTo(b.bounds.left)),
      sourced,
      wholes,
    );
  }

  /// Command [i] as a staff line: a plain horizontal stroke within the staff (a ledger line,
  /// drawn as 'staff' too, lies outside it); null for anything else.
  static StaffLine? _staffLine(EngravingData data, int i, StaffInfo? staff) {
    final ints = data.commandInts, floats = data.commandFloats, base = i * Cmd.words;
    if (staff == null ||
        ints[base + Cmd.kind] != VBKind.path ||
        ints[base + Cmd.count] != 2 ||
        ints[base + Cmd.flags] != VBFlag.stroke ||
        floats[base + Cmd.dash] > 0) {
      return null;
    }
    final e = ints[base + Cmd.start];
    if (data.pathInts[e * 7] != VBPathOp.move || data.pathInts[(e + 1) * 7] != VBPathOp.line) return null;
    final f = data.pathFloats;
    final x0 = f[e * 7 + 1], y0 = f[e * 7 + 2], x1 = f[(e + 1) * 7 + 1], y1 = f[(e + 1) * 7 + 2];
    final slack = data.staffSpace / 4;
    if (y0 != y1 || y0 < staff.top - slack || y0 > staff.top + staff.height + slack) return null;
    return (y: y0, left: math.min(x0, x1), right: math.max(x0, x1), thickness: floats[base + Cmd.strokeWidth]);
  }

  /// Each measure's lines joined into one run while they meet, so no seam shows between them.
  static List<StaffLine> _joined(List<StaffLine> lines) {
    final sorted = [...lines]..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.left.compareTo(b.left));
    final out = <StaffLine>[];
    for (final line in sorted) {
      final last = out.lastOrNull;
      if (last != null && last.y == line.y && last.thickness == line.thickness && line.left <= last.right + 0.5) {
        out.last = (y: last.y, left: last.left, right: math.max(last.right, line.right), thickness: last.thickness);
      } else {
        out.add(line);
      }
    }
    return out;
  }
}

class _ItemBuilder {
  _ItemBuilder(this.d, this.style);
  final EngravingData d;
  final RenderStyle style;
  final _glyphs = <(int, double), ui.Paragraph>{};

  DisplayItem? item(int index) {
    final base = index * Cmd.words;
    return switch (d.commandInts[base + Cmd.kind]) {
      VBKind.path => _shape(base),
      VBKind.glyph => _glyph(base),
      VBKind.text when d.commandInts[base + Cmd.flags] & VBFlag.newTextBlock != 0 => _textBlock(index),
      _ => null, // text runs continuing a block are merged into it
    };
  }

  DisplayItem _shape(int base) {
    final ints = d.commandInts, floats = d.commandFloats;
    final path = ui.Path();
    final start = ints[base + Cmd.start], count = ints[base + Cmd.count];
    for (var e = start; e < start + count; e++) {
      final p = e * 7 + 1;
      final f = d.pathFloats;
      switch (d.pathInts[e * 7]) {
        case VBPathOp.move:
          path.moveTo(f[p], f[p + 1]);
        case VBPathOp.line:
          path.lineTo(f[p], f[p + 1]);
        case VBPathOp.quad:
          path.quadraticBezierTo(f[p], f[p + 1], f[p + 2], f[p + 3]);
        case VBPathOp.cubic:
          path.cubicTo(f[p], f[p + 1], f[p + 2], f[p + 3], f[p + 4], f[p + 5]);
        case VBPathOp.close:
          path.close();
        case VBPathOp.ellipse:
          path.addOval(ui.Rect.fromLTWH(f[p], f[p + 1], f[p + 2], f[p + 3]));
      }
    }
    final flags = ints[base + Cmd.flags];
    final width = floats[base + Cmd.strokeWidth];
    final dash = floats[base + Cmd.dash], gap = floats[base + Cmd.gap];
    final stroked = flags & VBFlag.stroke != 0 ? (dash > 0 ? _dashed(path, dash, gap) : path) : null;
    final shapePath = stroked != null && flags & VBFlag.fill == 0 ? stroked : path;
    final fade = floats[base + Cmd.fade];
    final isPaper = flags & VBFlag.paper != 0;
    final clearPaper = isPaper && style.paper.a == 0;
    final ink = isPaper
        ? style.paper
        : fade > 0
            ? style.ink.withValues(alpha: style.ink.a * (1 - fade.clamp(0.0, 1.0)))
            : style.ink;
    ui.Paint paintOf({bool isStroke = false}) {
      final p = ui.Paint()..color = ink;
      if (clearPaper) p.blendMode = ui.BlendMode.clear;
      if (isStroke) {
        p
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = flags & VBFlag.roundCap != 0
              ? ui.StrokeCap.round
              : (flags & VBFlag.squareCap != 0 ? ui.StrokeCap.square : ui.StrokeCap.butt)
          ..strokeJoin = flags & VBFlag.roundJoin != 0
              ? ui.StrokeJoin.round
              : (flags & VBFlag.bevelJoin != 0 ? ui.StrokeJoin.bevel : ui.StrokeJoin.miter);
      }
      return p;
    }
    return ShapeItem(
      shapePath,
      path.getBounds().inflate(width),
      fill: flags & VBFlag.fill != 0 ? paintOf() : null,
      stroke: stroked == null ? null : paintOf(isStroke: true),
    );
  }

  static ui.Path _dashed(ui.Path source, double dash, double gap) {
    final out = ui.Path();
    for (final metric in source.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += dash + gap) {
        out.addPath(metric.extractPath(d, math.min(d + dash, metric.length)), ui.Offset.zero);
      }
    }
    return out;
  }

  DisplayItem _glyph(int base) {
    final floats = d.commandFloats;
    final codepoint = d.commandInts[base + Cmd.codepoint];
    final size = floats[base + Cmd.size].toDouble();
    final paragraph =
        _glyphs.putIfAbsent((codepoint, size), () => style.musicParagraph(String.fromCharCode(codepoint), size, width: size * 8));
    final origin = ui.Offset(floats[base + Cmd.x], floats[base + Cmd.y]);
    final b = base + Cmd.bounds;
    final bounds = ui.Rect.fromLTWH(floats[b], floats[b + 1], floats[b + 2], floats[b + 3]);
    final rotation = floats[base + Cmd.rotation];
    if (rotation != 0) return RotatedGlyphItem(paragraph, origin, rotation * math.pi / 180, bounds);
    return ParagraphItem(paragraph, origin.translate(0, -paragraph.alphabeticBaseline), bounds);
  }

  /// Joins consecutive text runs of one positioned block into one paragraph. One drawn wider
  /// than it was spaced ([Cmd.fitWidth]: LilyPond's, measured in another font) is set closer,
  /// by a tenth of an em at most between characters.
  DisplayItem _textBlock(int index) {
    final ints = d.commandInts, floats = d.commandFloats;
    final base = index * Cmd.words;
    var end = index + 1;
    while (end < d.commandCount &&
        ints[end * Cmd.words + Cmd.kind] == VBKind.text &&
        ints[end * Cmd.words + Cmd.flags] & VBFlag.newTextBlock == 0) {
      end++;
    }
    final runs = [
      for (var b = index * Cmd.words; b < end * Cmd.words; b += Cmd.words)
        utf8.decode(d.text.sublist(ints[b + Cmd.start], ints[b + Cmd.start] + ints[b + Cmd.count]), allowMalformed: true),
    ];

    (String, List<String>?) fontFor(int b) {
      final flags = ints[b + Cmd.flags];
      if (flags & VBFlag.smuflText != 0) return (style.musicFontFamily, RenderStyle.musicFontFallback);
      final fi = ints[b + Cmd.fontIndex];
      if (fi > 0 && fi < d.fontNames.length) {
        final name = d.fontNames[fi];
        return switch (name.toLowerCase()) {
          'sans-serif' || 'sans' => ('sans-serif', const ['SF Pro Text', 'Helvetica Neue', 'Segoe UI', 'sans-serif']),
          'monospace' || 'typewriter' => ('Menlo', const ['Consolas', 'monospace']),
          'serif' || '' => (style.textFontFamily, null),
          _ => (name, [style.textFontFamily]),
        };
      }
      return (style.textFontFamily, null);
    }

    (ui.Paragraph, double) layOut({double closer = 0}) {
      final (defaultFamily, _) = fontFor(base);
      final builder = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: defaultFamily));
      var spacing = 0.0;
      for (final (n, text) in runs.indexed) {
        final b = (index + n) * Cmd.words;
        final flags = ints[b + Cmd.flags];
        final (family, fallback) = fontFor(b);
        builder
          ..pushStyle(ui.TextStyle(
            color: style.ink,
            fontFamily: family,
            fontFamilyFallback: fallback,
            fontSize: floats[b + Cmd.size],
            fontStyle: flags & VBFlag.italic != 0 ? ui.FontStyle.italic : ui.FontStyle.normal,
            fontWeight: flags & VBFlag.bold != 0 ? ui.FontWeight.bold : ui.FontWeight.normal,
            letterSpacing: spacing = floats[b + Cmd.letterSpacing] - closer,
          ))
          ..addText(text)
          ..pop();
      }
      final paragraph = builder.build()..layout(const ui.ParagraphConstraints(width: double.maxFinite));
      // Flutter spaces the last character too; Verovio only between them.
      return (paragraph, paragraph.maxIntrinsicWidth - spacing);
    }

    var (paragraph, width) = layOut();
    final fit = floats[base + Cmd.fitWidth];
    final gaps = runs.fold(0, (n, run) => n + run.runes.length) - 1;
    if (fit > 0 && width > fit && gaps > 0) {
      (paragraph, width) = layOut(closer: math.min((width - fit) / gaps, floats[base + Cmd.size] / 10));
    }
    final ox = floats[base + Cmd.x].toDouble(), oy = floats[base + Cmd.y].toDouble();
    final alignment = ints[base + Cmd.alignment];
    final dx = alignment == 1 ? -width / 2 : (alignment == 2 ? -width : 0.0);
    final source = ints[base + Cmd.source];
    final sourceId = source >= 0 && source < d.sourceIds.length ? d.sourceIds[source] : null;
    final rotation = floats[base + Cmd.textRotation];
    if (rotation != 0) {
      final rad = rotation * math.pi / 180, cos = math.cos(rad), sin = math.sin(rad);
      final topOff = -paragraph.alphabeticBaseline, botOff = paragraph.height - paragraph.alphabeticBaseline;
      final xs = <double>[], ys = <double>[];
      for (final (lx, ly) in [(dx, topOff), (dx + width, topOff), (dx, botOff), (dx + width, botOff)]) {
        xs.add(ox + lx * cos - ly * sin);
        ys.add(oy + lx * sin + ly * cos);
      }
      final bounds = ui.Rect.fromLTRB(xs.reduce(math.min), ys.reduce(math.min), xs.reduce(math.max), ys.reduce(math.max));
      return RotatedGlyphItem(paragraph, ui.Offset(ox, oy), rad, bounds, dx: dx, sourceId: sourceId);
    }
    final x = ox + dx;
    final top = oy - paragraph.alphabeticBaseline;
    return ParagraphItem(paragraph, ui.Offset(x, top), ui.Rect.fromLTWH(x, top, width, paragraph.height), sourceId: sourceId);
  }
}
