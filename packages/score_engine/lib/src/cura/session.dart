/// A conversation with Cura: the user's prompts, turn after turn, and what the model does about
/// each with Curator's tools, a plan, helpers and questions back to the user.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'host.dart';
import 'tools.dart';
import 'wire.dart';

/// Sends a request's body ([CuraWire.body]) to the model the user chose and gives the JSON it
/// answers: the app's AiClient (the key, headers, custom body and errors stay there). Throws what
/// the app throws.
typedef CuraPost = Future<Object?> Function(Map<String, Object?> body);

/// Like [CuraPost], streaming visible text deltas through [onText] as they arrive and returning
/// the assembled response JSON once complete.
typedef CuraStreamPost = Future<Object?> Function(Map<String, Object?> body, void Function(String delta) onText);

/// How a prompt ended: the model's last words, and why the run ended.
typedef CuraReply = ({String text, CuraEnd end});

/// What a run says as it goes: the model's words, a call made (in a line), its plan, a question
/// to the user, a helper's report; the conversation summed up to make room ([CuraSession.compactAsk]);
/// or incremental [streaming] text as the model writes.
enum CuraEventKind { said, called, plan, asked, report, compacted, streaming }

/// Something a run says as it goes: its [kind], [text], and [depth] (0 for Cura, 1 for a
/// helper).
///
/// A call's event also says the tool it used and on what ([use]): what the app counts as Cura's
/// most used. A helper's report is what it said alone, with how its run ended ([end]: done, or
/// why not); what it changed shows in its calls.
typedef CuraEvent = ({CuraEventKind kind, String text, int depth, CuraUse? use, CuraEnd? end});

/// How a session's requests ask their server to keep what they send for the next ([CuraCache]):
/// cache marks ([marks]), those on what stays kept an hour ([hour]), and a prompt_cache_key
/// ([key]: the session's, [CuraSession.cacheKey]).
typedef CuraCaching = ({bool marks, bool hour, bool key});

/// A conversation with Cura over [host]: the user's prompts, turn after turn ([send]), and what
/// the model does about them with Curator's tools, a plan, helpers and questions back.
class CuraSession {
  CuraSession(this.host,
      {required this.wire,
      required this.model,
      required this.post,
      this.postStream,
      this.budget = 24000,
      this.useHelpers = true,
      this.helpersWrite = true,
      String instructions = '',
      String about = '',
      CuraPrefs prefs = CuraTools.plain,
      this.caching,
      this.onEvent})
      : tools = CuraTools(host, most: CuraTools.forBudget(budget)),
        askFirst = prefs.askFirst,
        offered = CuraTools.toolsFor(helpers: useHelpers, helpersWrite: helpersWrite, project: host.project, code: host.code != null, source: host.project && host.sources.isNotEmpty, memory: host.memory != null),
        system = CuraTools.system(host,
            helpers: useHelpers, instructions: _cut(instructions.trim(), instructionsChars), about: _cut(about.trim(), instructionsChars), prefs: prefs),
        requests = host.project || host.code == null ? steps : codeSteps;

  final CuraHost host;
  final CuraWire wire;
  final String model;
  final CuraPost post;
  final CuraStreamPost? postStream;

  /// The tokens the history may take before a prompt sums it up or makes room (the app sets it
  /// from the model's context: three quarters of what an answer leaves); a run sums it up past an
  /// eighth again, and stops past a quarter again.
  final int budget;
  final void Function(CuraEvent event)? onEvent;

  /// How the requests ask the server to cache them; null: as the wire's format does without
  /// asking ([CuraWire.body]).
  final CuraCaching? caching;

  /// The prompt_cache_key the requests carry where [caching] asks for one: the same while the
  /// system text and the tools are, so that a server keeps them where it keeps the last.
  late final String cacheKey = 'cura-${sha256.convert(utf8.encode(jsonEncode([system, for (final t in offered) [t.name, t.description, t.parameters]]))).toString().substring(0, 32)}';

  /// The cache asked for by a request of Cura's or, [helper], of a helper's (its prompts not
  /// marked: it is over in minutes).
  CuraCache _cache({required bool helper}) {
    final c = caching ?? (marks: wire == CuraWire.anthropic, hour: false, key: false);
    return (marks: c.marks, hour: c.hour, prompts: !helper, key: c.key ? cacheKey : null);
  }

