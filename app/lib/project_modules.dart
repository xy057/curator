import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:score_engine/score_engine.dart';

import 'app_colors.dart' show hexOf;
import 'file_names.dart';
import 'image_patch.dart';
import 'project_state.dart';

/// Reads one of a project's files (a module's own, under `<id>/`); null when it has none.
typedef ModuleFileReader = Uint8List? Function(String entry, {required int limit});

/// Adds one of a module's files to a project; [compress]: whether deflating it gains anything.
typedef ModuleFileWriter = void Function(String entry, Uint8List bytes, {bool compress});

/// One part of what a project stores: a `module` of its file in CuraScript, its data what JSON
/// holds, and its own files, all under `<id>/` (`images/<id>`, `fonts/<name>.font`). Each module
/// has a version of its own (docs/project-format.md).
///
/// To change what a module saves: bump its [version] and add a step from the old one to
/// [migrations], so older files still open. A Curator that doesn't know the new version refuses
/// the project, unless the module is [optional]. Something new that has no place in an existing
/// module is a new module: a project without it (an older one) reads as having none.
abstract class ProjectModule {
  const ProjectModule(this.id, {this.version = 1, this.optional = false});

  /// Its name in the file and its files' folder: lower-case letters, digits and `-`; never
  /// `score`, `media` or `modules`.
  final String id;

  /// The version [write] writes: of a state, [versionOf].
  final int version;

  /// The version [write] writes of [state]: [version], or an older one where a Curator that
  /// knows only that one reads what [state] holds as this one does (and opens the project).
  int versionOf(ProjectState state) => version;

  /// Whether a Curator that can't read it (one too old) may open the project without it, and
  /// keep it as it is ([ForeignModule]): nothing the score shows or plays depends on it.
  final bool optional;

  /// Upgrades this module's data written by version `n` to version `n + 1`, by `n` (1 to
  /// [version] - 1); a version with no step reads its predecessor's data as it is.
  Map<int, Map<String, Object?> Function(Map<String, Object?>)> get migrations => const {};

  /// [json], written by version [from] of this module, as [read] reads it: each of
  /// [migrations]' steps from [from] on (a version before the first read as the first). What
  /// isn't an object passes as it is, for [read] to say it is damaged.
  Object? upgrade(Object? json, int from) {
    for (var v = from.clamp(1, version); v < version; v++) {
      if ((migrations[v], json) case (final step?, final Map<String, Object?> data)) json = step(data);
    }
    return json;
  }

  /// What it saves of [state], adding its files to [files].
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files);

  /// [state] with what [json] holds (empty when the project has no such module), its files
  /// from [files]. Throws a [FormatException] that names the damaged field.
  ProjectState read(JsonReader json, ProjectState state, ModuleFileReader files);
}

/// The modules a project is saved in, in the order they are read.
abstract final class ProjectModules {
  static const fonts = _Fonts();
  static const engraving = _Engraving();
  static const display = _Display();
  static const extensions = _Extensions();
  static const instruments = _Instruments();
  static const texts = _Texts();
  static const curation = _Curation();
  static const sync = _Sync();
  static const takes = _Takes();
  static const stems = _Stems();
  static const images = _Images();
  static const captions = _Captions();
  static const chapters = _Chapters();
  static const tonality = _Tonality();
  static const spacers = _Spacers();
  static const playerMap = _PlayerMap();
  static const automation = _Automation();
  static const packages = _Packages();
  static const extensionData = _ExtensionData();
  static const view = _View();
  static const script = _Script();
  static const pdf = _Pdf();
  static const lilypond = _LilyPond();
  static const midi = _Midi();

  /// Every module: a project (.ccs).
  static const List<ProjectModule> all = [
    pdf, lilypond, midi, fonts, engraving, display, extensions, instruments, texts, curation, sync, takes, stems, images, captions, chapters, //
    tonality, spacers, packages, extensionData, playerMap, automation, view, script,
  ];

  /// The score-wide settings, what a page of Project Settings sets for the whole score: a
  /// settings file (.ccf).
  static const List<ProjectModule> settings = [fonts, engraving, display, extensions];

  /// The extensions of Curator's own that keep their data in a module of their own, as they did
  /// before they were packages: the extension's id → that module.
  static const Map<String, ProjectModule> ownData = {'attachImage': images, 'captions': captions, 'chapters': chapters, 'tonality': tonality};

  /// Whether [foreign], a project's modules kept unread ([ProjectState.foreign]), has one of
  /// these, a newer Curator's version of it: what it holds shows as nothing here, and a save
  /// writes it back as it came, without what was changed in it.
  static bool keepsNewer(Map<String, ForeignModule> foreign) => all.any((m) => foreign.containsKey(m.id));

  /// Whether [id] can be a take's ([Take.id]): `take-1`, `take-2`…, safe as a folder's name.
  static bool isTakeId(String id) => _Takes.isTakeId(id);

  /// The most an added music font, or its metadata, may unpack to.
  static const maxFontBytes = 64 << 20;

  /// [state] as [modules] save it, by id, leaving out their files: to compare two states.
  static Map<String, Object?> toJson(ProjectState state, [List<ProjectModule> modules = all]) => {
        for (final m in modules) m.id: m.write(state, (entry, bytes, {compress = true}) {}),
      };
}

/// The extensions a project carries (`packages/<id>.cpe`, each as it is shared), in the order
/// added. Optional: a build that knows nothing of them opens the project and keeps them.
final class _Packages extends ProjectModule {
  const _Packages() : super('packages', optional: true);

