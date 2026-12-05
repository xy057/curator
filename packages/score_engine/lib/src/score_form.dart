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
    this.segnos = const {},
    this.codas = const {},
    this.daCapo = false,
    this.dalSegno,
    this.toCoda,
    this.jumpTimes,
    this.codaTimes,
    this.fine = false,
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

  /// Names of the segnos and codas at its start (a symbol without a name: '').
  final Set<String> segnos, codas;

  /// At its end: back to the start (D.C.), to a segno (D.S., its name), to a coda (To Coda,
  /// after a D.C. or D.S.), or the end of the piece (Fine, after a D.C. or D.S.).
  final bool daCapo;
  final String? dalSegno, toCoda;
  final bool fine;

  /// The times it is reached on which its D.C. or D.S. ([jumpTimes]) and its To Coda
  /// ([codaTimes]) are taken (`time-only`: a D.S. taken twice, "D.S. 2 V."); null: a D.C. or D.S.
  /// the first time, a To Coda the first time after one.
  final Set<int>? jumpTimes, codaTimes;

  bool get jumps => repeatStarts > 0 || repeatEnds.isNotEmpty || endings != null || daCapo || dalSegno != null;
}

/// The form a score's repeats, endings, D.C., D.S., To Coda and Fine give it: the order its
/// bars are played in, and the warps a MIDI file playing it so would need.
@immutable
class ScoreForm {
  const ScoreForm(this.bars);

  /// A score read straight through.
  static const straight = ScoreForm([]);

  /// One per bar, in score order.
  final List<BarForm> bars;

  /// Whether anything makes it other than straight through.
  bool get hasJumps => bars.any((b) => b.jumps);