  /// Whether the model may hand work to helpers ([useHelpers]), and they change things when it
  /// asks ([helpersWrite]): the user's settings, fixed for the session (the system text and the
  /// tools are cached).
  final bool useHelpers, helpersWrite;

  /// Whether a prompt's changes wait for the user's answer to a question of Cura's (Settings ▸
  /// Cura ▸ Ask before changing): the system text asks for one, and the tools refuse a change, a
  /// helper handed one to make among them, until the model has had an answer in a turn before.
  final bool askFirst;

  final CuraTools tools;

  /// The tools sent, the same in every request.
  final List<CuraTool> offered;

  /// The system text, the same in every request: the user's instructions at its end, at most
  /// [instructionsChars].
  final String system;

  /// Requests a prompt may take: [steps], or [codeSteps] where Cura works on code alone.
  final int requests;

  /// The characters a prompt's brief may take ([CuraTools.brief]), weighed as a history's are
  /// ([CuraTurn.weigh]): the budget's tokens as characters (a quarter of them), [briefMost] at
  /// most.
  int get briefChars => math.min(budget, briefMost);
  static const briefMost = 60000;

  /// Requests a prompt may take, and one on code alone, and a helper; helpers a prompt, and at
  /// once; calls a turn run (as the system text says: [CuraTools.callsPerTurn]); characters of a
  /// helper's report and of the plan; of the status line.
  static const steps = 24, codeSteps = 40, helperSteps = 12, helpers = 6, together = 3, callsPerTurn = CuraTools.callsPerTurn, report = 1500, planChars = 1000, statusChars = 200,
      instructionsChars = 2000;

  /// What the model is asked to sum the conversation up with, after all of it ([_Agent.compact]):
  /// the asks, the changes and where, what was found and is still needed, the task under way and
  /// what is left of it, what is open; not what the files say, which come again after it.
  static const compactAsk = '[compact] The conversation is near the room it has. Sum it up for yourself to go on from, in place of '
      "all of it: the user's asks, in order; each change made and where (area, file, lanes, bars); what you found that is still "
      "needed (names, ids, places, what didn't work and why); the task under way, if any, and what is left of it; questions "
      "still open. Not what the project's or the code's files say: they come again after this. Plain text, in the user's "
      "language, 600 words at most. Don't call tools.";

  late var _main = _Agent(this);
  var _busy = false, _helpers = 0;

  /// Whether the user has answered a question of the prompt's ([askFirst]).
  var _answered = false;
  Completer<void>? _halt;
  CuraUsage _used = (input: 0, cached: 0, output: 0);

  /// The conversation so far.
  List<CuraTurn> get turns => List.unmodifiable(_main.turns);

  /// The plan as the model last set it; '' for none.
  String get plan => _main.plan;

  /// Tokens over the session, helpers' included.
  CuraUsage get used => _used;

  bool get busy => _busy;

  bool get _halted => _halt?.isCompleted ?? false;

  /// Runs [prompt] until the model answers without a call, or the run ends ([CuraEnd]). Throws
  /// what [post] throws (the history stays one the next prompt carries on from), a
  /// FormatException for an answer that isn't one, and a StateError while [busy].
  Future<CuraReply> send(String prompt) async {
    if (_busy) throw StateError('Cura is busy');
    _busy = true;
    _helpers = 0;
    _answered = false;
    _halt = Completer();
    try {
      // A run that ended early may have told the model it had a request or two left: not this one.
      if (_main.turns.lastOrNull case final last? when last.role == CuraRole.results && last.text.isNotEmpty) {
        _main.turns.last = CuraTurn.results(last.results);
      } else if (_main.turns.lastOrNull case final last? when last.role == CuraRole.user) {
        // (or the prompt under way after a summary, which nothing answered)
        for (final told in ['\n\n${_Agent._left(1)}', '\n\n${_Agent._left(2)}']) {
          if (last.text.endsWith(told)) _main.turns.last = CuraTurn.user(last.text.substring(0, last.text.length - told.length), prompt: last.prompt);
        }
      }
      // Past the budget: the conversation summed up by the model, or else its oldest runs cut short.
      if (_main.estimate > budget && !await _main.compact()) _main.makeRoom();
      // The project as it is (all of it the first time, what changed since after), then the status and the prompt.
      final brief = await _main.brief(), start = _main.turns.length;
      _main.turns.add(CuraTurn.user('${brief == null ? '' : '$brief\n\n'}[now] ${_cut(host.status, statusChars)}\n\n$prompt', prompt: prompt));
      host.begin();
      try {
        final reply = await _main.run(requests);
        // Stopped before any model reply: drop the unanswered prompt so the next prompt doesn't re-send it.
        if (reply.end == CuraEnd.stopped && _main.turns.length == start + 1) {
          _main.turns.removeLast();
          if (brief != null) _main.briefed = false;
        }
        return reply;
      } catch (_) {
        // Request failed on step 1 before any reply: don't leave the prompt merged into the next one.
        if (_main.turns.length == start + 1) {
          _main.turns.removeLast();
          if (brief != null) _main.briefed = false;
        }
        rethrow;
      } finally {
        host.end();
      }
    } finally {
      _busy = false;
    }
  }