  static String _entry(String id) => 'packages/$id.${ExtensionPackage.fileExtension}';

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    for (final p in state.packages.values) {
      files(_entry(p.id), p.write(), compress: false);
    }
    return {
      'packages': [
        for (final p in state.packages.values) {'id': p.id, 'name': p.name, 'version': ?p.version, 'entry': _entry(p.id)},
      ],
    };
  }

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    final packages = <String, ExtensionPackage>{};
    for (final (i, entry) in r.list('packages').indexed) {
      final e = JsonReader(entry, '${r.where}.packages[$i]');
      final id = e.string('id', required: true)!;
      if (!ExtensionPackage.isThirdPartyId(id)) throw _damaged('${e.where}.id is not an extension’s id.');
      final bytes = files(_entry(id), limit: ExtensionPackage.maxBytes);
      if (bytes == null) throw _damaged('${_entry(id)} is missing.');
      final ExtensionPackage package;
      try {
        package = ExtensionPackage.read(bytes);
      } on FormatException catch (error) {
        throw _damaged('${_entry(id)}: ${error.message}');
      }
      if (package.id != id) throw _damaged('${_entry(id)} holds another extension, ${package.id}.');
      packages[id] = package;
    }
    return state.copyWith(packages: Map.unmodifiable(packages));
  }
}

/// What the extensions from packages keep ([EditState.extensionData]), `{id: {version, value}}`:
/// each one's data as it saved it, and the version of that data it said it writes. Optional: a
/// build that can't run them opens the project and keeps it. (A Curator's own extension that
/// once had a module of its own keeps it: [ProjectModules.ownData].)
final class _ExtensionData extends ProjectModule {
  const _ExtensionData() : super('extensiondata', optional: true);

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {
        'data': {
          for (final MapEntry(key: id, :value) in state.edits.extensionData.entries)
            if (!ProjectModules.ownData.containsKey(id) && value != null) id: {'version': state.dataVersions[id] ?? 1, 'value': value},
        },
      };

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    final data = <String, Object?>{...state.edits.extensionData}, versions = <String, int>{...state.dataVersions};
    final all = r.child('data');
    for (final id in r.map('data').keys) {
      final entry = all.child(id);
      if (ProjectModules.ownData.containsKey(id)) continue;
      data[id] = _json(r.map('data')[id], '${all.where}.$id');
      versions[id] = entry.number('version')?.toInt() ?? 1;
    }
    return state.copyWith(edits: state.edits.copyWith(extensionData: Map.unmodifiable(data)), dataVersions: Map.unmodifiable(versions));
  }

  /// An entry's value, whatever JSON it is.
  static Object? _json(Object? entry, String where) => entry is Map ? entry['value'] : throw _damaged('$where is not an extension’s data.');
}

FormatException _damaged(String what) => FormatException('The project is damaged: $what');

/// "#A86B3C"; null for anything else.
Color? _color(Object? hex) => switch (argbOfHex(hex)) {
      final argb? => Color(argb),
      _ => null,
    };

/// [r]'s [key], read by [fromJson], saying which of its fields is damaged; null when absent.
T? _nested<T>(JsonReader r, String key, T Function(Map<String, Object?>) fromJson) {
  if (r.isAbsent(key)) return null;
  try {
    return fromJson(r.map(key));
  } on FormatException catch (e) {
    throw _damaged('${r.where}.$key.${e.message}');
  }
}

/// A part's section or name group: a name, or null for none.
String? _nameOrNone(Object? value, String where) => switch (value) {
      null => null,
      final String n when n.trim().isNotEmpty => n,
      _ => throw _damaged('$where is not a name.'),
    };

/// The music and text fonts, the captions' font, and the added music font's file and metadata
/// (`fonts/<name>.font`, `.json`; only when it is embedded).
final class _Fonts extends ProjectModule {
  const _Fonts() : super('fonts');

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    final EditState(:fonts, :captionFont, :embedFont) = state.edits;
    // A missing font can't be embedded: it is looked for again next time.
    final embedded = embedFont && !fonts.music.isMissing;
    if (fonts.music.file case final file? when embedded) {
      final entry = 'fonts/${safeFileName(fonts.music.name)}';
      files('$entry.font', file);
      if (fonts.music.metadata case final metadata?) files('$entry.json', metadata);
    }
    return {'music': fonts.music.name, 'text': fonts.text, 'caption': ?captionFont, 'embed': embedded};
  }

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    final music = r.string('music'), text = r.string('text'), caption = r.string('caption');
    if (text != null && text.trim().isEmpty) throw _damaged('${r.where}.text is empty.');
    if (caption != null && caption.trim().isEmpty) throw _damaged('${r.where}.caption is empty.');
    final embed = r.boolean('embed') ?? true;
    MusicFont added(String name) {
      final entry = 'fonts/${safeFileName(name)}';
      return switch (files('$entry.font', limit: ProjectModules.maxFontBytes)) {
        null when !embed => MusicFont.missing(name), // looked for when it opens
        null => throw _damaged('the music font $name is missing.'),
        final file => MusicFont.added(family: name, file: file, metadata: files('$entry.json', limit: ProjectModules.maxFontBytes)),
      };
    }

    return state.copyWith(
      edits: state.edits.copyWith(
        fonts: ScoreFonts(
          music: music == null ? MusicFont.bravura : MusicFont.bundledNamed(music) ?? added(music),
          text: text ?? TextFonts.academico,
        ),
        captionFont: caption,
        embedFont: embed,
      ),
    );
  }
}

/// The engraving options over the app's, the typography, and the flags that change the engraving.
final class _Engraving extends ProjectModule {
  const _Engraving() : super('engraving');

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    final EditState(:engraving, :typography, :textDynamics, :rehearsalInRow, :centeredLyrics, :dynamicsBetween) = state.edits;
    return {
      'options': engraving.toJson(),
      'typography': ?typography?.toJson(),
      'textDynamics': ?textDynamics,
      'rehearsalInRow': ?rehearsalInRow,
      'centeredLyrics': ?centeredLyrics,
      'dynamicsBetween': ?dynamicsBetween,
    };
  }

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) => state.copyWith(
        edits: state.edits.copyWith(
          // An option this version doesn't know (or no longer offers) is left out, as the app's are.
          engraving: EngravingOptions.fromJson(r.map('options'), keepDefault: true),
          typography: _nested(r, 'typography', ScoreTypography.fromJson),
          textDynamics: r.boolean('textDynamics'),
          rehearsalInRow: r.boolean('rehearsalInRow'),
          centeredLyrics: r.boolean('centeredLyrics'),
          dynamicsBetween: r.boolean('dynamicsBetween'),
        ),
      );
}

