import 'dart:async';
import 'dart:convert';
import 'dart:developer' show reachabilityBarrier;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:score_engine/score_engine.dart';

/// A host with no score: what an extension saves, prints and gets wrong.
class TestHost extends ExtensionHost {
  @override
  Object? data;
  @override
  int revision = 0;
  final saved = <String?>[], printed = <String>[], problems = <ExtensionProblem>[];

  @override
  void save(Object? json, {String? label}) {
    data = json;
    revision++;
    saved.add(label);
  }

  @override
  LoadedScore? get score => null;
  @override
  ScoreTimeline? get timeline => null;
  @override
  BeatGrid? get beats => BeatGrid([0, 4, 8, 12], meters: [Meter.quarters, Meter.quarters, Meter.quarters]);
  @override
  String language = 'zh-Hans';
  @override
  void report(ExtensionProblem problem) => problems.add(problem);
  @override
  void print(String extension, String line) => printed.add(line);
}

/// A host with no window: what a plugin prints and gets wrong, and how often it changed
/// what it adds.
class PluginTestHost extends PluginHost {
  final printed = <String>[], problems = <ScriptProblem>[];
  int changes = 0;

  @override
  LoadedScore? get score => null;
  @override
  ScoreTimeline? get timeline => null;
  @override
  BeatGrid? get beats => null;
  @override
  String language = 'zh-Hans';
  @override
  void report(ScriptProblem problem) => problems.add(problem);
  @override
  void print(String extension, String line) => printed.add(line);
  @override
  void changed() => changes++;
}

PluginPackage plugin({String? main}) => PluginPackage(
      manifest: const {'format': PluginPackage.mimeType, 'id': 'com.example.hello', 'name': 'Hello', 'version': '2.0.0', 'api': 1, 'later': 'kept'},
      sources: {
        'main.lua': main ??
            '''
          local words = require("util.words")
          print("started", curator.name, curator.api, curator.language)
          app.command{
            title = "Count Bars…", menu = "View", after = "Find Phrase...", key = "cmd+shift+b", toolbar = true, icon = "music",
            enabled = function() return score.open() end,
            run = function() print(#score.bars()) end,
          }
          app.command{
            id = "greet", title = "Greet", menu = "Tools/People",
            checked = function() return true end,
            run = function(who) print(words.hello, who) end,
          }
          app.hide("exportWeb")
          app.rename("Export Video...", "Make a Movie…")
          app.rebind("save", "cmd+alt+s")
          app.rebind("Warp", nil)
          app.wrap("close", function(original) original() end)
          app.on("project.opened", function() error("first listener") end)
          local off = app.on("project.opened", function(project) print("opened", project.name) end)
          function stop() off() end
        ''',
        'util/words.lua': 'return {hello = "hello"}\n',
      },
      locales: const {
        'zh-Hans': {'Count Bars…': '数小节…'},
      },
      readme: '# Hello\n',
    );

ExtensionPackage package({Map<String, String>? sources, List<List<String>> wires = const []}) => ExtensionPackage(
      manifest: const {'format': ExtensionPackage.mimeType, 'id': 'com.example.notes', 'name': 'Notes', 'version': '1.2.0', 'api': 1, 'later': {'kept': true}},
      graph: ConnectorGraph.fromJson({
        'nodes': [
          {'id': 'project', 'type': 'project', 'at': [40, 40]},
          {'id': 'lane', 'type': 'lane', 'at': [40, 200.5], 'title': 'Notes', 'kind': 'markers'},
          {'id': 'hologram', 'type': 'from-the-future', 'at': [0, 0], 'depth': 3},
        ],
        'wires': [for (final w in wires) w],
        'files': {'main.lua': [400, 40]},
        'theme': 'kept too',
      }),
      sources: sources ?? const {'main.lua': 'function opened() end\n'},
      locales: const {
        'zh-Hans': {'{n} notes': '{n} 条笔记', 'Key': '键', 'music|Key': '调'},
      },
      assets: {'words.txt': Uint8List.fromList(utf8.encode('hello'))},
      readme: '# Notes\n',
    );

/// Curator as Cura's test reaches it: the lanes (text), the display (written) and a PDF (read
/// only); what was run and asked, and how often a prompt began and ended.
class CuraTestHost extends CuraHost {
  final store = <String, Object?>{
    'lanes': 'show "Flute 1" 1-2\n',
    'display': {'transition': 0.3, 'barNumbers': true, 'firstBar': 1},
    'pdf': {'pages': 2},
  };
  final scripts = <String>[], commands = <String>[], asked = <(String, List<String>)>[];

  /// What the user answers, it giving null: no answer, ever; none: "Strings".
  String? Function(String question)? answer;
  int begun = 0, ended = 0;
  var daw = false;

  @override
  List<CuraArea> get areas => const [
        (name: 'lanes', about: 'which staves show when, as a lanes script', writes: false, core: true),
        (name: 'display', about: 'transition, bar numbers, first bar', writes: true, core: true),
        (name: 'pdf', about: 'the PDF score', writes: false, core: false),
      ];
  @override
  String status = 'Test · 3 bars';
  @override
  LoadedScore? get score => null;
  @override
  ScoreTimeline? get timeline => null;
  @override
  BeatGrid? get beats => null;
  @override
  Object? read(String area) => store[area];
  @override
  Future<String?> write(String area, Map<String, Object?> data) async {
    if (data['firstBar'] case final n? when n is! int) return 'display.firstBar: not a whole number';
    store[area] = data;
    return null;
  }

  @override
  Future<({List<LaneScriptProblem> problems, bool changed})> lanes(String script, {bool check = false}) async {
    scripts.add(script);
    final problems = LaneScript.parse(script).problems;
    return (problems: problems, changed: problems.isEmpty && !check);
  }

  @override
  Future<String?> command(String id) async {
    commands.add(id);
    return null;
  }

  @override
  Future<String?> ask(String question, List<String> choices) async {
    asked.add((question, choices));
    if (answer == null) return 'Strings';
    return answer!(question) ?? await Completer<String?>().future;
  }

  @override
  bool get drivesDaw => daw;
  @override
  List<CuraSkill> get skills => const [(name: 'tidy', when: 'tidying the display', text: 'transition 0.3\nbarNumbers true')];

  /// The user's memory: none unless a test gives one.
  @override
  CuraMemory? memory;
  @override
  void begin() => begun++;
  @override
  void end() => ended++;
}

/// Cura's test host with its source as files: the display (under a note, its transition kept to
/// 5 at most) and the PDF (read only).
class CuraSourceHost extends CuraTestHost {
  @override
  Set<String> get sources => const {'display', 'pdf'};
  @override
  List<String> note(String area) => area == 'display' ? const ['The first bar\nas numbered'] : const [];
  @override
  Future<String?> write(String area, Map<String, Object?> data) =>
      super.write(area, {...data, if (data['transition'] case final num t when t > 5) 'transition': 5});
}

/// Code as Cura's test reaches it: files in memory (a README read only), a check that finds
/// `oops` (and `todo`, a warning), a run that prints, the plugin docs as topics; [open] while its
/// editor is.
class CuraTestCode extends CuraCode {
  CuraTestCode({this.runs = true});
  final bool runs;
  final texts = <String, String>{'src/main.lua': 'function opened()\n  print("hi")\nend\n', 'README.md': '# Notes\n'};
  final printed = <String>[];
  var open = true, ranTimes = 0;
  static final _docs = CuraTools.sections(PluginApi.docs('# Writing a plugin\n'));

  @override
  CuraCodeKind get kind => (name: 'extension', language: 'Lua: a Curator extension', about: 'It runs in its project.', runs: runs);
  @override
  List<CuraFile> get files => open ? [for (final p in texts.keys) (path: p, writes: p != 'README.md')] : const [];
  @override
  String? get newFiles => 'src/<name>.lua';
  @override
  bool isNewFile(String path) => RegExp(r'^src/\w+\.lua$').hasMatch(path) && !texts.containsKey(path);
  @override
  String? text(String path) => open ? texts[path] : null;
  @override
  Future<String?> put(String path, String? text) async {
    if (!open) return 'the editor is closed';
    text == null ? texts.remove(path) : texts[path] = text;
    return null;
  }

  @override
  Future<List<CuraProblem>> check() async => [
        for (final MapEntry(key: path, value: t) in texts.entries)
          for (final (i, line) in t.split('\n').indexed)
            for (final (word, warning) in const [('oops', false), ('todo', true)])
              if (line.contains(word)) (path: path, line: i + 1, column: line.indexOf(word) + 1, message: '$word is not a word', warning: warning),
      ];
  @override
  List<String> get log => printed;
  @override
  Future<String?> run() async {
    ranTimes++;
    printed.add('hi');
    return null;
  }

  @override
  List<String> get topics => [for (final s in _docs) s.topic];
  @override
  Future<String?> doc(String topic) async => [for (final s in _docs) if (s.topic == topic) s.text].firstOrNull;
}

/// An editor's host: [code] alone, or beside a project with no areas ([project]).
/// A memory as the user keeps it, its notes all on, ids from 1.
class CuraTestMemory extends CuraMemory {
  CuraTestMemory(Iterable<String> texts) : list = [for (final (i, t) in texts.indexed) (id: i + 1, text: t)];
  final List<({int id, String text})> list;

  @override
  List<({int id, String text})> get notes => List.of(list);

  @override
  String? put(int? id, String? text) {
    final at = list.indexWhere((n) => n.id == id);
    if (id != null && at < 0) return 'there is no note m$id';
    if (text == null) {
      list.removeAt(at);
    } else if (id == null) {
      list.add((id: list.fold(0, (m, n) => n.id > m ? n.id : m) + 1, text: text));
    } else {
      list[at] = (id: id, text: text);
    }
    return null;
  }
}

class CuraCodeHost extends CuraHost {
  CuraCodeHost(this.code, {this.project = false});
  @override
  CuraMemory? memory;
  @override
  final CuraTestCode code;
  @override
  final bool project;
  @override
  List<CuraArea> get areas => const [];
  @override
  String get status => 'Extension Notes';
  @override
  LoadedScore? get score => null;
  @override
  ScoreTimeline? get timeline => null;
  @override
  BeatGrid? get beats => null;
  @override
  Object? read(String area) => null;
  @override
  Future<String?> write(String area, Map<String, Object?> data) async => 'no';
  @override
  Future<String?> ask(String question, List<String> choices) async => 'yes';
}

/// A model that answers as Anthropic's API does, each request with the next of [replies], and
/// keeps a copy of each body it was sent in [bodies].
CuraPost scripted(List<Map<String, Object?>> replies, List<Map<String, dynamic>> bodies) {
  var next = 0;
  return (body) async {
    bodies.add(jsonDecode(jsonEncode(body)) as Map<String, dynamic>);
    return replies[next++];
  };
}

