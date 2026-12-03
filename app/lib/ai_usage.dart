/// What remote AI has taken, since the last Reset, as Settings ▸ Cura ▸ Statistics shows it: the
/// tokens of every request asking a model, by what asked and by model, and what Cura used most.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:score_engine/score_engine.dart' show CuraUse;
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_providers.dart';

/// Requests and their tokens: [input] in all (what was read from the cache included), [cached],
/// [output] (thinking included).
typedef AiTally = ({int requests, int input, int cached, int output});

/// The app's count of what remote AI took ([shared]): told of each request by [AiClient.onUse]
/// ([add]) and of each of Cura's calls ([called]); kept in the preferences, apart from
/// [AppSettings] (whose listeners are the whole app's), saved a moment after it changes and as the
/// app quits ([flush]).
class AiUsage extends ChangeNotifier {
  AiUsage._(this._prefs);

  /// Kept in memory only: tests, and no preferences store.
  AiUsage.memory() : _prefs = null;

  /// The app's, set at launch.
  static AiUsage shared = AiUsage.memory();

  /// The count kept; an empty one when it can't be read.
  static Future<AiUsage> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return AiUsage._(prefs).._read(prefs.getString(_key));
    } on Object {
      return AiUsage.memory();
    }
  }

  static const _key = 'aiUsage';

  /// The most models, and of Cura's tools and areas, kept: past them the least used goes.
  static const mostModels = 64, mostTools = 128;

  static const AiTally zero = (requests: 0, input: 0, cached: 0, output: 0);

  final SharedPreferences? _prefs;
  final _features = <AiFeature, AiTally>{};
  final _models = <String, ({String provider, AiTally tally})>{};
  final _tools = <String, int>{};
  Timer? _saving;

  /// By what asked.
  Map<AiFeature, AiTally> get features => Map.unmodifiable(_features);

  /// By model, as `provider id/model` ([AiModels.keyOf]), with the provider's name as it was
  /// when last asked (one removed since still reads).
  Map<String, ({String provider, AiTally tally})> get models => Map.unmodifiable(_models);

  /// Cura's calls by tool and what on ("read lanes", "plan"), as [CuraUse] says them.
  Map<String, int> get tools => Map.unmodifiable(_tools);

  AiTally get total => _features.values.fold(zero, _plus);

  bool get isEmpty => _features.isEmpty && _models.isEmpty && _tools.isEmpty;

  static AiTally _plus(AiTally a, AiTally b) =>
      (requests: a.requests + b.requests, input: a.input + b.input, cached: a.cached + b.cached, output: a.output + b.output);

  /// [use] counted: a request, and its tokens.
  void add(AiUse use) {
    final one = (requests: 1, input: use.tokens.input, cached: use.tokens.cached, output: use.tokens.output);
    _features[use.feature] = _plus(_features[use.feature] ?? zero, one);
    final key = AiModels.keyOf((provider: use.provider, model: use.model));
    _models[key] = (provider: use.provider.name, tally: _plus(_models[key]?.tally ?? zero, one));
    _trim(_models, mostModels, (v) => v.tally.input + v.tally.output, keep: key);
    _changed();
  }

  /// One of Cura's calls counted, by its tool and what it was on.
  void called(CuraUse use) {
    final key = use.area == null ? use.tool : '${use.tool} ${use.area}';
    _tools[key] = (_tools[key] ?? 0) + 1;
    _trim(_tools, mostTools, (n) => n, keep: key);
    _changed();
  }

  /// Everything forgotten, at once.
  void reset() {
    if (isEmpty) return;
    _features.clear();
    _models.clear();
    _tools.clear();
    _changed();
    unawaited(flush());
  }

  /// Saved now, if a save is waiting (the app quitting).
  Future<void> flush() async {
    _saving?.cancel();
    _saving = null;
    await _prefs?.setString(_key, write());
  }

  /// [map] down to [most], the least of [weight] going first, never [keep] (the one just counted:
  /// one new, however little it took, takes the place of the least).
  static void _trim<V>(Map<String, V> map, int most, int Function(V) weight, {String? keep}) {
    while (map.length > most) {
      final least = map.entries.where((e) => e.key != keep).reduce((a, b) => weight(b.value) < weight(a.value) ? b : a).key;
      map.remove(least);
    }
  }

  void _changed() {
    notifyListeners();
    if (_prefs == null) return;
    _saving?.cancel();
    _saving = Timer(const Duration(seconds: 2), () => unawaited(flush()));
  }

  @override
  void dispose() {
    _saving?.cancel();
    super.dispose();
  }

  // MARK: as kept

  static List<int> _listOf(AiTally t) => [t.requests, t.input, t.cached, t.output];

  static AiTally? _tallyOf(Object? v) {
    if (v case [final int r, final int i, final int c, final int o] when r >= 0 && i >= 0 && c >= 0 && o >= 0) {
      return (requests: r, input: i, cached: c, output: o);
    }
    return null;
  }

  /// As kept: `{"v": 1, "features": {"cura": [requests, input, cached, output]}, "models":
  /// {"openai/gpt-x": {"p": "OpenAI", "t": [...]}}, "tools": {"read lanes": 12}}`.
  @visibleForTesting
  String write() => jsonEncode({
        'v': 1,
        'features': {for (final e in _features.entries) e.key.name: _listOf(e.value)},
        'models': {for (final e in _models.entries) e.key: {'p': e.value.provider, 't': _listOf(e.value.tally)}},
        'tools': _tools,
      });

  /// [json] as [write] wrote it, in memory; what of it doesn't read is left out, never a throw.
  @visibleForTesting
  static AiUsage parse(String? json) => AiUsage.memory().._read(json);

  void _read(String? json) {
    if (json == null) return;
    Object? data;
    try {
      data = jsonDecode(json);
    } on FormatException {
      return;
    }
    if (data is! Map) return;
    if (data['features'] case final Map features) {
      final named = AiFeature.values.asNameMap();
      for (final MapEntry(:key, :value) in features.entries) {
        if ((named[key], _tallyOf(value)) case (final feature?, final tally?)) _features[feature] = tally;
      }
    }
    if (data['models'] case final Map models) {
      for (final MapEntry(:key, :value) in models.entries) {
        if (value case {'p': final String provider, 't': final t} when key is String) {
          if (_tallyOf(t) case final tally?) _models[key] = (provider: provider, tally: tally);
        }
      }
      _trim(_models, mostModels, (v) => v.tally.input + v.tally.output);
    }
    if (data['tools'] case final Map tools) {
      for (final MapEntry(:key, :value) in tools.entries) {
        if ((key, value) case (final String tool, final int n) when n > 0) _tools[tool] = n;
      }
      _trim(_tools, mostTools, (n) => n);
    }
  }
}