  /// Ends the run under way: no more requests or calls; what it changed stays.
  void stop() {
    if (_halt case final halt? when !halt.isCompleted) halt.complete();
  }

  /// Forgets the conversation, the plan and Lua's globals (not what changed in the project); a
  /// StateError while [busy].
  void clear() {
    if (_busy) throw StateError('Cura is busy');
    _main = _Agent(this);
  }

  /// Tells [onEvent]; what it throws is the zone's, never the run's, so that every call still has
  /// its result.
  void _emit(CuraEventKind kind, String text, int depth, {CuraUse? use, CuraEnd? end}) {
    try {
      onEvent?.call((kind: kind, text: text, depth: depth, use: use, end: end));
    } catch (e, stack) {
      Zone.current.handleUncaughtError(e, stack);
    }
  }

  /// [future], or null as soon as the run is stopped.
  Future<T?> _unlessHalted<T>(Future<T> future) => Future.any<T?>([future, _halt!.future.then((_) => null)]);

  /// [text] in [most] UTF-16 units at most, an ellipsis for the rest; a character of two units
  /// kept whole or not at all.
  static String _cut(String text, int most) => text.length <= most ? text : '${CuraTools.clip(text, most - 1)}…';

  /// [text] in [most] weighed units at most ([CuraTurn.weigh]: 1 for ASCII, 4 past ASCII), keeping
  /// surrogate pairs whole, with an ellipsis when cut.
  static String _cutWeighed(String text, int most) {
    if (CuraTurn.weigh(text) <= most) return text;
    var used = 4, end = 0; // reserve 4 for the trailing '…' (non-ASCII)
    while (end < text.length) {
      final u = text.codeUnitAt(end);
      final pair = u >= 0xD800 && u <= 0xDBFF && end + 1 < text.length && (text.codeUnitAt(end + 1) & 0xFC00) == 0xDC00;
      final step = pair ? 8 : (u > 0x7f ? 4 : 1);
      if (used + step > most) break;
      used += step;
      end += pair ? 2 : 1;
    }
    return '${text.substring(0, end)}…';
  }

  /// Whether [answer] explicitly declines a proposed change ([askFirst]).
  static bool _declined(String answer) {
    final clean = answer.trim().toLowerCase().replaceAll(RegExp(r'[.!?。！？]+$'), '').trim();
    return _refusals.contains(clean);
  }

  static const _refusals = {
    'not now', 'no', 'cancel', 'stop', "don't", 'do not', 'skip', 'never mind', 'nevermind',
    '不', '不要', '不用', '取消', '算了', 'いいえ', 'やめて', 'キャンセル',
  };

  /// The characters of the tools offered.
  late final int _fixed = offered.fold<int>(0, (n, t) => n + t.name.length + t.description.length + jsonEncode(t.parameters).length);

