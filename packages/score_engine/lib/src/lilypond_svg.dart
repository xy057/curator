import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:xml/xml_events.dart';

import 'native/constants.dart';

/// One thing LilyPond drew, in device units (y down): a path, filled and or stroked, or a run of
/// text at its baseline.
sealed class LilyShape {
  const LilyShape();

  /// Where its ink is (a text's, roughly: from its size).
  ui.Rect get bounds;
}

/// A path: its elements as the engraving records them, an op ([VBPathOp]) and six numbers each,
/// in absolute device units.
class LilyPath extends LilyShape {
  LilyPath(this.ops, this.points,
      {required this.fill, required this.stroke, this.width = 0, this.flags = 0, this.dash = 0, this.gap = 0, this.rect = false, this.paper = false});

  final List<int> ops;

  /// Six numbers an op (unused ones 0).
  final List<double> points;
  final bool fill, stroke;

  /// The stroke's width, and its caps and joins ([VBFlag]).
  final double width;
  final int flags;
  final double dash, gap;

  /// Whether it was a rectangle (`<rect>`): a barline's or a stem's, never a glyph's.
  final bool rect;

  /// Whether it paints the paper colour (`whiteout = ##t`): masks ink behind it rather than drawing ink.
  final bool paper;

  @override
  late final ui.Rect bounds = () {
    var l = double.infinity, t = double.infinity, r = -double.infinity, b = -double.infinity;
    for (var i = 0; i < ops.length; i++) {
      final n = switch (ops[i]) { VBPathOp.move || VBPathOp.line => 1, VBPathOp.quad => 2, VBPathOp.cubic => 3, _ => 0 };
      for (var k = 0; k < n; k++) {
        final x = points[i * 6 + k * 2], y = points[i * 6 + k * 2 + 1];
        l = math.min(l, x);
        r = math.max(r, x);
        t = math.min(t, y);
        b = math.max(b, y);
      }
    }
    if (l > r) return ui.Rect.zero;
    final half = stroke ? width / 2 : 0.0;
    return ui.Rect.fromLTRB(l - half, t - half, r + half, b + half);
  }();

  /// A horizontal line from (x0, y) to (x1, y): a staff line.
  bool get isHorizontalLine =>
      ops.length == 2 && ops[0] == VBPathOp.move && ops[1] == VBPathOp.line && points[1] == points[7] && stroke && !fill;
}

/// A run of text, its baseline's start at [x], [y] ([anchor]: 0 there, 1 centred on it, 2 ending
/// there), turned [rotation] degrees clockwise about ([x], [y]).
class LilyText extends LilyShape {
  LilyText(this.text, this.x, this.y, this.size,
      {this.italic = false, this.bold = false, this.anchor = 0, this.family = '', this.rotation = 0});

  final String text;
  final double x, y, size;
  final bool italic, bold;
  final int anchor;
  final String family;
  final double rotation;

  static bool _isWide(int r) =>
      (r >= 0x2E80 && r <= 0x9FFF) ||
      (r >= 0xAC00 && r <= 0xD7AF) ||
      (r >= 0xF900 && r <= 0xFAFF) ||
      (r >= 0xFE10 && r <= 0xFE6F) ||
      (r >= 0xFF00 && r <= 0xFF60) ||
      (r >= 0xFFE0 && r <= 0xFFE6) ||
      r >= 0x20000;

  @override
  late final ui.Rect bounds = () {
    // A guess (the text isn't laid out here): half an em a Latin character, a full em a CJK/wide one.
    var ems = 0.0;
    for (final r in text.runes) {
      ems += _isWide(r) ? 1.0 : 0.5;
    }
    final width = ems * size;
    final dx = -width * anchor / 2;
    if (rotation == 0) return ui.Rect.fromLTRB(x + dx, y - size * 0.75, x + dx + width, y + size * 0.25);
    final rad = rotation * math.pi / 180, cos = math.cos(rad), sin = math.sin(rad);
    var l = double.infinity, t = double.infinity, r = -double.infinity, b = -double.infinity;
    for (final (lx, ly) in [(dx, -size * 0.75), (dx + width, -size * 0.75), (dx, size * 0.25), (dx + width, size * 0.25)]) {
      final px = x + lx * cos - ly * sin, py = y + lx * sin + ly * cos;
      l = math.min(l, px);
      r = math.max(r, px);
      t = math.min(t, py);
      b = math.max(b, py);
    }
    return ui.Rect.fromLTRB(l, t, r, b);
  }();
}

