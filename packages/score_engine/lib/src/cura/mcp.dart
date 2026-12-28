/// Cura's tools offered to the user's own agent over the Model Context Protocol (Settings ▸ Cura ▸
/// Bring your own agent): each JSON-RPC message a client sends answered over the projects open
/// ([CuraMcp.handle]), with no model of Curator's asked: the agent's own plan, helpers, questions
/// and memory take the place of Cura's. Nothing here reaches a socket: the app carries the
/// messages (MCP's Streamable HTTP) and keeps the sessions.
library;

import 'dart:async';
import 'dart:math' show Random;

import '../beat_grid.dart';
import '../curated_scene.dart';
import '../lane_macro.dart';
import '../lane_script.dart';
import '../scroll_map.dart';
import 'host.dart';
import 'tools.dart';

/// A project open in Curator as an agent reaches it: its [name] as its tab says it, the [host]
/// over it, whether it is [showing], what is selected in it now ([selected]: a kind a line; null,
/// nothing), and how a call under way is stopped ([stop]: a lanes script or macro still hearing
/// the recording then changes nothing).
typedef CuraMcpProject = ({String name, CuraHost host, bool showing, String? Function() selected, void Function()? stop});

/// One client's session ([CuraMcp.session]): the protocol agreed, the client as it named itself,
/// the project its calls naming none reach and what its agent has heard of it, and each project's
/// tools (Lua's globals kept from one run to the next).
class CuraMcpSession {
  CuraMcpSession._(this.id);

  /// What the client sends back as its Mcp-Session-Id.
  final String id;

  /// The protocol version agreed at initialize; null before.
  String? protocol;

  /// The client as it named itself at initialize ("claude-code"); null where it didn't.
  String? client;

  /// The project the session's calls naming none reach (the one showing, else the only one open);
  /// null before its first.
  _Reach? _shown;

  /// The project its calls reach under each project's name (in lower case, without the spaces at
  /// its ends, as a name so given reaches one so named: [CuraMcp._pick]), however they named it: by
  /// the name, or naming none (the agent told the name with what is showing). A name several tabs
  /// share reaches the one showing, and one closed may be another's since.
  final _named = <String, _Reach>{};
  final _tools = Expando<CuraTools>();

  /// Calls waiting their turn or under way, each its own object so concurrent or batched calls
  /// sharing a JSON-RPC id never clobber one another's waiting or cancelled state.
  final _calls = <_Call>{};

  /// Whether a call of its waits its turn or is under way.
  bool get busy => _calls.isNotEmpty;
}

class _Call {
  _Call(this.id);
  final Object id;
  var cancelled = false;
  CuraMcpProject? project;
}

/// The project a session's calls reach one way (naming none, or under a name), by its id
/// ([CuraMcp._projectId]; not its host, so that a project closed since isn't kept), and what the
/// agent has heard of it. [unread] from the [first] call reaching it that way (one a client began
/// again knows nothing of what its agent read), and from when the calls come to reach another (the
/// user showing it, a tab of the name closed, opened or shown, a project saved under it), until a
/// change gives one of the [seen] that read now or read brief answered that way since (naming none,
/// the name is said too): a change is refused meanwhile, however many and however they come (at
/// once, one after another, in a batch), as a client may make all a turn's calls before its agent
/// hears of the first's refusal, or of the read's answer (Claude Code makes a turn's reads first and
/// its changes after their answers, which reach the model with the turn's end). A name one tab
/// has, the calls having met no other under it, says which it means: read from a call by it.
/// [said]: a call was told so already ([now]), the reads after it not again.
class _Reach {
  _Reach(this.project);
  int project;
  var unread = true, first = true, said = false;

  /// What read now and read brief answered as `seen:` since the calls came to reach [project] (the
  /// latest [_mostSeen]).
  final seen = <String>{};
  static const _mostSeen = 8;
}

