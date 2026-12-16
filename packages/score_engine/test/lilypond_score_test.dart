import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:score_engine/score_engine.dart';
import 'package:score_engine/src/display_list.dart' show ParagraphItem, RotatedGlyphItem, ScoreDisplayList, ShapeItem;
import 'package:score_engine/src/engraving.dart' show Cmd;
import 'package:score_engine/src/lilypond_svg.dart' show LilyPath, LilyText;
import 'package:score_engine/src/native/constants.dart' show VBFlag;

/// LilyPond's engraving of test/lilypond/fixture.ly with Curator's settings (how it was made is
/// in that file): a flute with an upbeat, a B♭ clarinet, a piano (a note crossing to the lower
/// staff, two voices, a treble clef an octave down), a voice with lyrics and drums, a repeat
/// with two endings, a tempo mark, a rehearsal mark, "rit." and a change to cut time in F.
LilyPondScore _fixture() => LilyPondScore.read(
    File('test/lilypond/fixture.svg').readAsStringSync(), File('test/lilypond/fixture.jsonl').readAsStringSync());

/// How loud [score]'s parts are as its directions say.
ScoreDynamics _dynamics(LilyPondScore score) {
  final starts = [0.0];
  for (final m in score.engraving.measures) {
    starts.add(starts.last + m.duration);
  }
  return ScoreDynamics.read(score.musicXML, starts);
}