/// What a tagged group of LilyPond's SVG drew: the graphical object (grob) [id] of kind [kind]
/// on line [line] (a staff's or lyrics' context, -1 for the score's or a group's), and where in
/// the source it came from ([file], [sourceLine], [column]; null when it says nothing).
class LilyGroup {
  LilyGroup(this.id, this.kind, this.line);
  final int id;
  final String kind;
  final int line;
  final shapes = <LilyShape>[];
  String? file;
  int? sourceLine, column;

  int _boundsCount = -1;
  ui.Rect _bounds = ui.Rect.zero;

  ui.Rect get bounds {
    if (_boundsCount == shapes.length) return _bounds;
    _boundsCount = shapes.length;
    return _bounds = shapes.isEmpty ? ui.Rect.zero : shapes.map((s) => s.bounds).reduce((a, b) => a.expandToInclude(b));
  }
}

/// A 2D affine transform: (x, y) → (a x + c y + e, b x + d y + f).
class _Matrix {
  const _Matrix(this.a, this.b, this.c, this.d, this.e, this.f);
  const _Matrix.scale(double s) : this(s, 0, 0, s, 0, 0);
  final double a, b, c, d, e, f;

  _Matrix times(_Matrix m) => _Matrix(a * m.a + c * m.b, b * m.a + d * m.b, a * m.c + c * m.d, b * m.c + d * m.d,
      a * m.e + c * m.f + e, b * m.e + d * m.f + f);

  double x(double x, double y) => a * x + c * y + e;
  double y(double x, double y) => b * x + d * y + f;

  /// How much it scales a length (the mean of its axes').
  double get scale => (math.sqrt(a * a + b * b) + math.sqrt(c * c + d * d)) / 2;

  /// Clockwise rotation in degrees (0 when axis-aligned).
  double get rotation {
    if (b.abs() < 1e-6 && c.abs() < 1e-6 && a > 0 && d > 0) return 0;
    final deg = math.atan2(b, a) * 180 / math.pi;
    return deg.abs() < 1e-3 ? 0 : deg;
  }

  /// [attribute] (`translate(1, 2) scale(0.004, -0.004)`…) over this.
  _Matrix apply(String? attribute) {
    if (attribute == null) return this;
    var m = this;
    for (final t in _transformRe.allMatches(attribute)) {
      final v = _numbers(t.group(2)!);
      double at(int i, [double or = 0]) => i < v.length ? v[i] : or;
      m = m.times(switch (t.group(1)) {
        'translate' => _Matrix(1, 0, 0, 1, at(0), at(1)),
        'scale' => _Matrix(at(0, 1), 0, 0, v.length > 1 ? v[1] : at(0, 1), 0, 0),
        'rotate' => () {
            final r = at(0) * math.pi / 180, cos = math.cos(r), sin = math.sin(r);
            final rot = _Matrix(cos, sin, -sin, cos, 0, 0);
            if (v.length < 3) return rot;
            return _Matrix(1, 0, 0, 1, v[1], v[2]).times(rot).times(_Matrix(1, 0, 0, 1, -v[1], -v[2]));
          }(),
        'matrix' when v.length == 6 => _Matrix(v[0], v[1], v[2], v[3], v[4], v[5]),
        'skewX' => _Matrix(1, 0, math.tan(at(0) * math.pi / 180), 1, 0, 0),
        'skewY' => _Matrix(1, math.tan(at(0) * math.pi / 180), 0, 1, 0, 0),
        _ => const _Matrix.scale(1),
      });
    }
    return m;
  }
}