/// Cura's tools as an MCP server answers with them, over the projects open ([projects]), every
/// host having these [areas], [sources], [code] and [skills] (the tools and what the agent is told
/// at initialize, [instructions], are the same in every session of a build). Calls are made one at
/// a time, whichever session they are of, each its own Undo step ([CuraHost.begin], [CuraHost.end]).
class CuraMcp {
  CuraMcp(
      {required this.projects,
      required List<CuraArea> areas,
      Set<String> sources = const {},
      CuraCodeKind? code,
      List<CuraSkill> skills = const [],
      this.version = '',
      this.onUse,
      this.most = 16000,
      this.briefChars = 40000})
      : _areas = areas,
        _skills = skills,
        instructions = CuraTools.agent(areas: areas, sources: sources, code: code, skills: skills),
        tools = _toolsOf(code: code != null, source: areas.any((a) => sources.contains(a.name)));

  final List<CuraArea> _areas;
  final List<CuraSkill> _skills;
  late final CuraTools _appTools = CuraTools(_AppOnlyHost(_areas, _skills), most: most);

  /// The projects open, in their tabs' order.
  final List<CuraMcpProject> Function() projects;

  /// Curator's version, as serverInfo says it.
  final String version;

  /// A call made, the tool and what it was on: what Settings ▸ Cura ▸ Statistics counts.
  final void Function(CuraUse use)? onUse;

  /// Characters a result holds, and the brief (weighed as [CuraTools.brief] weighs them).
  final int most, briefChars;

  /// What the agent is told at initialize ([CuraTools.agent]).
  final String instructions;

  /// The tools as tools/list gives them.
  final List<Map<String, Object?>> tools;

  /// The protocol versions answered, the latest first: one a client asks for is agreed, else the
  /// latest.
  static const versions = ['2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05'];

  /// The tools an agent is offered: Cura's over a project (with [code] and the [source] files as
  /// its hosts have them), but those that are Cura's own (plan, agent, ask, memory); each may name
  /// its [project], and read also gives the brief and what is showing now.
  static List<Map<String, Object?>> _toolsOf({required bool code, required bool source}) => [
        for (final t in CuraTools.toolsFor(helpers: false, project: true, code: code, source: source))
          if (_kinds[t.name] case (:final title, :final reads)?)
            {
              'name': t.name,
              'title': title,
              'description': t.name == 'read' ? '${t.description} $_reads' : t.description,
              'inputSchema': {
                ...t.parameters,
                'properties': {...t.parameters['properties']! as Map<String, Object?>, 'project': _project, if (!reads) 'seen': _seen},
              },
              'annotations': reads
                  ? const {'readOnlyHint': true, 'openWorldHint': false}
                  : const {'readOnlyHint': false, 'destructiveHint': true, 'idempotentHint': false, 'openWorldHint': false},
            },
      ];

  static const _kinds = {
    'read': (title: 'Read Curator', reads: true),
    'find': (title: 'Find Text', reads: true),
    'write': (title: 'Write an Area', reads: false),
    'edit': (title: 'Edit a File', reads: false),
    'run': (title: 'Run Code', reads: false),
  };
  static const _reads = 'Also brief: the project as it is now (start there); now: what is showing and selected, and the projects open.';
  static const _project = {'type': 'string', 'description': "an open project's name, as read now lists them; none: the one showing, else the only one open"};
  static const _seen = {'type': 'string', 'description': 'the seen read now or read brief answered, where changes are refused until read'};

  /// A seen read now and read brief answer: six letters, never guessed from the last.
  static String _token() => String.fromCharCodes([for (var i = 0; i < 6; i++) 0x61 + _random.nextInt(26)]);
  static final _random = Random.secure();

  /// A new session, to be known by [id].
  CuraMcpSession session(String id) => CuraMcpSession._(id);

  /// [host]'s id, made as it is first reached and never another's: what a session keeps of a
  /// project without keeping it.
  static int _projectId(CuraHost host) => _projectIds[host] ??= ++_lastProjectId;
  static final _projectIds = Expando<int>();
  static var _lastProjectId = 0;

  /// Whether [message] is an initialize request: the first of a session.
  static bool initializes(Object? message) => message is Map && message['method'] == 'initialize' && message.containsKey('id');

  /// What answers a body that isn't JSON.
  static Map<String, Object?> get parseError => _error(null, -32700, 'not JSON');