  /// Call [c] in a line, as the user sees it and as a run that stopped is told after it.
  static String line(CuraCall c) {
    final a = c.args ?? const {};
    return switch (c.name) {
      'edit' => 'edit ${a['path'] ?? ''}',
      'find' => 'find${a['in'] == 'docs' ? ' in docs' : ''} "${_cut('${a['text'] ?? ''}'.replaceAll('\n', ' '), 40)}"',
      'memory' => [
          a['remove'] == true ? 'forget' : 'remember',
          if (a['id'] case final id?) 'm${'$id'.trim().replaceFirst(RegExp('^[mM]'), '')}',
          if (a['remove'] != true) '"${_cut('${a['text'] ?? ''}'.replaceAll('\n', ' '), 60)}"',
        ].join(' '),
      _ => '${c.name} ${a['at'] ?? a['lang'] ?? ''}',
    }.trim();
  }
}

/// One agent's turns and loop: Cura's own, which the session keeps, or a helper's, for one task.
class _Agent {
  _Agent(this.session, {this.depth = 0, this.writes = true});
  final CuraSession session;
  final int depth;

  /// Whether it may change anything: a helper not asked to may only read.
  final bool writes;

  /// Whether the user had answered a question of the prompt's when the turn under way was made:
  /// where [CuraSession.askFirst], Cura's changes wait for it (an answer it has read).
  var _agreed = false;

  final turns = <CuraTurn>[];

  /// What a helper changed: the areas, `lanes`, the commands run.
  final changed = <String>{};
  var plan = '';

  /// What runs made room for took: a line each, before the first turn.
  var earlier = '';

  /// How much of [earlier], from its start, is what [compact] summed up; 0: none.
  var summed = 0;

  /// What the model was given of the host as it was ([CuraTools.brief]): each block's text as
  /// given or named; [briefed] once it has been given all of it.
  final shown = <String, String>{};
  var briefed = false;

  /// What a prompt is given of the host now: all of it the first time (and the first since room
  /// was made), what changed since after.
  Future<String?> brief() async {
    final text = await session.tools.brief(session.briefChars, shown, first: !briefed);
    briefed = true;
    return text;
  }

  /// The tokens the provider counted for the turns up to [at]; null: none since room was made.
  ({int tokens, int at})? measured;

  bool get helper => depth > 0;

  List<CuraTurn> get _sent => [if (earlier.isNotEmpty) CuraTurn.user(earlier), ...turns];

  /// The history's tokens: as the provider counted them, and about one in four characters since.
  int get estimate {
    final m = measured;
    var chars = m == null ? CuraTurn.weigh(earlier) : 0; // (what the provider counted held it)
    for (var i = m?.at ?? 0; i < turns.length; i++) {
      chars += turns[i].size;
    }
    return (m?.tokens ?? (CuraTurn.weigh(session.system) + session._fixed) ~/ 4) + chars ~/ 4;
  }

  Future<CuraReply> run(int steps) async {
    final s = session;
    var words = '', tried = false;
    for (var step = 1; step <= steps; step++) {
      if (s._halted) return (text: words, end: CuraEnd.stopped);
      // Cura's run past an eighth again of the budget: summed up, the project given again and the
      // prompt under way after it, and on (once a run where it fails; a helper's isn't).
      final open = turns.lastIndexWhere((t) => t.role == CuraRole.user), prompt = open < 0 ? null : turns[open].prompt;
      if (step > 1 && !helper && !tried && prompt != null && estimate > s.budget * 9 ~/ 8) {
        if (await compact()) {
          final brief = await this.brief(), left = _left(steps - step + 1);
          turns.add(CuraTurn.user('${brief == null ? '' : '$brief\n\n'}[now] ${CuraSession._cut(s.host.status, CuraSession.statusChars)}\n\n'
              '[still under way: go on from the summary] $prompt${left.isEmpty ? '' : '\n\n$left'}', prompt: prompt));
        } else {
          tried = true;
        }
        if (s._halted) return (text: words, end: CuraEnd.stopped);
      }
      if (step > 1 && estimate > s.budget * 5 ~/ 4) return (text: words, end: CuraEnd.room);
      final body = s.wire.body(s.model, s.system, s.offered, _sent, cache: s._cache(helper: helper));
      final Future<Object?> pending;
      if (!helper && s.postStream != null) {
        final partial = StringBuffer();
        pending = s.postStream!(body, (delta) {
          if (s._halted || delta.isEmpty) return;
          partial.write(delta);
          s._emit(CuraEventKind.streaming, partial.toString(), depth);
        });
      } else {
        pending = s.post(body);
      }
      final json = await s._unlessHalted(pending);
      if (s._halted) return (text: words, end: CuraEnd.stopped);
      final (:turn, :usage, :end) = s.wire.reply(json);
      s._used = (input: s._used.input + usage.input, cached: s._used.cached + usage.cached, output: s._used.output + usage.output);
      // Cut off or refused, its turn isn't kept: the history ends on the user's side, as before.
      if (end != null) return (text: turn.text.isEmpty ? words : turn.text, end: end);
      turns.add(turn);
      if (usage.input > 0) measured = (tokens: usage.input + usage.output, at: turns.length);
      if (turn.text.trim().isNotEmpty) s._emit(CuraEventKind.said, words = turn.text, depth);
      if (turn.calls.isEmpty) return (text: words, end: CuraEnd.done);
      turns.add(CuraTurn.results(await _dispatch(turn.calls), text: _left(steps - step)));
    }
    return (text: words, end: CuraEnd.steps);
  }

