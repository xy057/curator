
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:curated_score/app_colors.dart' show AccentColor;
import 'package:curated_score/app_settings.dart';
import 'package:curated_score/attacca_version.dart';
import 'package:curated_score/audio_format.dart';
import 'package:curated_score/audio_track.dart';
import 'package:curated_score/channel_order.dart';
import 'package:curated_score/cura_bar.dart' show CuraRun;
import 'package:curated_score/cura_chat.dart' show CuraPromptField;
import 'package:curated_score/cura_code.dart';
import 'package:curated_score/cura_host.dart';
import 'package:curated_score/cura_skills.dart';
import 'package:curated_score/daw_follow_dialog.dart' show attaccaMissing;
import 'package:curated_score/daw_link.dart';
import 'package:curated_score/dialog_kit.dart' show QuitGuards;
import 'package:curated_score/editor_controller.dart';
import 'package:curated_score/file_names.dart';
import 'package:curated_score/l10n/l10n.dart';
import 'package:curated_score/curascript_language.dart' show curaScriptCode;
import 'package:curated_score/lilypond.dart' show LilyPond, LilyPondKept;
import 'package:curated_score/lilypond_cura.dart';
import 'package:curated_score/lilypond_dialog.dart' show followLilyPondScore;
import 'package:curated_score/lilypond_language.dart' show lilyPondComments;
import 'package:curated_score/lua_language.dart' show luaCode;
import 'package:curated_score/macros.dart' show macroRanText;
import 'package:curated_score/musicxml_language.dart' show MusicXmlFolds, MusicXmlLines, MusicXmlPrompts, musicXmlComments, musicXmlScan;
import 'package:curated_score/media_converter.dart';
import 'package:curated_score/plugins/plugins.dart' show Plugins;
import 'package:curated_score/project_file.dart';
import 'package:curated_score/project_modules.dart';
import 'package:curated_score/project_state.dart';
import 'package:curated_score/toolbar_layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/painting.dart' show Size;
import 'package:flutter/services.dart' show KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey, PhysicalKeyboardKey, TextEditingValue, TextSelection;
import 'package:flutter/widgets.dart' show BuildContext, FocusNode, KeyEventResult;
import 'package:re_editor/re_editor.dart' show CodeLine, CodeLineEditingController, CodeLineEditingValue, CodeLines, CodeLineSelection, TextLineBreak;
import 'package:score_engine/score_engine.dart';

import '../../packages/score_engine/test/demo_score.dart' show flutePianoScore;
import 'demo_project.dart';

/// [AttaccaPlugIns.debugMoving]: the Audio Unit can't be moved into place.
void _heldComponent(String bundle) {
  if (bundle.startsWith('Components/')) throw const FileSystemException('Held by another program');
}

