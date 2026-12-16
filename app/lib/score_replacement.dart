import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:score_engine/score_engine.dart';

import 'project_state.dart';
import 'l10n/l10n.dart';

/// Project Info ▸ Score ▸ Replace…, or Edit… done: how a project made for one score file reads
/// against another, and what differs between them.
///
/// Instruments are matched by name and id ([parts]), so a part that moved (an instrument
/// added above it renumbers it) keeps its lane, name, pair and place; texts by where they are
/// and what they say ([textEdits]); positions by bar and the distance into it ([quarterAt]),
/// so a bar that changed length keeps what starts in it. What has no place in the new file is
/// left out and counted ([differences]).
class ScoreSwap {
  ScoreSwap({required this.before, required this.after, required this.textsBefore, required this.textsAfter, this.barMap})
    : parts = _matchParts([for (final p in before.parts) if (!Spacers.isSpacer(p.id)) p], after.parts);

  final ScoreMetadata before, after;

  /// Optional old bar index → new bar index map (from the score editor when bars were inserted
  /// or deleted), so edits after an inserted/deleted bar shift cleanly with their music.
  final Map<int, int>? barMap;

  /// Every editable text of each file, as written.
  final List<ScoreText> textsBefore, textsAfter;

  /// Old part id → new part id, for every instrument found in both files.
  final Map<String, String> parts;

  /// [id]'s part in the new file: its match, or a vertical spacer's own (the project's, in
  /// either file).
  String? _to(String id) => parts[id] ?? (Spacers.isSpacer(id) ? id : null);

  /// [id]'s lane in the new file: an instrument's ([_to]), or a staff's of one whose lane is
  /// split ([Curation.staffLaneId]), its instrument's there.
  String? _laneTo(String id) => switch (Curation.staffOfLane(id)) {
    (final part, final n) when !parts.containsKey(id) => switch (_to(part)) {
      final to? => Curation.staffLaneId(to, n),
      null => null,
    },
    _ => _to(id),
  };

  /// Matched by id and name, then by name (in score order), then by id alone (renamed).
  static Map<String, String> _matchParts(List<ScorePart> before, List<ScorePart> after) {
    final out = <String, String>{};
    final taken = <String>{};
    void match(bool Function(ScorePart a, ScorePart b) same) {
      for (final a in before) {
        if (out.containsKey(a.id)) continue;
        final b = after.where((b) => !taken.contains(b.id) && same(a, b)).firstOrNull;
        if (b == null) continue;
        out[a.id] = b.id;
        taken.add(b.id);
      }
    }

    match((a, b) => a.id == b.id && a.name == b.name);
    match((a, b) => a.name == b.name);
    match((a, b) => a.id == b.id);
    return out;
  }

  /// Instruments only in the new file.
  List<ScorePart> get added => [
    for (final p in after.parts)
      if (!parts.containsValue(p.id)) p,
  ];

  /// Instruments only in the old file: their lanes and names go.
  List<ScorePart> get removed => [
    for (final p in before.parts)
      if (!parts.containsKey(p.id) && !Spacers.isSpacer(p.id)) p,
  ];

  /// Instruments matched by id whose name changed.
  List<(ScorePart, ScorePart)> get renamed => [
    for (final a in before.parts)
      if (parts[a.id] case final id?)
        if (after.parts.firstWhere((p) => p.id == id) case final b when b.name != a.name) (a, b),
  ];

  // MARK: Texts

  /// [edits] (old text id → text) by the new file's ids. A text is the same one where the
  /// same instrument has the same words, of the same kind: by id, else in the same bar (ids the
  /// app gives in document order shift when a direction is added before them).
  Map<String, String> textEdits(Map<String, String> edits) {
    final out = <String, String>{};
    final taken = <String>{};
    for (final MapEntry(key: id, value: edit) in edits.entries) {
      final old = textsBefore.where((t) => t.id == id).firstOrNull;
      if (old == null) continue;
      bool same(ScoreText t) =>
          !taken.contains(t.id) && t.partId == parts[old.partId] && t.text == old.text && t.kind == old.kind;
      final targetBar = barMap == null ? old.measure : barMap![old.measure];
      final match =
          textsAfter.where((t) => same(t) && t.id == id).firstOrNull ??
          (targetBar == null ? null : textsAfter.where((t) => same(t) && t.measure == targetBar).firstOrNull);
      if (match == null) continue;
      out[match.id] = edit;
      taken.add(match.id);
    }
    return out;
  }

