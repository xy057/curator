/// Cura's conversation as the three chat APIs Curator reaches take it (AiFormat's: OpenAI's chat
/// completions, Anthropic's messages, Gemini's generateContent): a request's body made from the
/// turns, and the model's turn read from what the server answers. Pure: the app sends the body.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Who a turn is: the user (a prompt), the model, or what the model's calls gave.
enum CuraRole { user, model, results }

/// A tool as the model is told of it: [parameters] a JSON Schema object (type, properties,
/// required, items, enum only: what all three formats take).
typedef CuraTool = ({String name, String description, Map<String, Object?> parameters});

/// A call the model made: [args] null when they weren't JSON (cut off); an [id] starting `#` is
/// Cura's own (Gemini gave none).
typedef CuraCall = ({String id, String name, Map<String, Object?>? args});

/// What a call gave the model: [content] as it reads it; [error] when the call failed or was
/// refused.
typedef CuraResult = ({String id, String name, String content, bool error});

/// The tokens a request took: [input] in all (what was read from the cache included), [cached]
/// read from the provider's cache, [output] (thinking included).
typedef CuraUsage = ({int input, int cached, int output});

/// How a prompt's run ended: [done] (answered), [cut] (at the model's length limit) or [refused]
/// (declined; that turn isn't kept), [steps] (out of requests), [room] (the history too long to
/// go on: the next prompt makes room), [stopped] (CuraSession.stop).
enum CuraEnd { done, cut, refused, steps, room, stopped }

/// One turn, never changed once made: the user's [text] (their [prompt] in it, where it holds
/// more); the model's [text] and [calls], with [native] its content as the server gave it
/// (Anthropic's blocks, Gemini's content: sent back as they were, thinking and signatures with
/// them; null: made again from text and calls); or the [results] of its calls, [text] after them.
@immutable
final class CuraTurn {
  const CuraTurn.user(this.text, {this.prompt}) : role = CuraRole.user, calls = const [], results = const [], native = null;
  const CuraTurn.model(this.text, {this.calls = const [], this.native}) : role = CuraRole.model, results = const [], prompt = null;
  const CuraTurn.results(this.results, {this.text = ''}) : role = CuraRole.results, calls = const [], native = null, prompt = null;

  final CuraRole role;
  final String text;
  final List<CuraCall> calls;
  final List<CuraResult> results;
  final Object? native;

  /// The user's own words in a prompt's [text], which holds the project as it is and the status
  /// too: what room made keeps of it. Null: the text is all theirs.
  final String? prompt;

  /// Its characters (text, calls' names and arguments, results), as a history's size is
  /// estimated (about four a token; [weigh]).
  int get size =>
      weigh(text) + calls.fold<int>(0, (n, c) => n + c.name.length + weigh(jsonEncode(c.args))) + results.fold<int>(0, (n, r) => n + weigh(r.content) + 20);

  /// [s]'s characters as a history's size counts them: four for one past ASCII, which comes to
  /// about a token each (Chinese or Japanese), not a quarter of one.
  static int weigh(String s) {
    var n = s.length;
    for (final u in s.codeUnits) {
      if (u > 0x7f) n += 3;
    }
    return n;
  }

  /// Whether a request leaves it out: a model's turn with nothing in it, which no API takes back.
  bool get empty => role == CuraRole.model && text.isEmpty && calls.isEmpty;
}

/// How a request asks its server to keep what it sends for the next ([CuraWire.body]): [marks],
/// cache_control marks on the system text, the latest two prompts ([prompts]: a helper's aren't,
/// over in minutes) and the latest turn (Anthropic's format; OpenRouter's Claude in OpenAI's, the
/// latest turn by its top-level mark); [hour], those on the system text and the prompts kept an
/// hour, the latest turn's five minutes (Anthropic's own API and OpenRouter's: another server of
/// Anthropic's format may refuse a ttl); [key], OpenAI's prompt_cache_key (its own API's, and
/// OpenRouter's, which keeps a key's requests on one provider).
typedef CuraCache = ({bool marks, bool hour, bool prompts, String? key});

