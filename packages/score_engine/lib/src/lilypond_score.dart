import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'display_list.dart';
import 'engraving.dart';
import 'engraving_file.dart';
import 'engraving_writer.dart';
import 'lilypond_svg.dart';
import 'musicxml_kit.dart' show writtenFifthsOf, xmlEscaped;
import 'native/constants.dart';
import 'number_text.dart';
import 'score_editing.dart' show Frac;
import 'score_form.dart' show ScoreForm;
import 'score_metadata.dart';
import 'spacers.dart';

/// Where something drawn came from in a LilyPond score's source: what a click on it jumps to.
class LilyLink {
  const LilyLink({required this.staff, required this.bounds, required this.file, required this.line, required this.column});

  /// The staff it is drawn on (0: a barline, which every staff draws).
  final int staff;

  /// Where its ink is, device units.
  final ui.Rect bounds;

  /// The file as LilyPond named it, its line (1 the first) and the character in that line (0
  /// the first).
  final String file;
  final int line, column;
}

/// A score LilyPond engraved with Curator's settings (the app's `assets/lilypond/curator.ly`):
/// the whole piece on one endless line, its SVG drawn into Curator's own engraving (so it takes
/// the ink, dark mode, the frozen zone and every other look an engraved score does) and what it
/// is (its staves, bars, notes and marks, from the data file the settings write) written out as
/// MusicXML (so it plays, curates, aligns and is searched as any other score).
class LilyPondScore {
  LilyPondScore._(
      {required this.engraving,
      required this.musicXML,
      required this.links,
      required this._keys,
      required this._keyShift,
      required this._times,
      required this._barlineCommands,
      required this._timeCommands,
      required this._referenceTop});

  /// Device units a staff space (LilyPond's SVG measures in staff spaces).
  static const unit = 20.0;

  /// The score's own staves as drawn (a vertical spacer's are added by [engravingWith]).
  final EngravingData engraving;

  /// What the score is, as a score written for it ([ScoreMetadata] reads it).
  final String musicXML;

  /// Every drawn thing that says where it came from in the source, left to right.
  final List<LilyLink> links;

  late final double _maxLinkWidth = links.fold(0.0, (m, l) => math.max(m, l.bounds.width));
  late final Map<(String, int), List<ui.Rect>> _linksByLine = () {
    final map = <(String, int), List<ui.Rect>>{};
    for (final link in links) {
      (map[(link.file, link.line)] ??= []).add(link.bounds);
    }
    return map;
  }();

  /// The bounding boxes of everything drawn from [file]'s [line] (1-based), left to right.
  List<ui.Rect> linksOnLine(String file, int line) => _linksByLine[(file, line)] ?? const [];

  // What a vertical spacer's staff is drawn with: the key signatures of the first staff that
  // has any (as written, x and fifths) and how many fifths its transposition takes off for the
  // concert key; the time signatures; that staff's barlines' and time changes' commands, and
  // where its top line is.
  final List<({double x, int fifths})> _keys;
  final int _keyShift;
  final List<TimeSignature> _times;
  final List<int> _barlineCommands, _timeCommands;
  final double _referenceTop;

  /// Reads LilyPond's [svg] and the [data] file its run with Curator's settings wrote. Throws a
  /// [FormatException] when they hold no score.
  static LilyPondScore read(String svg, String data) => _Reader(data, readLilyPondSvg(svg, unit: unit)).read();

  static const _cacheMagic = [0x43, 0x43, 0x4C, 0x50]; // CCLP
  static const _cacheVersion = 1;

  /// Serializes this parsed score into a compact binary cache (`CCLP`) so reopening a project
  /// skips SVG XML parsing, JSONL parsing, and MusicXML generation.
  Uint8List toBytes() {
    final engBytes = EngravingFile.write(engraving);
    final xmlBytes = utf8.encode(musicXML);
    final metaBytes = utf8.encode(jsonEncode({
      'links': [
        for (final l in links) [l.staff, l.bounds.left, l.bounds.top, l.bounds.right, l.bounds.bottom, l.file, l.line, l.column],
      ],
      'keys': [for (final k in _keys) [k.x, k.fifths]],
      'keyShift': _keyShift,
      'times': [for (final t in _times) [t.staff, t.x, t.count, t.unit, t.symbol, t.summands]],
      'barlineCommands': _barlineCommands,
      'timeCommands': _timeCommands,
      'referenceTop': _referenceTop,
    }));
    Uint8List u32(int n) => Uint8List(4)..buffer.asByteData().setUint32(0, n, Endian.little);
    final out = BytesBuilder(copy: false)
      ..add(_cacheMagic)
      ..add(u32(_cacheVersion));
    for (final p in [engBytes, xmlBytes, metaBytes]) {
      out
        ..add(u32(p.length))
        ..add(p);
    }
    return out.takeBytes();
  }

  /// Restores a score written by [toBytes]; returns null when [bytes] is missing, damaged, or
  /// from another cache version (callers fall back to [read]).
  static LilyPondScore? fromBytes(Uint8List? bytes) {
    if (bytes == null || bytes.length < 20) return null;
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != _cacheMagic[i]) return null;
    }
    try {
      final view = ByteData.sublistView(bytes);
      var at = 4;
      int u32() {
        if (at + 4 > bytes.length) throw const FormatException();
        return view.getUint32((at += 4) - 4, Endian.little);
      }

      Uint8List part() {
        final len = u32();
        if (len > bytes.length - at) throw const FormatException();
        return Uint8List.sublistView(bytes, at, at += len);
      }

      if (u32() != _cacheVersion) return null;
      final engBytes = part(), xmlBytes = part(), metaBytes = part();
      final engraving = EngravingFile.read(engBytes);
      final musicXML = utf8.decode(xmlBytes);
      final meta = jsonDecode(utf8.decode(metaBytes)) as Map<String, Object?>;
      double d(Object? v) => (v as num).toDouble();
      List<Object?> list(Object? v) => v as List<Object?>;
      return LilyPondScore._(
        engraving: engraving,
        musicXML: musicXML,
        links: List.unmodifiable([
          for (final row in list(meta['links']).map(list))
            LilyLink(
              staff: row[0] as int,
              bounds: ui.Rect.fromLTRB(d(row[1]), d(row[2]), d(row[3]), d(row[4])),
              file: row[5] as String,
              line: row[6] as int,
              column: row[7] as int,
            ),
        ]),
        keys: [for (final row in list(meta['keys']).map(list)) (x: d(row[0]), fifths: row[1] as int)],
        keyShift: meta['keyShift'] as int,
        times: [
          for (final row in list(meta['times']).map(list))
            TimeSignature(
              staff: row[0] as int,
              x: d(row[1]),
              commandStart: 0,
              commandCount: 0,
              count: row[2] as int,
              unit: row[3] as int,
              symbol: row[4] as int?,
              summands: [for (final s in list(row[5])) s as int],
            ),
        ],
        barlineCommands: [for (final n in list(meta['barlineCommands'])) n as int],
        timeCommands: [for (final n in list(meta['timeCommands'])) n as int],
        referenceTop: d(meta['referenceTop']),
      );
    } catch (_) {
      return null;
    }
  }

  /// The link drawn nearest [point] on [staff] (0: on any), within [slack] device units; null
  /// when there is none.
  LilyLink? linkAt(ui.Offset point, {int staff = 0, double slack = unit / 2}) {
    if (links.isEmpty) return null;
    // links are sorted by bounds.left: binary-search the earliest link whose right can reach point.dx - slack.
    final minLeft = point.dx - slack - _maxLinkWidth;
    var lo = 0, hi = links.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (links[mid].bounds.left < minLeft) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    LilyLink? best;
    var bestDistance = slack;
    final maxLeft = point.dx + slack;
    for (var i = lo; i < links.length; i++) {
      final link = links[i];
      final b = link.bounds;
      if (b.left > maxLeft) break;
      if (staff != 0 && link.staff != staff && link.staff != 0) continue;
      if (point.dx > b.right + slack) continue;
      final dx = math.max(0.0, math.max(b.left - point.dx, point.dx - b.right));
      final dy = math.max(0.0, math.max(b.top - point.dy, point.dy - b.bottom));
      final distance = math.sqrt(dx * dx + dy * dy);
      // Inside two things (a note on its stem): the smaller.
      if (distance < bestDistance ||
          (distance == 0 && bestDistance == 0 && best != null && b.width * b.height < best.bounds.width * best.bounds.height)) {
        best = link;
        bestDistance = distance;
      }
    }
    return best;
  }

  /// [engraving] with a staff for each of [metadata]'s vertical spacers ([Spacers.write]'s parts,
  /// after the score's own), as Verovio would engrave one: its lines, the score's barlines and
  /// time changes, and the clef, key and time signatures the frozen zone shows ([spacers]: their
  /// keys).
  EngravingData engravingWith(ScoreMetadata metadata, List<VerticalSpacer> spacers) {
    final added = [
      for (final p in metadata.parts)
        if (Spacers.isSpacer(p.id)) (part: p, spacer: spacers.where((s) => s.id == p.id).firstOrNull ?? VerticalSpacer(id: p.id)),
    ];
    if (added.isEmpty) return engraving;
    final data = engraving;
    final commands = CommandWriter.from(data);
    final staves = [...data.staves];
    final signatures = [...data.signatures];
    var bottom = staves.fold(0.0, (b, s) => math.max(b, s.top + s.height));
    final lines = data.staves.isEmpty ? (left: 0.0, right: data.width) : _lineExtent(data);
    final thickness = _lineThickness(data);
    for (final (:part, :spacer) in added) {
      final n = part.staffNumbers.first, top = bottom + 10 * unit;
      bottom = top + 4 * unit;
      staves.add(StaffInfo(n: n, top: top, height: 4 * unit, lines: 5));
      for (var k = 0; k < 5; k++) {
        commands.line(n, 'staff', lines.left, top + k * unit, lines.right, thickness);
      }
      final dy = top - _referenceTop;
      for (final i in _barlineCommands) {
        commands.copy(data, i, staff: 0, dy: dy);
      }
      for (final i in _timeCommands) {
        commands.copy(data, i, staff: n, dy: dy);
      }
      signatures.add(ClefSignature(staff: n, x: 0, commandStart: 0, commandCount: 0, shape: ClefShape.g, line: 2, octave: 0));
      for (final k in _keys) {
        signatures.add(KeySignature(staff: n, x: k.x, commandStart: 0, commandCount: 0, fifths: spacer.key.keyOf(k.fifths - _keyShift)));
      }
      for (final t in _times) {
        signatures.add(TimeSignature(
            staff: n,
            x: t.x,
            commandStart: 0,
            commandCount: 0,
            count: t.count,
            unit: t.unit,
            symbol: t.symbol,
            summands: t.summands));
      }
    }
    signatures.sort((a, b) => a.x.compareTo(b.x));
    return commands.build(data, staffSpace: unit, staves: staves, signatures: signatures);
  }

  static ({double left, double right}) _lineExtent(EngravingData data) {
    var left = double.infinity, right = -double.infinity;
    final staff = data.classNames.indexOf('staff');
    for (var i = 0; i < data.commandCount; i++) {
      final base = i * Cmd.words;
      if (data.commandInts[base + Cmd.classIndex] != staff) continue;
      final e = data.commandInts[base + Cmd.start];
      left = math.min(left, math.min(data.pathFloats[e * 7 + 1], data.pathFloats[(e + 1) * 7 + 1]));
      right = math.max(right, math.max(data.pathFloats[e * 7 + 1], data.pathFloats[(e + 1) * 7 + 1]));
    }
    return left > right ? (left: 0.0, right: data.width) : (left: left, right: right);
  }

  static double _lineThickness(EngravingData data) {
    final staff = data.classNames.indexOf('staff');
    for (var i = 0; i < data.commandCount; i++) {
      if (data.commandInts[i * Cmd.words + Cmd.classIndex] == staff) return data.commandFloats[i * Cmd.words + Cmd.strokeWidth];
    }
    return 0.1 * unit;
  }
}

/// An exact time or length in whole notes as LilyPond writes one ("3/8", "-1/4", "5"); null:
/// it isn't one.
Frac? _whole(Object? text) {
  if (text is int) return Frac(text);
  if (text is! String) return null;
  final s = text.trim(), slash = s.indexOf('/');
  if (slash < 0) return int.tryParse(s) == null ? null : Frac(int.parse(s));
  final n = int.tryParse(s.substring(0, slash)), d = int.tryParse(s.substring(slash + 1));
  return n == null || d == null || d == 0 ? null : Frac(n, d);
}

typedef _Rec = Map<String, Object?>;

class _Ctx {
  _Ctx(this.name, this.id, this.parent);
  final String name, id;
  final int parent;
}

/// A clef, key or time signature as the data file says it, with where it is drawn.
class _Sig {
  _Sig(this.record, this.moment, this.signature);
  final _Rec record;
  final Frac moment;
  final Signature signature;
}

/// Where a repeat is written: its file, and the line and column it starts and ends at.
class _Span {
  const _Span(this.file, this.start, this.end);
  final String file;
  final (int, int) start, end;

  static _Span? of(Object? json) => switch (json) {
        [final String file, final int l1, final int c1, final int l2, final int c2] => _Span(file, (l1, c1), (l2, c2)),
        _ => null,
      };