  /// [pairs] by the new ids; a pair missing a player goes.
  List<PlayerPair> pairs(List<PlayerPair> pairs) => [
    for (final p in pairs)
      if ((parts[p.first], parts[p.second]) case (final a?, final b?)) PlayerPair(a, b),
  ];

  // MARK: Positions

  /// Where score quarter [q] of the old file falls in the new: the same bar (mapped through
  /// [barMap] when given), as far into it (no further than its end); null past the new file's
  /// last bar or inside a deleted bar. A barline is the same barline, the old file's end included.
  static double? quarterAt(double q, List<double> before, List<double> after, {Map<int, int>? barMap}) {
    var m = 0;
    while (m + 1 < before.length && before[m + 1] <= q) {
      m++;
    }
    if (m + 1 == before.length) {
      if (barMap != null) {
        if (m == 0) return after.isEmpty ? null : after.first;
        final prev = barMap[m - 1];
        return prev != null && prev + 1 < after.length ? after[prev + 1] : null;
      }
      return m < after.length ? after[m] : null; // the end
    }
    if (barMap != null) {
      final to = barMap[m];
      if (to == null) {
        if ((q - before[m]).abs() < 1e-9 && m > 0) {
          final prev = barMap[m - 1];
          if (prev != null && prev + 1 < after.length) return after[prev + 1];
        }
        return null;
      }
      if (to + 1 >= after.length) return null;
      return after[to] + math.min(q - before[m], after[to + 1] - after[to]);
    }
    if (m + 1 >= after.length) return null;
    return after[m] + math.min(q - before[m], after[m + 1] - after[m]);
  }

