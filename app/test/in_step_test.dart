// What is made or copied from elsewhere is in step with it: every text the code translates is in
// the template (assets/l10n/curator.pot, `make l10n`), every language's file has the template's
// texts with the same placeholders and the languages the app ships are wholly translated, the
// shortcuts' names are there too, docs/extension-api.md, docs/plugin-api.md, docs/lane-script.md
// and docs/web-plugin-api.md are the guides and the APIs as they are (`make extension-docs`,
// `make plugin-docs`, `make script-docs`, `make web-plugin-docs`), what is built from TypeScript is built from it
// as it is (`make web-plugins`), docs/project-format.md names every module a project is saved in,
// the commands plugins are told of are the app's, the licence the app carries is the repository's,
// Hide AI features leaves out what asks a remote model, and the user's own agent Cura's harness,
// Cura's tools served to it over MCP as the protocol says.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:curated_score/ai_providers.dart';
import 'package:curated_score/cura_chat.dart' show curaCaching;
import 'package:curated_score/cura_prefs.dart';
import 'package:curated_score/app_settings.dart';
import 'package:curated_score/ai_usage.dart';
import 'package:curated_score/cura_code.dart' show CuraCodeKinds, CuraCodeRuns;
import 'package:curated_score/cura_mcp.dart';
import 'package:curated_score/key_bindings.dart';
import 'package:curated_score/l10n/l10n.dart';
import 'package:curated_score/l10n/po.dart';
import 'package:curated_score/project_modules.dart';
import 'package:curated_score/remote_ai.dart';
import 'package:curated_score/settings_dialog.dart' show settingsPages;
import 'package:curated_score/toolbar_layout.dart' show BarItem;
import 'package:curated_score/web_player/player.dart' show pageIcons;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, TextEditingValue, TextSelection;

import 'package:score_engine/score_engine.dart'
    show BeatGrid, CuraArea, CuraHost, CuraMcpProject, CuraMemory, CuraTools, CuraWire, ExtensionApi, LoadedScore, PluginApi, ScoreTimeline;

import '../tool/extension_docs.dart';
import '../tool/plugin_docs.dart';
import '../tool/script_docs.dart';
import '../tool/web_plugin_docs.dart';

