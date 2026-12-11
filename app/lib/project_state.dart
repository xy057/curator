import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:score_engine/score_engine.dart';

import 'image_patch.dart';

/// An instrument's name as the user set it: the full name and the short one.
typedef PartName = ({String name, String abbreviation});

/// How the editor was left: restored when the project opens, but not an edit.
@immutable
class ViewState {
  const ViewState({this.staffSpace, this.grid, this.snapTapsToOnsets, this.time});

  /// Null: not saved, keep the editor's own.
  final double? staffSpace;
  final SyncGrid? grid;
  final bool? snapTapsToOnsets;
  final double? time;
}

/// [EditState.copyWith]'s "not given", told apart from null.
const _kept = Object();

/// The edits a project saves (everything but its image files and the view), at one moment:
/// what Undo steps through, and the heart of [ProjectState].
@immutable
class EditState {
  const EditState({
    this.lanes,
    this.transition,
    this.scrollFollow,
    this.motion,
    this.typography,
    this.anchors = const [],
    this.leadIn = 0,
    this.midi,
    this.takes = const [],
    this.stems = const [],
    this.focus,
    this.crossfade,
    this.partNames = const {},
    this.textEdits = const {},
    this.condensed = const {},
    this.pairs = const [],
    this.partOrder = const [],
    this.sections = const {},
    this.spacing = const {},
    this.split = const {},
    this.groupSections = false,
    this.barNumbers = true,
    this.firstBar,
    this.playheadColor,
    this.colorNames = false,
    this.nameColors = const {},
    this.nameGroups = const [],
    this.nameGroupOf = const {},
    this.captionFont,
    this.fonts = ScoreFonts.standard,
    this.embedFont = true,
    this.engraving = const EngravingOptions(),
    this.extensions = const {},
    this.extensionData = const {},
    this.textDynamics,
    this.rehearsalInRow,
    this.centeredLyrics,
    this.dynamicsBetween,
    this.spacers = const [],
    this.gaps = const [],
    this.playerMap,
    this.automation,
    this.midiLook = const MidiLook(),
  });

  /// When each instrument is shown, with each region's own properties; null when the project
  /// has none saved (they are then filled from where each part plays). Never null in Undo.
  final Map<String, List<Region>>? lanes;

  /// Seconds for a staff to enter or leave where its region doesn't set its own; null: the
  /// default for new projects. Never null in Undo.
  final double? transition;

  /// How closely the scroll follows the notes, 0–1 (see [ScrollMap.follow]); null: the app's
  /// default (Save as default).
  final double? scrollFollow;

  /// How the score moves (Project Settings ▸ Animation, [CuratedScene.motion]); null: the app's
  /// default (Save as default).
  final ScoreMotion? motion;

  /// How the score's texts look (Project Settings ▸ Typography; the engraved ones in the
  /// engraving, the rest in [CuratedScene.typography]); null: the app's default (Save as default).
  final ScoreTypography? typography;

  /// The tempo track: where the score is pinned to the recording (warps among them), and the
  /// start before any anchor.
  final List<SyncAnchor> anchors;
  final double leadIn;

  /// The MIDI tempo map the sync follows instead of [anchors] (which are kept for when it
  /// goes), its start at [leadIn]; null: the anchors.
  final MidiTempoMap? midi;

  /// Every recording of the score, a lane each in the Audio tab, top to bottom; the sync above
  /// is the one [focus]'s (its own fields here left blank), each other's is its own. Adding and
  /// removing recordings, and the focus moving, are no Undo steps: they change every state Undo
  /// keeps alike. Their lanes are edits.
  final List<Take> takes;

  /// One instrument or group alone each, from the tracks of a DAW (Attacca), kept for
  /// soloing ([Stem]). Their files are the project's (`media/stems/`).
  final List<Stem> stems;

  /// The [Take.id] whose sync is the state's own (the one picked, or picked last); null when
  /// there is no recording.
  final String? focus;

  /// Seconds one recording fades into the next where a region doesn't set its own; null: the
  /// default ([defaultCrossfade]).
  final double? crossfade;

  /// How long a recording fades into the next, unless the project says otherwise.
  static const defaultCrossfade = 0.3;