/// The three ways a provider's chat API is asked, by AiFormat's names.
enum CuraWire {
  openai,
  anthropic,
  gemini;

  /// The max_tokens an Anthropic request asks (it must say one); the model's custom body may say
  /// otherwise.
  static const maxTokens = 16000;

  static const _mark = {'type': 'ephemeral'}, _hour = {'type': 'ephemeral', 'ttl': '1h'};

  /// No tokens: what a reply that says none took.
  static const CuraUsage none = (input: 0, cached: 0, output: 0);

  /// The tokens the server's answer [json] says the request took; [none] for what it doesn't
  /// say. Never throws: a count that is no whole number from 0 to 2^53 is 0, and what was read
  /// from the cache is no more than the input.
  CuraUsage usageOf(Object? json) {
    int n(Object? v) => switch (v) {
          final int i when i >= 0 && i <= 9007199254740992 => i,
          final double d when d.isFinite && d >= 0 && d <= 9007199254740992 => d.toInt(),
          _ => 0,
        };
    final CuraUsage used = switch ((this, json)) {
      (openai, {'usage': final Map u}) => (
          input: n(u['prompt_tokens']),
          // DeepSeek says what it read from its cache in a way of its own.
          cached: max(n(switch (u['prompt_tokens_details']) { {'cached_tokens': final c} => c, _ => 0 }), n(u['prompt_cache_hit_tokens'])),
          output: n(u['completion_tokens']),
        ),
      (anthropic, {'usage': final Map u}) => (
          input: n(u['input_tokens']) + n(u['cache_read_input_tokens']) + n(u['cache_creation_input_tokens']),
          cached: n(u['cache_read_input_tokens']),
          output: n(u['output_tokens']),
        ),
      (gemini, {'usageMetadata': final Map u}) => (
          input: n(u['promptTokenCount']),
          cached: n(u['cachedContentTokenCount']),
          output: n(u['candidatesTokenCount']) + n(u['thoughtsTokenCount']),
        ),
      _ => none,
    };
    return used.cached <= used.input ? used : (input: used.input, cached: used.input, output: used.output);
  }

  /// The request's body: [system] and [tools] first, the same each time (the part a provider
  /// caches), then [turns], neighbours of one side joined into one message; [model] in it for
  /// OpenAI's and Anthropic's (Gemini's is in the path); [cache] as it asks (none: Anthropic's
  /// format its marks, five minutes each; the others nothing, a prefix sent again cached by the
  /// server). At most four marks, those kept an hour before the others, as Anthropic's API asks;
  /// a mark that moves on changes nothing else of what was sent.
  Map<String, Object?> body(String model, String system, List<CuraTool> tools, List<CuraTurn> turns, {CuraCache? cache}) {
    final kept = [for (final t in turns) if (!t.empty) t];
    final c = cache ?? (marks: this == anthropic, hour: false, prompts: true, key: null);
    // The latest two prompts marked, so that a pause longer than the latest turn's five minutes
    // costs only what came after the prompt before (more than the cache's 20 blocks back, the
    // latest's mark wouldn't find it); the latest turn marked unless it is one of them.
    final marked = c.marks && c.prompts ? {...[for (final (i, t) in kept.indexed) if (t.role == CuraRole.user && t.prompt != null) i].reversed.take(2)} : const <int>{};
    final stay = c.hour ? _hour : _mark, tail = c.marks && kept.isNotEmpty && !marked.contains(kept.length - 1);
    return whole(switch (this) {
      openai => {
          'model': model,
          'messages': [
            {'role': 'system', 'content': c.marks ? [{'type': 'text', 'text': system, 'cache_control': stay}] : system},
            ..._openai(kept, parts: c.marks, marked: marked, mark: stay),
          ],
          'tools': [
            for (final t in tools) {'type': 'function', 'function': {'name': t.name, 'description': t.description, 'parameters': t.parameters}},
          ],
          if (tail) 'cache_control': _mark,
          'prompt_cache_key': ?c.key,
        },
      anthropic => {
          'model': model,
          'max_tokens': maxTokens,
          'system': [
            {'type': 'text', 'text': system, if (c.marks) 'cache_control': stay},
          ],
          'tools': [
            for (final t in tools) {'name': t.name, 'description': t.description, 'input_schema': t.parameters},
          ],
          'messages': _anthropic(kept, marked: marked, mark: stay, tail: tail),
        },
      gemini => {
          'systemInstruction': {
            'parts': [
              {'text': system},
            ],
          },
          'contents': _gemini(kept),
          'tools': [
            {
              'functionDeclarations': [for (final t in tools) {'name': t.name, 'description': t.description, 'parameters': t.parameters}],
            },
          ],
        },
    }) as Map<String, Object?>;
  }

