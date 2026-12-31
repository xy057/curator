import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:xml/xml.dart';

import 'midi_tempo.dart';
import 'scroll_map.dart';

/// What one bar's barlines and directions say about the form.
@immutable
class BarForm {
  const BarForm({
    this.forward = false,
    this.backward,
    this.starting,
    this.ending,
    this.afterJump = false,
    this.endings,
    this.endingStart = false,
    this.innerEndings,
    this.segnos = const {},
    this.codas = const {},
    this.daCapo = false,
    this.dalSegno,
    this.toCoda,
    this.jumpTimes,
    this.codaTimes,
    this.fine = false,
    this.fineTimes,
  });

  /// A forward repeat at its start.
  final bool forward;

  /// A backward repeat at its end: how many times the stretch is played (2 by default).
  final int? backward;

  /// How many repeats start with it, and those that end with it (the innermost first, each how
  /// many times it is played), where more than its forward and backward repeats can say: one in
  /// another, both starting or ending here (a LilyPond score's, [ScoreForm.repeatsField]). Null:
  /// as they say.
  final int? starting;
  final List<int>? ending;

  /// How many repeats start with it: one with a forward repeat, unless [starting] says.
  int get repeatStarts => starting ?? (forward ? 1 : 0);

  /// The repeats that end with it, the innermost first: its backward repeat's, unless [ending]
  /// says.
  List<int> get repeatEnds => ending ?? [?backward];

  /// Whether that repeat is still taken after a D.C. or D.S. (`after-jump`).
  final bool afterJump;

  /// The numbers of the ending (volta) it is in: played on those times through.
  final Set<int>? endings;

  /// Whether an ending starts with it (the bars after it in [endings] are in the same one).
  final bool endingStart;

  /// The endings it is in inside its [endings] (a repeat with endings of its own in one, which
  /// MusicXML's can't say: [ScoreForm.endingsField]), the outermost first: each its numbers and
  /// whether it starts with the bar.
  final List<({Set<int> numbers, bool start})>? innerEndings;

  /// Names of the segnos and codas at its start (a symbol without a name: '').
  final Set<String> segnos, codas;

  /// At its end: back to the start (D.C.), to a segno (D.S., its name), to a coda (To Coda,
  /// after a D.C. or D.S.), or the end of the piece (Fine, after a D.C. or D.S.).
  final bool daCapo;
  final String? dalSegno, toCoda;
  final bool fine;

  /// The times it is reached on which its D.C. or D.S. ([jumpTimes]), its To Coda ([codaTimes])
  /// and its Fine ([fineTimes]) are taken (`time-only`: a D.S. taken twice, "D.S. 2 V."; a Fine
  /// on a repeat's last time, LilyPond's `\volta 2 \fine`); null: a D.C. or D.S. the first time, a
  /// To Coda the first time after one, a Fine after one.
  final Set<int>? jumpTimes, codaTimes, fineTimes;

  bool get jumps => repeatStarts > 0 || repeatEnds.isNotEmpty || endings != null || daCapo || dalSegno != null;
}

/// The form a score's repeats, endings, D.C., D.S., To Coda and Fine give it: the order its
/// bars are played in, and the warps a MIDI file playing it so would need.
@immutable
class ScoreForm {
  const ScoreForm(this.bars, {this.order});

  /// A score read straight through.
  static const straight = ScoreForm([]);

  /// One per bar, in score order.
  final List<BarForm> bars;

  /// The bars in the order they are played where the score says it ([orderField]): what
  /// [playedOrder] gives, whatever its barlines say.
  final List<int>? order;

  /// Whether anything makes it other than straight through.
  bool get hasJumps => switch (order) {
        final order? => order.length != bars.length || order.indexed.any((e) => e.$1 != e.$2),
        null => bars.any((b) => b.jumps),
      };

  /// The `<miscellaneous-field>` (of `<identification>`) that says the order the bars are played
  /// in (a LilyPond score's, as LilyPond unfolds it): the bars, counted from 0, apart by spaces.
  static const orderField = 'curator-order';

  /// The `<miscellaneous-field>` (of `<identification>`) that says of bars where two repeats start
  /// or end (one in the other) what their barlines can't: `bar:starting:times,times` (bars counted
  /// from 0, those ending the innermost first), one such for each bar, apart by spaces.
  static const repeatsField = 'curator-repeats';