  /// Instrument names set by the user, by part id.
  final Map<String, PartName> partNames;

  /// Score texts changed by the user: text id → new text ('' removes it).
  final Map<String, String> textEdits;

  /// The pairs of players that share a staff while both are shown (CondensedGroup ids).
  final Set<String> condensed;

  /// Pairs of players the user made (Flute 1 + Oboe 1), besides the score's own; a player in
  /// one leaves the built-in pair (see [CondensingOptions.pairs]).
  final List<PlayerPair> pairs;

  /// The instruments top to bottom (part ids), when the user moved some; empty: the score's
  /// order. Parts it lacks follow in score order.
  final List<String> partOrder;

  /// The section the user put some instruments in (Project Settings ▸ Sections), by part id:
  /// a family's name (with that family) or one of the user's (`bracket-2`); null: none,
  /// standing alone. Others are in their own ([ScorePart.section]).
  final Map<String, String?> sections;

  /// Room the user added above and below some instruments (negative: took away), staff spaces,
  /// by part id ([CuratedScene.instrumentSpacing]); around a staff of one whose lane is split,
  /// by that staff's lane ([Curation.staffLaneId]).
  final Map<String, ({double above, double below})> spacing;

  /// The instruments on several staves whose lane is split into one a staff ([Curation.split]),
  /// by part id. What is shown is still [lanes]' (their regions leaving out staves).
  final Set<String> split;

  /// The most room, staff spaces, an instrument may be given or have taken away ([spacing]).
  static const maxSpacing = 40.0;

  /// Whether the score groups its instruments in sections, as printed ([CuratedScene.sections]).
  final bool groupSections;

  /// Whether every bar's number is shown above the staves, with the tempo marks at the left
  /// ([CuratedScene.barNumbers]); on for a new project.
  final bool barNumbers;

  /// The number the first bar counts as (Project Settings ▸ Display ▸ First bar number): the
  /// first of the score's printed numbers ([CuratedScene.firstBar]) and where the ruler, Go to
  /// and every bar typed count from ([BeatGrid.firstBar]); null: the score's own numbers, and
  /// a count from 1.
  final int? firstBar;

  /// The most [firstBar] may be.
  static const maxFirstBar = 99999;

  /// The playback line's colour (Project Settings ▸ Instruments); null: the score's own blue ([RenderStyle.pointer]).
  final Color? playheadColor;

  /// Whether the instruments are named in their family's colour (Project Settings ▸
  /// Instruments, [CuratedScene.nameColors]).
  final bool colorNames;

  /// The colours the user gave some families' groups; the others are [defaultNameColors]'.
  final Map<InstrumentFamily, Color> nameColors;

  /// Groups of the user's own, besides the families' (which can't be removed).
  final List<NameGroup> nameGroups;

  /// The group the user put some instruments in, by part id: a family's name or a
  /// [NameGroup.id]; null: none, named in the ink. Others are in their family's.
  final Map<String, String?> nameGroupOf;




  /// Vertical spacers (Attach Image): staves of nothing, each an instrument of its own, in the
  /// order they were added.
  final List<VerticalSpacer> spacers;

  /// Horizontal spacers (Attach Image): blanks between beats, in the score's order.
  final List<HorizontalSpacer> gaps;

  /// Where the players sit, and what each plays (View ▸ Show Player Map); null: none made yet.
  final PlayerMap? playerMap;

  /// What changes over the performance (the Video tab's lanes: the view a frame shows); null:
  /// nothing does.
  final Automation? automation;

  /// The font captions are drawn in (a text font family); null: the app's (Settings).
  final String? captionFont;

  /// The music and text fonts the score is engraved in. A music font the user added travels
  /// with the project (`fonts/<name>.font` and its SMuFL metadata, `fonts/<name>.json`).
  final ScoreFonts fonts;

  /// Whether an added music font travels with the project; false: only its name is saved, and
  /// it is looked for among the fonts installed where the project opens.
  final bool embedFont;

  /// The engraving options this project sets over the app's (Project Settings ▸ Engraving).
  final EngravingOptions engraving;