final _transformRe = RegExp(r'(\w+)\s*\(([^)]*)\)');
final _numberRe = RegExp(r'[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?');
final _linkRe = RegExp(r'^textedit://(.*):(\d+):(\d+):(\d+)$');
final _rgbRe = RegExp(r'^rgba?\(\s*([\d.]+%?)\s*,\s*([\d.]+%?)\s*,\s*([\d.]+%?)(?:\s*,\s*([\d.]+%?))?\s*\)$');

/// Every number in [text] (SVG's way: `10-5` is two, `.5.5` too).
List<double> _numbers(String text) {
  final out = <double>[];
  for (final m in _numberRe.allMatches(text)) {
    out.add(double.parse(m.group(0)!));
  }
  return out;
}

/// Whether [value] names white (LilyPond's `whiteout = ##t`: `rgb(100%, 100%, 100%)`, `#ffffff`, `white`).
bool _isWhite(String? value) {
  if (value == null) return false;
  final s = value.trim().toLowerCase();
  if (s == 'white' || s == '#fff' || s == '#ffffff') return true;
  if (_rgbRe.firstMatch(s) case final m?) {
    double ch(String v) => v.endsWith('%') ? (double.tryParse(v.substring(0, v.length - 1)) ?? 0) / 100 : (double.tryParse(v) ?? 0) / 255;
    final a = m[4] == null ? 1.0 : (m[4]!.endsWith('%') ? (double.tryParse(m[4]!.substring(0, m[4]!.length - 1)) ?? 100) / 100 : (double.tryParse(m[4]!) ?? 1));
    return a > 0 && ch(m[1]!) >= 0.98 && ch(m[2]!) >= 0.98 && ch(m[3]!) >= 0.98;
  }
  return false;
}

/// Whether [value] is completely transparent (`rgba(..., 0)`).
bool _isInvisible(String? value) {
  if (value == null) return false;
  final s = value.trim().toLowerCase();
  if (s == 'none' || s == 'transparent') return true;
  if (_rgbRe.firstMatch(s) case final m? when m[4] != null) {
    final a = m[4]!.endsWith('%') ? (double.tryParse(m[4]!.substring(0, m[4]!.length - 1)) ?? 1) : (double.tryParse(m[4]!) ?? 1);
    return a <= 0;
  }
  return false;
}