  static int _cmp((int, int) a, (int, int) b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2;

  /// Whether [other] is written inside this, and isn't this.
  bool holds(_Span other) => file == other.file && this != other && _cmp(start, other.start) <= 0 && _cmp(end, other.end) >= 0;

  /// How many of [spans] are written most one in another.
  static int deepest(List<_Span?> spans) {
    final known = spans.nonNulls.toList()..sort((a, b) => _cmp(b.end, a.end) != 0 ? _cmp(b.end, a.end) : _cmp(a.start, b.start));
    final depth = <int>[];
    for (final (i, s) in known.indexed) {
      var most = 0;
      for (var j = 0; j < i; j++) {
        if (known[j].holds(s)) most = math.max(most, depth[j]);
      }
      depth.add(most + 1);
    }
    return depth.fold(spans.isEmpty ? 0 : 1, math.max);
  }

  @override
  bool operator ==(Object other) => other is _Span && other.file == file && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(file, start, end);
}

class _Reader {
  _Reader(String data, this.groups) {
    // The form's lines, each once: a mark every staff plays (from a `\global` each includes) is
    // heard, and written, for each. A repeat's end as many times as there are repeats written one
    // in another of those that have it: each context that has a repeat hears its end (a stanza
    // following a voice too), and two copies of one in parallel (a `\global` of its own in a
    // voice, `\partCombine`'s parts) are written apart, not one inside the other.
    final formLines = <String>{}, repeatSpans = <String, List<_Span?>>{}, repeatCopies = <String, int>{};
    for (final line in const LineSplitter().convert(data)) {
      if (line.trim().isEmpty) continue;
      final Object? decoded;
      try {
        decoded = jsonDecode(line);
      } on FormatException {
        continue;
      }
      if (decoded is! Map<String, Object?>) continue;
      final score = decoded['s'];
      // (Of a run of a score unfolded, before the score's own: its by its notes' numbers.)
      if (decoded['t'] == 'unfolded') {
        final run = _int(decoded['r']);
        if (decoded.containsKey('end')) {
          if (_whole(decoded['end']) case final end?) unfoldedEnds[run] = end;
        } else if ((_whole(decoded['m']), decoded['i']) case (final Frac at, final List<Object?> ids)) {
          (unfolded[run] ??= []).add((at, [for (final id in ids) if (id is int) id]));
        }
        continue;
      }
      // (Written as titles are set, after every score: a line for each, counted apart.)
      if (decoded['t'] == 'titles') {
        if (score == 0) titles ??= decoded;
        continue;
      }
      if (score is int && score > 0) {
        scores = math.max(scores, score + 1);
        continue;
      }
      if (score != 0) continue;
      final kind = decoded['t'];
      switch (kind) {
        case 'ctx':
          contexts[_int(decoded['k'])] = _Ctx('${decoded['n'] ?? ''}', '${decoded['id'] ?? ''}', _int(decoded['p']));
        case 'measure':
          measureRecords.add(decoded);
        case 'tempo':
          tempoRecords.add(decoded);
        case 'end':
          end = _whole(decoded['m']);
        case 'span':
          spanEnds[_int(decoded['c'])] = _whole(decoded['end']);
        case 'tie':
          tiedTo[_int(decoded['from'])] = _int(decoded['to']);
          tiedFrom[_int(decoded['to'])] = _int(decoded['from']);
        case 'percent':
          if (_whole(decoded['m']) case final at?) percentStarts.add((voice: _int(decoded['k']), at: at, len: _whole(decoded['len']), id: _int(decoded['id'])));
        case 'repeat' when decoded.containsKey('span'):
          final key = jsonEncode({...decoded}..remove('span')), spans = repeatSpans[key] ??= [], span = _Span.of(decoded['span']);
          if (spans.contains(span)) continue;
          spans.add(span);
          if (_Span.deepest(spans) > (repeatCopies[key] ?? 0)) {
            repeatCopies[key] = _Span.deepest(spans);
            form.add(decoded);
          }
        // (written with the context that heard it, "by", as curator.ly did for a while: once)
        case 'repeat' when decoded.containsKey('by'):
          if (formLines.add(jsonEncode({...decoded}..remove('by')))) form.add(decoded);
        case 'repeat' || 'segno' || 'coda' || 'ds' || 'fine' || 'jump':
          if (formLines.add(line)) form.add(decoded);
        case 'error':
          break;
        case 'VerticalAxisGroup':
          affinity[_int(decoded['l'])] = '${decoded['aff'] ?? ''}';
        default:
          if (kind == 'StaffSymbol') staffLines.add(_int(decoded['l']));
          records.add(decoded);
          byGrob[_int(decoded['c'])] = decoded;
      }
    }
    for (final g in groups) {
      if (g.shapes.isNotEmpty) drawn[g.id] = g;
    }
  }

  static const unit = LilyPondScore.unit;

  final List<LilyGroup> groups;
  final drawn = <int, LilyGroup>{};
  final contexts = <int, _Ctx>{};
  final affinity = <int, String>{};
  final staffLines = <int>{};
  final records = <_Rec>[];
  final byGrob = <int, _Rec>{};
  final measureRecords = <_Rec>[];
  final tempoRecords = <_Rec>[];

  /// Where each volta bracket and hairpin ends, by its grob number.
  final spanEnds = <int, Frac?>{};

  /// The notes ties start at and end at (their grob numbers): of each, the note it is tied to,
  /// and from.
  final tiedTo = <int, int>{}, tiedFrom = <int, int>{};

  /// The score's titles, its `\header`'s and the file's: title, subtitle, composer, arranger,
  /// poet, lyricist, piece and opus, those it has.
  _Rec? titles;

  /// What gives the score its form, in time order: repeats' ends, segno and coda marks, D.S.
  /// and D.C., Fine, jumps in words.
  final form = <_Rec>[];

  /// The scores of the file played unfolded (curator.ly's runs, by number, each a score's with
  /// repeats): each moment of it with the numbers of the notes and rests heard at it, in turn,
  /// and where it ends.
  final unfolded = <int, List<(Frac, List<int>)>>{};
  /// Where each percent repeat's music starts (curator.ly's number of it, said with the notes
  /// and rests written in it): in which voice, when, and how long it is.
  final percentStarts = <({int voice, Frac at, Frac? len, int id})>[];
  final unfoldedEnds = <int, Frac>{};
  Frac? end;
  var scores = 1;

  static int _int(Object? v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('$v') ?? -1);
  static Frac _moment(_Rec r) => _whole(r['m']) ?? Frac.zero;
  static bool _grace(_Rec r) => (_whole(r['g']) ?? Frac.zero) != Frac.zero;

  // Staves: line key → where its lines are; then numbered, part by part.
  final staffAt = <int, ({double top, double bottom, int lines, double left, double right, double thickness})>{};
  final staffNumber = <int, int>{}; // staff line key → staff number
  final parts = <({int key, List<int> staves})>[]; // a part's context key and its staves' line keys
  final lineStaff = <int, int>{}; // any line key → the staff it is drawn with

  LilyPondScore read() {
    _staves();
    if (staffNumber.isEmpty) throw const FormatException('LilyPond drew no staff.');
    _lines();

    final starts = _measureStarts();
    final finish = _finish(starts);
    final onsets = _onsets();
    final xs = _boundaries(starts, finish, onsets);

    // The drawing, in order, each group's commands kept together ([Signature]s take ranges).
    final w = CommandWriter();
    final ranges = <int, ({int start, int count})>{};
    final links = <LilyLink>[];
    final barlineCommands = <int>[];
    final reference = parts.first.staves.first; // whose barlines and time changes a spacer copies
    final timeCommands = <int>[];
    for (final (g, clef) in _ordered()) {
      if (_skipped.contains(g.kind)) continue;
      final start = w.count;
      final staff = g.kind == 'BarLine' ? 0 : _staffOf(g);
      if (g.kind == 'StaffSymbol') {
        for (final s in g.shapes) {
          if (s is! LilyPath || !s.isHorizontalLine) continue;
          final y = s.points[1], x0 = math.min(s.points[0], s.points[6]), x1 = math.max(s.points[0], s.points[6]);
          // LilyPond's lines have round caps, set in by half their width: as long, with none.
          final cap = s.flags & VBFlag.roundCap != 0 ? s.width / 2 : 0.0;
          w.line(staff, 'staff', x0 - cap, y, x1 + cap, s.width);
        }
      } else {
        final classIndex = w.classOf(switch (g.kind) {
          'BarLine' => 'barLine',
          'KeySignature' || 'KeyCancellation' => 'keySig',
          final kind => kind,
        });
        final source = w.sourceOf(_sourceId(g));
        for (final s in g.shapes) {
          switch (s) {
            case LilyPath():
              w.path(staff, classIndex, s, source: source);
            case LilyText():
              w.text(staff, classIndex, s, source: source, fitWidth: _spaced(g, s));
          }
        }
      }
      ranges[g.id] = (start: start, count: w.count - start);
      // A clef's 8 is drawn (and hidden) with it.
      if (ranges[clef] case final owner?) ranges[clef!] = (start: owner.start, count: w.count - owner.start);
      if (g.kind == 'BarLine' && g.line == reference) {
        for (var i = start; i < w.count; i++) {
          barlineCommands.add(i);
        }
      }
      if (g.kind == 'TimeSignature' && g.line == reference && _moment(byGrob[g.id] ?? const {}) != starts.first) {
        for (var i = start; i < w.count; i++) {
          timeCommands.add(i);
        }
      }
      if (g.sourceLine case final line?) {
        links.add(LilyLink(staff: staff, bounds: g.bounds, file: g.file ?? '', line: line, column: g.column ?? 0));
      }
    }
    links.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));

    final measures = <MeasureLayout>[
      for (final (i, start) in starts.indexed)
        () {
          final next = i + 1 < starts.length ? starts[i + 1] : finish;
          final times = <double>[], at = <double>[];
          for (final (moment, x) in onsets) {
            if (moment >= start && moment < next) {
              times.add((moment - start).toDouble() * 4);
              at.add(x);
            }
          }
          return MeasureLayout(
              left: xs[i],
              right: xs[i + 1],
              duration: (next - start).toDouble() * 4,
              onsetTimes: Float64List.fromList(times),
              onsetXs: Float64List.fromList(at));
        }(),
    ];

    final sigs = _signatures(ranges, starts, xs);
    final staves = [
      for (final MapEntry(key: line, value: n) in staffNumber.entries)
        StaffInfo(n: n, top: staffAt[line]!.top, height: staffAt[line]!.bottom - staffAt[line]!.top, lines: staffAt[line]!.lines),
    ]..sort((a, b) => a.n.compareTo(b.n));
    var right = xs.last;
    for (final g in drawn.values) {
      if (!_skipped.contains(g.kind)) right = math.max(right, g.bounds.right);
    }
    final barWidth = [
      for (final r in records)
        if (r['t'] == 'BarLine' && r['glyph'] == '|')
          if (drawn[_int(r['c'])]?.shapes.firstOrNull case final LilyPath p when p.rect) p.bounds.width,
    ].firstOrNull;
    final engraving = w.build(null,
        staffSpace: unit,
        width: right + 2 * unit,
        staves: staves,
        measures: measures,
        signatures: [for (final s in sigs) s.signature]..sort((a, b) => a.x.compareTo(b.x)),
        warnings: [if (scores > 1) 'Only the first score of the file is shown.'],
        engravingDefaults: {
          'staffLineThickness': (staffAt.values.firstOrNull?.thickness ?? 0.1 * unit) / unit,
          'thinBarlineThickness': (barWidth ?? 0.19 * unit) / unit,
        });