  /// The extensions this project turned on or off (Project Settings ▸ Extensions), by
  /// [CuratorExtension.id]; one left out follows the app's.
  final Map<String, bool> extensions;

  /// What each extension run from a package ([ExtensionPackage]) keeps in the project, by its
  /// id: JSON (maps, lists, text, numbers), never changed in place. One whose extension is
  /// off, or isn't here, stays as it is.
  final Map<String, Object?> extensionData;

  /// Whether dynamics written as text are engraved as dynamics (Project Settings ▸ Flags,
  /// [TextDynamics]); null: the app's (Save as default).
  final bool? textDynamics;

  /// Whether, while [barNumbers] are shown, the rehearsal marks show at their bars in that row,
  /// out of the music (Project Settings ▸ Flags, [CuratedScene.rehearsalInRow]); null: the app's.
  final bool? rehearsalInRow;

  /// Whether each syllable is centred under its notehead, but one an extender follows (Project
  /// Settings ▸ Flags, [EngraveRequest.centeredLyrics]); null: the app's.
  final bool? centeredLyrics;

  /// Whether a dynamic, hairpin or text between two staves of one part (a piano's, an organ's)
  /// is centred between them (Project Settings ▸ Flags, [EngraveRequest.dynamicsBetween]); null:
  /// the app's.
  final bool? dynamicsBetween;

  /// How a MIDI project's rows are drawn (the MIDI menu's, [MidiLook]); any other project
  /// keeps the standard one, unused.
  final MidiLook midiLook;

  @override
  bool operator ==(Object other) =>
      other is EditState &&
      midiLook == other.midiLook &&
      transition == other.transition &&
      scrollFollow == other.scrollFollow &&
      motion == other.motion &&
      typography == other.typography &&
      leadIn == other.leadIn &&
      midi == other.midi &&
      focus == other.focus &&
      crossfade == other.crossfade &&
      listEquals(takes, other.takes) &&
      listEquals(stems, other.stems) &&
      switch ((lanes, other.lanes)) {
        (final a?, final b?) => Curation.sameLanes(a, b),
        (final a, final b) => a == b,
      } &&
      listEquals(anchors, other.anchors) &&
      mapEquals(partNames, other.partNames) &&
      mapEquals(textEdits, other.textEdits) &&
      setEquals(condensed, other.condensed) &&
      listEquals(pairs, other.pairs) &&
      listEquals(partOrder, other.partOrder) &&
      mapEquals(sections, other.sections) &&
      mapEquals(spacing, other.spacing) &&
      setEquals(split, other.split) &&
      groupSections == other.groupSections &&
      barNumbers == other.barNumbers &&
      firstBar == other.firstBar &&
      playheadColor == other.playheadColor &&
      colorNames == other.colorNames &&
      mapEquals(nameColors, other.nameColors) &&
      listEquals(nameGroups, other.nameGroups) &&
      mapEquals(nameGroupOf, other.nameGroupOf) &&
      captionFont == other.captionFont &&
      fonts == other.fonts &&
      embedFont == other.embedFont &&
      engraving == other.engraving &&
      mapEquals(extensions, other.extensions) &&
      (identical(extensionData, other.extensionData) || LuaJson.same(extensionData, other.extensionData)) &&
      textDynamics == other.textDynamics &&
      rehearsalInRow == other.rehearsalInRow &&
      centeredLyrics == other.centeredLyrics &&
      dynamicsBetween == other.dynamicsBetween &&
      listEquals(spacers, other.spacers) &&
      listEquals(gaps, other.gaps) &&
      playerMap == other.playerMap &&
      automation == other.automation;

  @override
  int get hashCode => Object.hash(transition, leadIn, lanes?.length, anchors.length, partNames.length, textEdits.length);