  /// [state] carried to the new file: everything kept by the new part ids and positions,
  /// [condensable] (the old file's pairs, which [ProjectState.condensed] names) included.
  /// An instrument only in the new file is curated as an imported score is, or with [curate]
  /// off left empty (drawn by hand). Also returns what was lost past the new file's end, and the
  /// anchors that, carried, no longer come in order. Positions go by [place] where given (a PDF's
  /// import edited: by where they are printed, [PdfScoreLayout.quarterLike]), else [quarterAt].
  ({ProjectState state, Lost lost}) carry(
    ProjectState state, {
    required List<PlayerPair> condensable,
    required List<double> measuresBefore,
    required List<double> measuresAfter,
    double? Function(double q)? place,
    bool curate = true,
  }) {
    final edits = state.edits;
    double? at(double q) => place != null ? place(q) : quarterAt(q, measuresBefore, measuresAfter, barMap: barMap);

    /// A stretch's new bounds: cut at the new end (and trimmed across deleted bars when [barMap]
    /// is present); null when nothing of it is left.
    (double, double)? span(double start, double end) {
      var s = at(start), e = at(end);
      if (barMap != null && (s == null || e == null)) {
        final bars = measuresBefore.length - 1;
        if (s == null) {
          for (var m = 0; m < bars; m++) {
            if (measuresBefore[m + 1] <= start) continue;
            if (measuresBefore[m] >= end) break;
            if (barMap![m] case final to? when to < measuresAfter.length - 1) {
              s = measuresAfter[to];
              break;
            }
          }
        }
        if (e == null) {
          for (var m = bars - 1; m >= 0; m--) {
            if (measuresBefore[m] >= end) continue;
            if (measuresBefore[m + 1] <= start) break;
            if (barMap![m] case final to? when to + 1 < measuresAfter.length) {
              e = measuresAfter[to + 1];
              break;
            }
          }
        }
      }
      e ??= measuresAfter.last;
      return s == null || e <= s ? null : (s, e);
    }

    // A region leaves out staves of its instrument by their place in it: one the instrument no
    // longer has is no longer left out, and a region left hiding every staff shows them all (it
    // would show nothing where its lane says the instrument is seen).
    final stavesOf = {for (final p in after.parts) p.id: p.staffNumbers.length};
    Region fitted(Region r, String lane) {
      if (r.hiddenStaves.isEmpty) return r;
      final count = stavesOf[lane] ?? 1;
      final hidden = [for (final n in r.hiddenStaves) if (n <= count) n];
      if (hidden.length == r.hiddenStaves.length && hidden.length < count) return r;
      return r.withHiddenStaves(hidden.length >= count ? const [] : hidden);
    }

    var lostRegions = 0;
    Map<String, List<Region>>? lanes;
    if (edits.lanes case final old?) {
      lanes = {};
      for (final MapEntry(key: id, value: lane) in old.entries) {
        final to = _to(id);
        if (to == null) continue;
        lanes[to] = [];
        for (final r in lane) {
          if (span(r.start, r.end) case (final s, final e)) {
            lanes[to]!.add(fitted(r, to).withBounds(s, e));
          } else {
            lostRegions++;
          }
        }
      }
      lanes.addAll(curate
          ? Curation.autoCuratedLanes([for (final p in added) p.id], after.activeMeasures, measuresAfter)
          : {for (final p in added) p.id: const <Region>[]});
    }

    // The focus's sync, and each other take's.
    var lostAnchors = 0, lostWarps = 0;
    List<SyncAnchor> carryAnchors(List<SyncAnchor> before) {
      final anchors = <SyncAnchor>[];
      for (final a in before) {
        final q = at(a.quarter), jump = a.jumpTo == null ? null : at(a.jumpTo!);
        if (q == null || (a.jumpTo == null) != (jump == null)) continue;
        // One that now comes no further on than the one before it went on from (two in a bar
        // whose length shrank under them, put at its end) would be dropped as the sync loads,
        // uncounted: counted here.
        if (anchors.lastOrNull case final last? when q <= last.departure + 1e-6) continue;
        anchors.add(SyncAnchor(q, a.seconds, jumpTo: jump));
      }
      lostAnchors += before.length - anchors.length;
      return anchors;
    }

    // A MIDI tempo map's warps happen at a moment of the file, which stays, as an anchor's time
    // does; where each goes on from is a place in the score. Those that no longer fit are left
    // out, from the first that doesn't (only those that fitted before count as lost).
    MidiTempoMap? carryMidi(MidiTempoMap? midi) {
      if (midi == null) return null;
      final fitted = midi.arrivals(measuresBefore.last).length;
      final kept = <MidiWarp>[];
      for (final w in midi.warps.take(fitted)) {
        final jumpTo = at(w.jumpTo);
        if (jumpTo == null) break;
        kept.add((at: w.at, jumpTo: jumpTo));
      }
      final carried = midi.withWarps(kept);
      midi = carried.withWarps(kept.take(carried.arrivals(measuresAfter.last).length).toList());
      lostWarps += fitted - midi.warps.length;
      return midi;
    }

    final anchors = carryAnchors(edits.anchors), midi = carryMidi(edits.midi);
    final takes = [
      for (final t in edits.takes)
        t.copyWith(
          regions: [
            for (final r in t.regions)
              if (span(r.start, r.end) case (final s, final e)) r.withBounds(s, e),
          ],
          anchors: carryAnchors(t.anchors),
          midi: carryMidi(t.midi),
        ),
    ];

    String? condensedId(String id) {
      final pair = condensable.where((p) => p.id == id).firstOrNull;
      if (pair == null) return null;
      return switch ((parts[pair.first], parts[pair.second])) {
        (final a?, final b?) => PlayerPair(a, b).id,
        _ => null,
      };
    }

    return (
      // (A copy: what isn't carried, its kind, a PDF's layout, the view and the modules kept
      // unread, stays the state's.)
      state: state.copyWith(
        // What has no part id or position (the transition, the tempo track's start, fonts…)
        // stays as it is.
        edits: edits.copyWith(
          lanes: lanes,
          anchors: anchors,
          midi: midi,
          takes: takes,
          partNames: {for (final MapEntry(key: id, value: name) in edits.partNames.entries) ?_to(id): name},
          textEdits: textEdits(edits.textEdits),
          condensed: {for (final id in edits.condensed) ?condensedId(id)},
          pairs: pairs(edits.pairs),
          partOrder: [for (final id in edits.partOrder) ?_to(id)],
          sections: {for (final MapEntry(key: id, value: s) in edits.sections.entries) ?_to(id): s},
          spacing: {for (final MapEntry(key: id, value: room) in edits.spacing.entries) ?_laneTo(id): room},
          split: {for (final id in edits.split) ?_to(id)},
          nameGroupOf: {for (final MapEntry(key: id, value: group) in edits.nameGroupOf.entries) ?_to(id): group},
          // A blank keeps its bar and beat while they are there, and never runs into the next.
          gaps: Spacers.fitted(
              barMap == null
                  ? edits.gaps
                  : [
                      for (final g in edits.gaps)
                        if (barMap![g.bar] case final to?) g.copyWith(bar: to),
                    ],
              measuresAfter),
          // Each player plays the same instrument in the new file, or nothing.
          playerMap: edits.playerMap?.withLinks((link) {
            final part = link == null ? null : after.parts.where((p) => p.id == _to(link.part)).firstOrNull;
            if (link == null || part == null) return null;
            return PlayerLink(part.id, staff: link.staff != null && link.staff! <= part.staffNumbers.length ? link.staff : null, name: link.name);
          }),
        ),
      ),
      lost: (
        regions: lostRegions,
        anchors: lostAnchors,
        warps: lostWarps,
        extensions: const [],
      ),
    );
  }