/// Reads the groups LilyPond tagged in an SVG of Curator's settings (`data-c`, `data-g`,
/// `data-l` on a `<g>`), each with what it drew, in drawing order, scaled by [unit] (device units
/// a staff space: the SVG's are staff spaces).
List<LilyGroup> readLilyPondSvg(String svg, {required double unit}) {
  final groups = <LilyGroup>[];
  final matrices = <_Matrix>[_Matrix.scale(unit)];
  final tagged = <LilyGroup?>[null];
  final whiteStack = <bool>[false];
  final invisibleStack = <bool>[false];
  LilyGroup? group;
  // The text being read (its attributes, matrix, current pen position, and spans), until `</text>`.
  ({Map<String, String> attributes, _Matrix matrix, StringBuffer text})? reading;
  var readX = 0.0, readY = 0.0;
  Map<String, String>? spanAttrs;
  void flushText(Map<String, String> attrs, {bool advance = false}) {
    final cur = reading;
    if (cur == null) return;
    final text = cur.text.toString().replaceAll('\n', ' ');
    cur.text.clear();
    if (text.trim().isNotEmpty) {
      group?.shapes.add(_text(text, attrs, cur.matrix, x: readX, y: readY));
      if (advance) {
        final localSize = double.tryParse(attrs['font-size'] ?? '') ?? 2.2;
        readX += text.length * localSize * 0.55;
      }
    }
  }

  for (final event in parseEvents(svg)) {
    switch (event) {
      case XmlStartElementEvent(:final localName, :final attributes, :final isSelfClosing):
        final a = {for (final x in attributes) x.localName: x.value};
        final matrix = matrices.last.apply(a['transform']);
        final color = a['color'];
        final isWhite = color != null ? _isWhite(color) : whiteStack.last;
        final isInvisible = (color != null && _isInvisible(color)) || a['opacity'] == '0' || invisibleStack.last;
        if (localName == 'g' && a['data-c'] != null) {
          group = LilyGroup(int.tryParse(a['data-c']!) ?? -1, a['data-g'] ?? '', int.tryParse(a['data-l'] ?? '') ?? -1);
          groups.add(group);
        }
        if (localName == 'a' && group != null && group.sourceLine == null) _link(group, a['href'] ?? '');
        if (group != null && !isInvisible) {
          _addShapes(group.shapes, localName, a, matrix, inheritedWhite: isWhite);
          if (localName == 'text' && !_isWhite(a['fill']) && !isWhite) {
            readX = double.tryParse(a['x'] ?? '') ?? 0;
            readY = double.tryParse(a['y'] ?? '') ?? 0;
            reading = (attributes: a, matrix: matrix, text: StringBuffer());
          } else if (localName == 'tspan' && reading != null) {
            final hasPos = a.containsKey('x') || a.containsKey('y') || a.containsKey('dx') || a.containsKey('dy');
            final hasStyle = a.containsKey('font-family') || a.containsKey('font-size') || a.containsKey('font-style') || a.containsKey('font-weight');
            if ((hasPos || hasStyle) && reading.text.isNotEmpty) flushText(spanAttrs ?? reading.attributes, advance: !hasPos);
            if (hasPos) {
              readX = (double.tryParse(a['x'] ?? '') ?? readX) + (double.tryParse(a['dx'] ?? '') ?? 0);
              readY = (double.tryParse(a['y'] ?? '') ?? readY) + (double.tryParse(a['dy'] ?? '') ?? 0);
            }
            spanAttrs = hasStyle ? {...reading.attributes, ...a} : null;
          }
        }
        if (!isSelfClosing) {
          matrices.add(matrix);
          tagged.add(group);
          whiteStack.add(isWhite);
          invisibleStack.add(isInvisible);
        } else if (localName == 'text') {
          reading = null;
          spanAttrs = null;
        }
      // The text as written (LilyPond's runs keep their spaces: `white-space: pre`), but for the
      // line breaks the file is laid out with.
      case XmlTextEvent(:final value) when reading != null && !(value.contains('\n') && value.trim().isEmpty):
        reading.text.write(value);
      case XmlCDATAEvent(:final value) when reading != null:
        reading.text.write(value);
      case XmlEndElementEvent(:final localName):
        if (localName == 'tspan' && reading != null && spanAttrs != null) {
          flushText(spanAttrs, advance: true);
          spanAttrs = null;
        } else if (localName == 'text' && reading != null) {
          flushText(spanAttrs ?? reading.attributes);
          reading = null;
          spanAttrs = null;
        }
        if (matrices.length > 1) {
          matrices.removeLast();
          tagged.removeLast();
          whiteStack.removeLast();
          invisibleStack.removeLast();
          group = tagged.last;
        }
      default:
    }
  }
  return groups;
}

/// A point-and-click link (`textedit:///path/to/file.ly:12:4:5`): the file, its line and the
/// character in it it names.
void _link(LilyGroup group, String href) {
  final m = _linkRe.firstMatch(href);
  if (m == null) return;
  group
    ..file = Uri.decodeComponent(m.group(1)!)
    ..sourceLine = int.parse(m.group(2)!)
    ..column = int.parse(m.group(3)!);
}