  /// This state with the fields given instead of its own. A field that may be null is
  /// cleared by passing null ([lanes], [transition], [scrollFollow], [motion], [typography], [midi], [captionFont], [playheadColor], [firstBar],
  /// [textDynamics], [rehearsalInRow], [centeredLyrics], [dynamicsBetween]); left
  /// out, it stays.
  EditState copyWith({
    Object? lanes = _kept,
    Object? transition = _kept,
    Object? scrollFollow = _kept,
    Object? motion = _kept,
    Object? typography = _kept,
    List<SyncAnchor>? anchors,
    double? leadIn,
    Object? midi = _kept,
    List<Take>? takes,
    List<Stem>? stems,
    Object? focus = _kept,
    Object? crossfade = _kept,
    Map<String, PartName>? partNames,
    Map<String, String>? textEdits,
    Set<String>? condensed,
    List<PlayerPair>? pairs,
    List<String>? partOrder,
    Map<String, String?>? sections,
    Map<String, ({double above, double below})>? spacing,
    Set<String>? split,
    bool? groupSections,
    bool? barNumbers,
    Object? firstBar = _kept,
    Object? playheadColor = _kept,
    bool? colorNames,
    Map<InstrumentFamily, Color>? nameColors,
    List<NameGroup>? nameGroups,
    Map<String, String?>? nameGroupOf,
    Object? captionFont = _kept,
    ScoreFonts? fonts,
    bool? embedFont,
    EngravingOptions? engraving,
    Map<String, bool>? extensions,
    Map<String, Object?>? extensionData,
    Object? textDynamics = _kept,
    Object? rehearsalInRow = _kept,
    Object? centeredLyrics = _kept,
    Object? dynamicsBetween = _kept,
    List<VerticalSpacer>? spacers,
    List<HorizontalSpacer>? gaps,
    Object? playerMap = _kept,
    Object? automation = _kept,
    MidiLook? midiLook,
  }) =>
      EditState(
        lanes: identical(lanes, _kept) ? this.lanes : lanes as Map<String, List<Region>>?,
        transition: identical(transition, _kept) ? this.transition : transition as double?,
        scrollFollow: identical(scrollFollow, _kept) ? this.scrollFollow : scrollFollow as double?,
        motion: identical(motion, _kept) ? this.motion : motion as ScoreMotion?,
        typography: identical(typography, _kept) ? this.typography : typography as ScoreTypography?,
        anchors: anchors ?? this.anchors,
        leadIn: leadIn ?? this.leadIn,
        midi: identical(midi, _kept) ? this.midi : midi as MidiTempoMap?,
        takes: takes ?? this.takes,
        stems: stems ?? this.stems,
        focus: identical(focus, _kept) ? this.focus : focus as String?,
        crossfade: identical(crossfade, _kept) ? this.crossfade : crossfade as double?,
        partNames: partNames ?? this.partNames,
        textEdits: textEdits ?? this.textEdits,
        condensed: condensed ?? this.condensed,
        pairs: pairs ?? this.pairs,
        partOrder: partOrder ?? this.partOrder,
        sections: sections ?? this.sections,
        spacing: spacing ?? this.spacing,
        split: split ?? this.split,
        groupSections: groupSections ?? this.groupSections,
        barNumbers: barNumbers ?? this.barNumbers,
        firstBar: identical(firstBar, _kept) ? this.firstBar : firstBar as int?,
        playheadColor: identical(playheadColor, _kept) ? this.playheadColor : playheadColor as Color?,
        colorNames: colorNames ?? this.colorNames,
        nameColors: nameColors ?? this.nameColors,
        nameGroups: nameGroups ?? this.nameGroups,
        nameGroupOf: nameGroupOf ?? this.nameGroupOf,
        captionFont: identical(captionFont, _kept) ? this.captionFont : captionFont as String?,
        fonts: fonts ?? this.fonts,
        embedFont: embedFont ?? this.embedFont,
        engraving: engraving ?? this.engraving,
        extensions: extensions ?? this.extensions,
        extensionData: extensionData ?? this.extensionData,
        textDynamics: identical(textDynamics, _kept) ? this.textDynamics : textDynamics as bool?,
        rehearsalInRow: identical(rehearsalInRow, _kept) ? this.rehearsalInRow : rehearsalInRow as bool?,
        centeredLyrics: identical(centeredLyrics, _kept) ? this.centeredLyrics : centeredLyrics as bool?,
        dynamicsBetween: identical(dynamicsBetween, _kept) ? this.dynamicsBetween : dynamicsBetween as bool?,
        spacers: spacers ?? this.spacers,
        gaps: gaps ?? this.gaps,
        playerMap: identical(playerMap, _kept) ? this.playerMap : playerMap as PlayerMap?,
        automation: identical(automation, _kept) ? this.automation : automation as Automation?,
        midiLook: midiLook ?? this.midiLook,
      );