  /// What answers [message] of [session]'s: a JSON-RPC response, or null where none is owed (a
  /// notification, a response to the server, which asks nothing).
  Future<Map<String, Object?>?> handle(CuraMcpSession session, Object? message) => _handle(session, message);

  Future<Map<String, Object?>?> _handle(CuraMcpSession session, Object? message, {_Call? call}) async {
    if (message is! Map) return _error(null, -32600, 'not a JSON-RPC message');
    final method = message['method'], id = message['id'], p = message['params'];
    if (method is! String) return message.containsKey('result') || message.containsKey('error') ? null : _error(_idOf(id), -32600, 'not a JSON-RPC message');
    final params = p is Map ? p : const {};
    if (!message.containsKey('id')) {
      if (method == 'notifications/cancelled') _cancel(session, params['requestId']);
      return null;
    }
    if (id is! String && id is! num) return _error(null, -32600, 'a request needs an id: text or a number');
    switch (method) {
      case 'initialize':
        final asked = params['protocolVersion'], info = params['clientInfo'];
        session
          ..protocol = versions.contains(asked) ? asked as String : versions.first
          ..client = info is Map && info['name'] is String ? info['name'] as String : null;
        return _ok(id, {
          'protocolVersion': session.protocol,
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': 'curator', 'title': 'Curator', 'version': version},
          'instructions': instructions,
        });
      case 'ping':
        return _ok(id, const {});
      case 'tools/list':
        return _ok(id, {'tools': tools});
      case 'tools/call':
        final name = params['name'], args = params['arguments'] ?? const {};
        if (name is! String || !tools.any((t) => t['name'] == name)) return _error(id, -32602, 'there is no tool $name');
        if (args is! Map) return _error(id, -32602, 'arguments are an object');
        final (:text, :error) = await _call(session, id, name, {for (final MapEntry(:key, :value) in args.entries) '$key': value}, call: call);
        return _ok(id, {
          'content': [
            {'type': 'text', 'text': text},
          ],
          'isError': error,
        });
    }
    return _error(id, -32601, 'there is no method $method');
  }

  /// What answers each of [messages], a batch of [session]'s, one after the other: those owed no
  /// answer left out. Every call of the batch waits its turn from now, not from when the one before
  /// it has answered: one cancelled meanwhile, or whose session ends ([stop]), is never made.
  Future<List<Map<String, Object?>>> handleAll(CuraMcpSession session, List<Object?> messages) async {
    final calls = [
      for (final m in messages)
        if (m is Map && m['method'] == 'tools/call')
          if (m['id'] case final Object id when id is String || id is num) _Call(id) else null
        else
          null,
    ];
    final queued = [for (final c in calls) ?c];
    session._calls.addAll(queued);
    try {
      return [for (final (i, m) in messages.indexed) ?await _handle(session, m, call: calls[i])];
    } finally {
      session._calls.removeAll(queued);
    }
  }

  // MARK: Calls