LilyText _text(String text, Map<String, String> a, _Matrix m, {double x = 0, double y = 0}) => LilyText(
      text,
      m.x(x, y),
      m.y(x, y),
      (double.tryParse(a['font-size'] ?? '') ?? 2.2) * m.scale,
      italic: a['font-style'] == 'italic' || a['font-style'] == 'oblique',
      bold: a['font-weight'] == 'bold' || (int.tryParse(a['font-weight'] ?? '') ?? 400) >= 600,
      anchor: switch (a['text-anchor']) { 'middle' => 1, 'end' => 2, _ => 0 },
      family: a['font-family'] ?? '',
      rotation: m.rotation,
    );

/// Appends the drawing element [name] with attributes [a] under [m] as one or two [LilyPath]s
/// (split when white fill and ink stroke appear on the same shape so whiteout doesn't erase the
/// border); adds nothing for empty/invisible elements.
void _addShapes(List<LilyShape> out, String name, Map<String, String> a, _Matrix m, {bool inheritedWhite = false}) {
  double n(String key, [double or = 0]) => double.tryParse(a[key] ?? '') ?? or;
  final path = _PathBuilder(m);
  switch (name) {
    case 'path':
      path.data(a['d'] ?? '');
    case 'rect':
      final x = n('x'), y = n('y'), w = n('width'), h = n('height');
      if (w <= 0 || h <= 0) return;
      final r = math.min(math.min(n('ry', n('rx')), n('rx', n('ry'))), math.min(w, h) / 2);
      path.roundedRect(x, y, w, h, r);
    case 'line':
      path
        ..move(n('x1'), n('y1'))
        ..line(n('x2'), n('y2'));
    case 'polygon' || 'polyline':
      final v = _numbers(a['points'] ?? '');
      for (var i = 0; i + 1 < v.length; i += 2) {
        i == 0 ? path.move(v[i], v[i + 1]) : path.line(v[i], v[i + 1]);
      }
      if (name == 'polygon') path.close();
    case 'circle':
      path.ellipse(n('cx'), n('cy'), n('r'), n('r'));
    case 'ellipse':
      path.ellipse(n('cx'), n('cy'), n('rx'), n('ry'));
    default:
      return;
  }
  if (path.ops.isEmpty) return;
  bool paints(String? value) => value != null && !_isInvisible(value);
  // SVG fills what has no fill named, but a line, which has no inside.
  final fill = name != 'line' && (a['fill'] == null || paints(a['fill']));
  final stroke = paints(a['stroke']) || (name == 'line' && a['stroke'] == null);
  if (!fill && !stroke) return;
  bool paintsWhite(String? attr) => attr == 'currentColor' || attr == null ? inheritedWhite : _isWhite(attr);
  final fillWhite = fill && paintsWhite(a['fill']);
  final strokeWhite = stroke && paintsWhite(a['stroke']);
  final da = a['stroke-dasharray'];
  final dashes = da != null ? _numbers(da) : const <double>[];
  final scale = m.scale;
  final width = stroke ? n('stroke-width', 1) * scale : 0.0;
  final flags = switch (a['stroke-linecap']) { 'round' => VBFlag.roundCap, 'square' => VBFlag.squareCap, _ => 0 } |
      switch (a['stroke-linejoin']) { 'round' => VBFlag.roundJoin, 'bevel' => VBFlag.bevelJoin, _ => 0 };
  final dash = dashes.isNotEmpty && dashes.first > 0 ? dashes.first * scale : 0.0;
  final gap = dashes.length > 1 ? dashes[1] * scale : (dashes.isNotEmpty ? dashes.first * scale : 0.0);
  if (fill && stroke && fillWhite != strokeWhite) {
    out.add(LilyPath(path.ops, path.points, fill: true, stroke: false, rect: name == 'rect', paper: fillWhite));
    out.add(LilyPath(path.ops, path.points,
        fill: false, stroke: true, width: width, flags: flags, dash: dash, gap: gap, rect: name == 'rect', paper: strokeWhite));
    return;
  }
  out.add(LilyPath(
    path.ops,
    path.points,
    fill: fill,
    stroke: stroke,
    width: width,
    flags: flags,
    dash: dash,
    gap: gap,
    rect: name == 'rect',
    paper: fill ? fillWhite : strokeWhite,
  ));
}