  /// The take [id]; null when there is none.
  Take? take(String id) => takes.where((t) => t.id == id).firstOrNull;

  /// The take whose recording Attacca took from a DAW, if any: one at most, for now.
  Take? get attaccaTake => takes.where((t) => t.daw != null).firstOrNull;

  /// This state with [id]'s sync its own: the sync until now goes into its take ([focus]'s), and
  /// [id]'s comes out of its own. As it is when [id] has it already, or isn't a take.
  EditState focusing(String id) {
    final to = take(id);
    if (to == null || id == focus) return this;
    return copyWith(
      takes: [
        for (final t in takes)
          if (t.id == focus)
            t.copyWith(anchors: anchors, leadIn: leadIn, midi: midi)
          else if (t.id == id)
            t.copyWith(anchors: const [], leadIn: 0, midi: null)
          else
            t,
      ],
      focus: id,
      anchors: to.anchors,
      leadIn: to.leadIn,
      midi: to.midi,
    );
  }

  /// This state with [take] added below the others (the focus, if it is the first).
  EditState adding(Take take) => copyWith(takes: [...takes, take], focus: focus ?? take.id);

  /// This state without the take [id]; the focus leaves its sync to the state as it is.
  EditState removing(String id) => copyWith(
        takes: [for (final t in takes) if (t.id != id) t],
        focus: focus == id ? null : focus,
      );

  /// This state with take [id]'s lane [regions], and the stretches they cover taken out of every
  /// other take's lane: one recording is heard at a time.
  EditState withTakeRegions(String id, List<Region> regions) => copyWith(takes: [
        for (final t in takes)
          if (t.id == id) t.copyWith(regions: regions) else t.copyWith(regions: Take.without(t.regions, regions)),
      ]);
}

/// One recording of the score ([EditState.takes]): its name, the lane of regions where it is
/// heard, and its sync, how the score lines up with it (blank while it is the focus: the
/// state's own sync is its).
@immutable
class Take {
  const Take(this.id, this.label, {this.regions = const [], this.anchors = const [], this.leadIn = 0, this.midi, this.daw});

  /// `take-1`, `take-2`…, the same as long as the project keeps it.
  final String id;

  /// What its lane is called (the file's name at first: "Karajan 1963").
  final String label;

  /// Where it is heard (score quarters, in every pass), its edges faded across over their
  /// transitions ([TakeSplice]). Never overlapping another take's.
  final List<Region> regions;
  final List<SyncAnchor> anchors;
  final double leadIn;
  final MidiTempoMap? midi;

  /// Where its recording came from when Attacca wrote it out of a DAW (Connect Attacca…), else null:
  /// a project has one such take at most ([EditState.attaccaTake]).
  final TakeDaw? daw;

  Take copyWith({String? label, List<Region>? regions, List<SyncAnchor>? anchors, double? leadIn, Object? midi = _kept, Object? daw = _kept}) => Take(
        id,
        label ?? this.label,
        regions: regions ?? this.regions,
        anchors: anchors ?? this.anchors,
        leadIn: leadIn ?? this.leadIn,
        midi: identical(midi, _kept) ? this.midi : midi as MidiTempoMap?,
        daw: identical(daw, _kept) ? this.daw : daw as TakeDaw?,
      );

  /// [regions] with the stretches [cut] covers taken out (cut back, split).
  static List<Region> without(List<Region> regions, List<Region> cut) {
    var left = regions;
    for (final c in cut) {
      left = [
        for (final r in left)
          if (!(r.start < c.end && c.start < r.end))
            r
          else ...[
            if (r.start < c.start - 1e-9) r.withBounds(r.start, c.start),
            if (c.end < r.end - 1e-9) r.withBounds(c.end, r.end),
          ],
      ];
    }
    return left;
  }