  /// What the model is told of the requests [left] in its run: the last two counted.
  static String _left(int left) => left == 1 || left == 2 ? '[$left request${left == 1 ? '' : 's'} left: finish, or say what is left.]' : '';

  /// [calls] run, each given its result in order: one at a time, so that there is never more
  /// than one writer, but for helpers that only read, [CuraSession.together] at once.
  Future<List<CuraResult>> _dispatch(List<CuraCall> calls) async {
    _agreed = session._answered; // an answer in this turn isn't read before its changes
    final results = <CuraResult>[];
    for (var i = 0; i < calls.length;) {
      var j = i;
      while (j < calls.length && j < CuraSession.callsPerTurn && calls[j].name == 'agent' && (!session.helpersWrite || calls[j].args?['writes'] != true)) {
        j++;
      }
      if (j > i + 1) {
        for (var k = i; k < j; k += CuraSession.together) {
          results.addAll(await Future.wait([for (final c in calls.sublist(k, j < k + CuraSession.together ? j : k + CuraSession.together)) _call(c)]));
        }
        i = j;
      } else {
        final c = calls[i++];
        results.add(i > CuraSession.callsPerTurn ? _result(c, 'at most ${CuraSession.callsPerTurn} calls a turn: make the rest again', true) : await _call(c));
      }
    }
    return results;
  }

  CuraResult _result(CuraCall c, String content, bool error) =>
      (id: c.id, name: c.name, content: CuraSession._cut(content, session.tools.most), error: error);