/// [AttaccaPlugIns.debugMoving]: Attacca's VST3 is moved into place after the two others.
var _moved = 0;
void _versionLast(String bundle) {
  if (bundle == 'VST3/Attacca.vst3' && _moved < 2) throw StateError('The VST3 was moved before the others');
  _moved++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EditorController c;

  /// The demo opened in a controller of its own, the one before let go.
  Future<void> open() async {
    c.dispose();
    c = EditorController(vsync: const TestVSync());
    await c.openFile(demoScore.path);
  }

  setUp(() async {
    c = EditorController(vsync: const TestVSync());
    await c.openFile(demoScore.path);
  });
  tearDown(() => c.dispose());

  test('Undo: one history through every kind of edit, whichever tab; anchors to a tempo map and back; recordings in lanes, each read from every channel; a DAW followed through Attacca, its recording marked and one a project, its tracks kept as stems, the mix recorded through an Attacca Capturer; a Cura prompt one step', () async {
    // One history steps back through every kind of edit, in order, whichever tab is showing; a new edit drops the redo; nothing open, nothing to undo.
    {
      expect(c.canUndo, isFalse, reason: 'opening is not an edit');
      final part = c.score!.metadata.parts.first;
      final lanes = c.curation!.lanes;
      final vivo = c.score!.texts.firstWhere((t) => t.text == 'Vivo');

      c.curation!.clearAll(); // lanes
      c.sync!.addAnchor(const SyncAnchor(0, 1.5)); // sync
      c.renamePart(part, name: 'Solo Piccolo', abbreviation: 'Picc.'); // names
      await c.editText(vivo.id, 'Presto'); // texts
      c.setTransition(0.8); // the staff transition
      c.setStaffSpace(6); // the view: not an Undo step
      c.playerMap.set(c.playerMap.smart(SeatingPreset.ensemble)); // the player map
      c.tab = BottomTab.video;
      c.automation.draw(0, 8); // a view: the map, selected
      expect(c.automation.selected, 0);
      // Out of sight on another tab it isn't selected: Delete there is that tab's.
      c.tab = BottomTab.instruments;
      expect(c.automation.hasSelection, isFalse);
      c.tab = BottomTab.video;
      c.automation.select(0);
      c.commands.delete(); // and removed

      c.tab = BottomTab.audio; // the tab doesn't decide what Undo undoes
      c.undo();
      expect(c.automation.views.stretches.single.value, SceneView.map);
      c.undo();
      expect(c.automation.views.isEmpty, isTrue);
      c.undo();
      expect(c.playerMap.map, isNull);
      c.undo();
      expect(c.curation!.transition, 0.3);
      c.undo();
      expect(c.textById(vivo.id)!.current, 'Vivo');
      c.undo();
      expect(c.partName(part), 'Piccolo');
      c.undo();
      expect(c.sync!.anchors, isEmpty);
      c.undo();
      expect(c.curation!.lanes, lanes);
      expect(c.canUndo, isFalse);
      expect(c.staffSpace, 6);

      for (var i = 0; i < 8; i++) {
        c.redo();
      }
      expect(c.automation.views.isEmpty, isTrue);
      expect(c.curation!.transition, 0.8);
      expect(c.partName(part), 'Solo Piccolo');
      expect(c.textById(vivo.id)!.current, 'Presto');
      expect(c.canRedo, isFalse);

      // A new edit after Undo drops what could be redone.
      c.undo();
      expect(c.canRedo, isTrue);
      c.setTransition(0.5);
      expect(c.canRedo, isFalse);

      // With nothing open (⌘Z on the start screen), Undo and Redo do nothing.
      await c.close();
      expect(c.canUndo, isFalse);
      c.undo();
      c.redo();
      expect(c.score, isNull);
    }

    // A script curates as the tools do, as one Undo step; one with something wrong changes nothing; the lanes written
    // as a script make themselves again; the script is kept with the project, and typing it is no edit.
    {
      await open();
      final names = c.lanes.scriptNames, before = c.curation!.lanes, starts = c.timeline.measureStarts;
      final ran = c.lanes.runScript('clear\nshow ${LaneScript.quoted(names.first)} 1-4\nonly ${LaneScript.quoted(names.last)} 9\ntransition 0.6');
      expect([ran.problems, ran.changed], [isEmpty, true]);
      expect(c.curation!.lane(c.laneRows.first.id), [Region(starts[0], starts[4])]);
      expect(c.curation!.lane(c.laneRows.last.id), [Region(starts[8], starts[9])]);
      expect(c.curation!.transition, 0.6);
      c.undo();
      expect([c.curation!.lanes, c.curation!.transition, c.canUndo], [before, 0.3, false], reason: 'one step');
      final wrong = c.lanes.runScript('clear\nshow "No Such Lane" 1');
      expect(['${wrong.problems.single}', wrong.changed, c.curation!.lanes, c.canRedo], ['Line 2: There is no lane named “No Such Lane”.', false, before, true]);
      expect([for (final p in c.lanes.checkScript('show all 99')) '$p'], ['Line 1: There is no bar 99.']);
      // What is wrong is said in the interface's language, words within words too.
      Strings.use(AppLanguage.of('zh-Hans'));
      addTearDown(() => Strings.use(AppLanguage.english));
      expect([for (final p in c.lanes.checkScript('show all 99\nshow all from')) p.message.tr], ['没有第 99 小节。', '这里应是小节，而不是行尾。']);
      Strings.use(AppLanguage.english);

      // While the script is in the lanes' place, the window's keys leave the lanes behind it as they are.
      c.tab = BottomTab.instruments;
      c.lanes.selectAll();
      expect([c.commands.canDelete, c.commands.canCopy], [true, true]);
      c.lanes.scripting = true;
      c.commands
        ..delete()
        ..trim(start: false)
        ..selectAll();
      expect([c.commands.canDelete, c.commands.canCopy, c.commands.pastesRegions, c.curation!.lanes], [false, false, false, before]);
      c.lanes.scripting = false;
      c.clearSelection();

      final written = c.lanes.asScript;
      c.lanes.clear();
      expect(c.lanes.runScript(written).problems, isEmpty);
      expect(c.curation!.lanes, before);

      final revision = c.editRevision.value;
      c.undo();
      c.lanes.script = written;
      expect([c.editRevision.value > revision, c.canRedo], [true, true], reason: 'saved, and no edit');
      final saved = ProjectModules.toJson(c.projectState);
      expect(ProjectModules.script.read(JsonReader(saved['script'], 'script'), const ProjectState(), (_, {required limit}) => null).script, written);
      // One too long to be a script isn't saved, and a project saved with one opens, without it.
      c.lanes.script = '#' * (LaneScript.maxLength + 1);
      expect((ProjectModules.toJson(c.projectState)['script'] as Map?)?['text'], isNull);
      expect(ProjectModules.script.read(JsonReader({'text': c.lanes.script}, 'script'), const ProjectState(), (_, {required limit}) => null).script, isEmpty);
      c.lanes.script = written;

      // The project's file as text: what the user changed put in, the edits one Undo step, the script with them, their
      // text the file's (a comment kept, a field Undo changes written again under it); what is wrong said at its line,
      // nothing put; the file's own fields and the modules put elsewhere aren't changed here; a comment alone is saved.
      c.fileText = () => ProjectFile.text(ProjectContents(scoreName: 'Score.musicxml', scoreBytes: Uint8List(0), state: c.projectState));
      String field(String text, String name, String to) => text.replaceFirst(RegExp('^  $name .*\$', multiLine: true), to);
      final shown = c.text.now!, transition = c.curation!.transition;
      final draft = field(field(shown, 'transition', '  # slower\n  transition 0.9'), 'barNumbers', '  barNumbers false')
          .replaceFirst(RegExp(r'\nmodule script version 1 optional\n[\s\S]*$'), '\nmodule script version 1 optional\n  text "clear"\n');
      final applied = await c.text.apply(draft, shown: shown);
      expect([applied.problems, applied.changed], [isEmpty, true]);
      expect([c.curation!.transition, c.projectState.edits.barNumbers, c.lanes.script, c.text.now], [0.9, false, 'clear', contains('\n  # slower\n  transition 0.9\n')]);
      c.undo();
      expect([c.curation!.transition, c.projectState.edits.barNumbers, c.lanes.script, c.text.now],
          [transition, true, 'clear', contains('\n  # slower\n  transition $transition\n')], reason: 'one step, the script none');
      // Applied from a file a moment old, what the project changed since in the same module stays: while the
      // file can't be written too (an image on the score missing).
      final stale = c.text.now!, fileText = c.fileText;
      c
        ..setBarNumbers(false)
        ..fileText = () => throw const FileSystemException('An image on the score is missing');
      expect((await c.text.apply(field(stale, 'transition', '  transition 0.8'), shown: stale)).changed, true);
      expect([c.curation!.transition, c.projectState.edits.barNumbers], [0.8, false]);
      c.fileText = fileText;
      c
        ..undo()
        ..undo();
      // Of the view, only what the user changed is put: the grid picked since stays.
      final viewed = c.text.now!, space = c.staffSpace, grid = c.anchors.grid, at = viewed.indexOf('\nmodule view');
      c.anchors.grid = SyncGrid.values.firstWhere((g) => g != grid);
      final zoomed = await c.text.apply(viewed.substring(0, at) + viewed.substring(at).replaceFirst(RegExp(r'\n  staffSpace .*'), '\n  staffSpace 4.5'), shown: viewed);
      expect([zoomed.changed, c.staffSpace, c.anchors.grid], [true, 4.5, isNot(grid)]);
      c
        ..setStaffSpace(space)
        ..anchors.grid = grid;
      final now = c.text.now!, steps = c.historyMark;
      final bad = field(now.replaceFirst('\nkind "score"\n', '\nkind "pdf"\n').replaceFirst('\nmodule fonts version 1\n', '\nmodule fonts version 1\n  more 1\n'),
          'transition', '  transition 99');
      final said = await c.text.apply(bad, shown: now);
      expect([for (final p in said.problems) '${p.line}: ${p.message}'], [
        '${CuraData.lineOf(bad, field: 'kind')}: kind can’t be changed here.',
        '${CuraData.lineOf(bad, module: 'fonts')}: fonts can’t be changed here.',
        '${CuraData.lineOf(bad, module: 'display', field: 'transition')}: display.transition is not a length of time.',
      ]);
      // What a module doesn't read as written is said too, at its line: a name it doesn't know, a number past its range.
      final unknown = field(now, 'barNumbers', '  barNumbers true\n  barNumber false');
      expect([for (final p in c.text.check(unknown, shown: now)) '${p.line}: ${p.message}'],
          ['${CuraData.lineOf(unknown, module: 'display', field: 'barNumber')}: display.barNumber isn’t read.']);
      final doc = CuraData.read(now);
      final optioned = CuraData.merge(now, doc.fields, modules: [
        for (final m in doc.modules)
          m.id != 'engraving' ? m : (id: m.id, version: m.version, optional: m.optional,
              data: {...m.data, 'options': {...?(m.data['options'] as Map?)?.cast<String, Object?>(), 'spacingLinear': 5, 'nonsense': 1}}),
      ]);
      expect([for (final p in c.text.check(optioned, shown: now)) '${p.line}: ${p.message}'], [
        '${optioned.split('\n').indexOf('    spacingLinear 5') + 1}: engraving.options.spacingLinear is read as 1.0.',
        '${optioned.split('\n').indexOf('    nonsense 1') + 1}: engraving.options.nonsense isn’t read.',
      ]);
      final unread = field(now, 'transition', '  transition zero');
      expect([for (final p in c.text.check(unread, shown: now)) '${p.line}: ${p.message}'],
          ['${CuraData.lineOf(unread, module: 'display', field: 'transition')}: “zero” isn’t a value: text goes in quotes.']);
      expect([c.curation!.transition, c.historyMark, said.changed], [transition, steps, false], reason: 'nothing put');
      final revision2 = c.editRevision.value;
      final commented = now.replaceFirst('\nmodule display', '\n# Display\nmodule display');
      final comment = await c.text.apply(commented, shown: now);
      expect([comment.problems, comment.changed, c.editRevision.value > revision2, c.text.now], [isEmpty, false, true, contains('\n# Display\nmodule display')]);
      c.fileText = () => null;

      // A macro runs as the script it is for now (the lanes selected, from the playhead): one Undo step, its lanes still
      // selected; a step that needs what isn't there changes nothing; the bars it asks for are checked; the app keeps macros.
      const solo = LaneMacro(name: 'Solo', steps: [MacroStep(MacroAction.only, range: MacroRange.fromPlayhead), MacroStep(MacroAction.bridge, lanes: MacroLanes.all)]);
      final kept = c.curation!.lanes, top = c.laneRows.first.id;
      c.clearSelection();
      final none = c.lanes.runMacro(solo);
      expect(['${none.problems.single}', none.changed, c.curation!.lanes], ['Step 1: lanes', false, kept]);
      c.lanes.selectLane(top);
      expect([c.lanes.runMacro(solo).changed, c.lanes.selectedPartIds], [true, {top}]);
      expect([c.curation!.lane(top), c.curation!.lane(c.laneRows.last.id)], [[Region(0, starts.last)], isEmpty]);
      c.undo();
      expect(c.curation!.lanes, kept, reason: 'one step');
      const asks = LaneMacro(name: 'Show', steps: [MacroStep(MacroAction.show, lanes: MacroLanes.all, range: MacroRange.ask)]);
      expect([for (final p in c.lanes.checkMacro(asks, asked: '99')) '$p'], ['Step 1: There is no bar 99.']);
      expect([asks.asks, c.lanes.checkMacro(asks, asked: '1-2')], [true, isEmpty]);
      // Auto-curate as a macro (the first example: follow, then fitting's three steps, thin, refill, remove lone) leaves
      // what the button does, cut to the frame alike: every lane, one lane, a condensed pair's, in a smaller frame; and a
      // piano's staves, each in a lane of its own, one of them with the flute. `fit` is the three steps in one.
      Future<void> sameAsAutoCurate() async {
        const whole = MacroLanes.all, chosen = MacroLanes.selected;
        final auto = LaneMacro.examples.first;
        expect([for (final s in auto.steps) s.action], [MacroAction.follow, MacroAction.thin, MacroAction.refill, MacroAction.lone]);
        Map<String, List<Region>> now() => {...c.curation!.lanes, for (final row in c.laneRows) row.id: c.curation!.lane(row.id)};
        void same(String what, {String? lane, List<String>? lanes}) {
          lanes ??= lane == null ? null : [lane];
          c.lanes.runScript('show all');
          c.lanes.autoCurate(lanes);
          final button = now();
          c.lanes.runScript('show all');
          for (final id in lanes ?? const <String>[]) {
            c.lanes.selectLane(id, add: id != lanes!.first);
          }
          final ran = c.lanes.runMacro(auto.copyWith(steps: [for (final s in auto.steps) s.copyWith(lanes: lanes == null ? whole : chosen)]));
          expect([ran.problems, now()], [isEmpty, button], reason: what);
          if (lanes != null) return;
          c.lanes.runScript('show all');
          expect([c.lanes.runScript('follow all bridge 1\nfit').problems, now()], [isEmpty, button], reason: '$what, fit whole');
        }

        expect(c.overflowing, isEmpty, reason: 'the demo is curated to fit');
        c.lanes.runScript('follow all bridge 1');
        expect(c.overflowing, isNotEmpty, reason: 'as it plays, it runs off the frame: there is something to cut');
        same('every lane');
        expect(c.overflowing, isEmpty);
        same('one lane', lane: c.laneRows[3].id);
        c.setCondensed([c.condensable.first.id, c.condensable.last.id], on: true);
        same('pairs condensed');
        same('a pair’s lane', lane: c.condensable.first.partIds.first);
        c.videoLayout = const Size(540, 304);
        same('a smaller frame');
        c.dispose();
        c = EditorController(vsync: const TestVSync());
        await c.openMusicXml('piano.musicxml', Uint8List.fromList(utf8.encode(flutePianoScore)));
        c.setSplit(c.laneParts.firstWhere((p) => c.lanes.staffCountOf(p.id) > 1).id, on: true);
        c.videoLayout = const Size(300, 120);
        same('a split piano');
        same('a staff’s lane', lane: c.laneRows.last.id);
        same('a staff’s lane and the flute', lanes: [c.laneRows.first.id, c.laneRows.last.id]);
      }

      await sameAsAutoCurate();

      // Align as a macro (the second example: hear, match, snap anchors) leaves the anchors the button does, with the
      // project snapping them and not, as one Undo step; `align` is the three in one. The recording: the demo as it
      // would be heard played evenly, two quarters a second after a second of silence, a click 20 ms after every bar.
      Future<void> sameAsAlign() async {
        await open();
        final align = LaneMacro.examples[1];
        expect('${(await c.lanes.runMacroReady(align)).problems.first}', 'Step 1: There is no recording.');
        final starts = c.score!.timeline.measureStarts;
        const lead = 1.0, perQuarter = 0.5, rate = 2000.0, keys = BasicPitch.keys;
        final length = lead + starts.last * perQuarter + 1, frames = (length * AudioNotes.frameRate).floor() + 1;
        final heard = Float32List(frames * AudioNotes.values);
        for (final n in soundingNotes(c.score!.musicXML, starts)) {
          final key = n.midi - BasicPitch.lowestKey;
          if (key < 0 || key >= keys) continue;
          final from = ((lead + n.start * perQuarter) * AudioNotes.frameRate).round(), to = ((lead + n.end * perQuarter) * AudioNotes.frameRate).round();
          for (var f = from; f <= to && f < frames; f++) {
            heard[f * AudioNotes.values + key] = 1;
            heard[f * AudioNotes.values + 2 * keys] = 0.01;
          }
          if (!n.tied && from < frames) heard[from * AudioNotes.values + keys + key] = 1;
        }
        final samples = Float32List((length * rate).ceil());
        for (final q in starts) {
          final at = ((lead + q * perQuarter + 0.02) * rate).round();
          for (var i = at; i < at + 60 && i < samples.length; i++) {
            samples[i] = 0.8 * (i.isEven ? 1 : -1);
          }
        }
        await c.debugAddTake(AudioTrack.forTesting(name: 'Played.flac', length: length, waveform: await Waveform.analyze(samples, rate), notes: heard));
        Future<List<SyncAnchor>> after(Future<Object?> Function() run) async {
          c.anchors.clear();
          await run();
          expect(c.anchors.aligning, isNull);
          return c.sync!.anchors;
        }

        final found = <bool, List<SyncAnchor>>{};
        for (final snap in [true, false]) {
          c.anchors.snapToOnsets = snap;
          final button = found[snap] = await after(c.anchors.align);
          expect(button.length, greaterThan(1), reason: 'the score is heard');
          late ({List<MacroProblem> problems, bool changed}) ran;
          expect(await after(() async => ran = await c.lanes.runMacroReady(align)), button, reason: 'snapping $snap');
          expect(macroRanText(c, align, ran), (text: '${button.length} anchors from the recording', failed: false), reason: 'said as Align says it');
          c.undo();
          expect(c.sync!.anchors, isEmpty, reason: 'one step');
          expect(await after(() => c.lanes.runScriptReady('align')), button, reason: 'align, snapping $snap');
        }
        expect(found[true], isNot(found[false]), reason: 'there are notes to snap to');
        // What waits for the hearing is done between gestures: one under way when it ends is let finish first.
        {
          c.anchors.clear();
          c.beginEdit();
          var done = false;
          final waiting = c.lanes.runScriptReady('align').then((_) => done = true);
          while (c.anchors.aligning != null) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect([done, c.sync!.anchors], [false, isEmpty], reason: 'not inside the gesture');
          c.endEdit();
          await waiting;
          expect(c.sync!.anchors, found[c.anchors.snapToOnsets]);
        }
        // Cura stopped while its script hears the recording: it changes nothing, though a call of the user's own agent's begins
        // meanwhile (one turned on as Cura goes off).
        {
          c.anchors.clear();
          final host = AppCuraHost(c, settings: AppSettings.memory(), title: () => 'Demo', commandOf: (_) => null, onAsk: (_, _) async => null);
          host.begin();
          final hearing = host.lanes('align');
          host
            ..stop()
            ..beginCall();
          expect([(await hearing).changed, c.sync!.anchors], [false, isEmpty]);
          host
            ..endCall()
            ..end();
        }
        // Cancelled calls waiting on a user gesture (write, non-waiting lanes, command) change nothing once the gesture ends.
        {
          var ran = 0;
          final host = AppCuraHost(c, settings: AppSettings.memory(), title: () => 'Demo', commandOf: (_) => () => ran++, onAsk: (_, _) async => null);
          final before = c.curation!.transition, lanesBefore = c.lanes.asScript;
          c.beginEdit();
          final writing = host.write('display', {'transition': before + 2});
          final scripting = host.lanes('clear');
          final commanding = host.command('playPause');
          host.stop();
          c.endEdit();
          expect([await writing, (await scripting).changed, await commanding, c.curation!.transition, c.lanes.asScript, ran],
              ['cancelled', false, 'cancelled', before, lanesBefore, 0]);
        }
        // Anchors snapped from afar never meet on one note: the nearer goes onto it, the other stays.
        c.sync!.load(const [SyncAnchor(0, 1), SyncAnchor(1, 1.5)], leadIn: c.sync!.leadIn);
        expect([c.lanes.runScript('snap anchors within 1').problems, [for (final a in c.sync!.anchors) a.seconds]], [isEmpty, [closeTo(1.02, 0.03), 1.5]]);
        c.undo();
        expect(c.lanes.runScript('hear').problems, hasLength(1), reason: 'not without waiting');

        // A macro is a graph, and its branches don't wait for each other: Auto-curate and Auto-align in one, with no wire
        // between the two, curates at once (before the recording is heard: a step of its own) and sets the anchors when
        // it has been, as the two macros do apart. A match with no hear wired into it is told so, and nothing is done.
        final curate = LaneMacro.examples.first, shift = curate.steps.length;
        final both = LaneMacro(
          name: 'Both',
          steps: [...curate.steps, ...align.steps],
          wired: [...curate.wires, for (final w in align.wires) (from: w.from + shift, to: w.to + shift)],
        );
        expect([both.stages.now, both.stages.later], [[0, 1, 2, 3], [4, 5, 6]]);
        Map<String, List<Region>> lanes() => {...c.curation!.lanes};
        c.anchors.snapToOnsets = true;
        c.anchors.clear(); // (what fits the frame goes by the time a bar takes)
        c.lanes.runScript('show all');
        c.lanes.autoCurate();
        final curated = lanes();
        c.lanes.runScript('show all');
        final running = c.lanes.runMacroReady(both);
        expect([lanes(), c.sync!.anchors, c.anchors.aligning], [curated, isEmpty, isNotNull], reason: 'curated while it listens');
        // Another that hears is told an Align is under way, at what waits and before it does anything.
        final clears = LaneMacro(
          name: 'Clears',
          steps: [const MacroStep(MacroAction.clear, lanes: MacroLanes.all), ...align.steps],
          wired: [for (final w in align.wires) (from: w.from + 1, to: w.to + 1)],
        );
        expect(['${(await c.lanes.runMacroReady(clears)).problems.single}', '${(await c.lanes.runScriptReady('clear\nalign')).problems.single}', lanes()],
            ['Step 2: An Align is under way.', 'Line 2: An Align is under way.', curated]);
        final ran = await running;
        expect([ran.problems, ran.changed], [isEmpty, isTrue]);
        expect([lanes(), c.sync!.anchors, c.anchors.aligning], [curated, found[true], isNull]);
        c.undo();
        expect([lanes(), c.sync!.anchors], [curated, isEmpty], reason: 'the anchors are a step');
        c.undo();
        expect(lanes(), isNot(curated), reason: 'the lanes another');
        final loose = both.withoutWire(shift, shift + 1);
        expect(['${(await c.lanes.runMacroReady(loose)).problems.single}', lanes()], ['Step 6: heard', isNot(curated)]);
        // A fit after the anchors are set in the same run goes by them, as one run after another does.
        c.anchors.clear();
        await c.lanes.runScriptReady('align');
        c.scene;
        c.lanes.runScript('show all\nfollow all bridge 1\nfit');
        final apart = lanes();
        c.anchors.clear();
        c.scene;
        expect([(await c.lanes.runScriptReady('show all\nalign\nfollow all bridge 1\nfit')).problems, lanes(), apart == curated], [isEmpty, apart, isFalse],
            reason: 'fitted to the anchors just set, which change what fits');
        // The steps after the hearing go by the project as it is when it has been heard: a score made larger meanwhile is
        // thinned for its size.
        {
          final thins = LaneMacro(name: 'Thins', steps: const [
            MacroStep(MacroAction.thin, lanes: MacroLanes.all, number: 4), MacroStep(MacroAction.hear), //
            MacroStep(MacroAction.thin, lanes: MacroLanes.all, number: 4),
          ], wired: const [(from: 1, to: 2)]);
          c.lanes.runScript('show all\nfollow all bridge 1');
          final size = c.staffSpace, running = c.lanes.runMacroReady(thins);
          expect(c.overflowing, isEmpty);
          c.setStaffSpace(size * 1.25);
          expect([c.overflowing, (await running).problems], [isNotEmpty, isEmpty]);
          expect(c.overflowing, isEmpty, reason: 'thinned for the size it is now');
          c.setStaffSpace(size);
        }
      }

      await sameAsAlign();

      // The app keeps them; a macro's own toolbar button follows it as the list changes, and goes with it.
      final settings = AppSettings.memory()..macros = [solo, asks.copyWith(icon: 'tidy')];
      expect([settings.macros.last.icon, LaneMacro.read(LaneMacro.write(settings.macros))], ['tidy', settings.macros]);
      final bar = ToolbarLayout.standard(BarKind.instruments);
      expect([bar.bar.contains(BarItem.script), bar.bar.contains(BarItem.macros), bar.palette.contains(BarItem.script)], [false, false, true]);
      final pinned = bar.added(BarItem.macro2);
      expect([pinned.bar.indexOf(BarItem.macro2), pinned.added(BarItem.macro2), pinned.without(BarItem.macro2)], [bar.bar.indexOf(BarItem.zoomOut), pinned, bar]);
      expect(pinned.added(BarItem.macro5).bar.length, pinned.bar.length + 1, reason: 'one rule sets the macros apart');
      expect(pinned.macrosMoved((at) => at == 1 ? 0 : 1).bar.contains(BarItem.macro1), isTrue);
      expect(pinned.macrosMoved((at) => at == 1 ? null : at), bar);
      expect(ToolbarLayout.read(BarKind.instruments, pinned.write()), pinned);
      // On the editor's bar a macro's button goes last, and takes its rule with it when it goes.
      final editors = ToolbarLayout.standard(BarKind.editor), last = editors.added(BarItem.macro1);
      expect([last.bar.sublist(editors.bar.length), last.without(BarItem.macro1), last.macrosMoved((_) => null)], [const [BarItem.divider, BarItem.macro1], editors, editors]);
    }

    // Anchors convert to a tempo map and back, one Undo step each; arrows move and retune the change selected.
    {
      await open();
      // With no anchors (and no MIDI file), the score's own tempo, from where bar 1 sounds.
      c.convertToTempoMap();
      expect(c.midiTempo!.tempos, [(quarter: 0.0, quartersPerMinute: c.sync!.defaultTempo)]);
      expect(c.sync!.secondsAtQuarter(12), closeTo(12 * 60 / c.sync!.defaultTempo, 1e-9));
      c.undo();
      expect(c.usesMidiTempo, isFalse);

      const hand = [SyncAnchor(0, 1), SyncAnchor(12, 6), SyncAnchor(24, 10.5), SyncAnchor(36, 16)];
      c.sync!.load(hand, leadIn: 1);
      c.convertToTempoMap();
      expect(c.usesMidiTempo, isTrue);
      for (final a in hand) {
        expect(c.sync!.secondsAtQuarter(a.quarter), closeTo(a.seconds, 1e-9));
      }

      // 6/8: a beat is a dotted quarter. The change at bar 3 (quarter 12, ♩ = 160) a beat on, then
      // 106⅔ beats a minute up to 107.
      c.anchors.selectTempo(1);
      c.anchors.moveTempo(1);
      expect(c.midiTempo!.tempos[1].quarter, 13.5);
      c.anchors.retune(1);
      expect(c.midiTempo!.tempos[1].quartersPerMinute, closeTo(107 * 1.5, 1e-9));
      c.undo();
      c.undo();
      expect(c.midiTempo!.tempos[1].quarter, 12);
      expect(c.midiTempo!.tempos[1].quartersPerMinute, closeTo(160, 1e-9));

      final followed = c.sync!.anchors;
      c.convertToAnchors();
      expect(c.usesMidiTempo, isFalse);
      expect(c.sync!.anchors, followed, reason: 'the anchors it followed, now set by hand');
      c.undo();
      expect(c.usesMidiTempo, isTrue);
      c.undo();
      expect(c.usesMidiTempo, isFalse);
      expect(c.sync!.anchors, hand);
    }

    // Recordings in lanes: one heard at a time, a region drawn takes its stretch from the others; picking one edits its sync and keeps the place; Undo keeps the takes; each read from every channel.
    {
      await open();
      final waveform = await Waveform.analyze(Float32List(100), 100);
      AudioTrack take(String name) => AudioTrack.forTesting(name: name, length: 60, waveform: waveform);
      await c.debugAddTake(take('Karajan.flac'));
      final total = c.sync!.totalQuarters;
      expect(c.takes.single.regions, [Region(0, total)], reason: 'the first is heard throughout');
      c.sync!.addAnchor(const SyncAnchor(0, 1));
      c.sync!.addAnchor(const SyncAnchor(8, 5));
      await c.debugAddTake(take('Bernstein.flac'));
      expect([for (final t in c.takes) t.label], ['Karajan', 'Bernstein']);
      expect((c.focus, c.syncedTake, c.editsSync), ('take-2', 'take-2', true), reason: 'a new one is picked');
      expect(c.takes.last.regions, isEmpty);
      expect(c.sync!.anchors, isEmpty, reason: 'a new recording has a sync of its own');
      c.sync!.addAnchor(const SyncAnchor(0, 2));
      c.sync!.addAnchor(const SyncAnchor(8, 6));

      c.playback.seek(3); // quarter 2 in Bernstein’s
      c.editSyncOf('take-1');
      expect(c.sync!.anchors, const [SyncAnchor(0, 1), SyncAnchor(8, 5)]);
      expect(c.playback.time.value, closeTo(2, 1e-9), reason: 'quarter 2 in Karajan’s');

      // Undo goes back through Bernstein's edits, whichever is picked, and never switches.
      c.undo();
      expect(c.focus, 'take-1');
      expect(c.sync!.anchors, const [SyncAnchor(0, 1), SyncAnchor(8, 5)]);
      expect(c.projectState.edits.take('take-2')!.anchors, const [SyncAnchor(0, 2)]);
      c.redo();

      // None picked: spliced. Bernstein's region in bars 2–3 is cut out of Karajan's lane.
      c.editSyncOf('take-1');
      expect(c.editsSync, isFalse);
      c.setTakeRegions('take-2', [Region(4, 8)]);
      expect(c.takes.first.regions, [Region(0, 4), Region(8, total)]);
      expect(c.timeline.secondsAtQuarter(4), closeTo(3, 1e-9), reason: 'Karajan’s time to bar 2');
      expect(c.timeline.secondsAtQuarter(8), closeTo(5, 1e-9), reason: 'then 2 s at Bernstein’s');
      c.undo();
      expect([for (final t in c.takes) t.regions], [[Region(0, total)], isEmpty]);
      c.redo();

      // Saved and read back: the focus's sync in the sync module, the other's in its take.
      final saved = ProjectModules.toJson(c.projectState);
      final read = ProjectModules.takes.read(JsonReader(saved['takes'], 'takes'), const ProjectState(), (_, {required limit}) => null);
      expect(read.edits.focus, 'take-1');
      expect(read.edits.take('take-2')!.anchors, const [SyncAnchor(0, 2), SyncAnchor(8, 6)]);
      expect(read.edits.take('take-2')!.regions, [Region(4, 8)]);

      // Removing the focus leaves the other, with its anchors, its sync edited again.
      await c.removeTake('take-1');
      expect((c.focus, c.editsSync), ('take-2', true));
      expect(c.sync!.anchors, const [SyncAnchor(0, 2), SyncAnchor(8, 6)]);

      // A recording is read from every channel, mixed to one (their mean): what is only on the
      // right is heard, half as loud; what is on both alike, as from a mono file of it; a mono
      // file as it is; every frame read, or every fourth, the frames they always were.
      final sound = [for (var i = 0; i < 4800; i++) i * 389 % 30001 - 15000];
      final media = await Directory.systemTemp.createTemp('channels');
      Future<Float32List> decoded(String name, List<int> Function(int s) frame, {int every = 1}) {
        final file = File('${media.path}/$name.wav');
        if (!file.existsSync()) file.writeAsBytesSync(_wav([for (final s in sound) ...frame(s)], channels: frame(0).length));
        return AudioEngine.readEvenly(file.path, sound.length ~/ every);
      }

      List<double> heard(int scale, {int every = 1}) => [for (var i = 0; i < sound.length; i += every) sound[i] / scale];
      expect(await decoded('mono', (s) => [s]), heard(32768));
      expect(await decoded('right', (s) => [0, s]), heard(65536), reason: 'the right channel heard, not the left’s silence');
      expect(await decoded('both', (s) => [s, s]), heard(32768));
      expect(await decoded('right', (s) => [0, s], every: 4), heard(65536, every: 4));
      // Its header says its rate and channels, every one of which it takes decoded in memory; an
      // RF64 file's (a capture past 4 GB) after its ds64 chunk; an extensible one's (Attacca's: a
      // format chunk of 40 bytes, saying where each channel is heard) from the fields every one has.
      expect(AudioFormat.of('${media.path}/mono.wav'), (rate: 48000, channels: 1));
      expect(AudioFormat.of('${media.path}/both.wav'), (rate: 48000, channels: 2));
      final riff = _wav(List.filled(6 * 4, 0), channels: 6);
      File('${media.path}/six.wav').writeAsBytesSync([...ascii.encode('RF64'), 255, 255, 255, 255, ...riff.sublist(8, 12), ...ascii.encode('ds64'), 28, 0, 0, 0, ...List.filled(28, 0), ...riff.sublist(12)]);
      expect(AudioFormat.of('${media.path}/six.wav'), (rate: 48000, channels: 6));
      final extensible = ByteData(80 + 7 * 4)
        ..setUint32(0, 0x52494646) // RIFF
        ..setUint32(4, 72 + 7 * 4, Endian.little)
        ..setUint32(8, 0x57415645) // WAVE
        ..setUint32(12, 0x666d7420) // fmt
        ..setUint32(16, 40, Endian.little)
        ..setUint16(20, 0xfffe, Endian.little) // WAVE_FORMAT_EXTENSIBLE
        ..setUint16(22, 7, Endian.little)
        ..setUint32(24, 48000, Endian.little)
        ..setUint32(28, 48000 * 7 * 4, Endian.little)
        ..setUint16(32, 7 * 4, Endian.little)
        ..setUint16(34, 32, Endian.little)
        ..setUint16(36, 22, Endian.little)
        ..setUint16(38, 32, Endian.little)
        ..setUint32(40, 0x13f, Endian.little) // 6.1, its back centre last
        ..setUint32(44, 3, Endian.little) // IEEE float
        ..setUint32(48, 0x00001000)
        ..setUint32(52, 0x800000aa)
        ..setUint32(56, 0x00389b71)
        ..setUint32(60, 0x66616374) // fact
        ..setUint32(64, 4, Endian.little)
        ..setUint32(68, 1, Endian.little)
        ..setUint32(72, 0x64617461) // data
        ..setUint32(76, 7 * 4, Endian.little);
      File('${media.path}/seven.wav').writeAsBytesSync(extensible.buffer.asUint8List());
      expect(AudioFormat.of('${media.path}/seven.wav'), (rate: 48000, channels: 7));
      // An Ogg of Opus is converted first, as an `.opus` is, whatever it's named (SoLoud's
      // waveform reader has no Opus); one of Vorbis is read as it is.
      void ogg(String name, String packet) =>
          File('${media.path}/$name').writeAsBytesSync([...ascii.encode('OggS'), 0, 2, ...List.filled(20, 0), 1, packet.length, ...ascii.encode(packet)]);
      ogg('vorbis.ogg', '\x01vorbis');
      ogg('opus.ogg', 'OpusHead');
      ogg('opus.opus', 'OpusHead');
      expect([for (final name in ['vorbis.ogg', 'opus.ogg', 'opus.opus', 'mono.wav']) MediaFormats.readsAsIs('${media.path}/$name')], [true, false, false, true]);
      // One converted to FLAC keeps every channel, each in FLAC's order (SoLoud reads no channel
      // mask): afconvert puts a channel in the slot of its label and leaves out, silently, one
      // whose label has none there (an AudioUnit 7.0's back pair, a discrete recording's every
      // channel), and reads a bitmap's back pair as Ls Rs, its sides as Lsd Rsd; so mapped, each
      // pair on its side, discrete channels in their order, a bitmap's 7.1 as WAV has it, and a
      // 5.1 left to afconvert. On a Mac, AudioToolbox reads the labels, and a sound only on an
      // AudioUnit 7.0's Rls is heard after conversion, a seventh of it in the mean.
      final unit70 = [1, 2, 5, 6, 3, 33, 34], bitmap71 = [1, 2, 3, 4, 33, 34, 5, 6];
      expect(ChannelOrder.afconvertMap((labels: unit70, bitmap: false)), [0, 1, 4, 5, 6, 2, 3]);
      expect(ChannelOrder.afconvertMap((labels: [3, 1, 2, 33, 34, 12], bitmap: false)), [1, 2, 0, 5, 3, 4]);
      expect(ChannelOrder.afconvertMap((labels: [65536, 65537, 65538], bitmap: false)), [0, 1, 2]);
      expect(ChannelOrder.afconvertMap((labels: bitmap71, bitmap: true)), [0, 1, 2, 3, 4, 5, 6, 7]);
      expect(ChannelOrder.afconvertMap((labels: [1, 2, 3, 4, 5, 6], bitmap: false)), isNull);
      // FFmpeg's FLAC keeps the order channels come in (its mask unread), so they're moved to
      // FLAC's, whole, by what FFmpeg says they are: a 6.1(back)'s back pair to the sides, a
      // hexagonal's BC to the LFE's slot, a custom order put right; FLAC's own left as it is, and
      // one whose channels FFmpeg doesn't name.
      String? moved(String layout) => ChannelOrder.ffmpegFilter(ChannelOrder.ffmpegChannels('  Stream #0:1(und): Audio: aac (LC), 48000 Hz, $layout, fltp'));
      expect([for (final l in ['6.1(back)', 'hexagonal', '4 channels (FR+FL+BC+FC)', '7.1', '5.1(side)', '6 channels', '7.1.4', '12 channels']) moved(l)], [
        'channelmap=map=0|1|2|3|6|4|5:channel_layout=6.1',
        'channelmap=map=0|1|2|5|3|4:channel_layout=5.1',
        'channelmap=map=1|0|2|3:channel_layout=quad',
        null,
        null,
        null,
        // More than FLAC holds: the first 8, as SoLoud hears a WAV of more.
        'channelmap=map=0|1|2|3|4|5|6|7:channel_layout=7.1',
        'channelmap=map=0|1|2|3|4|5|6|7:channel_layout=7.1',
      ]);
      if (Platform.isMacOS) {
        File('${media.path}/rear.caf').writeAsBytesSync(_caf([for (final s in sound) ...[0, 0, 0, 0, 0, s, 0]], channels: 7, tag: 140 << 16 | 7));
        File('${media.path}/wave71.caf').writeAsBytesSync(_caf(List.filled(8 * 4, 0), channels: 8, tag: 1 << 16, bitmap: 0x63F));
        final (rear, wave71) = (ChannelOrder.coreAudioLayout('${media.path}/rear.caf'), ChannelOrder.coreAudioLayout('${media.path}/wave71.caf'));
        expect([rear?.labels, rear?.bitmap, wave71?.labels, wave71?.bitmap], [unit70, false, bitmap71, true]);
        final flac = await MediaConverter.toFlac('${media.path}/rear.caf', '${media.path}/flac');
        expect(await AudioEngine.readEvenly(flac, sound.length), [for (final s in sound) closeTo(s / 32768 / 7, 1e-6)]);
      }
      // One read as it is is linked beside its track as it is read: there still, whole, once the user moves it.
      final kept = AudioEngine.linked('${media.path}/mono.wav', '${media.path}/kept.wav');
      File('${media.path}/mono.wav').renameSync('${media.path}/moved.wav');
      expect([kept, await AudioEngine.readEvenly('${media.path}/kept.wav', sound.length)], ['${media.path}/kept.wav', heard(32768)]);
      await media.delete(recursive: true);
    }

    // A DAW followed through Attacca, the plug-in's end played here over a socket: only one
    // saying the token back is heard; its tempo where the recording is placed becomes the sync's
    // (one Undo step), again as the DAW changes it; its transport moves the playhead; a recording
    // is asked for; a tempo map chosen here ends it, as the DAW going does.
    {
      await open();
      final folder = await Directory.systemTemp.createTemp('daw-link');
      final link = DawLink(folder);
      await link.start();
      final discovery = jsonDecode(File('${folder.path}/daw-link.json').readAsStringSync()) as Map<String, Object?>;
      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 200 && !done(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(done(), isTrue);
      }

      final impostor = await Socket.connect(InternetAddress.loopbackIPv4, discovery['port']! as int);
      impostor.write('{"t":"hello","token":"guess","protocol":1}\n{"t":"document","id":"x"}\n');
      await impostor.drain<void>().timeout(const Duration(seconds: 2));
      expect(link.sessions, isEmpty, reason: 'a wrong token is let go');

      final daw = await Socket.connect(InternetAddress.loopbackIPv4, discovery['port']! as int);
      final heard = StreamIterator(daw.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()));
      void say(Map<String, Object?> message) => daw.write('${jsonEncode(message)}\n');
      final part = c.score!.metadata.parts.first, partName = c.partNameOf(part.id);
      Map<String, Object?> song(List<List<num>> tempo) => {
            't': 'document', 'id': 'doc', 'name': 'Symphony',
            'contexts': [{'id': 'c', 'tempo': tempo, 'bars': [[6, 8, 0]]}],
            'tracks': [
              {'id': 't', 'name': 'Strings', 'context': 'c', 'color': '#ff8000'},
              {'id': 'p', 'name': partName.toUpperCase(), 'context': 'c'},
            ],
            'sources': [{'id': 'take-1', 'name': 'Take 1', 'rate': 48000, 'frames': 48000 * 60, 'channels': 2}],
            'regions': [{'id': 'r', 'track': 't', 'source': 'take-1', 'start': 1, 'length': 59, 'from': 0.5, 'span': 59}],
          };
      say({'t': 'hello', 'token': discovery['token'], 'protocol': 1, 'host': 'Cubase 15', 'plugin': '0.9.0', 'pid': 4242});
      say(song([[0, 0], [3, 6], [9, 15]]));
      await until(() => link.find('doc') != null);
      final (session, document) = link.find('doc')!;
      expect(session.host, 'Cubase 15');
      // A DAW is supported by the ARA interfaces it gives Attacca (its song, its transport), never
      // by its name: one that leaves one out is told of, and not followed but by ⌥. A plug-in
      // that doesn't say which the DAW gives (an older one, as here) is taken to give them.
      expect(session.supported, isTrue);
      DawDocument given(List<String>? interfaces) => DawDocument.fromJson({'id': 'd', 'interfaces': ?interfaces});
      expect([for (final i in [null, ['audio', 'archiving', 'content', 'updates', 'playback'], ['audio', 'archiving', 'content'], ['audio', 'archiving']]) given(i).missing],
          [<String>[], <String>[], ['playback'], ['content', 'playback']]);
      say({'t': 'document', 'id': 'bare', 'name': 'Bare', 'interfaces': ['audio', 'archiving', 'content']});
      await until(() => link.find('bare') != null);
      expect(session.missing, ['playback']);
      expect((session.supported, attaccaMissing(session.missing)), (false, 'It doesn’t let plug-ins run its transport.'));
      say({'t': 'closed', 'id': 'bare'});
      await until(() => link.find('bare') == null);
      expect(session.supported, isTrue, reason: 'by what its documents say now');
      // The version of the Attacca Curator bundles in its discovery file: Attacca's own, apart
      // from Curator's build. A plug-in older than it is outdated; one of that version isn't,
      // whatever Curator's build (nor is one that doesn't say its version).
      expect((discovery['build'], session.outdated), (attaccaVersion, false));
      Future<Socket> connecting(int version) async {
        final socket = await Socket.connect(InternetAddress.loopbackIPv4, discovery['port']! as int);
        // (Its name not UTF-8, a byte astray: read as it can be, the connection kept.)
        final hello = utf8.encode('${jsonEncode({'t': 'hello', 'token': discovery['token'], 'protocol': 1, 'host': 'Cubase 15', 'build': version})}\n');
        final astray = utf8.decode(hello).indexOf('Cubase') + 6;
        socket.add([...hello.take(astray), 0xff, ...hello.skip(astray)]);
        return socket;
      }
      final older = await connecting(attaccaVersion - 1);
      await until(() => link.sessions.length == 2);
      final same = await connecting(attaccaVersion);
      await until(() => link.sessions.length == 3);
      final ahead = await connecting(attaccaVersion + 1);
      await until(() => link.sessions.length == 4);
      expect([for (final s in link.sessions) (s.outdated, s.newer)], [(false, false), (true, false), (false, false), (false, true)],
          reason: 'a newer Curator’s Attacca is newer, never outdated');
      older.destroy();
      same.destroy();
      ahead.destroy();
      await until(() => link.sessions.length == 1);

      final region = document.regions.single, context = document.contexts.single;
      c.daw.name = 'Ode';
      expect(c.daw.follow(link, (document: 'doc', source: 'take-1', region: null, bar: 2, transport: true)), isTrue);
      expect(await heard.moveNext(), isTrue);
      expect(jsonDecode(heard.current), {'t': 'followers', 'names': 'Ode'}, reason: 'the DAW is told who follows it');
      final pickup = c.score!.metadata.pickups.contains(0) ? c.score!.timeline.measureStarts[1] : 0.0;
      final expected = context.tempoFor(region, name: 'Cubase 15 · Strings', bar: 2, pickup: pickup)!;
      expect(c.midiTempo, expected.map);
      expect(c.sync!.startSeconds, closeTo(expected.start, 1e-9));
      c.undo();
      expect(c.usesMidiTempo, isFalse, reason: 'taking the DAW’s tempo is one Undo step');
      c.redo();

      say(song([[0, 0], [3, 6], [8, 15]])); // a faster end, as the DAW's tempo track was edited
      await until(() => c.midiTempo!.tempos.last.quartersPerMinute == 108);

      say({'t': 'transport', 'playing': true, 'seconds': 3.0, 'quarters': 6, 'tempo': 120});
      await until(() => c.playback.followsDaw);
      say({'t': 'transport', 'playing': false, 'seconds': 4.0, 'quarters': 8, 'tempo': 120});
      await until(() => !c.playback.followsDaw);
      expect(c.playback.time.value, closeTo(3.5, 1e-9), reason: 'song 4 s is 3.5 s into the recording');

      // The DAW letting Attacca drive its transport: Curator's seek, play and pause drive it, in
      // song time (2 s into the recording is song 2.5 s), Curator itself silent.
      expect(c.daw.drives, isFalse, reason: 'not until the DAW says it lets it');
      say({...song([[0, 0], [3, 6], [8, 15]]), 'playback': true});
      await until(() => c.daw.drives);
      Future<Object?> next() async => (await heard.moveNext()) ? jsonDecode(heard.current) : null;
      c.playback.seek(2);
      expect(await next(), {'t': 'seek', 'document': 'doc', 'at': 2.5});
      // Where the DAW says it stands a moment after is its answer to a seek before: the playhead
      // stays where it was put. Later it is the DAW's own move, followed; and the place it was
      // last asked to be is asked again, now that it is elsewhere.
      say({'t': 'transport', 'playing': false, 'seconds': 1.0, 'quarters': 2, 'tempo': 120});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.playback.time.value, 2);
      say({'t': 'transport', 'playing': false, 'seconds': 4.5, 'quarters': 9, 'tempo': 120});
      await until(() => c.playback.time.value == 4);
      c.playback.seek(2);
      expect(await next(), {'t': 'seek', 'document': 'doc', 'at': 2.5});
      c.playback.togglePlay();
      expect(await next(), {'t': 'play', 'document': 'doc', 'at': 2.5});
      expect(c.playback.isPlaying, isFalse, reason: 'the DAW plays, not Curator');
      say({'t': 'transport', 'playing': true, 'seconds': 2.5, 'quarters': 5, 'tempo': 120});
      await until(() => c.playback.followsDaw);
      c.playback.togglePlay();
      expect(await next(), {'t': 'stop', 'document': 'doc'});
      say({'t': 'transport', 'playing': false, 'seconds': 3.0, 'quarters': 6, 'tempo': 120});
      await until(() => !c.playback.followsDaw);

      // A recording asked of a document the DAW closes before it is written: told it is gone,
      // never waited on.
      final lost = link.recording(session, 'other', 'take-9');
      expect(await heard.moveNext(), isTrue);
      say({'t': 'closed', 'id': 'other'});
      await expectLater(lost, throwsA(isA<DawLinkException>().having((e) => e.reason, 'reason', 'gone')));
      final asked = link.recording(session, 'doc', 'take-1');
      expect(await heard.moveNext(), isTrue);
      final askedMsg = jsonDecode(heard.current) as Map<String, Object?>;
      expect(askedMsg, {'t': 'export', 'document': 'doc', 'source': 'take-1', 'req': askedMsg['req']});
      say({'t': 'exported', 'document': 'doc', 'source': 'take-1', 'req': askedMsg['req'], 'path': '/tmp/Take 1.wav'});
      expect(await asked, '/tmp/Take 1.wav');
      // Cancel + immediate retry with `req`: stale answer from the cancelled request is ignored.
      final first = link.recording(session, 'doc', 'take-1');
      final firstCancelled = expectLater(first, throwsA(isA<DawLinkException>().having((e) => e.reason, 'reason', 'cancelled')));
      expect(await heard.moveNext(), isTrue);
      final firstReq = (jsonDecode(heard.current) as Map)['req'] as String;
      link.cancelRecording(session, 'doc', 'take-1');
      expect(await heard.moveNext(), isTrue);
      expect(jsonDecode(heard.current), {'t': 'cancel', 'document': 'doc', 'source': 'take-1', 'req': firstReq});
      await firstCancelled;
      final second = link.recording(session, 'doc', 'take-1');
      expect(await heard.moveNext(), isTrue);
      final secondReq = (jsonDecode(heard.current) as Map)['req'] as String;
      say({'t': 'exported', 'document': 'doc', 'source': 'take-1', 'req': firstReq, 'path': '/tmp/Stale.wav'});
      say({'t': 'exported', 'document': 'doc', 'source': 'take-1', 'req': secondReq, 'path': '/tmp/Fresh.wav'});
      expect(await second, '/tmp/Fresh.wav');

      // Attacca's recording, loaded: its take marked as Attacca's, one a project: taken again
      // (another take picked by then) it goes back into that take; a file's goes into the
      // focus, unmarked.
      final silence = await Waveform.analyze(Float32List(100), 100);
      AudioTrack track(String name) => AudioTrack.forTesting(name: name, length: 60, waveform: silence);
      const fromDaw = (host: 'Cubase 15', source: 'take-1', name: 'Take 1');
      await c.debugLoadTrack(track('Take 1.wav'), daw: fromDaw);
      final attacca = c.attaccaTake!;
      expect((attacca.daw, attacca.label, c.focus), (fromDaw, 'Take 1', attacca.id));
      expect(c.canExport, isFalse, reason: 'an ARA clip isn’t what the DAW plays: not exported');
      await c.debugAddTake(track('Karajan.flac'));
      await c.debugLoadTrack(track('Take 1.wav'), daw: fromDaw);
      expect([for (final t in c.takes) if (t.daw != null) t.id], [attacca.id], reason: 'one Attacca recording a project');
      expect(c.focus, isNot(attacca.id));
      await c.debugLoadTrack(track('Bernstein.flac'));
      expect([for (final t in c.takes) (t.label, t.daw != null)], [('Take 1', true), ('Bernstein', false)]);
      // A recording read as its window closed is held by nothing.
      final closed = AudioEngine();
      await closed.close();
      await closed.put('late', track('Late.wav'));
      expect(closed.trackOf('late'), isNull);

      // Its tracks kept as stems: each asked for from where the recording starts in the song for
      // as long as it lasts; the file the plug-in writes kept as FLAC, named by the track, in its
      // colour, its part found by name (a track named after one); saved in the project, each in
      // a folder of its own, and opened again.
      Future<void> stem(String track, String name) async {
        expect(await heard.moveNext(), isTrue);
        final message = jsonDecode(heard.current) as Map<String, Object?>;
        expect((message['t'], message['track'], message['from']), ('stem', track, 0.5), reason: 'the recording’s start: song 0.5 s');
        expect(message['length'] as num, greaterThan(0));
        // A second of 16-bit mono, as any WAV the plug-in might write.
        final wav = File('${folder.path}/$name.wav')..writeAsBytesSync(_wav(List.filled(48000, 0)));
        say({'t': 'progress', 'document': 'doc', 'track': track, 'done': 0.5});
        say({'t': 'stemmed', 'document': 'doc', 'track': track, 'path': wav.path});
      }

      final progress = <double>[];
      final capturing = c.stems.capture(link, document.tracks, progress: progress.add);
      await stem('t', 'Strings');
      await stem('p', 'Part');
      expect(await capturing, isEmpty);
      expect(progress.last, 1);
      final [strings, played] = c.stems.list;
      expect((strings.id, strings.name, strings.color, strings.take, strings.part), ('stem-1', 'Strings', 0xffff8000, attacca.id, null),
          reason: 'in time with the Attacca take, not the focus');
      expect((played.name, played.part), (partName.toUpperCase(), part.id));
      expect(c.stems.fileOf('stem-1'), endsWith('.flac'));
      expect(File('${folder.path}/Strings.wav').existsSync(), isFalse, reason: 'the plug-in’s file is let go');
      c.undo();
      expect(c.stems.list, hasLength(2), reason: 'not an Undo step');
      c.redo();
      c.stems.setPart('stem-1', part.id);
      final saved = '${folder.path}/stems.ccs';
      await ProjectFile.write(saved, ProjectContents(
        scoreName: c.source!.name,
        scoreBytes: c.source!.bytes,
        state: c.projectState,
        stems: {for (final s in c.stems.list) s.id: ProjectMedia(name: fileNameOf(c.stems.fileOf(s.id)!), embedFrom: c.stems.fileOf(s.id)!)},
      ));
      final media = await Directory.systemTemp.createTemp('stems-media');
      final opened = await ProjectFile.read(saved, mediaDirectory: media.path);
      expect(opened.state.edits.stems, c.stems.list);
      expect(opened.state.edits.attaccaTake?.daw, fromDaw, reason: 'the mark saved');
      expect(opened.stems.keys, ['stem-1', 'stem-2']);
      expect(opened.stems['stem-1'], '${media.path}/stems/stem-1/Strings.flac');
      expect(File(opened.stems['stem-1']!).lengthSync(), File(c.stems.fileOf('stem-1')!).lengthSync());
      await media.delete(recursive: true);
      c.stems.remove('stem-2');
      expect(c.stems.list.map((s) => s.id), ['stem-1']);

      // An Attacca Capturer in the DAW, on a connection of its own (a bundle of its own, the same
      // process): listed to the DAW's Attacca (its window's Capturer menu), linked once chosen
      // there and told so; the mix asked of it over the span the recording plays, the document's
      // Attacca asked to have the DAW play and stop; a capture under way cancelled.
      final mixer = await Socket.connect(InternetAddress.loopbackIPv4, discovery['port']! as int);
      final toMixer = StreamIterator(mixer.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()));
      void mixerSays(Map<String, Object?> message) => mixer.write('${jsonEncode(message)}\n');
      Future<Object?> told(StreamIterator<String> lines) async => (await lines.moveNext()) ? jsonDecode(lines.current) : null;
      mixerSays({'t': 'hello', 'token': discovery['token'], 'protocol': 1, 'host': 'Cubase 15', 'pid': 4242});
      mixerSays({'t': 'capturers', 'list': [{'id': 'cap', 'name': 'Stereo Out', 'channels': 2, 'rate': 48000}]});
      await until(() => link.capturersOf(session).isNotEmpty);
      final capturer = link.capturersOf(session).single;
      expect((capturer.id, capturer.name, capturer.channels, capturer.rate, capturer.session != session), ('cap', 'Stereo Out', 2, 48000, true));
      final listed = {'t': 'inserts', 'ids': 'cap', 'names': 'Stereo Out'};
      expect([await told(toMixer), await told(toMixer)], [listed, {'t': 'linked', 'ids': ''}]);
      expect(await told(heard), listed);
      expect(link.linkedCapturerOf(session), isNull, reason: 'not until chosen in Attacca’s window');
      // An Attacca that connects after them and says nothing more (on an insert only: no document,
      // no link kept) is told of them too, as it connects.
      final insert = await Socket.connect(InternetAddress.loopbackIPv4, discovery['port']! as int);
      final toInsert = StreamIterator(insert.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()));
      insert.write('${jsonEncode({'t': 'hello', 'token': discovery['token'], 'protocol': 1, 'host': 'Cubase 15', 'pid': 4242})}\n');
      expect(await told(toInsert), listed);
      insert.destroy();
      await until(() => link.sessions.length == 2);
      say({'t': 'link', 'capturer': 'cap'});
      expect(await told(toMixer), {'t': 'linked', 'ids': 'cap'});
      expect(link.linkedCapturerOf(session)?.id, 'cap');
      final heardSoFar = <double>[];
      // The whole recording's length (lined up with it), only the region the DAW plays to be heard.
      final mix = link.capture(session, 'doc', capturer,
          from: 0.5, length: 60, played: (start: 1, end: 60), name: 'Take 1', progress: heardSoFar.add);
      final mixMsg = await told(toMixer) as Map<String, Object?>;
      expect(mixMsg,
          {'t': 'capture', 'document': 'doc', 'capturer': 'cap', 'from': 0.5, 'length': 60, 'name': 'Take 1', 'start': 1, 'end': 60, 'req': mixMsg['req']});
      expect(await told(heard), {'t': 'stop', 'document': 'doc'}, reason: 'what rings from before isn’t the mix');
      mixerSays({'t': 'ready', 'document': 'doc', 'capturer': 'cap', 'req': mixMsg['req']});
      expect(await told(heard), {'t': 'play', 'document': 'doc', 'at': 0}, reason: 'once ready, a second before the region');
      mixerSays({'t': 'progress', 'document': 'doc', 'capturer': 'cap', 'req': mixMsg['req'], 'done': 0.25});
      mixerSays({'t': 'captured', 'document': 'doc', 'capturer': 'cap', 'req': mixMsg['req'], 'path': '/tmp/Mix.wav'});
      expect(await mix, '/tmp/Mix.wav');
      expect(heardSoFar, [0.25]);
      expect(await told(heard), {'t': 'stop', 'document': 'doc'});
      final cancelled = link.capture(session, 'doc', capturer, from: 0.5, length: 60, name: 'Take 1');
      final cancelFailed = expectLater(cancelled, throwsA(isA<DawLinkException>().having((e) => e.reason, 'reason', 'cancelled')));
      final cancelAsk = await told(toMixer) as Map<String, Object?>;
      expect(cancelAsk, containsPair('t', 'capture'));
      expect(await told(heard), containsPair('t', 'stop'));
      link.cancelCapture('doc', capturer);
      expect(await told(toMixer), {'t': 'cancel', 'document': 'doc', 'capturer': 'cap', 'req': cancelAsk['req']});
      // Fails immediately without waiting for the plug-in's cancelled reply.
      await cancelFailed;
      mixerSays({'t': 'captured', 'document': 'doc', 'capturer': 'cap', 'req': cancelAsk['req'], 'error': 'cancelled'});
      expect(await told(heard), {'t': 'stop', 'document': 'doc'}, reason: 'cancelled before ready: never played, stopped');
      // The document closing under a capture: it fails as gone, and the Capturer is told to let it go.
      final orphan = link.capture(session, 'doc', capturer, from: 0.5, length: 60, name: 'Take 1');
      expect(await told(toMixer), containsPair('t', 'capture'));
      expect(await told(heard), containsPair('t', 'stop'));
      say({'t': 'closed', 'id': 'doc'});
      await expectLater(orphan, throwsA(isA<DawLinkException>().having((e) => e.reason, 'reason', 'gone')));
      expect(await told(toMixer), {'t': 'cancel', 'document': 'doc', 'capturer': 'cap'});
      expect([await told(heard), await told(heard)], [{'t': 'followers', 'names': ''}, {'t': 'stop', 'document': 'doc'}]);
      expect(c.daw.following, isNull, reason: 'its document closed, following ends: one opened again has a new id');
      Future<void> followAgain() async {
        say(song([[0, 0], [3, 6], [8, 15]]));
        await until(() => link.find('doc')?.$2.regions.isNotEmpty ?? false);
        c.daw.follow(link, (document: 'doc', source: 'take-1', region: null, bar: 2, transport: true));
        expect(await told(heard), {'t': 'followers', 'names': 'Ode'});
      }

      await followAgain();
      say({...song([[0, 0], [3, 6], [8, 15]]), 'regions': const []});
      expect(await told(heard), {'t': 'followers', 'names': ''}, reason: 'its track removed in the DAW: following ends');
      expect(c.daw.following, isNull);
      await followAgain();
      mixer.destroy();
      await until(() => link.capturersOf(session).isEmpty);
      // The mix recorded goes in place of the Attacca take, an ordinary recording from then on.
      final focused = c.focus;
      await c.debugLoadTrack(track('Mix.wav'), intoAttacca: true);
      expect((c.attaccaTake, c.takes.firstWhere((t) => t.id == attacca.id).label, c.focus), (null, 'Mix', focused));
      expect(c.canExport, isTrue, reason: 'the DAW’s mix recorded is exported');

      c.useMidiTempo(null);
      expect(c.daw.following, isNull, reason: 'another tempo chosen here ends it');
      c.daw.follow(link, (document: 'doc', source: 'take-1', region: null, bar: 1, transport: true));
      say({'t': 'transport', 'playing': true, 'seconds': 5.0, 'quarters': 10, 'tempo': 120});
      await until(() => c.playback.followsDaw);
      daw.destroy();
      await until(() => link.sessions.isEmpty && !c.playback.followsDaw && c.daw.following == null); // the DAW quit
      // One that connected and never said hello is let go as listening stops: it can't say it
      // after, to a link that listens no more.
      final mute = await Socket.connect(InternetAddress.loopbackIPv4, discovery['port']! as int);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await link.stop();
      await mute.drain<void>().timeout(const Duration(seconds: 2));
      mute.destroy();
      expect(File('${folder.path}/daw-link.json').existsSync(), isFalse, reason: 'its discovery file goes with it');
      // Asked to listen and, before it does, to stop (the switch flicked on and off): it ends off.
      unawaited(link.start());
      await link.stop();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((link.listening, File('${folder.path}/daw-link.json').existsSync()), (false, false), reason: 'the last asked holds');

      // The plug-ins installed from the zip the app bundles: each bundle in its folder, replacing
      // what was there (and one by its former name, Curator Link), its program executable; nothing
      // outside them; uninstalled, both removed.
      final plugIns = '${folder.path}/Plug-Ins';
      File('$plugIns/VST3/Attacca.vst3/Contents/old.txt').createSync(recursive: true);
      File('$plugIns/Components/Curator Link.component/Contents/Info.plist').createSync(recursive: true);
      final zip = Archive()
        ..add(ArchiveFile.string('Attacca.vst3/Contents/Info.plist',
            '<key>CFBundleShortVersionString</key>\n\t<string>$attaccaVersion</string>\n<key>CFBundleVersion</key><string>$attaccaVersion</string>'))
        ..add(ArchiveFile.string('Attacca.vst3/Contents/MacOS/Attacca', 'program'))
        ..add(ArchiveFile.string('Attacca.component/Contents/MacOS/Attacca', 'program'))
        ..add(ArchiveFile.string('Attacca Capturer.vst3/Contents/MacOS/Attacca Capturer', 'program'))
        ..add(ArchiveFile.string('Elsewhere/stray.txt', 'no'));
      await AttaccaPlugIns.install(Uint8List.fromList(ZipEncoder().encode(zip)), folder: plugIns);
      expect((AttaccaPlugIns.installed(folder: plugIns), AttaccaPlugIns.installedVersion(folder: plugIns)), ('$attaccaVersion', attaccaVersion), reason: 'its own version, a whole number');
      expect(File('$plugIns/VST3/Attacca.vst3/Contents/old.txt').existsSync(), isFalse);
      expect(Directory('$plugIns/Components/Curator Link.component').existsSync(), isFalse, reason: 'its former name goes');
      expect(File('$plugIns/Components/Attacca.component/Contents/MacOS/Attacca').statSync().modeString(), 'rwxr-xr-x');
      expect(File('$plugIns/VST3/Attacca Capturer.vst3/Contents/MacOS/Attacca Capturer').existsSync(), isTrue, reason: 'Attacca Capturer, a VST3 of its own');
      expect(Directory('$plugIns/Elsewhere').existsSync() || File('${folder.path}/Elsewhere/stray.txt').existsSync(), isFalse);
      expect(Directory('$plugIns/.Attacca staging').existsSync(), isFalse, reason: 'unpacked beside them first, then moved into place: nothing left over');
      // One stopped part way (Curator quit) left its staging folder: the next clears it.
      // (The VST3, whose version says what is installed, is moved into place last: one stopped
      // before it still reads as the older one, and is updated again.)
      File('$plugIns/.Attacca staging/new/VST3/Attacca.vst3/Contents/half.txt').createSync(recursive: true);
      AttaccaPlugIns.debugMoving = _versionLast;
      await AttaccaPlugIns.install(Uint8List.fromList(ZipEncoder().encode(zip)), folder: plugIns);
      expect((Directory('$plugIns/.Attacca staging').existsSync(), File('$plugIns/VST3/Attacca.vst3/Contents/half.txt').existsSync()), (false, false));
      // A move that fails (Windows: a virus scanner holding what was just written) undoes those
      // already made: every bundle is the one that was installed, none lost, no two versions.
      const bundles = ['VST3/Attacca.vst3', 'VST3/Attacca Capturer.vst3', 'Components/Attacca.component'];
      for (final b in bundles) {
        File('$plugIns/$b/Contents/mine.txt').createSync();
      }
      bool mine() => bundles.every((b) => File('$plugIns/$b/Contents/mine.txt').existsSync());
      AttaccaPlugIns.debugMoving = _heldComponent;
      await expectLater(AttaccaPlugIns.install(Uint8List.fromList(ZipEncoder().encode(zip)), folder: plugIns), throwsA(isA<FileSystemException>()));
      AttaccaPlugIns.debugMoving = null;
      expect((mine(), Directory('$plugIns/.Attacca staging').existsSync()), (true, false), reason: 'the one already moved in is moved out again, those before put back');
      // One stopped between a bundle's two moves (Curator quit): the next update puts back what
      // it had moved out, over one already moved in, before it asks what is installed.
      for (final b in bundles.take(2)) {
        Directory('$plugIns/$b').renameSync((Directory('$plugIns/.Attacca staging/old/$b')..parent.createSync(recursive: true)).path);
      }
      File('$plugIns/VST3/Attacca.vst3/Contents/Info.plist').createSync(recursive: true); // moved in already; the Capturer not yet
      AttaccaPlugIns.debugSupported = true;
      expect((await AttaccaPlugIns.update(folder: plugIns), mine(), Directory('$plugIns/.Attacca staging').existsSync()), (false, true, false),
          reason: 'as it was installed, which is this Curator\'s: nothing to update');
      AttaccaPlugIns.debugSupported = null;
      // Uninstalled, what a stopped change kept goes too: nothing is put back later.
      File('$plugIns/.Attacca staging/old/VST3/Attacca.vst3/Contents/mine.txt').createSync(recursive: true);
      await AttaccaPlugIns.uninstall(folder: plugIns);
      expect((AttaccaPlugIns.installed(folder: plugIns), Directory('$plugIns/.Attacca staging').existsSync()), (null, false));
      expect(Directory('$plugIns/Components/Attacca.component').existsSync() || Directory('$plugIns/VST3/Attacca Capturer.vst3').existsSync(), isFalse,
          reason: 'uninstalled, all go');

      // On Windows: the user's own VST3 folder (no administrator), the two VST3s as Windows has
      // them (a DLL in a folder for its processor), the version from the file the bundle says it
      // in: one from before Attacca had its own (Curator's version and build), then its own.
      expect(AttaccaPlugIns.plugInsFolderFor('windows', {'LocalAppData': r'C:\Users\me\AppData\Local', 'HOME': '/Users/me'}), r'C:\Users\me\AppData\Local\Programs\Common');
      expect(AttaccaPlugIns.plugInsFolderFor('windows', {'USERPROFILE': r'D:\me'}), r'D:\me\AppData\Local\Programs\Common');
      expect((AttaccaPlugIns.plugInsFolderFor('windows', {'HOME': '/Users/me'}), AttaccaPlugIns.plugInsFolderFor('macos', {})), (null, null), reason: 'no home: nowhere');
      expect(AttaccaPlugIns.plugInsFolderFor('macos', {'HOME': '/Users/me'}), '/Users/me/Library/Audio/Plug-Ins');
      final windowsZip = Archive()
        ..add(ArchiveFile.string('Attacca.vst3/Contents/Resources/version.txt', '0.9.621+621\n'))
        ..add(ArchiveFile.string('Attacca.vst3/Contents/x86_64-win/Attacca.vst3', 'program'))
        ..add(ArchiveFile.string('Attacca Capturer.vst3/Contents/x86_64-win/Attacca Capturer.vst3', 'program'));
      await AttaccaPlugIns.install(Uint8List.fromList(ZipEncoder().encode(windowsZip)), folder: plugIns);
      expect((AttaccaPlugIns.installed(folder: plugIns), AttaccaPlugIns.installedVersion(folder: plugIns)), ('0.9.621 (621)', 621));
      File('$plugIns/VST3/Attacca.vst3/Contents/Resources/version.txt').writeAsStringSync('$attaccaVersion\n');
      expect((AttaccaPlugIns.installed(folder: plugIns), AttaccaPlugIns.installedVersion(folder: plugIns)), ('$attaccaVersion', attaccaVersion));
      expect(File('$plugIns/VST3/Attacca Capturer.vst3/Contents/x86_64-win/Attacca Capturer.vst3').existsSync(), isTrue);

      // Updated by Curator itself (at launch, a DAW connecting with an older one): an older one
      // installed is put in this one's place; this one, a newer one (a newer Curator's: only the
      // user downgrades it) and none at all are left be. Each change told (Settings' row).
      AttaccaPlugIns.debugSupported = true;
      AttaccaPlugIns.debugBundle = () async => Uint8List.fromList(ZipEncoder().encode(zip));
      final versionTxt = File('$plugIns/VST3/Attacca.vst3/Contents/Resources/version.txt');
      final changesBefore = AttaccaPlugIns.changes.value;
      expect((AttaccaPlugIns.outdated(folder: plugIns), AttaccaPlugIns.newer(folder: plugIns), await AttaccaPlugIns.update(folder: plugIns)), (false, false, false));
      // A missing companion bundle (Attacca Capturer) is detected as incomplete and repaired.
      Directory('$plugIns/VST3/Attacca Capturer.vst3').deleteSync(recursive: true);
      expect(AttaccaPlugIns.outdated(folder: plugIns), isTrue);
      File('$plugIns/VST3/Attacca Capturer.vst3/Contents/x86_64-win/Attacca Capturer.vst3').createSync(recursive: true);
      expect(AttaccaPlugIns.outdated(folder: plugIns), isFalse);
      versionTxt.writeAsStringSync('${attaccaVersion + 1}\n');
      expect((AttaccaPlugIns.outdated(folder: plugIns), AttaccaPlugIns.newer(folder: plugIns), await AttaccaPlugIns.update(folder: plugIns)), (false, true, false));
      expect(AttaccaPlugIns.installedVersion(folder: plugIns), attaccaVersion + 1, reason: 'a newer one stays');
      versionTxt.writeAsStringSync('${attaccaVersion + 1}.1\n');
      expect((AttaccaPlugIns.installed(folder: plugIns), AttaccaPlugIns.outdated(folder: plugIns), await AttaccaPlugIns.update(folder: plugIns)), ('${attaccaVersion + 1}.1', false, false),
          reason: 'a version it can’t read may be a newer one’s: left be');
      versionTxt.writeAsStringSync('0.9.621+621\n');
      final (wasOlder, updated) = (AttaccaPlugIns.outdated(folder: plugIns), AttaccaPlugIns.update(folder: plugIns));
      // (A change asked for meanwhile waits for it: never two writing the same folders.)
      final removing = AttaccaPlugIns.uninstall(folder: '${folder.path}/Elsewhere');
      expect((wasOlder, await updated, AttaccaPlugIns.installedVersion(folder: plugIns)), (true, true, attaccaVersion));
      await removing;
      expect(AttaccaPlugIns.changes.value, changesBefore + 5);
      await AttaccaPlugIns.uninstall(folder: plugIns);
      expect((AttaccaPlugIns.installed(folder: plugIns), Directory('$plugIns/VST3/Attacca Capturer.vst3').existsSync()), (null, false));
      expect(await AttaccaPlugIns.update(folder: plugIns), isFalse, reason: 'none installed: installing is the user\'s');
      AttaccaPlugIns.debugSupported = null;
      AttaccaPlugIns.debugBundle = null;

      // Attacca's cache cleared (Settings ▸ General ▸ DAW): the files the plug-in wrote go, one
      // half written too, and the folders left empty; one a recording open still plays stays.
      final cache = Directory('${folder.path}/DAW Link');
      for (final file in ['a1/Take 1.wav', 'Captures/b2/Mix.wav', 'Stems/c3/Strings.wav.part']) {
        File('${cache.path}/$file')
          ..createSync(recursive: true)
          ..writeAsBytesSync(Uint8List(1000));
      }
      expect(await AttaccaCache.size(folder: cache), 3000);
      await AttaccaCache.clear(folder: cache, keep: ['${cache.path}/Captures/b2/Mix.wav']);
      expect([for (final e in cache.listSync(recursive: true)) e.path.substring(cache.path.length + 1)]..sort(), ['Captures', 'Captures/b2', 'Captures/b2/Mix.wav']);
      await AttaccaCache.clear(folder: cache);
      expect(cache.listSync(), isEmpty);
      expect(await AttaccaCache.size(folder: Directory('${folder.path}/none')), 0, reason: 'no cache yet: nothing');
      await folder.delete(recursive: true);
    }

    // Cura over the project: an area read as it is saved; what a prompt changes (a write, a lanes script) one Undo step; a write that
    // doesn't read changes nothing and says where; an edit of the user's meanwhile keeps the steps apart; what is selected told with a prompt.
    {
      await open();
      final settings = AppSettings.memory();
      var ended = 0;
      final host = AppCuraHost(c,
          settings: settings, title: () => 'Demo', commandOf: (id) => id == 'selectAll' ? c.commands.selectAll : null, onAsk: (_, _) async => null, onEnd: () => ended++);
      final tools = CuraTools(host), lanes = c.curation!.lanes, transition = c.curation!.transition;
      expect(host.read('display'), ProjectModules.toJson(c.projectState, [ProjectModules.display])['display']);
      expect(host.status, startsWith('"Demo" · MusicXML · '));
      expect([await host.write('fonts', const {}), await host.write('stems', const {})], ["fonts can't be written", "stems can't be written"]);
      // The user's memory, first in what a prompt is given, in the code's editor too; none while it is off.
      expect(host.memory!.notes, isEmpty);
      settings.keepCuraNote(null, 'Strings first');
      expect(await tools.brief(60000, {}, first: true), contains("isn't here]\n=== memory ===\n[m1] Strings first\n=== project ===\n"));
      expect(CuraCodeRun(CuraCodeKinds.extension, settings: settings).host.memory?.notes, [(id: 1, text: 'Strings first')]);
      settings.curaMemoryOn = false;
      expect([host.memory, await tools.brief(60000, {}, first: true)], [isNull, isNot(contains('=== memory'))]);
      settings
        ..curaMemoryOn = true
        ..curaMemory = const [];
      final covered = AppCuraHost(c, settings: settings, title: () => 'Demo', commandOf: (_) => null, onAsk: (_, _) async => null, free: () => false);
      expect(await covered.write('display', const {}), startsWith('not now'), reason: 'a dialog is over the project');
      await expectLater(covered.lanes('hide all from 2'), throwsFormatException);
      host.begin();
      expect(await tools.write('display', 'transition 1.5'), 'ok');
      expect(await tools.run('lanes', 'hide all from 2', owner: Object()), 'ok');
      await expectLater(tools.write('display', 'transition "slow"'), throwsA(isA<FormatException>().having((e) => e.message, 'says where', contains('display.transition'))));
      host.end();
      expect((c.curation!.transition, ended), (1.5, 1));
      c.undo();
      expect(c.curation!.transition, transition, reason: 'the prompt is one step');
      expect(c.curation!.lanes, lanes);
      expect(c.canUndo, isFalse);
      host.begin();
      await tools.write('display', 'transition 2');
      c.setTransition(0.4); // the user's own
      host.end();
      c.undo();
      expect(c.curation!.transition, 2, reason: "the user's edit undone alone");
      // A write waits for the user's drag to end; the drag's step stays the user's, and what it changed meanwhile isn't
      // written over: the rest put, a field both changed refused.
      final scroll = c.projectState.edits.scrollFollow;
      host.begin();
      c.beginEdit();
      final written = tools.write('display', 'scrollFollow 0.25');
      c.setTransition(0.6);
      c.endEdit();
      await written;
      expect([c.curation!.transition, c.projectState.edits.scrollFollow], [0.6, 0.25]);
      c.beginEdit();
      final clash = tools.write('display', 'transition 2.5').then((r) => r, onError: (Object e) => (e as FormatException).message);
      c.setTransition(0.7);
      c.endEdit();
      expect(await clash, 'not now: the user changed transition meanwhile: read it again');
      await tools.write('display', 'transition 2.5');
      host.end();
      c.undo();
      expect(c.curation!.transition, 0.7, reason: 'the steps stay apart');
      c.undo();
      expect(c.curation!.transition, 0.6, reason: "the drag's step the user's own");
      c.undo();
      expect([c.curation!.transition, c.projectState.edits.scrollFollow], [0.6, scroll]);
      // A lanes script waits for the drag to end too.
      c.beginEdit();
      var ran = false;
      final running = tools.run('lanes', 'hide all from 3', owner: Object()).then((_) => ran = true);
      await Future<void>.delayed(Duration.zero);
      expect(ran, isFalse, reason: 'not inside the drag');
      c.endEdit();
      await running;
      expect(ran, isTrue);
      expect(curaSelection(c), isNull);
      c.tab = BottomTab.instruments;
      expect(await tools.run('cmd', 'selectAll', owner: Object()), 'ok: selectAll');
      expect(curaSelection(c), startsWith('regions: "'));
      await tools.write('display', 'transition 3');
      expect(curaSelection(c), startsWith('regions: "'), reason: 'a write keeps what is selected');
      settings.accent = AccentColor.teal;
      expect(Plugins.setSettings(settings, {'accent': '#ff0000', 'theme': 'dusk'}), 'theme is ${PluginApi.setting('theme')!.values}');
      expect(settings.accent, AccentColor.teal, reason: 'put back as it was');
      expect(await host.write('midi', {'look': const MidiLook(velocity: false).toJson()}), isNull);
      expect(c.projectState.edits.midiLook.velocity, isFalse);
      await host.write('midi', const {});
      expect(c.projectState.edits.midiLook, const MidiLook(), reason: 'what a write leaves out is taken away');
      c.undoLimit = 2; // full: each step forgets the oldest
      host.begin();
      await tools.write('display', 'transition 4');
      await tools.write('display', 'scrollFollow 0.5');
      host.end();
      c.undo();
      expect(c.curation!.transition, 3, reason: 'one step in a full history too');
      c.undoLimit = 200;
      // A call of the user's own agent's while a prompt is under way (one turned on as the other goes off), made as CuraMcp
      // makes it (CuraHost.inCall): a step of its own, the prompt's kept apart, and the prompt not ended by it (its question
      // let go); one change each, neither joins the other's.
      final before = (c.curation!.transition, ended);
      host.begin();
      await tools.write('display', 'transition 5');
      host.beginCall();
      await CuraHost.inCall(() async {
        await tools.write('display', 'transition 6');
        await tools.write('display', 'scrollFollow 0.75');
      });
      host.endCall();
      expect(ended, before.$2, reason: 'the call ends no prompt');
      host.end();
      c.undo();
      expect([c.curation!.transition, ended - before.$2], [5, 1]);
      c.undo();
      expect(c.curation!.transition, before.$1);
      host.begin();
      await tools.write('display', 'transition 7');
      host.beginCall();
      await CuraHost.inCall(() => tools.write('display', 'transition 8'));
      host.endCall();
      host.end();
      c.undo();
      expect(c.curation!.transition, 7);
      c.undo();
      expect(c.curation!.transition, before.$1);
      // Each skill's examples made as Cura would, on the demo: a write read back as written (one step, undone), a lanes
      // script and Lua that run; code's files that check clean as a package, Lua that reads, LilyPond the guard lets by.
      Future<String> said(Future<String> call) => call.then((r) => r, onError: (Object e) => (e as FormatException).message);
      void asWritten(Object? read, Object? wrote, String where) {
        switch (wrote) {
          case final Map<String, Object?> fields:
            expect(read, isA<Map<String, Object?>>(), reason: where);
            for (final MapEntry(:key, :value) in fields.entries) {
              value == null
                  ? expect((read as Map).containsKey(key), isFalse, reason: '$where.$key taken out')
                  : asWritten((read as Map)[key], value, '$where.$key');
            }
          case final List<Object?> items:
            // An order given in part reads back whole: those given first.
            final whole = where.endsWith('.order') ? (read as List).take(items.length).toList() : read;
            expect(whole, isA<List<Object?>>().having((l) => l.length, 'length', items.length), reason: where);
            read = whole;
            for (final (i, item) in items.indexed) {
              asWritten((read as List)[i], item, '$where[$i]');
            }
          case final num n:
            expect(read, isA<num>().having((r) => r.toDouble(), 'value', n.toDouble()), reason: where);
          default:
            expect(read, wrote, reason: where);
        }
      }

      final examples = RegExp(r'```(.+)\n([\s\S]*?)\n```');
      expect({for (final s in host.skills) s.name}, hasLength(host.skills.length));
      for (final s in host.skills) {
        for (final m in examples.allMatches(s.text)) {
          final (tag, body, where) = (m[1]!, m[2]!, '${s.name}: ${m[1]}');
          if (tag.startsWith('write ')) {
            final area = tag.substring(6);
            expect(await said(tools.write(area, body)), 'ok', reason: where);
            asWritten(host.read(area), CuraData.read(body).fields, where);
            c.undo();
          } else if (tag == 'run lanes') {
            expect((await host.lanes(body, check: true)).problems, isEmpty, reason: where);
          } else if (tag == 'run lua') {
            expect(await said(tools.run('lua', body, owner: Object())), isNot(contains('rror')), reason: where);
          } else {
            fail('$where: an example of no kind');
          }
        }
      }
      expect(c.canUndo, isFalse, reason: 'each undone');
      // A motion given in part where the project has none of its own: the rest the user's default, which display.cura's note says.
      c.defaultMotion = ScoreMotion.fromJson(const {'margin': 60});
      expect(host.note('display'), contains(startsWith('motion not set: the default, margin 60.0, minGap ')));
      expect(await tools.write('display', 'motion\n  minGap 12'), 'ok');
      expect([c.motion.margin, c.motion.minGap], [60, 12]);
      c.undo();
      expect(await c.applyModule(ProjectModules.display, {...host.read('display') as Map<String, Object?>, 'motion': {'minGap': 14}}), isNull, reason: "the Script panel's Apply");
      expect([c.motion.margin, c.motion.minGap], [60, 14]);
      c.undo();
      c.defaultMotion = ScoreMotion.standard;
      for (final kind in [CuraCodeKinds.extension, CuraCodeKinds.plugin, CuraCodeKinds.lilyPond]) {
        final skills = AppCodeHost(kind, onAsk: (_, _) async => null).skills;
        expect([skills, {for (final s in skills) s.name}.length], [CuraSkills.of(kind), skills.length]);
        for (final s in skills) {
          final files = <String, String>{};
          for (final m in examples.allMatches(s.text)) {
            final (tag, body, where) = (m[1]!, m[2]!, '${s.name}: ${m[1]}');
            if (tag.startsWith('file ')) {
              files[tag.substring(5)] = '$body\n';
            } else if (tag == 'lua') {
              expect(Lua.functionsIn(body, chunk: 'example.lua'), isNotNull, reason: where);
            } else if (tag == 'lilypond') {
              expect([curaLilyPondGuard('', body, path: 'score.ly', files: const {'score.ly'}), curaLilyPondShape(body)], [isNull, isEmpty], reason: where);
            } else {
              fail('$where: an example of no kind');
            }
          }
          if (files.isEmpty) continue;
          final sources = {for (final MapEntry(:key, :value) in files.entries) if (key.startsWith('src/')) key.substring(4): value};
          final manifest = jsonDecode(files['${kind.name}.json']!) as Map<String, Object?>;
          final problems = kind == CuraCodeKinds.extension
              ? checkExtension(ExtensionPackage(manifest: manifest, graph: ConnectorGraph.fromJson(jsonDecode(files['connect.json']!)), sources: sources))
              : checkPlugin(PluginPackage(manifest: manifest, sources: sources));
          expect([for (final p in problems) p.message], isEmpty, reason: s.name);
        }
      }
      // The project's file as code beside the project, project.cura: there only while the Script panel shows, an edit a step of
      // the panel's own Undo, Apply (run code) one step of the project's; found in instead of the source files it holds too; what
      // is selected in it told with a prompt.
      c.fileText = () => ProjectFile.text(ProjectContents(scoreName: 'Score.musicxml', scoreBytes: Uint8List(0), state: c.projectState));
      expect(await tools.read('files'), allOf(startsWith('instruments.cura: '), contains('\nfonts.cura: '), contains(', read only'), isNot(contains('project.cura'))));
      expect(await said(tools.edit('project.cura', old: 'a', text: 'b')), startsWith('the Script panel is closed'));
      final panel = _ScriptPanel(curaScriptCode(c.text.now!), c), was = c.curation!.transition;
      host.code.site = panel;
      expect(await tools.read('files'), matches(RegExp(r'\nproject\.cura: \d+ lines$')));
      final inFile = RegExp(r'^  transition .*$', multiLine: true).firstMatch(panel.text)![0]!;
      host.begin();
      expect(await tools.edit('project.cura', old: inFile, text: '  transition 2.5'), startsWith('ok: project.cura'));
      panel.code.undo();
      expect(codeText(panel.code), panel.shown, reason: "an edit a step of the panel's Undo");
      panel.code.redo();
      expect(await tools.find('transition'), allOf(contains('project.cura:'), isNot(contains('display.cura:'))));
      expect(await tools.run('code', '', owner: Object()), 'ok: ran\nit printed:\nthe project changed');
      expect(c.curation!.transition, 2.5);
      expect(await tools.edit('project.cura', old: '  transition 2.5', text: '  transition 2.5.'), contains('problems'));
      expect(await said(tools.run('code', '', owner: Object())), startsWith('not run: fix these first'));
      host.end();
      c.undo();
      expect(c.curation!.transition, was, reason: "Apply one step of the project's");
      expect(host.status, endsWith(' · Script panel open'));
      host.code.site = null;
      expect(await said(tools.run('code', '', owner: Object())), startsWith('the Script panel is closed'));
      // The project's source: an area a file, the score's own names under instruments; found in and edited as text, an edit put
      // as a write is (what a prompt changes one Undo step), what doesn't read refused by its line, a read-only area's refused.
      final part = c.score!.metadata.parts.first, shown = await tools.read('display.cura');
      final transitionLine = RegExp(r'^\d+\t(transition .*)$', multiLine: true).firstMatch(shown)![1]!;
      expect(await tools.find(part.name), contains('instruments.cura:'));
      expect(await said(tools.edit('display.cura', old: transitionLine, text: '$transitionLine\n$transitionLine')), endsWith('“transition” is here twice: nothing changed'));
      expect(await said(tools.edit('fonts.cura', text: 'x 1')), "fonts.cura can't be changed: it is read only");
      expect(await said(CuraTools(covered).edit('display.cura', old: transitionLine, text: 'transition 1')), startsWith('not now'));
      host.begin();
      expect(await tools.edit('instruments.cura', old: 'names {}', text: 'names\n  ${part.id} ["Renamed", "Rn."]'), startsWith('ok: instruments.cura'));
      expect(await tools.edit('display.cura', old: transitionLine, text: 'transition 0.75'), startsWith('ok: display.cura'));
      host.end();
      expect([c.partName(part), c.partAbbreviation(part), c.curation!.transition], ['Renamed', 'Rn.', 0.75]);
      c.undo();
      expect([c.partName(part), c.curation!.transition], [part.name, 3], reason: 'the prompt one step');
      expect(await tools.edit('display.cura', old: transitionLine, text: ''), startsWith('ok: display.cura, as the project keeps it'));
      expect(c.curation!.transition, c.defaultTransition, reason: 'left out: the default, as a project opened without one');
      c.undo();
      expect(c.curation!.transition, 3);
      expect(await tools.edit('chapters.cura', text: 'chapters\n  - [0, "Intro"]'), startsWith('ok: chapters.cura'));
      expect(c.extensions.data('chapters'), {'chapters': [[0, 'Intro']]});
      expect(await tools.edit('chapters.cura', text: ''), startsWith('ok: chapters.cura written'));
      expect(c.extensions.data('chapters'), isNull, reason: 'every chapter taken out');
      // An extension's own data put as its project.load takes it: refused as written, not as the project next opens.
      expect(await said(tools.edit('chapters.cura', text: 'chapters\n  - [-4, "Intro"]')), contains('chapters[0] starts before the score.'));
      expect(await said(tools.write('captions', 'captions\n  - [8, 4, "Late"]')), 'captions.captions[0] ends before it starts.');
      expect(await tools.write('captions', 'captions\n  - [0, 16, "A"]\n  - [8, 24, "B"]'), 'ok');
      expect((c.extensions.data('captions') as Map)['captions'], [[0, 8, 'A'], [8, 24, 'B']], reason: 'kept apart, as it opens');
      // Cura asks twice in a prompt: each answered.
      final run = CuraRun(c, settings: settings, title: () => 'Demo', commandOf: (_) => null, confirmStop: ({required closing}) async => true);
      var told = 0;
      run.host.code
        ..addListener(() => told++)
        ..site = panel;
      panel.code.selection = const CodeLineSelection(baseIndex: 0, baseOffset: 0, extentIndex: 0, extentOffset: 8);
      expect([curaSelection(c), run.selection], [isNull, 'project.cura line 1:\n${panel.text.substring(0, 8)}']);
      run.host.code.site = null;
      await null;
      expect(told, 2, reason: "the bar's With the selection told as the panel opens and closes");
      panel.code.dispose();
      final first = run.host.ask('Which?', ['a', 'b']);
      await run.send('a');
      expect([await first, run.question], ['a', null]);
      final second = run.host.ask('And?', const []);
      await run.send('b');
      expect(await second, 'b');
      // Typed at the prompt: the commands it begins listed, ⇥ taking the one chosen; one unknown said, what is typed kept; /remember
      // a note kept, no model asked; /clear a new conversation; while Cura asks, /clear its answer, as typed.
      settings
        ..aiProviders = [for (final p in settings.aiProviders) p.id == 'anthropic' ? p.copyWith(enabled: true, models: ['m']) : p]
        ..curaModel = 'anthropic/m'
        ..curaCommands = [(name: 'tidy', text: 'Tidy {input} up.'), (name: 'clear', text: 'x'), (name: 're', text: 'Review.')];
      run.draft.text = '/';
      expect([for (final t in run.typing) (t.name, t.about)],
          [('clear', 'New Conversation'), ('remember', 'Add to memory'), ('tidy', 'Tidy {input} up.'), ('re', 'Review.')]);
      KeyEventResult key(LogicalKeyboardKey k) => CuraPromptField.onKey(run, KeyDownEvent(physicalKey: PhysicalKeyboardKey.keyA, logicalKey: k, timeStamp: Duration.zero));
      expect([key(LogicalKeyboardKey.arrowUp), key(LogicalKeyboardKey.arrowUp), run.pick.value, key(LogicalKeyboardKey.tab), run.draft.text],
          [KeyEventResult.handled, KeyEventResult.handled, 2, KeyEventResult.handled, '/tidy ']);
      expect([run.typing, key(LogicalKeyboardKey.arrowUp)], [isEmpty, KeyEventResult.ignored], reason: 'nothing to pick past the name');
      run.draft.text = '/re';
      expect([for (final t in run.typing) t.name], ['re', 'remember'], reason: 'the one typed in full first, ↩ running it');
      run.draft.text = '/';
      expect([CuraPromptField.onKey(run, KeyRepeatEvent(physicalKey: PhysicalKeyboardKey.enter, logicalKey: LogicalKeyboardKey.enter, timeStamp: Duration.zero)),
          run.draft.text], [KeyEventResult.handled, '/'], reason: 'a held ↩ neither takes a command nor runs it');
      final bubble = FocusNode();
      expect(CuraPromptField.onKey(run, KeyDownEvent(physicalKey: PhysicalKeyboardKey.arrowDown, logicalKey: LogicalKeyboardKey.arrowDown, timeStamp: Duration.zero),
          field: bubble), KeyEventResult.ignored, reason: "the picker's keys the prompt's alone: text selected in the bar keeps ⇧↓");
      expect([CuraPromptField.onKey(run, KeyDownEvent(physicalKey: PhysicalKeyboardKey.enter, logicalKey: LogicalKeyboardKey.enter, timeStamp: Duration.zero),
          field: bubble), run.draft.text], [KeyEventResult.ignored, '/'], reason: "and ↩: a button focused in the bar pressed, nothing sent");
      bubble.dispose();
      run.draft.text = '/nope x';
      CuraPromptField.sendDraft(run);
      expect([run.draft.text, run.lines.last.text], ['/nope x', 'No command /nope.']);
      expect([run.submit('/remember  Strings first '), run.lines.last.text, settings.curaMemory.single.text], [true, 'Kept in memory.', 'Strings first']);
      settings.curaCommands = [...settings.curaCommands, (name: 'ask', text: '{input}')];
      expect([run.submit('/remember '), run.lines.last.text, run.submit('/ask'), run.lines.last.text], [false, 'A note needs text.', false, '/ask needs text after it.'],
          reason: 'nothing to keep, nothing to send: said');
      settings.curaMemoryOn = false;
      expect([run.submit('/remember x'), run.lines.last.text, run.typing], [false, 'Memory is off.', isEmpty]);
      expect([run.submit('/clear'), run.lines], [true, isEmpty]);
      final third = run.host.ask('Which?', const []);
      expect([run.submit('/clear'), await third], [true, '/clear']);
      settings
        ..curaMemoryOn = true
        ..curaMemory = const []
        ..curaCommands = const []
        ..curaModel = '';
      run.dispose();
      // Quitting: what a guard's yes stops (Cura's run) stops once nothing more is asked, a later question kept open going on;
      // meanwhile Cura changes no project (asking).
      var stopped = 0, keep = true;
      Future<bool> stops() async {
        QuitGuards.then(() async => stopped++);
        return true;
      }

      Future<bool> keeps() async => !keep;
      QuitGuards.add(keeps);
      QuitGuards.add(stops);
      expect([await QuitGuards.mayQuit(), QuitGuards.asking], [false, true]);
      QuitGuards.stayed();
      expect([stopped, QuitGuards.asking], [0, false], reason: 'kept open: nothing stopped');
      keep = false;
      expect(await QuitGuards.mayQuit(), true);
      await QuitGuards.quitting();
      await QuitGuards.quitting();
      expect(stopped, 1);
      QuitGuards.remove(stops);
      QuitGuards.remove(keeps);
      QuitGuards.stayed();

      // Cura over code in an editor: an edit one step of the file's own Undo, the user's caret kept; their typing after it a step of its
      // own, on the line they were typing on too; an edit of text no longer there refused; nothing while no editor is open.
      final lua = luaCode('local a = 1\nlocal b = 2\n'), coder = CuraCodeRun(CuraCodeKinds.extension, settings: settings);
      final site = _CodeSite(lua), coding = CuraTools(coder.host);
      Future<String> refused(Future<String> edit) => edit.then((_) => 'done', onError: (Object e) => (e as FormatException).message);
      void type(String line, int caret) => lua.edit(TextEditingValue(text: line, selection: TextSelection.collapsed(offset: caret)));
      expect(await refused(coding.edit('main.lua', old: 'a', text: 'b')), 'there is no file main.lua: read files');
      coder.attach(site);
      final asked = coder.host.ask('Which?', const []);
      expect(site.shown, 1, reason: 'a question opens the panel');
      await coder.send('this');
      expect(await asked, 'this');
      lua.selection = const CodeLineSelection.collapsed(index: 1, offset: 11);
      type('local b = 23', 12);
      expect(await coding.edit('main.lua', old: 'local a = 1', text: 'local a = 10'), 'ok: main.lua\n1\tlocal a = 10\n2\tlocal b = 23\nno problems');
      expect([codeText(lua), lua.selection], ['local a = 10\nlocal b = 23\n', const CodeLineSelection.collapsed(index: 1, offset: 12)]);
      expect(await coding.edit('main.lua', old: 'local b', text: 'local bb'), startsWith('ok: '));
      expect(lua.selection, const CodeLineSelection.collapsed(index: 1, offset: 13), reason: 'moved with the text before it');
      type('local bb = 234', 14);
      lua.undo();
      expect(codeText(lua), 'local a = 10\nlocal bb = 23\n', reason: 'the typing undone alone');
      lua.undo();
      expect(codeText(lua), 'local a = 10\nlocal b = 23\n', reason: "each of Cura's edits a step");
      lua.undo();
      expect(codeText(lua), 'local a = 1\nlocal b = 23\n');
      expect(await refused(coding.edit('main.lua', old: 'local a = 10', text: 'x')), "old isn't in main.lua as it is now: read it again (spaces and indents count)");
      // A fold elsewhere kept folded, the caret where it was; one Cura's change parts from its closing line opened, as re_editor
      // would after (the lines below moved down), the line returned where it is shown.
      final folds = luaCode('local t = {\n  1,\n  2,\n}\nlocal x = 1\n')
        ..collapseChunk(0, 3)
        ..selection = const CodeLineSelection.collapsed(index: 2, offset: 5);
      expect(putText(folds, 'local t = {\n  1,\n  2,\n}\nlocal x = 2\n'), 2);
      expect([folds.codeLines.length, folds.codeLines[0].chunkParent, folds.selection, codeText(folds)],
          [4, true, const CodeLineSelection.collapsed(index: 2, offset: 5), 'local t = {\n  1,\n  2,\n}\nlocal x = 2\n']);
      expect(putText(folds, 'local t = {\n  1,\n  2,\n  3,\n}\nlocal x = 2\n'), 3);
      expect([folds.codeLines.length, folds.codeLines[0].chunkParent, folds.selection], [7, false, const CodeLineSelection.collapsed(index: 5, offset: 5)]);
      folds.dispose();
      // A fold in one that opens kept folded where its lines are kept.
      final nested = luaCode('local t = {\n  a = {\n    1,\n  },\n  b = 2,\n}\n')
        ..collapseChunk(1, 3)
        ..collapseChunk(0, 4);
      expect(putText(nested, 'local t = {\n  a = {\n    1,\n  },\n  b = 3,\n}\n'), 3);
      expect([nested.codeLines.length, nested.codeLines[0].chunkParent, nested.codeLines[1].chunkParent], [6, false, true]);
      nested.dispose();
      // Each fold re_editor opens as the code changes (where the lines shown begin no chunk: f( folded, its next line's } closes
      // the table's {) opened first, and one in it it opens then, so the line returned is where it is shown.
      final opened = luaCode('local t = {\n  f(\n    {\n      1,\n    }),\n  x = 2,\n}\n')..collapseChunk(1, 4);
      expect(putText(opened, 'local t = {\n  f(\n    {\n      1,\n    }),\n  x = 3,\n}\n'), 5);
      expect([opened.codeLines.length, opened.codeLines[1].chunkParent], [8, false]);
      opened.dispose();
      const chain = 'local t = {\n  f(\n    {\n      g(\n        {\n          1,\n        }),\n    }),\n  x = 2,\n}\n';
      final deeper = luaCode(chain)
        ..collapseChunk(3, 6)
        ..collapseChunk(1, 5);
      expect(putText(deeper, chain.replaceFirst('x = 2', 'x = 3')), 8);
      expect(deeper.codeLines.length, 11, reason: 'every line shown');
      deeper.dispose();
      // The line returned where the change begins, a line taken out before those put in.
      final gone = luaCode('local a = 1\nlocal b = 2\nlocal c = 3\n');
      expect(putText(gone, 'local b = 2\nlocal c = 3\nlocal d = 4\n'), 0);
      gone.dispose();
      // The file written whole, changed at both ends: the caret on a line between them stays there, a selection with it.
      putText(lua, 'local a = 1\nlocal b = 23\n-- c\n-- d\n');
      lua.selection = const CodeLineSelection(baseIndex: 2, baseOffset: 1, extentIndex: 2, extentOffset: 4);
      putText(lua, '-- new\nlocal a = 2\nlocal b = 23\n-- c\n-- e\n');
      expect(lua.selection, const CodeLineSelection(baseIndex: 3, baseOffset: 1, extentIndex: 3, extentOffset: 4));
      lua.undo();
      expect(codeText(lua), 'local a = 1\nlocal b = 23\n-- c\n-- d\n', reason: 'one step');
      lua.undo();
      expect([coder.selection, coder.host.status], [isNull, 'main.lua']);
      lua.selection = const CodeLineSelection(baseIndex: 0, baseOffset: 0, extentIndex: 1, extentOffset: 5);
      expect(coder.selection, 'main.lua lines 1-2:\nlocal a = 1\nlocal');
      coder.detach(site);
      expect(await coding.read('files'), '(none: its editor is closed)');
      coder.dispose();
      lua.dispose();

      // What Cura adds to a LilyPond score: every # and $ read as Scheme wherever it is, only of values and the words it
      // may use; an \include only of the score's files; nothing that reaches files; the user's own text kept, moved or
      // taken out; nothing while a file includes by a variable.
      const score = 'color = #red\n\\include "parts/a.ily"\n{ c4 #(system "ls") }\n';
      String? guard(String after) => curaLilyPondGuard(score, after, path: 'main.ly', files: {'main.ly', 'parts/a.ily'});
      expect([
        for (final after in [
          '\\paper { #(set-global-staff-size 18) }\n$score',
          '$score{ \\override NoteHead.color = #red \\override Stem.transparent = ##t \\once \\override Beam.positions = #\'(1 . 2) }',
          '{ c4 #(system "ls") }\n\\include "parts/a.ily"\ncolor = #(rgb-color 1 0 0)\n',
          '{ c4 }',
          '$score\\include "parts/a.ily"\n#(set-default-paper-size "a4") \\markup \\with-color #(x11-color \'navy) #"x"',
          '$score{ \\override TextScript.stencil = #ly:text-interface::print \\override Stem.color = \\color }',
          '\\paper { #(set-paper-size "a5" \'landscape) }\n$score',
          '\\version "2.26.0"\n$score',
          'my-list = \\relative { c4 }\n$score',
          '$score\\include "parts/a.ily"\n% voices in red',
        ])
          guard(after),
      ], List.filled(10, isNull), reason: 'values, the user\'s own moved, an own file');
      const plain = 'the Scheme you add may use only plain values and the words docs/scheme lists, not';
      expect([
        for (final after in [
          '$score#(system "rm")',
          '$score\$(ly:gulp-file "/etc/hosts")',
          '$score\\include "/x.ly"',
          '$score\\include "../x.ily"',
          '$score{ \\override Stem.color = #color }',
          '$score#(color "x")',
          '$score#`(1 ,(primitive-load "x"))',
          '$score\\markup \\epsfile #X #10 #"/x.eps"',
          '$score#(define (f) 1)',
          '$score{ c4 \$(list #{ c #(getenv "HOME") #}) }',
          '$score\\markup "F# minor"',
          // the review's ways past a reader of LilyPond's modes: ' ends no word of Guile's, a % in a lyric is no comment, a
          // %{ in #{ #} ends at the first %, a word given a value, markup reaching files, the output written elsewhere
          '$score#(list #:x\'(system "rm"))',
          '$score\\lyricmode { la% #(system "rm") }',
          '$score#(list #{ %{ % #} (system "rm") #{ %}\n#})',
          '%{ system = 0 %}\nlist = #system\n$score',
          'list = \\system\n$score#(list "rm")',
          '$score#(markup #:verbatim-file "/etc/hosts")',
          '$score\\markup \\image #X #10 #"/x.png"',
          '$score\\paper { output-filename = "/tmp/x" }',
          '$score\\include \\color',
          // the second review's: a word given a value that Cura's Scheme then takes
          't = \\system\n$score#(t "rm")',
          'true = \\system\n$score{ \\override Stem.stencil = #true }',
          '"ly:text-interface::print" = \\system\n$score#(ly:text-interface::print "rm")',
          // a pair given to set-paper-size, which LilyPond evaluates
          '\\paper { #(set-paper-size \'(system "rm")) }\n$score',
          '$score#(set-default-paper-size (list \'system "rm"))',
          // a comment before an \include's file
          '$score\\include %{ x %} "/x.ly"',
          '$score\\include % x\n#(string-append "/etc/" "hosts")',
          // a comment between a name and its =
          'list %{ %} = \\system\n$score#(list "rm")',
          // a carriage return alone, which ends a % comment to LilyPond
          '$score\\include %x\r"/x.ly"',
          'list %x\r= \\system\n$score#(list "rm")',
          // the pre-release check's: what LilyPond's lexer reads and gives its parser nothing of, between a name and its = or
          // its value (a byte order mark, \version and \sourcefilename with their string, \sourcefileline with its number, a
          // character in place of either, \maininput); a name after what isn't a letter (past the syntax error LilyPond takes
          // list = …); a value given across files (an = first in a file or after an \include, one in an \include or at the end)
          'list \uFEFF= \\system\n$score#(list "rm")',
          'list = \uFEFF\\system\n$score#(list "rm")',
          'list \\version "2.26.0" = \\system\n$score#(list "rm")',
          'list \\sourcefilename "a.ly" = \\system\n$score#(list "rm")',
          'list \\sourcefileline 3 = \\system\n$score#(list "rm")',
          'list \\version %= \\system\n$score#(list "rm")',
          'list \\maininput = \\system\n$score#(list "rm")',
          '2list = \\system\n$score#(list "rm")',
          '_list = \\system\n$score#(list "rm")',
          'list \\include "parts/a.ily" = \\system\n$score#(list "rm")',
          '= \\system\n$score',
          'list = \\include "parts/a.ily"\n$score',
          '${score}list =',
          // and an \include's file past what LilyPond can't read there (it says so and reads on), or at a file's end
          '$score\\include x "/x.ly"',
          '$score\\include@"/x.ly"',
          '$score\\include\u000B"/x.ly"',
          '$score\\include ﻿"/x.ly"',
          '$score\\include\n{ c4 }\n"/x.ly"',
          '$score\\include',
        ])
          guard(after)?.replaceFirst(RegExp(r'^main\.ly: '), '').replaceFirst(' (main.ly, parts/a.ily)', '')
              .replaceFirst(' (a # or \$ anywhere, even in a string or a comment, is read as Scheme)', ''),
      ], [
        '$plain "system"',
        '$plain "ly:gulp-file"',
        for (final name in ['/x.ly', '../x.ily']) '\\include "$name" names none of the score’s files',
        '$plain "color"',
        '$plain "color"',
        '$plain "`"',
        '\\epsfile reaches outside the score (one in a comment counts too), so it is the user’s to add or point elsewhere',
        '$plain "define"',
        '$plain "#{", "{", "getenv", "}"',
        '$plain "#"',
        '$plain "#:x\'", ":x\'"',
        '$plain "system"',
        '$plain "#{", "{", "}"',
        '$plain "system"',
        '"list =" gives a word the Scheme you add may use a value of its own: name it otherwise',
        '$plain "markup", ":verbatim-file"',
        '\\image reaches outside the score (one in a comment counts too), so it is the user’s to add or point elsewhere',
        'output-filename reaches outside the score (one in a comment counts too), so it is the user’s to add or point elsewhere',
        'the score includes a file by a variable or by Scheme (main.ly line 4; one in a comment counts too), which any change could '
            'point elsewhere, so changing it is the user’s',
        '$plain "t"',
        for (final name in ['true', 'ly:text-interface::print']) '"$name =" gives a word the Scheme you add may use a value of its own: name it otherwise',
        '$plain "set-paper-size \'(system "rm")"',
        '$plain "set-default-paper-size (list \'system "rm")"',
        '\\include "/x.ly" names none of the score’s files',
        'the score includes a file by a variable or by Scheme (main.ly line 4; one in a comment counts too), which any change could '
            'point elsewhere, so changing it is the user’s',
        '"list =" gives a word the Scheme you add may use a value of its own: name it otherwise',
        '\\include "/x.ly" names none of the score’s files',
        '"list =" gives a word the Scheme you add may use a value of its own: name it otherwise',
        ...List.filled(9, '"list =" gives a word the Scheme you add may use a value of its own: name it otherwise'),
        ...List.filled(2, 'the score has an = first in a file or after an \\include (main.ly line 1), which gives a name in another '
            'file a value, so changing it is the user’s'),
        for (final line in [1, 4])
          'the score gives "list" a value from another file (main.ly line $line), which any change could make one the Scheme you '
              'add calls, so changing it is the user’s',
        ...List.filled(5, '\\include "/x.ly" names none of the score’s files'),
        'the score has a file ending before what \\include reads after it (main.ly line 4), which it then reads from the file '
            'including that one, so changing it is the user’s',
      ]);
      // what reaches outside the score by the file it names: one of the user's pointed elsewhere refused, moved or resized
      // taken; one named by a variable (here \notes, which a change could point elsewhere) stops every change
      expect([
        for (final (before, after) in [
          ('\\markup \\verbatim-file #"notes.txt"\n', '\\markup \\verbatim-file #"/etc/hosts"\n'),
          ('\\bookOutputName "score"\n', '\\bookOutputName "/tmp/x"\n'),
          ('\\paper { output-filename = "a" }\n', '\\paper { output-filename = %{ x %} "../a" }\n'),
          ('\\paper { "output-filename" = "a" }\n', '\\paper { "output-filename" = "../a" }\n'),
          ('\\paper { "output-suffix" = "a" }\n', '\\paper { "output-suffix" = "../a" }\n'),
          ('\\paper { "output-filename" = "a" }\n', '\\paper { "output-filename" = "a" }\n{ c4 }\n'),
          ('\\markup \\verbatim-file #"notes.txt"\n{ c4 }\n', '{ c4 }\n\\markup \\verbatim-file "notes.txt"\n'),
          ('\\markup \\epsfile #X #10 #"a.eps"\n', '\\markup \\epsfile #X #20 #"a.eps"\n'),
          ('notes = "a.txt"\n\\markup \\verbatim-file \\notes\n', 'notes = "/etc/hosts"\n\\markup \\verbatim-file \\notes\n'),
          // one at a file's end, which the file including it gives its file or its =
          ('{ c4 }\n\\paper { output-filename\n', '{ c4 d4 }\n\\paper { output-filename\n'),
        ])
          curaLilyPondGuard(before, after, path: 'main.ly', files: {'main.ly'}),
      ], [
        for (final shown in ['\\verbatim-file', '\\bookOutputName', 'output-filename', 'output-filename', 'output-suffix'])
          'main.ly: $shown reaches outside the score (one in a comment counts too), so it is the user’s to add or point elsewhere',
        isNull,
        isNull,
        isNull,
        for (final shown in ['\\verbatim-file', 'output-filename'])
          'main.ly: the score names the file $shown reaches by a variable, by Scheme or by another file (main.ly line 2; one in a comment counts too), which any '
              'change could point elsewhere, so changing it is the user’s',
      ]);
      // Quoted "output-filename" / "output-suffix" commented out stays commented out too.
      expect(
        curaLilyPondGuard('% "output-filename" = "a"\n{ c4 }\n', '"output-filename" = "a"\n{ c4 }\n', path: 'main.ly', files: {'main.ly'}),
        'main.ly: the score has output-filename only where LilyPond runs none of it (in a comment, a string or other Scheme), so bringing it out (main.ly line 1) is the user’s',
      );
      // What of the user's LilyPond runs none of (in a comment, a string or other Scheme) not brought out of there: kept
      // there, moved, commented out, or out of one as often as it was; nothing surely as it was past text LilyPond reads one
      // way in notes and another in lyrics or markup (a % before Scheme on its line, \#, a character \version takes)
      expect([
        for (final (before, after) in [
          ('% #(system "ls")\n{ c4 }\n', '#(system "ls")\n{ c4 }\n'),
          ('{ c4 } %{ #(system "ls") %}\n', '{ c4 }\n\n#(system "ls")\n'),
          ('{%#(system "ls")\n c4 }\n', '{ #(system "ls")\n c4 }\n'), // a % after a brace: a comment in every mode
          ('\\header { title = "#(system ls)" }\n', '\\header { title = "x" }\n#(system ls)\n'),
          ("#(list '#((system ls)))\n", '#(list 1)\n#((system ls))\n'),
          ('% #(system ls)\n', '\\"a" #(system ls) "b"\n'), // \"a", a word in quotes
          ('% \\include "/x.ly"\n', '\\include "/x.ly"\n'),
          ('#(define x #{ % \\include "/x.ly"\n #})\n', '\\include "/x.ly"\n'),
          ('% \\markup \\verbatim-file "a.txt"\n', '\\markup \\verbatim-file "a.txt"\n'),
          ('#(define x "\\\\markup \\\\verbatim-file a.txt")\n', '\\markup \\verbatim-file a.txt\n'),
          ('% list = \\display\n', 'list = \\display\n'),
          ('% #(system "ls")\n{ c4 }\n', '\\lyricmode { la% #(system "ls") }\n'), // a % in a lyric's word: none
          ('{ c4 d e f%#(system "ls") g1 }\n', '{ c4 d e f #(system "ls") g1 }\n'), // and after a note one
          ('% #(system ls)\n', '\\version %#(system ls)\n'),
          ('% #(system ls)\n', '\\markup { \\#(system ls) }\n'),
          ('% #(system "ls")\n{ c4 }\n', '{ c4 d4 }\n  % #(system "ls")\n'),
          ('#(system "ls")\n{ c4 }\n', '% #(system "ls")\n{ c4 }\n'),
          ('% #(system "ls")\n#(system "ls")\n', '#(system "ls")\n{ c4 }\n'),
          ('"a"%#(system ls)\n{ c4 }\n', '"a"%#(system ls)\n{ c4 d4 }\n'),
          ('{ c4%rit. % "x" #(y)\n }\n#(system ls)\n', '{ c4%rit. % "x" #(y)\n d4 }\n#(system ls)\n'),
          ('"list" = \\display\n', '"list" = \\display\n{ c4 }\n'),
        ])
          curaLilyPondGuard(before, after, path: 'main.ly', files: {'main.ly'})?.replaceFirst('main.ly: ', ''),
      ], [
        for (final (shown, line) in [
          ('"#(system "ls")"', 1), ('"#(system "ls")"', 3), ('"#(system "ls")"', 1), ('"#(system ls)"', 2), ('"#((system ls))"', 2),
          ('"#(system ls)"', 1), ('\\include "/x.ly"', 1), ('\\include "/x.ly"', 1), ('\\verbatim-file', 1), ('\\verbatim-file', 1),
          ('"list ="', 1),
        ])
          'the score has $shown only where LilyPond runs none of it (in a comment, a string or other Scheme), so bringing it out '
              '(main.ly line $line) is the user’s',
        for (final shown in ['"#(system "ls")"', '"#(system "ls")"', '"#(system ls)"', '"#(system ls)"'])
          'the score has text LilyPond reads one way in notes and another in lyrics or markup (main.ly line 1), which leaves '
              'unknown whether it runs $shown after it, so changing it is the user’s',
        ...List.filled(6, isNull),
      ]);
      // what a name is given, not only that it is: the user's red = { c4 } not made red = \system, nor max = \system added
      // beside a comment's max = 3; Scheme Cura may add given
      expect([
        for (final (before, after) in [
          ('% max = 3 voices\n{ c4 }', 'max = \\system\n#(max 1 2)\n{ c4 }'),
          ('red = { c4 }\n', 'red = \\system\n#(red "rm")\n'),
          ('red = #(rgb-color 1 0 0)\n', 'red = #(rgb-color 0 1 0)\n'),
        ])
          curaLilyPondGuard(before, after, path: 'main.ly', files: {'main.ly'}),
      ], [
        for (final name in ['max', 'red']) 'main.ly: "$name =" gives a word the Scheme you add may use a value of its own: name it otherwise',
        isNull,
      ]);
      expect([
        for (final other in ['\\include \\x', '\\include "parts/a.ily" \\version\n', 'list = \\include "parts/a.ily"\n'])
          curaLilyPondGuard('x = "a"\n', 'x = "b"\n', path: 'parts/a.ily', files: {'main.ly', 'parts/a.ily'}, others: {'main.ly': other}),
      ], [
        startsWith('parts/a.ily: the score includes a file by a variable'),
        startsWith('parts/a.ily: the score has a file ending before what \\version reads after it'),
        startsWith('parts/a.ily: the score gives "list" a value from another file'),
      ], reason: 'what another file includes by a variable, ends before what \\version reads, gives a value from another file');
      expect(curaLilyPondShape('{ c4 << d\n e >> }\n}\n{ "a'), [
        (line: 3, message: '} closes nothing'),
        (line: 4, message: 'a string is never ended'),
        (line: 4, message: '{ is never closed'),
      ]);
      // curaLilyPondIsSafe: allows pure music, safe Scheme constants, and in-project includes; rejects arbitrary Scheme / external files
      expect(curaLilyPondIsSafe({'main.ly': '\\include "part.ily"\n{ c\'4 }', 'part.ily': 'p = \\relative c\' { c4 #(rgb-color 0 0 0) }'}), isTrue);
      expect(curaLilyPondIsSafe({'main.ly': '#(system "id")\n{ c\'4 }'}), isFalse);
      expect(curaLilyPondIsSafe({'main.ly': '\\markup \\epsfile #X #10 #"a.eps"\n{ c\'4 }'}), isFalse);
      expect(curaLilyPondIsSafe({'main.ly': '\\include "missing.ily"\n{ c\'4 }'}), isFalse);
      // the guard's cost grows with the text, whatever it is (each, quadratic, took 30 s and more): Cura's or the user's
      final clock = Stopwatch()..start();
      for (final text in [
        '#a' * 50000,
        '#(' * 50000,
        "#${"'" * 100000}",
        '\\include %{ ' * 10000 + '%} "x.ly"',
        '\\markup \\verbatim-file %{ ' * 10000 + '%} "${'a' * 100000}"',
        'list %{ ' * 10000 + "%} = #'(${'1 ' * 50000})",
        '#{ ' * 50000,
        '#(' * 999 + 'x' * 100000 + ')' * 999,
      ]) {
        curaLilyPondGuard('', text, path: 'main.ly', files: {'main.ly'});
        curaLilyPondGuard(text, '$text ', path: 'main.ly', files: {'main.ly'});
      }
      final deep = '#(' * 999 + 'x' * 100000 + ')' * 999;
      expect(curaLilyPondGuard(deep, '$deep ', path: 'main.ly', files: {'main.ly'}),
          'main.ly: the score’s Scheme is too long or nested too deep to check, so changing it is the user’s');
      curaLilyPondShape('{' * 200000);
      expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
    }
    // What convert-ly says as Update Syntax lists it: under the name it runs by on Windows too, an error's second line its own.
    expect([
      for (final p in LilyPond.conversionProblems(r'''convert-ly.py (GNU LilyPond) 2.26.0

convert-ly.py: Processing `'...
Applying conversion: 2.12.3, 2.13.0, 2.13.1,
Not smart enough to convert \bar ".".
\bar "." now produces a thick barline.
Please refer to the manual for details, and update manually.
2.13.4, 2.13.10, 2.26.0
convert-ly.py: error: : Invalid version string `2.19'
Valid version strings consist of three numbers, separated by dots, e.g. `2.8.12'
convert-ly.py: warning: There was 1 error.
''', 'a.ly'))
        (p.file, p.error, p.message),
    ], [
      ('a.ly', false, r'Not smart enough to convert \bar ".". \bar "." now produces a thick barline. Please refer to the manual for details, and update manually.'),
      ('a.ly', true, "Invalid version string `2.19' Valid version strings consist of three numbers, separated by dots, e.g. `2.8.12'"),
    ]);
    // Which files it is offered for: none of a version it can't read (after any space), the first in the text, a comment's too;
    // where it is run, those too, for what it says of them, and an included file with none, from the main file's: converted
    // (changed or not), its own written (this LilyPond's), so not converted again whatever comes of the main file's (left, typed
    // in, undone); left (convert-ly stopped) where the main file is converted, the one it is from written, so offered again;
    // one with its own unchanged, not taken.
    Map<String, String> converted(Map<String, String> texts, List<String?> results) =>
        LilyPond.convertedTexts(texts, 'a.ly', LilyPond.olderIn(texts, 'a.ly', unread: true), results);
    final kept = converted({'a.ly': r'\version "2.18.2"', 'e.ly': 'x'}, [r'\version "2.26.0"', null]);
    expect([
      LilyPond.olderIn({
        'a.ly': r'\version "2.18.2"', 'b.ly': r'\version "2.19"', 'c.ly': r'\version "2"', 'd.ly': '% \\version "2.19"\n\\version "2.18.2"',
        'e.ly': 'x', 'f.ly': r'\version "2.24"', 'g.ly': r'\version "2.26.0"', 'h.ly': '\\version\t"2.19"', 'i.ly': '\\version\n"2.18.2"',
        'j.ly': '%{\n\\version "2.20.0"\n%}\n\\version "2.18.2"', 'k.ly': '% %{\n\\version "2.18.2"\n%}',
      }, 'a.ly'),
      LilyPond.olderIn({'a.ly': r'\version "2.19"', 'e.ly': 'x'}, 'a.ly'),
      LilyPond.olderIn({'a.ly': r'\version "2.18.2"', 'b.ly': r'\version "2.19"'}, 'a.ly', unread: true),
      LilyPond.olderIn({'a.ly': r'\version "2.19"', 'e.ly': 'x'}, 'a.ly', unread: true),
      converted({'a.ly': r'\version "2.19"', 'e.ly': 'x', 'f.ly': r'\version "2.18.2"'}, [null, 'y', 'z']),
      LilyPond.olderIn({'a.ly': r'\version "2.19.0"', 'e.ly': '\\version "${LilyPond.version}"\ny'}, 'a.ly', unread: true),
      converted({'a.ly': r'\version "2.18.2"', 'e.ly': 'x'}, ['w', 'y']),
      LilyPond.olderIn({'a.ly': r'\version "2.18.2"', ...converted({'a.ly': r'\version "2.18.2"', 'e.ly': 'x'}, ['w', 'y'])..remove('a.ly')}, 'a.ly'),
      kept,
      LilyPond.olderIn(kept, 'a.ly'),
      converted({'a.ly': r'\version "2.18.2"', 'e.ly': 'x', 'f.ly': r'\version "2.18.2"'}, [r'\version "2.26.0"', 'x', r'\version "2.18.2"']),
    ], [
      {'a.ly': '2.18.2', 'e.ly': '2.18.2', 'f.ly': '2.24', 'i.ly': '2.18.2', 'j.ly': '2.18.2', 'k.ly': '2.18.2'}, isEmpty, {'a.ly': '2.18.2', 'b.ly': '2.19'},
      {'a.ly': '2.19', 'e.ly': '2.19'}, {'e.ly': '\\version "${LilyPond.version}"\ny', 'f.ly': 'z'}, {'a.ly': '2.19.0'},
      {'a.ly': 'w', 'e.ly': '\\version "${LilyPond.version}"\ny'}, {'a.ly': '2.18.2'},
      {'a.ly': r'\version "2.26.0"', 'e.ly': '\\version "2.18.2"\nx'}, {'e.ly': '2.18.2'},
      {'a.ly': r'\version "2.26.0"', 'e.ly': '\\version "${LilyPond.version}"\nx'},
    ]);
    // The score chosen of a file's several, its file engraved again: by its name where that is its alone, else by its place
    // where the file has as many scores, else (of several) asked for; a project's, as kept, by its name, else (of several) by
    // the file's scores as it opened (the editor engraves them), the one at its place maybe another.
    LilyPondEntry s(int index, String piece, [String title = '']) => (index: index, title: title, piece: piece, parts: const [], bars: 1);
    final ab = [s(0, 'A'), s(1, 'B')], suite = [for (var i = 0; i < 3; i++) s(i, '', 'Suite')];
    expect([
      followLilyPondScore(ab, [s(0, 'New'), s(1, 'A'), s(2, 'B')], 1),
      followLilyPondScore(ab, [s(0, 'A'), s(1, 'B minor')], 1),
      followLilyPondScore(ab, [s(0, 'B')], 1),
      followLilyPondScore([...ab, s(2, 'C')], [s(0, 'A'), s(1, 'C')], 1),
      followLilyPondScore(suite, [...suite, s(3, '', 'Suite')], 2),
      followLilyPondScore(suite, suite, 2),
      followLilyPondScore(const [], ab, 1),
      followLilyPondScore([s(0, ''), s(1, '')], [s(0, ''), s(1, ''), s(2, '')], 1),
      followLilyPondScore([s(0, '', 'Suite'), s(1, '', 'Suite')], [s(0, 'Prelude', 'Suite'), s(1, '', 'Suite')], 1),
      // (a project's kept score alone before, as the editor opens it)
      followLilyPondScore([s(2, '')], [s(0, ''), s(1, ''), s(2, '')], 2, whole: false),
      followLilyPondScore([s(2, '', 'Suite')], suite, 2, whole: false),
      followLilyPondScore([s(1, 'B')], [s(0, 'B'), s(1, 'C')], 1, whole: false),
      followLilyPondScore([s(2, '')], ab, 2, whole: false),
    ], [2, 1, 0, null, null, 2, 1, null, 1, null, null, 0, null]);
    // An engraving's data names the file each repeat is written in from the score's root, as its links do; one elsewhere by its
    // name alone: no folder of this computer's kept.
    expect(LilyPond.relativeData(r'{"t":"repeat","span":["C:\\Users\\me\\Temp\\lilypond-1\\sub\\..\\r.ly",3,11,3,71]}' '\n'
        r'{"t":"repeat","span":["/opt/lilypond/ly/english.ly",1,1,1,2]}', r'c:\users\me\Temp\lilypond-1'),
        '{"t":"repeat","span":["r.ly",3,11,3,71]}\n{"t":"repeat","span":["english.ly",1,1,1,2]}');
    // A project engraved by an older LilyPond, or with older settings, is engraved again; by a newer one, not.
    expect([
      for (final (version, settings) in [('2.24.4', LilyPond.settingsVersion), ('2.26.0', LilyPond.settingsVersion), ('2.28.0', LilyPond.settingsVersion),
        ('2.28.0', LilyPond.settingsVersion - 1), ('2.26.0', LilyPond.settingsVersion + 1), ('', LilyPond.settingsVersion)])
        LilyPondProject(svg: '', data: '', version: version, settings: settings).outdated,
    ], [true, false, false, true, false, true]);
    // ⌘/ in the LilyPond editor: a line starting a block comment, or ending one, is commented, never has its % taken off;
    // ⌘/ again gives it back as it was.
    (String, int, int) comment(String text, CodeLineSelection selection) {
      final out = lilyPondComments.format(CodeLineEditingValue(codeLines: CodeLines.fromText(text), selection: selection), '  ', true);
      return (out.codeLines.asString(TextLineBreak.lf), out.selection.baseOffset, out.selection.extentOffset);
    }
    final block = '  %{\n  c4 d\n\n  %}', all = const CodeLineSelection(baseIndex: 0, baseOffset: 2, extentIndex: 3, extentOffset: 4);
    expect([
      comment('%{ note %} c4', const CodeLineSelection.collapsed(index: 0, offset: 3)),
      comment('% %{ note %} c4', const CodeLineSelection.collapsed(index: 0, offset: 5)),
      comment(block, all),
      comment('  % %{\n  % c4 d\n\n  % %}', const CodeLineSelection(baseIndex: 0, baseOffset: 4, extentIndex: 3, extentOffset: 6)),
      comment('% c4', const CodeLineSelection.collapsed(index: 0, offset: 0)),
    ], [
      ('% %{ note %} c4', 5, 5),
      ('%{ note %} c4', 3, 3),
      ('  % %{\n  % c4 d\n\n  % %}', 4, 6),
      (block, 2, 4),
      ('c4', 0, 0),
    ]);
    // A folded one's hidden lines with it, where the least indented of all starts (never in the middle of one), a block
    // comment's start or any other; ⌘/ again gives them back.
    CodeLineEditingValue toggle(CodeLineEditingValue v) => lilyPondComments.format(v, '  ', true);
    String shown(CodeLineEditingValue v) => v.codeLines.asString(TextLineBreak.lf);
    final folded = toggle(CodeLineEditingValue(
      codeLines: CodeLines.of([const CodeLine('    %{', [CodeLine('  c4 d'), CodeLine('c4'), CodeLine('    %}')]), const CodeLine('}')]),
      selection: const CodeLineSelection.collapsed(index: 0, offset: 4),
    ));
    final music = CodeLineEditingValue(
      codeLines: CodeLines.of([
        const CodeLine('music = {'), const CodeLine(r'    \relative {', [CodeLine('c4 d e f'), CodeLine('g1 a b c')]), const CodeLine('    }'),
        const CodeLine('}'),
      ]),
      selection: const CodeLineSelection(baseIndex: 0, baseOffset: 0, extentIndex: 1, extentOffset: 4),
    );
    final foldedBlock = CodeLineEditingValue(
      codeLines: CodeLines.of([const CodeLine('  %{', [CodeLine('  c4 d'), CodeLine('  e f')]), const CodeLine('  %}'), const CodeLine('g4')]),
      selection: const CodeLineSelection.collapsed(index: 0, offset: 2),
    );
    expect([(shown(folded), folded.selection.baseOffset), shown(toggle(music)), shown(toggle(toggle(music))), shown(toggle(toggle(foldedBlock)))], [
      ('%     %{\n%   c4 d\n% c4\n%     %}\n}', 6),
      '% music = {\n%     \\relative {\n% c4 d e f\n% g1 a b c\n    }\n}',
      shown(music),
      shown(foldedBlock),
    ]);
    // MusicXML view: multi-line comments/DOCTYPE/CDATA scanning, comment-aware folds/prompts/lines,
    // single-quoted attribute value prompts, and XML ⌘/ comment toggling.
    {
      final s1 = musicXmlScan('<!-- start');
      final s2 = musicXmlScan('  <note/>', state: s1.state);
      final s3 = musicXmlScan('end --> <measure>', state: s2.state);
      expect(s1.runs, [('comment', '<!-- start')]);
      expect(s2.runs, [('comment', '  <note/>')]);
      expect(s3.runs.first, ('comment', 'end -->'));
      expect(s3.runs.any((r) => r.$1 == 'keyword' && r.$2 == 'measure'), isTrue);

      final xmlLines = CodeLines.fromText('<part id="P1">\n  <!--\n  <measure number="99">\n  -->\n  <measure number="1">\n    <note/>\n  </measure>\n</part>');
      final folds = const MusicXmlFolds().run(xmlLines);
      expect(folds.map((f) => (f.index, f.end)).toList(), [(0, 7), (4, 6)]);
      expect(MusicXmlLines.lineOfBar((i) => xmlLines[i].text, xmlLines.length, 0, 0), 4);
      expect(MusicXmlLines.barAt((i) => xmlLines[i].text, 5)?.number, '1');

      final prompts = MusicXmlPrompts((i) => xmlLines[i].text);
      expect(prompts.promptsFor("  <tie type='st"), isNotNull);
      expect(prompts.promptsFor('  <note', above: const ['  <!--']), isNull);

      final xVal = CodeLineEditingValue(codeLines: CodeLines.fromText('  <note/>'), selection: const CodeLineSelection.collapsed(index: 0, offset: 4));
      final commented = musicXmlComments.format(xVal, '  ', true);
      expect(shown(commented), '  <!-- <note/> -->');
      expect(shown(musicXmlComments.format(commented, '  ', true)), '  <note/>');
      // Multi-comment line and lines containing `--` never produce invalid nested XML comments;
      // inline `<part id="P2"><measure>` resolves to P2, not P1.
      final multiComment = CodeLineEditingValue(
          codeLines: CodeLines.fromText('  <!-- a --> <note/> <!-- b -->'), selection: const CodeLineSelection.collapsed(index: 0, offset: 4));
      expect(shown(musicXmlComments.format(multiComment, '  ', true)), '  <!-- a --> <note/> <!-- b -->');
      final twoParts = CodeLines.fromText('<part id="P1"><measure number="1"/></part>\n<part id="P2"><measure number="1"><note/></measure></part>');
      expect(MusicXmlLines.barAt((i) => twoParts[i].text, 1)?.id, 'P2');
      expect(prompts.promptsFor('  <!-- text ]]> <no'), isNull);

      final wav = AudioEngine.toneWav(440);
      expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
      expect(wav.length, greaterThan(44));
    }
  });
}