  @override
  bool operator ==(Object other) =>
      other is Take &&
      other.id == id &&
      other.label == label &&
      other.leadIn == leadIn &&
      other.midi == midi &&
      other.daw == daw &&
      listEquals(other.regions, regions) &&
      listEquals(other.anchors, anchors);

  @override
  int get hashCode => Object.hash(id, label, leadIn, regions.length, anchors.length);
}

/// A take's recording as Attacca took it from a DAW: the DAW's name ([host], "Cubase"), the
/// recording's id there ([source], the same each time the song is opened) and its name.
typedef TakeDaw = ({String host, String source, String name});

/// A stem: what one track of a DAW plays (an instrument or a group of them), on its own, in
/// time with a take's recording ([take]: its first sample at [offset] seconds in it), so it can
/// be heard alone or brought forward. [part] is the score's part it is, when known.
@immutable
class Stem {
  const Stem(this.id, this.name, {this.color, this.take, this.offset = 0, this.part});

  /// `stem-1`, `stem-2`…, the same as long as the project keeps it.
  final String id;

  /// The track's name in the DAW ("Violins I").
  final String name;

  /// The track's colour in the DAW, 0xAARRGGBB; null: none.
  final int? color;

  /// The take whose recording it lines up with; null: none (it was captured without one).
  final String? take;
  final double offset;

  /// The part of the score it plays ([ScorePart.id]); null: not known.
  final String? part;

  Stem copyWith({String? name, Object? part = _kept}) =>
      Stem(id, name ?? this.name, color: color, take: take, offset: offset, part: identical(part, _kept) ? this.part : part as String?);

  /// `stem-1`, `stem-2`…: safe in a file's name.
  static bool isId(String id) => RegExp(r'^stem-[1-9][0-9]{0,5}$').hasMatch(id);

  @override
  bool operator ==(Object other) =>
      other is Stem && other.id == id && other.name == name && other.color == color && other.take == take && other.offset == offset && other.part == part;

  @override
  int get hashCode => Object.hash(id, name, color, take, offset, part);
}

/// The colour each family's names take (Project Settings ▸ Instruments) until the user gives it
/// another: mid tones, read on white paper and on dark. Other instruments keep the ink.
const defaultNameColors = <InstrumentFamily, Color>{
  InstrumentFamily.woodwinds: Color(0xFF3B7DD8), // blue
  InstrumentFamily.brass: Color(0xFFD4A20C), // yellow
  InstrumentFamily.percussion: Color(0xFFC8553D), // red
  InstrumentFamily.keyboards: Color(0xFF8E5CC4), // violet
  InstrumentFamily.voices: Color(0xFF3F9A5A), // green
  InstrumentFamily.strings: Color(0xFFA86B3C), // wood
};

/// A group of instruments the user made (Project Settings ▸ Instruments): their names are
/// drawn in its colour.
@immutable
class NameGroup {
  const NameGroup(this.id, this.name, this.color);

  /// `group-1`, `group-2`…: never a family's name.
  final String id;
  final String name;
  final Color color;

  NameGroup copyWith({String? name, Color? color}) => NameGroup(id, name ?? this.name, color ?? this.color);

  @override
  bool operator ==(Object other) => other is NameGroup && other.id == id && other.name == name && other.color == color;

  @override
  int get hashCode => Object.hash(id, name, color);
}

/// A group as Project Settings ▸ Instruments shows it: a family's ([family] set; it can't be
/// removed) or the user's ([NameGroup]).
typedef NameGroupInfo = ({String id, String name, Color color, InstrumentFamily? family});

/// What a project was made from, kept in its manifest (`kind`): a MusicXML score's, a PDF's
/// ([ProjectState.pdf]: no notes, so Find Phrase and auto-curation are off for it), a
/// LilyPond score's ([ProjectState.lilypond]: drawn as LilyPond engraved it), or a MIDI file's
/// (its source score is the file: drawn as rows of its notes, the MIDI view, not as notation).
enum ProjectKind { score, pdf, lilypond, midi }