  /// [value] (a request's body, or part of one) with each half of a character on its own (a
  /// surrogate without its other half, as Lua, a plugin or a cut can leave of an emoji) as U+FFFD:
  /// jsonEncode writes one as \ud83d, which a provider refuses as JSON, and with it every later
  /// request, the turn holding it being kept. Text that is whole stays as it was.
  static Object? whole(Object? value) => switch (value) {
        final String s => _wholeText(s),
        final Map<String, Object?> m => <String, Object?>{for (final MapEntry(:key, value: v) in m.entries) _wholeText(key): whole(v)},
        final List<Object?> l => [for (final v in l) whole(v)],
        _ => value,
      };

  static String _wholeText(String s) {
    StringBuffer? out;
    var from = 0;
    for (var i = 0; i < s.length; i++) {
      final unit = s.codeUnitAt(i);
      if ((unit & 0xF800) != 0xD800) continue;
      if (unit <= 0xDBFF && i + 1 < s.length && (s.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
        i++;
        continue;
      }
      (out ??= StringBuffer())
        ..write(s.substring(from, i))
        ..write('\uFFFD');
      from = i + 1;
    }
    return out == null ? s : (out..write(s.substring(from))).toString();
  }

  /// [turns] as OpenAI's messages; with [parts] each user turn a text part of its own (the
  /// [marked] ones with [mark]), so that a mark moved changes nothing else.
  static List<Map<String, Object?>> _openai(List<CuraTurn> turns, {bool parts = false, Set<int> marked = const {}, Map<String, Object?>? mark}) {
    final out = <Map<String, Object?>>[];
    void say(String text, [Map<String, Object?>? marking]) {
      if (text.isEmpty) return;
      if (parts) {
        final part = {'type': 'text', 'text': text, 'cache_control': ?marking};
        if (out.lastOrNull case {'role': 'user', 'content': final List<Object?> before}) {
          before.add(part);
        } else {
          out.add({'role': 'user', 'content': [part]});
        }
      } else if (out.lastOrNull case {'role': 'user', 'content': final String before}) {
        out.last = {'role': 'user', 'content': '$before\n\n$text'};
      } else {
        out.add({'role': 'user', 'content': text});
      }
    }

    for (final (i, t) in turns.indexed) {
      switch (t.role) {
        case CuraRole.user:
          say(t.text, marked.contains(i) ? mark : null);
        case CuraRole.model:
          // What some servers of this format need back within a tool loop, kept from the message as
          // it came: DeepSeek's and OpenRouter's reasoning, Gemini's signature on each call.
          final n = t.native is Map ? t.native as Map : const {};
          final extra = {
            for (final c in n['tool_calls'] is List ? n['tool_calls'] as List : const [])
              if (c case {'id': final String id, 'extra_content': final Object e}) id: e,
          };
          out.add({
            'role': 'assistant',
            'content': t.text.isEmpty && t.calls.isNotEmpty ? null : t.text,
            if (n['reasoning_content'] case final Object r) 'reasoning_content': r,
            if (n['reasoning_details'] case final Object r) 'reasoning_details': r,
            if (t.calls.isNotEmpty)
              'tool_calls': [
                for (final c in t.calls)
                  {
                    'id': c.id,
                    'type': 'function',
                    'function': {'name': c.name, 'arguments': jsonEncode(c.args ?? const {})},
                    if (extra[c.id] case final Object e) 'extra_content': e,
                  },
              ],
          });
        case CuraRole.results:
          for (final r in t.results) {
            out.add({'role': 'tool', 'tool_call_id': r.id, 'content': r.error ? 'error: ${r.content}' : r.content});
          }
          say(t.text);
      }
    }
    return out;
  }

  /// [turns] as Anthropic's messages, the [marked] prompts with [mark], the last block with a
  /// five minutes' one while [tail].
  static List<Map<String, Object?>> _anthropic(List<CuraTurn> turns, {Set<int> marked = const {}, Map<String, Object?> mark = _mark, bool tail = true}) {
    final out = <Map<String, Object?>>[];
    void user(List<Map<String, Object?>> blocks) {
      if (blocks.isEmpty) return;
      if (out.lastOrNull case {'role': 'user', 'content': final List<Map<String, Object?>> before}) {
        before.addAll(blocks);
      } else {
        out.add({'role': 'user', 'content': blocks});
      }
    }

    for (final (i, t) in turns.indexed) {
      switch (t.role) {
        case CuraRole.user:
          user([if (t.text.isNotEmpty) {'type': 'text', 'text': t.text, if (marked.contains(i)) 'cache_control': mark}]);
        case CuraRole.model:
          out.add({
            'role': 'assistant',
            'content': t.native ??
                [
                  if (t.text.isNotEmpty) {'type': 'text', 'text': t.text},
                  for (final c in t.calls) {'type': 'tool_use', 'id': c.id, 'name': c.name, 'input': c.args ?? const {}},
                ],
          });
        case CuraRole.results:
          user([
            for (final r in t.results) {'type': 'tool_result', 'tool_use_id': r.id, 'content': r.content, if (r.error) 'is_error': true},
            if (t.text.isNotEmpty) {'type': 'text', 'text': t.text},
          ]);
      }
    }
    // The latest turn's mark, on the last block: it moves on with each request (a mark moved is
    // no change to what was sent), so what came before it is read from the cache.
    if (out.lastOrNull case {'role': 'user', 'content': final List<Map<String, Object?>> blocks} when tail && blocks.isNotEmpty) {
      blocks.last = {...blocks.last, 'cache_control': _mark};
    }
    return out;
  }

  static List<Map<String, Object?>> _gemini(List<CuraTurn> turns) {
    final out = <Map<String, Object?>>[];
    void user(List<Map<String, Object?>> parts) {
      if (parts.isEmpty) return;
      if (out.lastOrNull case {'role': 'user', 'parts': final List<Map<String, Object?>> before}) {
        before.addAll(parts);
      } else {
        out.add({'role': 'user', 'parts': parts});
      }
    }

    Map<String, Object?> id(String id) => id.startsWith('#') ? const {} : {'id': id};
    for (final t in turns) {
      switch (t.role) {
        case CuraRole.user:
          user([if (t.text.isNotEmpty) {'text': t.text}]);
        case CuraRole.model:
          out.add((t.native as Map<String, Object?>?) ??
              {
                'role': 'model',
                'parts': [
                  if (t.text.isNotEmpty) {'text': t.text},
                  for (final c in t.calls) {'functionCall': {'name': c.name, 'args': c.args ?? const {}, ...id(c.id)}},
                ],
              });
        case CuraRole.results:
          user([
            for (final r in t.results) {'functionResponse': {'name': r.name, ...id(r.id), 'response': {r.error ? 'error' : 'result': r.content}}},
            if (t.text.isNotEmpty) {'text': t.text},
          ]);
      }
    }
    return out;
  }

  /// The model's turn in [json] (the server's answer), the tokens it took, and [CuraEnd.cut],
  /// [CuraEnd.room] (the context full) or [CuraEnd.refused] when it ended so. Throws a
  /// FormatException for anything else.
  ({CuraTurn turn, CuraUsage usage, CuraEnd? end}) reply(Object? json) {
    const notOne = FormatException('The answer isn’t a chat reply.');
    final usage = usageOf(json);
    switch (this) {
      case openai:
        if (json case {'choices': [{'message': final Map message} && final Map choice, ...]}) {
          final text = switch (message['content']) {
            final String s => s,
            final List parts => [for (final p in parts) if (p case {'text': final String s}) s].join(),
            _ => '',
          };
          return (
            turn: CuraTurn.model(text, calls: [
              for (final (i, c) in (message['tool_calls'] is List ? message['tool_calls'] as List : const []).indexed)
                if (c case {'function': {'name': final String name} && final Map f})
                  (id: c['id'] is String ? c['id'] as String : '#$i', name: name, args: _args(f['arguments'])),
            ], native: message),
            usage: usage,
            end: switch (choice['finish_reason']) { 'length' => CuraEnd.cut, 'content_filter' => CuraEnd.refused, _ => null },
          );
        }
      case anthropic:
        if (json case {'content': final List blocks}) {
          return (
            turn: CuraTurn.model(
              [for (final b in blocks) if (b case {'type': 'text', 'text': final String s}) s].join(),
              calls: [
                for (final b in blocks)
                  if (b case {'type': 'tool_use', 'id': final String id, 'name': final String name}) (id: id, name: name, args: _args(b['input'])),
              ],
              native: blocks,
            ),
            usage: usage,
            end: switch (json['stop_reason']) {
              'max_tokens' => CuraEnd.cut,
              'model_context_window_exceeded' => CuraEnd.room,
              'refusal' => CuraEnd.refused,
              _ => null,
            },
          );
        }
      case gemini:
        if (json is! Map) break;
        if (json case {'candidates': [final Map candidate, ...]}) {
          final content = candidate['content'];
          final parts = content is Map && content['parts'] is List ? content['parts'] as List : const [];
          return (
            turn: CuraTurn.model(
              [for (final p in parts) if (p case {'text': final String s} when p['thought'] != true) s].join(),
              calls: [
                for (final (i, p) in parts.indexed)
                  if (p case {'functionCall': {'name': final String name} && final Map f}) (id: f['id'] is String ? f['id'] as String : '#$i', name: name, args: _args(f['args'] ?? const <String, Object?>{})),
              ],
              native: parts.isEmpty ? null : content,
            ),
            usage: usage,
            // Anything else (a call it couldn't make, one it wasn't offered…) is no turn to keep.
            end: switch (candidate['finishReason']) {
              null || 'STOP' => null,
              'MAX_TOKENS' => CuraEnd.cut,
              'SAFETY' || 'PROHIBITED_CONTENT' || 'BLOCKLIST' || 'SPII' || 'RECITATION' || 'LANGUAGE' || 'IMAGE_SAFETY' => CuraEnd.refused,
              final why => throw FormatException('Gemini stopped: ${candidate['finishMessage'] ?? why}'),
            },
          );
        }
        if (json case {'promptFeedback': {'blockReason': _}}) return (turn: const CuraTurn.model(''), usage: usage, end: CuraEnd.refused);
    }
    throw notOne;
  }

  /// An incremental SSE stream assembler for this API format ([CuraStream.add] each parsed JSON
  /// event, then [CuraStream.finish] for the assembled JSON response [reply] and [usageOf] read).
  CuraStream stream() => CuraStream._(this);

  /// A call's arguments: a JSON object, or text that is one (OpenAI's); null for anything else.
  static Map<String, Object?>? _args(Object? args) {
    if (args is String) {
      try {
        args = args.trim().isEmpty ? const <String, Object?>{} : jsonDecode(args);
      } on FormatException {
        return null;
      }
    }
    return args is Map<String, Object?> ? args : null;
  }
}

/// Reassembles server-sent JSON events of a [CuraWire] into the same JSON response object that
/// [CuraWire.reply] and [CuraWire.usageOf] parse, returning each visible text delta as it arrives.
class CuraStream {
  CuraStream._(this.wire);
  final CuraWire wire;