  /// The calls' turn: one at a time, whichever session they are of, so that there is never more
  /// than one writer (and a host's begin and end pair).
  Future<void> _turn = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() call) {
    final before = _turn, done = Completer<void>();
    _turn = done.future;
    return before.then((_) => call()).whenComplete(done.complete);
  }

  /// Every call of [s] stopped, its client gone (DELETE, a new address, the server stopping):
  /// those waiting their turn never made, those under way stopped.
  void stop(CuraMcpSession s) {
    for (final c in [...s._calls]) {
      c.cancelled = true;
      c.project?.stop?.call();
    }
  }

  /// Request [id] of [s] cancelled by the client: stopped where it is under way, never made where
  /// it waits its turn (one done already, or never asked, nothing).
  void _cancel(CuraMcpSession s, Object? id) {
    if (id == null || id is! String && id is! num) return;
    for (final c in [...s._calls]) {
      if (c.id != id) continue;
      c.cancelled = true;
      c.project?.stop?.call();
    }
  }

  /// Tool [name] called with [a] by request [id] of [s]: what it gives, and whether it failed or
  /// was refused (said for the agent, as Cura is told).
  Future<({String text, bool error})> _call(CuraMcpSession s, Object id, String name, Map<String, Object?> a, {_Call? call}) async {
    final own = call == null;
    final entry = call ?? _Call(id);
    if (own) s._calls.add(entry);
    try {
      return await _inTurn(() async {
        if (entry.cancelled) return (text: 'cancelled', error: true);
        T need<T>(String key, String type) => a[key] is T ? a[key] as T : throw FormatException('$name needs $key ($type)');
        T? may<T>(String key, String type) => a[key] == null ? null : need<T>(key, type);
        // What is showing, said before the result ([now]): room of its own past the most a result holds, as a page fills
        // that to its last line, which says where to read on.
        var now = '';
        // The agent told what its calls reach (read now, read brief): the seen a change gives once it has the answer, if
        // changes wait for it.
        String? Function()? heard;
        try {
          final open = projects(), named = may<String>('project', 'text');
          // With no project open at all, read now / ? / help / skill still answer without requiring a project.
          if (open.isEmpty && named == null && name == 'read' && a['at'] is String) {
            final at = (a['at'] as String).trim();
            if (at == 'now') return (text: 'No project is open in Curator.\nopen: none', error: false);
            if (at == '?' || at == 'help' || at.startsWith('help ') || at.startsWith('skill ')) {
              onUse?.call(_appTools.useOf((id: '$id', name: name, args: a)) ?? (tool: name, area: null));
              return (text: _cut(await _appTools.read(at, from: may<num>('from', 'number')?.toInt()), most), error: false);
            }
          }
          final (:project, :shared) = _pick(open, named);
          final host = project.host;
          final tools = s._tools[host] ??= CuraTools(_AgentHost(host), most: most);
          // What the session's calls reach, naming none and under the project's name: a call reaching another than the
          // last did that way, or the first, is said first (the brief and read now say it themselves), and a change
          // refused, so that what was read of one isn't written into the other, until the agent asks what that is (read
          // now, read brief). Not once only: the agent's other changes of that turn come after the refusal and before it
          // hears of it (Claude Code makes them one after another). Naming none, the one the user shows, else the only one
          // open (Curator showing its Home, as a refusal then says), and the session's first (one a client began again
          // after a 404 knows nothing of what its agent read, as Claude Code makes the call again in it unasked). Under a name, every call reaching a project so named, by the name or naming none (the agent told
          // the name with what is showing; told it, naming none, as read now or the brief answers): a tab of the name
          // closed, opened or shown, or a project saved under it, and the name reaches another. A name one tab has, the
          // calls having met no other under it, says which it means; one several have reaches the one showing, and says
          // no more than naming none (the agent may have read the other in a session before this one). A call naming its
          // project changes nothing of what naming none reaches (the agent naming another isn't the user showing it).
          final shown = _projectId(host), key = named?.trim(), title = project.name.trim().toLowerCase();
          _Reach reach(_Reach? r, void Function(_Reach) keep) {
            if (r == null) {
              keep(r = _Reach(shown));
            } else if (r.project != shown) {
              r
                ..project = shown
                ..unread = true
                ..first = false
                ..said = false
                ..seen.clear();
            }
            return r;
          }

          final byName = reach(s._named[title], (r) => s._named[title] = r);
          if (key != null && byName.first && !shared) byName.unread = false;
          final r = key == null ? reach(s._shown, (r) => s._shown = r) : byName;
          // Read once a change gives what read now or the brief answered that way since: the agent has heard it, as the
          // answer reaches it with its turn's end, not as it is made (a change sent in the same turn, Claude Code making
          // a turn's reads first and its changes after their answers, was made before; a change never knows a seen to
          // come, each made anew). A seen of before the calls came to reach another frees nothing.
          if (a['seen'] case final String given) {
            for (final x in {r, byName}) {
              if (x.seen.contains(given.trim())) x.unread = false;
            }
          }
          if (name == 'read' && switch (a['at']) { final String at => at.trim() == 'brief' || at.trim() == 'now', _ => false }) {
            heard = () {
              if (!r.unread && !byName.unread) return null;
              final token = _token();
              for (final x in {r, byName}) {
                if (x.seen.length >= _Reach._mostSeen) x.seen.remove(x.seen.first);
                x
                  ..seen.add(token)
                  ..said = true;
              }
              return 'seen: $token';
            };
          } else if (r.unread) {
            final changes = switch (name) { 'write' || 'edit' => true, 'run' => a['check'] != true && a['lang'] != 'lua', _ => false };
            if (changes || !r.said) now = '[now] ${_line(host.status)}\n\n';
            r.said = true;
            final why = key != null
                ? (r.first ? 'several projects are named "$key", and this is the one showing' : 'another project named "$key" is reached now')
                : project.showing
                    ? (r.first ? 'the project showing may not be the one read before' : 'the user shows another project now')
                    : (r.first ? 'the only project open may not be the one read before' : 'another project is the only one open now');
            if (changes) return (text: '${now}not done: $why. read now${key == null ? '' : ' with project "$key"'}, then call again with its seen', error: true);
          }
          onUse?.call(tools.useOf((id: '$id', name: name, args: a)) ?? (tool: name, area: null));
          entry.project = project;
          host.beginCall();
          try {
            // As a call of the agent's (CuraHost.calling): the steps it records counted apart from a prompt's.
            return await CuraHost.inCall(() async {
              final at = name == 'read' ? need<String>('at', 'text').trim() : null;
              if (at == 'brief') {
                final brief = await tools.brief(briefChars, {}, first: true), seen = heard?.call();
                return (text: '$now[now] ${_line(host.status)}${seen == null ? '' : '\n$seen'}\n\n${brief ?? ''}', error: false);
              }
              final text = switch (name) {
                'read' when at == 'now' => _now(project, open),
                'read' => await tools.read(at!, from: may<num>('from', 'number')?.toInt()),
                'write' => await tools.write(need<String>('at', 'text'), need<String>('data', 'text')),
                'edit' => await tools.edit(need<String>('path', 'text'),
                    old: may<String>('old', 'text'), text: may<String>('new', 'text'), remove: may<bool>('remove', 'true or false') ?? false),
                'find' => await tools.find(need<String>('text', 'text'), where: may<String>('in', 'code or docs') ?? 'code', path: may<String>('path', 'text')),
                'run' => await () {
                    final lang = need<String>('lang', 'text');
                    return tools.run(lang, lang == 'code' ? may<String>('code', 'text') ?? '' : need<String>('code', 'text'),
                        check: may<bool>('check', 'true or false') ?? false, owner: s);
                  }(),
                _ => throw FormatException('there is no tool $name'),
              };
              final seen = heard?.call();
              return (text: '$now${_cut(text, most)}${seen == null ? '' : '\n$seen'}', error: false);
            });
          } finally {
            entry.project = null;
            host.endCall();
          }
        } on FormatException catch (e) {
          return (text: '$now${_cut(e.message, most)}', error: true);
        } on StateError catch (e) {
          return (text: '$now${_cut(e.message, most)}', error: true);
        } on ArgumentError catch (e) {
          return (text: '$now${_cut('${e.message}', most)}', error: true);
        } on Object catch (e) {
          return (text: '$now${_cut('$e', most)}', error: true);
        }
      });
    } finally {
      if (own) s._calls.remove(entry);
    }
  }

  /// The project a call reaches: the one [name]d (as its tab says it, else in any case; the spaces
  /// at the ends of either left out, as a tab's name keeps its file's, "Sonata .pdf"; of several so
  /// named, the one showing), else the one showing, else the only one open. And whether the name is
  /// several's ([shared]): it then says no more than naming none does.
  static ({CuraMcpProject project, bool shared}) _pick(List<CuraMcpProject> open, String? name) {
    if (open.isEmpty) throw const FormatException('no project is open in Curator: ask the user to open one');
    String names() => 'open: ${[for (final p in open) '"${p.name}"'].join(', ')}';
    if (name == null) {
      final showing = open.where((p) => p.showing).firstOrNull ??
          (open.length == 1 ? open.single : throw FormatException('no project is showing (Curator shows its Home): name one, ${names()}'));
      return (project: showing, shared: false);
    }
    final wanted = name.trim();
    var named = [for (final p in open) if (p.name.trim() == wanted) p];
    if (named.isEmpty) named = [for (final p in open) if (p.name.trim().toLowerCase() == wanted.toLowerCase()) p];
    if (named.isEmpty) throw FormatException('no project "$wanted" is open: ${names()}');
    if (named.length == 1) return (project: named.single, shared: false);
    final showing = named.where((p) => p.showing).firstOrNull ??
        (throw FormatException('${named.length} projects are named "$wanted": ask the user to show the one meant'));
    return (project: showing, shared: true);
  }

  /// What read now gives: what [p] shows, what is selected in it, and the projects open.
  static String _now(CuraMcpProject p, List<CuraMcpProject> open) => [
        _line(p.host.status),
        'selected: ${p.selected()?.replaceAll('\n', '\n  ') ?? 'nothing'}',
        'open: ${[for (final o in open) '"${o.name}"${o.showing ? ' (showing)' : ''}'].join(', ')}',
      ].join('\n');

  /// A status line as Cura is given it: 200 characters at most.
  static String _line(String status) => _cut(status, 200);

  /// [text] in [most] UTF-16 units at most, an ellipsis for the rest.
  static String _cut(String text, int most) => text.length <= most ? text : '${CuraTools.clip(text, most - 1)}…';

  static Object? _idOf(Object? id) => id is String || id is num ? id : null;
  static Map<String, Object?> _ok(Object id, Object? result) => {'jsonrpc': '2.0', 'id': id, 'result': result};
  static Map<String, Object?> _error(Object? id, int code, String message) => {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': code, 'message': message},
      };
}