  Future<CuraResult> _call(CuraCall c) async {
    final s = session, a = c.args;
    if (s._halted) return _result(c, 'stopped by the user', true);
    if (a == null) return _result(c, "its arguments aren't JSON (cut off?)", true);
    T need<T>(String name, String type) => a[name] is T ? a[name] as T : throw FormatException('${c.name} needs $name ($type)');
    T? may<T>(String name, String type) => a[name] == null ? null : need<T>(name, type);
    void mayChange() {
      if (!writes) throw const FormatException('this helper changes nothing: report what to change');
      if (!helper && s.askFirst && !_agreed) {
        throw const FormatException("not done: the user's setting is to be asked first. Say what you will change and ask; change it in a turn after "
            'their answer, if they agree');
      }
    }

    try {
      final offered = s.offered.any((t) => t.name == c.name);
      s._emit(CuraEventKind.called, CuraSession.line(c), depth, use: offered ? s.tools.useOf(c) : null);
      if (!offered) throw FormatException('there is no tool ${c.name}');
      switch (c.name) {
        case 'read':
          return _result(c, await s.tools.read(need<String>('at', 'text'), from: may<num>('from', 'number')?.toInt()), false);
        case 'edit':
          mayChange();
          final path = need<String>('path', 'text');
          final done = await s.tools.edit(path, old: may<String>('old', 'text'), text: may<String>('new', 'text'), remove: may<bool>('remove', 'true or false') ?? false);
          if (helper && done.startsWith('ok: ') && !done.startsWith('ok: nothing')) changed.add(path.trim());
          // A file it made read as it made it, it knows as it is: not given again with the next prompt (but one changed by old
          // and new over what it wasn't given or named as: the user's typing, a helper's edit).
          if (s.tools.edited case (:final path, :final text, :final over) when briefed) {
            if (text == null) {
              shown.remove(path);
            } else if (over == null || shown[path] == over) {
              shown[path] = text;
            }
          }
          return _result(c, done, false);
        case 'find':
          return _result(c, await s.tools.find(need<String>('text', 'text'), where: may<String>('in', 'code or docs') ?? 'code', path: may<String>('path', 'text')), false);
        case 'write':
          mayChange();
          final at = need<String>('at', 'text'), area = at.split('/').first.trim();
          final before = !helper && briefed ? s.tools.sourceText(area) : null;
          final done = await s.tools.write(at, need<String>('data', 'text'));
          if (helper && done == 'ok') changed.add(area);
          if (!helper && briefed && done == 'ok' && before != null && shown['$area.cura'] == before) {
            if (s.tools.sourceText(area) case final after?) shown['$area.cura'] = after;
          }
          return _result(c, done, false);
        case 'run':
          final lang = need<String>('lang', 'text'), check = may<bool>('check', 'true or false') ?? false;
          if (lang != 'lua' && !check) mayChange();
          final lanesBefore = !helper && briefed && lang == 'lanes' && !check ? s.host.read('lanes') : null;
          final done = await s.tools.run(lang, lang == 'code' ? may<String>('code', 'text') ?? '' : need<String>('code', 'text'), check: check, owner: this);
          if (helper && !check && done.startsWith('ok')) {
            if (lang == 'cmd') changed.addAll(done.split('\n').map((l) => l.substring(4)));
            if (lang == 'code') changed.add('ran the code');
            if (const {'lanes', 'macro'}.contains(lang) && done == 'ok') changed.add('lanes');
          }
          if (!helper && briefed && lang == 'lanes' && !check && done == 'ok' && lanesBefore is String && shown['lanes'] == lanesBefore) {
            if (s.host.read('lanes') case final String after) shown['lanes'] = after;
          }
          return _result(c, done, false);
        case 'plan':
          plan = CuraSession._cut(need<String>('steps', 'text').trim(), CuraSession.planChars);
          s._emit(CuraEventKind.plan, plan, depth);
          return _result(c, 'ok', false);
        case 'agent' when s.useHelpers:
          final writes = s.helpersWrite && (may<bool>('writes', 'true or false') ?? false);
          if (writes) mayChange();
          return _result(c, await _helper(need<String>('task', 'text'), writes), false);
        case 'memory':
          if (helper) throw const FormatException("a helper can't change the memory: put it in your report");
          final before = s.tools.memoryText;
          final done = s.tools.remember(id: a['id'], text: may<String>('text', 'text'), remove: may<bool>('remove', 'true or false') ?? false);
          // Its own note it knows: not given again with the next prompt (but the user's change since it was given, yes).
          if (briefed && shown['memory'] == before) {
            if (s.tools.memoryText case final now?) {
              shown['memory'] = now;
            } else {
              shown.remove('memory');
            }
          }
          return _result(c, done, false);
        case 'ask':
          if (helper) throw const FormatException("a helper can't ask: put the question in your report");
          final question = need<String>('question', 'text'), choices = [for (final x in may<List>('choices', 'a list of texts') ?? const []) '$x'];
          s._emit(CuraEventKind.asked, question, depth);
          final answer = await s._unlessHalted(s.host.ask(question, choices));
          if (answer == null || answer.trim().isEmpty) return _result(c, 'no answer', false);
          s._answered = !CuraSession._declined(answer);
          return _result(c, 'answer: $answer', false);
      }
      throw FormatException('there is no tool ${c.name}');
    } on FormatException catch (e) {
      // Commands run before one the app refused were run all the same.
      if (helper && c.name == 'run' && a['lang'] == 'cmd' && a['check'] != true) {
        changed.addAll([for (final l in e.message.split('\n')) if (l.startsWith('ok: ')) l.substring(4)]);
      }
      return _result(c, e.message, true);
    } on StateError catch (e) {
      return _result(c, e.message, true);
    } on ArgumentError catch (e) {
      return _result(c, '${e.message}', true);
    } on Object catch (e) {
      return _result(c, '$e', true);
    }
  }