void main() {
  test('extensions and plugins: a .cpe read as written, one run with its wires, what is wrong with one listed and found, what Lua adds and gives, the API described; a .cgp read as written, a plugin’s commands, changes and events; Cura’s tools, turns, helpers and wires; its tools served to the user’s own agent over MCP', () async {
    // A .cpe is read as it was written, what this build doesn’t know kept.
    {
      final p = package(wires: [
        ['project.opened', 'main.lua#opened'],
      ]);
      final bytes = p.write();
      expect(p.write(), bytes, reason: 'the same package, the same bytes');
      final back = ExtensionPackage.read(bytes);
      expect(back, p);
      expect((back.id, back.name, back.version, back.api), ('com.example.notes', 'Notes', '1.2.0', 1));
      expect(back.manifest['later'], {'kept': true});
      expect(back.graph.other, {'theme': 'kept too'});
      expect(back.graph.node('hologram')!.props, {'depth': 3});
      expect(back.graph.node('lane')!.y, 200.5);
      expect(back.graph.wire('project', 'opened')!.to, 'main.lua#opened');
      expect(back.sources.keys, ['main.lua']);
      expect(utf8.decode(back.assets['words.txt']!), 'hello');
      // A changed file is another package.
      expect(back.copyWith(sources: {'main.lua': 'function opened() return 1 end\n'}) == p, isFalse);
      expect(() => ExtensionPackage.read(Uint8List.fromList([1, 2, 3])), throwsFormatException);
      expect(() => ExtensionPackage.fromFiles({'extension.json': Uint8List.fromList(utf8.encode('{"id": "Bad Id"}'))}), throwsFormatException);
      expect(ExtensionPackage.isThirdPartyId('com.example.notes') && !ExtensionPackage.isThirdPartyId('captions'), isTrue);
      expect(ExtensionPackage.read(ExtensionPackage.blank(id: 'com.example.new', name: 'New').write()).sources['main.lua'], contains('function opened()'));
    }

    // An extension runs: files with globals of their own, wires called, data saved, texts translated.
    {
      final host = TestHost()..data = {'notes': [
        {'at': 4.0, 'text': 'Here'},
      ]};
      final runtime = ExtensionRuntime(
        package(sources: {
          'main.lua': '''
          local util = require("util")
          count = 0                       -- this file's own: util.lua has another
          function opened() count = count + 1 print("opened", util.count, curator.name, curator.api) end
          function items()
            local out = {}
            for i, note in ipairs(curator.data().notes) do out[i] = {at = note.at, label = note.text} end
            return out
          end
          function add(at)
            local data = curator.data()
            table.insert(data.notes, {at = at, text = curator.tr("{n} notes", {n = #data.notes + 1})})
            curator.save("Add Note")
          end
          function broken() local nothing = nil return nothing.field end
        ''',
          'util.lua': 'count = "util\'s"\nfunction place(q) return score.format(q, true) end\n',
        }, wires: [
          ['project.opened', 'main.lua#opened'],
          ['lane.items', 'main.lua#items'],
          ['lane.add', 'main.lua#add'],
          ['lane.open', 'main.lua#broken'],
        ]),
        host,
      );
      expect(runtime.problems, isEmpty);
      expect(host.problems, isEmpty);
      runtime.fire('project', 'opened');
      expect(host.printed, ['opened\tutil\'s\tNotes\t1']);
      expect(runtime.wired('lane', 'items') && !runtime.wired('lane', 'move') && !runtime.wired('nothing', 'here'), isTrue);

      runtime.fire('lane', 'add', args: [8.0]);
      expect(host.saved, ['Add Note']);
      expect(host.data, {'notes': [
        {'at': 4.0, 'text': 'Here'},
        {'at': 8.0, 'text': '2 条笔记'},
      ]});
      expect(jsonEncode(host.data), contains('"at":8.0'), reason: 'a place stays a fraction in the file');
      final items = runtime.ask('lane', 'items') as LuaTable;
      expect([for (final item in items.array) ((item as LuaTable)['at'], item['label'])], [(4.0, 'Here'), (8.0, '2 条笔记')]);

      // Undo puts other data under it: the next read is of that.
      host
        ..data = {'notes': <Object?>[]}
        ..revision += 1;
      expect((runtime.ask('lane', 'items') as LuaTable).length, 0);
      expect(runtime.lua.run('return require("util").place(4), curator.has("score.bars"), curator.has("socket:lane.items"), curator.has("score.telepathy")'), ['2', true, true, false]);

      // An error is reported with where it is, and the extension goes on.
      expect(runtime.fire('lane', 'open', args: [1]), isNull);
      expect((host.problems.single.file, host.problems.single.line, host.problems.single.where), ('main.lua', 14, 'lane.open'));
      expect(host.problems.single.message, "main.lua:14: attempt to index a nil value (local 'nothing')");
      // One that draws every frame says so once.
      host.problems.clear();
      runtime
        ..fire('lane', 'open', quiet: true)
        ..fire('lane', 'open', quiet: true);
      expect(host.problems, hasLength(1));
    }

    // What is wrong with an extension’s files is listed, not thrown.
    {
      final host = TestHost();
      final runtime = ExtensionRuntime(
        package(sources: {
          'main.lua': 'function opened( end',
          'other.lua': 'function there() end',
        }, wires: [
          ['project.opened', 'main.lua#opened'],
          ['project.changed', 'other.lua#missing'],
          ['lane.items', 'gone.lua#items'],
        ]),
        host,
      );
      expect([for (final p in runtime.problems) p.message], [
        "main.lua:1: <name> expected near 'end'",
        'The connector names gone.lua, which isn’t in the extension.',
        'other.lua has no function missing (wired to project.changed).',
      ]);
      expect(runtime.fire('project', 'opened'), isNull);
      expect([
        for (final f in Lua.functionsIn('local M = {}\nfunction M.draw(g, frame) end\nfunction opened() end\nM.items = function(...) end\nfunction M:method() end\nlocal function hidden() end\nreturn M'))
          '${f.name}(${f.parameters.join(', ')}) at ${f.line}',
      ], ['draw(g, frame) at 2', 'opened() at 3', 'items(...) at 4']);
    }

    // What Curator adds to Lua: text as people write it, rounding, a snippet run, what a host lacks.
    {
      final host = TestHost();
      final runtime = ExtensionRuntime(package(), host);
      Object? value(String code) => runtime.run('return $code').firstOrNull;
      // Every kind of space, as Dart's \\s and trim() take them: a no-break space, an ideographic one.
      expect(value(r'text.squeeze("  A\u{A0}\u{3000} B\n\tC  ")'), 'A B C');
      expect(value(r'text.trim("\u{85} x \u{85}")'), 'x');
      expect(value('text.upper("où é")'), 'OÙ É');
      expect(value('#text.lines("a\\r\\nb\\nc")'), 3);
      expect([value('math.round(2.5)'), value('math.round(-2.5)'), value('math.round(0.49999999999999994)'), value('math.round(7)')], [3, -3, 0, 7]);
      // A place stays a fraction once it is one: saved as 4.0, not 4.
      expect(LuaJson.fromLua(runtime.run('return {4 + 0.0, 4}').first, where: 'data').toString(), '[4.0, 4]');
      // A table held twice by each of many in turn is refused before it is written out 2^n times.
      expect(() => LuaJson.fromLua(runtime.run('local t = {1} for i = 1, 40 do t = {a = t, b = t} end return t').first), throwsA(isA<LuaError>().having((e) => e.message, 'message', contains('too much to save'))));
      // The list has `ui`, but this host gives none: an extension can ask before using it.
      expect([value('curator.has("ui.form")'), value('curator.has("text.squeeze")'), value('curator.has("socket:lane.items")'), value('curator.has("nothing.here")')],
          [false, true, true, false]);
      expect(() => runtime.run('error("no", 0)'), throwsA(isA<LuaError>().having((e) => e.message, 'message', 'no')));
      // As Dart clamps: a zero below zero is zero, what isn't a number is the highest.
      expect([value('math.clamp(5, 0, 3)'), value('math.clamp(-1, 0.5, 3)'), value('math.clamp(2, 0, 3)'), value('math.clamp(0/0, 0, 3)'), value('1 / math.clamp(-0.0, 0.0, 1.0)')],
          [3, 0.5, 2, 3, double.infinity]);
      expect(() => runtime.run('return math.clamp(1, 3, 0)'), throwsA(isA<LuaError>()));
      // What Curator's own functions give is paid for in steps as what Lua's give is: a text
      // made of a long one a thousand times isn't kept a thousand times.
      expect(() => runtime.lua.run('kept = {}\nlocal s = ("x"):rep(64000)\nwhile true do kept[#kept + 1] = text.upper(s) end', steps: 4000), throwsA(isA<LuaLimit>()));
      expect(runtime.lua.run('return #kept').single, lessThan(5));
      // A text that means two things, by its context; without one for it, as tr gives it.
      expect([value('curator.tr("Key")'), value('curator.tr_in("music", "Key")'), value('curator.tr_in("door", "Key")'), value('curator.tr_in("music", "{n} notes", {n = 2})')],
          ['键', '调', '键', '2 条笔记']);
      // The language is the interface's as it is now: changed while the extension runs, it is
      // the new one, as what curator.tr gives is.
      expect(value('curator.language'), 'zh-Hans');
      host.language = 'ja';
      expect([value('curator.language'), value('curator.tr("Key")')], ['ja', 'Key']);
      host.language = 'zh-Hans';
    }

    // What Lua gives the app: a colour, the music of a score.
    {
      final lua = Lua();
      Object? value(String code) => lua.call(lua.load('return $code', chunk: 'test'), const [], 100000).firstOrNull;
      expect(luaColor('#3366cc'), const ui.Color(0xFF3366CC));
      expect(luaColor('#3366cc80'), const ui.Color(0x803366CC));
      expect(luaColor(value('{r = 1, g = 0.5, b = 0}')), const ui.Color.from(alpha: 1, red: 1, green: 0.5, blue: 0));
      expect(luaColor(value('{0.25, 2, -1, 0.5}')), const ui.Color.from(alpha: 0.5, red: 0.25, green: 1, blue: 0));
      expect([luaColor('blue'), luaColor('#12'), luaColor(value('{r = 1}')), luaColor(null), luaColor(7)], everyElement(isNull));

      const xml = '<score-partwise><part id="P1"><measure><attributes><divisions>1</divisions><key><fifths>-1</fifths><mode>minor</mode></key></attributes>'
          '<note><pitch><step>D</step><octave>4</octave></pitch><duration>2</duration></note>'
          '<note><chord/><pitch><step>F</step><octave>4</octave></pitch><duration>2</duration></note></measure>'
          '<measure><attributes><key><fifths>2</fifths></key></attributes><note><pitch><step>D</step><octave>4</octave></pitch><duration>4</duration><tie type="stop"/></note></measure></part></score-partwise>';
      final music = scoreMusicTable(readScoreMusic(xml, [0, 2, 6]));
      expect(LuaJson.fromLua(music).toString(),
          '{notes: [{from: 0.0, to: 2.0, pitch: 62, tied: false, chord: false, part: P1, staff: 1, voice: 1}, {from: 0.0, to: 2.0, pitch: 65, tied: false, chord: true, part: P1, staff: 1, voice: 1}, '
          '{from: 2.0, to: 6.0, pitch: 62, tied: true, chord: false, part: P1, staff: 1, voice: 1}], keys: [{bar: 1, fifths: -1, minor: true}, {bar: 2, fifths: 2}], bars: [0.0, 2.0, 6.0]}');
    }

    // What is wrong with an extension as written is found without running it.
    {
      String said(ExtensionPackage p) => [for (final x in checkExtension(p)) '${x.warning ? 'warning' : 'error'} ${x.file}${x.line == null ? '' : ':${x.line}'} ${x.message}'].join('\n');
      // As it should be: only the node of a later Curator's is said, as a warning.
      final fine = said(package(wires: [
        ['project.opened', 'main.lua#opened'],
      ]));
      expect(fine, 'warning connect.json This Curator has no “from-the-future” socket (hologram).');

      final broken = said(package(sources: {
        'main.lua': 'local M = {}\nfunction M.items() return {} end\nM.made = function() end\nreturn M\n',
        'bad.lua': 'local x = 1\nlocal y = = 2\n',
      }, wires: [
        ['lane.items', 'main.lua#items'],
        ['lane.add', 'main.lua#made'],
        ['lane.open', 'main.lua#nowhere'],
        ['lane.fly', 'main.lua#items'],
        ['ghost.run', 'main.lua#items'],
        ['project.opened', 'gone.lua#opened'],
        ['project.changed', 'bad.lua#changed'],
      ]));
      expect(broken, contains('error bad.lua:2 '));
      expect(broken, contains('error main.lua main.lua has no function nowhere (wired to lane.open).'));
      expect(broken, isNot(contains('function made')), reason: 'a function made another way is in the file');
      expect(broken, contains('warning connect.json A “lane” socket has no port fly here (lane.fly).'));
      expect(broken, contains('error connect.json ghost.run is wired, but there is no node ghost.'));
      expect(broken, contains('error connect.json project.opened is wired to gone.lua, which isn’t in the extension.'));
      expect(broken, isNot(contains('changed')), reason: 'a file that doesn’t read says so once');

      // A second project socket, and a later API level.
      final p = package();
      final twice = ExtensionPackage(
        manifest: {...p.manifest, 'api': ExtensionApi.level + 1},
        graph: ConnectorGraph.fromJson({
          'nodes': [
            {'id': 'project', 'type': 'project', 'at': [0, 0]},
            {'id': 'again', 'type': 'project', 'at': [0, 0]},
          ],
          'wires': const [],
        }),
        sources: p.sources,
      );
      expect(said(twice), 'warning extension.json It needs API level ${ExtensionApi.level + 1}; this Curator has ${ExtensionApi.level}.\n'
          'error connect.json An extension has one “project” socket (again is a second).');
    }

    // Every socket and function of the API says what it is.
    {
      for (final s in ExtensionApi.sockets) {
        expect(s.summary, isNotEmpty, reason: s.type);
        for (final p in s.ports) {
          expect(p.signature, startsWith('${p.name}('), reason: '${s.type}.${p.name}');
          expect(p.since, lessThanOrEqualTo(ExtensionApi.level));
        }
      }
      for (final l in ExtensionApi.libraries) {
        for (final f in l.functions) {
          expect(f.name, startsWith('${l.name}.'));
          expect(f.signature, startsWith(f.name), reason: f.name);
          expect(f.summary, isNotEmpty, reason: f.name);
        }
      }
      // What the runtime gives is what the list says, both ways.
      final runtime = ExtensionRuntime(package(), TestHost());
      for (final l in ExtensionApi.libraries) {
        final table = runtime.lua.globals[l.name];
        if (table is! LuaTable) continue; // the editor's own, not here
        for (final f in l.functions) {
          if (f.editor) continue; // the editor's own, not here
          expect(table[f.name.substring(l.name.length + 1)], isA<LuaFunction>(), reason: '${f.name} is listed but missing');
        }
        if (l.addsTo) continue; // Lua's own library: only what Curator adds is listed
        for (final key in table.hashKeys) {
          if (table[key] is LuaFunction) expect(ExtensionApi.has('${l.name}.$key'), isTrue, reason: '${l.name}.$key is there but not listed');
        }
      }
    }

    // A .cgp is read as it was written; what is wrong with one is said without running it.
    {
      final p = plugin();
      final back = PluginPackage.read(p.write());
      expect(back, p);
      expect(p.write(), back.write(), reason: 'the same package, the same bytes');
      expect((back.id, back.name, back.version, back.api), ('com.example.hello', 'Hello', '2.0.0', 1));
      expect(back.manifest['later'], 'kept');
      expect(back.sources.keys, unorderedEquals(['main.lua', 'util/words.lua']));
      expect(back.copyWith(sources: {'main.lua': '-- other'}) == p, isFalse);
      expect(() => PluginPackage.read(Uint8List.fromList([1, 2, 3])), throwsFormatException);
      expect(() => PluginPackage.read(package().write()), throwsFormatException, reason: 'an extension is no plugin');
      expect(() => ExtensionPackage.read(p.write()), throwsFormatException, reason: 'nor a plugin an extension');
      expect(() => PluginPackage.fromFiles({'plugin.json': Uint8List.fromList(utf8.encode('{"id": "Bad Id"}'))}), throwsFormatException);
      expect(checkPlugin(p), isEmpty);
      expect(checkPlugin(PluginPackage.read(PluginPackage.blank(id: 'user.new', name: 'New').write())), isEmpty);
      final wrong = checkPlugin(p.copyWith(manifest: {...p.manifest, 'api': 9}, sources: {'other.lua': 'local x =\n= 2'}));
      expect([for (final w in wrong) (w.file, w.line, w.warning)], [('plugin.json', null, true), ('plugin.json', null, false), ('other.lua', 2, false)]);
    }

    // A key as a plugin writes one.
    {
      expect(PluginKey.parse('cmd+shift+K'), const PluginKey('k', command: true, shift: true));
      expect(PluginKey.parse(' Option + Return ').toString(), 'alt+enter');
      expect(PluginKey.parse('ctrl+,').toString(), 'ctrl+,');
      expect(PluginKey.parse('f5').toString(), 'f5');
      expect([for (final bad in ['', 'cmd+', 'cmd+cmd+k', 'hyper+k', 'cmd+kk', '+']) PluginKey.parse(bad)], everyElement(isNull));
    }

    // A plugin runs: main.lua once, its commands added, the app’s own changed, events heard.
    {
      final host = PluginTestHost();
      final runtime = PluginRuntime(plugin(), host);
      expect(runtime.problems, isEmpty);
      expect(host.problems, isEmpty);
      expect(host.printed, ['started\tHello\t1\tzh-Hans']);
      expect([for (final c in runtime.commands) (c.id, c.title, c.menu.join('/'), c.key?.toString(), c.toolbar, c.before, c.after)], [
        ('count-bars', 'Count Bars…', 'View', 'cmd+shift+b', true, null, 'findPhrase'),
        ('greet', 'Greet', 'Tools/People', null, false, null, null),
      ]);
      final count = runtime.command('Count Bars...')!, greet = runtime.command('greet')!;
      expect(runtime.translate(count.title), '数小节…');
      expect(runtime.canRun(count), isFalse, reason: 'no score is open');
      expect(runtime.canRun(greet) && runtime.isChecked(greet), isTrue);
      expect(runtime.perform(greet, ['you']), isTrue);
      expect(host.printed.last, 'hello\tyou');
      // The app’s own commands, changed: by id or by title, three dots for an ellipsis.
      expect(runtime.hidden, {'exportWeb'});
      expect(runtime.titles, {'exportVideo': 'Make a Movie…'});
      expect(runtime.keys, {'save': const PluginKey('s', command: true, alt: true), 'warp': null});
      expect(runtime.wraps.keys, ['close']);
      final changes = host.changes;
      expect(changes, greaterThan(0));
      // Events: heard until off() is called; one listener failing leaves the next told.
      expect(runtime.listens('project.opened') && !runtime.listens('project.saved'), isTrue);
      runtime.emit('project.opened', [LuaTable.map({'name': 'Demo'})]);
      expect(host.printed.last, 'opened\tDemo');
      expect(host.problems.single.message, contains('first listener'));
      expect(host.problems.single.where, 'project.opened');
      host.problems.clear();
      runtime.run('require("main").stop()'); // a file’s globals are its own
      expect(runtime.listens('project.opened'), isTrue, reason: 'the failing one still listens');
      runtime.emit('project.opened', [LuaTable.map({'name': 'Again'})]);
      expect(host.printed.last, 'opened\tDemo');
      // A command added again by its id replaces it; one removed is gone.
      runtime.run('app.command{id = "greet", title = "Greet Again", run = function() end} app.remove("count-bars")');
      expect([for (final c in runtime.commands) (c.id, c.title)], [('greet', 'Greet Again')]);
      expect(host.changes, greaterThan(changes));
      // app.refresh says so too: what its commands hang on changed where the app can't know.
      final before = host.changes;
      runtime.run('app.refresh()');
      expect(host.changes, before + 1);
      runtime.run('app.show("exportWeb") app.rename("Export Video...", nil) app.wrap("close", nil)');
      expect(runtime.hidden.isEmpty && runtime.titles.isEmpty && runtime.wraps.isEmpty, isTrue);
      // What a plugin gets wrong says so, where it is written.
      for (final (code, message) in [
        ('app.command{run = function() end}', 'needs a title'),
        ('app.command{title = "X"}', 'needs run'),
        ('app.command{title = "Save", id = "save", run = function() end}', 'of the app’s own'),
        ('app.command{title = "X", key = "cmd+nothing", run = function() end}', 'is not a key'),
        ('app.command{title = "X", icon = "unicorn", run = function() end}', "no icon 'unicorn'"),
        ('app.hide("no such thing")', "no command 'no such thing'"),
        ('app.rebind("undo", "cmd+u")', 'keeps its key'),
        ('app.wrap("greet", function() end)', 'only the app’s own'),
        ('app.on("project.exploded", function() end)', "no event 'project.exploded'"),
        ('curator.data()', 'attempt to call a nil value'),
      ]) {
        expect(() => runtime.run(code), throwsA(isA<LuaError>().having((e) => e.message, 'message', contains(message))), reason: code);
      }
      expect(runtime.run('return curator.has("app.command"), curator.has("event:project.saved"), curator.has("command:Export Video..."), curator.has("setting:theme"), curator.has("curator.data"), curator.has("ui.form")'),
          [true, true, true, true, false, false], reason: 'ui is the app’s to give: this host has none');
      // A plugin whose main.lua fails says so and adds nothing more; one without it says that.
      final broken = PluginTestHost();
      expect(PluginRuntime(plugin(main: 'app.command{title = "Kept", run = function() end}\nerror("stop here")'), broken).commands.single.title, 'Kept');
      expect((broken.problems.single.file, broken.problems.single.line, broken.problems.single.message), ('main.lua', 2, 'main.lua:2: stop here'));
      expect(PluginRuntime(plugin().copyWith(sources: const {'other.lua': ''}), PluginTestHost()).problems.single.message, contains('no src/main.lua'));
    }

    // The plugin API as it is described: every entry said, what the runtime gives listed.
    {
      expect({for (final c in PluginApi.commands) c.id}, hasLength(PluginApi.commands.length));
      expect(PluginApi.command('Export Video...')!.id, 'exportVideo');
      for (final l in PluginApi.libraries) {
        expect(l.summary, isNotEmpty, reason: l.name);
        for (final f in l.functions) {
          expect(f.name, startsWith('${l.name}.'));
          expect(f.signature, startsWith(f.name), reason: f.name);
          expect(f.summary, isNotEmpty, reason: f.name);
          expect(f.since, lessThanOrEqualTo(PluginApi.level));
        }
      }
      final runtime = PluginRuntime(plugin(), PluginTestHost());
      for (final name in ['curator', 'score', 'text']) {
        final table = runtime.lua.globals[name] as LuaTable, l = PluginApi.libraries.firstWhere((l) => l.name == name);
        for (final f in l.functions) {
          expect(table[f.name.substring(name.length + 1)], isA<LuaFunction>(), reason: '${f.name} is listed but missing');
        }
        for (final key in table.hashKeys) {
          if (table[key] is LuaFunction) expect(PluginApi.has('$name.$key'), isTrue, reason: '$name.$key is there but not listed');
        }
      }
      // The engine gives the part of `app` that keeps what a plugin adds; the app the rest.
      final app = runtime.lua.globals['app'] as LuaTable;
      for (final key in app.hashKeys) {
        expect(PluginApi.has('app.$key'), isTrue, reason: 'app.$key is there but not listed');
      }
      final docs = PluginApi.docs('# Writing a plugin\n');
      expect(docs, allOf(contains('`app.command(spec) → id`'), contains('`"project.opened"`'), contains('`exportVideo`: Export Video…'), contains('`score.bars() → list`')));
      expect(docs, isNot(contains('score.music')), reason: 'the editor’s own');
      expect((PluginApi.toJson()['commands'] as List).length, PluginApi.commands.length);
    }

    // Cura reaches Curator through its tools alone: what it reads, merges, runs and is refused, a
    // prompt with a plan, a helper and a question, room made, a stop, each wire's turns.
    {
      final host = CuraTestHost(), system = CuraTools.system(host);
      expect(system, allOf(contains('- display*: transition'), contains('Also: pdf. '), isNot(contains('- pdf')), contains('in one turn, 8 at most: ')));
      // The skills: listed in the system text, each read whole when it fits; counted as read skill.
      expect(system, contains('\n\nSkills, a recipe each for a kind of task (read skill <name>): read the one that fits before you begin.\n'
          '- tidy: tidying the display\n\nHow to work:'));
      final skilled = CuraTools(host);
      expect([await skilled.read('skill tidy'), await skilled.read('?')], ['transition 0.3\nbarNumbers true', contains('\nskills: tidy\nhelp: ')]);
      await expectLater(skilled.read('skill neat'), throwsA(isA<FormatException>().having((e) => e.message, 'message', 'there is no skill "neat": read ?')));
      expect(skilled.useOf((id: 'x', name: 'read', args: {'at': 'skill tidy'})), (tool: 'read', area: 'skill'));
      for (final s in LaneScriptApi.statements) {
        expect(system, contains(s.syntax));
      }
      expect([for (final t in CuraTools.tools) t.name], ['read', 'write', 'run', 'plan', 'agent', 'ask']);
      expect(CuraTools.toolsFor(), CuraTools.tools, reason: "a project's without code as they were");
      expect({for (final c in PluginApi.commands) c.id}.containsAll(CuraTools.commands), isTrue);
      expect(CuraTools.commands.intersection({'save', 'open', 'exportVideo', 'paste', 'undo', 'settings'}), isEmpty, reason: 'nothing past the project');

      var ids = 0;
      Map<String, Object?> using(List<(String, Map<String, Object?>)> calls, {List<Map<String, Object?>> before = const [], int input = 10}) => {
            'content': [
              ...before,
              for (final (name, input) in calls) {'type': 'tool_use', 'id': 'u${ids++}', 'name': name, 'input': input},
            ],
            'stop_reason': 'tool_use',
            'usage': {'input_tokens': input, 'output_tokens': 5},
          };
      Map<String, Object?> said(String text, {int input = 10}) => {
            'content': [
              {'type': 'text', 'text': text},
            ],
            'stop_reason': 'end_turn',
            'usage': {'input_tokens': input, 'cache_read_input_tokens': 4, 'output_tokens': 5},
          };
      List<dynamic> results(Map<String, dynamic> body) => (body['messages'] as List).last['content'] as List;
      String strip(Object? json) => jsonEncode(json).replaceAll(',"cache_control":{"type":"ephemeral"}', '');

      final bodies = <Map<String, dynamic>>[], events = <CuraEvent>[];
      final session = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', budget: 2000, onEvent: events.add, post: scripted([
        using([
          ('read', {'at': 'display/firstBar'}),
          ('read', {'at': '?'}),
          ('read', {'at': 'help lanes'}),
          ('plan', {'steps': 'Read\nWrite'}),
        ], before: [
          {'type': 'thinking', 'thinking': '', 'signature': 's1'},
        ]),
        using([
          ('write', {'at': 'display', 'data': 'firstBar 0\nbarNumbers none'}),
          ('write', {'at': 'display', 'data': 'firstBar 2.5'}),
          ('write', {'at': 'pdf', 'data': 'pages 1'}),
          ('run', {'lang': 'lanes', 'code': 'shw "Flute 1"'}),
          ('run', {'lang': 'lua', 'code': 'print(io, os.execute, debug, app, project, ui)\nx = "kept"\nreturn "first " .. cura.read("display").firstBar'}),
          ('run', {'lang': 'cmd', 'code': 'selectAll\nsave'}),
          ('read', {'at': 'display/colour'}),
        ]),
        using([
          ('agent', {'task': 'Say how many lanes there are'}),
          ('ask', {'question': 'Strings or winds?', 'choices': ['Strings', 'Winds']}),
        ]),
        using([
          ('write', {'at': 'display', 'data': 'firstBar 5'}),
          ('run', {'lang': 'lua', 'code': 'string.upper = nil return x'}),
        ]),
        said('One lane.'),
        said('Done.', input: 3000),
        using([
          ('read', {'at': 'lanes'}),
        ]),
        using([
          ('run', {'lang': 'lua', 'code': 'return x .. string.upper("!")'}),
        ]),
        said('Kept.', input: 3000),
        {'content': [], 'stop_reason': 'max_tokens', 'usage': {'input_tokens': 10, 'output_tokens': 5}},
        said('Third.'),
      ], bodies));
      expect(await session.send('Tidy the display'), (text: 'Done.', end: CuraEnd.done));
      expect(bodies, hasLength(6));
      expect(bodies[0]['system'][0]['cache_control'], {'type': 'ephemeral'});
      expect(bodies[0]['tools'][0]['input_schema'], CuraTools.tools[0].parameters);
      // The first prompt comes with the project as it is: what the first reads would give.
      const brief = "[the project as it is now, as read gives it but for line numbers: work from it, and read only what isn't here]\n"
          '=== lanes ===\nshow "Flute 1" 1-2\nhelp: lanes, lua, engraving, commands';
      expect(bodies[0]['messages'], [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': '$brief\n\n[now] Test · 3 bars\n\nTidy the display', 'cache_control': {'type': 'ephemeral'}},
          ],
        },
      ]);
      // What was read: a field, the areas and topics, a long help a page at a time; the plan kept.
      var r = results(bodies[1]);
      expect([for (final x in r) x['content']], [
        'firstBar 1',
        allOf(contains('display*: '), contains('pdf: '), endsWith('help: lanes, lua, engraving, commands')),
        allOf(contains('- `show <lanes>'), contains('\n[lines 1-')),
        'ok',
      ]);
      expect(r.last['cache_control'], isNotNull, reason: 'the cache mark moves on');
      expect(bodies[1]['messages'][0]['content'][0]['cache_control'], {'type': 'ephemeral'}, reason: 'the prompt keeps its mark');
      expect(bodies[1]['messages'][1]['content'][0], {'type': 'thinking', 'thinking': '', 'signature': 's1'}, reason: 'sent back as it came');
      expect((r[2]['content'] as String).length, lessThanOrEqualTo(session.tools.most));
      expect(session.plan, 'Read\nWrite');
      // What was written and run: merged, refused, its problems by line; Lua that reads and changes nothing.
      r = results(bodies[2]);
      expect([for (final x in r) x['content']], [
        'ok',
        'display.firstBar: not a whole number',
        "pdf can't be written",
        startsWith('Line 1: '),
        'nil\tnil\tnil\tnil\tnil\tnil\nfirst 0',
        "save isn't Cura's to run: read help commands",
        'there is no display/colour',
      ]);
      expect([for (final x in r) x['is_error'] ?? false], [false, true, true, true, false, true, true]);
      expect(host.store['display'], {'transition': 0.3, 'firstBar': 0});
      expect([host.scripts, host.commands], [['shw "Flute 1"'], isEmpty]);
      // A helper: the same cached system and tools, a fresh context, its own Lua globals, and only reading.
      expect([bodies[3]['system'], bodies[3]['tools']], [bodies[0]['system'], bodies[0]['tools']]);
      expect(bodies[3]['messages'], hasLength(1));
      expect(bodies[3]['messages'][0]['content'][0]['text'], allOf(startsWith('$brief\n\n[helper] '), contains(' Change nothing.'), endsWith('\n\nSay how many lanes there are')), reason: 'the project as it is too');
      expect([for (final x in results(bodies[4])) x['content']], ['this helper changes nothing: report what to change', 'nil']);
      expect([for (final x in results(bodies[5])) x['content']], ['One lane.', 'answer: Strings']);
      expect([host.asked.single.$1, host.asked.single.$2], ['Strings or winds?', ['Strings', 'Winds']]);
      expect(strip(bodies[5]['messages']), startsWith(strip(bodies[2]['messages']).replaceFirst(RegExp(r']$'), '')), reason: 'a run only adds');
      expect((host.begun, host.ended), (1, 1));
      expect({for (final e in events) e.kind}, containsAll([CuraEventKind.said, CuraEventKind.called, CuraEventKind.plan, CuraEventKind.asked, CuraEventKind.report]));
      expect([for (final e in events) if (e.kind == CuraEventKind.report) (e.depth, e.text, e.end)], [(1, 'One lane.', CuraEnd.done)],
          reason: "the report as the user reads it: the helper's words, how its run ended told apart");
      // What each call used, as the app counts Cura's most used: areas the host has, help, run's languages.
      expect({for (final e in events) if (e.use case (:final tool, :final area)) '$tool ${area ?? ''}'.trim()},
          {'read display', 'read help', 'plan', 'write display', 'write pdf', 'run lanes', 'run lua', 'run cmd', 'agent', 'ask'});
      expect(CuraTools(host).useOf((id: 'x', name: 'read', args: {'at': 'nowhere/x'})), (tool: 'read', area: null));
      expect(CuraTools(host).useOf((id: 'x', name: 'shell', args: const {})), isNull);
      // Half an emoji (Lua's string.sub, a cut) goes out as U+FFFD, never as \ud83d, which a provider refuses as JSON.
      final emoji = '😀', half = emoji.substring(0, 1);
      expect([CuraWire.whole({'a$half': ['x$emoji', 'y$half', '${emoji.substring(1)}z', '$half$emoji']}), CuraTools.clip('ab$emoji', 3)],
          [{'a\uFFFD': ['x$emoji', 'y\uFFFD', '\uFFFDz', '\uFFFD$emoji']}, 'ab']);
      expect([CuraTools(host).useOf((id: 'x', name: 'read', args: {'at': '/display/firstBar'})), CuraTools(host).useOf((id: 'x', name: 'write', args: {'at': '?'}))],
          [(tool: 'read', area: 'display'), (tool: 'write', area: null)]);
      expect([session.used.input > 3000, session.used.cached, session.busy], [isTrue, 8, isFalse]);

      // The next prompt past the budget asks for the conversation summed up first: the same system text, tools and history,
      // read from the cache, the ask after them. A summary that calls a tool instead fails: room made as before, results
      // spent, thinking dropped; Lua's globals still there.
      expect(await session.send('Again'), (text: 'Kept.', end: CuraEnd.done));
      expect([bodies[6]['system'], bodies[6]['tools'], (bodies[6]['messages'] as List).last['content'].last['text']], [bodies[0]['system'], bodies[0]['tools'], CuraSession.compactAsk]);
      expect(strip(bodies[6]['messages']), startsWith(strip(bodies[5]['messages']).replaceFirst(RegExp(r']$'), '')), reason: 'the history read from the cache');
      expect(bodies[7]['messages'][2]['content'][2]['content'], startsWith('[spent: read, '));
      expect(jsonEncode(bodies[7]), isNot(contains('signature')));
      expect(bodies[7]['messages'][0]['role'], 'user');
      expect(results(bodies[8]).single['content'], 'kept!', reason: 'a helper’s Lua is a world of its own');
      expect(session.turns.where((t) => t.role == CuraRole.user), hasLength(2));
      // And the next past it again, its summary cut off: the oldest run a line, the latest kept.
      expect(await session.send('Third'), (text: 'Third.', end: CuraEnd.done));
      expect(bodies[10]['messages'][0]['content'][0]['text'], '[earlier: "Tidy the display" -> "Done."]');
      expect(session.turns.where((t) => t.role == CuraRole.user), hasLength(2));
      expect((bodies[10]['messages'] as List).last['content'].last['text'], startsWith('$brief\n\n[now] '), reason: 'what it was given went with the run: all of it again');
      expect((bodies[7]['messages'] as List).last['content'].last['text'], startsWith('[now] '), reason: 'nothing changed: nothing given');
      expect(events.where((e) => e.kind == CuraEventKind.compacted), isEmpty);

      // A summary that comes: in place of the conversation, the project given whole again with the prompt; within a run past
      // an eighth again of the budget too, the prompt under way after it and the run going on; a helper's never.
      final summed = <Map<String, dynamic>>[], told = <CuraEvent>[];
      final roomier = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', budget: 1500, onEvent: told.add, post: scripted([
        said('First done.', input: 1600),
        said('Asked: first. Changed: nothing.'),
        using([
          ('read', {'at': 'lanes'}),
        ], input: 1800),
        said('Asked: first, second. Under way: second, lanes read.'),
        said('Second done.'),
      ], summed));
      await roomier.send('First');
      expect(await roomier.send('Second'), (text: 'Second done.', end: CuraEnd.done));
      expect([summed, (summed[1]['messages'] as List).last['content'].last['text']], [hasLength(5), CuraSession.compactAsk]);
      expect(summed[2]['messages'], [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': '[the conversation so far, summed up]\nAsked: first. Changed: nothing.'},
            {'type': 'text', 'text': '$brief\n\n[now] Test · 3 bars\n\nSecond', 'cache_control': {'type': 'ephemeral'}},
          ],
        },
      ]);
      final within = (summed[3]['messages'] as List).last['content'] as List;
      expect([within.first['type'], within.last['text']], ['tool_result', CuraSession.compactAsk], reason: 'the ask after the results');
      expect([for (final b in summed[4]['messages'].single['content']) b['text']], [
        '[the conversation so far, summed up]\nAsked: first, second. Under way: second, lanes read.',
        '$brief\n\n[now] Test · 3 bars\n\n[still under way: go on from the summary] Second',
      ]);
      expect([for (final e in told) if (e.kind == CuraEventKind.compacted) e.depth], [0, 0]);
      // A stop while it is summed up: nothing more asked, the run stopped.
      late final CuraSession halting;
      final halted = <Map<String, dynamic>>[], halts = scripted([said('One.', input: 1600), said('Summary.')], halted);
      halting = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', budget: 1500, post: (body) {
        if (jsonEncode(body).contains('[compact]')) halting.stop();
        return halts(body);
      });
      await halting.send('One');
      expect([(await halting.send('Two')).end, halted.length], [CuraEnd.stopped, 2]);
      expect(halting.turns.first.prompt, 'One', reason: 'not summed up');
      // Summed up for a run's last request: that it is the last still said; not to the next prompt, the request cut off.
      final lasting = <Map<String, dynamic>>[];
      final last = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', budget: 1500, post: scripted([
        for (var i = 1; i < CuraSession.steps - 1; i++)
          using([
            ('read', {'at': 'lanes'}),
          ]),
        using([
          ('read', {'at': 'lanes'}),
        ], input: 2400),
        said('Summary.'),
        {'content': [], 'stop_reason': 'max_tokens', 'usage': {'input_tokens': 10, 'output_tokens': 5}},
        said('Done.'),
      ], lasting));
      await last.send('Long');
      expect([lasting.length, (lasting.last['messages'] as List).last['content'].last['text']],
          [CuraSession.steps + 1, endsWith('[still under way: go on from the summary] Long\n\n[1 request left: finish, or say what is left.]')]);
      await last.send('Next');
      expect(jsonEncode(lasting.last), allOf(contains('[still under way: go on from the summary] Long'), isNot(contains('request left'))));

      // A stop: the question unanswered, the calls after it not made, no more requests.
      final stopped = <Map<String, dynamic>>[];
      late final CuraSession other;
      host.answer = (q) {
        other.stop();
        return null;
      };
      other = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', post: scripted([
        using([
          ('ask', {'question': 'Which?'}),
          ('read', {'at': 'lanes'}),
        ]),
      ], stopped));
      expect((await other.send('Pick')).end, CuraEnd.stopped);
      expect([for (final x in other.turns.last.results) (x.content, x.error)], [('no answer', false), ('stopped by the user', true)]);
      expect(stopped, hasLength(1));
      other.clear();
      expect(other.turns, isEmpty);
      host.answer = null;

      // Helpers that only read run three at a time; one that writes, alone.
      var now = 0;
      final open = <int>[], crowded = scripted([
        using([
          for (final t in ['a', 'b', 'c', 'd']) ('agent', {'task': t}),
          ('agent', {'task': 'w', 'writes': true}),
        ]),
        for (final t in ['a', 'b', 'c', 'd', 'w']) said(t),
        said('Done.'),
      ], []);
      final crowd = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', post: (body) async {
        open.add(++now);
        await Future<void>.delayed(Duration.zero);
        final reply = await crowded(body);
        now--;
        return reply;
      });
      await crowd.send('Go');
      expect(open, [1, 1, 2, 3, 1, 1, 1]);
      expect([for (final x in crowd.turns[2].results) x.content], ['a', 'b', 'c', 'd', 'w']);

      // A run that ran out of room leaves no call unanswered for the next: its work goes, a line in its place.
      final roomy = <Map<String, dynamic>>[];
      final tight = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', budget: 300, post: scripted([
        using([
          ('read', {'at': 'lanes'}),
        ], before: [
          {'type': 'thinking', 'thinking': '', 'signature': 's2'},
        ], input: 1000),
        {'content': [], 'stop_reason': 'max_tokens', 'usage': {'input_tokens': 10, 'output_tokens': 5}},
        using([
          ('read', {'at': 'lanes'}),
        ]),
        said('ok'),
      ], roomy));
      expect((await tight.send('Look')).end, CuraEnd.room);
      expect(await tight.send('Go on'), (text: 'ok', end: CuraEnd.done));
      expect([for (final b in roomy.sublist(1, 3)) jsonEncode(b).contains('[compact]')], [true, true], reason: 'summed up within the run and at the next prompt; neither came');
      expect(jsonEncode(roomy[3]), allOf(isNot(contains('tool_use')), isNot(contains('signature')), contains('[that run stopped after: read lanes]')));
      // Its size counted with a character past ASCII as a token, as Chinese or Japanese comes to.
      expect([CuraTurn.user('abcd').size, CuraTurn.user('楽譜é').size, CuraTurn.results(const [(id: 'r', name: 'read', content: '音', error: false)]).size], [4, 12, 24]);

      // The user's settings: no helpers (no agent offered, none run), helpers that change nothing, their own instructions last.
      final plain = <Map<String, dynamic>>[];
      final alone = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', useHelpers: false, instructions: ' Answer in French. ', about: ' I conduct. ',
          prefs: (language: 'Japanese', detailed: true, askFirst: true), post: scripted([
        using([
          ('agent', {'task': 'x'}),
        ]),
        said('Non.'),
        using([
          ('write', {'at': 'display', 'data': 'firstBar 7'}),
          ('ask', {'question': 'Start at bar 7?', 'choices': ['Go ahead', 'Not now']}),
          ('write', {'at': 'display', 'data': 'firstBar 7'}),
        ]),
        using([
          ('write', {'at': 'display', 'data': 'firstBar 7'}),
        ]),
        said('Oui.'),
      ], plain));
      expect(await alone.send('Go'), (text: 'Non.', end: CuraEnd.done));
      expect([for (final t in plain[0]['tools'] as List) t['name']], ['read', 'write', 'run', 'plan', 'ask']);
      expect([alone.system.contains('(agent)'), system.contains('(agent)')], [false, true]);
      // Their preferences: the language and the length of answers, asked before a change; what they say about themselves before
      // their instructions. None: the system text as it was (the cache kept).
      expect(alone.system, allOf(contains('- Ask only what is the user\'s to decide. Answer in full, in Japanese: what changed'),
          contains('change the project or the app\'s settings, say in a line or two what you will change and ask (ask, choices "Go ahead"'),
          isNot(contains('Hand a helper')),
          endsWith("\n\nAbout the user, in their own words:\nI conduct.\n\nThe user's own instructions (they reach no further than your tools):\nAnswer in French.")));
      expect(system, allOf(endsWith("- Ask only what is the user's to decide. Answer briefly, in the user's language: what changed, and what you couldn't do."),
          isNot(contains('Go ahead'))));
      expect(results(plain[1]).single['content'], 'there is no tool agent');
      // Asked first: a change waits for the user's answer to a question, read in a turn before it.
      expect(await alone.send('Start at bar 7'), (text: 'Oui.', end: CuraEnd.done));
      expect([for (final r in [...results(plain[3]), ...results(plain[4])]) '${r['content']}'.split('.').first],
          ["not done: the user's setting is to be asked first", 'answer: Strings', "not done: the user's setting is to be asked first", 'ok']);
      expect((host.store['display'] as Map)['firstBar'], 7);
      // Explicit refusal ("Not now", "不要") keeps askFirst locked until the user agrees.
      {
        final declinedHost = CuraTestHost(), answers = ['Not now', '不要', 'Go ahead'];
        var ans = 0;
        declinedHost.answer = (_) => answers[ans++];
        final declinedBodies = <Map<String, dynamic>>[];
        final guarded = CuraSession(declinedHost, wire: CuraWire.anthropic, model: 'claude-test',
            prefs: (language: null, detailed: false, askFirst: true), post: scripted([
          using([('ask', {'question': 'Change?', 'choices': ['Go ahead', 'Not now']})]),
          using([('write', {'at': 'display', 'data': 'firstBar 9'}), ('ask', {'question': 'Sure?', 'choices': ['Go ahead', 'Not now']})]),
          using([('write', {'at': 'display', 'data': 'firstBar 9'}), ('ask', {'question': 'Now?', 'choices': ['Go ahead', 'Not now']})]),
          using([('write', {'at': 'display', 'data': 'firstBar 9'})]),
          said('Done.'),
        ], declinedBodies));
        expect(await guarded.send('Change'), (text: 'Done.', end: CuraEnd.done));
        expect([
          '${results(declinedBodies[2]).first['content']}'.split('.').first,
          '${results(declinedBodies[3]).first['content']}'.split('.').first,
          results(declinedBodies[4]).single['content'],
          (declinedHost.store['display'] as Map)['firstBar'],
        ], ["not done: the user's setting is to be asked first", "not done: the user's setting is to be asked first", 'ok', 9]);
      }
      // Step-1 stopped or errored prompt is dropped so the next prompt doesn't re-send it.
      {
        final retryHost = CuraTestHost(), retryBodies = <Map<String, dynamic>>[];
        late final CuraSession retry;
        var tries = 0;
        retry = CuraSession(retryHost, wire: CuraWire.anthropic, model: 'claude-test', post: (body) async {
          retryBodies.add(jsonDecode(jsonEncode(body)) as Map<String, dynamic>);
          if (++tries == 1) {
            retry.stop();
            return said('never');
          }
          if (tries == 2) throw StateError('network blip');
          return said('Safe.');
        });
        expect((await retry.send('Delete everything')).end, CuraEnd.stopped);
        await expectLater(retry.send('Also bad'), throwsStateError);
        expect(await retry.send('Count bars'), (text: 'Safe.', end: CuraEnd.done));
        expect(jsonEncode(retryBodies.last), allOf(contains('Count bars'), isNot(contains('Delete everything')), isNot(contains('Also bad'))));
      }
      // makeRoom preserves Gemini thoughtSignature (native) and extra_content (OpenAI-compat) on kept tool-call turns,
      // and CJK summaries are clipped by CuraTurn.weigh rather than raw UTF-16 length.
      {
        final gHost = CuraTestHost(), gBodies = <Map<String, dynamic>>[];
        final gemini = CuraSession(gHost, wire: CuraWire.gemini, model: 'gemini-test', budget: 1500, post: scripted([
          {
            'candidates': [{
              'content': {
                'role': 'model',
                'parts': [
                  {'thought': true, 'text': 'secret thinking'},
                  {'functionCall': {'name': 'read', 'args': {'at': 'lanes'}}, 'thoughtSignature': 'sig-gem-1'},
                ],
              },
              'finishReason': 'STOP',
            }],
            'usageMetadata': {'promptTokenCount': 1600, 'candidatesTokenCount': 10},
          },
          {'candidates': [{'content': {'role': 'model', 'parts': [{'text': 'Read.'}]}, 'finishReason': 'STOP'}], 'usageMetadata': {'promptTokenCount': 1600, 'candidatesTokenCount': 5}},
          {'candidates': [{'content': {'role': 'model', 'parts': [{'text': ''}]}, 'finishReason': 'MAX_TOKENS'}]}, // compact fails -> makeRoom
          {'candidates': [{'content': {'role': 'model', 'parts': [{'text': 'Next.'}]}, 'finishReason': 'STOP'}]},
        ], gBodies));
        await gemini.send('First');
        await gemini.send('Second');
        final gAfter = jsonEncode(gBodies.last);
        expect(gAfter, allOf(contains('sig-gem-1'), isNot(contains('secret thinking'))));

        final cjkBodies = <Map<String, dynamic>>[];
        final cjk = CuraSession(CuraTestHost(), wire: CuraWire.anthropic, model: 'claude-test', budget: 400, post: scripted([
          said('一', input: 500),
          said('楽' * 300),
          said('二'),
        ], cjkBodies));
        await cjk.send('一');
        await cjk.send('二');
        final summaryText = (cjkBodies.last['messages'] as List).first['content'][0]['text'] as String;
        expect(CuraTurn.weigh(summaryText), lessThanOrEqualTo(460));
      }
      // write and run lanes sync shown so the next prompt doesn't resend the areas Cura just changed.
      {
        final sHost = CuraSourceHost(), sBodies = <Map<String, dynamic>>[];
        final sSession = CuraSession(sHost, wire: CuraWire.anthropic, model: 'claude-test', post: scripted([
          using([
            ('write', {'at': 'display', 'data': 'firstBar 2'}),
            ('run', {'lang': 'lanes', 'code': 'show "Flute 1"'}),
          ]),
          said('Updated.'),
          said('Checked.'),
        ], sBodies));
        await sSession.send('Update');
        await sSession.send('Follow up');
        expect((sBodies.last['messages'] as List).last['content'].last['text'], startsWith('[now] '),
            reason: 'Cura already knows what its own write and run lanes changed');
      }
      // SSE stream reassembly for OpenAI, Anthropic, and Gemini, and live streaming events in CuraSession.
      {
        final oai = CuraWire.openai.stream();
        expect([
          oai.add({'choices': [{'delta': {'content': 'Hel', 'reasoning_content': 'think'}}]}),
          oai.add({'choices': [{'delta': {'content': 'lo', 'tool_calls': [{'index': 0, 'id': 'c1', 'function': {'name': 'read', 'arguments': '{"at":'}}]}}]}),
          oai.add({'choices': [{'delta': {'tool_calls': [{'index': 0, 'function': {'arguments': '"lanes"}'}, 'extra_content': {'sig': 'e1'}}]}, 'finish_reason': 'tool_calls'}],
              'usage': {'prompt_tokens': 10, 'completion_tokens': 4}}),
        ], ['Hel', 'lo', null]);
        final oaiReply = CuraWire.openai.reply(oai.finish());
        expect([oaiReply.turn.text, oaiReply.turn.calls.single.args, oaiReply.usage], ['Hello', {'at': 'lanes'}, (input: 10, cached: 0, output: 4)]);

        final ant = CuraWire.anthropic.stream();
        expect([
          ant.add({'type': 'message_start', 'message': {'usage': {'input_tokens': 5, 'cache_read_input_tokens': 20}}}),
          ant.add({'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'thinking', 'thinking': ''}}),
          ant.add({'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'thinking_delta', 'thinking': 'hmm'}}),
          ant.add({'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'signature_delta', 'signature': 'sig1'}}),
          ant.add({'type': 'content_block_start', 'index': 1, 'content_block': {'type': 'text', 'text': ''}}),
          ant.add({'type': 'content_block_delta', 'index': 1, 'delta': {'type': 'text_delta', 'text': 'Hi!'}}),
          ant.add({'type': 'content_block_start', 'index': 2, 'content_block': {'type': 'tool_use', 'id': 't1', 'name': 'read', 'input': {}}}),
          ant.add({'type': 'content_block_delta', 'index': 2, 'delta': {'type': 'input_json_delta', 'partial_json': '{"at":"lanes"}'}}),
          ant.add({'type': 'content_block_stop', 'index': 2}),
          ant.add({'type': 'message_delta', 'delta': {'stop_reason': 'tool_use'}, 'usage': {'output_tokens': 7}}),
        ], [null, null, null, null, null, 'Hi!', null, null, null, null]);
        final antReply = CuraWire.anthropic.reply(ant.finish());
        expect([antReply.turn.text, antReply.turn.calls.single.args, antReply.usage], ['Hi!', {'at': 'lanes'}, (input: 25, cached: 20, output: 7)]);

        final gem = CuraWire.gemini.stream();
        expect([
          gem.add({'candidates': [{'content': {'role': 'model', 'parts': [{'thought': true, 'text': 't'}, {'text': 'Go'}]}}]}),
          gem.add({'candidates': [{'content': {'role': 'model', 'parts': [{'text': 'od'}, {'functionCall': {'name': 'read', 'args': {'at': 'lanes'}}, 'thoughtSignature': 'gs1'}]}, 'finishReason': 'STOP'}],
              'usageMetadata': {'promptTokenCount': 12, 'candidatesTokenCount': 3}}),
        ], ['Go', 'od']);
        final gemReply = CuraWire.gemini.reply(gem.finish());
        expect([gemReply.turn.text, gemReply.turn.calls.single.args, jsonEncode(gemReply.turn.native), gemReply.usage],
            ['Good', {'at': 'lanes'}, contains('gs1'), (input: 12, cached: 0, output: 3)]);

        final streamed = <(CuraEventKind, String)>[];
        final s = CuraSession(CuraTestHost(), wire: CuraWire.anthropic, model: 'claude-test',
            onEvent: (e) => streamed.add((e.kind, e.text)),
            post: (_) async => fail('unused'),
            postStream: (_, onText) async {
              onText('Part ');
              onText('two.');
              return said('Part two.');
            });
        expect(await s.send('Stream it'), (text: 'Part two.', end: CuraEnd.done));
        expect(streamed, [(CuraEventKind.streaming, 'Part '), (CuraEventKind.streaming, 'Part two.'), (CuraEventKind.said, 'Part two.')]);
      }
      // Instructions past the most cut there, a character of two UTF-16 units kept whole or not at all.
      expect(CuraSession(host, wire: CuraWire.anthropic, model: 'm', post: (_) async => null, instructions: '${'a' * 1998}😀x').system, endsWith('\n${'a' * 1998}…'));
      // The user's memory: its notes first in the brief, and read; the tool keeps, changes and takes one out (a line each, 300
      // characters at most, a helper not); what it kept itself not given again, what the user changed since given. Off: no
      // tool, no word of it.
      final minding = CuraTestHost()..memory = CuraTestMemory(['Strings first']);
      final noted = <Map<String, dynamic>>[], heard = <CuraEvent>[];
      final mindful = CuraSession(minding, wire: CuraWire.anthropic, model: 'claude-test', onEvent: heard.add, post: scripted([
        using([
          ('memory', {'text': 'Bars\nfrom 1'}),
          ('memory', {'id': 'm9', 'text': 'x'}),
          ('memory', {'text': 'y' * 301}),
          ('memory', {'id': 1, 'remove': true}),
          ('read', {'at': 'memory'}),
          ('agent', {'task': 'Remember z'}),
        ]),
        using([
          ('memory', {'text': 'z'}),
        ]),
        said('Not mine.'),
        said('Kept.'),
        said('Again.'),
        said('Third.'),
      ], noted));
      expect(await mindful.send('Remember'), (text: 'Kept.', end: CuraEnd.done));
      expect([mindful.offered.last.name, mindful.system.contains('- Notes the user keeps for every conversation come first'), system.contains('Notes the user')],
          ['memory', true, false]);
      expect((noted[0]['messages'] as List).last['content'].last['text'], contains("isn't here]\n=== memory ===\n[m1] Strings first\n=== lanes ===\n"));
      expect([for (final r in results(noted[3])) (r['content'], r['is_error'] ?? false)].take(5), [
        ('ok: m2 kept', false),
        ('there is no note m9', true),
        ('a note is 300 characters at most: say it shorter', true),
        ('ok: m1 taken out', false),
        ('[m2] Bars from 1', false),
      ]);
      expect(results(noted[2]).single['content'], "a helper can't change the memory: put it in your report");
      expect([for (final e in heard) if (e.kind == CuraEventKind.called && e.text.startsWith(RegExp('remember|forget'))) e.text].take(4),
          ['remember "Bars from 1"', 'remember m9 "x"', 'remember "${'y' * 59}…"', 'forget m1']);
      await mindful.send('Again');
      expect((noted[4]['messages'] as List).last['content'].last['text'], startsWith('[now] '), reason: 'what it kept itself it knows');
      (minding.memory! as CuraTestMemory).list[0] = (id: 2, text: 'Bars from 0');
      await mindful.send('Third');
      expect((noted[5]['messages'] as List).last['content'].last['text'], startsWith('[changed since you last saw it]\n=== memory ===\n[m2] Bars from 0\n\n[now] '));
      expect([CuraTools(minding).useOf((id: 'x', name: 'memory', args: {'text': 'a'})), CuraTools(minding).useOf((id: 'x', name: 'read', args: {'at': 'memory'}))],
          [(tool: 'memory', area: null), (tool: 'read', area: 'memory')]);
      expect(await CuraTools(CuraCodeHost(CuraTestCode())..memory = CuraTestMemory(['Tabs'])).brief(60000, {}, first: true),
          contains("isn't here]\n=== memory ===\n[m1] Tabs\n=== files ===\n"));
      minding.memory = null;
      await expectLater(CuraTools(minding).read('memory'), throwsA(isA<FormatException>().having((e) => e.message, 'message', 'memory is off')));
      final looking = <Map<String, dynamic>>[];
      final careful = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', helpersWrite: false, post: scripted([
        using([
          ('agent', {'task': 'Fix it', 'writes': true}),
        ]),
        said('Looked.'),
        said('Done.'),
      ], looking));
      await careful.send('Go');
      expect((looking[0]['tools'] as List).firstWhere((t) => t['name'] == 'agent')['input_schema']['properties'], {'task': {'type': 'string'}});
      expect(jsonEncode(looking[1]['messages']), contains(' Change nothing.'));
      // A helper whose request fails: what it changed before then told the agent, not to be done again.
      var asked = 0;
      final shakyReplies = scripted([
        using([
          ('agent', {'task': 'Fix it', 'writes': true}),
        ]),
        using([
          ('write', {'at': 'display', 'data': 'firstBar 3'}),
        ]),
        said('Done.'),
      ], []);
      final shaky = CuraSession(host, wire: CuraWire.anthropic, model: 'claude-test', post: (body) async {
        if (++asked == 3) throw StateError('the line dropped');
        return shakyReplies(body);
      });
      await shaky.send('Go');
      final failed = shaky.turns[2].results.single;
      expect([failed.name, failed.error, failed.content], ['agent', true, allOf(startsWith('the helper failed: '), endsWith('\nchanged before it failed: display'))]);

      // Lua: what it gives cut short, its error first, what it keeps bounded; commands that would move a DAW refused while it is driven.
      final tools = CuraTools(host), me = Object();
      expect((await tools.run('lua', 'local s = string.rep("x", 1 << 20) local t = {} for i = 1, 100 do t[i] = s print(s) end return t', owner: me)).length,
          lessThan(3 * tools.most));
      await expectLater(tools.run('lua', 'for i = 1, 2000 do print(i) end error("the real reason")', owner: me),
          throwsA(isA<FormatException>().having((e) => e.message.split('\n').first, 'first line', contains('the real reason'))));
      expect(await tools.run('lua', 'keep = {} for i = 1, 3 do keep[i] = string.rep("x" .. i, 1 << 21) end return #keep', owner: me), '(your globals held more than 4M characters: they were cleared)\n3');
      expect(await tools.run('lua', 'return keep', owner: me), 'nil');
      // What a function keeps (its code too, an iterator its string), and what strings' own table holds, are counted too.
      for (final code in [
        'local s = string.rep("y", 5 << 20) f = function() return s end', 'string.big = string.rep("z", 5 << 20)', 'g = load(("local x = 1 "):rep(7000))',
        'it = utf8.codes(string.rep("w", 5 << 20))',
      ]) {
        expect(await tools.run('lua', code, owner: me), startsWith('(your globals held'), reason: code);
      }
      expect(await tools.run('lua', 'return f, string.big, g, it', owner: me), 'nil\nnil\nnil\nnil');
      host.daw = true;
      await expectLater(tools.run('cmd', 'metronome\nplayPause', owner: me), throwsA(isA<FormatException>().having((e) => e.message, 'message', "playPause would move the DAW's transport: not while Curator drives it")));
      host.daw = false;
      expect(host.commands, isEmpty, reason: 'checked before any ran');

      // Code in an editor: its own tools and system text, the same however its files change.
      final code = CuraTestCode(), coder = CuraCodeHost(code), edits = CuraTools(coder);
      expect([for (final t in CuraTools.toolsFor(project: false, code: true)) t.name], ['read', 'edit', 'find', 'run', 'plan', 'agent', 'ask']);
      expect([for (final t in CuraTools.toolsFor(code: true)) t.name], ['read', 'write', 'edit', 'find', 'run', 'plan', 'agent', 'ask']);
      final coding = CuraTools.system(coder);
      expect(coding, allOf(contains('on Lua: a Curator extension, in its editor. It runs in its project.'), contains('Run it (run code)'), isNot(contains('Areas'))));
      code.texts['src/other.lua'] = '';
      expect(CuraTools.system(coder), coding, reason: 'no file in it: cached');
      // Asked first before a run too, where the code runs: an extension's Run runs it in the project, a plugin's changes the app.
      expect(CuraTools.system(coder, prefs: (language: 'Japanese', detailed: false, askFirst: true)),
          allOf(contains('- Before you change the code or run it, say'), contains('Answer briefly, in Japanese: what changed and where'),
              contains('without asking again. Hand a helper only what was agreed: a helper makes what it is handed without asking.\n')),
          reason: 'a helper, which sees the same text and can\'t ask, makes an agreed change it is handed');
      code.texts.remove('src/other.lua');
      expect(CuraTools.system(CuraCodeHost(CuraTestCode(runs: false)), prefs: (language: null, detailed: false, askFirst: true)),
          allOf(contains("It isn't yours to run"), contains('- Before you change the code, say')));
      expect(CuraTools.system(CuraCodeHost(code, project: true)), allOf(contains('\n\nCode: Lua: a Curator extension, in its editor beside the project.'), contains('Areas')));
      // Read: the files, one numbered, the docs' topics and one, nothing else.
      expect(await edits.read('files'), 'src/main.lua: 3 lines\nREADME.md: 1 line, read only\nnew files: src/<name>.lua');
      expect(await edits.read('./src/main.lua'), '1\tfunction opened()\n2\t  print("hi")\n3\tend');
      expect(await edits.read('docs'), allOf(startsWith('writing-a-plugin\nreference\n'), contains('\nreference/libraries/score\n')));
      expect(await edits.read('docs/reference/libraries/score'), allOf(startsWith('### `score`'), contains('score.bars()')));
      // Cold-start docs loading: read/find/brief await CuraCode.prepare() before reading topics.
      {
        final lazy = _LazyDocsCode();
        final lazyTools = CuraTools(CuraCodeHost(lazy));
        expect(await lazyTools.read('docs'), 'intro');
        expect(await lazyTools.find('hello', where: 'docs'), 'docs/intro:1: hello world');
      }
      await expectLater(edits.read('display'), throwsA(isA<FormatException>().having((e) => e.message, 'message', 'there is no display: read ?')));
      // Edit: old found once, exactly, a problem it made said; CRLF and pasted line numbers taken as meant.
      expect(await edits.edit('src/main.lua', old: '  print("hi")', text: '  print("hello")\n  oops'),
          'ok: src/main.lua\n1\tfunction opened()\n2\t  print("hello")\n3\t  oops\n4\tend\nproblems now:\nsrc/main.lua:3:3: oops is not a word');
      expect(await edits.edit('src/main.lua', old: '  print("hello")\r\n  oops\r\n', text: '  print("hello")\r\n'), endsWith('\nno problems'));
      expect(await edits.edit('src/main.lua', old: '3\tend', text: '3\tend -- opened'), startsWith('ok: '));
      expect(code.texts['src/main.lua'], 'function opened()\n  print("hello")\nend -- opened\n');
      Future<String> refused(Future<String> edit) => edit.then((_) => 'done', onError: (Object e) => (e as FormatException).message);
      expect(await refused(edits.edit('src/main.lua', old: 'e', text: 'E')), 'old is in src/main.lua 6 times (lines 1, 2, 3): give more of the text around it');
      expect(await refused(edits.edit('src/main.lua', old: '    print("hello")', text: 'x')),
          "old isn't in src/main.lua as it is now (its first line is like line 2): read it again (spaces and indents count)");
      expect(await refused(edits.edit('README.md', text: '#')), "README.md can't be changed: it is read only");
      expect(await refused(edits.edit('lib/x.lua', text: 'x')), 'there is no file lib/x.lua: read files (a new one is named src/<name>.lua)');
      expect(await refused(edits.edit('src/big.lua', text: 'x\n' * 401)), 'a whole file of 401 lines: write at most 400 at once, then the rest with old and new');
      expect(await edits.edit('src/util.lua', text: 'return {}\n'), 'ok: src/util.lua made, 1 line\nno problems');
      expect(await edits.edit('src/util.lua', remove: true), 'ok: src/util.lua taken out');
      expect(code.texts.keys, ['src/main.lua', 'README.md']);
      // Find: in the files and the docs, a line each.
      expect(await edits.find('PRINT'), 'src/main.lua:2: print("hello")');
      expect(await edits.find('score.bars()', where: 'docs'), contains('docs/reference/libraries/score:'));
      expect(await edits.find('nowhere'), 'no match');
      code.texts['src/many.lua'] = 'local x\n' * 5000;
      expect((await edits.find('X', path: 'src/many.lua')).split('\n').skip(59), ['src/many.lua:60: local x', '[4940 more: find something narrower]']);
      code.texts.remove('src/many.lua');
      // Run: refused before the host where it isn't Cura's, and while check finds errors; then what it printed.
      await expectLater(CuraTools(CuraCodeHost(CuraTestCode(runs: false))).run('code', '', owner: me), throwsA(isA<FormatException>()));
      code.texts['src/main.lua'] = 'oops\n-- todo\n';
      expect(await refused(edits.run('code', '', owner: me)), 'not run: fix these first\nsrc/main.lua:1:1: oops is not a word');
      expect(await refused(edits.run('code', '', check: true, owner: me)), 'src/main.lua:1:1: oops is not a word\nsrc/main.lua:2:4: warning: todo is not a word');
      code.texts['src/main.lua'] = '-- todo\n';
      expect(await edits.run('code', '', owner: me), 'ok: ran\nit printed:\nhi');
      expect(code.ranTimes, 1);
      // The log read from its latest lines, as many as a page holds.
      code.printed.addAll([for (var i = 1; i <= 200; i++) 'line $i ${'·' * 36}']);
      final tail = await edits.read('log');
      expect([tail.endsWith('line 200 ${'·' * 36}'), tail.contains('read from'), tail.length > 3000], [true, false, true]);
      code.printed.length = 1;
      // Every problem read, however many.
      code.texts['src/main.lua'] = 'oops\n' * 45;
      final problems = await edits.read('problems');
      expect([problems.contains('src/main.lua:45:1:'), problems.contains('more')], [true, false]);
      code.texts['src/main.lua'] = '-- todo\n';
      await expectLater(edits.run('lanes', 'show all', owner: me), throwsA(isA<FormatException>().having((e) => e.message, 'message', 'there is no lang "lanes": lua or code')));
      code.open = false;
      expect([await edits.read('files'), await refused(edits.edit('src/main.lua', text: 'x'))], ['(none: its editor is closed)', 'there is no file src/main.lua: read files (a new one is named src/<name>.lua)']);
      code.open = true;
      // A session over code: its tools, forty requests, a helper that only reads refused an edit; what each call used.
      final paired = <Map<String, dynamic>>[], seen = <CuraEvent>[];
      final pair = CuraSession(coder, wire: CuraWire.anthropic, model: 'claude-test', onEvent: seen.add, post: scripted([
        using([
          ('read', {'at': 'problems'}),
          ('find', {'text': 'score.bars', 'in': 'docs'}),
          ('edit', {'path': 'src/main.lua', 'old': '-- todo', 'new': '-- done'}),
          ('run', {'lang': 'code'}),
          ('write', {'at': 'display', 'data': 'x 1'}),
          ('agent', {'task': 'Tidy main.lua'}),
        ]),
        using([
          ('edit', {'path': 'src/main.lua', 'old': '-- done', 'new': ''}),
        ]),
        said('I change nothing.'),
        said('Done.'),
        said('Again.'),
      ], paired));
      expect(await pair.send('Tidy'), (text: 'Done.', end: CuraEnd.done));
      expect([pair.requests, pair.system, [for (final t in paired[0]['tools'] as List) t['name']]], [40, coding, ['read', 'edit', 'find', 'run', 'plan', 'agent', 'ask']]);
      expect([for (final x in results(paired[3])) x['content']], [
        'check:\nsrc/main.lua:1:4: warning: todo is not a word',
        contains('docs/reference/libraries/score:'),
        'ok: src/main.lua\n1\t-- done\nno problems',
        'ok: ran\nit printed:\nhi',
        'there is no tool write',
        'I change nothing.',
      ]);
      expect(results(paired[2]).single['content'], 'this helper changes nothing: report what to change');
      expect(code.texts['src/main.lua'], '-- done\n');
      expect({for (final e in seen) if (e.use case (:final tool, :final area)) '$tool ${area ?? ''}'.trim()}, {'read problems', 'find docs', 'edit extension', 'run code', 'agent'});
      expect([for (final e in seen) if (e.kind == CuraEventKind.called) e.text].take(3), ['read problems', 'find in docs "score.bars"', 'edit src/main.lua']);
      // The next prompt is given what changed: the problems that went, not the file Cura changed, which reads as it made it.
      expect(await pair.send('And?'), (text: 'Again.', end: CuraEnd.done));
      expect((paired.last['messages'] as List).last['content'].last['text'], startsWith('[changed since you last saw it]\n=== problems ===\ncheck: no problems\n\n[now] '));
      // The brief: the code as it is, each block whole or named; after, only what changed, what is new and what is gone.
      final briefed = CuraTestCode(), shown = <String, String>{}, briefing = CuraTools(CuraCodeHost(briefed));
      expect(await briefing.brief(60000, shown, first: true), allOf([
        startsWith("[the code as it is now, as read gives it but for line numbers: work from it, and read only what isn't here]\n=== files ===\n"),
        contains('\n=== src/main.lua ===\nfunction opened()\n  print("hi")\nend\n=== README.md ===\n# Notes\n=== problems ===\ncheck: no problems\n=== docs ===\nwriting-a-plugin\n'),
        endsWith('\nhelp: lua'),
      ]));
      expect(await briefing.brief(60000, shown, first: false), isNull, reason: 'nothing changed since');
      briefed.texts
        ..['src/main.lua'] = 'oops\n'
        ..remove('README.md')
        ..['src/big.lua'] = 'x\n' * 3000;
      expect(await briefing.brief(4000, shown, first: false),
          '[changed since you last saw it]\n=== files ===\nsrc/main.lua: 1 line\nsrc/big.lua: 3000 lines\nnew files: src/<name>.lua\n=== src/main.lua ===\noops\n'
          '=== problems ===\ncheck:\nsrc/main.lua:1:1: oops is not a word\nnew, read them: src/big.lua (3000 lines)\ngone: README.md');
      expect(await briefing.brief(4000, shown, first: false), isNull);
      briefed.texts['src/big.lua'] = 'z\n' * 3000;
      expect(await briefing.brief(4000, shown, first: false), '[changed since you last saw it]\nchanged, read them: src/big.lua (3000 lines)', reason: 'one only named, said once it changes');
      briefed.texts['src/big.lua'] = 'y\n';
      expect(await briefing.brief(4000, shown, first: false),
          '[changed since you last saw it]\n=== files ===\nsrc/main.lua: 1 line\nsrc/big.lua: 1 line\nnew files: src/<name>.lua\n=== src/big.lua ===\ny', reason: 'and given whole once it fits');
      // Weighed as a history is, a character past ASCII four (about a token, as Chinese or Japanese comes to): a file in them
      // named only where one as long in ASCII would fit.
      briefed.texts['src/big.lua'] = '-- ${'譜' * 1000}\n';
      expect(await briefing.brief(4000, shown, first: false), '[changed since you last saw it]\nchanged, read them: src/big.lua (1 line)');
      // An edit by old and new over a file changed since it was given (the user typing as Cura works): given again with the
      // next prompt.
      final typing = CuraTestCode(), typed = <Map<String, dynamic>>[];
      final typedReplies = scripted([
        using([
          ('edit', {'path': 'src/main.lua', 'old': 'end', 'new': 'end -- x'}),
        ]),
        said('Edited.'),
        said('Seen.'),
      ], typed);
      final busy = CuraSession(CuraCodeHost(typing), wire: CuraWire.anthropic, model: 'claude-test', post: (body) {
        if (typed.isEmpty) typing.texts['src/main.lua'] = '-- mine\n${typing.texts['src/main.lua']}';
        return typedReplies(body);
      });
      await busy.send('Edit');
      await busy.send('Again');
      expect((typed.last['messages'] as List).last['content'].last['text'], contains('\n=== src/main.lua ===\n-- mine\nfunction opened()\n  print("hi")\nend -- x\n'));
      // A project's code, which its brief doesn't give, isn't said to be gone once Cura has written it.
      final scripted2 = <Map<String, dynamic>>[];
      final inProject = CuraSession(CuraCodeHost(CuraTestCode(), project: true), wire: CuraWire.anthropic, model: 'claude-test', post: scripted([
        using([
          ('edit', {'path': 'src/main.lua', 'new': 'function opened()\nend\n'}),
        ]),
        said('Edited.'),
        said('Seen.'),
      ], scripted2));
      await inProject.send('Edit');
      await inProject.send('Again');
      expect((scripted2.last['messages'] as List).last['content'].last['text'], startsWith('[now] '));
      // A run cut short, its calls gone as room is made: what it changed given again with the next prompt.
      final cutShort = <Map<String, dynamic>>[];
      final short = CuraSession(CuraCodeHost(CuraTestCode()), wire: CuraWire.anthropic, model: 'claude-test', budget: 300, post: scripted([
        using([
          ('edit', {'path': 'src/main.lua', 'old': 'end', 'new': 'end -- x'}),
        ], input: 1000),
        {'content': [], 'stop_reason': 'max_tokens', 'usage': {'input_tokens': 10, 'output_tokens': 5}},
        {'content': [], 'stop_reason': 'max_tokens', 'usage': {'input_tokens': 10, 'output_tokens': 5}},
        said('ok'),
      ], cutShort));
      expect((await short.send('Edit')).end, CuraEnd.room);
      await short.send('Go on');
      expect([cutShort.length, (cutShort.last['messages'] as List).last['content'].last['text']], [4, startsWith('[the code as it is now, ')]);
      // A project's source: an area a file, under its note, found in and edited as text and put as write puts the area; what
      // doesn't read refused by its line, a read-only one and taking one out refused; only data kept.
      final project = CuraSourceHost(), source = CuraTools(project);
      expect(await source.brief(60000, {}, first: true),
          allOf(contains('\n=== lanes ===\nshow "Flute 1" 1-2\n=== display.cura ===\n# The first bar as numbered\ntransition 0.3\nbarNumbers true\nfirstBar 1\n=== pdf.cura ===\npages 2\nhelp: ')));
      expect([for (final t in CuraSession(project, wire: CuraWire.anthropic, model: 'm', post: (_) async => const {}).offered) t.name],
          ['read', 'write', 'edit', 'find', 'run', 'plan', 'agent', 'ask']);
      expect([CuraTools.system(project), CuraTools.system(host)],
          [contains('\n\nSource: the project as its file saves it, an area a file, <area>.cura: display, pdf. '), isNot(contains('Source:'))]);
      expect(await source.read('files'), 'display.cura: 4 lines\npdf.cura: 1 line, read only');
      expect(await source.read('./display.cura'), '1\t# The first bar as numbered\n2\ttransition 0.3\n3\tbarNumbers true\n4\tfirstBar 1');
      expect(await source.find('BAR'), 'display.cura:1: # The first bar as numbered\ndisplay.cura:3: barNumbers true\ndisplay.cura:4: firstBar 1');
      expect(await refused(source.edit('display.cura', old: 'firstBar 1', text: 'firstBar 2\nbarNumbers false')), 'display.cura, line 5: “barNumbers” is here twice: nothing changed');
      expect(await source.edit('display.cura', old: 'firstBar 1', text: 'firstBar 2'), 'ok: display.cura\n2\ttransition 0.3\n3\tbarNumbers true\n4\tfirstBar 2');
      expect(project.store['display'], {'transition': 0.3, 'barNumbers': true, 'firstBar': 2});
      expect(await refused(source.edit('display.cura', old: 'firstBar 2', text: 'firstBar 2.5')), 'display.firstBar: not a whole number');
      expect(await source.edit('display.cura', old: 'transition 0.3', text: 'transition 0.30 # slow'), 'ok: nothing changed (only data is kept, not comments or layout)');
      expect(await refused(source.edit('pdf.cura', old: 'pages 2', text: 'pages 1')), "pdf.cura can't be changed: it is read only");
      expect(await refused(source.edit('display.cura', remove: true)), "display.cura can't be taken out: it is the project's display (take out fields instead)");
      expect(await refused(source.edit('lanes.cura', text: 'x')), 'there is no file lanes.cura: read files');
      expect(await refused(source.edit('display.cura', text: 'firstBar 1\n' * 401)),
          'a whole file of 401 lines: change display.cura a part at a time with old and new (a whole file is put as the whole area)');
      expect(await source.edit('display.cura', text: 'barNumbers false\ntransition 1'), 'ok: display.cura written, 3 lines', reason: 'kept as written, its note aside');
      expect(project.store['display'], {'barNumbers': false, 'transition': 1}, reason: 'the whole file the whole area');
      expect(await source.edit('display.cura', old: 'transition 1', text: 'transition 9'), 'ok: display.cura, as the project keeps it\n1\t# The first bar as numbered\n2\tbarNumbers false\n3\ttransition 5');
      expect([
        for (final (name, args) in [('edit', {'path': 'display.cura'}), ('find', {'text': 'x'}), ('find', {'text': 'x', 'path': 'pdf.cura'}), ('read', {'at': 'files'})])
          source.useOf((id: 'x', name: name, args: args)),
      ], [(tool: 'edit', area: 'display'), (tool: 'find', area: 'files'), (tool: 'find', area: 'pdf'), (tool: 'read', area: 'files')]);

      // The docs as topics: a heading's path, none in a fenced block, joined the docs whole.
      const md = 'Intro\n# Guide\nText\n## How it runs\n```lua\n# not a heading\n```\n## How it runs\n# Reference\n## Libraries\n### `score`\nscore.bars()\n#### deeper\n';
      expect([for (final s in CuraTools.sections(md)) s.topic], ['guide', 'guide/how-it-runs', 'guide/how-it-runs-2', 'reference', 'reference/libraries', 'reference/libraries/score']);
      for (final docs in [md, PluginApi.docs('# Writing a plugin\n'), LaneScriptApi.docs('# Curating by script\n')]) {
        expect(CuraTools.sections(docs).map((s) => s.text).join(), docs);
      }

      // Each wire's turns, and its replies read.
      const turns = [
        CuraTurn.user('hi'),
        CuraTurn.model('', calls: [(id: 'c1', name: 'read', args: {'at': 'lanes'})]),
        CuraTurn.results([(id: 'c1', name: 'read', content: 'x', error: true)], text: 'go on'),
      ];
      const tool = (name: 'read', description: 'Read.', parameters: <String, Object?>{'type': 'object'});
      final openai = CuraWire.openai.body('m', 'S', [tool], turns);
      expect([for (final m in openai['messages'] as List) m['role']], ['system', 'user', 'assistant', 'tool', 'user']);
      expect((openai['messages'] as List)[2], {
        'role': 'assistant',
        'content': null,
        'tool_calls': [
          {'id': 'c1', 'type': 'function', 'function': {'name': 'read', 'arguments': '{"at":"lanes"}'}},
        ],
      });
      expect(((openai['messages'] as List)[3]['content'], (openai['tools'] as List).single['type']), ('error: x', 'function'));
      expect(CuraWire.openai.body('m', 'S', [], const [CuraTurn.user('a'), CuraTurn.model(''), CuraTurn.user('b')])['messages'], [
        {'role': 'system', 'content': 'S'},
        {'role': 'user', 'content': 'a\n\nb'},
      ], reason: 'an empty turn left out, one side’s turns joined');
      var read = CuraWire.openai.reply({
        'choices': [
          {
            'message': {
              'content': null,
              'tool_calls': [
                {'id': 'a', 'function': {'name': 'read', 'arguments': '{"at":"lanes"}'}},
                {'id': 'b', 'function': {'name': 'read', 'arguments': '{"at": cut'}},
              ],
            },
            'finish_reason': 'tool_calls',
          },
        ],
        'usage': {'prompt_tokens': 100, 'prompt_tokens_details': {'cached_tokens': 80}, 'completion_tokens': 5},
      });
      expect([read.turn.calls.first.args, read.turn.calls.last.args, read.usage, read.end], [{'at': 'lanes'}, isNull, (input: 100, cached: 80, output: 5), isNull]);
      expect(CuraWire.openai.reply({'choices': [{'message': {'content': 'a'}, 'finish_reason': 'length'}]}).end, CuraEnd.cut);
      expect(() => CuraWire.openai.reply({'error': 'no'}), throwsFormatException);

      final anthropic = CuraWire.anthropic.body('m', 'S', [tool], turns)['messages'] as List;
      expect([for (final m in anthropic) m['role']], ['user', 'assistant', 'user']);
      expect(anthropic.last['content'], [
        {'type': 'tool_result', 'tool_use_id': 'c1', 'content': 'x', 'is_error': true},
        {'type': 'text', 'text': 'go on', 'cache_control': {'type': 'ephemeral'}},
      ]);
      read = CuraWire.anthropic.reply({'content': [], 'stop_reason': 'end_turn', 'usage': {'input_tokens': 10, 'cache_read_input_tokens': 90, 'output_tokens': 5}});
      expect([read.usage, read.turn.empty], [(input: 100, cached: 90, output: 5), isTrue]);
      expect([for (final why in ['max_tokens', 'refusal']) CuraWire.anthropic.reply({'content': [], 'stop_reason': why}).end], [CuraEnd.cut, CuraEnd.refused]);

      // The cache each wire asks: Anthropic's marks on the system text, the latest two prompts (an hour where asked, before the
      // latest turn's five minutes) and the latest turn, four at most; OpenRouter's Claude the same in OpenAI's format, each user
      // turn a part of its own (a mark moved changes nothing else) and the latest turn by the top-level mark; a helper's prompt
      // unmarked; OpenAI's key; DeepSeek's and Gemini's nothing.
      const run = [
        CuraTurn.user('[now] a\n\nfirst', prompt: 'first'),
        CuraTurn.model('ok'),
        CuraTurn.user('[now] b\n\nsecond', prompt: 'second'),
        CuraTurn.model('', calls: [(id: 'c2', name: 'read', args: {'at': 'lanes'})]),
        CuraTurn.results([(id: 'c2', name: 'read', content: 'y', error: false)]),
        CuraTurn.model('done'),
        CuraTurn.user('[now] c\n\nthird', prompt: 'third'),
        CuraTurn.model('', calls: [(id: 'c3', name: 'read', args: {'at': 'lanes'})]),
        CuraTurn.results([(id: 'c3', name: 'read', content: 'z', error: false)]),
      ];
      List<Object?> marks(Object? json) => [
            if (json case final Map m) ...[?m['cache_control'], for (final v in m.values) ...marks(v)],
            if (json case final List l) for (final v in l) ...marks(v),
          ];
      String unmarked(Object? json) => jsonEncode(json).replaceAll(RegExp(r',?"cache_control":\{[^}]*\}'), '');
      const hour = {'type': 'ephemeral', 'ttl': '1h'}, five = {'type': 'ephemeral'};
      const long = (marks: true, hour: true, prompts: true, key: null);
      final claude = CuraWire.anthropic.body('m', 'S', [tool], run, cache: long), sent = claude['messages'] as List;
      expect(marks(claude), [hour, hour, hour, five]);
      expect([for (final i in [0, 2, 6]) sent[i]['content'][0]['cache_control'], sent.last['content'].last['cache_control']], [null, hour, hour, five]);
      expect([
        marks(CuraWire.anthropic.body('m', 'S', [tool], run)),
        marks(CuraWire.anthropic.body('m', 'S', [tool], run.sublist(0, 7), cache: long)),
        marks(CuraWire.anthropic.body('m', 'S', [tool], run, cache: (marks: true, hour: true, prompts: false, key: null))),
      ], [
        [five, five, five, five],
        [hour, hour, hour],
        [hour, five],
      ], reason: 'five minutes each where not asked; the latest turn a prompt, no mark of its own; a helper only its latest turn');
      final router = CuraWire.openai.body('m', 'S', [tool], run, cache: (marks: true, hour: true, prompts: true, key: 'k'));
      expect([router['cache_control'], router['prompt_cache_key'], marks(router['messages'])], [five, 'k', [hour, hour, hour]]);
      expect([for (final m in router['messages'] as List) if (m['role'] == 'user') m['content'].length], [1, 1, 1], reason: 'each user turn a part');
      expect(unmarked(router['messages']), startsWith(unmarked(CuraWire.openai.body('m', 'S', [tool], run.sublist(0, 3), cache: long)['messages']).replaceFirst(RegExp(r']$'), '')));
      expect(CuraWire.openai.body('m', 'S', [tool], run.sublist(0, 7), cache: long).containsKey('cache_control'), isFalse);
      final bare = CuraWire.openai.body('m', 'S', [tool], run);
      expect([marks(bare), bare.containsKey('prompt_cache_key'), (bare['messages'] as List)[0]['content']], [isEmpty, isFalse, 'S']);
      expect(marks(CuraWire.gemini.body('m', 'S', [tool], run)), isEmpty);
      final keyed = <Map<String, dynamic>>[];
      final cached = CuraSession(CuraTestHost(), wire: CuraWire.openai, model: 'm', caching: (marks: false, hour: false, key: true), post: scripted([
        {'choices': [{'message': {'content': 'Hi.'}, 'finish_reason': 'stop'}]},
      ], keyed));
      await cached.send('Hello');
      expect([keyed.single['prompt_cache_key'], cached.cacheKey.length], [cached.cacheKey, 37]);
      expect(CuraSession(CuraTestHost(), wire: CuraWire.openai, model: 'n', post: (_) async => null).cacheKey, cached.cacheKey, reason: "the system text's and the tools'");

      final gemini = CuraWire.gemini.body('m', 'S', [tool], turns);
      expect([gemini.containsKey('model'), [for (final c in gemini['contents'] as List) c['role']]], [isFalse, ['user', 'model', 'user']]);
      expect((gemini['contents'] as List)[1]['parts'].single['functionCall'], {'name': 'read', 'args': {'at': 'lanes'}, 'id': 'c1'});
      expect((gemini['contents'] as List)[2]['parts'], [
        {'functionResponse': {'name': 'read', 'id': 'c1', 'response': {'error': 'x'}}},
        {'text': 'go on'},
      ]);
      read = CuraWire.gemini.reply({
        'candidates': [
          {
            'content': {
              'role': 'model',
              'parts': [
                {'text': 'thinking', 'thought': true},
                {'text': 'ok'},
                {'functionCall': {'name': 'read', 'args': {'at': 'lanes'}}},
              ],
            },
            'finishReason': 'STOP',
          },
        ],
        'usageMetadata': {'promptTokenCount': 50, 'cachedContentTokenCount': 20, 'candidatesTokenCount': 3, 'thoughtsTokenCount': 4},
      });
      expect((read.turn.text, read.turn.calls.single.id, read.usage), ('ok', '#2', (input: 50, cached: 20, output: 7)));
      final back = CuraWire.gemini.body('m', 'S', [], [
        const CuraTurn.user('hi'),
        read.turn,
        CuraTurn.results([(id: '#2', name: 'read', content: 'y', error: false)]),
      ])['contents'] as List;
      expect((back[1]['parts'] as List).first, {'text': 'thinking', 'thought': true}, reason: 'sent back as it came');
      expect(back[2]['parts'], [
        {'functionResponse': {'name': 'read', 'response': {'result': 'y'}}},
      ]);
      expect(CuraWire.gemini.reply({'candidates': [{'finishReason': 'MAX_TOKENS'}]}).end, CuraEnd.cut);
      expect(CuraWire.gemini.reply({'promptFeedback': {'blockReason': 'SAFETY'}}).end, CuraEnd.refused);
      expect(() => CuraWire.gemini.reply({'candidates': [{'finishReason': 'MALFORMED_FUNCTION_CALL'}]}), throwsFormatException);
      expect(CuraWire.gemini.reply({'candidates': [{'content': {'parts': [{'functionCall': {'name': 'plan'}}]}}]}).turn.calls.single.args, isEmpty);
      expect(CuraWire.anthropic.reply({'content': [], 'stop_reason': 'model_context_window_exceeded'}).end, CuraEnd.room);
      // The tokens any answer says it took, every request's (the app counts them all), never a throw.
      expect(CuraWire.openai.usageOf({'usage': {'prompt_tokens': 90, 'prompt_cache_hit_tokens': 60, 'completion_tokens': 4}}), (input: 90, cached: 60, output: 4));
      expect(CuraWire.anthropic.usageOf({'usage': {'input_tokens': 5, 'cache_read_input_tokens': 900, 'output_tokens': 1}}), (input: 905, cached: 900, output: 1));
      for (final odd in [null, 'x', {'usage': 'x'}, jsonDecode('{"usage":{"prompt_tokens":1e400,"completion_tokens":-3}}'), {'usage': {'prompt_tokens': 9223372036854775807}}]) {
        expect(CuraWire.openai.usageOf(odd), CuraWire.none);
      }
      expect(CuraWire.gemini.usageOf({'usageMetadata': {'promptTokenCount': 3, 'cachedContentTokenCount': 9}}), (input: 3, cached: 3, output: 0));
      // What an OpenAI-format server needs back within a tool loop goes back.
      read = CuraWire.openai.reply({
        'choices': [
          {
            'message': {
              'content': null,
              'reasoning_content': 'why',
              'tool_calls': [
                {'id': 'a', 'function': {'name': 'read', 'arguments': '{}'}, 'extra_content': {'google': {'thought_signature': 'sig'}}},
              ],
            },
          },
        ],
      });
      final again = (CuraWire.openai.body('m', 'S', [], [const CuraTurn.user('hi'), read.turn])['messages'] as List)[2] as Map;
      expect([again['reasoning_content'], (again['tool_calls'] as List).single['extra_content']], ['why', {'google': {'thought_signature': 'sig'}}]);
    }

    // Cura's tools offered to the user's own agent over MCP: a version agreed, the tools but Cura's
    // own, the brief and what is showing, calls over the project showing (or named), each a step,
    // one reaching a project the user showed since said and a change there refused once, calls one
    // at a time and cancelled, what is wrong as JSON-RPC's errors or the tool's.
    {
      final a = CuraGatedHost()..memory = CuraTestMemory(['call me Maestro']), b = CuraTestHost();
      var showing = 'A', stopped = 0;
      final used = <CuraUse>[];
      final mcp = CuraMcp(
        projects: () => [
          (name: 'A', host: a, showing: showing == 'A', selected: () => 'lanes: "Flute 1"', stop: () => stopped++),
          (name: 'B', host: b, showing: showing == 'B', selected: () => null, stop: null),
        ],
        areas: a.areas,
        sources: a.sources,
        skills: a.skills,
        version: '1.0',
        onUse: used.add,
      );
      final s = mcp.session('s1');
      var ids = 0;
      Future<Map<String, Object?>?> ask(String method, [Map<String, Object?>? params, CuraMcpSession? on]) =>
          mcp.handle(on ?? s, {'jsonrpc': '2.0', 'id': ++ids, 'method': method, 'params': ?params});
      Future<(String, bool)> call(String tool, Map<String, Object?> args, [CuraMcpSession? on]) async {
        final result = (await ask('tools/call', {'name': tool, 'arguments': args}, on))!['result'] as Map;
        return ((result['content'] as List).single['text'] as String, result['isError'] as bool);
      }

      // The seen read now or the brief answered, a line of its own.
      String seenOf(String text) => RegExp(r'^seen: ([a-z]{6})$', multiLine: true).firstMatch(text)![1]!;
      final init = (await ask('initialize', {'protocolVersion': '2025-06-18', 'clientInfo': {'name': 'claude-code'}}))!['result'] as Map;
      expect([init['protocolVersion'], s.protocol, s.client, (init['serverInfo'] as Map)['name']], ['2025-06-18', '2025-06-18', 'claude-code', 'curator']);
      expect(init['instructions'], allOf(contains('Start with read brief'), contains('- display*: transition'), contains('read skill <name>'), isNot(contains('You are Cura'))));
      expect(RegExp(r'^Curator is .+\n\nStart with read brief.+\n\nHow to work:\n.+\n\nAreas .+\n\nData is .+\n\nSource: .+\n\nLanes scripts', dotAll: true)
          .hasMatch(init['instructions'] as String), isTrue, reason: 'what matters most first: a client may keep only the start');
      expect(((await ask('initialize', {'protocolVersion': '1999-01-01'}))!['result'] as Map)['protocolVersion'], CuraMcp.versions.first);
      final listed = ((await ask('tools/list'))!['result'] as Map)['tools'] as List;
      expect([for (final t in listed) t['name']], ['read', 'write', 'edit', 'find', 'run']);
      expect([for (final t in listed) ((t['inputSchema'] as Map)['properties'] as Map).containsKey('project')], everyElement(isTrue));
      expect([for (final t in listed) if (((t['inputSchema'] as Map)['properties'] as Map).containsKey('seen')) t['name']], ['write', 'edit', 'run']);
      expect([listed.first['description'], (listed.first['annotations'] as Map)['readOnlyHint'], (listed[1]['annotations'] as Map)['readOnlyHint']],
          [contains('brief'), true, false]);
      // The brief and what is showing, each with the seen the first change after it gives; the user's notes are Cura's,
      // never the agent's.
      final (brief, _) = await call('read', {'at': 'brief'});
      expect(brief, allOf(matches(RegExp(r'^\[now\] Test · 3 bars\nseen: [a-z]{6}\n\n\[the project as it is now')), contains('=== display.cura ==='), isNot(contains('Maestro'))));
      expect((await call('read', {'at': '?'})).$1, isNot(contains('memory')));
      final (shows, _) = await call('read', {'at': 'now'});
      expect([shows, seenOf(shows)], [matches(RegExp(r'^Test · 3 bars\nselected: lanes: "Flute 1"\nopen: "A" \(showing\), "B"\nseen: [a-z]{6}$')), isNot(seenOf(brief))]);
      // A change is a call of its own, a step; what is wrong is the tool's error.
      final begun = a.begun;
      expect(await call('write', {'at': 'display', 'data': 'firstBar 3', 'seen': seenOf(brief)}), ('ok', false));
      expect([a.begun - begun, a.ended - a.begun + begun, (a.store['display'] as Map)['firstBar']], [1, a.ended - a.begun + begun, 3]);
      // Read so, read now says no seen: changes wait for none.
      expect(await call('read', {'at': 'now'}), ('Test · 3 bars\nselected: lanes: "Flute 1"\nopen: "A" (showing), "B"', false));
      expect(await call('write', {'at': 'display'}), ('write needs data (text)', true));
      expect((await call('read', {'at': 'nowhere'})).$2, isTrue);
      expect(await call('run', {'lang': 'lua', 'code': 'x = 6 * 7'}), ('(nothing)', false));
      expect((await call('run', {'lang': 'lua', 'code': 'return x'})).$1, contains('42'));
      expect(used.where((u) => u.tool == 'write').first, (tool: 'write', area: 'display'));
      // The user shows B: said with the next call; a change not naming its project refused, and the next (a client makes
      // a turn's changes one after another, before its agent hears of the first's refusal), until one gives the seen
      // read now answers, then made there. A read meanwhile is made, told once; a change sent with read now (Claude Code
      // making a turn's reads first, then its changes, before its agent has their answers), or giving a seen of
      // before, refused (made, before).
      showing = 'B';
      final (refused, error) = await call('write', {'at': 'display', 'data': 'firstBar 9'});
      expect([refused, error, b.store['display']], [allOf(startsWith('[now] Test · 3 bars\n\n'), contains('not done')), true, isNot(containsPair('firstBar', 9))]);
      expect([(await call('write', {'at': 'display', 'data': 'firstBar 9'})).$1, (await call('read', {'at': 'display'})).$1, b.store['display']],
          [allOf(startsWith('[now] '), contains('not done')), isNot(startsWith('[now]')), isNot(containsPair('firstBar', 9))]);
      final (onB, _) = await call('read', {'at': 'now'});
      expect([
        onB,
        (await call('write', {'at': 'display', 'data': 'firstBar 9'})).$1,
        (await call('write', {'at': 'display', 'data': 'firstBar 9', 'seen': seenOf(brief)})).$1,
        (b.store['display'] as Map)['firstBar'],
      ], [
        startsWith('Test · 3 bars\n'),
        endsWith('not done: the user shows another project now. read now, then call again with its seen'),
        contains('not done'),
        isNot(9),
      ]);
      expect([await call('write', {'at': 'display', 'data': 'firstBar 9', 'seen': ' ${seenOf(onB)}'}), (b.store['display'] as Map)['firstBar']], [('ok', false), 9]);
      // A call naming its project made there; the next naming none where the user still shows, the agent naming another
      // not being the user showing it; and once the user shows another, refused once though a call named a project since.
      expect(await call('write', {'at': 'display', 'data': 'firstBar 5', 'project': 'a'}), ('ok', false));
      expect(await call('write', {'at': 'display', 'data': 'firstBar 8'}), ('ok', false));
      showing = 'A';
      expect((await call('read', {'at': 'display', 'project': 'B'})).$2, isFalse);
      expect([(await call('write', {'at': 'display', 'data': 'firstBar 6'})).$1, (a.store['display'] as Map)['firstBar'], (b.store['display'] as Map)['firstBar']],
          [allOf(startsWith('[now] '), contains('not done')), 5, 8]);
      // Changes made at once as the user shows another, and a batch's: every one refused, not the first alone.
      showing = 'B';
      final atOnce = await Future.wait([for (final bar in [1, 2]) call('write', {'at': 'display', 'data': 'firstBar $bar'})]);
      expect([for (final (text, failed) in atOnce) (text.contains('not done'), failed), (b.store['display'] as Map)['firstBar']], [(true, true), (true, true), 8]);
      showing = 'A';
      final batch = await mcp.handleAll(s, [
        for (final bar in [1, 2]) {'jsonrpc': '2.0', 'id': ++ids, 'method': 'tools/call', 'params': {'name': 'write', 'arguments': {'at': 'display', 'data': 'firstBar $bar'}}},
      ]);
      expect([for (final r in batch) (r['result'] as Map)['isError'], (a.store['display'] as Map)['firstBar']], [true, true, 5]);
      // A session begun again, as a client does after a 404 (Curator or the switch turned off and on, the 33rd begun), its
      // call made again: its first naming no project says what is showing, a change refused once; read now says it alone.
      final again = mcp.session('s1 again');
      final (anew, anewFailed) = await call('write', {'at': 'display', 'data': 'firstBar 4'}, again);
      expect([anew, anewFailed, (a.store['display'] as Map)['firstBar']],
          [startsWith('[now] Test · 3 bars\n\nnot done: the project showing'), true, 5]);
      final (briefAgain, _) = await call('read', {'at': 'brief'}, again);
      expect(briefAgain, startsWith('[now] Test · 3 bars\nseen: '));
      expect([await call('write', {'at': 'display', 'data': 'firstBar 4', 'seen': seenOf(briefAgain)}, again), (await call('read', {'at': 'now'}, mcp.session('s1 anew'))).$1],
          [('ok', false), matches(RegExp(r'^Test · 3 bars\nselected: lanes: "Flute 1"\nopen: "A" \(showing\), "B"\nseen: [a-z]{6}$'))]);
      expect((await call('read', {'at': 'now', 'project': 'C'})).$1, 'no project "C" is open: open: "A", "B"');
      showing = 'Home';
      expect(await call('read', {'at': 'now'}), ('no project is showing (Curator shows its Home): name one, open: "A", "B"', true));
      // One call at a time: one waiting is cancelled before its turn, one under way stopped.
      a.gate = Completer();
      final writing = call('write', {'at': 'display', 'data': 'firstBar 7', 'project': 'A'}), waitingId = ids + 1;
      final waiting = call('read', {'at': 'display', 'project': 'A'});
      await pumpEventQueue();
      expect(await mcp.handle(s, {'jsonrpc': '2.0', 'method': 'notifications/cancelled', 'params': {'requestId': waitingId}}), isNull);
      expect(await mcp.handle(s, {'jsonrpc': '2.0', 'method': 'notifications/cancelled', 'params': {'requestId': waitingId - 1}}), isNull);
      a.gate!.complete();
      expect([await writing, await waiting, stopped], [('ok', false), ('cancelled', true), 1]);
      // The session's client gone (DELETE, a new address, the server stopping): the same for every call of its.
      a.gate = Completer();
      final cutOff = [call('write', {'at': 'display', 'data': 'firstBar 8', 'project': 'A'}), call('write', {'at': 'display', 'data': 'firstBar 9', 'project': 'A'})];
      await pumpEventQueue();
      mcp.stop(s);
      a.gate!.complete();
      expect([...await Future.wait(cutOff), stopped, (a.store['display'] as Map)['firstBar']], [('ok', false), ('cancelled', true), 2, 8]);
      // A batch's later calls wait from its first: the session ended while the first is under way, they are never made
      // (one that names no tool there is answered so, and waits no longer).
      a.gate = Completer();
      final inBatch = mcp.handleAll(s, [
        for (final bar in [1, 2])
          {'jsonrpc': '2.0', 'id': ++ids, 'method': 'tools/call', 'params': {'name': 'write', 'arguments': {'at': 'display', 'data': 'firstBar $bar', 'project': 'A'}}},
        {'jsonrpc': '2.0', 'id': ++ids, 'method': 'tools/call', 'params': {'name': 'ask'}},
      ]);
      await pumpEventQueue();
      mcp.stop(s);
      a.gate!.complete();
      final batched = await inBatch;
      expect([
        for (final r in batched.take(2)) ((r['result'] as Map)['content'] as List).single['text'],
        (batched[2]['error'] as Map)['code'],
        s.busy,
        (a.store['display'] as Map)['firstBar'],
      ], ['ok', 'cancelled', -32602, false, 1]);
      // A name two tabs share reaches the one showing, and says no more than naming none: a change by it is refused
      // until the agent reads that one by the name, once the name reaches another than the session's calls did under
      // it, however they named it (the brief read naming none), and again once the user shows the other.
      var shut = false, nameB = 'Same';
      final twins = CuraMcp(
          projects: () => [
                if (!shut) (name: 'Same', host: a, showing: showing == 'A', selected: () => null, stop: null),
                (name: nameB, host: b, showing: showing == 'B', selected: () => null, stop: null),
              ],
          areas: a.areas,
          sources: a.sources,
          skills: a.skills,
          version: '1.0');
      final twin = twins.session('s3');
      Future<(String, bool)> same(String tool, Map<String, Object?> args, {bool named = true, CuraMcpSession? of, String as = 'Same'}) async {
        final answer = await twins.handle(of ?? twin, {'jsonrpc': '2.0', 'id': ++ids, 'method': 'tools/call', 'params': {'name': tool, 'arguments': {...args, if (named) 'project': as}}});
        final result = answer!['result'] as Map;
        return ((result['content'] as List).single['text'] as String, result['isError'] as bool);
      }

      showing = 'A';
      expect((await same('read', {'at': 'brief'}, named: false)).$2, isFalse);
      showing = 'B';
      expect([(await same('write', {'at': 'display', 'data': 'firstBar 12'})).$1, (b.store['display'] as Map)['firstBar']], [
        allOf(startsWith('[now] Test · 3 bars\n\nnot done: another project named "Same" is reached now'), endsWith('read now with project "Same", then call again with its seen')),
        isNot(12),
      ]);
      final (sameB, _) = await same('read', {'at': 'now'});
      expect([await same('write', {'at': 'display', 'data': 'firstBar 12', 'seen': seenOf(sameB)}), (b.store['display'] as Map)['firstBar']], [('ok', false), 12]);
      showing = 'A';
      expect([(await same('write', {'at': 'display', 'data': 'firstBar 13'})).$1, (a.store['display'] as Map)['firstBar']],
          [allOf(startsWith('[now] '), contains('not done: another project named "Same" is reached now')), isNot(13)]);
      final (sameA, _) = await same('read', {'at': 'brief'});
      expect([await same('write', {'at': 'display', 'data': 'firstBar 13', 'seen': seenOf(sameA)}), (a.store['display'] as Map)['firstBar']], [('ok', false), 13]);
      // The one read naming none closed, its name the other's alone now: the first change by the name is refused too
      // (what the session's calls reached under that name was another).
      final left = twins.session('s5');
      expect((await same('read', {'at': 'brief'}, named: false, of: left)).$2, isFalse);
      shut = true;
      showing = 'B';
      expect([(await same('write', {'at': 'display', 'data': 'firstBar 14'}, of: left)).$1, (b.store['display'] as Map)['firstBar']],
          [allOf(startsWith('[now] '), contains('not done: another project named "Same" is reached now')), isNot(14)]);
      final (leftB, _) = await same('read', {'at': 'now'}, of: left);
      expect([await same('write', {'at': 'display', 'data': 'firstBar 14', 'seen': seenOf(leftB)}, of: left), (b.store['display'] as Map)['firstBar']], [('ok', false), 14]);
      // The name met by a call naming it, then under the other naming none (a plain read): refused once it reaches the
      // first again, the session's calls by it having reached that one before.
      final both = twins.session('s6');
      expect(await same('write', {'at': 'display', 'data': 'firstBar 15'}, of: both), ('ok', false));
      shut = false;
      showing = 'A';
      expect((await same('read', {'at': 'display'}, named: false, of: both)).$1, startsWith('[now] '));
      shut = true;
      showing = 'B';
      expect([(await same('write', {'at': 'display', 'data': 'firstBar 16'}, of: both)).$1, (b.store['display'] as Map)['firstBar']],
          [contains('not done: another project named "Same" is reached now'), 15]);
      // A session's first by a name two tabs have, refused as the one showing; made once the name is one tab's.
      shut = false;
      showing = 'A';
      final fresh = twins.session('s7');
      expect((await same('write', {'at': 'display', 'data': 'firstBar 17'}, of: fresh)).$1, contains('not done: several projects are named "Same", and this is the one showing'));
      nameB = 'Other';
      expect([await same('write', {'at': 'display', 'data': 'firstBar 17'}, of: fresh), (a.store['display'] as Map)['firstBar']], [('ok', false), 17]);
      // A project saved under the name of one read and closed: a change by the name refused, whatever the calls naming
      // none reached of it meanwhile.
      final saved = twins.session('s8');
      expect((await same('read', {'at': 'brief'}, named: false, of: saved)).$2, isFalse);
      showing = 'B';
      expect((await same('read', {'at': 'now'}, named: false, of: saved)).$2, isFalse);
      shut = true;
      nameB = 'Same';
      expect((await same('read', {'at': 'display'}, named: false, of: saved)).$2, isFalse);
      expect([(await same('write', {'at': 'display', 'data': 'firstBar 18'}, of: saved)).$1, (b.store['display'] as Map)['firstBar']],
          [contains('not done: another project named "Same" is reached now'), 15]);
      // A tab whose name ends in a space ("Same .pdf") named as read now lists it: the name its twin has too, never the
      // twin's alone (made there at once, before); the brief's seen, read naming none, given by the name.
      shut = false;
      nameB = 'Same ';
      final spaced = twins.session('s9');
      final (spacedBrief, _) = await same('read', {'at': 'brief'}, named: false, of: spaced);
      expect([
        await same('write', {'at': 'display', 'data': 'firstBar 19', 'seen': seenOf(spacedBrief)}, of: spaced, as: 'Same '),
        (b.store['display'] as Map)['firstBar'],
        (a.store['display'] as Map)['firstBar'],
      ], [('ok', false), 19, 17]);
      nameB = 'Same';
      showing = 'A';
      // Curator showing its Home, one project open: a call naming none reaches that one, and a refusal says so (that
      // the user shows another, before).
      final home = twins.session('s10');
      expect((await same('read', {'at': 'brief'}, named: false, of: home)).$2, isFalse);
      shut = true;
      showing = 'Home';
      expect([
        (await same('write', {'at': 'display', 'data': 'firstBar 20'}, named: false, of: home)).$1,
        (await same('write', {'at': 'display', 'data': 'firstBar 20'}, named: false, of: twins.session('s11'))).$1,
        (b.store['display'] as Map)['firstBar'],
      ], [
        endsWith('not done: another project is the only one open now. read now, then call again with its seen'),
        endsWith('not done: the only project open may not be the one read before. read now, then call again with its seen'),
        19,
      ]);
      shut = false;
      showing = 'A';
      // What is showing said before a page as long as a result may be: the page's last line, where to read on, kept.
      final small = CuraMcp(
          projects: () => [(name: 'A', host: a, showing: true, selected: () => null, stop: null)], areas: a.areas, sources: a.sources, skills: a.skills, version: '1.0', most: 200);
      a.status = 'Test · 3 bars · ${'the tab showing, ' * 4}at bar 2';
      final paged = await small.handle(small.session('s4'), {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/call', 'params': {'name': 'read', 'arguments': {'at': '?'}}});
      expect((((paged!['result'] as Map)['content'] as List).single as Map)['text'], allOf(startsWith('[now] ${a.status}\n\nlanes: '), endsWith('\n[lines 1-3 of 6: read from 4]')));
      a.status = 'Test · 3 bars';
      // A project the agent reached, then closed: the session keeps nothing of it, its host collected.
      final open = <CuraMcpProject>[];
      final keeping = CuraMcp(projects: () => open, areas: a.areas, sources: a.sources, skills: a.skills, version: '1.0'), keeper = keeping.session('s2');
      await keeping.handle(keeper, {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '2025-06-18'}});
      final closed = await _reachedThenClosed(keeping, keeper, open);
      await _collected();
      expect([closed.target, keeper.protocol], [isNull, '2025-06-18']);
      // JSON-RPC's own errors; a notification or a response answered with nothing.
      expect((await ask('tools/call', {'name': 'ask', 'arguments': {}}))!['error'], {'code': -32602, 'message': 'there is no tool ask'});
      expect(((await ask('resources/list'))!['error'] as Map)['code'], -32601);
      expect((await ask('ping'))!['result'], isEmpty);
      expect([await mcp.handle(s, {'jsonrpc': '2.0', 'method': 'notifications/initialized'}), await mcp.handle(s, {'jsonrpc': '2.0', 'id': 9, 'result': {}})], [null, null]);
      // With no project open, read now / ? / help / skill still answer cleanly.
      {
        final empty = CuraMcp(projects: () => const [], areas: a.areas, sources: a.sources, skills: a.skills, version: '1.0'), es = empty.session('empty');
        Future<(String, bool)> askEmpty(String at) async {
          final r = (await empty.handle(es, {'jsonrpc': '2.0', 'id': ++ids, 'method': 'tools/call', 'params': {'name': 'read', 'arguments': {'at': at}}}))!['result'] as Map;
          return (((r['content'] as List).single as Map)['text'] as String, r['isError'] as bool);
        }
        expect([await askEmpty('now'), await askEmpty('skill tidy'), (await askEmpty('help commands')).$2, (await askEmpty('display')).$2], [
          ('No project is open in Curator.\nopen: none', false),
          ('transition 0.3\nbarNumbers true', false),
          false,
          true,
        ]);
      }
      // Concurrent calls sharing a JSON-RPC id never clobber each other's waiting state when one finishes.
      {
        final dup = mcp.session('dup');
        a.gate = Completer();
        final first = mcp.handleAll(dup, [
          {'jsonrpc': '2.0', 'id': 42, 'method': 'tools/call', 'params': {'name': 'write', 'arguments': {'at': 'display', 'data': 'firstBar 2', 'project': 'A'}}},
        ]);
        final second = mcp.handleAll(dup, [
          {'jsonrpc': '2.0', 'id': 42, 'method': 'tools/call', 'params': {'name': 'read', 'arguments': {'at': 'display', 'project': 'A'}}},
        ]);
        await pumpEventQueue();
        expect(dup.busy, isTrue);
        a.gate!.complete();
        await first;
        await second;
        expect(dup.busy, isFalse);
      }
      expect((await mcp.handle(s, 'hi'))!['error'], {'code': -32600, 'message': 'not a JSON-RPC message'});
      expect(CuraMcp.initializes({'id': 1, 'method': 'initialize'}), isTrue);
    }
  });
}

