// Project Settings ▸ Project Info ▸ Score ▸ Edit…: the score editor typed into with Dorico's
// keys, and what Done gives back; a PDF's Edit… is its import: one whose score couldn't be made
// keeps its work.
import 'dart:async';
import 'dart:io';

import 'package:curated_score/app_colors.dart';
import 'package:curated_score/dialog_kit.dart';
import 'package:curated_score/pdf_import.dart';
import 'package:curated_score/score_editor.dart';
import 'package:curated_score/ui_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart';

import 'window.dart';

/// A flute, two empty bars of 4/4.
const _flute = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>Flute</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1"><attributes><divisions>1</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef></attributes>
      <note><rest measure="yes"/><duration>4</duration><voice>1</voice></note></measure>
    <measure number="2"><note><rest measure="yes"/><duration>4</duration><voice>1</voice></note></measure>
  </part>
</score-partwise>''';

void main() {
  testWidgets('notes typed in the score editor come back as MusicXML on Done; Cancel with nothing edited gives nothing, and quitting asks only while something is, its Discard discarding; a PDF’s import whose score couldn’t be made keeps its work, and Done again makes it; Done waiting drops for a question put or Cancel; quitting’s Discard as it is made lets it go', (tester) async {
    desktopWindow(tester);
    String? result;
    var closed = false;
    final score = EditableScore.parse(_flute);
    await tester.pumpWidget(MaterialApp(
      theme: AppColors.theme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showScoreEditor(context, score, name: 'Flute.musicxml');
              closed = true;
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Edit Score'), findsOneWidget);

    Future<void> engraved() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    await engraved();

    // ⇧N, then an eighth (5), C D E, a quarter (6) rest, Esc.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
    for (final key in [LogicalKeyboardKey.keyC, LogicalKeyboardKey.keyD, LogicalKeyboardKey.keyE]) {
      await tester.sendKeyEvent(key);
    }
    // ⌥⇧G puts a G in the chord, whatever the character ⌥ makes of the key (˝ on a Mac).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyG, character: '˝');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit6);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await engraved();

    const voice = VoiceKey(1, '1');
    final bar = score.eventsIn(0, 0, voice);
    expect([for (final e in bar.take(3)) e.pitches.map((p) => p.name).join(' ')], ['C5', 'D5', 'E5 G5']);
    expect(bar[3].isRest, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // the rest selected
    await tester.pump();
    await screenshot(tester, 'score-editor', inside: find.byType(ScoreEditor));
    expect(score.canUndo, isTrue);
    expect(tester.widget<ToolbarButton>(find.byWidgetPredicate((w) => w is ToolbarButton && (w.tooltip ?? '').startsWith('Undo'))).onPressed, isNotNull);

    // In note input a click puts a note in where the pointer is: bar 2's third beat, on the middle
    // line (B4 in the treble clef) and a step above it; over a note already there it selects.
    final paint = find.descendant(
        of: find.byType(ScoreEditor), matching: find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_GalleyPainter'));
    // ignore: avoid_dynamic_calls
    final galley = (tester.widget<CustomPaint>(paint).painter as dynamic).galley as EditGalley;
    final scale = 9 / galley.staffSpace;
    Offset at(int bar, Frac time, int steps) =>
        tester.getTopLeft(paint) +
        Offset(132 + galley.xOf(bar, time)! * scale, 20 + (galley.staffTop(1)! + galley.staffHeight(1) / 2 - steps * galley.staffSpace / 2) * scale);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter); // note input, at the rest
    await tester.sendKeyEvent(LogicalKeyboardKey.digit6);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at(1, Frac(2), 0));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(at(1, Frac(2), 0) + const Offset(3, 1));
    await tester.pump();
    await screenshot(tester, 'score-editor-shadow', inside: find.byType(ScoreEditor));
    await tester.tapAt(at(1, Frac(2), 0) + const Offset(3, 1), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.tapAt(at(1, Frac(3), 1), kind: PointerDeviceKind.mouse);
    await tester.pump();
    final clicked = score.eventsIn(0, 1, voice);
    expect([for (final e in clicked) (e.position.time, e.isRest ? '-' : e.pitches.single.name)], [(Frac.zero, '-'), (Frac(2), 'B4'), (Frac(3), 'C5')]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await engraved();
    // Twice in one place, outside note input: note input from there.
    expect(find.textContaining('Note input'), findsNothing);
    await tester.tapAt(at(0, Frac.zero, 9), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(at(0, Frac.zero, 9), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(find.textContaining('Note input'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    score.undo();
    score.undo();

    // A letter over several notes selected is one step of Undo: ⌘A, G, and ⌘Z gives them all back.
    {
      final before = score.toMusicXML();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
      await tester.pump();
      expect([for (final e in score.eventsIn(0, 0, voice).take(3)) e.pitches.single.name], ['G4', 'G5', 'G5']); // each the G nearest it
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(score.toMusicXML(), before);
      await engraved();
    }

    // Edited: quitting (⌘Q, the close button) asks what Cancel asks; Keep Editing keeps the app
    // open and the editor as it was, its keys its own. A dialog under the question that goes when
    // its work ends (a progress dialog's, LilyPond's) goes from under it, the question staying up.
    final job = Completer<void>();
    unawaited(withProgress(tester.element(find.text('Edit Score')), 'Working', (_) => job.future));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    bool? mayQuit;
    unawaited(QuitGuards.mayQuit().then((quit) => mayQuit = quit));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Discard Your Changes?'), findsOneWidget);
    expect(find.text('The score stays as it was.'), findsOneWidget);
    job.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Working'), findsNothing);
    expect(find.text('Discard Your Changes?'), findsOneWidget, reason: 'the question, still up');
    await tester.tap(find.text('Keep Editing'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(mayQuit, isFalse);

    // ⌘Z takes the rest back; Done gives the score as edited.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(closed, isTrue);
    final back = EditableScore.parse(result!).eventsIn(0, 0, voice);
    expect([for (final e in back.where((e) => !e.isRest)) e.pitches.map((p) => p.name).join(' ')], ['C5', 'D5', 'E5 G5']);
    expect(back.where((e) => e.isRest).fold(Frac.zero, (a, e) => a + e.length), Frac(5, 2)); // the rest undone: rests to the end
    expect(result, isNot(contains('cxe')));

    // Opened again and left with nothing changed: nothing to replace.
    closed = false;
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await engraved();
    bool? quitUnchanged; // asked, it would wait for an answer: seen, not waited for
    unawaited(QuitGuards.mayQuit().then((quit) => quitUnchanged = quit));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Discard Your Changes?'), findsNothing);
    expect(quitUnchanged, isTrue, reason: 'nothing changed: nothing asked');
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(closed, isTrue);
    expect(result, isNull);

    // Opened again and changed: quitting's Discard discards there and then, as Cancel's does (the
    // editor gone, nothing given back), whatever is asked next.
    (closed, result) = (false, 'kept');
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await engraved();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    // A dialog of its own over it (a colour, a name): it leaves once that has gone, and Discard
    // said, quitting asks no more.
    String? own = 'unanswered';
    unawaited(showAppDialog<String>(context: tester.element(find.text('Edit Score')), builder: (_) => const AlertDialog(content: Text('Its own')))
        .then((answer) => own = answer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    bool? quitDiscarding;
    unawaited(QuitGuards.mayQuit().then((quit) => quitDiscarding = quit));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Discard'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect((quitDiscarding, closed, find.text('Its own').evaluate().isNotEmpty), (true, false, true), reason: 'under its dialog');
    bool? quitAgain;
    unawaited(QuitGuards.mayQuit().then((quit) => quitAgain = quit));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect((quitAgain, find.text('Discard Your Changes?').evaluate().isEmpty), (true, true), reason: 'asked no more');
    Navigator.of(tester.element(find.text('Its own'))).pop('answered');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect((closed, result, own), (true, null, 'answered'));

    // A PDF's Edit… (its import, on a layout) makes the score before it leaves: what goes wrong is
    // said there, the import kept as it was; Done again makes it, measuring nothing again.
    {
      final pages = (await tester.runAsync(() => PdfPages.open(File('assets/exam/pdf-ai-exam.pdf').readAsBytesSync())))!;
      final layout = PdfScoreLayout(title: 'Exam', pages: pages.sizes, instruments: const [PdfInstrument(id: 'P1', name: 'Violin')], systems: [
        PdfSystem.cut(page: 0, top: 100, bottom: 140, left: 60, right: 500,
            staves: const [PdfStaff(top: 110, space: 5, part: 'P1')], barlines: const [PdfBarline(280), PdfBarline(500)]),
      ]);
      final made = <PdfScoreLayout>[];
      final first = Completer<void>();
      final making = <int, Completer<void>>{1: first}; // the makes held, by count
      PdfScoreLayout? back;
      var left = false, letGo = 0; // quitting's Discard as it is made, told
      await tester.pumpWidget(MaterialApp(
        theme: AppColors.theme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                back = await showPdfImport(context, pages, name: 'Exam.pdf', layout: layout, onImport: (next) {
                  made.add(next);
                  return making[made.length]?.future ?? Future.value();
                }, onLetGo: () => letGo++);
                left = true;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await engraved();
      await tester.tap(find.text('Review').first);
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Exam'), 'Exam 2');
      await tester.pump();
      // The upbeat in the first bar's time signature's notes, typed and not taken kept by its
      // length as one set is: a bar of 4/4 is said; 6/8 counts it in eighths, and Undo and Redo
      // count it anew; 6/1 on the way to 6/16 changes no length (taken as wholes, then too long
      // in 16ths); 6/4 makes it an upbeat.
      Finder upbeat(String label) =>
          find.descendant(of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first, matching: find.byType(TextField));
      String upbeatIn(String label) => tester.widget<TextField>(upbeat(label)).controller!.text;
      bool said(int n) => find.text('Upbeat: use a number under $n.').evaluate().isNotEmpty;
      Future<void> type(Finder field, String text) async {
        await tester.enterText(field, text);
        await tester.pump();
      }

      Future<void> press(String tip) async {
        await tester.tap(find.byWidgetPredicate((w) => w is ToolbarButton && (w.tooltip?.startsWith(tip) ?? false)));
        await tester.pump();
      }

      await type(upbeat('Upbeat (quarters)'), '4');
      expect(said(4), isTrue);
      await type(find.widgetWithText(TextField, '4/4'), '6/8');
      expect((upbeatIn('Upbeat (eighths)'), said(6)), ('8', true));
      await press('Undo');
      expect((upbeatIn('Upbeat (quarters)'), said(4)), ('4', true));
      await press('Redo');
      expect((upbeatIn('Upbeat (eighths)'), said(6)), ('8', true));
      await type(find.widgetWithText(TextField, '6/8'), '6/1');
      await type(find.widgetWithText(TextField, '6/1'), '6/16');
      expect((upbeatIn('Upbeat (16ths)'), said(6)), ('16', true));
      await type(find.widgetWithText(TextField, '6/16'), '6/4');
      expect((upbeatIn('Upbeat (quarters)'), find.textContaining('Upbeat: use').evaluate().isEmpty), ('4', true));
      Future<void> measured() async {
        for (var i = 0; made.length < 2 && !find.text('Importing…').tryEvaluate() && i < 200; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump();
        }
      }

      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      // A window over the import as the bars are measured (Settings, ⌘,) doesn't keep it from
      // being made.
      unawaited(showDialog<void>(context: tester.element(find.byType(PdfImport)), builder: (_) => const AlertDialog(content: Text('Over'))));
      await tester.pump();
      await measured();
      expect(made, hasLength(1));
      expect((made.single.meter, made.single.pickup), (const PdfMeter('6', 4), 4));
      Navigator.of(tester.element(find.text('Over'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // Making it: said, and Cancel can't stop it.
      expect(find.text('Importing…'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Cancel')).onPressed, isNull);
      first.completeError(StateError('Another score was opened meanwhile.'));
      await tester.pump();
      expect(find.text('Couldn’t import. Another score was opened meanwhile.'), findsOneWidget);
      expect((left, find.text('Exam 2').evaluate().isNotEmpty), (false, true));
      expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Cancel')).onPressed, isNotNull);
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await measured();
      await tester.pump(const Duration(milliseconds: 400));
      expect((left, made.length, made.last.title, identical(made.last.systems.single.ink, made.first.systems.single.ink)), (true, 2, 'Exam 2', true));
      expect(made.first.systems.single.ink, isNotNull);
      expect(back, made.last);

      // Done waits for the bars to be measured: Cancel's question put meanwhile decides, Keep
      // Editing too (Done again makes it); Cancel leaving meanwhile (nothing changed) makes nothing.
      Future<void> open() async {
        (left, back) = (false, null);
        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await engraved();
        await tester.tap(find.text('Review').first);
        await tester.pump();
      }

      Future<void> measuring() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Done'));
        await tester.pump();
        expect(find.textContaining('Measuring system'), findsOneWidget);
        await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
        await tester.pump();
      }

      await open();
      await tester.enterText(find.widgetWithText(TextField, 'Exam'), 'Exam 3');
      await tester.pump();
      await measuring();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Keep Editing'));
      await tester.pump();
      for (var i = 0; find.textContaining('Measuring system').evaluate().isNotEmpty && i < 200; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect((made.length, left, find.text('Exam 3').evaluate().isNotEmpty), (2, false, true), reason: 'Done dropped');
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect((made.length, made.last.title, left), (3, 'Exam 3', true));
      await open();
      await measuring(); // leaves at once, fading out as the bars come back
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(Duration.zero);
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect((made.length, left, back), (3, true, null), reason: 'nothing made once it left');

      // Quitting's Discard while the score is made (which can't be stopped): it leaves with
      // nothing once it is, whoever opened it told before quitting goes on, letting it go.
      final fourth = making[4] = Completer<void>();
      await open();
      await tester.enterText(find.widgetWithText(TextField, 'Exam'), 'Exam 4');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      for (var i = 0; find.text('Importing…').evaluate().isEmpty && i < 200; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      (bool, int)? quitMaking;
      unawaited(QuitGuards.mayQuit().then((quit) => quitMaking = (quit, letGo)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Discard'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect((quitMaking, find.text('Importing…').evaluate().isNotEmpty, left), ((true, 1), true, false), reason: 'made still, told');
      fourth.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect((made.length, left, back), (4, true, null), reason: 'made, then let go');
      // Made while the question is up, it waits for the answer, Discard letting it go all the
      // same; failing once Discard is said, it goes too, nothing to put right.
      for (final (held, fails) in [(making[5] = Completer<void>(), false), (making[6] = Completer<void>(), true)]) {
        await open();
        await tester.enterText(find.widgetWithText(TextField, 'Exam'), 'Exam 5');
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Done'));
        for (var i = 0; find.text('Importing…').evaluate().isEmpty && i < 200; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump();
        }
        (bool, int)? quit;
        unawaited(QuitGuards.mayQuit().then((answer) => quit = (answer, letGo)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        if (!fails) {
          held.complete();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(left, isFalse, reason: 'made: waiting for the answer');
        }
        await tester.tap(find.text('Discard'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        if (fails) held.completeError(StateError('Another score was opened meanwhile.'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect((quit, left, back), ((true, fails ? 3 : 2), true, null), reason: fails ? 'failed once Discard was said' : 'made under the question');
      }
      pages.close();
    }
  });
}