/// How the score is shown over the whole piece: transitions, scrolling, motion, bar numbers,
/// sections, the playback line, the names' colours.
final class _Display extends ProjectModule {
  const _Display() : super('display');

  /// The longest a staff may take to glide in or out, seconds (far more than any dialog offers).
  static const maxTransition = 60.0;

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    final e = state.edits;
    return {
      'transition': ?e.transition,
      'scrollFollow': ?e.scrollFollow,
      'motion': ?e.motion?.toJson(),
      'barNumbers': e.barNumbers,
      'firstBar': ?e.firstBar,
      'groupSections': e.groupSections,
      if (e.playheadColor case final color?) 'playheadColor': hexOf(color),
      'colorNames': e.colorNames,
      if (e.nameColors.isNotEmpty) 'familyColors': {for (final MapEntry(key: f, value: c) in e.nameColors.entries) f.name: hexOf(c)},
    };
  }

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) => state.copyWith(
        edits: state.edits.copyWith(
          transition: switch (r.number('transition')) {
            final s? when s < 0 || s > maxTransition => throw _damaged('${r.where}.transition is not a length of time.'),
            final s => s,
          },
          scrollFollow: switch (r.number('scrollFollow')) {
            final f? when f < 0 || f > 1 => throw _damaged('${r.where}.scrollFollow is not between 0 and 1.'),
            final f => f,
          },
          motion: _nested(r, 'motion', ScoreMotion.fromJson),
          barNumbers: r.boolean('barNumbers') ?? true,
          firstBar: switch (r.number('firstBar')) {
            final n? when n != n.roundToDouble() || n < 0 || n > EditState.maxFirstBar => throw _damaged('${r.where}.firstBar is not a bar number.'),
            final n => n?.toInt(),
          },
          groupSections: r.boolean('groupSections') ?? false,
          playheadColor: switch (r.string('playheadColor')) {
            null => null,
            final hex => _color(hex) ?? (throw _damaged('${r.where}.playheadColor is not a colour.')),
          },
          colorNames: r.boolean('colorNames') ?? false,
          // A family this version doesn't know is left out.
          nameColors: {
            for (final MapEntry(key: name, value: hex) in r.map('familyColors').entries)
              ?InstrumentFamily.values.asNameMap()[name]: _color(hex) ?? (throw _damaged('${r.where}.familyColors.$name is not a colour.')),
          },
        ),
      );
}

/// The extensions this project turned on or off, by id.
final class _Extensions extends ProjectModule {
  const _Extensions() : super('extensions');

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {'enabled': state.edits.extensions};

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) => state.copyWith(
        edits: state.edits.copyWith(
          // One this version doesn't know is kept, so a newer version's choice survives a save here.
          extensions: Map.unmodifiable({
            for (final MapEntry(key: name, value: on) in r.map('enabled').entries)
              name: on is bool ? on : throw _damaged('${r.where}.enabled.$name is not on or off.'),
          }),
        ),
      );
}

/// What the user set for each instrument, by part id: order, names, sections, name groups, pairs.
final class _Instruments extends ProjectModule {
  const _Instruments() : super('instruments', version: 2);

  /// 2 added `spacing`, which an older build would drop.
  @override
  Map<int, Map<String, Object?> Function(Map<String, Object?>)> get migrations => {1: (json) => json};

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    final e = state.edits;
    return {
      'order': e.partOrder,
      'names': {for (final MapEntry(key: id, value: p) in e.partNames.entries) id: [p.name, p.abbreviation]},
      'sections': e.sections,
      'groups': [
        for (final g in e.nameGroups) {'id': g.id, 'name': g.name, 'color': hexOf(g.color)},
      ],
      'groupOf': e.nameGroupOf,
      'condensed': [...e.condensed],
      'pairs': [for (final p in e.pairs) p.partIds],
      'spacing': {for (final MapEntry(key: id, value: r) in e.spacing.entries) id: [r.above, r.below]},
    };
  }

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    String text(Object? id, String where) => id is String ? id : throw _damaged('$where is not text.');
    return state.copyWith(
      edits: state.edits.copyWith(
        partOrder: [for (final (i, id) in r.list('order').indexed) text(id, '${r.where}.order[$i]')],
        partNames: {
          for (final MapEntry(key: id, value: name) in r.map('names').entries)
            id: switch (name) {
              [final String name, final String abbreviation] => (name: name, abbreviation: abbreviation),
              _ => throw _damaged('${r.where}.names.$id is not a name and an abbreviation.'),
            },
        },
        sections: {
          for (final MapEntry(key: id, value: s) in r.map('sections').entries) id: _nameOrNone(s, '${r.where}.sections.$id'),
        },
        nameGroups: [
          for (final (i, g) in r.list('groups').indexed)
            () {
              final group = JsonReader(g, '${r.where}.groups[$i]');
              final id = group.string('id', required: true)!;
              if (!id.startsWith('group-')) throw _damaged('${group.where}.id is not a group of the user\'s.');
              return NameGroup(
                id,
                group.string('name', required: true)!,
                _color(group.string('color', required: true)) ?? (throw _damaged('${group.where}.color is not a colour.')),
              );
            }(),
        ],
        nameGroupOf: {
          for (final MapEntry(key: id, value: g) in r.map('groupOf').entries) id: _nameOrNone(g, '${r.where}.groupOf.$id'),
        },
        condensed: {for (final (i, id) in r.list('condensed').indexed) text(id, '${r.where}.condensed[$i]')},
        pairs: [
          for (final (i, pair) in r.list('pairs').indexed)
            switch (pair) {
              [final String a, final String b] when a != b => PlayerPair(a, b),
              _ => throw _damaged('${r.where}.pairs[$i] is not two part ids.'),
            },
        ],
        spacing: {
          for (final MapEntry(key: id, value: room) in r.map('spacing').entries)
            id: switch (JsonReader.numbers(room, '${r.where}.spacing.$id', 2)) {
              [final above!, final below!] when above.abs() <= EditState.maxSpacing && below.abs() <= EditState.maxSpacing => (above: above, below: below),
              _ => throw _damaged('${r.where}.spacing.$id is not room above and below.'),
            },
        },
      ),
    );
  }
}