  /// The `<miscellaneous-field>` (of `<identification>`) that says of bars where two repeats start
  /// or end (one in the other) what their barlines can't: `bar:starting:times,times` (bars counted
  /// from 0, those ending the innermost first), one such for each bar, apart by spaces.
  static const repeatsField = 'curator-repeats';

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
          if (value('fine') != null) fine[i] = true;
        }
        for (final type in measure.findAllElements('direction-type')) {
          if (type.findElements('segno').isNotEmpty && segnos[i].isEmpty) segnos[i].add('');
          if (type.findElements('coda').isNotEmpty && codas[i].isEmpty) codas[i].add('');
        }
      }
    }

    // where two repeats start or end at one bar ([repeatsField])
    final told = <int, ({int starting, List<int> ending})>{};
    for (final field in doc.rootElement.findElements('identification').expand((e) => e.findElements('miscellaneous'))
        .expand((e) => e.findElements('miscellaneous-field'))) {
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

    return ScoreForm(List.unmodifiable([
      for (var i = 0; i < measures.length; i++)
        BarForm(
          forward: forward[i],
          backward: backward[i],
          starting: told[i]?.starting,
          ending: told[i]?.ending,
          afterJump: afterJump[i],
          endings: endings[i],
          endingStart: endingStart[i],
          segnos: segnos[i],
          codas: codas[i],
          daCapo: daCapo[i],
          dalSegno: dalSegno[i],
          toCoda: toCoda[i],
          jumpTimes: jumpTimes[i],
          codaTimes: codaTimes[i],
          fine: fine[i],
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

  /// The bars (indices) in the order they are played: a repeat goes back to where it starts (its
  /// forward repeat, else where the stretch began) as many times as it says, an ending is played
  /// on its times through, D.C. and D.S. are taken once (or the times they say), and after one
  /// repeats are left out (unless `after-jump`), the last ending is played, To Coda jumps on and
  /// Fine stops. A repeat in another (or in an ending) is played whole each time through that
  /// one, as are two that start or end at one bar ([BarForm.repeatStarts], [BarForm.repeatEnds]).
  List<int> playedOrder() {
    final n = bars.length;
    // The first and last bar of the group of endings (those following one another) each bar is
    // in, the last bar of its ending, whether that is the group's last, and the highest number of
    // the group. An ending numbered again (one of its numbers the group's already) starts a group
    // of its own: that of the repeat it ends next (a repeat's endings in one's just before its);
    // but one numbered as the one just before, which sent none back, goes on with it (a bracket
    // in two).
    final groupStart = List<int>.filled(n, -1), endingEnd = List<int>.filled(n, -1), groupMost = List<int>.filled(n, 0);
    final lastEnding = List.filled(n, false), groupBack = List.filled(n, false); // (one of its endings sends back)
    for (var i = 0; i < n;) {
      if (bars[i].endings == null) {
        i++;
        continue;
      }
      final group = <(int, int)>[], numbers = <int>{};
      var most = 0;
      while (i < n && bars[i].endings != null) {
        final start = i;
        bool goesOn(Set<int> next) => next.length == bars[start].endings!.length && next.containsAll(bars[start].endings!) && bars[i].repeatEnds.isEmpty;
        while (i + 1 < n && bars[i + 1].endings != null && (!bars[i + 1].endingStart || goesOn(bars[i + 1].endings!))) {
          i++;
        }
        group.add((start, i));
        most = math.max(most, bars[start].endings!.reduce(math.max));
        numbers.addAll(bars[start].endings!);
        i++;
        if (i < n && bars[i].endings != null && bars[i].endings!.any(numbers.contains)) break;
      }
      final back = [for (var b = group.first.$1; b <= group.last.$2; b++) bars[b].repeatEnds.isNotEmpty].contains(true);
      for (final (gi, (start, end)) in group.indexed) {
        for (var b = start; b <= end; b++) {
          groupStart[b] = group.first.$1;
          endingEnd[b] = end;
          groupMost[b] = most;
          lastEnding[b] = gi == group.length - 1;
          groupBack[b] = back;
        }
      }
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
    // (a backward repeat alone goes back to its start). Of each group of endings (by its first
    // bar), the repeat it ends: the one played as it is reached.
    final open = <_Playing>[_Playing(0, stretch: true)];
    final owners = <int, _Playing>{};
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

    // [r] and those in it are done: on past it, in the one it is in, else a new stretch.
    void done(_Playing r) {
      final at = open.indexOf(r);
      if (at < 0) return;
      open.removeRange(at, open.length);
      if (open.isEmpty) open.add(_Playing(i + 1, stretch: true));
    }

    while (i < n && out.length < n * 32) {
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

      if (bar.endings != null) {
        // The repeat its group ends: one starting with the group, or the one being played. (One
        // starting with it in another's ends it where its first ending sends back at its last bar
        // alone, and no more times than repeats start with it, |: [1. :|] [2.]; not where it does
        // before, |: [1. |: :| :|] [2.], nor where the other's ends there too.)
        final first = groupStart[i];
        if (owners[first] == null || !open.contains(owners[first])) {
          bool ownEnd() {
            final ends = bars[endingEnd[first]].repeatEnds.length;
            return ends > 0 && ends <= starting && [for (var b = first; b < endingEnd[first]; b++) bars[b]].every((b) => b.repeatEnds.isEmpty);
          }

          if (starting > 0 && (open.last.stretch || (i == first && ownEnd()))) start();
          owners[first] = open.last;
        }
        final plays = jumped && !bar.afterJump ? lastEnding[i] : bar.endings!.contains(owners[first]!.pass);
        if (!plays) {
          // Past its last ending on a time through after the group's highest number (a 1. alone,
          // the second; 1., 2. of three times, the third), the repeat it ends is done.
          final past = endingEnd[i];
          if (lastEnding[i] && groupBack[i] && owners[first]!.pass >= groupMost[i]) {
            i = past;
            done(owners[first]!);
          }
          i = past + 1;
          continue;
        }
      }
      while (starting > 0) {
        start();
      }
      out.add(i);
      final time = reached[i] = (reached[i] ?? 0) + 1;

      if (jumped && bar.fine) break;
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
        // its repeat is done, and what there is the one's it is in. (A 1. alone sends back, as
        // does a 2. after a 1., 3.)
        if (bar.endings case final e?
            when e.length < 2 && e.first >= groupMost[i] && endingEnd[i] == i && lastEnding[i] && endingEnd[groupStart[i]] != i &&
                identical(open.last, owners[groupStart[i]])) {
          done(open.last);
        }
        final r = open.last, ending = bar.endings != null && identical(r, owners[groupStart[i]]);
        final count = sent[(i, k)] ?? 0;
        if (r.start > i) break; // none to go back to (ended at this bar already)
        if ((!jumped || bar.afterJump) && (ending ? r.pass < math.max(times, groupMost[i]) : count + 1 < times)) {
          sent[(i, k)] = count + 1;
          r.pass++;
          // a D.C. or D.S. in it taken again, each time through it (one taken in it, played on)
          taken.removeWhere((at) => at >= r.start && at < i && (takenIn[at]?.any((p) => identical(p, r)) ?? false));
          i = r.start;
          back = true;
          break;
        }
        sent.remove((i, k));
        if (!ending || (endingEnd[i] == i && lastEnding[i])) done(r);
      }
      if (back) continue;
      // A D.C. or D.S. from a repeat's last ending: that repeat is done.
      void leave() {
        if (bar.endings != null && lastEnding[i]) {
          if (owners[groupStart[i]] case final r?) done(r);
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
      // Out of a group of endings: the repeat it ends is done.
      if (bar.endings != null && endingEnd[i] == i && lastEnding[i]) {
        if (owners[groupStart[i]] case final r?) done(r);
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
    return out;
  }

  /// How long the form plays, in quarters (the score's length when straight through).
  double playedQuarters(List<double> measureStarts) {
    if (measureStarts.length != bars.length + 1) return measureStarts.isEmpty ? 0 : measureStarts.last;
    return playedOrder().fold(0.0, (sum, b) => sum + measureStarts[b + 1] - measureStarts[b]);
  }
}

/// A repeat being played ([ScoreForm.playedOrder]): where it starts, its time through, and
/// whether it is only the stretch since the last repeat ended (none started it).
class _Playing {
  _Playing(this.start, {this.stretch = false});
  final int start;
  bool stretch;
  int pass = 1;
}