/// Builds a path in absolute device units from SVG's commands under a matrix.
class _PathBuilder {
  _PathBuilder(this.m);
  final _Matrix m;
  final ops = <int>[];
  final points = <double>[];

  void _add(int op, [List<double> p = const []]) {
    ops.add(op);
    for (var i = 0; i < 6; i++) {
      points.add(i < p.length ? p[i] : 0);
    }
  }

  void move(double x, double y) => _add(VBPathOp.move, [m.x(x, y), m.y(x, y)]);
  void line(double x, double y) => _add(VBPathOp.line, [m.x(x, y), m.y(x, y)]);
  void cubic(double x1, double y1, double x2, double y2, double x, double y) =>
      _add(VBPathOp.cubic, [m.x(x1, y1), m.y(x1, y1), m.x(x2, y2), m.y(x2, y2), m.x(x, y), m.y(x, y)]);
  void quad(double x1, double y1, double x, double y) => _add(VBPathOp.quad, [m.x(x1, y1), m.y(x1, y1), m.x(x, y), m.y(x, y)]);
  void close() => _add(VBPathOp.close);

  /// Bézier quarters of an ellipse (exact under any matrix, unlike [VBPathOp.ellipse]).
  void ellipse(double cx, double cy, double rx, double ry) {
    if (rx <= 0 || ry <= 0) return;
    const k = 0.5522847498;
    move(cx + rx, cy);
    cubic(cx + rx, cy + ry * k, cx + rx * k, cy + ry, cx, cy + ry);
    cubic(cx - rx * k, cy + ry, cx - rx, cy + ry * k, cx - rx, cy);
    cubic(cx - rx, cy - ry * k, cx - rx * k, cy - ry, cx, cy - ry);
    cubic(cx + rx * k, cy - ry, cx + rx, cy - ry * k, cx + rx, cy);
    close();
  }

  void roundedRect(double x, double y, double w, double h, double r) {
    if (r <= 0) {
      move(x, y);
      line(x + w, y);
      line(x + w, y + h);
      line(x, y + h);
      close();
      return;
    }
    const k = 0.5522847498;
    move(x + r, y);
    line(x + w - r, y);
    cubic(x + w - r + r * k, y, x + w, y + r - r * k, x + w, y + r);
    line(x + w, y + h - r);
    cubic(x + w, y + h - r + r * k, x + w - r + r * k, y + h, x + w - r, y + h);
    line(x + r, y + h);
    cubic(x + r - r * k, y + h, x, y + h - r + r * k, x, y + h - r);
    line(x, y + r);
    cubic(x, y + r - r * k, x + r - r * k, y, x + r, y);
    close();
  }

  /// SVG path data: every command, absolute and relative (arcs as Béziers), scanned in one pass
  /// without RegExp allocations.
  void data(String d) {
    final len = d.length;
    var pos = 0;
    var x = 0.0, y = 0.0, startX = 0.0, startY = 0.0;
    double? cx2, cy2; // the last cubic's second control point, or a quad's control point
    var lastCommand = 0;
    var command = 0;

    bool isDigit(int c) => c >= 0x30 && c <= 0x39;
    bool isCmd(int c) => switch (c) {
          0x4D || 0x6D || 0x4C || 0x6C || 0x48 || 0x68 || 0x56 || 0x76 || // M L H V
          0x43 || 0x63 || 0x53 || 0x73 || 0x51 || 0x71 || 0x54 || 0x74 || // C S Q T
          0x41 || 0x61 || 0x5A || 0x7A => // A Z
            true,
          _ => false,
        };

    void skipSep() {
      while (pos < len) {
        final c = d.codeUnitAt(pos);
        if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x2C) {
          pos++;
        } else {
          break;
        }
      }
    }