/// Score texts the user changed: text id → new text ('' removes it).
final class _Texts extends ProjectModule {
  const _Texts() : super('texts');

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {'edits': state.edits.textEdits};

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) => state.copyWith(
        edits: state.edits.copyWith(textEdits: {
          for (final MapEntry(key: id, value: text) in r.map('edits').entries)
            id: text is String ? text : throw _damaged('${r.where}.edits.$id is not text.'),
        }),
      );
}

/// When each instrument is shown: its regions, `[start, end]`, `[start, end, in, out]` or
/// `[start, end, in, out, [staff…]]` in quarters of the score, the transitions its own (null: the
/// project's), the staves the staves of the instrument it leaves out.
final class _Curation extends ProjectModule {
  const _Curation() : super('curation', version: 2);

  /// 2 added a region's staves left out, which an older build would refuse as damaged, and the
  /// lanes split into one a staff (`split`, part ids).
  @override
  Map<int, Map<String, Object?> Function(Map<String, Object?>)> get migrations => {1: (json) => json};

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {
        if (state.edits.lanes case final lanes?)
          'lanes': {
            for (final MapEntry(key: id, value: lane) in lanes.entries)
              id: [
                for (final r in lane) regionJson(r),
              ],
          },
        if (state.edits.split.isNotEmpty) 'split': [...state.edits.split.toList()..sort()],
      };

  /// A region as saved: `[start, end]`, `[start, end, in, out]` with transitions of its own, and
  /// the staves it leaves out after them.
  static List<Object?> regionJson(Region r) => [
        r.start,
        r.end,
        if (r.transitionIn != null || r.transitionOut != null || r.hiddenStaves.isNotEmpty) ...[r.transitionIn, r.transitionOut],
        if (r.hiddenStaves.isNotEmpty) r.hiddenStaves,
      ];

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) => state.copyWith(
        // None saved: filled from where each part plays.
        edits: state.edits.copyWith(
          lanes: r.isAbsent('lanes')
              ? null
              : {
                  for (final MapEntry(key: id, value: lane) in r.map('lanes').entries)
                    id: [
                      for (final (i, region) in JsonReader.listAt(lane, '${r.where}.lanes.$id').indexed)
                        readRegion(region, '${r.where}.lanes.$id[$i]'),
                    ],
                },
          split: r.isAbsent('split')
              ? const {}
              : {
                  for (final (i, id) in r.list('split').indexed)
                    id is String ? id : throw _damaged('${r.where}.split[$i] is not an instrument.'),
                },
        ),
      );

  static Region readRegion(Object? json, String where) {
    final hidden = switch (json) {
      [_, _, _, _, final List<Object?> staves] => [
          for (final (i, n) in staves.indexed)
            n is int && n >= 1 && n <= 16 ? n : throw _damaged('$where[4][$i] is not a staff of the instrument.'),
        ],
      _ => const <int>[],
    };
    if (hidden.isNotEmpty) json = (json as List).sublist(0, 4);
    final [start!, end!, transitionIn, transitionOut] = JsonReader.numbers(json, where, 4, optional: 2);
    if (start < 0) throw _damaged('$where starts before the score.');
    if (end < start) throw _damaged('$where ends before it starts.');
    for (final s in [transitionIn, transitionOut]) {
      if (s != null && (s < 0 || s > _Display.maxTransition)) throw _damaged('$where has a transition that is not a length of time.');
    }
    return Region(start, end, transitionIn: transitionIn, transitionOut: transitionOut).withHiddenStaves(hidden);
  }
}

/// The tempo track: the start before any anchor, the anchors (`[quarter, seconds]`, or
/// `[quarter, seconds, jumpTo]` for a warp), and the MIDI tempo map followed instead of them.
final class _Sync extends ProjectModule {
  const _Sync() : super('sync');

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    final EditState(:leadIn, :anchors, :midi) = state.edits;
    return toJson(leadIn, anchors, midi);
  }

  /// A sync as saved (the state's, or a take's, [_Takes]).
  static Map<String, Object?> toJson(double leadIn, List<SyncAnchor> anchors, MidiTempoMap? midi) => {
        'leadIn': leadIn,
        'anchors': [
          for (final a in anchors) [a.quarter, a.seconds, ?a.jumpTo],
        ],
        if (midi != null)
          'midi': {
            'name': midi.name,
            'tempos': [for (final t in midi.tempos) [t.quarter, t.quartersPerMinute]],
            if (midi.warps.isNotEmpty) 'warps': [for (final w in midi.warps) [w.at, w.jumpTo]],
          },
      };

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    final (:leadIn, :anchors, :midi) = fromJson(r);
    return state.copyWith(edits: state.edits.copyWith(leadIn: leadIn, anchors: anchors, midi: midi));
  }

  /// A sync saved by [toJson].
  static ({double leadIn, List<SyncAnchor> anchors, MidiTempoMap? midi}) fromJson(JsonReader r) => (
        leadIn: r.number('leadIn') ?? 0,
        anchors: [
          for (final (i, anchor) in r.list('anchors').indexed)
            switch (JsonReader.numbers(anchor, '${r.where}.anchors[$i]', 3, optional: 1)) {
              [final quarter!, final seconds!, final jumpTo] => SyncAnchor(quarter, seconds, jumpTo: jumpTo),
              _ => throw StateError('unreachable'),
            },
        ]..sort((a, b) => a.seconds.compareTo(b.seconds)),
        midi: r.isAbsent('midi') ? null : _midi(r.child('midi')),
      );

  static MidiTempoMap _midi(JsonReader r) {
    final tempos = <MidiTempo>[
      for (final (i, t) in r.list('tempos').indexed)
        switch (t) {
          [final num q, final num qpm] when q >= 0 && qpm > 0 && q.isFinite && qpm.isFinite =>
            (quarter: q.toDouble(), quartersPerMinute: qpm.toDouble()),
          _ => throw _damaged('${r.where}.tempos[$i] is not a quarter and a tempo.'),
        },
    ];
    for (var i = 0; i < tempos.length; i++) {
      if (i == 0 ? tempos[i].quarter != 0 : tempos[i].quarter <= tempos[i - 1].quarter) {
        throw _damaged('${r.where}.tempos are out of order.');
      }
    }
    if (tempos.isEmpty) throw _damaged('${r.where}.tempos is empty.');
    final warps = <MidiWarp>[
      for (final (i, w) in r.list('warps').indexed)
        switch (w) {
          [final num at, final num jumpTo] when at > 0 && jumpTo >= 0 && at.isFinite && jumpTo.isFinite =>
            (at: at.toDouble(), jumpTo: jumpTo.toDouble()),
          _ => throw _damaged('${r.where}.warps[$i] is not a quarter and where it jumps to.'),
        },
    ];
    return MidiTempoMap(r.string('name') ?? '', tempos, warps: warps);
  }
}