    // What a spacer copies: the reference staff's keys (concert fifths come from its
    // transposition) and times.
    final keyStaff = staffNumber.keys.firstWhere(
        (line) => sigs.any((s) => s.signature is KeySignature && s.record['l'] == line),
        orElse: () => reference);
    // (Written less concert: a B♭ clarinet's D major is C, two sharps more.)
    final keyShift = -writtenFifthsOf(-(_transposition(keyStaff)?.semitones ?? 0));
    return LilyPondScore._(
      engraving: engraving,
      musicXML: _MusicXmlWriter(this, starts, finish, sigs).write(),
      links: List.unmodifiable(links),
      keys: [
        for (final s in sigs)
          if (s.signature case final KeySignature k when s.record['l'] == keyStaff) (x: k.x, fifths: k.fifths),
      ],
      keyShift: keyShift,
      times: [
        for (final s in sigs)
          if (s.signature case final TimeSignature t when s.record['l'] == reference) t,
      ],
      barlineCommands: barlineCommands,
      timeCommands: timeCommands,
      referenceTop: staffAt[reference]!.top,
    );
  }

  /// What the frozen zone and the header draw instead, and what nothing does.
  static const _skipped = {
    'SystemStartBracket', 'SystemStartBrace', 'SystemStartBar', 'SystemStartSquare', 'SpanBar', 'SpanBarStub', //
    'InstrumentName', 'BarNumber', 'VerticalAxisGroup',
  };

  /// Its staff lines' y, by staff line key; the staves numbered in score order (a piano's or a
  /// harp's staves one part's), the parts in the order they stand.
  void _staves() {
    for (final g in groups) {
      if (g.kind != 'StaffSymbol' || !staffLines.contains(g.line)) continue;
      for (final s in g.shapes) {
        if (s is! LilyPath || !s.isHorizontalLine) continue;
        final y = s.points[1], x0 = math.min(s.points[0], s.points[6]), x1 = math.max(s.points[0], s.points[6]);
        final cap = s.flags & VBFlag.roundCap != 0 ? s.width / 2 : 0.0;
        final known = staffAt[g.line];
        final ys = <double>{...?_lineYs[g.line], y};
        _lineYs[g.line] = ys;
        staffAt[g.line] = (
          top: math.min(known?.top ?? y, y),
          bottom: math.max(known?.bottom ?? y, y),
          lines: ys.length,
          left: math.min(known?.left ?? x0 - cap, x0 - cap),
          right: math.max(known?.right ?? x1 + cap, x1 + cap),
          thickness: known?.thickness ?? s.width,
        );
      }
    }
    final ordered = [...staffAt.keys]..sort((a, b) => staffAt[a]!.top.compareTo(staffAt[b]!.top));
    final byPart = <int, List<int>>{};
    for (final line in ordered) {
      byPart.putIfAbsent(_partKey(line), () => []).add(line);
    }
    var n = 0;
    for (final MapEntry(key: key, value: staves) in byPart.entries) {
      parts.add((key: key, staves: staves));
      for (final line in staves) {
        staffNumber[line] = ++n;
        lineStaff[line] = n;
      }
    }
  }

  final _lineYs = <int, Set<double>>{};

  /// The part a staff is of: the piano (or grand) staff it is in, or itself.
  int _partKey(int line) {
    var k = contexts[line]?.parent ?? -1;
    while (k >= 0) {
      final c = contexts[k];
      if (c == null || c.name == 'Score') break;
      if (c.name == 'PianoStaff' || c.name == 'GrandStaff') return k;
      k = c.parent;
    }
    return line;
  }

  /// Each line that isn't a staff (lyrics, chord names, figures, dynamics) drawn with the staff
  /// it belongs to: the one above it, or below as its affinity says.
  void _lines() {
    final extent = <int, ui.Rect>{};
    for (final g in drawn.values) {
      if (g.line < 0 || staffNumber.containsKey(g.line)) continue;
      extent[g.line] = extent[g.line]?.expandToInclude(g.bounds) ?? g.bounds;
    }
    for (final MapEntry(key: line, value: box) in extent.entries) {
      final direction = switch (affinity[line]) { '1' || '1.0' => 1, '-1' || '-1.0' => -1, '0' || '0.0' => 1, _ => 0 };
      lineStaff[line] = _nearest(box.center.dy, direction: direction);
    }
  }

  /// The staff nearest [y]: with [direction] 1 the one above it (or about it), -1 below, else
  /// either.
  int _nearest(double y, {int direction = 0}) {
    int? best;
    var bestDistance = double.infinity;
    for (final MapEntry(key: line, value: at) in staffAt.entries) {
      final n = staffNumber[line];
      if (n == null) continue;
      if (direction == 1 && at.top > y) continue;
      if (direction == -1 && at.bottom < y) continue;
      final distance = y < at.top ? at.top - y : (y > at.bottom ? y - at.bottom : 0.0);
      if (distance < bestDistance) {
        best = n;
        bestDistance = distance;
      }
    }
    return best ?? (direction == 0 ? 1 : _nearest(y));
  }

  /// The staff a group is drawn with: its line's, or the nearest (a mark above the score: the
  /// top staff).
  int _staffOf(LilyGroup g) => lineStaff[g.line] ?? _nearest(g.bounds.center.dy);

  String? _sourceId(LilyGroup g) {
    final r = byGrob[g.id];
    if (r == null) return null;
    return switch (g.kind) {
      'MetronomeMark' => 'ly-tempo-${g.id}',
      'RehearsalMark' => 'ly-mark-${g.id}-reh',
      'TextScript' || 'TextMark' || 'SectionLabel' || 'TextSpanner' when '${r['text'] ?? ''}'.trim().isNotEmpty => 'ly-text-${g.id}',
      _ => null,
    };
  }

  /// The width LilyPond spaced [t] in, a run of [g]'s text: as far as the nearest of [g]'s
  /// shapes after it on its line (a run in another style, a tempo mark's note, a box's side); 0
  /// when there is none. A run drawn wider than LilyPond measured it, in another font, would
  /// run into what follows it. What starts in the run's first quarter em (an underline) isn't
  /// after it.
  static double _spaced(LilyGroup g, LilyText t) {
    if (t.anchor != 0) return 0;
    final line = t.bounds;
    var width = 0.0;
    for (final s in g.shapes) {
      final b = s.bounds;
      if (identical(s, t) || b.left < t.x + t.size / 4 || b.bottom <= line.top || b.top >= line.bottom) continue;
      if (width == 0 || b.left - t.x < width) width = b.left - t.x;
    }
    return width;
  }

  /// The groups in drawing order, each clef's octave mark (the 8 of a tenor's treble clef) right
  /// after it, with that clef's number: the frozen zone hides the opening clef's commands, all
  /// of them.
  List<(LilyGroup, int?)> _ordered() {
    final modifiers = <int, List<LilyGroup>>{};
    final taken = <int>{};
    final clefs = [for (final g in groups) if (g.kind == 'Clef' && g.shapes.isNotEmpty) g];
    for (final m in groups) {
      if (m.kind != 'ClefModifier' || m.shapes.isEmpty) continue;
      LilyGroup? best;
      var bestDistance = 3 * unit;
      for (final c in clefs) {
        if (c.line != m.line) continue;
        final distance = (c.bounds.center.dx - m.bounds.center.dx).abs();
        if (distance < bestDistance) {
          best = c;
          bestDistance = distance;
        }
      }
      if (best != null) {
        modifiers.putIfAbsent(best.id, () => []).add(m);
        taken.add(m.id);
      }
    }
    return [
      for (final g in groups)
        if (!taken.contains(g.id)) ...[(g, null), for (final m in modifiers[g.id] ?? const <LilyGroup>[]) (m, g.id)],
    ];
  }

  List<Frac> _measureStarts() {
    final starts = <Frac>{for (final r in measureRecords) _moment(r)}.toList()..sort();
    if (starts.isEmpty || starts.first > Frac.zero) starts.insert(0, Frac.zero);
    final last = end, first = starts.first;
    if (last != null) starts.removeWhere((s) => s >= last && s != first);
    return starts;
  }

  /// Where the piece ends: the end the data file gives, else after its last note.
  Frac _finish(List<Frac> starts) {
    var finish = end ?? starts.last;
    for (final r in records) {
      if (r['t'] != 'NoteHead' && r['t'] != 'Rest') continue;
      final m = _moment(r) + (_whole(r['d']) ?? Frac.zero);
      if (end == null && m > finish) finish = m;
    }
    return finish > starts.last ? finish : starts.last + Frac(1, 4);
  }

  /// Each moment a note (else a rest) starts, with the x its notes are drawn at (the middle of
  /// their left edges: a chord's second set off the stem doesn't move it), in time order.
  List<(Frac, double)> _onsets() {
    final notes = <Frac, List<double>>{}, rests = <Frac, List<double>>{};
    for (final r in records) {
      final into = switch (r['t']) { 'NoteHead' || 'TabNoteHead' => notes, 'Rest' => rests, _ => null };
      if (into == null || _grace(r) || r['cn'] == 'CueVoice') continue;
      final g = drawn[_int(r['c'])];
      if (g == null) continue;
      into.putIfAbsent(_moment(r), () => []).add(g.bounds.left);
    }
    double median(List<double> v) => (v..sort())[v.length ~/ 2];
    final out = <(Frac, double)>[
      for (final MapEntry(key: m, value: xs) in notes.entries) (m, median(xs)),
      for (final MapEntry(key: m, value: xs) in rests.entries)
        if (!notes.containsKey(m)) (m, median(xs)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return out;
  }

  /// The x of each bar's start and of the end: where the barline is drawn; where none is, before
  /// the bar's first note. The first bar starts after the opening clefs, keys and times.
  List<double> _boundaries(List<Frac> starts, Frac finish, List<(Frac, double)> onsets) {
    final barlines = <Frac, ui.Rect>{};
    for (final r in records) {
      if (r['t'] != 'BarLine') continue;
      final g = drawn[_int(r['c'])];
      if (g == null) continue;
      final m = _moment(r);
      barlines[m] = barlines[m]?.expandToInclude(g.bounds) ?? g.bounds;
    }
    final staffLeft = staffAt.values.fold(double.infinity, (l, s) => math.min(l, s.left));
    final staffRight = staffAt.values.fold(-double.infinity, (r, s) => math.max(r, s.right));
    double? firstOnsetFrom(Frac m) => onsets.where((o) => o.$1 >= m).firstOrNull?.$2;
    double? lastOnsetBefore(Frac m) => onsets.where((o) => o.$1 < m).lastOrNull?.$2;

    final xs = <double>[];
    // The first bar: after what is drawn before its first note at its start.
    final firstNote = firstOnsetFrom(starts.first) ?? staffRight;
    if (barlines[starts.first] case final bar?) {
      xs.add(bar.center.dx);
    } else {
      var opening = staffLeft;
      for (final r in records) {
        if (!const {'Clef', 'KeySignature', 'KeyCancellation', 'TimeSignature'}.contains(r['t']) || _moment(r) != starts.first) continue;
        final g = drawn[_int(r['c'])];
        if (g != null && g.bounds.left < firstNote) opening = math.max(opening, g.bounds.right);
      }
      xs.add(math.min(opening + unit / 2, firstNote - unit / 4));
    }
    for (final m in [...starts.skip(1), finish]) {
      final bar = barlines[m];
      double x;
      if (bar != null) {
        x = bar.center.dx;
      } else if (m == finish) {
        x = math.max(staffRight, (lastOnsetBefore(m) ?? xs.last) + unit);
      } else {
        final before = lastOnsetBefore(m), after = firstOnsetFrom(m);
        x = after != null
            ? after - math.min(unit, before == null ? unit : (after - before) / 2)
            : (before ?? xs.last) + 2 * unit;
      }
      xs.add(math.max(x, xs.last));
    }
    return xs;
  }

  /// Every clef, key and time signature: the first of each on a staff, then each change (LilyPond
  /// makes a clef and key at every barline, drawn only where a line would break: not changes).
  List<_Sig> _signatures(Map<int, ({int start, int count})> ranges, List<Frac> starts, List<double> xs) {
    final out = <_Sig>[];
    final lastClef = <int, String>{}, lastKey = <int, String>{}, lastTime = <int, String>{};
    double xAt(Frac m) {
      for (final (i, s) in starts.indexed) {
        if (s == m) return xs[i];
        if (s > m) return xs[math.max(0, i - 1)];
      }
      return xs.last;
    }

    // KeyCancellation positions: a mid-bar change to C major has no drawn KeySignature shapes,
    // only a KeyCancellation; use its x so the FrozenZone switches at the cancellation.
    final cancellations = <(int, Frac), double>{};
    for (final g in drawn.values) {
      if (g.kind != 'KeyCancellation') continue;
      if (byGrob[g.id] case final r?) {
        final key = (g.line, _moment(r));
        cancellations[key] = math.min(cancellations[key] ?? double.infinity, g.bounds.left);
      }
    }
    for (final r in records) {
      final kind = r['t'];
      if (kind != 'Clef' && kind != 'KeySignature' && kind != 'TimeSignature') continue;
      final line = _int(r['l']), n = staffNumber[line];
      if (n == null) continue;
      final c = _int(r['c']), m = _moment(r);
      final g = drawn[c], range = ranges[c] ?? (start: 0, count: 0);
      final x = g?.bounds.left ?? (kind == 'KeySignature' ? cancellations[(line, m)] : null) ?? (m == starts.first ? 0.0 : xAt(m));
      switch (kind) {
        case 'Clef':
          final said = '${r['glyph']} ${r['pos']} ${r['oct']}';
          if (lastClef[line] == said) continue;
          lastClef[line] = said;
          final glyph = '${r['glyph'] ?? ''}';
          final pos = _int(r['pos']), octave = _int(r['oct']);
          out.add(_Sig(
              r,
              m,
              ClefSignature(
                  staff: n,
                  x: x,
                  commandStart: range.start,
                  commandCount: range.count,
                  shape: switch (glyph) {
                    'clefs.GG' => ClefShape.gg,
                    _ when glyph.contains('percussion') => ClefShape.percussion,
                    _ when glyph.contains('tab') => ClefShape.tab,
                    _ when glyph.contains('F') || glyph.contains('fa') => ClefShape.f,
                    _ when glyph.contains('C') || glyph.contains('do') => ClefShape.c,
                    _ => ClefShape.g,
                  },
                  line: ((pos + 6) / 2).round(),
                  octave: (octave / 7).round())));
        case 'KeySignature':
          final said = '${r['alts']}';
          if (lastKey[line] == said) continue;
          lastKey[line] = said;
          out.add(_Sig(r, m, KeySignature(staff: n, x: x, commandStart: range.start, commandCount: range.count, fifths: _fifths(said))));
        case 'TimeSignature':
          // (Made again at a grace note's moment and its main note's.)
          final said = '${r['sig']} ${r['style']}';
          if (lastTime[line] == said) continue;
          lastTime[line] = said;
          final meter = _meter('${r['sig'] ?? ''}');
          if (meter == null) continue;
          final symbol = r['style'] == 'C' && meter.summands.length == 1
              ? switch ((meter.count, meter.unit)) { (4, 4) => 0xE08A, (2, 2) => 0xE08B, _ => null }
              : null;
          out.add(_Sig(
              r,
              m,
              TimeSignature(
                  staff: n,
                  x: x,
                  commandStart: range.start,
                  commandCount: range.count,
                  count: meter.count,
                  unit: meter.unit,
                  symbol: symbol,
                  summands: meter.summands)));
      }
    }
    return out;
  }

  /// The key a `keyAlterations` alist ("((3 . 1/2) (0 . 1/2))") is: sharps, else minus flats.
  static int _fifths(String alterations) {
    var sharps = 0, flats = 0;
    for (final m in RegExp(r'\((-?\d+) \. (-?[\d/.]+)\)').allMatches(alterations)) {
      final alter = _whole(m.group(2)!)?.toDouble() ?? double.tryParse(m.group(2)!) ?? 0;
      if (alter > 0) sharps++;
      if (alter < 0) flats++;
    }
    return flats == 0 ? sharps : (sharps == 0 ? -flats : sharps - flats);
  }

  /// A `time-signature` ("(3 . 4)", "((2 3) . 8)", "((3 8) (2 4))") as beats in its smallest
  /// unit: 3/8 + 2/4 is seven quavers, three and four.
  static ({int count, int unit, List<int> summands})? _meter(String text) {
    final fractions = <(int, int)>[];
    final simple = RegExp(r'^\((\d+) \. (\d+)\)$').firstMatch(text);
    final additive = RegExp(r'^\(\(([\d ]+)\) \. (\d+)\)$').firstMatch(text);
    if (simple != null) {
      fractions.add((int.parse(simple.group(1)!), int.parse(simple.group(2)!)));
    } else if (additive != null) {
      for (final n in additive.group(1)!.trim().split(RegExp(r'\s+'))) {
        fractions.add((int.parse(n), int.parse(additive.group(2)!)));
      }
    } else {
      for (final m in RegExp(r'\(([\d ]+)\)').allMatches(text)) {
        final numbers = [for (final n in m.group(1)!.trim().split(RegExp(r'\s+'))) int.parse(n)];
        if (numbers.length < 2) continue;
        for (final n in numbers.take(numbers.length - 1)) {
          fractions.add((n, numbers.last));
        }
      }
    }
    if (fractions.isEmpty || fractions.any((f) => f.$2 <= 0)) return null;
    final unit = fractions.map((f) => f.$2).reduce(math.max);
    final summands = [for (final (n, d) in fractions) n * unit ~/ d];
    return (count: summands.fold(0, (a, b) => a + b), unit: unit, summands: summands);
  }

  /// Parses a LilyPond `instrumentTransposition` pitch triple (`[octave, step, alter]`).
  static ({int semitones, int steps})? _parseTransposition(Object? t) {
    if (t is! List || t.length < 3) return null;
    final octave = _int(t[0]), step = _int(t[1]), alter = _whole(t[2])?.toDouble() ?? 0;
    final semitones = octave * 12 + const [0, 2, 4, 5, 7, 9, 11][step.clamp(0, 6)] + (alter * 2).round();
    return (semitones: semitones, steps: octave * 7 + step);
  }

  /// How a staff's instrument sounds against what is written (`\transposition`), from its
  /// first note: semitones and steps (a B♭ clarinet's -2 and -1); null for one in C.
  ({int semitones, int steps})? _transposition(int line) {
    for (final r in records) {
      if ((r['t'] != 'NoteHead' && r['t'] != 'TabNoteHead') || _int(r['l']) != line || r['cn'] == 'CueVoice') continue;
      final parsed = _parseTransposition(r['tr']);
      if (parsed == null) return null;
      return parsed.semitones == 0 ? null : parsed;
    }
    return null;
  }

  /// Every transposition change on [line] by bar (including bar 0 when transposing, and later
  /// mid-score instrument changes, even back to C).
  Map<int, ({int semitones, int steps})> _transpositions(int line, int Function(Frac) barOf) {
    final out = <int, ({int semitones, int steps})>{};
    ({int semitones, int steps}) current = (semitones: 0, steps: 0);
    var seenNote = false;
    for (final r in records) {
      if ((r['t'] != 'NoteHead' && r['t'] != 'TabNoteHead') || _int(r['l']) != line || r['cn'] == 'CueVoice') continue;
      final parsed = _parseTransposition(r['tr']) ?? (semitones: 0, steps: 0);
      final firstNote = !seenNote;
      seenNote = true;
      if (parsed.semitones == current.semitones && parsed.steps == current.steps) continue;
      final bar = firstNote ? 0 : barOf(_moment(r));
      out[bar] = parsed;
      current = parsed;
    }
    return out;
  }
}

/// The score as MusicXML: its titles, its parts and staves, bars, notes (voices, chords, ties, graces and
/// tuplets), clefs, keys, times and transpositions, tempo and rehearsal marks, texts, dynamics and
/// hairpins (cresc. and dim. in words too), repeats (and how many times each is played) and endings, and the jumps of its form: segni,
/// codas, To Coda, D.S., D.C. and Fine, as `<sound>`s in its first part ([ScoreForm] reads them).
class _MusicXmlWriter {
  _MusicXmlWriter(this.r, this.starts, this.finish, this.sigs);
  final _Reader r;
  final List<Frac> starts;
  final Frac finish;
  final List<_Sig> sigs;
  final out = StringBuffer();
  late final int divisions = _divisions();

  int _bar(Frac m) {
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= m) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  Frac _next(int bar) => bar + 1 < starts.length ? starts[bar + 1] : finish;

  /// The bar that ends at [m] (the one [m] is inside, when it is no bar's start).
  int _endingAt(Frac m) {
    if (m >= finish) return starts.length - 1;
    final bar = _bar(m);
    return starts[bar] == m ? math.max(0, bar - 1) : bar;
  }

  /// Where the score's repeats start and end, by bar, as LilyPond says (whatever is drawn there):
  /// how many start with each (one in another can start with it), and the times each ending with
  /// it is played (2 unless more), the innermost first. Of a repeat with alternatives, each that
  /// goes back ends it; one played once (`\repeat volta 1`) none. One starting inside a bar starts
  /// with that bar, or with the next where another ends in it before. A repeat sign LilyPond says
  /// nothing of (one drawn with `\bar`) starts or ends one of its own.
  late final _repeatBars = () {
    // Each repeat's ends, as LilyPond heard them (in time order): one with alternatives is told
    // from another starting with it by its alternatives' numbers, on from its last end's.
    final repeats = <(Frac?, List<_Rec>)>[], latest = <Frac, int>{};
    for (final rec in r.form) {
      if (rec['t'] != 'repeat') continue;
      final from = _whole(rec['from']), alt = rec['alt'];
      final k = from == null ? null : latest[from];
      final before = k == null ? null : repeats[k].$2.last['alt'];
      if (k != null && alt is int && before is int && alt > before) {
        repeats[k].$2.add(rec);
        continue;
      }
      if (from != null) latest[from] = repeats.length;
      repeats.add((from, [rec]));
    }
    final starting = <int, int>{}, saidStarts = <int>{}, saidEnds = <int>{};
    final ends = <int, List<({Frac? from, bool alt, int order, int times})>>{};
    var order = 0;
    for (final (from, recs) in repeats) {
      final back = <(int, int)>[];
      for (final rec in recs) {
        final bar = _endingAt(_Reader._moment(rec));
        saidEnds.add(bar);
        if (rec['ret'] case final int ret when ret > 0) back.add((bar, ret + 1));
      }
      int? start;
      if (from != null) {
        start = _bar(from);
        if (starts[start] != from &&
            r.form.any((e) => e['t'] == 'repeat' && (e['ret'] is int && (e['ret'] as int) > 0) &&
                _Reader._moment(e) > starts[start!] && _Reader._moment(e) <= from)) {
          start = math.min(start + 1, _endingAt(_Reader._moment(recs.last)));
        }
        saidStarts.add(start);
      }
      if (back.isEmpty) continue; // played once
      if (start != null) starting[start] = (starting[start] ?? 0) + 1;
      for (final (bar, times) in back) {
        ends.putIfAbsent(bar, () => []).add((from: start == null ? null : from, alt: recs.first['alt'] is int, order: order++, times: times));
      }
    }
    for (final rec in r.records) {
      if (rec['t'] != 'BarLine') continue;
      final glyph = '${rec['glyph'] ?? ''}', m = _Reader._moment(rec);
      final bar = starts.indexOf(m);
      if (glyph.endsWith(':') && bar >= 0 && !saidStarts.contains(bar)) starting.putIfAbsent(bar, () => 1);
      if (!glyph.startsWith(':')) continue;
      final at = m == finish ? starts.length - 1 : math.max(0, bar < 0 ? _bar(m) : bar - 1);
      if (!saidEnds.contains(at)) ends.putIfAbsent(at, () => [(from: null, alt: false, order: order++, times: 2)]);
    }
    // the innermost first: the one starting last; of two starting together, one with alternatives
    // (the other ends after them)
    int inner(({Frac? from, bool alt, int order, int times}) a, ({Frac? from, bool alt, int order, int times}) b) =>
        a.from != b.from
            ? (b.from == null ? -1 : a.from == null ? 1 : b.from!.compareTo(a.from!))
            : a.alt != b.alt
                ? (a.alt ? -1 : 1)
                : a.order.compareTo(b.order);
    return (
      starting: starting,
      ending: {for (final MapEntry(key: bar, value: list) in ends.entries) bar: [for (final e in list..sort(inner)) e.times]},
    );
  }();

  /// The volta brackets, each its first and last bar and its numbers ("1.", "2. 3.", "1.–3."):
  /// those in another's (a repeat with alternatives of its own in an alternative) apart, as
  /// MusicXML's endings don't nest ([ScoreForm.endingsField] says them); one drawn on more than
  /// one staff (a `Volta_engraver` in each) once.
  late final _voltas = () {
    final all = <({_Rec rec, int first, int last, Set<int> numbers, Frac from, Frac to})>[];
    for (final rec in r.records) {
      if (rec['t'] != 'VoltaBracket') continue;
      final first = _bar(_Reader._moment(rec)), end = r.spanEnds[_Reader._int(rec['c'])];
      final numbers = <int>{};
      for (final m in RegExp(r'(\d+)(?:\.?\s*[-–]\s*(\d+))?').allMatches('${rec['text'] ?? ''}')) {
        final from = int.tryParse(m[1]!);
        if (from == null) continue;
        for (var n = from; n <= math.min(int.tryParse(m[2] ?? '') ?? from, from + 32); n++) {
          numbers.add(n);
        }
      }
      final v = (
        rec: rec,
        first: first,
        last: end == null ? starts.length - 1 : math.max(first, _bar(end - Frac(1, 1 << 20))),
        numbers: numbers.isEmpty ? {1} : numbers,
        from: _Reader._moment(rec),
        to: end ?? finish,
      );
      if (!all.any((o) => o.from == v.from && o.to == v.to && o.numbers.length == v.numbers.length && o.numbers.containsAll(v.numbers))) all.add(v);
    }
    // (in another by the time it is played over: two in one bar, a pickup's 1. and the 2. after
    // it, LilyPond's alternatives starting at one place in the bar, are one after the other)
    bool inOther(({_Rec rec, int first, int last, Set<int> numbers, Frac from, Frac to}) v) =>
        all.any((o) => o.from <= v.from && v.to <= o.to && (o.from < v.from || v.to < o.to));
    return (outer: [for (final v in all) if (!inOther(v)) v], inner: [for (final v in all) if (inOther(v)) v]);
  }();

  /// The jumps of the score's form, by bar: the segni and codas a bar starts with (by name), the
  /// To Coda, D.S. (the segno's name) and D.C. at a bar's end, and the Fine a jump ends at (one
  /// folded into a repeat's music, `\volta 2 \fine`, LilyPond's al Fine, the time that repeat
  /// plays it last: [fineTimes]); of a D.S. or D.C. taken more than once (`\repeat segno 3`,
  /// "D.S. 2 V."), how many times, its To Coda's taken the time after; the bars a `\repeat segno`
  /// plays again (where it goes back to, to its D.S. or D.C.), their repeats played each time, as
  /// LilyPond unfolds it; and where playing may stop short of the end ([stops]: at a Fine, or
  /// where a D.S. whose last alternative is `\fine` leaves).
  ///
  /// A `\repeat segno` says where it goes back to, and, of one with alternatives, a coda mark
  /// inside it is where its last time leaves for what follows them (the coda), or, when its last
  /// alternative is `\fine`, where it stops (one with none is played whole each time, a coda mark
  /// written in it a mark). A coda mark of no such repeat is a coda; of two with one number, the
  /// first is the To Coda. A jump written as words (`\jump "D.S."`) goes back to the start, or to
  /// the segno before it.
  late final _form = () {
    final segnos = <int, Set<String>>{}, codas = <int, Set<String>>{};
    final toCoda = <int, String>{}, dalSegno = <int, String>{};
    final daCapo = <int>{}, fine = <int>{};
    final times = <int, int>{}, codaTime = <int, int>{}, fineTimes = <int, int>{};
    final stops = <Frac>{};
    final again = <(int, int)>[];
    List<_Rec> of(String kind) =>
        [for (final rec in r.form) if (rec['t'] == kind) rec]..sort((a, b) => _Reader._moment(a).compareTo(_Reader._moment(b)));
    final segnoMarks = of('segno'), codaMarks = of('coda'), fines = of('fine');
    // Each segno by its place in time (two `\repeat segno`s' are both 1, and a D.S. goes back to
    // the first segno of its name); a coda by its number, a To Coda going on to the next one.
    final segnoNames = {for (final (k, s) in segnoMarks.indexed) s: 'segno${k + 1}'};
    for (final s in segnoMarks) {
      segnos.putIfAbsent(_bar(_Reader._moment(s)), () => {}).add(segnoNames[s]!);
    }
    final used = <_Rec>{};
    for (final (i, back0) in of('ds').indexed) {
      final at = _Reader._moment(back0), from = _whole(back0['from']);
      if (at <= Frac.zero) continue;
      final end = _endingAt(at);
      final back = switch (back0['ret']) { final int n when n > 1 => n, _ => 1 };
      if (back > 1) times[end] = back;
      again.add((from == null ? 0 : _bar(from), end));
      final segno = from != null
          ? segnoMarks.where((s) => _Reader._moment(s) == from).firstOrNull
          : segnoMarks.where((s) => _Reader._moment(s) < at).lastOrNull;
      if (segno != null) {
        dalSegno[end] = segnoNames[segno]!;
      } else if (from == null || from <= Frac.zero) {
        daCapo.add(end);
      } else {
        // Its segno not drawn: one where it goes back to.
        final n = 'segno-ds${i + 1}';
        segnos.putIfAbsent(_bar(from), () => {}).add(n);
        dalSegno[end] = n;
      }
      if (back0.containsKey('alt') && back0['alt'] == null) continue; // (data written before 'alt' was: as with one)
      final leave = codaMarks.where((c) => !used.contains(c) && _Reader._moment(c) > (from ?? Frac.zero) && _Reader._moment(c) < at).firstOrNull;
      if (leave == null) continue;
      used.add(leave);
      if (fines.any((f) => f['folded'] == true && _Reader._moment(f) == at)) {
        fine.add(_endingAt(_Reader._moment(leave)));
        stops.add(_Reader._moment(leave));
      } else if (at < finish) {
        final n = 'coda-ds${i + 1}';
        toCoda[_endingAt(_Reader._moment(leave))] = n;
        if (back > 1) codaTime[_endingAt(_Reader._moment(leave))] = back + 1;
        codas.putIfAbsent(_bar(at), () => {}).add(n);
      }
    }
    // A Fine; one folded into the music of a repeat or a \repeat segno (`\volta 2 \fine`), the
    // innermost it is in, taken the last time that plays it (one at a D.S., its last alternative,
    // is where the D.S.'s coda mark is: above).
    final goingBack = [for (final rec in [...of('repeat'), ...of('ds')]) if (_whole(rec['from']) case final from?) (rec: rec, from: from, to: _Reader._moment(rec))];
    for (final f in fines) {
      final at = _Reader._moment(f);
      if (at <= Frac.zero) continue;
      stops.add(at);
      if (f['folded'] != true) {
        fine.add(_endingAt(at));
        continue;
      }
      ({_Rec rec, Frac from, Frac to})? inside;
      for (final g in goingBack) {
        if (g.from > at || at >= g.to) continue;
        if (inside == null || g.from > inside.from || (g.from == inside.from && g.to < inside.to)) inside = g;
      }
      if (inside == null) continue;
      fine.add(_endingAt(at));
      fineTimes[_endingAt(at)] = switch (inside.rec['ret']) { final int n when n > 0 => n + 1, _ => 2 };
    }
    final byName = <String, List<_Rec>>{};
    for (final c in codaMarks) {
      if (!used.contains(c)) byName.putIfAbsent('coda${c['label'] is int ? c['label'] : 1}', () => []).add(c);
    }
    for (final MapEntry(key: n, value: marks) in byName.entries) {
      final first = _Reader._moment(marks.first);
      if (marks.length > 1 && first > Frac.zero) toCoda[_endingAt(first)] = n;
      for (final c in marks.length > 1 ? marks.skip(1) : marks) {
        codas.putIfAbsent(_bar(_Reader._moment(c)), () => {}).add(n);
      }
    }
    for (final jump in of('jump')) {
      final at = _Reader._moment(jump), words = '${jump['text'] ?? ''}'.toLowerCase();
      if (at <= Frac.zero) continue;
      if (RegExp(r'd\.\s*c\.|da\s+capo').hasMatch(words)) {
        daCapo.add(_endingAt(at));
      } else if (RegExp(r'd\.\s*s\.|dal\s+segno').hasMatch(words)) {
        if (segnoMarks.where((s) => _Reader._moment(s) < at).lastOrNull case final segno?) dalSegno[_endingAt(at)] = segnoNames[segno]!;
      }
    }
    return (
      segnos: segnos, codas: codas, toCoda: toCoda, dalSegno: dalSegno, daCapo: daCapo, fine: fine, times: times, codaTime: codaTime,
      fineTimes: fineTimes, again: again, stops: stops,
    );
  }();

  /// What the data file says of the bar that starts at a moment (the first, of several): looked
  /// up for every bar of every part.
  late final _measureAt = {for (final m in r.measureRecords.reversed) _Reader._moment(m): m};

  int _ticks(Frac q) => (q.toDouble() * 4 * divisions).round();

  int _divisions() {
    var lcm = 1;
    void take(Frac q) {
      final d = (q * Frac(4)).d;
      lcm = lcm ~/ lcm.gcd(d) * d;
    }

    for (final rec in r.records) {
      if (const {'NoteHead', 'TabNoteHead', 'Rest'}.contains(rec['t'])) {
        if (_whole(rec['d']) case final d?) take(d);
        take(_Reader._moment(rec));
      }
      if (lcm > 1 << 20) return 10080;
    }
    for (final s in starts) {
      take(s);
    }
    take(finish);
    return lcm > 1 << 20 ? 10080 : lcm;
  }

  String write() {
    final parts = r.parts;
    // Each voice: its part (that of the staff it first plays on) and its events.
    final partOfStaff = <int, int>{};
    for (final (i, p) in parts.indexed) {
      for (final line in p.staves) {
        partOfStaff[line] = i;
      }
    }
    final voices = <int, ({int part, List<_Rec> events})>{};
    for (final rec in r.records) {
      if (!const {'NoteHead', 'TabNoteHead', 'Rest', 'MultiMeasureRest'}.contains(rec['t'])) continue;
      final line = _Reader._int(rec['l']);
      final part = partOfStaff[line];
      if (part == null) continue;
      voices.putIfAbsent(_Reader._int(rec['k']), () => (part: part, events: [])).events.add(rec);
    }
    // A percent repeat's copy (`\repeat percent`: a sign drawn in place of its notes) played as
    // what it repeats, the time before it, the earliest first: the notes and rests written in its
    // repeat, whichever voice has them (curator.ly's number of the repeat with them, its sign's
    // by where in its voice the repeat starts, or where none starts there, \partCombine's parts
    // playing in a voice of their own, of those as long starting as far before it whose notes are
    // on its staff, one another sign there hasn't; else those of the voice that has the sign); its
    // notes tied as theirs are to and from notes copied with them (not a tie into the time
    // copied, from before it), and one written tied at its end to the note after it, the same
    // pitch in its voice (none drawn: the music engraved has no note there to end it). Where
    // each note's ties are: its own, or as a copy's were copied.
    final at = <int, Frac>{
      for (final rec in r.records)
        if (const {'NoteHead', 'TabNoteHead'}.contains(rec['t'])) _Reader._int(rec['c']): _Reader._moment(rec),
    };
    Frac? tied(_Rec e, String field, Map<int, int> ties) => e.containsKey(field) ? _whole(e[field]) : at[ties[_Reader._int(e['c'])]];
    final percents = [
      for (final rec in r.records)
        if (const {'PercentRepeat', 'DoublePercentRepeat', 'RepeatSlash', 'DoubleRepeatSlash'}.contains(rec['t']))
          if ((_whole(rec['from']), _whole(rec['len'])) case (final from?, final len?) when len > Frac.zero) (rec: rec, from: from, len: len),
    ]..sort((a, b) => a.from.compareTo(b.from));
    final percentLines = <int, Set<int>>{}, taken = <(int, Frac)>{};
    for (final rec in r.records) {
      if (rec['pc'] case final List<Object?> ids) {
        for (final id in ids) {
          if (id is int) (percentLines[id] ??= {}).add(_Reader._int(rec['l']));
        }
      }
    }
    for (final p in percents) {
      final from = p.from - p.len, voice = _Reader._int(p.rec['k']), line = _Reader._int(p.rec['l']);
      bool within(_Rec e, Frac start) => _Reader._moment(e) >= start && _Reader._moment(e) < start + p.len;
      // (its repeat's: the last started where it repeats, or a copy before)
      bool repeats(({int voice, Frac at, Frac? len, int id}) s) => s.len == p.len && s.at <= from && ((from - s.at) / p.len).d == 1;
      final id = (r.percentStarts.where((s) => s.voice == voice && repeats(s)).lastOrNull ??
              r.percentStarts.where((s) => repeats(s) && !taken.contains((s.id, p.from)) && (percentLines[s.id]?.contains(line) ?? false)).lastOrNull)
          ?.id;
      if (id != null) taken.add((id, p.from));
      final copying = [
        if (id == null) ?voices[voice]?.events else for (final v in voices.values) v.events,
      ];
      String? copied(Frac? m) => m != null && m >= from && m < p.from ? '${m + p.len}' : null;
      for (final events in copying) {
        events.addAll([
          for (final e in [...events])
            if (within(e, from) && (id == null || (e['pc'] is List && (e['pc'] as List).contains(id))))
              {...e, 'm': '${_Reader._moment(e) + p.len}', 'tf': copied(tied(e, 'tf', r.tiedFrom)), 'tt': copied(tied(e, 'tt', r.tiedTo))},
        ]);
      }
    }
    bool samePitch(Object? a, Object? b) {
      if (identical(a, b)) return true;
      if (a is! List || b is! List || a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }
    for (final v in voices.values) {
      final events = v.events;
      final byMoment = <Frac, List<int>>{};
      for (final (k, e) in events.indexed) {
        (byMoment[_Reader._moment(e)] ??= []).add(k);
      }
      for (final (k, e) in events.indexed) {
        if (e['tie'] != 1 || _Reader._grace(e) || tied(e, 'tt', r.tiedTo) != null) continue;
        final end = _Reader._moment(e) + (_whole(e['d']) ?? Frac.zero);
        final candidates = byMoment[end];
        if (candidates == null) continue;
        int? nextIdx;
        for (final idx in candidates) {
          final cand = events[idx];
          if (cand['t'] == e['t'] && samePitch(cand['p'], e['p'])) {
            nextIdx = idx;
            break;
          }
        }
        if (nextIdx == null || tied(events[nextIdx], 'tf', r.tiedFrom) != null) continue;
        final nextEv = events[nextIdx];
        events[k] = {...e, 'tf': tied(e, 'tf', r.tiedFrom)?.toString(), 'tt': '$end'};
        events[nextIdx] = {...nextEv, 'tf': '${_Reader._moment(e)}', 'tt': tied(nextEv, 'tt', r.tiedTo)?.toString()};
      }
    }

    out.write('<?xml version="1.0" encoding="UTF-8"?>\n<score-partwise version="4.0">\n');
    _titles();
    out.write('<part-list>\n');
    final chains = [for (final p in parts) _groups(p.key, p.staves.first)];
    var open = <int>[];
    var number = 0;
    final numbers = <int, int>{};
    for (final (i, p) in parts.indexed) {
      final chain = chains[i];
      var common = 0;
      while (common < open.length && common < chain.length && open[common] == chain[common]) {
        common++;
      }
      for (final g in open.sublist(common).reversed) {
        out.write('<part-group type="stop" number="${numbers[g]}"/>\n');
      }
      for (final g in chain.sublist(common)) {
        numbers[g] = ++number;
        final name = r.contexts[g]?.name ?? '';
        out.write('<part-group type="start" number="${numbers[g]}"><group-symbol>${name == 'GrandStaff' ? 'brace' : 'bracket'}'
            '</group-symbol><group-barline>${name == 'ChoirStaff' ? 'no' : 'yes'}</group-barline></part-group>\n');
      }
      open = chain;
      final (name, short) = _names(p.key, p.staves);
      out.write('<score-part id="P${i + 1}"><part-name>${xmlEscaped(name)}</part-name>'
          '${short.isEmpty ? '' : '<part-abbreviation>${xmlEscaped(short)}</part-abbreviation>'}</score-part>\n');
    }
    for (final g in open.reversed) {
      out.write('<part-group type="stop" number="${numbers[g]}"/>\n');
    }
    out.write('</part-list>\n');

    for (final (i, p) in parts.indexed) {
      _part(i, p, [for (final MapEntry(key: k, value: v) in voices.entries) if (v.part == i) (key: k, events: v.events)]);
    }
    out.write('</score-partwise>\n');
    return out.toString();
  }

  /// The score's titles: the work (its title and opus), the movement (the score's piece) and who
  /// made it.
  void _titles() {
    String said(String field) => '${r.titles?[field] ?? ''}'.trim();
    final title = said('title'), opus = said('opus'), piece = said('piece');
    if (title.isNotEmpty || opus.isNotEmpty) {
      out.write('<work>${opus.isEmpty ? '' : '<work-number>${xmlEscaped(opus)}</work-number>'}'
          '${title.isEmpty ? '' : '<work-title>${xmlEscaped(title)}</work-title>'}</work>\n');
    }
    if (piece.isNotEmpty) out.write('<movement-title>${xmlEscaped(piece)}</movement-title>\n');
    final creators = [
      for (final (field, type) in const [('composer', 'composer'), ('arranger', 'arranger'), ('poet', 'poet'), ('lyricist', 'lyricist')])
        if (said(field) case final name when name.isNotEmpty) '<creator type="$type">${xmlEscaped(name)}</creator>',
    ];
    // where more repeats start or end at a bar than its barlines can say (one in another)
    final repeats = ScoreForm.repeatsText({
      for (final bar in {..._repeatBars.starting.keys, ..._repeatBars.ending.keys})
        bar: (starting: _repeatBars.starting[bar] ?? 0, ending: _repeatBars.ending[bar] ?? const []),
    });
    // and endings in another's
    final endings = ScoreForm.endingsText([for (final v in _voltas.inner) (first: v.first, last: v.last, numbers: v.numbers)]);
    // and the order it is played in, as LilyPond unfolds it
    final order = _unfoldedOrder();
    final fields = [
      if (repeats != null) '<miscellaneous-field name="${ScoreForm.repeatsField}">$repeats</miscellaneous-field>',
      if (endings != null) '<miscellaneous-field name="${ScoreForm.endingsField}">$endings</miscellaneous-field>',
      if (order != null) '<miscellaneous-field name="${ScoreForm.orderField}">${order.join(' ')}</miscellaneous-field>',
    ];
    final misc = fields.isEmpty ? '' : '<miscellaneous>${fields.join()}</miscellaneous>';
    if (creators.isNotEmpty || misc.isNotEmpty) out.write('<identification>${creators.join()}$misc</identification>\n');
  }

  /// The bars in the order LilyPond plays them, as it unfolds the piece (curator.ly's run of it
  /// unfolded, its notes and rests numbered: each heard where it is played); null where that
  /// can't say: no such run (a piece of no repeats), a jump in words (LilyPond doesn't take one),
  /// voices that don't keep together (a repeat in one, the music written once in another), a run
  /// not starting where the piece does or not ending where it does (or at a Fine), one going back
  /// where no repeat or D.S. of the score goes back, or on where nothing of its form is.
  List<int>? _unfoldedOrder() {
    final end = r.end;
    if (end == null || r.unfolded.isEmpty || r.form.any((f) => f['t'] == 'jump')) return null;
    // where each note and rest is in the score (a multi-measure rest drawn in each of its bars,
    // where it starts), and how long it is heard (a grace note, no time)
    final folded = <int, List<Frac>>{}, long = <int, Frac>{}, lasts = <int, Frac>{};
    for (final rec in r.records) {
      if (!const {'NoteHead', 'TabNoteHead', 'Rest', 'MultiMeasureRest'}.contains(rec['t'])) continue;
      if (rec['i'] case final int id) {
        (folded[id] ??= []).add(_Reader._moment(rec));
        if (rec['t'] == 'MultiMeasureRest') long[id] = _whole(rec['d']) ?? Frac.zero;
        lasts[id] ??= _Reader._grace(rec) ? Frac.zero : (_whole(rec['d']) ?? Frac.zero);
      }
    }
    folded.updateAll((id, at) {
      final kept = <Frac>[];
      for (final m in {...at}.toList()..sort()) {
        if (long[id] case final length? when kept.isNotEmpty && m < kept.last + length) continue;
        kept.add(m);
      }
      return kept;
    });
    // Where playing may go elsewhere: back only as a repeat or a D.S. of the score goes (from its
    // end to its start), on from and to where its form says something (a repeat's end or start, a
    // bracket's, a mark), else a barline.
    final back = <(Frac, Frac)>{}, marks = <Frac>{Frac.zero, finish};
    for (final f in r.form) {
      final m = _whole(f['m']), from = _whole(f['from']);
      if (m != null) marks.add(m);
      if (from != null) marks.add(from);
      if (m != null && from != null && (f['t'] == 'repeat' || f['t'] == 'ds')) back.add((m, from));
    }
    for (final v in [..._voltas.outer, ..._voltas.inner]) {
      marks.addAll([v.from, v.to]);
    }
    final barlines = {...starts, finish};
    int likely(Frac from, Frac to) => back.contains((from, to))
        ? 3
        : to < from
            ? 0
            : marks.contains(from) && marks.contains(to)
                ? 2
                : (marks.contains(from) || barlines.contains(from)) && (marks.contains(to) || barlines.contains(to))
                    ? 1
                    : 0;
    // its run: of those that heard its notes, the one most did that it can follow
    final runs = [
      for (final MapEntry(key: k, value: heard) in r.unfolded.entries)
        if (heard.fold(0, (n, h) => n + h.$2.where(folded.containsKey).length) case final known when known > 0) (k, known),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    for (final (run, _) in runs) {
      if (_followed(r.unfolded[run]!, r.unfoldedEnds[run], {end, ..._form.stops}, folded, lasts, {...marks, ...barlines}, likely) case final order?) {
        return order;
      }
    }
    return null;
  }

  /// The bars run [heard] (ending at [runEnd]) plays of a score whose notes are [folded] (each
  /// heard [lasts] long), stopping at one of [ends] (its end, or a Fine), each place it goes
  /// elsewhere (from and to one of [places]) as [likely] as can be (0: it can't); null where it
  /// can't be followed.
  List<int>? _followed(List<(Frac, List<int>)> heard, Frac? runEnd, Set<Frac> ends, Map<int, List<Frac>> folded, Map<int, Frac> lasts,
      Set<Frac> places, int Function(Frac from, Frac to) likely) {
    if (runEnd == null) return null;
    // Where playing goes on elsewhere in the score: the moment of the run, and how far the
    // score's is from it. Each note heard where it is in the score (one heard again, as a
    // repeat played unfolded is, there where the last left off, else where it is likeliest to go
    // from there, else at its turn); all those heard at a moment agree. It goes there between
    // the end of the last note heard and the next, where it is likeliest to (a time heard with
    // no note drawn, a spacer's, before or after it).
    final turns = <int, int>{};
    final moves = <(Frac, Frac)>[];
    Frac? offset;
    var reach = Frac.zero;
    for (final (u, ids) in heard) {
      Set<Frac>? agreed;
      Frac? inTurn;
      var lasting = Frac.zero;
      for (final id in ids) {
        final at = folded[id];
        if (at == null || at.isEmpty) continue;
        final turn = turns[id] = (turns[id] ?? 0) + 1;
        final offsets = {for (final f in at) f - u};
        agreed = agreed == null ? offsets : agreed.intersection(offsets);
        inTurn ??= at[(turn - 1) % at.length] - u;
        if ((lasts[id] ?? Frac.zero) > lasting) lasting = lasts[id]!;
      }
      if (agreed == null) continue;
      if (agreed.isEmpty) return null;
      if (offset != null && agreed.contains(offset)) {
        if (u + lasting > reach) reach = u + lasting;
        continue;
      }
      if (offset == null) {
        if (!agreed.contains(Frac.zero)) return null;
        offset = Frac.zero;
        moves.add((Frac.zero, offset));
      } else {
        // of each place it may go, the moment it goes likeliest, and how likely
        final was = offset, from = reach < u ? reach : u;
        (Frac, Frac, int)? best;
        for (final to in agreed.toList()..sort()) {
          final candidates = {
            from,
            u,
            for (final p in places)
              for (final j in [p - was, p - to])
                if (j >= from && j <= u) j,
          };
          for (final j in candidates.toList()..sort()) {
            final how = likely(j + was, j + to);
            if (how == 0) continue;
            final better = best == null ||
                how > best.$3 ||
                (how == best.$3 && to != best.$2 && to == inTurn && best.$2 != inTurn) ||
                (how == best.$3 && to == best.$2 && j > best.$1);
            if (better) best = (j, to, how);
          }
        }
        if (best == null) return null;
        offset = best.$2;
        moves.add((best.$1, offset));
      }
      reach = u + lasting;
    }
    if (moves.isEmpty || !ends.contains(runEnd + moves.last.$2)) return null;
    // Its stretches' bars in turn (one going on in the bar the last left, past an ending in it:
    // that bar once).
    final order = <int>[];
    Frac? left;
    for (final (k, (u, d)) in moves.indexed) {
      final from = u + d, to = (k + 1 < moves.length ? moves[k + 1].$1 : runEnd) + d;
      if (from < Frac.zero || to > finish || from >= to) return null;
      var bar = _bar(from);
      if (left != null && order.isNotEmpty && order.last == bar && from >= left) bar++;
      for (final last = _endingAt(to); bar <= last; bar++) {
        order.add(bar);
      }
      left = to;
    }
    return order;
  }

  /// The groups (staff groups, choirs) a part stands in, outermost first.
  List<int> _groups(int partKey, int firstStaff) {
    final chain = <int>[];
    var k = r.contexts[partKey == firstStaff ? firstStaff : partKey]?.parent ?? -1;
    while (k >= 0) {
      final c = r.contexts[k];
      if (c == null || c.name == 'Score' || c.name == 'Global') break;
      if (c.name.endsWith('Group') || c.name.endsWith('Staff')) chain.add(k);
      k = c.parent;
    }
    return chain.reversed.toList();
  }

  /// A part's name and short name: its instrument name's, else its first staff's, else the
  /// name its context was given (`\new Staff = "violin"`).
  (String, String) _names(int partKey, List<int> staves) {
    String clean(Object? s) =>
        '${s ?? ''}'.trim().replaceAllMapped(RegExp(r'(\w) ([♭♯♮𝄫𝄪])'), (m) => '${m[1]}${m[2]}');
    for (final key in [partKey, ...staves]) {
      final name = r.records.where((rec) => rec['t'] == 'InstrumentName' && _Reader._int(rec['k']) == key).firstOrNull;
      if (name != null && clean(name['long']).isNotEmpty) return (clean(name['long']), clean(name['short']));
    }
    final id = r.contexts[partKey]?.id ?? '';
    return (id.startsWith(r'\') ? '' : id, '');
  }

  void _part(int index, ({int key, List<int> staves}) p, List<({int key, List<_Rec> events})> voices) {
    final staffIndex = {for (final (k, line) in p.staves.indexed) line: k + 1};
    final many = p.staves.length > 1;
    final first = index == 0;
    // Clefs, keys and times by bar: this part's staves' clefs, its first staff's keys and times.
    final changes = <int, List<_Sig>>{};
    for (final s in sigs) {
      final line = _Reader._int(s.record['l']);
      if (!staffIndex.containsKey(line)) continue;
      if (s.signature is! ClefSignature && line != p.staves.first) continue;
      changes.putIfAbsent(_bar(s.moment), () => []).add(s);
    }
    // The staff each line is drawn with, of this part's: its staves, and a line between them (a
    // piano's dynamics, `\new Dynamics`) by the staff it is drawn with.
    final numbered = {for (final (k, line) in p.staves.indexed) r.staffNumber[line]: k + 1};
    final saidOn = {
      ...staffIndex,
      for (final MapEntry(key: line, value: n) in r.lineStaff.entries)
        if (!r.staffNumber.containsKey(line)) line: ?numbered[n],
    };
    // What is said at a moment: marks above the score (in the first part), texts and dynamics.
    final directions = <int, List<_Rec>>{};
    final metronomeAt = <Frac>{};
    final lyricsByBar = <int, Map<(int, Frac), List<String>>>{};
    for (final rec in r.records) {
      final kind = rec['t'];
      final line = _Reader._int(rec['l']);
      if (kind == 'LyricText' && saidOn.containsKey(line)) {
        final text = '${rec['text'] ?? ''}'.trim();
        if (text.isNotEmpty) {
          final m = _Reader._moment(rec);
          ((lyricsByBar[_bar(m)] ??= {})[(saidOn[line]!, m)] ??= []).add(text);
        }
        continue;
      }
      final ours = switch (kind) {
        'MetronomeMark' || 'RehearsalMark' || 'TextMark' || 'SectionLabel' => first,
        'DynamicText' || 'TextScript' || 'TextSpanner' || 'Hairpin' || 'DynamicTextSpanner' => saidOn.containsKey(line),
        _ => false,
      };
      if (ours) {
        if (kind == 'MetronomeMark') metronomeAt.add(_Reader._moment(rec));
        directions.putIfAbsent(_bar(_Reader._moment(rec)), () => []).add(rec);
      }
    }
    if (first) {
      for (final rec in r.tempoRecords) {
        final m = _Reader._moment(rec);
        if (!metronomeAt.contains(m)) directions.putIfAbsent(_bar(m), () => []).add(rec);
      }
    }
    // Each hairpin's number (none two at once) and where it stops. One that says no end was
    // thrown away by LilyPond (never ended: "unterminated crescendo"), and isn't drawn.
    final wedges = <int, int>{}, wedgeStops = <int, List<(_Rec, Frac)>>{};
    final open = <(Frac, int)>[];
    for (final rec in [for (final list in directions.values) ...list]..sort((a, b) => _Reader._moment(a).compareTo(_Reader._moment(b)))) {
      if (rec['t'] != 'Hairpin' && rec['t'] != 'DynamicTextSpanner') continue;
      final start = _Reader._moment(rec), end = r.spanEnds[_Reader._int(rec['c'])];
      if (end == null) continue;
      open.removeWhere((w) => w.$1 <= start);
      var n = 1;
      while (open.any((w) => w.$2 == n)) {
        n++;
      }
      open.add((end, n));
      wedges[_Reader._int(rec['c'])] = n;
      wedgeStops.putIfAbsent(_bar(end), () => []).add((rec, end));
    }
    // The endings, one to a barline (MusicXML's say no more): brackets starting in one bar (a
    // pickup's 1. and the 2. after it, LilyPond's alternatives starting at one place in the bar)
    // one ending of all their numbers, to where the first of them ends (the repeat's end), the
    // bars after it played after the repeat
    final volta = <int, ({List<_Rec> recs, Set<int> numbers, int last})>{};
    for (final v in _voltas.outer) {
      final o = volta[v.first];
      volta[v.first] = o == null
          ? (recs: [v.rec], numbers: v.numbers, last: v.last)
          : (recs: [...o.recs, v.rec], numbers: {...o.numbers, ...v.numbers}, last: math.min(o.last, v.last));
    }
    String endingNumbers(Set<int> numbers) => (numbers.toList()..sort()).join(', ');
    final voltaStops = <int, String>{};
    for (final e in volta.values) {
      voltaStops.putIfAbsent(e.last, () => endingNumbers(e.numbers));
    }
    final forward = _repeatBars.starting.keys.toSet(), backward = _repeatBars.ending;
    final styles = <int, String>{};
    for (final rec in r.records) {
      if (rec['t'] == 'BarLine') {
        final glyph = '${rec['glyph'] ?? ''}', m = _Reader._moment(rec);
        final bar = starts.indexOf(m);
        final style = switch (glyph) { '|.' || ':|.' => 'light-heavy', '||' => 'light-light', _ => null };
        if (style != null) styles[m == finish ? starts.length - 1 : math.max(0, (bar < 0 ? _bar(m) + 1 : bar) - 1)] = style;
      }
    }
    // Each voice's events, by bar.
    final byBar = <int, Map<int, List<_Rec>>>{};
    for (final v in voices) {
      for (final e in v.events) {
        byBar.putIfAbsent(_bar(_Reader._moment(e)), () => {}).putIfAbsent(v.key, () => []).add(e);
      }
    }
    final voiceNumber = {for (final (k, v) in voices.indexed) v.key: k + 1};
    final transpositions = r._transpositions(p.staves.first, _bar);

    out.write('<part id="P${index + 1}">\n');
    for (var bar = 0; bar < starts.length; bar++) {
      final start = starts[bar], length = _next(bar) - start;
      final record = _measureAt[start];
      final pickup = bar == 0 && (_whole(record?['pos']) ?? Frac.zero) < Frac.zero;
      final number = pickup ? '0' : '${record?['bar'] ?? bar + 1}';
      out.write('<measure number="${xmlEscaped(number)}"${pickup ? ' implicit="yes"' : ''}>\n');
      if (forward.contains(bar) || volta.containsKey(bar)) {
        out.write('<barline location="left">');
        if (volta[bar] case final e?) {
          final text = [for (final v in e.recs) '${v['text'] ?? ''}'.trim()].where((t) => t.isNotEmpty).join(' ');
          out.write('<ending number="${endingNumbers(e.numbers)}" type="start">${xmlEscaped(text)}</ending>');
        }
        if (forward.contains(bar)) out.write('<repeat direction="forward"/>');
        out.write('</barline>\n');
      }
      if (first) {
        for (final n in _form.segnos[bar] ?? const <String>{}) {
          out.write('<sound segno="${xmlEscaped(n)}"/>\n');
        }
        for (final n in _form.codas[bar] ?? const <String>{}) {
          out.write('<sound coda="${xmlEscaped(n)}"/>\n');
        }
      }
      final here = changes[bar] ?? const <_Sig>[];
      final barTranspose = transpositions[bar];
      if (bar == 0 || here.isNotEmpty || barTranspose != null) {
        out.write('<attributes>');
        if (bar == 0) out.write('<divisions>$divisions</divisions>');
        for (final s in here) {
          if (s.signature case final KeySignature k) out.write('<key><fifths>${k.fifths}</fifths></key>');
        }
        for (final s in here) {
          if (s.signature case final TimeSignature t) {
            final symbol = switch (t.symbol) { 0xE08A => ' symbol="common"', 0xE08B => ' symbol="cut"', _ => '' };
            out.write('<time$symbol><beats>${t.summands.join('+')}</beats><beat-type>${t.unit}</beat-type></time>');
          }
        }
        if (bar == 0 && many) out.write('<staves>${p.staves.length}</staves>');
        for (final s in here) {
          if (s.signature case final ClefSignature c) {
            final k = staffIndex[_Reader._int(s.record['l'])]!;
            final sign = switch (c.shape) {
              ClefShape.f => 'F',
              ClefShape.c => 'C',
              ClefShape.percussion => 'percussion',
              ClefShape.tab => 'TAB',
              _ => 'G',
            };
            final line = c.shape == ClefShape.percussion || c.shape == ClefShape.tab ? '' : '<line>${c.line}</line>';
            final octave = c.octave == 0 ? '' : '<clef-octave-change>${c.octave}</clef-octave-change>';
            out.write('<clef${many ? ' number="$k"' : ''}><sign>$sign</sign>$line$octave</clef>');
          }
        }
        if (barTranspose != null) {
          final octaves = barTranspose.semitones ~/ 12;
          out.write('<transpose><diatonic>${barTranspose.steps - 7 * octaves}</diatonic>'
              '<chromatic>${barTranspose.semitones - 12 * octaves}</chromatic>'
              '${octaves == 0 ? '' : '<octave-change>$octaves</octave-change>'}</transpose>');
        }
        out.write('</attributes>\n');
      }
      // What is said and where hairpins stop, in time: a hairpin's stop before another's start at
      // its moment, which may have its number.
      final said = [
        for (final d in directions[bar] ?? const <_Rec>[]) (at: _Reader._moment(d), d: d, stop: false),
        for (final (d, end) in wedgeStops[bar] ?? const <(_Rec, Frac)>[]) (at: end, d: d, stop: true),
      ];
      final order = [for (var k = 0; k < said.length; k++) k]..sort((a, b) {
          final (x, y) = (said[a], said[b]);
          if (x.at.compareTo(y.at) case final c when c != 0) return c;
          if (x.stop != y.stop && !identical(x.d, y.d)) return x.stop ? -1 : 1;
          return a - b;
        });
      for (final k in order) {
        final (:at, :d, :stop) = said[k];
        if (!stop) {
          _direction(d, start, saidOn, many, wedge: wedges[_Reader._int(d['c'])]);
          continue;
        }
        final offset = _ticks(at - start);
        out.write('<direction><direction-type><wedge type="stop" number="${wedges[_Reader._int(d['c'])]}"/></direction-type>'
            '${offset > 0 ? '<offset>$offset</offset>' : ''}${_staff(d, saidOn, many)}</direction>\n');
      }
      var cursor = 0;
      final played = byBar[bar] ?? const {};
      final barLyrics = lyricsByBar[bar];
      for (final v in voices) {
        final events = played[v.key];
        if (events == null) continue;
        if (cursor > 0) {
          out.write('<backup><duration>$cursor</duration></backup>\n');
          cursor = 0;
        }
        cursor = _voice(events, start, length, voiceNumber[v.key]!, staffIndex, many, barLyrics);
      }
      if (first) {
        final times = switch (_form.times[bar]) { final n? => ' time-only="${[for (var k = 1; k <= n; k++) k].join(', ')}"', null => '' };
        if (_form.toCoda[bar] case final n?) {
          out.write('<sound tocoda="${xmlEscaped(n)}"${switch (_form.codaTime[bar]) { final t? => ' time-only="$t"', null => '' }}/>\n');
        }
        if (_form.fine.contains(bar)) out.write('<sound fine="yes"${switch (_form.fineTimes[bar]) { final t? => ' time-only="$t"', null => '' }}/>\n');
        if (_form.dalSegno[bar] case final n?) out.write('<sound dalsegno="${xmlEscaped(n)}"$times/>\n');
        if (_form.daCapo.contains(bar)) out.write('<sound dacapo="yes"$times/>\n');
      }
      final stop = voltaStops[bar];
      if (backward.containsKey(bar) || stop != null || styles.containsKey(bar)) {
        out.write('<barline location="right">');
        if (styles[bar] case final style?) out.write('<bar-style>$style</bar-style>');
        if (stop != null) out.write('<ending number="$stop" type="${backward.containsKey(bar) ? 'stop' : 'discontinue'}"/>');
        // (the outermost's times: those of each, where more than one ends, in <identification>)
        if (backward[bar]?.last case final times?) {
          final again = _form.again.any((a) => a.$1 <= bar && bar <= a.$2) ? ' after-jump="yes"' : '';
          out.write('<repeat direction="backward"${times > 2 ? ' times="$times"' : ''}$again/>');
        }
        out.write('</barline>\n');
      }
      out.write('</measure>\n');
    }
    out.write('</part>\n');
  }

  /// Which of a part's staves [d] is on, where it has several.
  static String _staff(_Rec d, Map<int, int> staffIndex, bool many) =>
      many && staffIndex[_Reader._int(d['l'])] != null ? '<staff>${staffIndex[_Reader._int(d['l'])]}</staff>' : '';

  /// What [d] says where it is in the bar from [start]: a hairpin by its [wedge] number.
  void _direction(_Rec d, Frac start, Map<int, int> staffIndex, bool many, {int? wedge}) {
    final c = _Reader._int(d['c']);
    final offset = _ticks(_Reader._moment(d) - start);
    final at = offset > 0 ? '<offset>$offset</offset>' : '';
    final staff = _staff(d, staffIndex, many);
    final text = '${d['text'] ?? ''}'.trim();
    switch (d['t']) {
      case 'MetronomeMark':
        final unit = _whole(d['unit']);
        final count = double.tryParse(RegExp(r'[\d.]+').firstMatch('${d['count'] ?? ''}')?.group(0) ?? '');
        if (text.isEmpty && (unit == null || count == null)) return;
        out.write('<direction placement="above" id="ly-tempo-$c">');
        if (text.isNotEmpty) out.write('<direction-type><words>${xmlEscaped(text)}</words></direction-type>');
        final beat = unit == null ? null : _beatUnit(unit);
        if (beat != null && count != null) {
          out.write('<direction-type><metronome><beat-unit>${beat.$1}</beat-unit>${'<beat-unit-dot/>' * beat.$2}'
              '<per-minute>${_number(count)}</per-minute></metronome></direction-type>');
        }
        out.write(at);
        if (unit != null && count != null) out.write('<sound tempo="${_number(count * unit.toDouble() * 4)}"/>');
        out.write('</direction>\n');
      case 'RehearsalMark':
        if (text.isEmpty) return;
        out.write('<direction placement="above" id="ly-mark-$c"><direction-type><rehearsal>${xmlEscaped(text)}</rehearsal>'
            '</direction-type>$at</direction>\n');
      case 'tempo':
        final wpm = _whole(d['wpm'])?.toDouble() ?? (d['wpm'] is num ? (d['wpm'] as num).toDouble() : double.tryParse('${d['wpm'] ?? ''}'.trim()));
        if (wpm == null || !wpm.isFinite || wpm <= 0) return;
        out.write('<direction>$at<sound tempo="${_number(wpm * 4)}"/></direction>\n');
      case 'TextScript' || 'TextMark' || 'SectionLabel':
        if (text.isEmpty) return;
        out.write('<direction placement="above" id="ly-text-$c"><direction-type><words>${xmlEscaped(text)}</words></direction-type>'
            '$at$staff</direction>\n');
      case 'TextSpanner':
        if (text.isEmpty) return;
        out.write('<direction placement="above" id="ly-text-$c"><direction-type><words>${xmlEscaped(text)}</words></direction-type>'
            '<direction-type><dashes type="start"/></direction-type>$at$staff</direction>\n');
      case 'Hairpin' || 'DynamicTextSpanner':
        if (wedge == null) return;
        out.write('<direction placement="below"><direction-type><wedge type="${d['grow'] == -1 ? 'diminuendo' : 'crescendo'}" '
            'number="$wedge"/></direction-type>$at$staff</direction>\n');
      case 'DynamicText':
        if (text.isEmpty) return;
        final mark = _dynamics.contains(text) ? '<$text/>' : '<other-dynamics>${xmlEscaped(text)}</other-dynamics>';
        out.write('<direction placement="below"><direction-type><dynamics>$mark</dynamics></direction-type>$at$staff</direction>\n');
    }
  }

  static const _dynamics = {
    'p', 'pp', 'ppp', 'pppp', 'ppppp', 'pppppp', 'f', 'ff', 'fff', 'ffff', 'fffff', 'ffffff', 'mp', 'mf', 'sf', 'sfp', 'sfpp', //
    'fp', 'rf', 'rfz', 'sfz', 'sffz', 'fz', 'n', 'pf', 'sfzp',
  };

  static String _number(double v) => plainNumber(v, digits: 2);

  /// The note value of a beat [unit] (whole notes) and its dots: 3/8 a dotted crotchet.
  static (String, int)? _beatUnit(Frac unit) {
    for (var dots = 0; dots <= 2; dots++) {
      // A value with dots is the plain one times (2 - 1/2^dots).
      final plain = unit.toDouble() / (2 - 1 / (1 << dots));
      final log = -(math.log(plain) / math.ln2);
      if ((log - log.round()).abs() < 1e-9 && _types.containsKey(log.round())) return (_types[log.round()]!, dots);
    }
    return null;
  }

  static const _types = {
    -2: 'long', -1: 'breve', 0: 'whole', 1: 'half', 2: 'quarter', 3: 'eighth', 4: '16th', 5: '32nd', 6: '64th', //
    7: '128th', 8: '256th', 9: '512th', 10: '1024th',
  };

  /// One voice's events in a bar from [start], set where they fall ([length] long); returns how
  /// far in the bar it has written.
  int _voice(List<_Rec> events, Frac start, Frac length, int voice, Map<int, int> staffIndex, bool many,
      Map<(int, Frac), List<String>>? barLyrics) {
    final sorted = [...events]..sort((a, b) {
        final m = _Reader._moment(a).compareTo(_Reader._moment(b));
        if (m != 0) return m;
        return (_whole(a['g']) ?? Frac.zero).compareTo(_whole(b['g']) ?? Frac.zero);
      });
    var cursor = 0;
    for (var i = 0; i < sorted.length;) {
      final head = sorted[i];
      final m = _Reader._moment(head), g = _whole(head['g']) ?? Frac.zero;
      final headCue = head['cn'] == 'CueVoice';
      var j = i + 1;
      final isRest = head['t'] == 'Rest' || head['t'] == 'MultiMeasureRest';
      while (!isRest &&
          j < sorted.length &&
          _Reader._moment(sorted[j]) == m &&
          (_whole(sorted[j]['g']) ?? Frac.zero) == g &&
          (sorted[j]['cn'] == 'CueVoice') == headCue &&
          sorted[j]['t'] != 'Rest' &&
          sorted[j]['t'] != 'MultiMeasureRest') {
        j++;
      }
      final chord = sorted.sublist(i, j);
      i = j;
      final grace = g != Frac.zero;
      final at = _ticks(m - start);
      if (at > cursor) {
        final staff = many ? '<staff>${staffIndex[_Reader._int(head['l'])] ?? 1}</staff>' : '';
        out.write('<forward><duration>${at - cursor}</duration><voice>$voice</voice>$staff</forward>\n');
        cursor = at;
      } else if (!grace && !headCue && at < cursor) {
        out.write('<backup><duration>${cursor - at}</duration></backup>\n');
        cursor = at;
      }
      var advance = 0;
      for (final (k, e) in chord.indexed) {
        final full = e['t'] == 'MultiMeasureRest';
        final cue = e['cn'] == 'CueVoice';
        var duration = _whole(e['d']) ?? length;
        if (full || duration > length) duration = length;
        final ticks = math.max(1, _ticks(duration));
        if (k == 0) advance = grace || cue ? 0 : ticks;
        out.write('<note>');
        if (grace) out.write('<grace/>');
        if (cue) out.write('<cue/>');
        if (k > 0) out.write('<chord/>');
        if (e['t'] == 'Rest' || full) {
          out.write(full ? '<rest measure="yes"/>' : '<rest/>');
        } else if (e['p'] case [final octave, final step, final alter]) {
          final o = _Reader._int(octave), s = _Reader._int(step).clamp(0, 6);
          final semis = (_whole(alter)?.toDouble() ?? 0) * 2;
          out.write('<pitch><step>${'CDEFGAB'[s]}</step>${semis == 0 ? '' : '<alter>${_number(semis)}</alter>'}'
              '<octave>${o + 4}</octave></pitch>');
        } else {
          // A drum: where it is drawn, read as in a treble clef (the middle line a B).
          final degree = 34 + _Reader._int(e['sp']);
          out.write('<unpitched><display-step>${'CDEFGAB'[degree % 7]}</display-step>'
              '<display-octave>${degree ~/ 7}</display-octave></unpitched>');
        }
        if (!grace) out.write('<duration>$ticks</duration>');
        final c = _Reader._int(e['c']);
        final stop = e.containsKey('tf') ? e['tf'] != null : r.tiedFrom.containsKey(c);
        final startTie = e.containsKey('tt') ? e['tt'] != null : r.tiedTo.containsKey(c);
        if (stop) out.write('<tie type="stop"/>');
        if (startTie) out.write('<tie type="start"/>');
        out.write('<voice>$voice</voice>');
        if (_types[_Reader._int(e['dl'])] case final type? when !full) {
          out.write('<type>$type</type>${'<dot/>' * math.max(0, _Reader._int(e['dd']))}');
        }
        if (_whole(e['ds']) case final scale? when scale != Frac.one && scale.n > 0) {
          out.write('<time-modification><actual-notes>${scale.d}</actual-notes><normal-notes>${scale.n}</normal-notes>'
              '</time-modification>');
        }
        final staffNum = staffIndex[_Reader._int(e['l'])] ?? 1;
        if (many) out.write('<staff>$staffNum</staff>');
        if (stop || startTie) {
          out.write('<notations>${stop ? '<tied type="stop"/>' : ''}${startTie ? '<tied type="start"/>' : ''}</notations>');
        }
        if (k == 0 && !grace && !cue && !isRest && barLyrics != null) {
          if (barLyrics.remove((staffNum, m)) case final syllables?) {
            for (final (vi, syl) in syllables.indexed) {
              out.write('<lyric number="${vi + 1}"><text>${xmlEscaped(syl)}</text></lyric>');
            }
          }
        }
        out.write('</note>\n');
      }
      cursor += advance;
    }
    return cursor;
  }
}

/// One of the scores a file of several (`\score`s, a `\book`'s movements) engraved: its place
/// in the file ([index], from 0), what its `\header` calls it ([title], [piece]: its own, else the
/// file's), its parts' names and how many bars it has.
typedef LilyPondEntry = ({int index, String title, String piece, List<String> parts, int bars});

/// What LilyPond engraved of a file with Curator's settings: each score in it, a page of the
/// drawing ([pages], one a score: the piece on one line) and its lines of the data file. A project
/// keeps one of them ([pick]), as the file's first score, which is what [LilyPondScore.read] reads
/// (a Curator before reads it so too), with which it was beside it.
class LilyPondBook {
  LilyPondBook._(this.scores, this._pages, this._lines, this._titles, this._picked, this._pickedTop);

  /// The scores, in the file's order.
  final List<LilyPondEntry> scores;

  final Map<int, String> _pages; // a score's place → its page
  final List<(int?, String)> _lines; // each line of the data file but titles, with the score it is of (null: none)
  final Map<int, String> _titles; // a score (its lines' number) → its titles' line
  final int? _picked; // the place of a kept score's (its lines' 0)
  final int? _pickedTop; // its 0-based layout-score position, preserved across selective re-engravings

  /// The data file's line saying which score a kept one was in its file (and optionally its 0-based
  /// layout-score position for selective re-engraving).
  static final _pickedLine = RegExp(r'^\{"t":"picked","s":-1,"index":(\d+)(?:,"top":(\d+))?\}$');
  static final _scoreOf = RegExp(r'^\{"t":"([^"]*)","s":(-?\d+)');
  static final _grob = RegExp(r'"c":(\d+)');
  static final _moment = RegExp(r'"m":"([^"]*)"');
  static final _drawn = RegExp(r'data-c="(\d+)"');

  /// Reads [pages] (each SVG page of LilyPond's, as it drew them) and [data], the lines Curator's
  /// settings wrote beside them; a score with no page of its own isn't one of [scores].
  factory LilyPondBook.read(List<String> pages, String data) {
    final lines = <(int?, String)>[], titleLines = <(int, String)>[];
    int? picked, pickedTop;
    final grobs = <int, int>{}; // a grob's number → its score
    for (final line in const LineSplitter().convert(data)) {
      if (_pickedLine.firstMatch(line) case final m?) {
        picked = int.parse(m[1]!);
        if (m[2] != null) pickedTop = int.parse(m[2]!);
        continue;
      }
      final m = _scoreOf.firstMatch(line);
      final score = m == null ? null : int.parse(m[2]!);
      if (m != null && m[1] == 'titles') {
        titleLines.add((score!, line));
        continue;
      }
      lines.add((score, line));
      if (score != null && score >= 0) {
        if (_grob.firstMatch(line) case final g?) grobs.putIfAbsent(int.parse(g[1]!), () => score);
      }
    }
    int place(int score) => picked != null && score == 0 ? picked : score;
    // A page is the score of what is drawn on it that has a line in the data file (not all has:
    // a ledger line's spanner, often drawn first, hasn't), the first of them: a score set in a
    // markup on it (`\markup \score`) is numbered after the one it is in.
    final byPlace = <int, String>{};
    for (final page in pages) {
      int? score;
      for (final d in _drawn.allMatches(page)) {
        if (grobs[int.parse(d[1]!)] case final s? when score == null || s < score) score = s;
      }
      if (score != null) byPlace.putIfAbsent(place(score), () => page);
    }
    final paged = [for (final s in {for (final (s, _) in lines) if (s != null && s >= 0) s}.toList()..sort()) if (byPlace.containsKey(place(s))) s];
    // The titles are written in turn, one a layout score LilyPond engraved. Pair them in order;
    // even if a score drew no page, keep the titles for the scores that did.
    titleLines.sort((a, b) => a.$1.compareTo(b.$1));
    final titles = <int, String>{
      for (final (k, s) in paged.indexed)
        if (k < titleLines.length) s: titleLines[k].$2,
    };
    final entries = <LilyPondEntry>[];
    for (final score in paged) {
      var title = '', piece = '';
      if (titles[score] case final line?) {
        if (_decoded(line) case final record?) {
          title = '${record['title'] ?? ''}'.trim();
          piece = '${record['piece'] ?? ''}'.trim();
        }
      }
      final parts = <String>[], bars = <String>{};
      String? end;
      for (final (s, line) in lines) {
        if (s != score) continue;
        if (line.startsWith('{"t":"measure"') || line.startsWith('{"t":"end"')) {
          final m = _moment.firstMatch(line)?[1] ?? '';
          line.startsWith('{"t":"end"') ? end = m : bars.add(m);
        } else if (line.startsWith('{"t":"InstrumentName"')) {
          if ('${_decoded(line)?['long'] ?? ''}'.trim() case final name when name.isNotEmpty && !parts.contains(name)) parts.add(name);
        }
      }
      // (A bar is said to start where the piece ends, too.)
      entries.add((index: place(score), title: title, piece: piece, parts: parts, bars: bars.length - (bars.contains(end) ? 1 : 0)));
    }
    return LilyPondBook._(entries, byPlace, lines, titles, picked, pickedTop);
  }

  static Map<Object?, Object?>? _decoded(String line) {
    try {
      return switch (jsonDecode(line)) { final Map<Object?, Object?> m => m, _ => null };
    } on FormatException {
      return null;
    }
  }

  /// Which score of its file a kept engraving's [data] is (0: the first, or the only one).
  static int pickedIn(String data) {
    for (final line in const LineSplitter().convert(data)) {
      if (_pickedLine.firstMatch(line) case final m?) return int.parse(m[1]!);
      if (line.startsWith('{"t":"') && !line.startsWith('{"t":"error"')) return 0; // (said first)
    }
    return 0;
  }

  /// The 0-based layout-score position of a kept engraving's [data] (used by CURATOR_LILYPOND_SCORE
  /// to re-engrave only that movement in a multi-score file); falls back to [pickedIn].
  static int layoutPositionIn(String data) {
    for (final line in const LineSplitter().convert(data)) {
      if (_pickedLine.firstMatch(line) case final m?) return int.parse(m[2] ?? m[1]!);
      if (line.startsWith('{"t":"') && !line.startsWith('{"t":"error"')) return 0;
    }
    return 0;
  }

  /// The score at [index] in the file (the first, where there is none there), as a project keeps
  /// it: its page, and the data file with its lines alone, made the first score's, the place it
  /// had said first. Null when nothing was engraved.
  ({String svg, String data, int index})? pick(int index) {
    if (scores.isEmpty) return null;
    final pos = scores.indexWhere((e) => e.index == index);
    final chosen = pos >= 0 ? scores[pos].index : scores.first.index;
    final top = _picked != null && chosen == _picked && _pickedTop != null ? _pickedTop : (pos >= 0 ? pos : 0);
    final own = _picked != null && chosen == _picked ? 0 : chosen; // its lines' score
    final out = StringBuffer();
    if (chosen != 0) {
      final keepTop = top != chosen && (scores.length > 1 || _pickedTop != null);
      out.writeln(keepTop ? '{"t":"picked","s":-1,"index":$chosen,"top":$top}' : '{"t":"picked","s":-1,"index":$chosen}');
    }
    if (_titles[own] case final line?) out.writeln(line.replaceFirst(_scoreOf, '{"t":"titles","s":0'));
    for (final (score, line) in _lines) {
      if (score == null || score < 0) {
        out.writeln(line);
      } else if (score == own) {
        out.writeln(own == 0 ? line : line.replaceFirst(_scoreOf, '{"t":"${_scoreOf.firstMatch(line)![1]}","s":0'));
      }
    }
    return (svg: _pages[chosen]!, data: out.toString(), index: chosen);
  }
}

/// A LilyPond score drawn whole as LilyPond engraved it, on its one line and nothing set apart:
/// the LilyPond editor's preview. In the engraving's units ([LilyPondScore.unit] a staff space).
class LilyPondDrawing {
  LilyPondDrawing(this.score, {String textFontFamily = 'packages/score_engine/Academico'})
      // Transparent paper clears whiteout paths inside paint()'s saveLayer so the paper shows through.
      : _list = ScoreDisplayList.build(score.engraving, RenderStyle(paper: const ui.Color(0x00000000), textFontFamily: textFontFamily));

  final LilyPondScore score;
  final ScoreDisplayList _list;

  /// Where its ink is.
  late final ui.Rect bounds = () {
    ui.Rect? all;
    for (final layer in [..._list.staves, _list.barlines]) {
      for (final item in layer.items) {
        all = all?.expandToInclude(item.bounds) ?? item.bounds;
      }
      for (final line in layer.lines) {
        final r = ui.Rect.fromLTRB(line.left, line.y - line.thickness / 2, line.right, line.y + line.thickness / 2);
        all = all?.expandToInclude(r) ?? r;
      }
    }
    return all ?? ui.Rect.zero;
  }();

  /// Draws what of it lies in [visible] in [ink].
  void paint(ui.Canvas canvas, ui.Rect visible, ui.Color ink) {
    canvas.saveLayer(visible, ui.Paint()..colorFilter = ui.ColorFilter.mode(ink, ui.BlendMode.srcIn));
    final linePaint = ui.Paint()..color = const ui.Color(0xFF000000);
    // What a staff draws reaches this far above and below its lines (lyrics, marks).
    const reach = 16 * LilyPondScore.unit;
    for (final layer in _list.staves) {
      final top = layer.info.top, bottom = top + layer.info.height;
      if (top - reach > visible.bottom || bottom + reach < visible.top) continue;
      for (final line in layer.lines) {
        final a = math.max(line.left, visible.left), b = math.min(line.right, visible.right);
        if (a >= b) continue;
        linePaint.strokeWidth = line.thickness;
        canvas.drawLine(ui.Offset(a, line.y), ui.Offset(b, line.y), linePaint);
      }
      for (final item in layer.itemsIn(visible.left, visible.right)) {
        item.paint(canvas);
      }
      // The barlines, the stretch over this staff's lines.
      canvas
        ..save()
        ..clipRect(ui.Rect.fromLTRB(visible.left, top - 0.5, visible.right, bottom + 0.5));
      for (final item in _list.barlines.itemsIn(visible.left, visible.right)) {
        item.paint(canvas);
      }
      canvas.restore();
    }
    canvas.restore();
  }

  void dispose() => _list.dispose();
}