  // OpenAI state
  final _text = StringBuffer();
  final _reasoning = StringBuffer();
  final _reasoningDetails = <Object?>[];
  final _openCalls = <int, ({String? id, String? name, StringBuffer args, Object? extra})>{};
  String? _finishReason;
  Map<String, Object?>? _usage;

  // Anthropic state
  final _blocks = <int, Map<String, Object?>>{};
  final _partialJson = <int, StringBuffer>{};
  final _anthropicUsage = <String, Object?>{};
  String? _stopReason;

  // Gemini state
  final _parts = <Map<String, Object?>>[];
  bool _hasCandidate = false;
  String? _geminiFinish;
  Object? _geminiMessage;
  Object? _promptFeedback;

  /// Feeds one parsed SSE JSON event; returns any newly arrived visible text delta, or null.
  String? add(Object? event) {
    if (event is! Map) return null;
    switch (wire) {
      case CuraWire.openai:
        if (event['usage'] case final Map u) _usage = {for (final MapEntry(:key, :value) in u.entries) '$key': value};
        if (event case {'choices': [final Map choice, ...]}) {
          if (choice['finish_reason'] case final String r) _finishReason = r;
          if (choice['delta'] case final Map d) {
            if (d['reasoning_content'] case final String r) _reasoning.write(r);
            if (d['reasoning_details'] case final List list) _reasoningDetails.addAll(list);
            if (d['tool_calls'] case final List calls) {
              for (final c in calls) {
                if (c is! Map) continue;
                final idx = switch (c['index']) { final int i => i, final num n => n.toInt(), _ => _openCalls.length };
                final cur = _openCalls[idx] ?? (id: null, name: null, args: StringBuffer(), extra: null);
                final fn = c['function'] is Map ? c['function'] as Map : const {};
                if (fn['arguments'] case final String chunk) cur.args.write(chunk);
                _openCalls[idx] = (
                  id: c['id'] is String ? c['id'] as String : cur.id,
                  name: fn['name'] is String ? '${cur.name ?? ''}${fn['name']}' : cur.name,
                  args: cur.args,
                  extra: c['extra_content'] ?? cur.extra,
                );
              }
            }
            if (d['content'] case final String s when s.isNotEmpty) {
              _text.write(s);
              return s;
            }
          }
        }
        return null;

      case CuraWire.anthropic:
        switch (event['type']) {
          case 'message_start':
            if (event case {'message': {'usage': final Map u}}) {
              for (final MapEntry(:key, :value) in u.entries) {
                _anthropicUsage['$key'] = value;
              }
            }
          case 'content_block_start':
            final idx = switch (event['index']) { final int i => i, final num n => n.toInt(), _ => _blocks.length };
            if (event['content_block'] case final Map b) {
              final copy = <String, Object?>{for (final MapEntry(:key, :value) in b.entries) '$key': value};
              _blocks[idx] = copy;
              if (copy['type'] == 'tool_use') _partialJson[idx] = StringBuffer();
            }
          case 'content_block_delta':
            final idx = switch (event['index']) { final int i => i, final num n => n.toInt(), _ => -1 };
            final block = _blocks[idx], d = event['delta'];
            if (block == null || d is! Map) return null;
            switch (d['type']) {
              case 'text_delta':
                if (d['text'] case final String s when s.isNotEmpty) {
                  block['text'] = '${block['text'] ?? ''}$s';
                  return s;
                }
              case 'thinking_delta':
                if (d['thinking'] case final String s) block['thinking'] = '${block['thinking'] ?? ''}$s';
              case 'signature_delta':
                if (d['signature'] case final String s) block['signature'] = '${block['signature'] ?? ''}$s';
              case 'input_json_delta':
                if (d['partial_json'] case final String s) (_partialJson[idx] ??= StringBuffer()).write(s);
            }
          case 'content_block_stop':
            final idx = switch (event['index']) { final int i => i, final num n => n.toInt(), _ => -1 };
            if (_partialJson.remove(idx) case final buf?) {
              final raw = buf.toString();
              if (raw.isNotEmpty && _blocks[idx] != null) {
                try {
                  _blocks[idx]!['input'] = jsonDecode(raw);
                } on FormatException {
                  _blocks[idx]!['input'] = raw;
                }
              }
            }
          case 'message_delta':
            if (event case {'delta': {'stop_reason': final String r}}) _stopReason = r;
            if (event['usage'] case final Map u) {
              for (final MapEntry(:key, :value) in u.entries) {
                _anthropicUsage['$key'] = value;
              }
            }
        }
        return null;

      case CuraWire.gemini:
        if (event['usageMetadata'] case final Map u) _usage = {for (final MapEntry(:key, :value) in u.entries) '$key': value};
        if (event['promptFeedback'] case final Object fb) _promptFeedback = fb;
        if (event case {'candidates': [final Map candidate, ...]}) {
          _hasCandidate = true;
          if (candidate['finishReason'] case final String r) _geminiFinish = r;
          if (candidate['finishMessage'] case final Object m) _geminiMessage = m;
          if (candidate case {'content': {'parts': final List parts}}) {
            final delta = StringBuffer();
            for (final raw in parts) {
              if (raw is! Map) continue;
              final p = <String, Object?>{for (final MapEntry(:key, :value) in raw.entries) '$key': value};
              final isPlainText = p['text'] is String && !p.containsKey('functionCall') && !p.containsKey('thoughtSignature') && !p.containsKey('thought_signature');
              if (p['text'] case final String s when p['thought'] != true && s.isNotEmpty) delta.write(s);
              if (isPlainText &&
                  _parts.isNotEmpty &&
                  _parts.last['text'] is String &&
                  !_parts.last.containsKey('functionCall') &&
                  !_parts.last.containsKey('thoughtSignature') &&
                  !_parts.last.containsKey('thought_signature') &&
                  (_parts.last['thought'] == true) == (p['thought'] == true)) {
                _parts.last['text'] = '${_parts.last['text']}${p['text']}';
              } else {
                _parts.add(p);
              }
            }
            return delta.isEmpty ? null : delta.toString();
          }
        }
        return null;
    }
  }