  /// [task] done by a helper with a fresh context: its report, and what it changed.
  Future<String> _helper(String task, bool writes) async {
    final s = session;
    if (helper) throw const FormatException("a helper can't hand work on");
    if (++s._helpers > CuraSession.helpers) throw const FormatException('at most ${CuraSession.helpers} helpers a prompt');
    final h = _Agent(s, depth: 1, writes: writes), brief = await h.brief();
    h.turns.add(CuraTurn.user('${brief == null ? '' : '$brief\n\n'}[helper] Do this task, then report in a few lines, under ${CuraSession.report} '
        "characters, what you found or changed and what you couldn't do. You can't ask the user or hand work on: say what is theirs to "
        "decide in your report.${writes ? '' : ' Change nothing.'}\n[now] ${CuraSession._cut(s.host.status, CuraSession.statusChars)}\n\n$task",
        prompt: task));
    final CuraReply r;
    try {
      r = await h.run(CuraSession.helperSteps);
    } on Object catch (e) {
      // What it changed before then said too: not to be done again.
      throw FormatException("the helper failed: $e${h.changed.isEmpty ? '' : '\nchanged before it failed: ${h.changed.join(', ')}'}");
    }
    final said = CuraSession._cut(r.text, CuraSession.report);
    s._emit(CuraEventKind.report, said, 1, end: r.end);
    return '${r.end == CuraEnd.done ? '' : '[stopped: ${r.end.name}] '}$said${h.changed.isEmpty ? '' : '\nchanged: ${h.changed.join(', ')}'}';
  }

  /// The conversation summed up by the model ([CuraSession.compactAsk]) in place of all of it, so
  /// that it goes on with room: the same system text, tools and history (read from the cache),
  /// the ask after them; then the project given whole again with the next turn. False, the history
  /// as it was: there is nothing to sum up, a call is waiting for its result, it was stopped, or
  /// the summary failed (an error, refused, cut off, nothing said, calls made instead).
  Future<bool> compact() async {
    final s = session, last = turns.lastOrNull;
    if (last == null || last.role == CuraRole.user || last.role == CuraRole.model && last.calls.isNotEmpty) return false;
    final asked = [..._sent];
    asked.last = last.role == CuraRole.results ? CuraTurn.results(last.results, text: CuraSession.compactAsk) : asked.last;
    if (last.role == CuraRole.model) asked.add(const CuraTurn.user(CuraSession.compactAsk));
    try {
      final json = await s._unlessHalted(s.post(s.wire.body(s.model, s.system, s.offered, asked, cache: s._cache(helper: helper))));
      if (s._halted) return false;
      final (:turn, :usage, :end) = s.wire.reply(json);
      s._used = (input: s._used.input + usage.input, cached: s._used.cached + usage.cached, output: s._used.output + usage.output);
      if (end != null || turn.calls.isNotEmpty || turn.text.trim().isEmpty) return false;
      earlier = '[the conversation so far, summed up]\n${CuraSession._cutWeighed(turn.text.trim(), s.budget)}';
      summed = earlier.length;
      turns.clear();
      measured = null;
      briefed = false;
      s._emit(CuraEventKind.compacted, '', depth);
      return true;
    } on Object {
      return false; // (what failed said by today's trimming, or the request after)
    }
  }