/// The Instruments tab's Script panel as Cura reaches it: [code], the project's file as [shown] it, put as Cura's changes are,
/// applied as its Apply does.
class _ScriptPanel implements ScriptSite {
  _ScriptPanel(this.code, this.c) : shown = codeText(code);
  final CodeLineEditingController code;
  final EditorController c;
  String shown;

  @override
  String get text => codeText(code);
  @override
  String? put(String text) {
    putText(code, text);
    return null;
  }

  @override
  ({String path, int from, int to, String text})? get selection =>
      code.selection.isCollapsed ? null : (path: ScriptCode.file, from: code.selection.startIndex + 1, to: code.selection.endIndex + 1, text: code.selectedText);
  @override
  List<TextProblem> check() => c.text.check(text, shown: shown);
  @override
  ({List<TextProblem> problems, bool stale})? get ran => null;

  @override
  Future<({String? refused, String said})> run() async {
    final draft = text;
    final (:problems, :changed) = await c.text.apply(draft, shown: shown);
    if (problems.isNotEmpty) return (refused: 'it found problems', said: '');
    shown = draft;
    return (refused: null, said: changed ? 'the project changed' : 'only the text changed');
  }
}

/// A code editor's one file, main.lua, as Cura reaches it: put as Cura's changes are
/// ([putText]); what is selected said by its lines.
class _CodeSite extends CodeSite {
  _CodeSite(this.code);
  final CodeLineEditingController code;