/// A project [mcp]'s [session] reaches once, as an agent's call naming none does, then closed: a
/// weak reference to its host, which nothing else holds.
class _LazyDocsCode extends CuraTestCode {
  var _ready = false;
  @override
  Future<void> prepare() async {
    await Future<void>.delayed(Duration.zero);
    _ready = true;
  }

  @override
  List<String> get topics => _ready ? const ['intro'] : const [];
  @override
  Future<String?> doc(String topic) async => _ready && topic == 'intro' ? 'hello world' : null;
}

Future<WeakReference<CuraHost>> _reachedThenClosed(CuraMcp mcp, CuraMcpSession session, List<CuraMcpProject> open) async {
  final host = CuraTestHost();
  open.add((name: 'Closed', host: host, showing: true, selected: () => null, stop: null));
  final answer = await mcp.handle(session, {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/call', 'params': {'name': 'read', 'arguments': {'at': 'display'}}});
  expect((answer!['result'] as Map)['isError'], isFalse);
  open.clear();
  return WeakReference(host);
}

/// Once the VM has made two full collections (what `reachabilityBarrier` counts), allocating till
/// it does, as leak_tracker's forceGC: what nothing holds is gone.
Future<void> _collected() async {
  final barrier = reachabilityBarrier, storage = <List<int>>[];
  while (reachabilityBarrier < barrier + 2) {
    await Future<void>.delayed(Duration.zero);
    storage.add(List.filled(30000, 0));
    if (storage.length > 100) storage.removeAt(0);
  }
}

/// Cura's test host with its source as files whose writes wait, while [gate] is open, for it to
/// complete.
class CuraGatedHost extends CuraSourceHost {
  Completer<void>? gate;

  @override
  Future<String?> write(String area, Map<String, Object?> data) async {
    await gate?.future;
    return super.write(area, data);
  }
}
