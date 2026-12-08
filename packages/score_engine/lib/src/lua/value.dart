part of '../lua.dart';

/// What a Lua function is called with and what it gives back: Lua values, any number of each.
/// A Lua value is null (nil), a [bool], a [num], a [String], a [LuaTable], a [LuaFunction] or
/// anything else the host hands in (a userdata: Lua can pass it around and nothing more).
typedef LuaCall = List<Object?> Function(List<Object?> args);

const _none = <Object?>[];

/// An error raised in Lua (`error(…)`, a wrong operand, a syntax error): its [value], most often
/// a message starting with where it happened (`main.lua:12: attempt to index a nil value`).
class LuaError implements Exception {
  LuaError(this.value, {this.level = 1});

  /// What `error` was given, or the message.
  Object? value;

  /// As `error`'s second argument: 0 keeps the message as it is, 1 has where it was raised put
  /// before it (once: see [placed]), 2 where that function was called, and so on.
  int level;

  /// Whether [value] already says where.
  bool placed = false;

  /// The file and line the error is at, once placed.
  String? chunk;
  int? line;

  /// The calls it passed through, innermost first (`main.lua:40`).
  final List<String> trace = [];

  String get message => value is String ? value as String : Lua.show(value);

  @override
  String toString() => message;
}

/// A limit reached (too many steps, too deep, a string too long): what stops a script that would
/// never end. `pcall` doesn't catch it.
class LuaLimit extends LuaError {
  LuaLimit(String super.message) : super(level: 0);
}

/// A Lua function: one written in Lua, or one of the host's ([LuaBuiltin]).
abstract class LuaFunction {
  String get name;
  List<Object?> call(List<Object?> args);

  /// The values it keeps alive: a closure's upvalues, what a builtin was made over.
  Iterable<Object?> get held => const [];

  /// The Lua it runs, for one written in Lua: the same for every function one piece of code
  /// makes, and how many characters it is written in (made into code, it holds about 100 bytes
  /// for each). Null: the host's.
  ({Object code, int length})? get written => null;
}

/// A function the host gives Lua.
final class LuaBuiltin extends LuaFunction {
  LuaBuiltin(this.name, this.fn, [this.held = const []]);
  @override
  final String name;
  final LuaCall fn;
  @override
  final Iterable<Object?> held;

  @override
  List<Object?> call(List<Object?> args) => fn(args);

  @override
  String toString() => 'builtin: $name';
}

/// Whether a table is saved as a list or as a map when it is empty (otherwise what it holds says).
enum LuaShape { list, map }

/// A Lua table: values by key, those at 1, 2, 3… kept in order ([array]).
final class LuaTable {
  LuaTable();

  /// A list's table: [values] at 1, 2, 3….
  LuaTable.list(Iterable<Object?> values) : shape = LuaShape.list {
    array.addAll(values);
    _trim();
  }

  /// A map's table.
  LuaTable.map(Map<Object, Object?> values) : shape = LuaShape.map {
    values.forEach((k, v) => this[k] = v);
  }

  /// The values at 1…: `array[i - 1]` is `t[i]`. Its last is never nil; one before may be.
  final List<Object?> array = [];
  Map<Object, Object?>? _hash;

  LuaTable? metatable;

  /// What an empty table is saved as; null: a list.
  LuaShape? shape;

  /// `#t`.
  int get length => array.length;

  /// How many keys are held outside [array].
  int get hashLength => _hash?.length ?? 0;

  /// The keys outside [array], in the order they were first set.
  Iterable<Object> get hashKeys => _hash?.keys ?? const [];

  bool get isEmpty => array.isEmpty && (_hash?.isEmpty ?? true);

  /// `rawget(t, key)`.
  Object? operator [](Object? key) {
    if (key is int) {
      if (key >= 1 && key <= array.length) return array[key - 1];
      return _hash?[key];
    }
    if (key is double) {
      if (key.isFinite && key == key.truncateToDouble()) return this[key.toInt()];
      return _hash?[key];
    }
    if (key == null) return null;
    return _hash?[key];
  }

  /// A field by name.
  Object? field(String name) => _hash?[name];

  /// `rawset(t, key, value)`.
  void operator []=(Object? key, Object? value) {
    if (key is double && key is! int) {
      if (key.isNaN) throw LuaError('table index is NaN');
      if (key.isFinite && key == key.truncateToDouble()) key = key.toInt();
    }
    if (key is int) {
      final n = array.length;
      if (key >= 1 && key <= n) {
        array[key - 1] = value;
        if (value == null && key == n) _trim();
        return;
      }
      if (key == n + 1) {
        if (value == null) return;
        array.add(value);
        final hash = _hash;
        if (hash != null && hash.isNotEmpty) {
          // What was set past the end before now follows on.
          for (var next = n + 2; hash.containsKey(next); next++) {
            array.add(hash.remove(next));
            _walk = null;
          }
        }
        return;
      }
    }
    if (key == null) throw LuaError('table index is nil');
    if (value == null) {
      if (_hash?.remove(key) != null) _walk = null;
    } else {
      final hash = _hash ??= {}, held = hash.length;
      hash[key] = value;
      if (hash.length != held) _walk = null;
    }
  }

  void _trim() {
    while (array.isNotEmpty && array.last == null) {
      array.removeLast();
    }
  }

  /// `table.insert(t, value)`.
  void add(Object? value) => this[array.length + 1] = value;

  /// After [array] was changed in place: its last is no nil, and what was set past its end
  /// before follows on.
  void _settle() {
    _trim();
    final hash = _hash;
    if (hash == null || hash.isEmpty) return;
    for (var next = array.length + 1; hash.containsKey(next); next++) {
      array.add(hash.remove(next));
      _walk = null;
    }
  }

  /// Where [after] last stopped among the keys outside [array]: a walk of them standing on the
  /// key it gave, so the call for the one after it goes on from there. Null once a key is set
  /// or cleared: the walk is of the keys as they were.
  Iterator<MapEntry<Object, Object?>>? _walk;

  /// The key after [key] and its value as `next` gives them (the list's first, then the rest in
  /// the order set); null at the end. A loop of `next` goes through the keys once ([_walk]);
  /// a key asked out of turn is looked for from the first. What it goes past ([lua] pays: the
  /// nils of the list, the keys before one asked out of turn) is paid for as a list's values are.
  (Object, Object?)? after(Object? key, Lua lua) {
    var i = 0;
    if (key != null) {
      final at = key is num && key.isFinite && key == key.truncate() ? key.toInt() : 0; // (inf and nan have no int to truncate to)
      if (at >= 1 && at <= array.length) {
        i = at;
      } else {
        final hash = _hash;
        if (hash == null || !hash.containsKey(key)) throw LuaError("invalid key to 'next'");
        var walk = _walk;
        if (walk == null || walk.current.key != key) {
          walk = hash.entries.iterator;
          var passed = 0;
          while (walk.moveNext() && walk.current.key != key) {
            passed++;
          }
          lua.spend(passed);
        }
        _walk = walk.moveNext() ? walk : null;
        return _walk == null ? null : (walk.current.key, walk.current.value);
      }
    }
    final from = i;
    for (; i < array.length; i++) {
      if (array[i] != null) {
        lua.spend(i - from);
        return (i + 1, array[i]);
      }
    }
    lua.spend(i - from);
    final hash = _hash;
    if (hash == null || hash.isEmpty) return null;
    final walk = _walk = hash.entries.iterator..moveNext();
    return (walk.current.key, walk.current.value);
  }
}

/// A variable a function inside its own took hold of: both see the one value.
final class _Cell {
  _Cell(this.value);
  Object? value;
}