void main() {
  final score = _fixture();
  final data = score.engraving;
  final metadata = ScoreMetadata.read(score.musicXML);

  test('a LilyPond engraving read: staves in score order, bars, drawn, played, a click to its source, loaded as a score', () async {
    {
      expect([for (final p in metadata.parts) p.name], ['Flute', 'Clarinet in B♭', 'Piano', 'Voice', 'Drums']);
      expect([for (final p in metadata.parts) p.staffNumbers], [
        [1],
        [2],
        [3, 4],
        [5],
        [6],
      ]);
      expect(metadata.parts.last.isUnpitchedPercussion, isTrue);
      expect([for (final s in data.staves) s.n], [1, 2, 3, 4, 5, 6]);
      for (final s in data.staves) {
        expect(s.lines, 5);
        expect(s.height, closeTo(4 * LilyPondScore.unit, 0.01));
      }
      final tops = [for (final s in data.staves) s.top];
      expect(tops, orderedEquals([...tops]..sort()));
    }

    // A path closed and gone on with numbers alone is read to its end (they are a line's); whiteout
    // shapes are flagged as paper, text keeps font family, rotation, tspan offsets, and wide CJK bounds.
    {
      final shapes = readLilyPondSvg('<svg><g data-c="0" data-g="x" data-l="1"><path d="M0 0 L1 0 L1 1 Z 2 2 z"/></g></svg>', unit: 1).single.shapes;
      expect((shapes.single as LilyPath).ops, hasLength(6));
      final whiteout = readLilyPondSvg(
        '<svg><g data-c="1" data-g="TextScript" data-l="2">'
        '<g color="rgb(100%, 100%, 100%)"><rect x="0" y="0" width="2" height="1" fill="currentColor"/></g>'
        '<g transform="translate(3, 4) rotate(30)"><text font-family="sans-serif" font-size="2"><tspan>你好</tspan></text></g>'
        '<g transform="translate(1, 2)"><text font-size="2"><tspan x="1" y="2">a</tspan><tspan dx="3">b</tspan></text></g>'
        '</g></svg>',
        unit: 10,
      ).single.shapes;
      expect((whiteout[0] as LilyPath).paper, isTrue);
      final rotated = whiteout[1] as LilyText;
      expect(rotated.family, 'sans-serif');
      expect(rotated.rotation, closeTo(30, 1e-3));
      // Two wide CJK runes at size 20: ~40 wide, rotated 30 deg -> bounds wider than 0.5em ASCII guess.
      expect(rotated.bounds.width, greaterThan(30));
      final t1 = whiteout[2] as LilyText, t2 = whiteout[3] as LilyText;
      expect((t1.text, t2.text), ('a', 'b'));
      expect([t1.x, t1.y, t2.x], [closeTo(20, 1e-3), closeTo(40, 1e-3), closeTo(50, 1e-3)]);
      // Through CommandWriter -> EngravingData -> ScoreDisplayList: paper paint uses paper colour (or clear),
      // sans-serif recorded in fontNames, rotated text becomes RotatedGlyphItem.
      const minimalData = '{"t":"ctx","s":0,"k":0,"n":"Score","id":"","p":-1}\n'
          '{"t":"ctx","s":0,"k":2,"n":"Staff","id":"","p":0}\n'
          '{"t":"StaffSymbol","s":0,"c":0,"l":2,"k":2,"m":"0","g":"0","lines":"(4 2 0 -2 -4)"}\n'
          '{"t":"end","s":0,"m":"1"}\n';
      const minimalSvg = '<svg><g data-c="0" data-g="StaffSymbol" data-l="2">'
          '<line x1="0" y1="0" x2="10" y2="0" stroke="currentColor" stroke-width="0.1"/>'
          '<line x1="0" y1="4" x2="10" y2="4" stroke="currentColor" stroke-width="0.1"/></g>'
          '<g data-c="1" data-g="TextScript" data-l="2">'
          '<g color="rgb(100%, 100%, 100%)"><rect x="1" y="1" width="2" height="1" fill="currentColor"/></g>'
          '<g transform="translate(3, 2) rotate(45)"><text font-family="sans-serif" font-size="2"><tspan>Hi</tspan></text></g>'
          '</g></svg>';
      final mini = LilyPondScore.read(minimalSvg, minimalData);
      expect(mini.engraving.fontNames, contains('sans-serif'));
      final paperFlags = [
        for (var i = 0; i < mini.engraving.commandCount; i++)
          if (mini.engraving.commandInts[i * Cmd.words + Cmd.flags] & VBFlag.paper != 0) i,
      ];
      expect(paperFlags, hasLength(1));
      final dl = ScoreDisplayList.build(mini.engraving, const RenderStyle(paper: Color(0xFFFAFAFA), ink: Color(0xFF111111)));
      final items = dl.staves.single.items;
      expect(items.whereType<ShapeItem>().single.fill?.color.toARGB32(), 0xFFFAFAFA);
      expect(items.whereType<RotatedGlyphItem>(), hasLength(1));
      dl.dispose();
    }

    // Bars: the upbeat, then six, each where its barline is drawn.
    {
      expect([for (final m in data.measures) m.duration], [1, 3, 3, 3, 3, 3, 4]);
      expect(metadata.pickups, {0});
      expect(metadata.barNumbers.take(3), [null, '1', '2']);
      for (final (i, m) in data.measures.indexed) {
        expect(m.right, greaterThan(m.left), reason: 'bar $i');
        if (i > 0) expect(m.left, data.measures[i - 1].right);
        // Every note starts inside its bar.
        for (final x in m.onsetXs) {
          expect(x, inInclusiveRange(m.left, m.right), reason: 'bar $i');
        }
      }
      expect(data.measures[1].onsetTimes, [0, 1, 2]); // the flute's half note and crotchet, the drums' crotchets
      expect([for (final m in metadata.meters.take(7)) m?.label], ['3/4', '3/4', '3/4', '3/4', '3/4', '3/4', '2/2']);
    }

    // Drawn as an engraving: staff lines, barlines and the music on its staff.
    {
      final display = ScoreDisplayList.build(data, const RenderStyle());
      for (final layer in display.staves) {
        expect(layer.lines, hasLength(5), reason: 'staff ${layer.info.n}');
        expect(layer.lines.first.right - layer.lines.first.left, greaterThan(data.measures.last.right - data.measures.first.left));
        expect(layer.items, isNotEmpty);
        for (final item in layer.items) {
          // Nothing drawn far from its staff (lyrics under the voice's, marks over the flute's).
          expect(item.bounds.center.dy, inInclusiveRange(layer.info.top - 12 * LilyPondScore.unit, layer.info.top + 16 * LilyPondScore.unit));
        }
      }
      expect(display.barlines.items, isNotEmpty);
      // The lyrics are the voice's (staff 5), the tempo mark the flute's.
      final texts = [for (final layer in display.staves) for (final item in layer.items) if (item is ParagraphItem) (layer.info.n, item)];
      expect(texts.where((t) => t.$1 == 5), isNotEmpty);
      final tempo = data.sourceIds.indexOf('ly-tempo-52');
      expect(tempo, isNonNegative);
      final staffOfTempo = {
        for (var i = 0; i < data.commandCount; i++)
          if (data.commandInts[i * Cmd.words + Cmd.source] == tempo) data.commandInts[i * Cmd.words + Cmd.staff],
      };
      expect(staffOfTempo, {1});
      display.dispose();
    }

    // The score written for it plays: pitches, transposition, ties and the piano's voices.
    {
      final starts = [0.0];
      for (final m in data.measures) {
        starts.add(starts.last + m.duration);
      }
      final notes = soundingNotes(score.musicXML, starts).toList();
      final flute = [for (final n in notes) if (n.partId == 'P1') n];
      expect((flute.first.midi, flute.first.start, flute.first.end), (74, 0.0, 1.0)); // d''
      // e2.~ e4: tied on into the next bar.
      final tied = flute.singleWhere((n) => n.tied);
      expect(flute.where((n) => n.midi == tied.midi && n.end == tied.start), hasLength(1));
      expect(tied.start, 13);
      // The B♭ clarinet's written a' sounds g'.
      final clarinet = [for (final n in notes) if (n.partId == 'P2') n];
      expect(clarinet.first.midi, 67);
      // The piano: the crossing note is the upper staff's voice drawn on the lower staff.
      final piano = [for (final n in notes) if (n.partId == 'P3') n];
      final crossing = piano.where((n) => n.start >= 11 && n.start < 13 && n.staff == 2).toList();
      expect(crossing.map((n) => n.midi), [43, 45]); // g,, a (from d')
      expect(piano.where((n) => n.start == 4 && n.staff == 2).map((n) => n.midi).toSet(), {48, 36}); // the two voices' c and C
      // The tuplet's notes a third of a crotchet each.
      final tuplet = piano.where((n) => n.start >= 4 && n.start < 5 && n.staff == 1).toList();
      expect([for (final n in tuplet) n.end - n.start], [for (final _ in tuplet) closeTo(1 / 3, 1e-9)]);
      expect(metadata.tempo, 120);
    }

    // A click finds where in the source a note is.
    {
      final first = data.measures.first.onsetXs.first;
      final staff = data.staves.first;
      final link = score.linkAt(Offset(first + LilyPondScore.unit / 2, staff.top + LilyPondScore.unit), staff: 1);
      expect(link, isNotNull);
      expect((link!.file, link.line), ('/score/fixture.ly', 14)); // \partial 4 d4
      expect(score.linksOnLine('/score/fixture.ly', 14), isNotEmpty);
      expect(score.links.map((l) => l.bounds.left), orderedEquals([...score.links.map((l) => l.bounds.left)]..sort()));
    }

    // Loaded as a score, a vertical spacer gets a staff of its own.
    {
      const spacer = VerticalSpacer(id: 'spacer-1', key: SpacerKey.bFlat, lines: true);
      final loaded = LilyPondScore.read(File('test/lilypond/fixture.svg').readAsStringSync(), File('test/lilypond/fixture.jsonl').readAsStringSync());
      final plain = LoadedScore.fromLilyPond(loaded, const EngraveRequest());
      expect(plain.duration, greaterThan(0));
      expect(plain.lilypond, same(loaded));
      expect(plain.condensed, isEmpty);
      final spaced = LoadedScore.fromLilyPond(loaded, const EngraveRequest(spacers: [spacer]));
      final n = spaced.metadata.parts.last.staffNumbers.single;
      expect(spaced.metadata.parts.last.id, 'spacer-1');
      expect([for (final s in spaced.engraving.staves) s.n], [1, 2, 3, 4, 5, 6, n]);
      final keys = [for (final s in spaced.engraving.signatures) if (s is KeySignature && s.staff == n) s.fifths];
      expect(keys, [3, 1]); // the flute's G and F majors, for a B♭ instrument
      final display = ScoreDisplayList.build(spaced.engraving, const RenderStyle());
      expect(display.staves.last.lines, hasLength(5));
      display.dispose();
      final again = await plain.withRequest(const EngraveRequest(spacers: [spacer]));
      expect(again.engraving.staves.length, 7);
      expect(again.lilypond, same(loaded));
    }

    // Played as LilyPond's repeats say (test/lilypond/form.ly): three times through, an ending each
    // time, a D.S. that leaves for the coda on its way back.
    {
      final form = LilyPondScore.read(File('test/lilypond/form-1.svg').readAsStringSync(), File('test/lilypond/form.jsonl').readAsStringSync());
      final order = ScoreMetadata.read(form.musicXML).form.playedOrder();
      expect([for (final b in order) b + 1], [1, 2, 1, 2, 1, 2, 3, 4, 3, 5, 6, 7, 8, 9, 6, 7, 10, 11]);
      // Its hairpins, and cresc. in words, swell what the player map shows.
      final dynamics = _dynamics(form);
      expect(dynamics.at('P1', 1.5), greaterThan(dynamics.at('P1', 0))); // c2.\< d2.\!
      expect(dynamics.at('P1', 18), lessThan(dynamics.at('P1', 15))); // a2.\> b2.\!
      expect(dynamics.at('P1', 24), greaterThan(dynamics.at('P1', 21))); // c2.\cresc d2.\!
      // Titled as its \header says: the file's title and composer, the score's piece.
      expect(ScoreMetadata.read(form.musicXML).title, 'Suite');
      expect(form.musicXML, allOf(contains('<movement-title>Menuet</movement-title>'), contains('<creator type="composer">J. S. Bach</creator>')));
    }

    // A file of two scores: either kept, as the first, saying which it was.
    {
      final pages = [for (final n in [1, 2]) File('test/lilypond/form-$n.svg').readAsStringSync()];
      final book = LilyPondBook.read(pages, File('test/lilypond/form.jsonl').readAsStringSync());
      expect([for (final e in book.scores) (e.index, e.title, e.piece, e.parts.join(', '), e.bars)], [
        (0, 'Suite', 'Menuet', 'Violin', 11),
        (1, 'Suite', 'Trio', 'Viola', 4),
      ]);
      final trio = book.pick(1)!;
      final read = LilyPondScore.read(trio.svg, trio.data);
      final metadata = ScoreMetadata.read(read.musicXML);
      expect([for (final p in metadata.parts) p.name], ['Viola']);
      expect(read.engraving.warnings, isEmpty);
      expect(metadata.form.playedOrder(), [0, 1, 2, 3, 0, 1]); // D.C. al Fine
      // Kept, it is still the second.
      expect(LilyPondBook.pickedIn(trio.data), 1);
      final kept = LilyPondBook.read([trio.svg], trio.data);
      expect([for (final e in kept.scores) e.index], [1]);
      expect(kept.pick(1)!.data, trio.data);
      expect(LilyPondBook.pickedIn(book.pick(0)!.data), 0);
    }

    // test/lilypond/cases.ly: a score apiece for what was once read wrong, each found by its piece.
    {
      final cases = LilyPondBook.read([
        for (final f in Directory('test/lilypond').listSync())
          if (f is File && RegExp(r'^cases(-\d+)?\.svg$').hasMatch(f.uri.pathSegments.last)) f.readAsStringSync(),
      ], File('test/lilypond/cases.jsonl').readAsStringSync());
      // (read without the run of it LilyPond unfolded: as Curator plays it where that can't say)
      LilyPondScore read(String piece, {bool unfolded = true}) {
        final kept = cases.pick(cases.scores.singleWhere((e) => e.piece == piece).index)!;
        return LilyPondScore.read(kept.svg, unfolded ? kept.data : kept.data.split('\n').where((l) => !l.contains('"t":"unfolded"')).join('\n'));
      }

      // Its page told by what is drawn on it, a ledger line's spanner first.
      expect(read('Ledger').engraving.measures, hasLength(2));

      // Hairpins one after another, each heard, the next starting in the bar the last stops in.
      {
        final d = _dynamics(read('Swells'));
        double at(double q) => d.at('P1', q);
        expect([at(3.5) > at(0), at(7.5) < at(4), at(23) > at(16), at(31) < at(24)], everyElement(isTrue));
        // c4\< d\! e\> f\!: the diminuendo from where the crescendo left it.
        expect([at(13) > at(12), at(14.5) < at(14), at(14) > at(12)], everyElement(isTrue));
      }
      // Marks every staff plays (a \global's) are each one mark: the To Coda goes past the D.S.
      expect(ScoreMetadata.read(read('Global').musicXML).form.playedOrder(), [0, 1, 2, 3, 4, 1, 2, 5, 6]);
      // Past a D.S. al Coda's coda, played as written: another D.S. al Coda, a repeat.
      expect(ScoreMetadata.read(read('Codas').musicXML).form.playedOrder(), [0, 1, 2, 3, 1, 2, 4, 5, 6, 7, 5, 6, 8]);
      expect(ScoreMetadata.read(read('Coda Repeat').musicXML).form.playedOrder(), [0, 1, 2, 1, 3, 4, 3, 4, 5]);
      // Segno repeats taken more than once, as LilyPond unfolds them.
      expect([
        for (final piece in ['Three Times', 'Three Times, Alternatives', 'Three Times, Coda Mark'])
          ScoreMetadata.read(read(piece).musicXML).form.playedOrder(),
      ], [
        [0, 1, 2, 1, 2, 1, 2, 3],
        [0, 1, 2, 1, 2, 1, 3, 4],
        [0, 1, 2, 1, 2, 1, 2, 3],
      ]);
      // An ending for three times through ("1.–3.").
      expect(ScoreMetadata.read(read('Ranges').musicXML).form.playedOrder(), [0, 1, 2, 1, 2, 1, 2, 1, 3, 4]);
      // The last ending for two times through sends back once (its own repeat was counted from its first time, the second).
      expect(ScoreMetadata.read(read('Last Ending Twice').musicXML).form.playedOrder(), [0, 1, 2, 1, 3, 1, 3, 4]);
      // A repeat in another: the outer one back to its own start (where nothing is drawn), the inner one whole each time.
      expect(ScoreMetadata.read(read('Nested').musicXML).form.playedOrder(), [0, 1, 2, 1, 2, 3, 0, 1, 2, 1, 2, 3, 4]);
      // LilyPond's al Fine (\volta 2 \fine): the last time through stops at the Fine, as LilyPond unfolds it and as Curator
      // plays it without that.
      expect({
        for (final piece in ['Volta Fine', 'Volta Fine Three Times', 'D.C. al Fine', 'D.S. al Fine'])
          piece: [for (final unfolded in [true, false]) ScoreMetadata.read(read(piece, unfolded: unfolded).musicXML).form.playedOrder()],
      }, {
        'Volta Fine': [[0, 1, 0], [0, 1, 0]],
        'Volta Fine Three Times': [[0, 1, 0, 1, 0], [0, 1, 0, 1, 0]],
        'D.C. al Fine': [[0, 1, 2, 3, 0, 1], [0, 1, 2, 3, 0, 1]],
        'D.S. al Fine': [[0, 1, 2, 1], [0, 1, 2, 1]],
      });
      // Repeats in one another starting or ending together (the MusicXML's <identification> says how many at a bar), or both
      // (each staff's two, not four), one in each alternative, alternatives in another's, one played once before a
      // repeat starting inside a bar (with it), one heard several times (by stanzas, as a voice's parallel copies), and
      // repeats in a \repeat segno, or one around it, a cadenza's (its bars where barlines are drawn), a repeat with
      // alternatives of its own in an alternative, and more \repeat segno with repeats, played as LilyPond unfolds them
      // (the MusicXML says the order), alternatives in a body, repeats one in another written apart, pickup endings, and
      // going back to a bar that starts with no note drawn (a spacer's, a chord name's) or to a note split over a barline, and
      // a repeat with an \applyContext written for the engraving's contexts (played unfolded unseen, it stopped LilyPond), and
      // music two scores share, not copied (#m), each in its own order.
      expect({
        for (final piece in ['Same Start', 'Same End', 'Same Bars', 'Same Start, Alternatives', 'Alternative Repeats', 'Nested Alternatives', 'Once', 'Copies', 'Volta In Segno', 'Segno In Volta',
            'Volta Ends Segno', 'Cadenza Repeat', 'Unmetered Repeat', 'In The Last Alternative', 'In The First Alternative', 'Segno Alternatives',
            'Segno Three Times In Volta', 'Segno Alternatives In Volta', 'Segno In First Alternative', 'Segno In Segno', 'Segno Ends Volta',
            'Alternatives In Body', 'Written Apart', 'Pickup Endings', 'Spacer At Repeat', 'Spacer At Segno', 'Chord Names At Repeat',
            'Split Over Barline', 'Context Applied', 'Shared Once', 'Shared Twice'])
          piece: ScoreMetadata.read(read(piece).musicXML).form.playedOrder(),
      }, {
        'Same Start': [0, 1, 0, 1, 2, 0, 1, 0, 1, 2, 3],
        'Same End': [0, 1, 2, 1, 2, 0, 1, 2, 1, 2, 3],
        'Same Bars': [0, 1, 0, 1, 0, 1, 0, 1, 2],
        'Same Start, Alternatives': [0, 0, 1, 2, 0, 0, 1, 3, 4],
        'Alternative Repeats': [0, 1, 1, 0, 2, 2, 3],
        'Nested Alternatives': [0, 1, 2, 1, 3, 1, 4, 5, 0, 1, 2, 1, 3, 1, 4, 6, 7],
        'Once': [0, 1, 2, 3, 3, 4, 5, 6, 4, 5, 6, 7],
        'Copies': [0, 1, 0, 1, 2],
        'Volta In Segno': [0, 1, 1, 2, 1, 1, 2, 3],
        'Segno In Volta': [0, 1, 1, 2, 0, 1, 1, 2, 3],
        'Volta Ends Segno': [0, 1, 2, 1, 2, 1, 2, 1, 2, 3],
        'Cadenza Repeat': [0, 1, 1, 2],
        'Unmetered Repeat': [0, 1, 1, 2],
        'In The Last Alternative': [0, 1, 0, 2, 3, 2, 4, 5],
        'In The First Alternative': [0, 1, 2, 1, 3, 0, 4, 5],
        'Segno Alternatives': [0, 1, 2, 0, 3, 0, 1, 2, 0, 3, 4],
        'Segno Three Times In Volta': [0, 1, 1, 1, 2, 0, 1, 1, 1, 2, 3],
        'Segno Alternatives In Volta': [0, 1, 2, 1, 3, 0, 1, 2, 1, 3, 4],
        'Segno In First Alternative': [0, 1, 2, 2, 3, 1, 4, 5],
        'Segno In Segno': [0, 1, 2, 2, 3, 1, 2, 2, 3, 4],
        'Segno Ends Volta': [0, 1, 1, 0, 1, 1, 2],
        'Alternatives In Body': [0, 1, 3, 4, 0, 2, 3, 5, 6],
        'Written Apart': [0, 1, 0, 1, 0, 1, 0, 1, 2],
        'Pickup Endings': [0, 1, 2, 1, 2, 3],
        'Spacer At Repeat': [0, 1, 2, 3, 1, 2, 4, 5],
        'Spacer At Segno': [0, 1, 2, 1, 2, 3],
        'Chord Names At Repeat': [0, 1, 0, 1, 2],
        'Split Over Barline': [0, 1, 0, 1, 2],
        'Context Applied': [0, 1, 2, 1, 2, 3],
        'Shared Once': [0, 1, 2, 1, 3, 4],
        'Shared Twice': [0, 1, 2, 1, 3, 4, 0, 1, 2, 1, 3, 4],
      });
      // A repeat's end written with each context that heard it (curator.ly's for a while, no order said): once.
      {
        final kept = cases.pick(cases.scores.singleWhere((e) => e.piece == 'Copies').index)!;
        var by = 0;
        final data = [
          for (final line in kept.data.split('\n'))
            if (!line.startsWith('{"t":"unfolded"') && !(line.startsWith('{"t":"repeat"') && by >= 2))
              line.replaceAllMapped(RegExp(r'"span":(\[[^\]]*\]|null)'), (_) => '"by":${by++}'),
        ].join('\n');
        expect(ScoreMetadata.read(LilyPondScore.read(kept.svg, data).musicXML).form.playedOrder(), [0, 1, 0, 1, 2]);
      }
      // Pickup endings (a 1. of a beat, the 2. finishing its bar) one after the other, not one in another's: one ending of
      // both (one to a barline), played as its barlines say too.
      {
        final xml = read('Pickup Endings').musicXML;
        final bare = xml.replaceAll(RegExp('<miscellaneous-field name="${ScoreForm.orderField}">[^<]*</miscellaneous-field>'), '');
        expect([xml.contains('<ending number="1, 2" type="start">1. 2.</ending>'), xml.contains(ScoreForm.endingsField), ScoreMetadata.read(bare).form.playedOrder()], [
          true, false, [0, 1, 2, 1, 2, 3], //
        ]);
      }
      // Brackets on every staff (a Volta_engraver in each) written once, an ending in another's too.
      {
        final xml = read('Brackets On Every Staff').musicXML;
        expect([xml.contains('</ending><ending'), RegExp('name="${ScoreForm.endingsField}">([^<]*)').firstMatch(xml)?[1]], [false, '3-3:1 4-4:2']);
      }
      // A MusicXML's repeats, its bars apart by spaces, each one's marks by '/' (F a forward repeat, B a backward, E1,3 an
      // ending starting and its numbers, e one going on, '.' none): endings out of order, a bracket in two, a 1.
      // alone (a backward alone after it going back to where it ends), a repeat on its own 1. in another, one in a 1. (of a
      // repeat no forward starts too), one starting in a last ending, going on past it, and endings in a repeat's body (after a
      // 1. alone too), a 2. in two around a repeat in it, and a 1. starting with a repeat of its own, of a repeat no forward starts;
      // endings starting a repeat's body after bars of none, and a repeat's 1. with a repeat of its own in it, after its start;
      // a D.C. or D.S. in a 1. that sends none back (S a segno, DC a D.C., DS a D.S.): after it, the last ending.
      List<int> played(String bars) {
        Set<int>? numbers;
        return ScoreForm([
          for (final marks in [for (final bar in bars.split(' ')) bar.split('/')])
            if (marks.where((m) => m.startsWith('E')).firstOrNull case final e)
              BarForm(
                forward: marks.contains('F'),
                backward: marks.contains('B') ? 2 : null,
                endings: e != null ? numbers = {for (final n in e.substring(1).split(',')) int.parse(n)} : (marks.contains('e') ? numbers : null),
                endingStart: e != null,
                segnos: marks.contains('S') ? const {''} : const {},
                daCapo: marks.contains('DC'),
                dalSegno: marks.contains('DS') ? '' : null,
              ),
        ]).playedOrder();
      }
      const forms = {
        '. F E1,3/B E2/B .': [0, 1, 2, 1, 3, 1, 2, 4],
        'F . E1 E1/B E2 .': [0, 1, 2, 3, 0, 1, 4, 5],
        'F . E1/B E2 E2 .': [0, 1, 2, 0, 1, 3, 4, 5],
        'F E1/B . F B B .': [0, 1, 0, 2, 3, 4, 3, 4, 5, 5, 6],
        'F E1/B . F B . E1/B E2 .': [0, 1, 0, 2, 3, 4, 3, 4, 5, 6, 5, 7, 8],
        'F . F/E1/B E2 ./B .': [0, 1, 2, 3, 4, 0, 1, 2, 3, 4, 5],
        'F F/E1/B e/B E2': [0, 1, 1, 2, 0, 3],
        '. . E1 e/F/B e/B': [0, 1, 2, 3, 3, 4, 0, 1],
        'F E1/B E2/F . B .': [0, 1, 0, 2, 3, 4, 2, 3, 4, 5],
        'F . E1 E2 . E1/B E2 .': [0, 1, 2, 4, 5, 0, 1, 3, 4, 6, 7],
        '. F E1/B F E1 E2 . E1/B E2 .': [0, 1, 2, 1, 3, 4, 6, 7, 3, 5, 6, 8, 9],
        '. F E1/B F E1/B F/E2 B/e E2 .': [0, 1, 2, 1, 3, 4, 3, 5, 6, 5, 6, 7, 8],
        '. F/E1/B e/B E2': [0, 1, 1, 2, 0, 3],
        '. F/E1 E2 . B .': [0, 1, 3, 4, 2, 3, 4, 5],
        '. F/E1 F/e e/B e/B E2 .': [0, 1, 2, 3, 2, 3, 4, 5, 6],
        '. E1/DC E2 .': [0, 1, 0, 2, 3],
        'S . E1/DS E2 .': [0, 1, 2, 0, 1, 3, 4],
        '. E1 e/DC E2 e .': [0, 1, 2, 0, 3, 4, 5],
      };
      expect({for (final bars in forms.keys) bars: played(bars)}, forms);
      // A repeat played more than 32 times, and one of 50 in one of 40: as many times as they say (32 times the bars once the
      // most, the rest left out).
      expect([ScoreForm(const [BarForm(forward: true, backward: 40)]).playedOrder(), ScoreForm(const [BarForm(starting: 2), BarForm(ending: [50, 40])]).playedOrder()],
          [List.filled(40, 0), [for (var k = 0; k < 2000; k++) ...[0, 1]]]);
      // A piano's dynamics on a line between its staves are its own.
      {
        final d = _dynamics(read('Piano Dynamics'));
        expect([d.at('P1', 4) > d.at('P1', 0), d.at('P1', 10) < d.at('P1', 8)], [true, true]);
      }
      // Each named as its own header says, after a score set in a markup (numbered, no titles).
      expect([for (final e in cases.scores) e.piece], everyElement(isNotEmpty));
      expect(read('After').engraving.measures, hasLength(3));
      expect(read('After').musicXML, contains('<movement-title>After</movement-title>'));
      // A hairpin LilyPond threw away (never ended) swells nothing.
      {
        final d = _dynamics(read('Unterminated'));
        expect([d.at('P1', 5), d.at('P1', 13)], [d.at('P1', 1), greaterThan(d.at('P1', 9))]);
      }
      // A percent repeat's copies play what they repeat: a bar's, in a repeat, and two bars', tied as it is (a tie into it,
      // from before it, not), and of voices of their own.
      {
        final percent = read('Percent');
        final starts = [0.0];
        for (final m in percent.engraving.measures) {
          starts.add(starts.last + m.duration);
        }
        expect([for (final n in soundingNotes(percent.musicXML, starts)) (n.midi, n.tied)], [
          (60, false), (62, false), (62, false), (64, false), (64, true), (65, false), (64, false), (64, true), (65, false), //
          (67, false), (67, true), (67, false),
        ]);
        expect(ScoreMetadata.read(percent.musicXML).form.playedOrder(), [0, 1, 2, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
        // Of voices of their own, << \\ >>'s and \partCombine's.
        final voices = read('Percent Voices');
        final notes = soundingNotes(voices.musicXML, [0, 4, 8, 12]).toList();
        List<int> bar(double start) => [for (final n in notes) if (n.start >= start && n.start < start + 4) n.midi]..sort();
        expect([bar(0), bar(4), bar(8)], [
          [40, 40, 40, 40, 48, 48, 48, 48, 64, 72, 74], [40, 40, 40, 40, 48, 48, 48, 48, 64, 72, 74], [41, 50, 65], //
        ]);
        // What is written in it alone (curator.ly's number of the repeat with it): beside a voice with a percent repeat of
        // its own, a voice ending at the sign and one silent in the copy; a voice's rest with voices of their own after it;
        // and a note tied on at its end to the note after it.
        List<List<int>> bars(String piece, int count) {
          final notes = soundingNotes(read(piece).musicXML, [for (var b = 0; b <= count; b++) 4.0 * b]).toList();
          return [for (var b = 0; b < count; b++) [for (final n in notes) if (n.start >= 4 * b && n.start < 4 * b + 4) n.midi]..sort()];
        }
        expect([bars('Percent Beside Percent', 4), bars('Percent Beside Voices', 3), bars('Percent Of A Rest', 3)], [
          [[55, 64, 72, 72], [55, 64, 72, 72], [55, 64, 72, 72], [65, 74]],
          [[60, 64, 67, 72], [64, 72], [60, 74]],
          [[64, 72, 74, 76], [64, 72, 74, 76], [65]],
        ]);
        expect([for (final n in soundingNotes(read('Percent Tied On').musicXML, [0, 4, 8, 12])) (n.midi, n.tied)], [
          (60, false), (62, false), (60, false), (62, false), (62, true), //
        ]);
      }

      // CueVoice notes emit <cue/> (skipped by soundingNotes), mid-score \transposition changes
      // update concert pitch, TextSpanner emits extended dashes, tempoWholesPerMinute sets tempo,
      // LyricText emits <lyric>, and KeyCancellation positions mid-bar C-major changes.
      {
        const semData = '{"t":"ctx","s":0,"k":0,"n":"Score","id":"","p":-1}\n'
            '{"t":"ctx","s":0,"k":2,"n":"Staff","id":"","p":0}\n'
            '{"t":"ctx","s":0,"k":3,"n":"Voice","id":"","p":2}\n'
            '{"t":"ctx","s":0,"k":4,"n":"CueVoice","id":"","p":2}\n'
            '{"t":"ctx","s":0,"k":5,"n":"Lyrics","id":"","p":0}\n'
            '{"t":"VerticalAxisGroup","s":0,"c":1,"l":5,"k":5,"m":"0","g":"0","aff":"1"}\n'
            '{"t":"StaffSymbol","s":0,"c":2,"l":2,"k":2,"m":"0","g":"0","lines":"(4 2 0 -2 -4)","sp":1.0}\n'
            '{"t":"tempo","s":0,"m":"0","wpm":"30"}\n'
            '{"t":"measure","s":0,"m":"0","pos":"0","len":"1","bar":1,"sig":"(4 . 4)","timing":true}\n'
            '{"t":"KeySignature","s":0,"c":3,"l":2,"k":2,"m":"0","g":"0","alts":"((3 . 1/2))"}\n'
            '{"t":"NoteHead","s":0,"c":4,"l":2,"k":3,"m":"0","g":"0","cn":"Voice","st":2,"p":[0,0,"0"],"d":"1","tr":[-1,6,"-1/2"],"drum":"","sp":-6,"dl":0,"dd":0,"ds":"1"}\n'
            '{"t":"LyricText","s":0,"c":5,"l":5,"k":5,"m":"0","g":"0","text":"Hi"}\n'
            '{"t":"measure","s":0,"m":"1","pos":"0","len":"1","bar":2,"sig":"(4 . 4)","timing":true}\n'
            '{"t":"NoteHead","s":0,"c":6,"l":2,"k":4,"m":"1","g":"0","cn":"CueVoice","st":2,"p":[1,0,"0"],"d":"1","tr":[-1,6,"-1/2"],"drum":"","sp":1,"dl":0,"dd":0,"ds":"1"}\n'
            '{"t":"Rest","s":0,"c":7,"l":2,"k":3,"m":"1","g":"0","st":2,"d":"1","dl":0,"dd":0,"ds":"1"}\n'
            '{"t":"KeyCancellation","s":0,"c":8,"l":2,"k":2,"m":"3/2","g":"0"}\n'
            '{"t":"KeySignature","s":0,"c":9,"l":2,"k":2,"m":"3/2","g":"0","alts":"()"}\n'
            '{"t":"measure","s":0,"m":"2","pos":"0","len":"1","bar":3,"sig":"(4 . 4)","timing":true}\n'
            '{"t":"NoteHead","s":0,"c":10,"l":2,"k":3,"m":"2","g":"0","cn":"Voice","st":2,"p":[0,0,"0"],"d":"1","tr":[-1,5,"0"],"drum":"","sp":-6,"dl":0,"dd":0,"ds":"1"}\n'
            '{"t":"TextSpanner","s":0,"c":11,"l":2,"k":3,"m":"2","g":"0","text":"rit."}\n'
            '{"t":"end","s":0,"m":"3"}\n';
        const semSvg = '<svg>'
            '<g data-c="2" data-g="StaffSymbol" data-l="2">'
            '<line x1="0" y1="0" x2="60" y2="0" stroke="currentColor" stroke-width="0.1"/>'
            '<line x1="0" y1="4" x2="60" y2="4" stroke="currentColor" stroke-width="0.1"/></g>'
            '<g data-c="4" data-g="NoteHead" data-l="2"><rect x="5" y="2" width="1" height="1" fill="currentColor"/></g>'
            '<g data-c="5" data-g="LyricText" data-l="5"><g transform="translate(5, 6)"><text font-size="2"><tspan>Hi</tspan></text></g></g>'
            '<g data-c="8" data-g="KeyCancellation" data-l="2"><rect x="35" y="1" width="1" height="2" fill="currentColor"/></g>'
            '<g data-c="10" data-g="NoteHead" data-l="2"><rect x="45" y="2" width="1" height="1" fill="currentColor"/></g>'
            '<g data-c="11" data-g="TextSpanner" data-l="2"><g transform="translate(45, -2)"><text font-size="2"><tspan>rit.</tspan></text></g></g>'
            '</svg>';
        final sem = LilyPondScore.read(semSvg, semData);
        final semMeta = ScoreMetadata.read(sem.musicXML);
        expect(semMeta.tempo, 120);
        // Written C4 in B♭ (-2) = MIDI 58; CueVoice in bar 2 skipped; written C4 in A (-3) = MIDI 57.
        final semNotes = soundingNotes(sem.musicXML, [0, 4, 8, 12]).toList();
        expect([for (final n in semNotes) (n.midi, n.start)], [(58, 0.0), (57, 8.0)]);
        expect(sem.musicXML, allOf(contains('<cue/>'), contains('<lyric number="1"><text>Hi</text></lyric>'), contains('<dashes type="start"/>')));
        // Mid-bar KeyCancellation (x=35*20=700) positions the C-major key change accurately.
        final cMaj = sem.engraving.signatures.whereType<KeySignature>().last;
        expect((cMaj.fifths, cMaj.x), (0, 700.0));
        // LilyPondBook layoutPositionIn reads explicit "top" field and preserves it across selective re-engravings.
        expect(LilyPondBook.layoutPositionIn('{"t":"picked","s":-1,"index":12,"top":10}\n'), 10);
        expect(LilyPondBook.layoutPositionIn('{"t":"picked","s":-1,"index":2}\n'), 2);
        final selectiveData = '{"t":"picked","s":-1,"index":2,"top":1}\n$semData';
        final selectiveBook = LilyPondBook.read([semSvg], selectiveData);
        final selectiveKept = selectiveBook.pick(2)!;
        expect(LilyPondBook.pickedIn(selectiveKept.data), 2);
        expect(LilyPondBook.layoutPositionIn(selectiveKept.data), 1);

        // Mid-score transposition starting in C (bar 1) then switching to B♭ (bar 2) leaves bar 1 in C,
        // and decimal tempoWholesPerMinute is read as a tempo.
        const cToBbData = '{"t":"ctx","s":0,"k":0,"n":"Score","id":"","p":-1}\n'
            '{"t":"ctx","s":0,"k":2,"n":"Staff","id":"","p":0}\n'
            '{"t":"ctx","s":0,"k":3,"n":"Voice","id":"","p":2}\n'
            '{"t":"StaffSymbol","s":0,"c":2,"l":2,"k":2,"m":"0","g":"0","lines":"(4 2 0 -2 -4)","sp":1.0}\n'
            '{"t":"tempo","s":0,"m":"0","wpm":"25.5"}\n'
            '{"t":"measure","s":0,"m":"0","pos":"0","len":"1","bar":1,"sig":"(4 . 4)","timing":true}\n'
            '{"t":"NoteHead","s":0,"c":4,"l":2,"k":3,"m":"0","g":"0","cn":"Voice","st":2,"p":[0,0,"0"],"d":"1","drum":"","sp":-6,"dl":0,"dd":0,"ds":"1"}\n'
            '{"t":"measure","s":0,"m":"1","pos":"0","len":"1","bar":2,"sig":"(4 . 4)","timing":true}\n'
            '{"t":"NoteHead","s":0,"c":10,"l":2,"k":3,"m":"1","g":"0","cn":"Voice","st":2,"p":[0,0,"0"],"d":"1","tr":[-1,6,"-1/2"],"drum":"","sp":-6,"dl":0,"dd":0,"ds":"1"}\n'
            '{"t":"end","s":0,"m":"2"}\n';
        final cToBb = LilyPondScore.read(semSvg, cToBbData);
        expect(ScoreMetadata.read(cToBb.musicXML).tempo, closeTo(102.0, 0.01));
        expect([for (final n in soundingNotes(cToBb.musicXML, [0, 4, 8])) (n.midi, n.start)], [(60, 0.0), (58, 4.0)]);
      }

      // FrozenZone renders LilyPond's native vector signatures (including mixed-accidental custom
      // keys whose net fifths == 0) and aligns per-staff line spacing (e.g. TabStaff 1.5x).
      {
        final zone = FrozenZone(data, const RenderStyle());
        expect(zone.maxKeyColumn, greaterThan(0));
        final recorder = PictureRecorder();
        final canvas = Canvas(recorder);
        for (final st in data.staves) {
          zone.paintStaff(canvas, st, left: 0, top: st.top, scoreX: 0, keyColumn: zone.maxKeyColumn, fadeWidth: 16);
        }
        recorder.endRecording().dispose();
        zone.dispose();

        // A non-standard key (1 sharp + 1 flat -> fifths == 0) still gets keyColumn width from its native paths.
        const customKeyData = '{"t":"ctx","s":0,"k":0,"n":"Score","id":"","p":-1}\n'
            '{"t":"ctx","s":0,"k":2,"n":"Staff","id":"","p":0}\n'
            '{"t":"StaffSymbol","s":0,"c":1,"l":2,"k":2,"m":"0","g":"0","lines":"(4 2 0 -2 -4)"}\n'
            '{"t":"Clef","s":0,"c":2,"l":2,"k":2,"m":"0","g":"0","glyph":"clefs.G","pos":-2,"oct":0}\n'
            '{"t":"KeySignature","s":0,"c":3,"l":2,"k":2,"m":"0","g":"0","alts":"((3 . 1/2) (6 . -1/2))"}\n'
            '{"t":"end","s":0,"m":"1"}\n';
        const customKeySvg = '<svg>'
            '<g data-c="1" data-g="StaffSymbol" data-l="2">'
            '<line x1="0" y1="0" x2="40" y2="0" stroke="currentColor" stroke-width="0.1"/>'
            '<line x1="0" y1="1.5" x2="40" y2="1.5" stroke="currentColor" stroke-width="0.1"/>'
            '<line x1="0" y1="3.0" x2="40" y2="3.0" stroke="currentColor" stroke-width="0.1"/>'
            '<line x1="0" y1="4.5" x2="40" y2="4.5" stroke="currentColor" stroke-width="0.1"/>'
            '<line x1="0" y1="6.0" x2="40" y2="6.0" stroke="currentColor" stroke-width="0.1"/></g>'
            '<g data-c="2" data-g="Clef" data-l="2"><rect x="1" y="0" width="2" height="6" fill="currentColor"/></g>'
            '<g data-c="3" data-g="KeySignature" data-l="2"><rect x="4" y="1" width="2.5" height="3" fill="currentColor"/></g>'
            '</svg>';
        final custom = LilyPondScore.read(customKeySvg, customKeyData);
        final cz = FrozenZone(custom.engraving, const RenderStyle());
        expect(custom.engraving.signatures.whereType<KeySignature>().single.fifths, 0);
        expect(cz.maxKeyColumn, greaterThan(2.5));
        cz.dispose();

        // White fill + black stroke splits into a paper mask fill and an ink stroke; inline
        // styled <tspan> advances x instead of overlapping at x=0.
        final parsed = readLilyPondSvg(
          '<svg><g data-c="1" data-g="TextScript" data-l="2">'
          '<rect x="0" y="0" width="4" height="2" fill="white" stroke="black" stroke-width="0.2"/>'
          '<text font-size="2"><tspan>Hello </tspan><tspan font-weight="bold">World</tspan></text>'
          '</g></svg>',
          unit: 20,
        );
        final paths = parsed.single.shapes.whereType<LilyPath>().toList();
        expect(paths, hasLength(2));
        expect((paths[0].fill, paths[0].stroke, paths[0].paper), (true, false, true));
        expect((paths[1].fill, paths[1].stroke, paths[1].paper), (false, true, false));
        final texts = parsed.single.shapes.whereType<LilyText>().toList();
        expect(texts, hasLength(2));
        expect(texts[1].x, greaterThan(texts[0].x));
      }

      // Binary CCLP cache round-trips LilyPondScore (engraving, musicXML, links, and spacer data).
      {
        final bytes = score.toBytes();
        final restored = LilyPondScore.fromBytes(bytes);
        expect(restored, isNotNull);
        expect(restored!.musicXML, score.musicXML);
        expect(restored.engraving.commandCount, score.engraving.commandCount);
        expect(restored.engraving.staves.length, score.engraving.staves.length);
        expect(restored.links.length, score.links.length);
        expect(restored.linksOnLine('/score/fixture.ly', 14), hasLength(score.linksOnLine('/score/fixture.ly', 14).length));
        const spacer = VerticalSpacer(id: 'spacer-c', key: SpacerKey.bFlat, lines: true);
        final spaced = LoadedScore.fromLilyPond(restored, const EngraveRequest(spacers: [spacer]));
        expect(spaced.engraving.staves.length, 7);
        expect(LilyPondScore.fromBytes(null), isNull);
        expect(LilyPondScore.fromBytes(Uint8List.fromList([1, 2, 3, 4])), isNull);
      }
    }
  });
}