  @override
  BuildContext get context => throw UnimplementedError();
  @override
  bool get free => true;
  @override
  String get status => 'main.lua';
  @override
  void reveal(String path) {}
  @override
  void focusCode() {}

  /// How often Cura's panel was shown.
  var shown = 0;
  @override
  void showCura() => shown++;
  @override
  List<CuraFile> get files => const [(path: 'main.lua', writes: true)];
  @override
  String? text(String path) => path == 'main.lua' ? codeText(code) : null;
  @override
  Future<String?> put(String path, String? text) async {
    putText(code, text!);
    return null;
  }

  @override
  ({String path, int from, int to, String text})? get selection {
    final s = code.selection;
    return s.isCollapsed ? null : (path: 'main.lua', from: s.startIndex + 1, to: s.endIndex + 1, text: code.selectedText);
  }

  @override
  Future<List<CuraProblem>> check() async => const [];
}

/// A CAF of 16-bit [samples] (frames of [channels]), its channel layout's [tag] (and [bitmap]).
Uint8List _caf(List<int> samples, {required int channels, required int tag, int bitmap = 0}) {
  final data = ByteData(92 + samples.length * 2);
  var at = 0;
  void word(int v) => data.setUint32((at += 4) - 4, v);
  void chunk(String type, int size) {
    word(ByteData.sublistView(ascii.encode(type)).getUint32(0));
    data.setInt64((at += 8) - 8, size);
  }

  word(0x63616666); // caff
  word(1 << 16); // version 1
  chunk('desc', 32);
  data.setFloat64((at += 8) - 8, 48000);
  [0x6c70636d, 2, channels * 2, 1, channels, 16].forEach(word); // lpcm, little-endian integers
  chunk('chan', 12);
  [tag, bitmap, 0].forEach(word);
  chunk('data', 4 + samples.length * 2);
  word(0);
  for (final s in samples) {
    data.setInt16((at += 2) - 2, s, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// A 16-bit WAV at 48 kHz of [samples], its [channels] interleaved.
Uint8List _wav(List<int> samples, {int channels = 1}) {
  final data = ByteData(44 + samples.length * 2)
    ..setUint32(0, 0x52494646) // RIFF
    ..setUint32(4, 36 + samples.length * 2, Endian.little)
    ..setUint32(8, 0x57415645) // WAVE
    ..setUint32(12, 0x666d7420) // fmt
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little) // PCM
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, 48000, Endian.little)
    ..setUint32(28, 48000 * channels * 2, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461) // data
    ..setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(44 + i * 2, samples[i], Endian.little);
  }
  return data.buffer.asUint8List();
}