/// The recordings of the score ([EditState.takes]), top lane first: each one's id, name, lane
/// (regions, as the curation's), and (but the focus's, in [_Sync]) sync; which is the focus; the
/// crossfade. The files themselves are the project's (`media/`). Optional: a Curator from before
/// keeps the focus's recording, with its sync.
final class _Takes extends ProjectModule {
  const _Takes() : super('takes', optional: true);

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    final EditState(:takes, :focus, :crossfade) = state.edits;
    return {
      'focus': ?focus,
      'crossfade': ?crossfade,
      'takes': [
        for (final t in takes)
          {
            'id': t.id,
            'label': t.label,
            'regions': [for (final r in t.regions) _Curation.regionJson(r)],
            if (t.id != focus) ..._Sync.toJson(t.leadIn, t.anchors, t.midi),
            if (t.daw case final daw?) 'daw': {'host': daw.host, 'source': daw.source, 'name': daw.name},
          },
      ],
    };
  }

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    final takes = <Take>[];
    for (final (i, value) in r.list('takes').indexed) {
      final t = JsonReader(value, '${r.where}.takes[$i]');
      final id = t.string('id', required: true)!, label = t.string('label') ?? '';
      if (!isTakeId(id) || takes.any((other) => other.id == id)) throw _damaged('${t.where}.id is not a take of its own.');
      final (:leadIn, :anchors, :midi) = _Sync.fromJson(t);
      final regions = [
        for (final (j, region) in t.list('regions').indexed) _Curation.readRegion(region, '${t.where}.regions[$j]'),
      ];
      final from = t.isAbsent('daw') ? null : t.child('daw');
      final TakeDaw? daw =
          from == null ? null : (host: from.string('host') ?? '', source: from.string('source', required: true)!, name: from.string('name') ?? '');
      // One Attacca recording a project, for now: a second is kept as a recording of its own.
      final attacca = daw != null && !takes.any((other) => other.daw != null) ? daw : null;
      takes.add(Take(id, label, regions: regions, anchors: anchors, leadIn: leadIn, midi: midi, daw: attacca));
    }
    final focus = r.string('focus');
    if (focus != null && !takes.any((t) => t.id == focus)) throw _damaged('${r.where}.focus is not one of its takes.');
    final crossfade = r.number('crossfade');
    if (crossfade != null && (crossfade < 0 || crossfade > _Display.maxTransition)) {
      throw _damaged('${r.where}.crossfade is not a length of time.');
    }
    return state.copyWith(edits: state.edits.copyWith(takes: takes, focus: focus, crossfade: crossfade));
  }

  /// `take-1`, `take-2`…: safe in a file's name.
  static bool isTakeId(String id) => RegExp(r'^take-[1-9][0-9]{0,5}$').hasMatch(id);
}

/// The stems ([EditState.stems]): each one's id, name, colour, the take it lines up with and
/// where, and the part it plays. The files themselves are the project's (`media/stems/`).
/// Optional: nothing shown or played depends on them.
final class _Stems extends ProjectModule {
  const _Stems() : super('stems', optional: true);

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {
        if (state.edits.stems.isNotEmpty)
          'stems': [
            for (final s in state.edits.stems)
              {
                'id': s.id,
                'name': s.name,
                if (s.color case final color?) 'color': hexOf(Color(color)),
                'take': ?s.take,
                if (s.offset != 0) 'offset': s.offset,
                'part': ?s.part,
              },
          ],
      };

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    final stems = <Stem>[];
    for (final (i, value) in r.list('stems').indexed) {
      final s = JsonReader(value, '${r.where}.stems[$i]');
      final id = s.string('id', required: true)!;
      if (!Stem.isId(id) || stems.any((other) => other.id == id)) throw _damaged('${s.where}.id is not a stem of its own.');
      final color = switch (s.string('color')) {
        null => null,
        final hex => _color(hex) ?? (throw _damaged('${s.where}.color is not a colour.')),
      };
      final offset = s.number('offset')?.toDouble() ?? 0;
      if (!offset.isFinite) throw _damaged('${s.where}.offset is not a time.');
      stems.add(Stem(id, s.string('name') ?? '', color: color?.toARGB32(), take: s.string('take'), offset: offset, part: s.string('part')));
    }
    return state.copyWith(edits: state.edits.copyWith(stems: stems));
  }
}