/// A LilyPond score's own ([ProjectKind.lilypond]; its main file is the project's score): the
/// files it includes, and LilyPond's engraving of it ([svg], with the [data] Curator's settings
/// write beside it), so the project opens without LilyPond.
///
/// The files are kept by their path under the score's root: its main file's folder, or one
/// above it that an include reaches ([folder]: where the main file is under it).
@immutable
class LilyPondProject {
  const LilyPondProject(
      {this.folder = '', this.files = const {}, required this.svg, required this.data, required this.version, this.settings = 1, this.cache});

  /// Where the main file is under the root, `/` between folders; empty: the root itself.
  final String folder;

  /// The files the score includes, by their path under the root (`parts/flute.ily`).
  final Map<String, Uint8List> files;

  /// LilyPond's drawing of the score, and what it is ([LilyPondScore.read]).
  final String svg, data;

  /// Optional pre-parsed binary cache ([LilyPondScore.toBytes]) stored beside the SVG/data so
  /// reopening large scores skips XML/JSONL parsing; older files omit it and fall back to [svg]/[data].
  final Uint8List? cache;

  /// Returns a copy with [cache] attached.
  LilyPondProject withCache(Uint8List? cache) =>
      LilyPondProject(folder: folder, files: files, svg: svg, data: data, version: version, settings: settings, cache: cache);

  /// The version of LilyPond that engraved it, and of Curator's settings it was engraved with.
  final String version;
  final int settings;

  /// The most the files a score includes may come to, together; and how many there may be.
  static const maxIncluded = 64 << 20, maxFiles = 256;

  /// The most its drawing, or the data beside it, may come to.
  static const maxEngraving = 256 << 20;

  /// Whether [path] can be a file's (or a folder's) under the root: folders and a name, `/`
  /// between them, none of them `.` or `..`, nothing that leaves the root or names a drive.
  static bool isPath(String path) =>
      path.isNotEmpty &&
      path.length <= 1024 &&
      !path.contains(RegExp(r'[\\:\x00-\x1f]')) &&
      path.split('/').every((s) => s.isNotEmpty && s != '.' && s != '..');
}

/// Everything a project stores besides the score and the recording: the edits, the image files
/// they show, and the view. Saved as modules ([ProjectModules]: each a `module` of the project's
/// file in CuraScript, docs/project-format.md), each checked field by field as it is read.
@immutable
class ProjectState {
  const ProjectState(
      {this.edits = const EditState(),
      this.images = const {},
      this.view = const ViewState(),
      this.foreign = const {},
      this.packages = const {},
      this.dataVersions = const {},
      this.script = '',
      this.text,
      this.pdf,
      this.lilypond,
      ProjectKind? kind})
      : kind = kind ?? (pdf != null ? ProjectKind.pdf : lilypond != null ? ProjectKind.lilypond : ProjectKind.score);

  final EditState edits;

  /// What the project was made from; unsaid (a project older than it), what its score is.
  final ProjectKind kind;

  /// A PDF score's layout: what its pages hold, where ([PdfScoreLayout]). The source score is
  /// then that PDF; null for MusicXML.
  final PdfScoreLayout? pdf;

  /// A LilyPond score's files and engraving ([LilyPondProject]). The source score is then its
  /// main file; null for any other.
  final LilyPondProject? lilypond;

  /// The image files the extensions' pictures show (Attach Image's), by [PatchImage.id]. Not in the JSON: the
  /// project file keeps each as `images/<id>`.
  final Map<String, PatchImage> images;

  final ViewState view;

  /// Modules this build can't read that the project says may go unread (a newer version's),
  /// by id: kept as they came, so saving here doesn't lose them.
  final Map<String, ForeignModule> foreign;

  /// The extensions the project carries (those that aren't Curator's own), by id: each a
  /// `.cpe` kept in the file, so the project opens the same anywhere.
  final Map<String, ExtensionPackage> packages;

  /// The version of its data ([ExtensionPackage.dataVersion]) each extension's entry of
  /// [EditState.extensionData] was saved with, by id.
  final Map<String, int> dataVersions;

  /// The script the Instruments tab's Script holds ([LaneScript]), as it was left: not an edit,
  /// what it did when it ran is.
  final String script;