  /// The `<miscellaneous-field>` that says of endings in another's (a repeat with endings of its
  /// own in an ending) what `<ending>`s, which don't nest, can't: `first-last:numbers` (bars
  /// counted from 0, the numbers apart by commas), one for each, apart by spaces; each in one of
  /// the `<ending>`s, or in another of the field's (the bars it holds say which).
  static const endingsField = 'curator-endings';

  /// [endingsField]'s text for [endings]; null when none.
  static String? endingsText(List<({int first, int last, Set<int> numbers})> endings) => endings.isEmpty
      ? null
      : [for (final e in endings) '${e.first}-${e.last}:${(e.numbers.toList()..sort()).join(',')}'].join(' ');

  /// [repeatsField]'s text for [bars] ([BarForm.starting], [BarForm.ending]); null when none.
  static String? repeatsText(Map<int, ({int starting, List<int> ending})> bars) {
    final kept = [
      for (final MapEntry(key: bar, value: (:starting, :ending)) in bars.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
        if (starting > 1 || ending.length > 1) '$bar:$starting:${ending.join(',')}',
    ];
    return kept.isEmpty ? null : kept.join(' ');
  }

  /// Reads the barlines (repeats, endings) of the first part and the `<sound>` jumps and
  /// markers of every part, with a segno or coda symbol counting as a marker.
  static ScoreForm fromDocument(XmlDocument doc) {
    final parts = doc.rootElement.findElements('part').toList();
    if (parts.isEmpty) return straight;
    final measures = parts.first.findElements('measure').toList();
    final segnos = [for (final _ in measures) <String>{}], codas = [for (final _ in measures) <String>{}];
    final daCapo = List.filled(measures.length, false), fine = List.filled(measures.length, false);
    final dalSegno = List<String?>.filled(measures.length, null), toCoda = List<String?>.filled(measures.length, null);
    final jumpTimes = List<Set<int>?>.filled(measures.length, null), codaTimes = List<Set<int>?>.filled(measures.length, null);
    final fineTimes = List<Set<int>?>.filled(measures.length, null);
    for (final part in parts) {
      for (final (i, measure) in part.findElements('measure').take(measures.length).indexed) {
        for (final sound in measure.findAllElements('sound')) {
          String? value(String name) => sound.getAttribute(name)?.trim();
          if (value('segno') case final name?) segnos[i].add(name);
          if (value('coda') case final name?) codas[i].add(name);
          final times = switch (value('time-only')) { final t? when _endingNumbers(t).isNotEmpty => _endingNumbers(t), _ => null };
          if (value('dacapo') == 'yes') {
            daCapo[i] = true;
            jumpTimes[i] = times;
          }
          if (value('dalsegno') case final name?) {
            dalSegno[i] = name;
            jumpTimes[i] = times;
          }
          if (value('tocoda') case final name?) {
            toCoda[i] = name;
            codaTimes[i] = times;
          }
          if (value('fine') != null) {
            fine[i] = true;
            fineTimes[i] = times;
          }
        }
        for (final type in measure.findAllElements('direction-type')) {
          if (type.findElements('segno').isNotEmpty && segnos[i].isEmpty) segnos[i].add('');
          if (type.findElements('coda').isNotEmpty && codas[i].isEmpty) codas[i].add('');
        }
      }
    }

    // where two repeats start or end at one bar ([repeatsField])
    final fields = doc.rootElement.findElements('identification').expand((e) => e.findElements('miscellaneous'))
        .expand((e) => e.findElements('miscellaneous-field'));
    final told = <int, ({int starting, List<int> ending})>{};
    for (final field in fields) {
      if (field.getAttribute('name') != repeatsField) continue;
      for (final entry in field.innerText.trim().split(RegExp(r'\s+'))) {
        final [bar, starting, ending] = entry.split(':').followedBy(const ['', '']).take(3).toList();
        final (b, s) = (int.tryParse(bar), int.tryParse(starting));
        final times = [for (final t in ending.split(',')) ?int.tryParse(t)];
        if (b != null && b >= 0 && s != null && s >= 0 && s <= 8 && times.length <= 8 && times.every((t) => t > 1 && t <= 99)) {
          told[b] = (starting: s, ending: times);
        }
      }
    }

    final forward = List.filled(measures.length, false), afterJump = List.filled(measures.length, false);
    final backward = List<int?>.filled(measures.length, null);
    final endings = List<Set<int>?>.filled(measures.length, null);
    final endingStart = List.filled(measures.length, false);
    Set<int>? open; // the ending started and not yet stopped
    for (final (i, measure) in measures.indexed) {
      Set<int>? stopped;
      for (final barline in measure.findElements('barline')) {
        final left = barline.getAttribute('location') == 'left';
        final repeat = barline.getElement('repeat');
        if (repeat != null) {
          if (repeat.getAttribute('direction') == 'forward') {
            forward[i] = true;
          } else if (!left) {
            final times = int.tryParse(repeat.getAttribute('times')?.trim() ?? '');
            backward[i] = times != null && times > 1 ? times : 2;
            afterJump[i] = repeat.getAttribute('after-jump') == 'yes';
          }
        }
        final ending = barline.getElement('ending');
        if (ending == null) continue;
        final numbers = _endingNumbers(ending.getAttribute('number') ?? '');
        if (ending.getAttribute('type') == 'start') {
          open = numbers.isEmpty ? {1} : numbers;
          endingStart[i] = true;
        } else if (open == null && numbers.isNotEmpty) {
          stopped = numbers; // a stop without its start: an ending of this bar alone
          endingStart[i] = true;
        } else {
          stopped = open;
        }
      }
      endings[i] = open ?? stopped;
      if (stopped != null) open = null;
    }

    // endings in another's ([endingsField]): each in the <ending>s, the outer before the inner (one
    // crossing another, or of the same bars, left out)
    final inner = <({int first, int last, Set<int> numbers})>[];
    for (final field in fields) {
      if (field.getAttribute('name') != endingsField) continue;
      for (final entry in field.innerText.trim().split(RegExp(r'\s+'))) {
        final m = RegExp(r'^(\d+)-(\d+):([\d,]+)$').firstMatch(entry);
        final (first, last) = (int.tryParse(m?[1] ?? ''), int.tryParse(m?[2] ?? ''));
        if (first == null || last == null || first > last || last >= measures.length) continue;
        final numbers = _endingNumbers(m![3]!);
        if (numbers.isEmpty || [for (var b = first; b <= last; b++) endings[b]].contains(null)) continue;
        inner.add((first: first, last: last, numbers: numbers));
      }
    }
    inner.sort((a, b) => a.first != b.first ? a.first.compareTo(b.first) : b.last.compareTo(a.last));
    final nested = <({int first, int last, Set<int> numbers})>[];
    for (final e in inner) {
      if (nested.any((k) => (k.first < e.first && e.first <= k.last && k.last < e.last) || (k.first == e.first && k.last == e.last))) continue;
      nested.add(e);
    }

    // the order the bars are played in ([orderField])
    List<int>? order;
    for (final field in fields) {
      if (field.getAttribute('name') != orderField) continue;
      final played = [for (final t in field.innerText.trim().split(RegExp(r'\s+'))) int.tryParse(t) ?? -1];
      if (played.isNotEmpty && played.every((b) => b >= 0 && b < measures.length)) order = List.unmodifiable(played);
    }

    return ScoreForm(order: order, List.unmodifiable([
      for (var i = 0; i < measures.length; i++)
        BarForm(
          forward: forward[i],
          backward: backward[i],
          starting: told[i]?.starting,
          ending: told[i]?.ending,
          afterJump: afterJump[i],
          endings: endings[i],
          endingStart: endingStart[i],
          innerEndings: switch ([for (final e in nested) if (e.first <= i && i <= e.last) (numbers: e.numbers, start: e.first == i)]) {
            final List<({Set<int> numbers, bool start})> within when within.isNotEmpty => List.unmodifiable(within),
            _ => null,
          },
          segnos: segnos[i],
          codas: codas[i],
          daCapo: daCapo[i],
          dalSegno: dalSegno[i],
          toCoda: toCoda[i],
          jumpTimes: jumpTimes[i],
          codaTimes: codaTimes[i],
          fine: fine[i],
          fineTimes: fineTimes[i],
        ),
    ]));
  }

  /// "1", "1, 2", "1-3" (and "1." etc.).
  static Set<int> _endingNumbers(String text) {
    final out = <int>{};
    for (final m in RegExp(r'(\d+)(?:\s*[-–]\s*(\d+))?').allMatches(text)) {
      final from = int.tryParse(m.group(1)!);
      if (from == null) continue; // digits too many for a number
      final to = int.tryParse(m.group(2) ?? '') ?? from;
      for (var n = from; n <= math.min(to, from + 32); n++) {
        out.add(n);
      }
    }
    return out;
  }

  /// The bars (indices) in the order they are played: as [order] says, where it does; else a
  /// repeat goes back to where it starts (its
  /// forward repeat, else where the stretch began) as many times as it says, an ending is played
  /// on its times through, D.C. and D.S. are taken once (or the times they say), and after one
  /// repeats are left out (unless `after-jump`), the last ending is played, To Coda jumps on and
  /// Fine stops (one taken only some times, `time-only`, on those, a D.C. or D.S. or not). A repeat in another (or in an ending) is played whole each time through that
  /// one, as are two that start or end at one bar ([BarForm.repeatStarts], [BarForm.repeatEnds]).
  List<int> playedOrder() {
    if (order case final order?) return [...order];
    final n = bars.length;
    // Its endings, level by level: those of its <ending>s, then those in them, one in another's
    // ([BarForm.innerEndings]), each level's in groups.
    final levels = <_Endings>[];
    for (var l = 0; l <= 8; l++) {
      final ends = [
        for (final b in bars)
          l == 0
              ? (b.endings == null || b.endings!.isEmpty ? null : (numbers: b.endings!, start: b.endingStart))
              : switch (b.innerEndings?.elementAtOrNull(l - 1)) { final e? when e.numbers.isNotEmpty => e, _ => null },
      ];
      if (ends.every((e) => e == null)) break;
      levels.add(_Endings(bars, [for (final e in ends) e?.numbers], [for (final e in ends) e?.start ?? false],
          [for (var b = 0; b < n; b++) l == 0 ? -1 : levels[l - 1].endingFirst[b]]));
    }
    int? marker(Set<String> Function(BarForm) of, String name, bool Function(int) where) {
      int? any;
      for (var i = 0; i < n; i++) {
        if (!where(i)) continue;
        final names = of(bars[i]);
        if (names.contains(name)) return i;
        if (names.isNotEmpty) any ??= i;
      }
      return any;
    }

    final out = <int>[];
    final taken = <int>{}; // the D.C. / D.S. / To Coda taken
    final takenIn = <int, List<_Playing>>{}; // a D.C. or D.S. → the repeats it was taken in, gone back into
    final reached = <int, int>{}; // a bar → times it has been played
    // Whether a D.C. or D.S. was taken, and from which bar: until playing goes past it (or takes a
    // To Coda, to new music), what is played again is played as its last time.
    var i = 0, jumped = false, origin = -1;
    // The repeats being played, the innermost last, each where it starts and its time through:
    // under them all, where no forward repeat started one, the stretch since the last repeat ended
    // (a backward repeat alone goes back to its start). Of each group of endings (by its level and
    // first bar), the repeat it ends: the one played as it is reached.
    final open = <_Playing>[_Playing(0, stretch: true)];
    final owners = <(int, int), _Playing>{};
    // A backward repeat (its bar, and which of the bar's) → the times it has sent back, until it
    // is done (whichever repeat is being played).
    final sent = <(int, int), int>{};
    // Played on from [to]: back (a D.C. or D.S.) in the repeats it is in, those it goes back
    // into (what is played again in them played as before: a repeat sent back as many times
    // again), which it gives; on (To Coda) none.
    List<_Playing> jump(int to) {
      final from = i;
      i = to;
      open.removeWhere((r) => to > from || r.start > to);
      final kept = [for (final r in open) if (!r.stretch) r];
      if (open.isEmpty) open.add(_Playing(to, stretch: true));
      owners.clear();
      sent.removeWhere((at, _) => to > from || (at.$1 >= to && at.$1 <= from));
      return kept;
    }

    // [r] and those in it are done (but those started at [keepFrom] or after, on): on past it, in
    // the one it is in, else a new stretch.
    void done(_Playing r, {int? keepFrom}) {
      final at = open.indexOf(r);
      if (at < 0) return;
      final kept = [if (keepFrom != null) for (final p in open.skip(at + 1)) if (p.start >= keepFrom) p];
      open
        ..removeRange(at, open.length)
        ..addAll(kept);
      if (open.isEmpty) open.add(_Playing(i + 1, stretch: true));
    }

    // As long as every play its repeats and jumps make (their times multiplied, as if each were in
    // all the others), and a form that would never end (a malformed one) stops there: 32 times its
    // bars at least, a million plays at most.
    var times = 1;
    for (final b in bars) {
      for (final t in [...b.repeatEnds, if (b.daCapo || b.dalSegno != null) (b.jumpTimes?.fold(1, math.max) ?? 1) + 1]) {
        times = math.min(times * math.max(t, 1), 1 << 20);
      }
    }
    final most = math.max(n * 32, math.min(n * times, 1 << 20));
    while (i < n && out.length < most) {
      if (jumped && i > origin) jumped = false;
      final bar = bars[i];
      // The repeats it starts, but those being played already (gone back to it): the first of a
      // new one in place of the stretch, the rest in it.
      var starting = bar.repeatStarts;
      for (var k = open.length - 1; k >= 0 && starting > 0 && open[k].start == i; k--, starting--) {
        open[k].stretch = false;
      }
      void start() {
        if (open.last.stretch) {
          open.last = _Playing(i);
        } else {
          open.add(_Playing(i));
        }
        starting--;
      }

      // Its endings, the outermost first: of each, the repeat its group ends, one starting with
      // the group, or the one being played (then a repeat: one starting in an ending of it is in
      // it). (One starting with it, in another's or where none started one, ends it where its
      // first ending sends back at its last bar alone, and no more times than repeats start with
      // it, |: [1. :|] [2.]; not where it does before, |: [1. |: :| :|] [2.], nor where the
      // other's ends there too, a repeat started in the ending after its first bar sending back
      // its own, |: [1. |: :| :|] [2.] with the inner's forward later. Where its first ending
      // sends none back but those, endings in a repeat's body, |: [1.] [2.] :|, one starting with
      // it where none started one.) Gone back into a group played past (to a repeat started in
      // its last ending), a bar as any other.
      final playing = <int>[]; // (the levels of those it is played in)
      var past = false;
      for (final (l, e) in levels.indexed) {
        final numbers = e.numbers[i];
        if (numbers == null) break;
        final first = e.groupStart[i], key = (l, first);
        if (owners[key] case final had when had == null || !open.contains(had)) {
          if (had != null && i != first && !jumped) continue;
          // (how many of those starting with it, or going on into it, its first ending sends back
          // at its last bar; null where one is sent back before)
          int? sends() {
            final last = e.endingEnd[first];
            var inner = 0;
            for (var b = first; b < last; b++) {
              if (b > first) inner += bars[b].repeatStarts;
              inner -= bars[b].repeatEnds.length;
              if (inner < 0) return null;
            }
            return bars[last].repeatEnds.length - inner - (last > first ? bars[last].repeatStarts : 0);
          }

          if (starting > 0 && (i == first ? switch (sends()) { 0 => open.last.stretch, final n? => n > 0 && n <= starting, null => false } : open.last.stretch)) {
            start();
          }
          owners[key] = open.last..stretch = false;
        }
        playing.add(l);
        final owner = owners[key]!;
        if (!(jumped && !bar.afterJump ? e.lastEnding[i] : numbers.contains(owner.pass))) {
          // Past its last ending on a time through after the group's highest number (a 1. alone,
          // the second; 1., 2. of three times, the third), the repeat it ends is done.
          final end = e.endingEnd[i];
          if (e.lastEnding[i] && e.groupBack[i] && owner.pass >= e.groupMost[i]) {
            i = end;
            done(owner);
          }
          // (the D.C. or D.S. in an ending left out: the rest of its group played as after it,
          // its last ending)
          if (jumped && origin >= first && origin <= end) {
            for (origin = end; origin + 1 < n && e.groupStart[origin + 1] == first; origin++) {}
          }
          i = end + 1;
          past = true;
          break;
        }
      }
      if (past) continue;
      while (starting > 0) {
        start();
      }
      out.add(i);
      final time = reached[i] = (reached[i] ?? 0) + 1;

      if (bar.fine && (bar.fineTimes?.contains(time) ?? jumped)) break;
      if (bar.toCoda != null && (bar.codaTimes?.contains(time) ?? (jumped && taken.add(-i - 1)))) {
        final coda = marker((b) => b.codas, bar.toCoda!, (j) => j > i);
        if (coda != null) {
          jump(coda);
          jumped = false;
          continue;
        }
      }
      // Its backward repeats, the innermost first, each the repeat being played's: back to its
      // start as many times as it says (an ending's: while a time through it is to come, 1., 2.,
      // 3.: ending 2 sends back to the third; 1., 2.–3.: ending 2 to the third, not again); else
      // that repeat is done (an ending's at its group's end).
      var back = false;
      for (final (k, times) in bar.repeatEnds.indexed) {
        // The last ending (of several), played one time through, the last time, sends none back:
        // its repeat is done, and what there is the one's it is in (the innermost's first). (A 1.
        // alone sends back, as does a 2. after a 1., 3.)
        for (final l in playing.reversed) {
          final e = levels[l], numbers = e.numbers[i]!;
          if (numbers.length < 2 && numbers.first >= e.groupMost[i] && e.endingEnd[i] == i && e.lastEnding[i] &&
              e.endingEnd[e.groupStart[i]] != i && identical(open.last, owners[(l, e.groupStart[i])])) {
            done(open.last);
          }
        }
        final r = open.last;
        // (the endings whose repeat it is)
        final ending = [for (final l in playing.reversed) if (identical(r, owners[(l, levels[l].groupStart[i])])) levels[l]].firstOrNull;
        final count = sent[(i, k)] ?? 0;
        if (r.start > i) break; // none to go back to (ended at this bar already)
        if ((!jumped || bar.afterJump) && (ending != null ? r.pass < math.max(times, ending.groupMost[i]) : count + 1 < times)) {
          sent[(i, k)] = count + 1;
          r.pass++;
          // a D.C. or D.S. in it taken again, each time through it (one taken in it, played on)
          taken.removeWhere((at) => at >= r.start && at < i && (takenIn[at]?.any((p) => identical(p, r)) ?? false));
          i = r.start;
          back = true;
          break;
        }
        sent.remove((i, k));
        if (ending == null || (ending.endingEnd[i] == i && ending.lastEnding[i])) done(r);
      }
      if (back) continue;
      // A D.C. or D.S. from a repeat's last ending: that repeat is done.
      void leave() {
        for (final l in playing.reversed) {
          if (levels[l].lastEnding[i]) {
            if (owners[(l, levels[l].groupStart[i])] case final r?) done(r);
          }
        }
      }

      if (bar.daCapo && (bar.jumpTimes?.contains(time) ?? taken.add(i))) {
        (jumped, origin) = (true, i);
        leave();
        takenIn[origin] = jump(0);
        continue;
      }
      if (bar.dalSegno != null && (bar.jumpTimes?.contains(time) ?? taken.add(i))) {
        final segno = marker((b) => b.segnos, bar.dalSegno!, (j) => j <= i);
        if (segno != null) {
          (jumped, origin) = (true, i);
          leave();
          takenIn[origin] = jump(segno);
          continue;
        }
      }
      // Out of a group of endings: the repeat it ends is done (one started in its last ending, in
      // it, goes on); not out of one that sends none back (endings in a repeat's body: on in it).
      for (final l in playing.reversed) {
        final e = levels[l];
        if (e.endingEnd[i] == i && e.lastEnding[i] && e.groupBack[i]) {
          if (owners[(l, e.groupStart[i])] case final r?) done(r, keepFrom: e.endingFirst[i]);
        }
      }
      i++;
    }
    return out;
  }

  /// The warps a MIDI file playing this form needs, for bars starting at [measureStarts]
  /// (score quarters, the end of the last bar included): one wherever the next bar played
  /// isn't the next in the score. None when the score is straight through or the bars don't
  /// match [measureStarts].
  List<MidiWarp> warps(List<double> measureStarts) {
    if (measureStarts.length != bars.length + 1) return const [];
    final order = playedOrder();
    final out = <MidiWarp>[];
    var at = 0.0;
    for (final (k, b) in order.indexed) {
      at += measureStarts[b + 1] - measureStarts[b];
      if (k + 1 < order.length && order[k + 1] != b + 1) out.add((at: at, jumpTo: measureStarts[order[k + 1]]));
    }
    return out;
  }

  /// The stretches of the score played one after another, for bars starting at [measureStarts]
  /// (the end of the last bar included): one wherever the bars played run on in the score. The
  /// whole score once when straight through or the bars don't match [measureStarts].
  List<ScorePass> passes(List<double> measureStarts) {
    if (measureStarts.isEmpty) return const [ScorePass(0, 0)];
    if (measureStarts.length != bars.length + 1 || !hasJumps) return [ScorePass(0, measureStarts.last)];
    final out = <ScorePass>[];
    int? from, to;
    for (final b in playedOrder()) {
      if (to != null && b == to + 1) {
        to = b;
        continue;
      }
      if (from != null) out.add(ScorePass(measureStarts[from], measureStarts[to! + 1]));
      from = to = b;
    }
    if (from != null) out.add(ScorePass(measureStarts[from], measureStarts[to! + 1]));
    return out.isEmpty ? [ScorePass(0, measureStarts.last)] : out;
  }

  /// How long the form plays, in quarters (the score's length when straight through).
  double playedQuarters(List<double> measureStarts) {
    if (measureStarts.length != bars.length + 1) return measureStarts.isEmpty ? 0 : measureStarts.last;
    return playedOrder().fold(0.0, (sum, b) => sum + measureStarts[b + 1] - measureStarts[b]);
  }
}

/// A repeat being played ([ScoreForm.playedOrder]): where it starts, its time through, and
/// whether it is only the stretch since the last repeat ended (none started it).
/// One level of a score's endings (those of its `<ending>`s, or those in them), by bar: the
/// numbers of the one it is in; the first bar of the group of endings (those following one another
/// in one ending around) it is in, the first and last bar of its ending, whether that is the
/// group's last, the highest number of the group, and whether one of its endings sends back. An
/// ending numbered again (one of its numbers the group's already) starts a group of its own: that
/// of the repeat it ends next (a repeat's endings in one's just before its); but one numbered as
/// the one just before, which sent none back, goes on with it (a bracket in two).
class _Endings {
  _Endings(List<BarForm> bars, this.numbers, List<bool> starts, List<int> around) {
    final n = bars.length;
    for (var i = 0; i < n;) {
      if (numbers[i] == null) {
        i++;
        continue;
      }
      final group = <(int, int)>[], seen = <int>{}, within = around[i];
      var most = 0;
      while (i < n && numbers[i] != null && around[i] == within) {
        final start = i;
        // (numbered as the one before, which sent none back: a repeat ending in it started in it)
        bool goesOn(Set<int> next) {
          if (next.length != numbers[start]!.length || !next.containsAll(numbers[start]!)) return false;
          var open = 0;
          for (var b = start; b <= i; b++) {
            open += bars[b].repeatStarts - bars[b].repeatEnds.length;
          }
          return bars[i].repeatEnds.isEmpty || open >= 0;
        }
        while (i + 1 < n && numbers[i + 1] != null && around[i + 1] == within && (!starts[i + 1] || goesOn(numbers[i + 1]!))) {
          i++;
        }
        group.add((start, i));
        most = math.max(most, numbers[start]!.reduce(math.max));
        seen.addAll(numbers[start]!);
        i++;
        if (i < n && numbers[i] != null && numbers[i]!.any(seen.contains)) break;
      }
      final back = [for (var b = group.first.$1; b <= group.last.$2; b++) bars[b].repeatEnds.isNotEmpty].contains(true);
      for (final (gi, (start, end)) in group.indexed) {
        for (var b = start; b <= end; b++) {
          groupStart[b] = group.first.$1;
          endingFirst[b] = start;
          endingEnd[b] = end;
          groupMost[b] = most;
          lastEnding[b] = gi == group.length - 1;
          groupBack[b] = back;
        }
      }
    }
  }

  final List<Set<int>?> numbers;
  late final groupStart = List<int>.filled(numbers.length, -1), endingFirst = List<int>.filled(numbers.length, -1);
  late final endingEnd = List<int>.filled(numbers.length, -1), groupMost = List<int>.filled(numbers.length, 0);
  late final lastEnding = List.filled(numbers.length, false), groupBack = List.filled(numbers.length, false);
}

class _Playing {
  _Playing(this.start, {this.stretch = false});
  final int start;
  bool stretch;
  int pass = 1;
}