  /// The assembled chat response JSON, matching the shape [CuraWire.reply] and [CuraWire.usageOf]
  /// accept for non-streaming responses.
  Map<String, Object?> finish() {
    switch (wire) {
      case CuraWire.openai:
        final indices = _openCalls.keys.toList()..sort();
        final message = <String, Object?>{
          'role': 'assistant',
          'content': _text.toString(),
          if (_reasoning.isNotEmpty) 'reasoning_content': _reasoning.toString(),
          if (_reasoningDetails.isNotEmpty) 'reasoning_details': _reasoningDetails,
          if (indices.isNotEmpty)
            'tool_calls': [
              for (final i in indices)
                {
                  'id': _openCalls[i]!.id ?? '#$i',
                  'type': 'function',
                  'function': {'name': _openCalls[i]!.name ?? '', 'arguments': _openCalls[i]!.args.toString()},
                  if (_openCalls[i]!.extra case final Object e) 'extra_content': e,
                },
            ],
        };
        return {
          'choices': [
            {'message': message, 'finish_reason': ?_finishReason},
          ],
          'usage': ?_usage,
        };

      case CuraWire.anthropic:
        // Flush any unstopped tool_use block (e.g. cut off at max_tokens).
        for (final MapEntry(:key, :value) in _partialJson.entries) {
          final raw = value.toString();
          if (raw.isNotEmpty && _blocks[key] != null) {
            try {
              _blocks[key]!['input'] = jsonDecode(raw);
            } on FormatException {
              _blocks[key]!['input'] = raw;
            }
          }
        }
        final indices = _blocks.keys.toList()..sort();
        return {
          'content': [for (final i in indices) _blocks[i]!],
          'stop_reason': ?_stopReason,
          if (_anthropicUsage.isNotEmpty) 'usage': _anthropicUsage,
        };

      case CuraWire.gemini:
        return {
          if (_hasCandidate)
            'candidates': [
              {
                'content': {'role': 'model', 'parts': _parts},
                'finishReason': ?_geminiFinish,
                'finishMessage': ?_geminiMessage,
              },
            ],
          'usageMetadata': ?_usage,
          'promptFeedback': ?_promptFeedback,
        };
    }
  }
}