  /// Before a prompt (where [compact] failed), while the history is past the budget: results spent (over 200 characters,
  /// a stub each), what the server gave as it was (thinking) dropped, then the oldest runs, a line
  /// each, until it is under half the budget or one run is left. Done only as a prompt starts,
  /// never within a run, so that a run's turns are sent as they were (the cache, thinking).
  void makeRoom() {
    final s = session;
    if (estimate <= s.budget) return;
    // A run that didn't end (stopped, out of requests or room, a request failed) has calls whose
    // results the model hasn't read, and a turn that would want its thinking back with them: its
    // work goes, a line saying what it did in its place.
    final open = turns.lastIndexWhere((t) => t.role == CuraRole.user);
    if (open >= 0 && turns.last.role == CuraRole.results) {
      final got = {for (final t in turns.skip(open + 1)) for (final r in t.results) r.id: r};
      final calls = [
        for (final t in turns.skip(open + 1))
          for (final c in t.calls)
            CuraSession.line(c) +
                switch (got[c.id]) {
                  null => ' (not done)',
                  final r when r.error => ' (not done)',
                  final r when c.name == 'ask' || c.name == 'agent' => ': ${CuraSession._cut(r.content.replaceAll('\n', ' '), 80)}',
                  _ => '',
                },
      ];
      final note = CuraSession._cut('[that run stopped after: ${calls.join(', ')}]', 600);
      turns
        ..removeRange(open + 1, turns.length)
        ..[open] = CuraTurn.user('${turns[open].text}\n$note', prompt: turns[open].prompt);
      // What it changed, the model knew from its calls, gone with them: all of it again with the next prompt.
      briefed = false;
    }
    for (final (i, t) in turns.indexed) {
      if (t.role == CuraRole.results && t.results.any((r) => r.content.length > 200)) {
        turns[i] = CuraTurn.results([
          for (final r in t.results)
            r.content.length > 200 ? (id: r.id, name: r.name, content: '[spent: ${r.name}, ${r.content.length} characters: call again if needed]', error: r.error) : r,
        ], text: t.text);
      } else if (t.role == CuraRole.model && t.native != null) {
        // Thinking dropped; keep provider-required fields on retained turns: DeepSeek's reasoning,
        // and Gemini's thoughtSignature / extra_content on functionCall turns.
        Object? keptNative;
        final n = t.native;
        if (s.wire == CuraWire.openai && n is Map) {
          final extraCalls = [
            for (final c in n['tool_calls'] is List ? n['tool_calls'] as List : const [])
              if (c case {'id': final String id, 'extra_content': final Object e}) {'id': id, 'extra_content': e},
          ];
          final kept = <String, Object?>{
            for (final k in const ['reasoning_content', 'reasoning_details']) if (n[k] != null) k: n[k],
            if (t.calls.isNotEmpty && extraCalls.isNotEmpty) 'tool_calls': extraCalls,
          };
          keptNative = kept.isEmpty ? null : kept;
        } else if (s.wire == CuraWire.gemini && t.calls.isNotEmpty && n is Map && n['parts'] is List) {
          final parts = [for (final p in n['parts'] as List) if (p is Map && p['thought'] != true) p];
          if (parts.any((p) => p.containsKey('thoughtSignature') || p.containsKey('thought_signature'))) {
            keptNative = {'role': n['role'] ?? 'model', 'parts': parts};
          }
        }
        turns[i] = CuraTurn.model(t.text, calls: t.calls, native: keptNative);
      }
    }
    measured = null;
    while (estimate > s.budget ~/ 2) {
      final next = turns.indexWhere((t) => t.role == CuraRole.user, 1);
      if (next < 0) break;
      final first = turns.first, at = first.text.indexOf('\n\n'), prompt = first.prompt ?? first.text.substring(at < 0 ? 0 : at + 2);
      final last = turns.take(next).lastWhere((t) => t.role == CuraRole.model && t.text.isNotEmpty, orElse: () => const CuraTurn.model('')).text;
      earlier = '${earlier.isEmpty ? '' : '$earlier\n'}[earlier: "${CuraSession._cut(prompt.trim(), 80)}" -> '
          '"${CuraSession._cut(last.trim(), 160)}"]';
      turns.removeRange(0, next);
      // What it was given of the project may have gone with it: all of it again with the next prompt.
      briefed = false;
    }
    // The oldest lines go too, whole, past the budget's characters (a quarter of it in tokens): the
    // last one stays; after what compact summed up (all that came before them, cut to the budget's
    // characters already), every one may go, but never the summary, told by where it ends
    // ([summed]), not by its text, which may quote such lines.
    const line = '\n[earlier: ';
    while (CuraTurn.weigh(earlier) > s.budget) {
      final at = earlier.indexOf(line, summed);
      if (at < 0) break;
      if (summed == 0) {
        earlier = earlier.substring(at + 1);
      } else {
        final end = earlier.indexOf(line, at + 1);
        earlier = '${earlier.substring(0, at)}${end < 0 ? '' : earlier.substring(end)}';
      }
    }
  }
}