/// Images on the score, and each one's file, byte for byte, as `images/<id>`: only those on
/// the score (Undo keeps the rest while the project is open). Its JSON is the Attach Image
/// extension's data, as it keeps it ([EditState.extensionData]): `{"patches": [...]}`, bottom
/// to top. The module the images had while Attach Image was written in the app, and still the
/// extension's place in a project ([ProjectModules.ownData]); the files are the app's to keep
/// and to check, the rest of a patch the extension's (its `project.load`). The files another
/// extension's pictures show are named in `files`, left out while there are none.
final class _Images extends _OwnData {
  const _Images() : super('images', 'attachImage', const {'patches': <Object?>[]}, optional: false);

  /// Whether image [id]'s file is compressed already, so deflating it gains nothing (an SVG,
  /// BMP or ICO isn't).
  static bool _packed(String id) => !const ['svg', 'bmp', 'ico'].contains(extensionOf(id));

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    final json = super.write(state, files);
    final shown = <String>{
      if (json['patches'] case final List<Object?> patches)
        for (final patch in patches)
          if (patch case {'image': final String id}) id,
    };
    for (final id in shown) {
      final image = state.images[id];
      if (image == null || !PatchImage.isId(id)) throw FileSystemException('An image on the score is missing', id);
      files('images/$id', image.bytes, compress: !_packed(id));
    }
    final others = [
      for (final MapEntry(key: id, value: image) in state.images.entries)
        if (!shown.contains(id) && PatchImage.isId(id)) (id, image),
    ];
    for (final (id, image) in others) {
      files('images/$id', image.bytes, compress: !_packed(id));
    }
    return others.isEmpty ? json : {...json, 'files': [for (final (id, _) in others) id]};
  }

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    final images = <String, PatchImage>{};
    for (final (i, patch) in r.list('patches').indexed) {
      _image(JsonReader(patch, '${r.where}.patches[$i]'), images, files);
    }
    for (final id in r.list('files')) {
      if (id is! String || !PatchImage.isId(id)) continue;
      if ((PatchImage.kindOfId(id), files('images/$id', limit: PatchImage.maxBytes)) case (final kind?, final bytes?)) images[id] ??= PatchImage(id, kind, bytes);
    }
    if (r.json.isEmpty) return state;
    final json = {
      for (final MapEntry(:key, :value) in r.json.entries)
        if (key != 'files') key: value,
    };
    return state.copyWith(
        edits: state.edits.copyWith(extensionData: Map.unmodifiable({...state.edits.extensionData, extension: json})), images: images);
  }

  /// The image of one patch, read into [images] (once, however many patches show it).
  static void _image(JsonReader r, Map<String, PatchImage> images, ModuleFileReader files) {
    final image = r.string('image', required: true)!;
    // Saved as images/<id> as it is: a name that would change there (a/b.png, a:b.png) would
    // leave the patch without its image when opened again.
    if (!PatchImage.isId(image)) throw _damaged('the image of ${r.where} is not a file name.');
    images[image] ??= switch ((PatchImage.kindOfId(image), files('images/$image', limit: PatchImage.maxBytes))) {
      (final kind?, final bytes?) => PatchImage(image, kind, bytes),
      _ => throw _damaged('the image of ${r.where} is missing.'),
    };
    r.list('crop'); // a list, or the project is damaged: the rest of a patch is the extension's to check
  }
}

/// Captions under the score (Captions), `[start, end, text]`, in the order they were added:
/// the Captions extension's data, as it keeps it ([EditState.extensionData]). The module the
/// captions had while Captions was written in the app, and still the extension's place in a
/// project ([ProjectModules.ownData]); what is in it is the extension's to check (its
/// `project.load`). Every project has it, as it always did.
final class _Captions extends _OwnData {
  const _Captions() : super('captions', 'captions', const {'captions': <Object?>[]}, optional: false);

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    r.list('captions'); // a list, or the project is damaged
    return super.read(r, state, files);
  }
}

/// Chapters (the Chapters extension's data, as it keeps it: [EditState.extensionData]),
/// `{"chapters": [[at, name]]}` in the score's order. The module is older than extensions as
/// packages, and stays the extension's place in a project ([ProjectModules.ownData]); what is
/// in it is the extension's to check (its `project.load`). Optional: an older build, which
/// shows nothing of them, opens the project and keeps them.
final class _Chapters extends _OwnData {
  const _Chapters() : super('chapters', 'chapters', const {'chapters': <Object?>[]});

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    r.list('chapters'); // a list, or the project is damaged
    return super.read(r, state, files);
  }
}

/// The data of one of Curator's own extensions that had a module to itself before extensions
/// were packages, and keeps it: the module's JSON is what the extension saves
/// ([EditState.extensionData] under [extension]), [empty] while it has saved nothing.
abstract base class _OwnData extends ProjectModule {
  const _OwnData(super.id, this.extension, this.empty, {super.optional = true});
  final String extension;
  final Map<String, Object?> empty;

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => switch (state.edits.extensionData[extension]) {
        final Map<Object?, Object?> data => data.cast<String, Object?>(),
        _ => empty,
      };

  /// Nothing in it: none of the extension's data (as a project without the module has; written
  /// as [empty]), so a write of nothing (Cura's, every chapter taken out) clears it. Only this
  /// module puts its extension's data ([ProjectModules.ownData]).
  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) => state.copyWith(
      edits: state.edits.copyWith(
          extensionData: Map.unmodifiable(
              r.json.isEmpty ? ({...state.edits.extensionData}..remove(extension)) : {...state.edits.extensionData, extension: r.json})));
}

/// Key areas (Tonality), `[start, end, tonic, mode]` and the user's marking after them if there
/// is one, in the score's order: a tonic as fifths from C (`-1` F, `6` F♯), a mode `major` or
/// `minor`. The module the key areas had while Tonality was written in the app, and still the
/// extension's place in a project ([ProjectModules.ownData]); what is in it is the extension's
/// to check (its `project.load`). Optional: an older build, which shows nothing of them, opens
/// the project and keeps them.
final class _Tonality extends _OwnData {
  const _Tonality() : super('tonality', 'tonality', const {'areas': <Object?>[]});

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    r.list('areas'); // a list, or the project is damaged
    return super.read(r, state, files);
  }
}