  /// The project's file in CuraScript as the user last had it: as it was read, or as they applied
  /// it in the Script panel. A save writes over it, its text kept wherever it still says the same
  /// ([CuraData.merge]); null: none (not saved yet, or saved in an older layout).
  final String? text;

  ProjectState copyWith(
          {EditState? edits,
          Map<String, PatchImage>? images,
          ViewState? view,
          Map<String, ForeignModule>? foreign,
          Map<String, ExtensionPackage>? packages,
          Map<String, int>? dataVersions,
          String? script,
          String? Function()? text,
          PdfScoreLayout? Function()? pdf,
          LilyPondProject? Function()? lilypond,
          ProjectKind? kind}) =>
      ProjectState(
          edits: edits ?? this.edits,
          images: images ?? this.images,
          view: view ?? this.view,
          foreign: foreign ?? this.foreign,
          packages: packages ?? this.packages,
          dataVersions: dataVersions ?? this.dataVersions,
          script: script ?? this.script,
          text: text == null ? this.text : text(),
          pdf: pdf == null ? this.pdf : pdf(),
          lilypond: lilypond == null ? this.lilypond : lilypond(),
          kind: kind ?? this.kind);
}

/// A module a newer version wrote that this one can't read, as it came: its data (its fields in
/// the file's CuraScript, or a layout 2 file's `modules/<id>.json`) and its files (under `<id>/`,
/// by entry name).
@immutable
class ForeignModule {
  const ForeignModule({required this.version, required this.json, this.files = const {}});

  final int version;
  final Map<String, Object?> json;
  final Map<String, Uint8List> files;
}

/// Typed access to one object of a project's JSON, with its path for error messages
/// ("The project is damaged: state.sync.anchors[3].seconds is not a number.").
class JsonReader {
  JsonReader(Object? value, this.where)
      : _map = value == null
            ? const {}
            : value is Map
                ? value.cast<String, Object?>()
                : throw FormatException('The project is damaged: $where is not an object.');

  final Map<String, Object?> _map;
  final String where;

  static List<Object?> listAt(Object? value, String where) =>
      value is List ? value : throw FormatException('The project is damaged: $where is not a list.');

  /// The object as it was read.
  Map<String, Object?> get json => _map;

  bool isAbsent(String key) => _map[key] == null;

  JsonReader child(String key) => JsonReader(_map[key], _join(key));
  Map<String, Object?> map(String key) => child(key)._map;
  List<Object?> list(String key) => _map[key] == null ? const [] : listAt(_map[key], _join(key));

  /// A number no bigger than [maxNumber] either way: JSON can say 1e999, which reads as
  /// infinity, and every time, position and size in a project is far smaller.
  double? number(String key, {bool required = false}) {
    final value = _typed<num>(key, 'a number', required)?.toDouble();
    if (value != null && !(value.abs() <= maxNumber)) throw FormatException('The project is damaged: ${_join(key)} is out of range.');
    return value;
  }

  static const maxNumber = 1e9;

  /// [value] as numbers: [count] of them, the last [optional] of which may be null or left out
  /// (`[start, end]`, `[start, end, in, out]`). Each is no bigger than [maxNumber] either way.
  static List<double?> numbers(Object? value, String where, int count, {int optional = 0}) {
    if (value is! List || value.length < count - optional || value.length > count) {
      throw FormatException('The project is damaged: $where is not ${count - optional == count ? count : '${count - optional} to $count'} numbers.');
    }
    return [
      for (var i = 0; i < count; i++)
        switch (i < value.length ? value[i] : null) {
          null when i >= count - optional => null,
          final num n when n.abs() <= maxNumber => n.toDouble(),
          _ => throw FormatException('The project is damaged: $where[$i] is not a number in range.'),
        },
    ];
  }
  String? string(String key, {bool required = false}) => _typed<String>(key, 'text', required);
  bool? boolean(String key) => _typed<bool>(key, 'true or false', false);

  T? _typed<T>(String key, String kind, bool required) {
    final value = _map[key];
    if (value == null && !required) return null;
    if (value is T) return value;
    throw FormatException('The project is damaged: ${_join(key)} is not $kind.');
  }

  String _join(String key) => '$where.$key';
}