void main() {
  test('in step: the translations’ template and every language, the shortcuts’ names, the API docs, the file format’s modules, plugins’ commands, the licence, what Hide AI features leaves out, and the user’s own agent: Cura’s harness left out, its tools served over MCP', () async {
    PoFile read(String path) => PoFile.parse(File(path).readAsStringSync());
    final template = read('assets/l10n/curator.pot');
    final keys = {for (final e in template.entries) e.key};

    // Every text the code translates is in the template, which tool/l10n.dart has synced.
    final missing = <String>[];
    for (final file in [for (final folder in translatedFolders) ...Directory(folder).listSync(recursive: true).whereType<File>()]) {
      if (!file.path.endsWith('.dart') || file.path.contains('l10n')) continue;
      for (final key in translatedLiterals(file.readAsStringSync())) {
        if (!keys.contains(key)) missing.add('${file.path}: $key');
      }
    }
    for (final file in [for (final folder in bundledScriptFolders) ...Directory(folder).listSync(recursive: true).whereType<File>()]) {
      if (!file.path.endsWith('.lua') && !file.path.endsWith('.json')) continue;
      for (final key in extensionTexts(file.path, file.readAsStringSync())) {
        if (!keys.contains(key)) missing.add('${file.path}: $key');
      }
    }
    expect(missing, isEmpty, reason: 'run `make l10n`');
    expect(keys, hasLength(template.entries.length), reason: 'a text twice in curator.pot');

    // Each command's name, help and heading too (enum data, put in by hand).
    for (final command in KeyCommand.values) {
      expect(keys, contains(command.label), reason: command.name);
      if (command.help case final help?) expect(keys, contains(help), reason: '${command.name}: help');
      final group = command.group;
      if (group != 'Curator') expect(keys.contains(group) || keys.contains('heading\u0004$group'), isTrue, reason: group);
      // Its own keys can be given back to it (Cura's \ has no ⌘).
      for (final key in command.defaults) {
        expect(command.refuses(key), isNull, reason: '${command.name}: its own key');
      }
    }

    // Each language has the template's texts, with the same placeholders.
    final placeholder = RegExp(r'\{\w+\}');
    Set<String> placeholders(String text) => {for (final m in placeholder.allMatches(text)) m[0]!};
    final listed = {for (final l in AppLanguage.values) ?l.file};
    for (final file in Directory('assets/l10n').listSync().map((f) => f.path).where((p) => p.endsWith('.po'))) {
      final po = read(file), language = AppLanguage.of(file.split('/').last.replaceAll('.po', ''));
      expect({for (final e in po.entries) e.key}, keys, reason: '$file: run `make l10n`');
      for (final e in po.entries) {
        if (e.text.isNotEmpty) expect(placeholders(e.text), placeholders(e.id), reason: '$file: ${e.id}');
      }
      // The languages translated here are kept whole; one Crowdin adds may be partly translated.
      // Crowdin writes a translation that is the English as none, so a text of one word at most
      // (a name, a unit, a key: Lua, ms, OK) may be empty; a phrase never is.
      if (const {'zh-Hans', 'zh-Hant', 'ja'}.contains(language.tag)) {
        bool asEnglish(PoEntry e) => e.text.isEmpty && RegExp('[A-Za-z]+').allMatches(e.id.replaceAll(placeholder, '')).length <= 1;
        expect([for (final e in po.entries) if ((e.text.isEmpty && !asEnglish(e)) || e.fuzzy) e.key], isEmpty, reason: '$file: untranslated');
      }
      // Each file with anything translated is a language of the menu's, found as the app starts.
      expect(listed.contains(file), po.table.isNotEmpty, reason: '$file: listed');
      expect(Strings.tableOf(language), po.table.isEmpty ? isEmpty : po.table, reason: '$file: loaded');
    }
    expect(AppLanguage.of('ko_KR').tag, 'ko-KR');
    expect(AppLanguage.named('chineseTraditional'), AppLanguage.of('zh-Hant')); // as kept before
    // A catalog reads back as it was written.
    final po = read(AppLanguage.of('zh-Hant').file!);
    expect(PoFile.parse(po.toString()).toString(), po.toString());
    expect(po.table['Align\nSet the anchors from the recording'], contains('\n'));
    // A guess (fuzzy) is left out with a context as without one, and its places are kept.
    final guessed = PoFile.parse('msgid ""\nmsgstr ""\n\n#: a.dart\n#, fuzzy\nmsgctxt "verb"\nmsgid "Record"\nmsgstr "x"\n#, fuzzy\nmsgid "Stop"\nmsgstr "y"\n');
    expect(guessed.table, isEmpty);
    expect([for (final e in guessed.entries) '${e.key} ${e.fuzzy} ${e.references}'], ['verb\u0004Record true [a.dart]', 'Stop true []']);

    // docs/extension-api.md is the guide and the API as they are now.
    final guide = File('assets/help/extensions.md').readAsStringSync();
    expect(File('../docs/extension-api.md').readAsStringSync(), extensionDocs(guide), reason: 'run `make extension-docs`');
    expect(File('../docs/plugin-api.md').readAsStringSync(), pluginDocs(File('assets/help/plugins.md').readAsStringSync()), reason: 'run `make plugin-docs`');
    expect(File('../docs/lane-script.md').readAsStringSync(), laneScriptDocs(File('assets/help/script.md').readAsStringSync()), reason: 'run `make script-docs`');
    // Cura reads an editor's docs a topic at a time: together, each named once, they are the docs.
    for (final docs in [ExtensionApi.docs(guide), PluginApi.docs(File('assets/help/plugins.md').readAsStringSync())]) {
      final topics = CuraTools.sections(docs);
      expect([topics.map((t) => t.text).join(), topics.map((t) => t.topic).toSet().length], [docs, topics.length]);
    }

    // docs/project-format.md's table of modules is ProjectModules.all, in its order: each one's id,
    // version, whether it may go unread and whether a settings file has it.
    String yes(bool b) => b ? 'yes' : 'no';
    expect([
      for (final m in RegExp(r'^\| `([a-z][a-z0-9-]*)` \| (\d+) \| (yes|no) \| (yes|no) \|', multiLine: true).allMatches(File('../docs/project-format.md').readAsStringSync()))
        '${m[1]} ${m[2]} ${m[3]} ${m[4]}',
    ], [
      for (final m in ProjectModules.all) '${m.id} ${m.version} ${yes(m.optional)} ${yes(ProjectModules.settings.contains(m))}',
    ], reason: 'docs/project-format.md names the modules as they are');

    // docs/web-plugin-api.md is the web plugins' guide and their API as TypeScript declares it;
    // what is built from TypeScript (the web player's plugin host, Curator's own web plugins'
    // main.js) was built from the sources as they are, and is as it was built.
    expect(File('../docs/web-plugin-api.md').readAsStringSync(),
        webPluginDocs(File('assets/help/web-plugins.md').readAsStringSync(), File('assets/web_plugins/curator-web.d.ts').readAsStringSync()),
        reason: 'run `make web-plugin-docs`');
    String seal(List<String> paths) => '${sha256.convert([
          for (final path in paths..sort()) ...'$path\n${sha256.convert(File('../$path').readAsBytesSync())}\n'.codeUnits,
        ])}';
    final folders = Directory('assets/web_plugins').listSync().whereType<Directory>().toList();
    final typescript = [
      'web_plugins/host.ts',
      for (final f in Directory('assets/web_plugins').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.ts')) 'app/${f.path}',
    ];
    final built = ['app/web/plugin_host.js', for (final folder in folders) 'app/${folder.path}/main.js'];
    expect(File('../web_plugins/sources.sha256').readAsStringSync(), 'sources ${seal(typescript)}\nbuilt ${seal(built)}\n', reason: 'run `make web-plugins`');
    // Each icon and event the types name is one the host knows (`curator.has`), and the player draws the icons.
    final types = File('assets/web_plugins/curator-web.d.ts').readAsStringSync(), host = File('../web_plugins/host.ts').readAsStringSync();
    final icons = RegExp(r'"(\w+)"').allMatches(RegExp(r'export type Icon =([^;]+);').firstMatch(types)![1]!).map((m) => m[1]!).toSet();
    final events = RegExp(r'^  (\w+): ', multiLine: true).allMatches(RegExp(r'export interface Events \{(.+?)^\}', multiLine: true, dotAll: true).firstMatch(types)![1]!).map((m) => m[1]!).toSet();
    Set<String> known(String name) => RegExp(r'"([\w.]+)"').allMatches(RegExp('const $name[^=]*= \\[([^\\]]+)\\]').firstMatch(host)![1]!).map((m) => m[1]!).toSet();
    expect(known('icons'), icons);
    expect(known('events'), events);
    expect(pageIcons.keys.toSet(), icons);

    // The commands plugins are told of (PluginApi.commands) are the app's: each of the menus'
    // and the editor's own, by its name, its title and whether its key can be changed, with
    // About, which has no key.
    final told = {for (final c in PluginApi.commands) c.id: c};
    final own = [for (final c in KeyCommand.values) if (c.place == KeyPlace.menus || c.place == KeyPlace.editor) c];
    expect(told.keys.toSet().difference({for (final c in own) c.name}), {'about'});
    // And every menu command is told, but the system's own on macOS (hide, quit, the window's).
    expect({for (final c in own) if (c.place == KeyPlace.menus && !c.macOnly && !told.containsKey(c.name)) c.name}, isEmpty);
    for (final c in own) {
      if (told[c.name] case final command?) {
        expect((command.title, command.rebind), (c.label, c.editable), reason: c.name);
        // (The tabs' two are in Window on macOS, where the API puts them, and in View elsewhere.)
        if (c.place == KeyPlace.menus && command.menu != 'Window') expect(command.menu, c.group, reason: c.name);
      }
    }

    // The licence the app carries (Settings ▸ About ▸ Licenses) is the repository's.
    expect(File('assets/LICENSE.txt').readAsStringSync(), File('../LICENSE').readAsStringSync());
    // And what flutter_soloud builds in, beside its own: each library's notice.
    final soloud = File('assets/licenses/flutter_soloud.txt').readAsStringSync();
    for (final library in ['SoLoud', 'libogg', 'libvorbis', 'libopus', 'libFLAC', 'PFFFT', 'Signalsmith Stretch', 'Signalsmith Linear']) {
      expect(soloud, contains('\n$library'), reason: library);
    }

    // Cura's wire is the provider's format, by name.
    expect({for (final f in AiFormat.values) f.name}, {for (final w in CuraWire.values) w.name});

    // Every request asking a model is counted where it leaves, whatever asked; a model list and a refusal aren't.
    var streamTries = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      await request.drain<void>();
      if (request.uri.path.contains('stream')) {
        if (++streamTries == 1) {
          request.response
            ..statusCode = 429
            ..headers.set(HttpHeaders.retryAfterHeader, '0')
            ..headers.contentType = ContentType.json
            ..write('{"error":{"message":"slow down"}}');
          await request.response.close();
          return;
        }
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8')
          ..write('data: {"choices":[{"delta":{"content":"Hel"}}]}\n\n'
              'data: {"choices":[{"delta":{"content":"lo"},"finish_reason":"stop"}],"usage":{"prompt_tokens":4,"completion_tokens":2}}\n\n'
              'data: [DONE]\n\n');
        await request.response.close();
        return;
      }
      final asked = request.method == 'POST' && !request.uri.path.contains('wrong');
      request.response
        ..statusCode = request.method == 'GET' || asked ? 200 : 500
        ..headers.contentType = ContentType.json
        ..write(request.method == 'GET'
            ? '{"data":[{"id":"m"}]}'
            : '{"choices":[{"message":{"content":"Hi"}}],"usage":{"prompt_tokens":3,"completion_tokens":1}}');
      await request.response.close();
    });
    final uses = <AiUse>[];
    AiClient.onUse = uses.add;
    try {
      final local = AiProvider.builtIns.first.copyWith(apiKey: 'k', baseUrl: 'http://127.0.0.1:${server.port}');
      await AiClient(local, AiFeature.test).test('m');
      await AiClient(local, AiFeature.test).models();
      await expectLater(AiClient(local.copyWith(path: '/wrong'), AiFeature.pdfRead).test('m'), throwsA(isA<AiError>()));
      expect([for (final u in uses) (u.feature, u.provider.id, u.model, u.tokens)], [(AiFeature.test, local.id, 'm', (input: 3, cached: 0, output: 1))]);
      // postStream retries transient 429 (honouring Retry-After) and streams deltas live while counting usage.
      final deltas = <String>[];
      final streamed = await AiClient(local.copyWith(path: '/stream'), AiFeature.cura).postStream('m', {'model': 'm', 'messages': const []}, onText: deltas.add);
      expect([streamTries, deltas, CuraWire.openai.reply(streamed).turn.text, uses.last.tokens], [2, ['Hel', 'lo'], 'Hello', (input: 4, cached: 0, output: 2)]);
      uses.removeLast();
      // And kept as Statistics shows it: by what asked, by model with its provider's name as it was, Cura's most used; read back as written.
      final count = AiUsage.memory()
        ..add(uses.single)
        ..add((feature: AiFeature.cura, provider: local, model: 'm', tokens: (input: 100, cached: 60, output: 9)))
        ..called((tool: 'read', area: 'lanes'))
        ..called((tool: 'read', area: 'lanes'))
        ..called((tool: 'plan', area: null));
      final again = AiUsage.parse(count.write());
      expect([again.total, again.features[AiFeature.cura], again.models['${local.id}/m']?.provider, again.tools],
          [(requests: 2, input: 103, cached: 60, output: 10), (requests: 1, input: 100, cached: 60, output: 9), local.name, {'read lanes': 2, 'plan': 1}]);
      expect([AiUsage.parse('{"features":{"cura":[1,-2,0,0],"x":[1,1,1,1]},"tools":{"a":"b"}}').isEmpty, AiUsage.parse('[').isEmpty], [true, true]);
      // A model new past the most kept is counted, in the least one's place.
      final full = AiUsage.memory();
      for (var i = 0; i <= AiUsage.mostModels; i++) {
        full.add((feature: AiFeature.cura, provider: local, model: 'm$i', tokens: (input: i == AiUsage.mostModels ? 1 : 1000 + i, cached: 0, output: 0)));
      }
      expect([full.models.length, full.models.containsKey('${local.id}/m${AiUsage.mostModels}'), full.models.containsKey('${local.id}/m0')], [AiUsage.mostModels, true, false]);
      expect((count..reset()).isEmpty, isTrue);
      // Cura's window: Auto the model's context (64K unknown), a size chosen never past the context; the history's budget
      // three quarters of what is left after an answer.
      final sized = local.copyWith(models: ['big', 'small', 'm'], details: {'big': const AiModelInfo(context: 1000000), 'small': const AiModelInfo(context: 32000)});
      final cura = AppSettings.memory();
      List<int> window() => [for (final m in ['big', 'small', 'm']) cura.curaWindow((provider: sized, model: m))];
      expect([window(), cura.curaBudget((provider: sized, model: 'big'))], [[1000000, 32000, 64000], (1000000 - CuraWire.maxTokens) * 3 ~/ 4]);
      cura.curaContext = 600000;
      expect([window(), cura.curaBudget((provider: sized, model: 'small'))], [[600000, 32000, 600000], (32000 - CuraWire.maxTokens) * 3 ~/ 4]);
      // How Cura answers and works: as before none was chosen; a language by its name in English, Curator's as it is now, one
      // the app no longer has read as the prompt's; what they say about themselves cut as their instructions are.
      expect(cura.curaPrefs, CuraTools.plain);
      cura
        ..curaLanguage = 'ja'
        ..curaDetailed = true
        ..curaAskFirst = true;
      expect(cura.curaPrefs, (language: 'Japanese', detailed: true, askFirst: true));
      cura
        ..language = AppLanguage.of('zh-Hant')
        ..curaLanguage = 'app';
      expect(cura.curaPrefs.language, 'Chinese Traditional');
      cura
        ..language = AppLanguage.english
        ..curaLanguage = 'xx';
      expect([cura.curaLanguage, cura.curaPrefs.language], ['', null]);
      cura.curaAbout = ' ${'a' * 2001}';
      expect(cura.curaAbout.length, 2000);
      // Cura's memory: notes read tidy (a line each, none empty, ids unique), kept by the user or by Cura (who knows only those
      // on), 40 at most; given to Cura while it is on.
      expect(CuraNotes.read('[{"id":2,"text":"a\\nb"},{"id":2,"text":"c","on":false,"by":"cura"},{"text":" "},{"text":"d"},5]'),
          [(id: 2, text: 'a b', on: true, byCura: false), (id: 3, text: 'c', on: false, byCura: true), (id: 4, text: 'd', on: true, byCura: false)]);
      expect([CuraNotes.read('['), CuraNotes.read('{}'), CuraNotes.line('${'é' * 299}😀')], [isEmpty, isEmpty, 'é' * 299]);
      // Written over what was kept, what this version can't read there kept as it was (a newer version's): a note's fields it
      // doesn't know, an entry not a note as it reads one, a note past the most it keeps.
      expect(CuraNotes.write([(id: 1, text: 'a2', on: true, byCura: true), (id: 3, text: 'c', on: true, byCura: false)],
              over: '[{"id":1,"text":"a","on":false,"tags":["x"]},{"kind":"file"},{"id":2,"text":"b"}]'),
          '[{"id":1,"text":"a2","by":"cura","tags":["x"]},{"id":3,"text":"c"},{"kind":"file"}]');
      final past = '[${[for (var i = 1; i <= CuraMemory.most + 1; i++) '{"id":$i,"text":"n$i"}'].join(',')}]';
      expect([CuraNotes.read(past).length, CuraNotes.write(CuraNotes.read(past), over: past)], [CuraMemory.most, past]);
      expect([cura.keepCuraNote(null, 'Strings first'), cura.keepCuraNote(null, 'Bars\nfrom 1', byCura: true), cura.keepCuraNote(null, ' ')],
          [null, null, 'a note needs text']);
      cura.setCuraNoteOn(1, false);
      expect([cura.keepCuraNote(1, 'x', byCura: true), cura.keepCuraNote(1, 'Strings last'), cura.curaMemoryView!.notes],
          ['there is no note m1', null, [(id: 2, text: 'Bars from 1')]]);
      expect(cura.keepCuraNote(2, 'Bars from 1 '), isNull, reason: 'saved as it was: still the note Cura kept');
      expect([for (final n in cura.curaMemory) (n.id, n.text, n.on, n.byCura)], [(1, 'Strings last', false, false), (2, 'Bars from 1', true, true)]);
      for (var i = 2; i < CuraMemory.most; i++) {
        cura.keepCuraNote(null, 'n$i');
      }
      expect([cura.curaMemory.length, cura.keepCuraNote(null, 'one more', byCura: true)], [CuraMemory.most, startsWith('memory is full')]);
      cura.curaMemoryOn = false;
      expect(cura.curaMemoryView, isNull);
      // The user's commands: read tidy (a name of theirs once, none of Curator's, a prompt trimmed); typed only at a prompt's very
      // start, a name then a space or nothing; what follows filling {input}, else after the prompt.
      expect(CuraCommands.read('[{"name":"tidy","text":" A "},{"name":"tidy","text":"B"},{"name":"clear","text":"C"},{"name":"Up","text":"D"},'
          '{"name":"x","text":" "},7]'), [(name: 'tidy', text: 'A')]);
      expect(CuraCommands.write([(name: 'tidy', text: 'B'), (name: 'new', text: 'N')], over: '[{"name":"tidy","text":"A","model":"m"},{"name":"Up","text":"D"},{"name":"gone","text":"G"},7]'),
          '[{"name":"tidy","text":"B","model":"m"},{"name":"new","text":"N"},{"name":"Up","text":"D"},7]', reason: 'a name not allowed here kept as it was');
      expect([CuraCommands.of('/Tidy  bars 3 '), CuraCommands.of('／clear'), CuraCommands.of(' /tidy'), CuraCommands.of('/Users/x'), CuraCommands.of('/tidy\nx')],
          [(name: 'tidy', rest: 'bars 3'), (name: 'clear', rest: ''), null, null, (name: 'tidy', rest: 'x')]);
      expect([CuraCommands.expand('Tidy {input} up.', 'bars 3'), CuraCommands.expand('Tidy up.', 'bars 3'), CuraCommands.expand('Tidy up.', '')],
          ['Tidy bars 3 up.', 'Tidy up.\n\nbars 3', 'Tidy up.']);
      expect([CuraCommands.matching('/t', ['clear', 'tidy', 'tune']), CuraCommands.matching('/', ['clear']), CuraCommands.matching('/tidy x', ['tidy'])],
          [['tidy', 'tune'], ['clear'], null]);
      // A name as it is typed: tidied, the caret kept among what is; nothing past 30 characters taken, nor one at its end pushed off.
      TextEditingValue at(String text, int caret) => TextEditingValue(text: text, selection: TextSelection.collapsed(offset: caret));
      const named = 'abcdefghijklmnopqrstuvwxyz0123';
      expect([CuraCommands.naming(at('', 0), at('/Tidy Up!', 9)), CuraCommands.naming(at('ty', 1), at('tXy', 2)), CuraCommands.naming(at(named, 1), at('ax${named.substring(1)}', 2))],
          [at('tidy-up', 7), at('txy', 2), at(named, 1)]);
      // The cache each provider is asked for: Anthropic's own an hour's marks, another of its format marks alone; OpenRouter's
      // a key, and an hour's marks for a Claude; OpenAI's a key; DeepSeek's, Gemini's and OpenAI's format at another address nothing.
      AiProvider builtIn(String id) => AiProvider.builtIns.firstWhere((p) => p.id == id);
      expect([
        curaCaching(builtIn('anthropic'), 'claude-x'),
        curaCaching(builtIn('anthropic').copyWith(baseUrl: 'https://proxy.example/v1'), 'claude-x'),
        curaCaching(builtIn('openrouter'), 'anthropic/claude-x'),
        curaCaching(builtIn('openrouter'), 'deepseek/x'),
        curaCaching(builtIn('openai'), 'gpt-x'),
        curaCaching(builtIn('deepseek'), 'x'),
        curaCaching(builtIn('gemini'), 'x'),
        curaCaching(sized, 'big'),
      ], [
        (marks: true, hour: true, key: false),
        (marks: true, hour: false, key: false),
        (marks: true, hour: true, key: true),
        (marks: false, hour: false, key: true),
        (marks: false, hour: false, key: true),
        for (var i = 0; i < 3; i++) (marks: false, hour: false, key: false),
      ]);
    } finally {
      AiClient.onUse = null;
      await server.close(force: true);
    }

    // Hide AI features: no page of remote AI in Settings, and nothing asked of one, whatever asks.
    expect(settingsPages(aiHidden: false), containsAllInOrder(['Remote AI Provider', 'Cura']));
    expect(settingsPages(aiHidden: true), isNot(anyOf(contains('Remote AI Provider'), contains('Cura'))));
    RemoteAi.hidden = true;
    try {
      final client = AiClient(AiProvider.builtIns.first.copyWith(apiKey: 'k'), AiFeature.test);
      await expectLater(client.test('m'), throwsA(isA<AiError>()));
      await expectLater(client.models(), throwsA(isA<AiError>()));
      // A command that asks one is left out, not greyed out: no key, no menu item, no toolbar button.
      expect(RemoteAi.leaves('open'), isFalse);
      expect([for (final c in KeyCommand.values) if (c.shown && (c.ai || (PluginApi.command(c.name)?.ai ?? false))) c], isEmpty);
      expect([KeyCommand.codeCura.ai, CuraCodeRuns.of(Object(), 'x', CuraCodeKinds.extension)], [isTrue, isNull], reason: 'no panel, no key');
      expect([for (final b in BarItem.values) if (b.leftOut != (b.command != null && (PluginApi.command(b.command!)?.ai ?? false))) b], isEmpty);
    } finally {
      RemoteAi.hidden = false;
    }

    // Bring your own agent: Cura's harness left out (Edit ▸ Cura… and its key, the code editors' key and panels, the toolbar's
    // button), nothing else; Cura's tools served over MCP's Streamable HTTP, from this computer only, to a client giving the token.
    var port = 23731;
    while (true) {
      try {
        await (await ServerSocket.bind(InternetAddress.loopbackIPv4, port)).close();
        break;
      } on SocketException {
        port++;
      }
    }
    final withAgent = AppSettings.memory()..curaMcpPort = port;
    final projects = <CuraMcpProject>[];
    final served = CuraMcpServer(withAgent)..attach(() => projects), lately = CuraMcpServer.lately;
    final http = HttpClient();
    Future<void> settle(bool Function(CuraMcpState s) done) async {
      for (var i = 0; i < 200 && !done(CuraMcpServer.state.value); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    Future<({int status, String? session, Object? body, HttpHeaders headers})> send(String method, String path,
        {Object? body, Map<String, String> headers = const {}, String? host}) async {
      final request = await http.openUrl(method, Uri.parse('http://127.0.0.1:$port$path'));
      if (host != null) request.headers.host = host;
      if (body != null) request.headers.contentType = ContentType.json;
      headers.forEach(request.headers.set);
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close();
      final text = await utf8.decodeStream(response);
      // A stream (SSE): its last event's data, after the comment it begins with at once.
      final events = response.headers.contentType?.mimeType == 'text/event-stream' ? text.split('\n\n') : null;
      if (events != null) expect([events.first, events[events.length - 2]], [':', startsWith('event: message\ndata: ')]);
      final json = events == null ? text : events[events.length - 2].split('\ndata: ').last;
      return (status: response.statusCode, session: response.headers.value('mcp-session-id'), body: json.isEmpty ? null : jsonDecode(json), headers: response.headers);
    }

    Object? errorOf(Object? body) => ((body as Map)['error'] as Map)['code'];
    Map<String, Object?> rpc(String method, [Object? id, Map<String, Object?>? params]) => {'jsonrpc': '2.0', 'id': ?id, 'method': method, 'params': ?params};
    try {
      withAgent.curaOwnAgent = true;
      expect([RemoteAi.harness, RemoteAi.leaves('cura'), RemoteAi.leaves('open'), KeyCommand.cura.shown, KeyCommand.codeCura.shown, KeyCommand.open.shown],
          [false, true, false, false, false, true]);
      // Its key still its own, so not another's too once the switch is off.
      const backslash = KeyChord(LogicalKeyboardKey.backslash);
      expect([KeyMap.standard.takenBy(KeyCommand.metronome, backslash), KeyMap.standard.holderOf(backslash)], [KeyCommand.cura, KeyCommand.cura]);
      // A user's own \ from before it was Cura's: their command left with none, told of, and so saved (told once).
      final before = KeyMap.read(jsonEncode({KeyCommand.metronome.name: backslash.write()}));
      expect([before.taken, before.keysOf(KeyCommand.metronome), KeyMap.read(before.write()).taken],
          [[(command: KeyCommand.metronome, key: backslash, by: KeyCommand.cura)], isEmpty, isEmpty]);
      expect([for (final b in BarItem.values) if (b.leftOut) b], [BarItem.cura]);
      await settle((s) => s.port != null);
      final listening = CuraMcpServer.state.value;
      expect([listening.port, listening.taken, listening.error, listening.agents], [port, null, null, isEmpty]);
      // Claude Code's command a command a line, passing the token in Authorization rather than the URL path.
      expect(CuraMcpServer.claudeCode(7731, 'tok').split('\n'), [
        'claude mcp remove -s user curator',
        'claude mcp add -s user --transport http --header "Authorization: Bearer tok" curator http://127.0.0.1:7731/mcp',
      ]);
      final path = Uri.parse(CuraMcpServer.address(port, withAgent.curaMcpToken)).path, init = rpc('initialize', 1, {
        'protocolVersion': '2025-06-18',
        'clientInfo': {'name': 'claude-code'},
      });
      // Never from a page in a browser (another site's, or one reaching this port by another name), nor without the token.
      expect([
        (await send('POST', path, body: init, headers: {'origin': 'https://example.com'})).status,
        (await send('POST', path, body: init, host: 'rebound.example.com')).status,
        (await send('POST', path, body: init, headers: {'origin': 'null'})).status,
        (await send('POST', '/mcp/nope', body: init)).status,
        (await send('POST', '/mcp', body: init)).status,
        (await send('POST', '/mcp', body: init, headers: {'authorization': 'Bearer nope'})).status,
      ], [403, 403, 403, 404, 401, 401]);
      // A client of a later protocol asking first, with no session: a 400 telling it to initialize, which it then does.
      final discover = await send('POST', path, body: rpc('server/discover', 0), headers: {'mcp-protocol-version': '2026-07-28'});
      expect([discover.status, errorOf(discover.body)], [400, -32000]);
      final begun = await send('POST', path, body: init, headers: {'origin': 'http://localhost:3000'});
      final session = begun.session!;
      expect([begun.status, ((begun.body as Map)['result'] as Map)['protocolVersion'], session.length], [200, '2025-06-18', 32]);
      final headers = {'mcp-session-id': session, 'mcp-protocol-version': '2025-06-18'};
      final told = await send('POST', path, body: rpc('notifications/initialized'), headers: headers);
      expect([told.status, told.body], [202, null]);
      // A body past the most taken is answered so, not cut off unanswered.
      final large = await send('POST', path, body: {'pad': 'x' * CuraMcpServer.mostBytes}, headers: headers);
      expect([large.status, errorOf(large.body)], [413, -32000]);
      // A call answered as a stream where the client takes one, as MCP's do: its first bytes at once, then its answer.
      final called = await send('POST', path,
          body: rpc('tools/call', 2, {'name': 'read', 'arguments': {'at': 'now'}}), headers: {...headers, 'accept': 'application/json, text/event-stream'});
      expect([called.status, called.headers.contentType?.mimeType], [200, 'text/event-stream']);
      expect((called.body as Map)['result'], {
        'content': [
          {'type': 'text', 'text': 'No project is open in Curator.\nopen: none'},
        ],
        'isError': false,
      });
      expect(CuraMcpServer.state.value.agents, ['claude-code']);
      // Those first bytes sent before the call is done, not kept with the answer: a project whose change waits. Its agent
      // said to be there while the call is under way, however long, and lately after; not once quiet, as a client gone
      // says nothing.
      CuraMcpServer.lately = const Duration(milliseconds: 300);
      final held = _Held();
      projects.add((name: 'Held', host: held, showing: true, selected: () => null, stop: null));
      final request = await http.openUrl('POST', Uri.parse('http://127.0.0.1:$port$path'));
      request.headers.contentType = ContentType.json;
      ({...headers, 'accept': 'application/json, text/event-stream'}).forEach(request.headers.set);
      request.write(jsonEncode(rpc('tools/call', 6, {'name': 'write', 'arguments': {'at': 'display', 'data': 'firstBar 2', 'project': 'Held'}})));
      final chunks = StreamIterator((await request.close()).transform(utf8.decoder));
      expect([await chunks.moveNext().timeout(const Duration(seconds: 10)), chunks.current, held.written], [true, ':\n\n', null]);
      // As many sessions begun meanwhile as are held: the one pushed out is never this one, its call under way (below,
      // it is still known).
      for (var i = 0; i < CuraMcpServer.mostSessions; i++) {
        await send('POST', path, body: rpc('initialize', 1, {'protocolVersion': '2025-06-18'}));
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(CuraMcpServer.state.value.agents, ['claude-code']);
      held.release.complete();
      final rest = StringBuffer();
      while (await chunks.moveNext()) {
        rest.write(chunks.current);
      }
      expect([rest.toString(), held.written], [
        'event: message\ndata: ${jsonEncode({'jsonrpc': '2.0', 'id': 6, 'result': {'content': [{'type': 'text', 'text': 'ok'}], 'isError': false}})}\n\n',
        {'firstBar': 2},
      ]);
      // Its call answered, it is the latest used: one more session begun pushes out another, not it.
      await send('POST', path, body: rpc('initialize', 1, {'protocolVersion': '2025-06-18'}));
      expect((await send('POST', path, body: rpc('ping', 9), headers: headers)).status, 200);
      await settle((s) => s.agents.isEmpty);
      expect(CuraMcpServer.state.value.agents, isEmpty);
      CuraMcpServer.lately = lately;
      projects.clear();
      // A call still under way as its session ends (below) is stopped.
      final cutOff = _Held();
      projects.add((name: 'Cut Off', host: cutOff, showing: true, selected: () => null, stop: cutOff.stop));
      final ending = send('POST', path,
          body: rpc('tools/call', 7, {'name': 'write', 'arguments': {'at': 'display', 'data': 'firstBar 3', 'project': 'Cut Off'}}), headers: headers);
      // The token as a bearer's too; what isn't MCP's refused, saying why.
      final bearer = await send('POST', '/mcp', body: init, headers: {'authorization': 'Bearer ${withAgent.curaMcpToken}'});
      expect([bearer.status, bearer.session, bearer.session == session], [200, isNotNull, false]);
      final batch = await send('POST', path, body: [init, rpc('ping', 3)]);
      final stream = await send('GET', path, headers: headers);
      expect([
        (batch.status, errorOf(batch.body)),
        (stream.status, stream.headers.value('allow')),
        ((await send('POST', path, body: rpc('ping', 4), headers: {'mcp-session-id': session, 'mcp-protocol-version': '2099-01-01'})).status, null),
        ((await send('POST', path, body: rpc('ping', 5), headers: {'mcp-session-id': 'gone'})).status, null),
      ], [(400, -32600), (405, 'POST, DELETE'), (400, null), (404, null)]);
      // Its session ended by the client; a new address leaves out every agent given the old one.
      expect([(await send('DELETE', path, headers: headers)).status, (await send('DELETE', path, headers: headers)).status], [200, 404]);
      expect(cutOff.stopped, 1);
      expect((await ending).status, 200);
      projects.clear();
      withAgent.newCuraMcpToken();
      await settle((s) => s.agents.isEmpty);
      final renewed = Uri.parse(CuraMcpServer.address(port, withAgent.curaMcpToken)).path, again = await send('POST', renewed, body: init);
      expect([(await send('POST', path, body: init)).status, again.status], [404, 200]);
      // A port in use said, still once a call under way as it was chosen ends, and listened on once another is chosen;
      // off, nothing listens and Cura's harness is back.
      final slow = _Held();
      projects.add((name: 'Slow', host: slow, showing: true, selected: () => null, stop: null));
      final cut = send('POST', renewed,
              body: rpc('tools/call', 8, {'name': 'write', 'arguments': {'at': 'display', 'data': 'firstBar 4', 'project': 'Slow'}}),
              headers: {'mcp-session-id': again.session!, 'mcp-protocol-version': '2025-06-18'})
          .then<Object?>((r) => r, onError: (Object e) => e);
      for (var i = 0; i < 200 && !slow.writing; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, port + 1);
      withAgent.curaMcpPort = port + 1;
      await settle((s) => s.taken != null);
      // Tried again as another setting changes: the port still said meanwhile, not taken away till the try fails anew.
      final said = <int?>[];
      void hear() => said.add(CuraMcpServer.state.value.taken);
      CuraMcpServer.state.addListener(hear);
      withAgent.curaHelpers = !withAgent.curaHelpers;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      CuraMcpServer.state.removeListener(hear);
      expect(said, everyElement(port + 1));
      slow.release.complete();
      for (var i = 0; i < 200 && slow.written == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect([CuraMcpServer.state.value.taken, CuraMcpServer.state.value.port, slow.written, await cut], [port + 1, null, {'firstBar': 4}, isNot(isA<Map>())]);
      projects.clear();
      await taken.close();
      withAgent.curaMcpPort = port;
      await settle((s) => s.port != null);
      withAgent.curaOwnAgent = false;
      await settle((s) => s.port == null);
      expect([CuraMcpServer.state.value.port, RemoteAi.harness, KeyCommand.cura.shown], [null, true, true]);
      await expectLater(send('POST', path, body: init), throwsA(isA<SocketException>()));
    } finally {
      CuraMcpServer.lately = lately;
      withAgent.curaOwnAgent = false;
      served.detach();
      http.close(force: true);
    }
  });
}

/// A project whose changes wait until the test lets them go, or the call is stopped: what was
/// written, once it was.
class _Held extends CuraHost {
  final release = Completer<void>();
  Map<String, Object?>? written;
  var stopped = 0, writing = false;

  void stop() {
    stopped++;
    if (!release.isCompleted) release.complete();
  }

  @override
  List<CuraArea> get areas => const [(name: 'display', about: 'bar numbers', writes: true, core: true)];
  @override
  String get status => 'Held';
  @override
  LoadedScore? get score => null;
  @override
  ScoreTimeline? get timeline => null;
  @override
  BeatGrid? get beats => null;
  @override
  Object? read(String area) => area == 'display' ? written ?? const {'firstBar': 1} : null;
  @override
  Future<String?> write(String area, Map<String, Object?> data) async {
    writing = true;
    await release.future;
    written = data;
    return null;
  }

  @override
  Future<String?> ask(String question, List<String> choices) async => null;
}