/// Spacers (Attach Image): vertical ones, staves of nothing, in the order they were added;
/// horizontal ones, blanks between beats, in the score's order.
final class _Spacers extends ProjectModule {
  const _Spacers() : super('spacers');

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {
        'vertical': [
          for (final s in state.edits.spacers)
            {
              'id': s.id,
              if (s.key != SpacerKey.c) 'key': s.key.name,
              if (s.frozen) 'frozen': true,
              if (s.lines) 'lines': true,
              'height': s.height,
            },
        ],
        'horizontal': [
          for (final g in state.edits.gaps) {'bar': g.bar, 'offset': g.offset, 'length': g.length, 'width': g.width},
        ],
      };

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) => state.copyWith(
        edits: state.edits.copyWith(
          spacers: [
            for (final (i, spacer) in r.list('vertical').indexed) _vertical(JsonReader(spacer, '${r.where}.vertical[$i]')),
          ],
          gaps: [
            for (final (i, gap) in r.list('horizontal').indexed) _horizontal(JsonReader(gap, '${r.where}.horizontal[$i]')),
          ]..sort((a, b) => a.bar != b.bar ? a.bar.compareTo(b.bar) : a.offset.compareTo(b.offset)),
        ),
      );

  static VerticalSpacer _vertical(JsonReader r) {
    final id = r.string('id', required: true)!;
    if (!Spacers.isSpacer(id)) throw _damaged('${r.where}.id is not a spacer\'s.');
    final height = r.number('height') ?? VerticalSpacer.defaultHeight;
    if (height < VerticalSpacer.minHeight || height > VerticalSpacer.maxHeight) throw _damaged('${r.where}.height is out of range.');
    return VerticalSpacer(
        id: id, key: SpacerKey.named(r.string('key')), frozen: r.boolean('frozen') ?? false, lines: r.boolean('lines') ?? false, height: height);
  }

  static HorizontalSpacer _horizontal(JsonReader r) {
    final bar = r.number('bar', required: true)!, offset = r.number('offset', required: true)!;
    final width = r.number('width') ?? HorizontalSpacer.defaultWidth;
    final length = r.number('length') ?? HorizontalSpacer.defaultLength;
    if (bar < 0 || bar != bar.roundToDouble() || offset < 0) throw _damaged('${r.where} is not in a bar.');
    if (length < HorizontalSpacer.minLength - 1e-9) throw _damaged('${r.where}.length is too short.');
    if (width < HorizontalSpacer.minWidth || width > HorizontalSpacer.maxWidth) throw _damaged('${r.where}.width is out of range.');
    return HorizontalSpacer(bar: bar.toInt(), offset: offset, length: length, width: width);
  }
}

/// Where the players sit and what each plays (View ▸ Show Player Map, [PlayerMap.toJson]); empty
/// while the project has none. Optional: a Curator that can't read it opens the project without
/// it, and the score is shown and played the same.
final class _PlayerMap extends ProjectModule {
  const _PlayerMap() : super('playermap', optional: true);

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {'map': ?state.edits.playerMap?.toJson()};

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    // None saved: none (a project's starts so; a Cura write that leaves it out takes it away).
    if (r.isAbsent('map')) return state.copyWith(edits: state.edits.copyWith(playerMap: null));
    try {
      return state.copyWith(edits: state.edits.copyWith(playerMap: PlayerMap.fromJson(r.map('map'), '${r.where}.map')));
    } on FormatException catch (e) {
      throw _damaged(e.message);
    }
  }
}

/// What changes over the performance ([Automation.toJson]: the Video tab's lanes, by target);
/// empty while nothing does. Optional: a Curator that can't read it opens the project without
/// it (a video of it shows the score throughout), and keeps it. A lane of a target this Curator
/// doesn't know is kept as it is.
final class _Automation extends ProjectModule {
  const _Automation() : super('automation', optional: true);

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {
        if (state.edits.automation case final a? when !a.isEmpty) 'lanes': a.toJson(),
      };

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    if (r.isAbsent('lanes')) return state.copyWith(edits: state.edits.copyWith(automation: null));
    try {
      final automation = Automation.fromJson(r.map('lanes'), '${r.where}.lanes', targets: automationTargets);
      return state.copyWith(edits: state.edits.copyWith(automation: automation.isEmpty ? null : automation));
    } on FormatException catch (e) {
      throw _damaged(e.message);
    }
  }
}

/// How the editor was left: zoom, grid, snapping, the playhead. Optional: a Curator that can't
/// read it opens the project in its own view.
final class _View extends ProjectModule {
  const _View() : super('view', optional: true);

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {
        'staffSpace': ?state.view.staffSpace,
        'grid': ?state.view.grid?.name,
        'snapTapsToOnsets': ?state.view.snapTapsToOnsets,
        'time': ?state.view.time,
      };

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) => state.copyWith(
        view: ViewState(
          staffSpace: r.number('staffSpace'),
          grid: switch (r.string('grid')) {
            null => null,
            final name => SyncGrid.values.asNameMap()[name] ?? (throw _damaged('${r.where}.grid "$name" is unknown.')),
          },
          snapTapsToOnsets: r.boolean('snapTapsToOnsets'),
          time: r.number('time'),
        ),
      );
}

/// A PDF score's layout ([ProjectState.pdf]): its pages' systems, staves (each with its own band)
/// and barlines, whose each staff is, the masks, and the instruments, meter and key the score is
/// read as. A Curator that can't read it can't show the score. Version 2: each staff's band, in
/// place of a system's top, bottom, cuts and gaps ([PdfScoreLayout.upgradeJson]).
final class _Pdf extends ProjectModule {
  const _Pdf() : super('pdf', version: 2);

