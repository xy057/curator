import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:score_engine/score_engine.dart';
import 'package:xml/xml.dart';

import 'demo_score.dart';

/// A flute, two empty bars of 4/4.
const _flute = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>Flute</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1"><attributes><divisions>1</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef></attributes>
      <note><rest measure="yes"/><duration>4</duration><voice>1</voice></note></measure>
    <measure number="2"><note><rest measure="yes"/><duration>4</duration><voice>1</voice></note><barline location="right"><bar-style>light-heavy</bar-style></barline></measure>
  </part>
</score-partwise>''';

/// A flute, [bars] empty bars of 4/4.
String _fluteOf(int bars) => _flute.replaceFirst(
    RegExp(r'<measure number="2">.*</measure>'),
    [for (var i = 2; i <= bars; i++) '<measure number="$i"><note><rest measure="yes"/><duration>4</duration><voice>1</voice></note></measure>'].join());

void main() {
  test('the score editor: notes typed over rests and tied, MusicXML written, Undo and Redo putting back the bars changed, chunks drawing each thing once', () async {
    {
      // Read on another isolate, it is the score read here.
      expect((await EditableScore.parseApart(_flute)).toMusicXML(), EditableScore.parse(_flute).toMusicXML());
      await expectLater(EditableScore.parseApart('<score-timewise/>'), throwsFormatException);

      // A clef change written after a <backup> is in force from its time on, whatever the file
      // has before it: a direction at the bar's end, written with the first voice.
      {
        final score = EditableScore.parse(_flute.replaceFirst('<note><rest measure="yes"/><duration>4</duration><voice>1</voice></note></measure>',
            '<note><rest measure="yes"/><duration>4</duration><voice>1</voice></note><direction><direction-type><words>fine</words></direction-type></direction>'
                '<backup><duration>2</duration></backup><attributes><clef><sign>F</sign><line>4</line></clef></attributes>'
                '<note><rest/><duration>2</duration><voice>2</voice></note></measure>'));
        expect([score.clefAt(0, 1, 0, Frac.one).sign, score.clefAt(0, 1, 0, Frac(2)).sign, score.clefAt(0, 1, 0, Frac(3)).sign, score.clefAt(0, 1, 1, Frac.zero).sign], ['G', 'F', 'F', 'F']);
      }

      // A note shortened into tied pieces keeps its slur's start on the first of them (one, not
      // one a piece), and a slur's end goes to the last: the slur is over the whole note still.
      {
        final score = EditableScore.parse(_flute);
        const voice = VoiceKey(1, '1'), c5 = Pitch(0, 5);
        for (final bar in [0, 1]) {
          score.input(ScorePosition(0, voice, bar, Frac.zero), [InputItem(const Rhythm(NoteType.whole), [c5])]);
        }
        score.toggleSlur([...score.eventsIn(0, 0, voice).first.ids, ...score.eventsIn(0, 1, voice).first.ids]);
        for (final bar in [0, 1]) {
          score.input(ScorePosition(0, voice, bar, Frac(5, 2)), [InputItem(const Rhythm(NoteType.eighth), [c5])]);
        }
        final notes = XmlDocument.parse(score.toMusicXML()).findAllElements('note').where((n) => n.getElement('rest') == null).toList();
        String marks(XmlElement n) => [...?n.getElement('notations')?.childElements.map((e) => '${e.name.local} ${e.getAttribute('type')}')].join(', ');
        expect([for (final n in notes) (n.getElement('type')!.innerText, marks(n))], [
          ('half', 'tied start, slur start'), ('eighth', 'tied stop'), ('eighth', ''), //
          ('half', 'tied start'), ('eighth', 'tied stop, slur stop'), ('eighth', ''),
        ]);
      }

      final score = EditableScore.parse(_flute);
      const voice = VoiceKey(1, '1');
      final start = ScorePosition(0, voice, 0, Frac.zero);
      Pitch near(int step, Pitch before) => Pitch.nearest(step, before);
      var before = score.pitchBefore(start); // the clef's middle line: B4
      expect(before, const Pitch(6, 4));
      final c5 = near(0, before), d5 = near(1, c5), fSharp = near(3, d5).withAlter(1), f = near(3, fSharp);
      var at = score.input(start, [
        InputItem(const Rhythm(NoteType.quarter), [c5]),
        InputItem(const Rhythm(NoteType.eighth), [d5]),
        InputItem(const Rhythm(NoteType.eighth), [fSharp]),
        InputItem(const Rhythm(NoteType.quarter), [f]),
        InputItem(const Rhythm(NoteType.half), [c5]), // a beat left: tied on into bar 2
      ]);
      expect(at, ScorePosition(0, voice, 1, Frac.one));
      final bar1 = score.eventsIn(0, 0, voice);
      expect([for (final e in bar1) e.pitches.single], [c5, d5, fSharp, f, c5]);
      expect(bar1.last.tiedOn, isTrue);
      final bar2 = score.eventsIn(0, 1, voice);
      expect(bar2.first.pitches.single, c5);
      expect([for (final e in bar2.skip(1)) e.isRest], everyElement(isTrue)); // the rest of the bar is rests

      // The last bar filled, the caret is past it: everything asked of that place answers, and a
      // note typed there adds the bar it goes in. Undone, the bar is gone again.
      final end = score.input(at, [InputItem(const Rhythm(NoteType.half, dots: 1), [d5])]);
      expect(end, ScorePosition(0, voice, 2, Frac.zero));
      expect(score.measureCount, 2);
      expect(score.barLength(2), Frac(4));
      expect(score.describe(2, Frac.zero), '3.1');
      expect(score.keyAt(0, 2, Frac.zero).fifths, 0);
      expect(score.pitchBefore(end), d5);
      expect(score.eventBefore(end)!.pitches.single, d5);
      expect(score.eventAt(0, 1, 2, Frac.zero), isNull);
      expect(score.eventsIn(0, 2, voice), isEmpty);
      expect(score.defaultVoice(0, 1, 2), voice);
      expect(score.input(end, [InputItem(const Rhythm(NoteType.quarter), [c5])]), ScorePosition(0, voice, 2, Frac.one));
      expect(score.measureCount, 3);
      expect(score.barNumber(2), '3');
      score.undo();
      expect(score.measureCount, 2);
      score.undo();
      at = ScorePosition(0, voice, 1, Frac.one);

      final xml = XmlDocument.parse(score.toMusicXML());
      final notes = xml.findAllElements('note').toList();
      expect(xml.findAllElements('beam').length, 2); // the two eighths, beamed
      expect(notes[3].getElement('accidental')?.innerText, 'natural'); // F after F♯ in the bar
      expect(notes[2].getElement('accidental')?.innerText, 'sharp');
      expect(xml.toXmlString(), isNot(contains('cxe'))); // the editor's ids stay its own
      expect(xml.findAllElements('barline').length, 1); // the final barline kept

      // A click on a note's head finds it, and one on a dynamic the dynamic.
      score.addDynamic(start, 'mf');
      final chunk = await EditChunk.engrave(score, 0, score.measureCount);
      final galley = EditGalley([chunk]);
      final id = bar1[2].ids.single;
      final bounds = galley.boundsOf(id)!;
      expect(galley.hitTest(bounds.center), id);
      final dynamic = RegExp(r'<dynamics id="(cxe\d+)"').firstMatch(score.chunk(0, 1).xml)!.group(1)!;
      expect(galley.hitTest(galley.boundsOf(dynamic)!.center), dynamic);
      expect(galley.timeAtX(galley.xOf(0, Frac(3, 2))!), (measure: 0, time: Frac(3, 2)));
      chunk.dispose();

      // The same sound spelled as the note above, and back: F♯ is G♭, and its accidental follows.
      score.respell([id], up: true);
      expect(score.locate(id)!.pitches.single, const Pitch(4, 5, -1));
      expect(XmlDocument.parse(score.toMusicXML()).findAllElements('note').elementAt(2).getElement('accidental')?.innerText, 'flat');
      score.respell([id], up: false);
      expect(score.locate(id)!.pitches.single, fSharp);
      score.respell([id], up: false);
      expect(score.locate(id)!.pitches.single, const Pitch(2, 5, 2)); // E double sharp
      score.respell([id], up: false);
      expect(score.locate(id)!.pitches.single, const Pitch(2, 5, 2)); // no further: D would take three sharps
      score.undo();
      score.undo();
      score.undo();
      expect(score.locate(id)!.pitches.single, fSharp);

      // Pitches and rhythms change; Undo takes each back.
      score.transpose([id], steps: 1);
      expect(score.locate(id)!.pitches.single, const Pitch(4, 5)); // G5: the key's, no sharp
      score.setRhythm([bar1.first.ids.single], NoteType.half);
      expect(score.eventsIn(0, 0, voice).first.length, Frac(2));
      score.undo();
      score.undo();
      expect(score.locate(id)!.pitches.single, fSharp);
      while (score.canUndo) {
        score.undo();
      }
      expect(score.eventsIn(0, 0, voice).single.isRest, isTrue);
    }

    // Undo and Redo put back the bars a step changed, and only what is in the score has an id.
    {
      final score = EditableScore.parse(demoScore());
      // (The space between bars aside: a part whose bars were counted again is written without.)
      String written() => score.toMusicXML().replaceAll(RegExp(r'>\s+<'), '><');
      final states = [written()];
      final voice = score.voicesIn(0, 2).first;
      final at = ScorePosition(0, voice, 2, Frac.zero);
      score.input(at, [InputItem(const Rhythm(NoteType.quarter), [const Pitch(0, 5)])]);
      states.add(written());
      final had = {...score.ids};
      score.addDynamic(at, 'mf');
      states.add(written());
      // Nudged on a quarter space (⌘⌥→), then back as far: relative-x in tenths, then none.
      final mf = score.markingsOf(score.ids.where((id) => !had.contains(id))).single.id;
      score.nudgeMarkings([mf], 2.5);
      int nudged(String xml) => '<dynamics relative-x="2.5">'.allMatches(xml).length;
      expect(nudged(written()), nudged(states.last) + 1);
      states.add(written());
      score.nudgeMarkings([mf], -2.5);
      expect(written(), states[states.length - 2]);
      states.add(written());
      // What is in force in a bar, and where a note is, follow the bars before it.
      final key = score.keyAt(0, 6, Frac.zero).fifths;
      final later = score.eventsIn(0, 5, score.voicesIn(0, 5).first).first.ids.first;
      expect(score.whereIs(later)!.measure, 5);
      score.addBars(3, 2); // the bars' number changes: every bar after is put back
      states.add(written());
      expect(score.whereIs(later)!.measure, 7);
      score.setKey(1, KeySig.parse('A')!);
      states.add(written());
      expect(score.keyAt(0, 8, Frac.zero).fifths, 3);
      expect(score.keyAt(0, 0, Frac.zero).fifths, key);
      // A B♭ clarinet in F♯ major is written in A♭ (four flats), never past seven sharps.
      final clarinet = EditableScore.parse('<?xml version="1.0"?><score-partwise version="4.0"><part-list><score-part id="P1"><part-name>Clarinet</part-name>'
          '</score-part></part-list><part id="P1"><measure number="1"><attributes><divisions>1</divisions><key><fifths>2</fifths></key><time><beats>4</beats>'
          '<beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef><transpose><diatonic>-1</diatonic><chromatic>-2</chromatic></transpose>'
          '</attributes><note><rest measure="yes"/><duration>4</duration></note></measure></part></score-partwise>');
      clarinet.setKey(0, KeySig.parse('F#')!);
      expect(RegExp(r'<fifths>(-?\d+)</fifths>').firstMatch(clarinet.toMusicXML())?[1], '-4');
      score.deleteBars(0, 1);
      states.add(written());
      for (var i = states.length - 2; i >= 0; i--) {
        score.undo();
        expect(written(), states[i], reason: 'undone to state $i');
      }
      expect(score.canUndo, isFalse);
      expect(score.keyAt(0, 6, Frac.zero).fifths, key);
      expect(score.whereIs(later)!.measure, 5);
      // A step of one bar says one bar changed.
      score.takeChanged();
      score.redo();
      final changed = score.takeChanged();
      expect(changed.bars, {2});
      expect(changed.from, isNull);
      for (var i = 2; i < states.length; i++) {
        score.redo();
        expect(written(), states[i], reason: 'redone to state $i');
      }
      expect(score.canRedo, isFalse);
      // A clef goes on into the bars after it: they are engraved again too, set and taken back.
      score.takeChanged();
      score.setClef(ScorePosition(0, voice, 3, Frac.zero), Clef.named('bass')!);
      expect(score.takeChanged().from, 4);
      score.undo();
      expect(score.takeChanged().from, 4);
      score.redo();
      expect(score.takeChanged().from, 4);
      score.undo();

      // A triplet needs finer divisions in every bar of its part: only its own bar is engraved again.
      score.takeChanged();
      score.input(at, [InputItem(const Rhythm(NoteType.eighth, tuplet: Tuplet(7, 4, NoteType.eighth)), [const Pitch(0, 5)])]);
      expect(score.takeChanged().bars, {2});
      expect(EditableScore.parse(score.toMusicXML()).eventsIn(0, 2, voice).first.length, Frac(2, 7));

      // A dynamic deleted is nothing in the score; undone, it is again.
      final flute = EditableScore.parse(_flute);
      final start = ScorePosition(0, const VoiceKey(1, '1'), 0, Frac.zero);
      flute.addDynamic(start, 'p');
      final id = RegExp(r'<direction[^>]* id="(cxe\d+)"').firstMatch(flute.chunk(0, 2).xml)!.group(1)!;
      expect(flute.has(id), isTrue);
      flute.delete([id]);
      expect(flute.has(id), isFalse);
      flute.undo();
      expect(flute.has(id), isTrue);
      flute.undo();
      expect(flute.has(id), isFalse);
    }

    // Chunks side by side draw what one engraving of the whole score does, each thing once.
    {
      final score = EditableScore.parse(_fluteOf(12));
      const voice = VoiceKey(1, '1');
      var at = ScorePosition(0, voice, 0, Frac.zero);
      for (var i = 0; i < 24; i++) {
        at = score.input(at, [InputItem(const Rhythm(NoteType.half), [Pitch(i % 7, 4)])]);
      }
      List<String> idsIn(int m) => [for (final e in score.eventsIn(0, m, voice)) e.ids.first];
      // Across the barline between bars 4 and 5, where chunks of two and of four bars both meet:
      // a tie, a slur, a hairpin, a clef and a key and a time signature that change, a repeat
      // that ends and one that starts; and a slur over bars 1 to 4, longer than a chunk of two.
      score.input(ScorePosition(0, voice, 3, Frac(3)), [InputItem(const Rhythm(NoteType.half), [const Pitch(4, 4)])]);
      score.toggleSlur([idsIn(3)[1], idsIn(4).last]);
      score.addHairpin(ScorePosition(0, voice, 3, Frac.one), ScorePosition(0, voice, 4, Frac(3)), crescendo: true);
      score.setClef(ScorePosition(0, voice, 4, Frac.zero), Clef.named('alto')!);
      score.setKey(4, KeySig.parse('Eb')!);
      score.setTime(4, TimeSig.parse('3/4')!);
      score.setBarline(3, ':|:');
      score.setEnding(2, 3, [1]);
      score.setEnding(4, 5, [2]);
      score.toggleSlur([idsIn(0).first, idsIn(3).first]);
      final slur = RegExp(r'<slur[^>]*type="start"[^>]* id="(cxe\d+)"|<slur[^>]* id="(cxe\d+)"[^>]*type="start"').allMatches(score.chunk(3, 4).xml).map((m) => m.group(1) ?? m.group(2)!).first;

      int drawn(EditChunk c) => [...c.list.staves, c.list.barlines].fold(0, (n, layer) => n + layer.items.where(c.owns).length);
      final whole = await EditChunk.engrave(score, 0, 12);
      expect((whole.lead, whole.trail), (0, 0));
      for (final bars in [2, 4]) {
        final chunks = [for (var from = 0; from < 12; from += bars) await EditChunk.engrave(score, from, from + bars)];
        expect(chunks.fold(0, (n, c) => n + drawn(c)), drawn(whole), reason: 'chunks of $bars bars');
        // The first of two bars is engraved with a third, where its slur ends.
        expect(chunks.first.trail, bars == 2 ? 2 : 1);
        // The slur over the barline is the chunk's it starts in, whole, and found on either side.
        final galley = EditGalley(chunks, bars: bars);
        final before = chunks[4 ~/ bars - 1], after = chunks[4 ~/ bars];
        expect(before.outlines[slur], isNotNull);
        expect(after.outlines[slur], isNull);
        final seam = galley.barOf(4)!.left, bounds = galley.boundsOf(slur)!;
        expect(bounds.left, lessThan(seam));
        expect(bounds.right, greaterThan(seam));
        expect(before.spill, greaterThan(0));
        // Bars are where they are in the whole score, to a hair.
        final one = EditGalley([whole]);
        for (var m = 0; m < 12; m++) {
          expect(galley.barOf(m)!.right - galley.barOf(m)!.left, closeTo(one.barOf(m)!.right - one.barOf(m)!.left, 1), reason: 'bar $m, chunks of $bars');
          expect(galley.barOf(m)!.left, closeTo(one.barOf(m)!.left, 20), reason: 'bar $m, chunks of $bars');
        }
        expect(galley.timeAtX(galley.xOf(5, Frac(2))!), (measure: 5, time: Frac(2)));
        // Everything selected is drawn as each thing selected is in turn: found from what a
        // chunk draws when more is selected than that, from what is selected otherwise.
        List<String> draws(Iterable<Set<String>> selections) {
          final canvas = TestRecordingCanvas();
          for (final ids in selections) {
            galley.paintOnly(canvas, Rect.fromLTWH(0, 0, galley.width, galley.height), ids, const Color(0xFF3366FF));
          }
          return [
            for (final i in canvas.invocations)
              if ('${i.invocation.memberName}'.contains('draw')) '${i.invocation.memberName} ${i.invocation.positionalArguments}',
          ]..sort();
        }

        final all = {...score.ids};
        expect(all.length, greaterThan(chunks.first.list.sourced.length));
        expect(draws([all]), draws([for (final id in all) {id}]));
        expect(draws([all]), isNotEmpty);
        for (final c in chunks) {
          c.dispose();
        }
      }
      whole.dispose();
      expect([for (final staves in [1, 2, 4, 5, 8, 12, 21, 60]) EditChunk.barsFor(staves)], [6, 6, 6, 4, 3, 2, 2, 2]);
    }

    // Bars deleted from two instruments (and the score's length set outright): each keeps what they set (the piano its staves, clefs and divisions, not
    // only the first instrument), and only the last bars' going moves the final barline.
    {
      final score = EditableScore.parse(flutePianoScore);
      score.addBars(2, 2);
      score.setBarline(3, '|]');
      score.deleteBars(2, 1); // not the last bar: the final barline stays where it is
      expect('light-heavy'.allMatches(score.toMusicXML()).length, 2, reason: 'one final barline an instrument');
      score.deleteBars(0, 2);
      final again = EditableScore.parse(score.toMusicXML());
      expect(again.measureCount, 1);
      expect(again.parts[1].staves, 2);
      expect((again.clefAt(1, 2, 0, Frac.zero).sign, again.barLength(0)), ('F', Frac(4)));
      expect([for (final e in again.eventsIn(1, 0, again.voicesIn(1, 0).first)) e.length], [Frac(4)], reason: 'its divisions are still said');
      expect('light-heavy'.allMatches(score.toMusicXML()).length, 2);

      // Its length set outright: bars added at the end, or the last taken off; never none.
      again.setBarCount(5);
      expect(again.measureCount, 5);
      again.setBarCount(2);
      expect(again.measureCount, 2);
      again.undo();
      expect(again.measureCount, 5, reason: 'one Undo step');
      again.setBarCount(2);
      again.setBarCount(0);
      expect(again.measureCount, 2);
    }

    // A slur taken off again (S on its first note) leaves the notes as they were, a lyric too.
    {
      final score = EditableScore.parse(_fluteOf(2));
      const voice = VoiceKey(1, '1');
      score.input(ScorePosition(0, voice, 0, Frac.zero), [for (var i = 0; i < 4; i++) InputItem(const Rhythm(NoteType.quarter), [Pitch(i, 4)])]);
      score.setLyric(score.eventsIn(0, 0, voice).first.ids.first, 'la');
      final plain = score.toMusicXML();
      final ids = [for (final e in score.eventsIn(0, 0, voice)) e.ids.first];
      score.toggleSlur([ids[0], ids[2]]);
      expect('<slur'.allMatches(score.toMusicXML()).length, 2);
      score.toggleSlur([ids[0]]);
      expect(score.toMusicXML(), plain);
      // A letter given to it (outside note input) changes its pitch only: the note it was, its
      // lyric and its marks kept.
      score.toggleMark([ids[0]], 'staccato');
      score.setStep([ids[0]], 1);
      final note = score.eventsIn(0, 0, voice).first;
      expect((note.ids.first, note.pitches.single.name), (ids[0], 'D4'));
      expect(['<text>la</text>', '<staccato'].every(score.toMusicXML().contains), isTrue);
    }

    // Notes pasted are notes of their own: each has its id, so one found by it is the copy, not what it was copied from.
    {
      final score = EditableScore.parse(_fluteOf(2));
      const voice = VoiceKey(1, '1');
      score.input(ScorePosition(0, voice, 0, Frac.zero), [for (var i = 0; i < 4; i++) InputItem(const Rhythm(NoteType.quarter), [Pitch(i, 4)])]);
      List<String> idsIn(int m) => [for (final e in score.eventsIn(0, m, voice)) ...e.ids];
      final copied = idsIn(0);
      score.toggleSlur([copied[0], copied[2]]);
      score.paste(ScorePosition(0, voice, 1, Frac.zero), score.copy(copied));
      expect({...idsIn(0), ...idsIn(1)}.length, 8);
      expect(idsIn(0), copied);
      expect([for (final id in idsIn(1)) score.locate(id)!.position.measure], everyElement(1));
      expect([for (final id in copied) score.locate(id)!.position.measure], everyElement(0));
      expect(RegExp(r'id="(cxe\d+)"').allMatches(score.chunk(0, 2).xml).map((m) => m[1]).toSet().length, RegExp(r'id="cxe').allMatches(score.chunk(0, 2).xml).length,
          reason: 'the slur copied with them has its own too');
      score.transpose([idsIn(1).first], octaves: 1);
      expect((score.eventsIn(0, 0, voice).first.pitches.single.octave, score.eventsIn(0, 1, voice).first.pitches.single.octave), (4, 5));
      // Two notes tied, copied: pasted, still tied.
      score.input(ScorePosition(0, voice, 0, Frac.zero),
          [const InputItem(Rhythm(NoteType.half), [Pitch(0, 4)]), const InputItem(Rhythm(NoteType.half), [Pitch(0, 4)], tieFrom: true)]);
      score.paste(ScorePosition(0, voice, 1, Frac.zero), score.copy(idsIn(0)));
      expect([for (final m in [0, 1]) score.eventsIn(0, m, voice).first.tiedOn], [true, true]);
      expect([for (final type in ['start', 'stop']) '<tie type="$type"/>'.allMatches(score.toMusicXML()).length], [2, 2]);
    }

    // A tied note deleted or written over leaves the note it was tied to tied to nothing: never
    // half a tie (one tied from nothing is drawn and heard as tied).
    {
      final score = EditableScore.parse(_fluteOf(2));
      const voice = VoiceKey(1, '1');
      const c = Pitch(0, 4);
      void tiedPair() => score.input(ScorePosition(0, voice, 0, Frac.zero), [const InputItem(Rhythm(NoteType.half), [c]), const InputItem(Rhythm(NoteType.half), [c], tieFrom: true)]);
      List<int> ties() => [for (final type in ['start', 'stop']) '<tie type="$type"/>'.allMatches(score.toMusicXML()).length];
      tiedPair();
      expect(ties(), [1, 1]);
      score.delete([score.eventsIn(0, 0, voice)[1].ids.first]); // the second goes
      expect(ties(), [0, 0]);
      tiedPair();
      score.delete([score.eventsIn(0, 0, voice)[0].ids.first]); // the first goes
      expect(ties(), [0, 0]);
      tiedPair();
      score.input(ScorePosition(0, voice, 0, Frac(2)), [const InputItem(Rhythm(NoteType.half), [Pitch(1, 4)])]); // D over the second
      expect(ties(), [0, 0]);
      tiedPair();
      score.input(ScorePosition(0, voice, 0, Frac.zero), [const InputItem(Rhythm(NoteType.quarter), [Pitch(1, 4)])]); // D over half the first
      expect(ties(), [0, 0]);
    }

    // Bars added before a bar that changes the time signature are as long as the one before them says.
    {
      final score = EditableScore.parse(_fluteOf(4));
      score.setTime(2, TimeSig.parse('6/8')!);
      score.addBars(2, 1); // between the 4/4 bars and the 6/8
      expect([for (var m = 0; m < 5; m++) score.barLength(m)], [Frac(4), Frac(4), Frac(4), Frac(3), Frac(3)]);
      expect([for (var m = 0; m < 5; m++) score.eventsIn(0, m, const VoiceKey(1, '1')).single.length], [Frac(4), Frac(4), Frac(4), Frac(3), Frac(3)]);
      score.addBars(0, 1); // before the first: the score's own
      score.addBars(6, 1); // at the end: the last one's
      expect((score.barLength(0), score.eventsIn(0, 0, const VoiceKey(1, '1')).single.length), (Frac(4), Frac(4)));
      expect((score.barLength(6), score.eventsIn(0, 6, const VoiceKey(1, '1')).single.length), (Frac(3), Frac(3)));
    }

    // Hardened model invariants: rollback on exception, cross-staff chords, microtones, cue notes,
    // multi-staff spans, out-of-range guards, ties/chords/rhythm/grace/beaming/bar-edits/lyrics,
    // barMap, rescaled-only Undo, and DOM-level ID stripping.
    {
      // 1. edit() rolls back partial changes if an exception is thrown.
      final score = EditableScore.parse(_fluteOf(2));
      const voice = VoiceKey(1, '1');
      final before = score.toMusicXML();
      expect(() => score.edit(() {
            score.input(ScorePosition(0, voice, 0, Frac.zero), [const InputItem(Rhythm(NoteType.quarter), [Pitch(0, 4)])]);
            throw StateError('boom');
          }), throwsStateError);
      expect(score.toMusicXML(), before);
      expect(score.canUndo, isFalse);

      // 2. Out-of-range bar (caret past last bar) does not throw RangeError on marking/attribute edits.
      final past = ScorePosition(0, voice, score.measureCount, Frac.zero);
      score.addDynamic(past, 'f');
      score.setClef(past, Clef.named('bass')!);
      score.setKey(score.measureCount, KeySig.parse('G')!);
      score.setTime(score.measureCount, TimeSig.parse('3/4')!);
      expect(score.setBarline(score.measureCount, '||'), isFalse);

      // 3. Cross-staff chords, microtonal accidentals, and cue notes survive edits in the same bar.
      const richXml = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
  <part id="P1"><measure number="1">
    <attributes><divisions>2</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time><staves>2</staves>
      <clef number="1"><sign>G</sign><line>2</line></clef><clef number="2"><sign>F</sign><line>4</line></clef></attributes>
    <note><pitch><step>C</step><octave>5</octave></pitch><duration>4</duration><voice>1</voice><type>half</type><staff>1</staff></note>
    <note><chord/><pitch><step>G</step><octave>3</octave></pitch><duration>4</duration><voice>1</voice><type>half</type><staff>2</staff></note>
    <note><pitch><step>D</step><alter>0.5</alter><octave>5</octave></pitch><duration>4</duration><voice>1</voice><type>half</type><accidental>quarter-sharp</accidental><staff>1</staff></note>
    <note><cue/><pitch><step>E</step><octave>5</octave></pitch><duration>2</duration><voice>1</voice><type>quarter</type><staff>1</staff></note>
    <backup><duration>8</duration></backup>
    <note><rest measure="yes"/><duration>8</duration><voice>5</voice><staff>2</staff></note>
  </measure></part>
</score-partwise>''';
      final rich = EditableScore.parse(richXml);
      rich.addText(ScorePosition(0, const VoiceKey(1, '1'), 0, Frac.zero), 'id="cxe1" literal');
      final richOut = rich.toMusicXML();
      expect(richOut, contains('<chord/><pitch><step>G</step><octave>3</octave></pitch><duration>4</duration><voice>1</voice><type>half</type><staff>2</staff>'));
      expect(richOut, contains('<accidental>quarter-sharp</accidental>'));
      expect(richOut, contains('<cue/>'));
      expect(richOut, contains('id="cxe1" literal'));

      // 4. Multi-staff simultaneous slurs/hairpins are not stripped and pick unused numbers.
      final piano = EditableScore.parse(flutePianoScore);
      const rh = VoiceKey(1, '1'), lh = VoiceKey(2, '2');
      piano.input(ScorePosition(1, rh, 0, Frac.zero), [const InputItem(Rhythm(NoteType.half), [Pitch(0, 5)]), const InputItem(Rhythm(NoteType.half), [Pitch(1, 5)])]);
      piano.input(ScorePosition(1, lh, 0, Frac.zero), [const InputItem(Rhythm(NoteType.half), [Pitch(0, 3)]), const InputItem(Rhythm(NoteType.half), [Pitch(1, 3)])]);
      piano.toggleSlur([for (final e in piano.eventsIn(1, 0, rh)) ...e.ids]);
      piano.toggleSlur([for (final e in piano.eventsIn(1, 0, lh)) ...e.ids]);
      expect('<slur '.allMatches(piano.chunk(0, 1).xml).length, 4);

      // 5. Transpose/setAlter untie and deduplicate chords; addToChord does not copy ties; toggleTie honours chord note selection.
      final s2 = EditableScore.parse(_fluteOf(2));
      s2.input(ScorePosition(0, voice, 0, Frac.zero), [
        const InputItem(Rhythm(NoteType.half), [Pitch(0, 4), Pitch(2, 4)]),
        const InputItem(Rhythm(NoteType.half), [Pitch(0, 4), Pitch(2, 4)]),
      ]);
      final ev0 = s2.eventsIn(0, 0, voice)[0];
      s2.toggleTie([ev0.ids.first]); // tie C4 only, not E4
      expect('<tie type="start"/>'.allMatches(s2.toMusicXML()).length, 1);
      s2.addToChord(ev0.position, const Pitch(4, 4)); // G4 must NOT inherit C4's tie
      expect('<tie type="start"/>'.allMatches(s2.toMusicXML()).length, 1);
      s2.setAlter([ev0.ids.first], 1); // C♯4 unties from C4
      expect('<tie '.allMatches(s2.toMusicXML()).length, 0);
      s2.transpose([ev0.ids.first], steps: 2); // moves to E4, deduplicating with existing E4
      expect(s2.eventsIn(0, 0, voice).first.pitches.length, 2);

      // 6. Contiguous setRhythm lengthening ripples sequentially; beaming in 4/4 and grace notes don't break beams.
      final s3 = EditableScore.parse(_fluteOf(2));
      s3.input(ScorePosition(0, voice, 0, Frac.zero), [for (var i = 0; i < 4; i++) InputItem(const Rhythm(NoteType.eighth), [Pitch(i, 4)])]);
      s3.addGrace(ScorePosition(0, voice, 0, Frac(1, 2)), [const Pitch(5, 4)]);
      expect('<beam number="1">'.allMatches(s3.toMusicXML()).length, 4, reason: '4 eighths in 4/4 beam together even with grace note');
      final copiedWithGrace = s3.copy([for (final e in s3.eventsIn(0, 0, voice).take(2)) ...e.ids]);
      s3.paste(ScorePosition(0, voice, 1, Frac.zero), copiedWithGrace);
      expect('<grace'.allMatches(s3.toMusicXML()).length, 2, reason: 'grace notes travel with copy/paste');
      // Lengthening two adjacent eighths to quarters packs both into beats 1 and 2 instead of overwriting the second.
      final bar0Ids = [for (final e in s3.eventsIn(0, 0, voice).take(2)) ...e.ids];
      s3.setRhythm(bar0Ids, NoteType.quarter);
      expect(s3.eventsIn(0, 0, voice).take(2).map((e) => (e.position.time, e.length)).toList(), [(Frac.zero, Frac.one), (Frac.one, Frac.one)]);

      // 7. deleteBars carries mid-bar clefs, tracks barMap, and setBarline(start: true) opens bar 2;
      // setTime clamps Fine jump; liftMarkings works on bar-end Fine; setLyric updates next syllabic.
      final s4 = EditableScore.parse(_fluteOf(4));
      s4.setClef(ScorePosition(0, voice, 1, Frac(2)), Clef.named('bass')!);
      s4.deleteBars(1, 1);
      expect(s4.clefAt(0, 1, 1, Frac.zero).sign, 'F', reason: 'mid-bar clef carried to next bar');
      expect(s4.barMap, {0: 0, 2: 1, 3: 2});
      s4.undo();
      expect(s4.barMap, {0: 0, 1: 1, 2: 2, 3: 3});
      expect(s4.setBarline(1, '|:', start: true), isTrue);
      expect(s4.toMusicXML(), contains('direction="forward"'));
      s4.addJump(0, 'fine');
      s4.setTime(0, TimeSig.parse('3/4')!);
      expect(s4.toMusicXML(), contains('fine="yes"'), reason: 'Fine jump clamped to new bar end');
      final fineId = s4.markingsOf(s4.ids).first.id;
      s4.liftMarkings([fineId], 1);
      expect(s4.markingsOf([fineId]).single.below, isTrue);

      // 8. Lyric hyphen updates following note's syllabic; rescaled-only Undo only marks edited bar dirty.
      final s5 = EditableScore.parse(_fluteOf(4));
      s5.input(ScorePosition(0, voice, 0, Frac.zero), [const InputItem(Rhythm(NoteType.half), [Pitch(0, 4)]), const InputItem(Rhythm(NoteType.half), [Pitch(1, 4)])]);
      final nIds = [for (final e in s5.eventsIn(0, 0, voice)) e.ids.first];
      s5.setLyric(nIds[0], 'hel-');
      s5.setLyric(nIds[1], 'lo');
      expect(s5.toMusicXML(), contains('<syllabic>end</syllabic>'));
      s5.setLyric(nIds[0], 'hi');
      expect(s5.toMusicXML(), isNot(contains('<syllabic>end</syllabic>')));
      s5.takeChanged();
      s5.input(ScorePosition(0, voice, 2, Frac.zero), [const InputItem(Rhythm(NoteType.eighth, tuplet: Tuplet(3, 2, NoteType.eighth)), [Pitch(0, 4)])]);
      s5.takeChanged();
      s5.undo();
      expect(s5.takeChanged().bars, {2}, reason: 'rescaled-only bars not re-engraved on Undo');

      // 9. Cautionary accidental, flip, moveVoice, setImplicit, editableMarking/updateMarkingText.
      s5.toggleCautionary([nIds[0]]);
      expect(s5.toMusicXML(), contains('cautionary="yes"'));
      s5.flip([nIds[0]]);
      expect(s5.toMusicXML(), contains('<stem>'));
      s5.moveVoice([nIds[1]], const VoiceKey(1, '2'));
      expect(s5.voicesIn(0, 0), contains(const VoiceKey(1, '2')));
      s5.setImplicit(0, true);
      expect(s5.barNumber(0), '0');
      s5.addText(ScorePosition(0, voice, 0, Frac.zero), 'dolce');
      final txtId = s5.markingsOf(s5.ids).last.id;
      expect(s5.editableMarking(txtId), (kind: 'text', text: 'dolce'));
      expect(s5.updateMarkingText(txtId, 'espressivo'), isTrue);
      expect(s5.editableMarking(txtId), (kind: 'text', text: 'espressivo'));

      // 10. EditGalley empty-chunks safety, long-span spill hitTest (>2 chunks away), and grand-staff continuous barlines.
      final emptyGalley = EditGalley(const []);
      expect(emptyGalley.timeAtX(10), isNull);
      expect(emptyGalley.timeNearX(10), isNull);
      expect(emptyGalley.chunkLeft(0), 0.0);
      final longScore = EditableScore.parse(_fluteOf(8));
      for (var m = 0; m < 8; m++) {
        longScore.input(ScorePosition(0, voice, m, Frac.zero), [const InputItem(Rhythm(NoteType.whole), [Pitch(0, 5)])]);
      }
      longScore.toggleSlur([longScore.eventsIn(0, 0, voice).first.ids.first, longScore.eventsIn(0, 6, voice).first.ids.first]);
      final longSlur = RegExp(r'<slur[^>]*type="start"[^>]* id="(cxe\d+)"|<slur[^>]* id="(cxe\d+)"[^>]*type="start"').firstMatch(longScore.chunk(0, 2).xml)!;
      final longSlurId = longSlur.group(1) ?? longSlur.group(2)!;
      final longChunks = [for (var from = 0; from < 8; from += 2) await EditChunk.engrave(longScore, from, from + 2)];
      final longGalley = EditGalley(longChunks, bars: 2);
      final slurBounds = longGalley.boundsOf(longSlurId)!;
      // Hit-test near the far right end of the slur (in chunk 3, > 1 chunk past chunk 0).
      expect(longGalley.hitTest(Offset(slurBounds.right - longGalley.staffSpace * 0.2, slurBounds.top)), longSlurId);
      // 11. Cue notes keep voice timing intact; mixed-duration _respaceMany clears tail & doesn't double graces;
      // deleteBars/setTime leave unrelated slurs intact; flip deduplicates parent+child direction IDs.
      {
        const cueBarXml = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>Flute</part-name></score-part></part-list>
  <part id="P1"><measure number="1">
    <attributes><divisions>1</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
    <note><cue/><pitch><step>C</step><octave>5</octave></pitch><duration>4</duration><voice>2</voice><type>whole</type></note>
    <backup><duration>4</duration></backup>
    <note><rest measure="yes"/><duration>4</duration><voice>1</voice></note>
  </measure></part>
</score-partwise>''';
        final cueScore = EditableScore.parse(cueBarXml);
        cueScore.addText(ScorePosition(0, const VoiceKey(1, '1'), 0, Frac.zero), 'cue test');
        final cueOut = cueScore.toMusicXML();
        expect(cueOut, contains('<backup><duration>4</duration></backup>'));
        expect(EditableScore.parse(cueOut).barLength(0), Frac(4));

        // Mixed-duration run (half + eighth -> quarter) clears tail and keeps unique XML IDs and single grace.
        final mix = EditableScore.parse(_fluteOf(2));
        mix.input(ScorePosition(0, voice, 0, Frac.zero), [
          const InputItem(Rhythm(NoteType.half), [Pitch(0, 4)]),
          const InputItem(Rhythm(NoteType.eighth), [Pitch(1, 4)]),
        ]);
        mix.addGrace(ScorePosition(0, voice, 0, Frac.zero), [const Pitch(2, 4)]);
        final mixIds = [for (final e in mix.eventsIn(0, 0, voice).take(2)) ...e.ids];
        mix.setRhythm(mixIds, NoteType.quarter);
        final afterMix = mix.eventsIn(0, 0, voice).where((e) => !e.isRest).toList();
        expect(afterMix.map((e) => (e.position.time, e.length)).toList(), [(Frac.zero, Frac.one), (Frac.one, Frac.one)]);
        expect(afterMix.expand((e) => e.ids).toSet().length, afterMix.expand((e) => e.ids).length);
        expect('<grace'.allMatches(mix.toMusicXML()).length, 1);

        // Deleting bar 1 (which contains a complete slur) leaves bar 2's own complete slur intact.
        final slurred = EditableScore.parse(_fluteOf(2));
        for (var m = 0; m < 2; m++) {
          slurred.input(ScorePosition(0, voice, m, Frac.zero), [
            const InputItem(Rhythm(NoteType.half), [Pitch(0, 4)]),
            const InputItem(Rhythm(NoteType.half), [Pitch(1, 4)]),
          ]);
          slurred.toggleSlur([for (final e in slurred.eventsIn(0, m, voice)) ...e.ids]);
        }
        slurred.deleteBars(0, 1);
        expect('<slur '.allMatches(slurred.toMusicXML()).length, 2);

        // addBars -> undo -> redo preserves inter-measure whitespace byte-for-byte.
        final spaced = EditableScore.parse(flutePianoScore);
        final beforeAdd = spaced.toMusicXML();
        spaced.addBars(1, 1);
        final afterAdd = spaced.toMusicXML();
        spaced.undo();
        expect(spaced.toMusicXML(), beforeAdd);
        spaced.redo();
        expect(spaced.toMusicXML(), afterAdd);
      }

      for (final c in longChunks) {
        c.dispose();
      }
    }
  });
}