  // MARK: Differences

  /// What differs between the two files, one line each, for the warning before replacing;
  /// empty when they agree. [lost] is from [carry], [edits] the old project's text edits.
  List<String> differences({
    required List<double> measuresBefore,
    required List<double> measuresAfter,
    required Map<String, String> edits,
    Lost lost = const (regions: 0, anchors: 0, warps: 0, extensions: []),
    int firstBar = 1,
  }) {
    String names(Iterable<ScorePart> parts) => parts.map((p) => p.name).join(', ');
    final barsBefore = measuresBefore.length - 1, barsAfter = measuresAfter.length - 1;
    final bars = math.min(barsBefore, barsAfter);
    final meter = _firstDifference(bars, (m) => _meter(before, m)?.label != _meter(after, m)?.label);
    final length = _firstDifference(
      bars,
      (m) => (measuresBefore[m + 1] - measuresBefore[m] - measuresAfter[m + 1] + measuresAfter[m]).abs() > 1e-6,
    );
    final known = {for (final t in textsBefore) t.id};
    final dropped = edits.keys.where(known.contains).length - textEdits(edits).length;
    final lostItems = [
      if (lost.regions > 0) _count(lost.regions, '1 region', '{n} regions'),
      if (lost.anchors > 0) _count(lost.anchors, '1 anchor', '{n} anchors'),
      if (lost.warps > 0) _count(lost.warps, '1 warp', '{n} warps'),
      ...lost.extensions,
    ];
    return [
      if (added.isNotEmpty) 'Added: {names}'.fill({'names': names(added)}),
      if (removed.isNotEmpty) 'Removed: {names}'.fill({'names': names(removed)}),
      for (final (a, b) in renamed) 'Renamed: {from} → {to}'.fill({'from': a.name, 'to': b.name}),
      if (barsBefore != barsAfter) 'Bars: {from} → {to}'.fill({'from': barsBefore, 'to': barsAfter}),
      if (meter != null) 'Time signature differs from bar {n}'.fill({'n': meter + firstBar}),
      if (length != null && (meter == null || length < meter)) 'Bar length differs from bar {n}'.fill({'n': length + firstBar}),
      if (before.tempo != after.tempo) 'Tempo: {from} → {to}'.fill({'from': _tempo(before.tempo), 'to': _tempo(after.tempo)}),
      if (dropped > 0) 'Text edits lost: {n}'.fill({'n': dropped}),
      if (lostItems.isNotEmpty) 'Lost past bar {n}: {items}'.fill({'n': barsAfter, 'items': lostItems.join(', '.tr)}),
    ];
  }

  static int? _firstDifference(int count, bool Function(int m) differs) {
    for (var m = 0; m < count; m++) {
      if (differs(m)) return m;
    }
    return null;
  }

  static Meter? _meter(ScoreMetadata score, int m) => m < score.meters.length ? score.meters[m] : null;

  static String _count(int n, String one, String many) => (n == 1 ? one : many).fill({'n': n});

  static String _tempo(double? qpm) => switch (qpm) {
    null => 'none'.tr,
    final t => '♩ = ${plainNumber(t, digits: 1)}',
  };
}

/// What [ScoreSwap.carry] left out: past the new file's end.
typedef Lost = ({int regions, int anchors, int warps, List<String> extensions});

/// A score engraved to stand in for the open one ([EditorController.prepareReplacementWith]):
/// nothing has changed yet.
@immutable
class ScoreReplacement {
  const ScoreReplacement({
    required this.name,
    required this.bytes,
    required this.score,
    required this.state,
    required this.differences,
    required this.replacing,
    required this.opened,
    required this.revision,
    this.pages,
  });

  /// The new file's name and bytes, as a project keeps them.
  final String name;
  final Uint8List bytes;

  /// Engraved with the carried edits.
  final LoadedScore score;

  /// The project, carried over.
  final ProjectState state;

  /// What differs ([ScoreSwap.differences]); empty: nothing to warn about.
  final List<String> differences;

  /// The score it was made to replace, as engraved then; which one it was (the editor's count of
  /// scores put in or closed), and the project's edits as they were (its edit revision): if
  /// another score is open by then, or this one engraved again for an edit, it isn't used.
  final LoadedScore replacing;
  final int opened, revision;

  /// The PDF a PDF [score] is drawn from (the open one's, or another's: Replace… with a PDF);
  /// null for an engraved score.
  final PdfPages? pages;
}