  @override
  Map<int, Map<String, Object?> Function(Map<String, Object?>)> get migrations => {
        1: (json) => switch (json['layout']) {
              final Map<String, Object?> layout => {...json, 'layout': PdfScoreLayout.upgradeJson(layout)},
              _ => json,
            },
      };

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {'layout': ?state.pdf?.toJson()};

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) =>
      state.copyWith(pdf: () => _nested(r, 'layout', PdfScoreLayout.fromJson));
}

/// A LilyPond score's ([ProjectState.lilypond]): the files it includes, each as
/// `lilypond/files/<path>`, byte for byte, and LilyPond's engraving of it, `lilypond/score.svg`
/// with the data beside it `lilypond/score.jsonl`, so it opens without LilyPond; which LilyPond
/// engraved it, and where the main file is among the files. A Curator that can't read it can't
/// show the score.
///
/// 2: the score kept may be another than the first of its file's (its data's `picked` line), which
/// a Curator of 1 shows, but engraves again as the first; a project of the first one is written 1.
final class _LilyPond extends ProjectModule {
  const _LilyPond() : super('lilypond', version: 2);

  @override
  int versionOf(ProjectState state) => switch (state.lilypond) {
        final lilypond? when LilyPondBook.pickedIn(lilypond.data) != 0 => 2,
        _ => 1,
      };

  static const _svg = 'lilypond/score.svg', _data = 'lilypond/score.jsonl', _cache = 'lilypond/score.cclp';

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) {
    final lilypond = state.lilypond;
    if (lilypond == null) return const {};
    for (final MapEntry(key: path, value: bytes) in lilypond.files.entries) {
      files('lilypond/files/$path', bytes);
    }
    // No more than a project may unpack of it as it opens ([read]): one written bigger couldn't be opened again.
    for (final (entry, text) in [(_svg, lilypond.svg), (_data, lilypond.data)]) {
      final bytes = utf8.encode(text);
      if (bytes.length > LilyPondProject.maxEngraving) {
        throw WordsFormatException(Words('The LilyPond engraving is too big to save: {size} MB, at most {most} MB.',
            {'size': '${(bytes.length / (1 << 20)).ceil()}', 'most': '${LilyPondProject.maxEngraving >> 20}'}));
      }
      files(entry, bytes);
    }
    if (lilypond.cache case final cache? when cache.length <= LilyPondProject.maxEngraving) {
      files(_cache, cache);
    }
    return {
      'version': lilypond.version,
      'settings': lilypond.settings,
      if (lilypond.folder.isNotEmpty) 'folder': lilypond.folder,
      'files': [...lilypond.files.keys],
    };
  }

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    if (r.isAbsent('version')) return state;
    final folder = r.string('folder') ?? '';
    if (folder.isNotEmpty && !LilyPondProject.isPath(folder)) throw _damaged('${r.where}.folder is not a folder.');
    final included = <String, Uint8List>{};
    var total = 0;
    for (final (i, name) in r.list('files').indexed) {
      if (name is! String || !LilyPondProject.isPath(name) || included.containsKey(name)) {
        throw _damaged('${r.where}.files[$i] is not a file’s name.');
      }
      if (included.length >= LilyPondProject.maxFiles) throw _damaged('${r.where}.files has too many.');
      final bytes = files('lilypond/files/$name', limit: LilyPondProject.maxIncluded - total) ??
          (throw _damaged('lilypond/files/$name is missing.'));
      total += bytes.length;
      included[name] = bytes;
    }
    String text(String entry) {
      final bytes = files(entry, limit: LilyPondProject.maxEngraving) ?? (throw _damaged('$entry is missing.'));
      try {
        return utf8.decode(bytes);
      } on FormatException {
        throw _damaged('$entry is not text.');
      }
    }

    final settings = r.number('settings')?.toInt() ?? 1;
    Uint8List? cache;
    try {
      cache = files(_cache, limit: LilyPondProject.maxEngraving);
    } on FormatException {
      // Corrupt or oversized pre-parsed cache falls back cleanly to score.svg + score.jsonl.
      cache = null;
    }
    return state.copyWith(
      lilypond: () => LilyPondProject(
        version: r.string('version', required: true)!,
        settings: settings,
        folder: folder,
        files: included,
        svg: text(_svg),
        data: text(_data),
        cache: cache,
      ),
    );
  }
}

/// The script the Instruments tab's Script holds, as it was left (see *The lanes can be written*).
/// Optional: nothing shown hangs on it, and a Curator that knows nothing of it keeps it. One too
/// long to be a script ([LaneScript.maxLength]: the view says so and runs none of it) is neither
/// saved nor read, and never keeps a project from opening.
final class _Script extends ProjectModule {
  const _Script() : super('script', optional: true);

  static bool _kept(String text) => text.isNotEmpty && text.length <= LaneScript.maxLength;

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) => {if (_kept(state.script)) 'text': state.script};

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) {
    final text = r.string('text') ?? '';
    return state.copyWith(script: _kept(text) ? text : '');
  }
}

/// The MIDI view: how a MIDI project's ([ProjectKind.midi]) rows are drawn, and a score's in
/// its own MIDI view ([EditState.midiLook], the MIDI menu's); empty for a project that never
/// changed it. Optional: a Curator that knows nothing of it can't read a MIDI project's score,
/// and loses nothing of any other's.
final class _Midi extends ProjectModule {
  const _Midi() : super('midi', optional: true);

  @override
  Map<String, Object?> write(ProjectState state, ModuleFileWriter files) =>
      state.kind == ProjectKind.midi || state.edits.midiLook != const MidiLook() ? {'look': state.edits.midiLook.toJson()} : const {};

  @override
  ProjectState read(JsonReader r, ProjectState state, ModuleFileReader files) =>
      state.copyWith(edits: state.edits.copyWith(midiLook: r.isAbsent('look') ? const MidiLook() : MidiLook.fromJson(r.map('look'))));
}