    double next() {
      skipSep();
      if (pos >= len) return double.nan;
      final start = pos;
      var c = d.codeUnitAt(pos);
      if (c == 0x2B || c == 0x2D) {
        pos++;
        if (pos >= len) return double.nan;
        c = d.codeUnitAt(pos);
      }
      var hasDigits = false;
      while (pos < len && isDigit(d.codeUnitAt(pos))) {
        hasDigits = true;
        pos++;
      }
      if (pos < len && d.codeUnitAt(pos) == 0x2E) {
        pos++;
        while (pos < len && isDigit(d.codeUnitAt(pos))) {
          hasDigits = true;
          pos++;
        }
      }
      if (!hasDigits) {
        pos = start;
        return double.nan;
      }
      if (pos < len && (d.codeUnitAt(pos) == 0x65 || d.codeUnitAt(pos) == 0x45)) {
        final exp = pos++;
        if (pos < len && (d.codeUnitAt(pos) == 0x2B || d.codeUnitAt(pos) == 0x2D)) pos++;
        final expStart = pos;
        while (pos < len && isDigit(d.codeUnitAt(pos))) {
          pos++;
        }
        if (pos == expStart) pos = exp;
      }
      return double.parse(d.substring(start, pos));
    }

    while (true) {
      skipSep();
      if (pos >= len) break;
      final c = d.codeUnitAt(pos);
      if (isCmd(c)) {
        command = c;
        pos++;
      } else if (command == 0) {
        pos++;
        continue;
      }
      final rel = command >= 0x61;
      final upper = rel ? command - 32 : command;
      final ox = rel ? x : 0.0, oy = rel ? y : 0.0;
      switch (upper) {
        case 0x4D: // M
          final nx = next() + ox, ny = next() + oy;
          if (nx.isNaN || ny.isNaN) return;
          move(nx, ny);
          (x, y, startX, startY) = (nx, ny, nx, ny);
          command = rel ? 0x6C : 0x4C; // further pairs are lines
          cx2 = null;
        case 0x4C: // L
          final nx = next() + ox, ny = next() + oy;
          if (nx.isNaN || ny.isNaN) return;
          line(nx, ny);
          (x, y) = (nx, ny);
          cx2 = null;
        case 0x48: // H
          final nx = next() + ox;
          if (nx.isNaN) return;
          line(nx, y);
          x = nx;
          cx2 = null;
        case 0x56: // V
          final ny = next() + oy;
          if (ny.isNaN) return;
          line(x, ny);
          y = ny;
          cx2 = null;
        case 0x43: // C
          final x1 = next() + ox, y1 = next() + oy, x2 = next() + ox, y2 = next() + oy, nx = next() + ox, ny = next() + oy;
          if (x1.isNaN || y1.isNaN || x2.isNaN || y2.isNaN || nx.isNaN || ny.isNaN) return;
          cubic(x1, y1, x2, y2, nx, ny);
          (cx2, cy2, x, y) = (x2, y2, nx, ny);
        case 0x53: // S
          final x2 = next() + ox, y2 = next() + oy, nx = next() + ox, ny = next() + oy;
          if (x2.isNaN || y2.isNaN || nx.isNaN || ny.isNaN) return;
          final smooth = (lastCommand == 0x43 || lastCommand == 0x63 || lastCommand == 0x53 || lastCommand == 0x73) && cx2 != null;
          final x1 = smooth ? 2 * x - cx2 : x, y1 = smooth ? 2 * y - cy2! : y;
          cubic(x1, y1, x2, y2, nx, ny);
          (cx2, cy2, x, y) = (x2, y2, nx, ny);
        case 0x51: // Q
          final x1 = next() + ox, y1 = next() + oy, nx = next() + ox, ny = next() + oy;
          if (x1.isNaN || y1.isNaN || nx.isNaN || ny.isNaN) return;
          quad(x1, y1, nx, ny);
          (cx2, cy2, x, y) = (x1, y1, nx, ny);
        case 0x54: // T
          final nx = next() + ox, ny = next() + oy;
          if (nx.isNaN || ny.isNaN) return;
          final smooth = (lastCommand == 0x51 || lastCommand == 0x71 || lastCommand == 0x54 || lastCommand == 0x74) && cx2 != null;
          final x1 = smooth ? 2 * x - cx2 : x, y1 = smooth ? 2 * y - cy2! : y;
          quad(x1, y1, nx, ny);
          (cx2, cy2, x, y) = (x1, y1, nx, ny);
        case 0x41: // A
          final rx = next(), ry = next(), rotation = next(), large = next(), sweep = next();
          final nx = next() + ox, ny = next() + oy;
          if (rx.isNaN || ry.isNaN || rotation.isNaN || large.isNaN || sweep.isNaN || nx.isNaN || ny.isNaN) return;
          _arc(x, y, rx.abs(), ry.abs(), rotation, large != 0, sweep != 0, nx, ny);
          (x, y) = (nx, ny);
          cx2 = null;
        case 0x5A: // Z
          close();
          (x, y) = (startX, startY);
          cx2 = null;
          lastCommand = command;
          command = rel ? 0x6C : 0x4C; // takes no numbers: one after it begins a line
          continue;
        default:
          return;
      }
      lastCommand = command;
    }
  }

  /// SVG's endpoint arc as cubic Béziers (the specification's conversion to a centre).
  void _arc(double x1, double y1, double rx, double ry, double degrees, bool large, bool sweep, double x2, double y2) {
    if (rx == 0 || ry == 0 || (x1 == x2 && y1 == y2)) {
      line(x2, y2);
      return;
    }
    final phi = degrees * math.pi / 180, cos = math.cos(phi), sin = math.sin(phi);
    final dx = (x1 - x2) / 2, dy = (y1 - y2) / 2;
    final xp = cos * dx + sin * dy, yp = -sin * dx + cos * dy;
    final lambda = xp * xp / (rx * rx) + yp * yp / (ry * ry);
    if (lambda > 1) {
      rx *= math.sqrt(lambda);
      ry *= math.sqrt(lambda);
    }
    final num = rx * rx * ry * ry - rx * rx * yp * yp - ry * ry * xp * xp;
    final den = rx * rx * yp * yp + ry * ry * xp * xp;
    var coef = math.sqrt(math.max(0, num / den));
    if (large == sweep) coef = -coef;
    final cxp = coef * rx * yp / ry, cyp = -coef * ry * xp / rx;
    final cx = cos * cxp - sin * cyp + (x1 + x2) / 2, cy = sin * cxp + cos * cyp + (y1 + y2) / 2;
    double angle(double ux, double uy, double vx, double vy) {
      final a = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy);
      return a;
    }

    final start = angle(1, 0, (xp - cxp) / rx, (yp - cyp) / ry);
    var delta = angle((xp - cxp) / rx, (yp - cyp) / ry, (-xp - cxp) / rx, (-yp - cyp) / ry);
    if (!sweep && delta > 0) delta -= 2 * math.pi;
    if (sweep && delta < 0) delta += 2 * math.pi;
    final pieces = (delta.abs() / (math.pi / 2)).ceil().clamp(1, 4);
    final step = delta / pieces, k = 4 / 3 * math.tan(step / 4);
    var a0 = start;
    for (var p = 0; p < pieces; p++) {
      final a1 = a0 + step;
      final (c0, s0, c1, s1) = (math.cos(a0), math.sin(a0), math.cos(a1), math.sin(a1));
      (double, double) at(double ex, double ey) => (cx + rx * ex * cos - ry * ey * sin, cy + rx * ex * sin + ry * ey * cos);
      final (p1x, p1y) = at(c0 - k * s0, s0 + k * c0);
      final (p2x, p2y) = at(c1 + k * s1, s1 - k * c1);
      final (p3x, p3y) = at(c1, s1);
      cubic(p1x, p1y, p2x, p2y, p3x, p3y);
      a0 = a1;
    }
  }
}