/// A project's host as an agent reaches it: the same, but with no memory (the user's notes are
/// Cura's) and no question asked (the agent asks in its own window). Its begin and end are the
/// server's, a call a step.
class _AgentHost extends CuraHost {
  _AgentHost(this.of);
  final CuraHost of;

  @override
  List<CuraArea> get areas => of.areas;
  @override
  String get status => of.status;
  @override
  LoadedScore? get score => of.score;
  @override
  ScoreTimeline? get timeline => of.timeline;
  @override
  BeatGrid? get beats => of.beats;
  @override
  Object? read(String area) => of.read(area);
  @override
  Future<String?> write(String area, Map<String, Object?> data) => of.write(area, data);
  @override
  Future<({List<LaneScriptProblem> problems, bool changed})> lanes(String script, {bool check = false}) => of.lanes(script, check: check);
  @override
  Future<String?> command(String id) => of.command(id);
  @override
  bool get project => of.project;
  @override
  CuraCode? get code => of.code;
  @override
  Set<String> get sources => of.sources;
  @override
  List<String> note(String area) => of.note(area);
  @override
  bool get drivesDaw => of.drivesDaw;
  @override
  Future<({List<MacroProblem> problems, bool changed})> macro(String name, {String? asked, bool check = false}) =>
      of.macro(name, asked: asked, check: check);
  @override
  Future<String?> ask(String question, List<String> choices) async => null;
  @override
  List<String> get topics => of.topics;
  @override
  String? help(String topic) => of.help(topic);
  @override
  List<CuraSkill> get skills => of.skills;
}

/// Minimal host for app-wide read calls (`?`, `help …`, `skill …`) when no project is open.
class _AppOnlyHost extends CuraHost {
  _AppOnlyHost(this.areas, this.skills);

  @override
  final List<CuraArea> areas;
  @override
  final List<CuraSkill> skills;
  @override
  String get status => 'No project is open.';
  @override
  LoadedScore? get score => null;
  @override
  ScoreTimeline? get timeline => null;
  @override
  BeatGrid? get beats => null;
  @override
  Object? read(String area) => null;
  @override
  Future<String?> write(String area, Map<String, Object?> data) async => 'no project is open in Curator';
  @override
  Future<String?> ask(String question, List<String> choices) async => null;
}
