// What Cura may add to a LilyPond score, which LilyPond engraves as the user chooses Engrave: its
// Scheme runs as it does, with nothing to stop it, so what Cura adds of it is only plain values
// and the words curaScheme lists (curaLilyPondGuard); and the docs Cura reads of it.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:score_engine/score_engine.dart' show CuraTools;

import 'lilypond_language.dart';

/// The Scheme words Cura may add to a score (after `#` or `$`): values, and functions that only
/// make one. Also: numbers, strings, `#t` and `#f`, what is quoted (`'up`, `'(1 . 2)`) and grob
/// callbacks (`ly:<name>::<name>`).
const curaScheme = {
  // directions and axes
  'UP', 'DOWN', 'LEFT', 'RIGHT', 'CENTER', 'X', 'Y', 'START', 'STOP',
  // colours
  'black', 'white', 'red', 'green', 'blue', 'cyan', 'magenta', 'yellow', 'grey', 'darkred', 'darkgreen', 'darkblue',
  'darkcyan', 'darkmagenta', 'darkyellow', 'x11-color', 'rgb-color',
  // what shows at a line's start and end
  'all-visible', 'all-invisible', 'begin-of-line-visible', 'begin-of-line-invisible', 'end-of-line-visible',
  'end-of-line-invisible', 'center-invisible',
  // the page and the staff
  'set-global-staff-size', 'set-default-paper-size', 'set-paper-size', 'layout-set-staff-size',
  // moments, durations, pitches, stencils
  'ly:make-moment', 'make-moment', 'ly:make-duration', 'ly:make-pitch', 'empty-stencil', 'point-stencil',
  // numbers, strings, lists
  '+', '-', '*', '/', 'min', 'max', 'abs', 'round', 'expt', 'exact->inexact', 'inexact->exact', 'cons', 'list',
  'vector', 'string-append', 'number->string',
};

final _callback = RegExp(r'^ly:[a-z][a-z0-9-]*::[a-z][a-z0-9-]*$');
final _number = RegExp(r'^[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?$|^[+-]?\d+/\d+$|^[+-]inf\.0$');

/// What reaches outside the score, wherever it is in the text: files read (`\epsfile`, `\image`,
/// `\verbatim-file`), PostScript run, where the engraving is written (`\bookOutputName`, the
/// `output-filename` it sets, their suffixes); as it shows, how many words come before the file it
/// names (or the name it writes), and whether that is given with `=`. Cura adds none of them and
/// points none elsewhere ([_reached]).
const _reaching = <String, ({String shown, int before, bool assigned})>{
  'epsfile': (shown: r'\epsfile', before: 2, assigned: false),
  r'\image': (shown: r'\image', before: 2, assigned: false),
  'verbatim-file': (shown: r'\verbatim-file', before: 0, assigned: false),
  'postscript': (shown: r'\postscript', before: 0, assigned: false),
  'bookOutputName': (shown: r'\bookOutputName', before: 0, assigned: false),
  'bookOutputSuffix': (shown: r'\bookOutputSuffix', before: 0, assigned: false),
  'output-filename': (shown: 'output-filename', before: 0, assigned: true),
  'output-suffix': (shown: 'output-suffix', before: 0, assigned: true),
};

/// Each of [_reaching]'s words in [gaps]' text, wherever it is, with the file it names (or the name it
/// writes) as LilyPond reads it past what gives its parser nothing ([_Gaps.skip]): `epsfile #"a.eps"`
/// of `\epsfile #X #10 #"a.eps"`; [named] where a variable, Scheme or another file names that
/// (`\verbatim-file \notes`, `output-filename = #(string-append …)`, `\postscript \include "a.ly"`,
/// `\postscript` at a file's end), which any change could point elsewhere.
Iterable<({(String, String) key, String shown, bool named, int at})> _reached(_Gaps gaps) sync* {
  final s = gaps.s, tokens = <int, ({_Kind kind, String text, int end})>{};
  ({_Kind kind, String text, int end}) token(int from) {
    final i = gaps.skip(from);
    return tokens.putIfAbsent(i, () => _token(s, i)); // read once, however many words are skipped to it
  }
  for (var at = 0; at < s.length; at++) {
    final words = _reachingFirst[s.codeUnitAt(at)];
    if (words == null) continue;
    String? found;
    for (var k = 0; k < words.length && found == null; k++) {
      if (s.startsWith(words[k], at)) found = words[k];
    }
    if (found == null) continue;
    final w = found;
    final (:shown, :before, :assigned) = _reaching[w]!;
    final start = at;
    var i = start + w.length, named = false, where = start;
    // As LilyPond reads a quoted identifier ("output-filename" = "…"): start at its opening ",
    // which _Run records in _strings, and skip its closing " so = and its value are read.
    if (assigned && start > 0 && s.codeUnitAt(start - 1) == 0x22 && i < s.length && s.codeUnitAt(i) == 0x22) {
      where = start - 1;
      i++;
    }
    at = i - 1;
    for (var k = 0; k < before && !named; k++) {
      final arg = token(i);
      named = arg.kind == _Kind.other || arg.kind == _Kind.elsewhere;
      i = arg.end;
    }
    var file = token(i);
    if (assigned) {
      if (file.kind != _Kind.equals) {
        // not given here: in Scheme, or in words; or by an = of another file's
        yield (key: (w, file.text), shown: shown, named: file.kind == _Kind.elsewhere, at: where);
        continue;
      }
      file = token(file.end);
    }
    yield (key: (w, file.text), shown: shown, named: named || file.kind != _Kind.string && file.kind != _Kind.word, at: where);
  }
}

/// [_reaching]'s words by what they start with.
final _reachingFirst = <int, List<String>>{
  for (final w in _reaching.keys) w.codeUnitAt(0): [for (final other in _reaching.keys) if (other.codeUnitAt(0) == w.codeUnitAt(0)) other],
};

enum _Kind { string, word, atom, equals, elsewhere, other }

/// What of [s] starts at [i] as far as a file named goes: a string (`"a"`, `#"a"` and `$"a"` as
/// `"a"`), a word (`a.eps`, as markup has it), a plain value of Scheme's (`#X`, `#10`), `=`, what
/// another file has (an `\include`, or the text's end, which the file including it goes on from),
/// or else (`\name`, Scheme of more, a brace, a word of more than 256 characters).
({_Kind kind, String text, int end}) _token(String s, int i) {
  if (i >= s.length || _include.matchAsPrefix(s, i) != null) return (kind: _Kind.elsewhere, text: '', end: i);
  if (s[i] == '=') return (kind: _Kind.equals, text: '=', end: i + 1);
  final sigil = s[i] == '#' || s[i] == r'$', at = sigil ? i + 1 : i;
  if (at < s.length && s[at] == '"') {
    var end = at + 1;
    while (end < s.length && s[end] != '"') {
      end += s[end] == r'\' ? 2 : 1;
    }
    end = math.min(end + 1, s.length);
    return (kind: _Kind.string, text: s.substring(at, end), end: end); // #"a" the same as "a"
  }
  final stops = sigil ? _Strict._delimiters : ' \t\r\n\f{}"#\$%\\=';
  var end = at;
  while (end < s.length && end - at <= 256 && !stops.contains(s[end])) {
    end++;
  }
  if (end == at || end - at > 256 || sigil && "'`,#".contains(s[at])) return (kind: _Kind.other, text: s.substring(i, end), end: end);
  return (kind: sigil ? _Kind.atom : _Kind.word, text: s.substring(i, end), end: end);
}

/// A name the Scheme Cura adds may use, which given a value it would then call: a word of
/// [curaScheme], a grob callback, or `t`, `f`, `true` and `false` (the second `#` of `##t` reads
/// `t`, so those are taken after a `#` too). As LilyPond reads a name it gives a value: a string
/// of it (`"list"`), or a word of letters it starts whatever is before it (`2list`, `_list`: past
/// the syntax error LilyPond takes `list = …`), not one inside a longer word (`my-list`). Each of
/// [s]'s, with where it is, in a time that grows with [s] alone: each word read once, whole (a name
/// is one), each string to the next `"`.
Iterable<({String name, int start, int end})> _named(String s) sync* {
  var i = 0;
  while (i < s.length) {
    final c = s.codeUnitAt(i);
    if (c == 0x22) {
      final close = s.indexOf('"', i + 1);
      if (close > i && close - i <= 257) {
        final name = s.substring(i + 1, close);
        if (_names.contains(name) || _callback.hasMatch(name)) {
          yield (name: name, start: i, end: close + 1);
          i = close + 1;
          continue;
        }
      }
      i++;
    } else if (_Run._letter(c)) {
      final end = _wordEnd(s, i);
      if (_wordNames[(end - i) << 16 | c] case final names?) {
        for (var k = 0; k < names.length; k++) {
          if (s.startsWith(names[k], i)) {
            yield (name: names[k], start: i, end: end);
            break;
          }
        }
      }
      i = end;
    } else {
      i++;
    }
  }
}

const _names = {...curaScheme, ..._Strict._bare};

/// Those of [_names] that are words, by their length and first character (`length << 16 | first`).
final _wordNames = <int, List<String>>{
  for (final name in _names)
    if (_word.hasMatch(name)) name.length << 16 | name.codeUnitAt(0): [for (final other in _names) if (_word.hasMatch(other) && other.length == name.length && other.codeUnitAt(0) == name.codeUnitAt(0)) other],
};

/// Past the word of LilyPond's at [i]: its letters ([_Run._letter]), `-` or `_` only between them.
int _wordEnd(String s, int i) {
  while (i < s.length) {
    final c = s.codeUnitAt(i);
    if (_Run._letter(c)) {
      i++;
    } else if ((c == 0x2D || c == 0x5F) && i + 1 < s.length && _Run._letter(s.codeUnitAt(i + 1))) {
      i += 2;
    } else {
      break;
    }
  }
  return i;
}

/// A letter to LilyPond's lexer (which takes every byte of a character not ASCII for one), and
/// what goes on with a word of its own past where it is (`\versions`, `\version-x`).
const _letter = r'[A-Za-z\u0080-￿]', _wordGoesOn = '$_letter|[-_]$_letter';

/// A word of LilyPond's: letters, `-` or `_` only between them.
final _word = RegExp(r'^[A-Za-z]+([-_][A-Za-z]+)*$');

/// Each of [_named]'s names [gaps]' text gives a value, past what gives LilyPond's parser nothing
/// ([_Gaps.skip]: `list = …`, `"list" %{ %} = …`, `list \version "2.26.0" = …`, `list.x = …`),
/// wherever it is: the name, the assignment to the value's first word (`list = \system`), and
/// whether that could be what Cura's Scheme calls ([_naming]; a path or a word of more than 256
/// characters: yes, and an assignment of its own). And each `=` that starts the text or follows an
/// `\include` (name ''), which gives a name in another file a value: what the file including this
/// one has before it, or what the one included ends with. [elsewhere]: the value is another file's,
/// an `\include` or the text's end following the `=`.
Iterable<({String name, (String, String) given, bool calls, bool elsewhere, int at})> _given(_Gaps gaps) sync* {
  final s = gaps.s, read = <int, ({String given, bool calls, bool elsewhere})?>{};
  // What follows a name from [i]: read once, however many names are skipped to it.
  ({String given, bool calls, bool elsewhere})? assignment(int i) {
    final path = StringBuffer();
    while (i < s.length && s[i] == '.') {
      final from = i = gaps.skip(i + 1);
      if (i < s.length && s[i] == '"') {
        final end = s.indexOf('"', i + 1);
        i = end < 0 ? s.length : end + 1;
      } else {
        while (i < s.length && i - from <= 256 && _pathWord.hasMatch(s[i])) {
          i++;
        }
      }
      if (i - from > 256) return (given: '…@$i', calls: true, elsewhere: false);
      path.write('.${s.substring(from, i)}');
      i = gaps.skip(i);
    }
    if (i >= s.length || s[i] != '=' || s.startsWith('==', i)) return null;
    final at = gaps.skip(i + 1);
    if (at >= s.length || _include.matchAsPrefix(s, at) != null) return (given: '$path = …', calls: true, elsewhere: true);
    final first = _first(s, at);
    return first == null
        ? (given: '…@$at', calls: true, elsewhere: false)
        : (given: '$path = $first', calls: _naming(s, at), elsewhere: false);
  }
  for (final (:name, :start, :end) in _named(s)) {
    final i = gaps.skip(end);
    if (read.putIfAbsent(i, () => assignment(i)) case final a?) {
      yield (name: name, given: (name, a.given), calls: a.calls, elsewhere: a.elsewhere, at: start);
    }
  }
  for (final i in {gaps.skip(0), for (final file in gaps.includes) if (file.name != null) gaps.skip(file.end)}) {
    if (read.putIfAbsent(i, () => assignment(i)) case final a?) yield (name: '', given: ('', a.given), calls: a.calls, elsewhere: a.elsewhere, at: i);
  }
}

final _pathWord = RegExp(r'[A-Za-z0-9_-]');

/// The first word of the value at [i] of [s]: its Scheme (`#…`, `$…`) whole, a string, or what
/// runs up to a blank, a brace, a comment, a string or Scheme (`\name`, `{`, `3`); null: a word
/// of more than 256 characters.
String? _first(String s, int i) {
  if (i >= s.length) return '';
  if (s[i] == '#' || s[i] == r'$') return s.substring(i, _end(s, i));
  var end = i + 1;
  if (s[i] == '"') {
    while (end < s.length && s[end] != '"') {
      end += s[end] == r'\' ? 2 : 1;
    }
    return s.substring(i, (end + 1).clamp(i, s.length));
  }
  while (end < s.length && end - i <= 256 && !' \t\r\n\f{}<>"#\$%'.contains(s[end])) {
    end++;
  }
  return end - i > 256 ? null : s.substring(i, end);
}

final _include = RegExp(r'\\include(?![A-Za-z]|[-_][A-Za-z])');

/// Each `\include` of [gaps]' text, wherever it is ([at]), with what LilyPond's lexer reads for its
/// file ([_Gaps.including]): `"name"` its file ([name]; [end] past it); `\name`, `#…` or `$…` one named
/// by a variable or by Scheme ([name] null, [end] there); or the text's end, as the file including
/// this one then names it with what follows ([name] null, [end] the text's length). A string never
/// ended takes the rest of the text, which then includes nothing.
Iterable<({String? name, int at, int end})> _includes(_Gaps gaps) sync* {
  final s = gaps.s, files = <int, ({String name, int end})?>{};
  for (final m in _include.allMatches(s)) {
    final i = gaps.including(m.end);
    if (i >= s.length) {
      yield (name: null, at: m.start, end: s.length);
    } else if (s[i] == '"') {
      // read once, however many are skipped to it
      final file = files.putIfAbsent(i, () => switch (s.indexOf('"', i + 1)) { < 0 => null, final end => (name: s.substring(i + 1, end), end: end + 1) });
      if (file != null) yield (name: file.name, at: m.start, end: file.end);
    } else {
      yield (name: null, at: m.start, end: i);
    }
  }
}

/// What LilyPond's lexer reads at a `\` and gives its parser nothing of ([_Gaps.skip]), with the
/// blanks after it.
final _drop = RegExp(r'\\(version|sourcefilename|sourcefileline|maininput)(?!' + _wordGoesOn + r')[ \t\r\n\f]*');

/// One of [_drop]'s at a text's end before what it reads after it, which it then reads from what
/// follows in the file including that one.
final _unended = RegExp(r'\\(version|sourcefilename|sourcefileline)(?!' + _wordGoesOn + r')[ \t\r\n\f]*$');

final _lineNumber = RegExp(r'-?[0-9]+');

/// [s] as LilyPond's lexer reads past what gives its parser nothing ([skip]): blanks, a byte order
/// mark, comments (`% …`, `%{ … %}`), `\version` and `\sourcefilename` with their string,
/// `\sourcefileline` with its number, and `\maininput` (which it says and drops in a score); and as
/// it reads for the file an `\include` names ([including]). From any place where the next word
/// starts, in a time that grows with [s] alone however many words lie in a comment and skip it
/// again, where each comment ends found once, as is where a skip from each place it passed ends.
class _Gaps {
  _Gaps(this.s)
      : _close = Int32List(s.length + 1),
        _line = Int32List(s.length + 1),
        _to = Int32List(s.length + 1),
        _into = Int32List(s.length + 1) {
    var close = s.length, line = s.length;
    _close[s.length] = _line[s.length] = s.length;
    for (var i = s.length - 1; i >= 0; i--) {
      final c = s.codeUnitAt(i);
      if (c == 0x25 && i + 1 < s.length && s.codeUnitAt(i + 1) == 0x7D) close = i + 2;
      if (c == 0x0A || c == 0x0D) line = i;
      _close[i] = close;
      _line[i] = line;
    }
  }

  final String s;

  /// From each place: past the first `%}` from it; the first line's end from it (`\n`, or a
  /// carriage return alone, which ends a `%` comment to LilyPond too); where a skip from it ends,
  /// and where reading for an `\include`'s file from it does, plus one (0: not yet known).
  final Int32List _close, _line, _to, _into;

  /// Each `\include` of [s] ([_includes]).
  late final includes = _includes(this).toList();

  /// Each name [s] gives a value, and each `=` giving one in another file ([_given]).
  late final given = _given(this).toList();

  /// Each of [_reaching]'s words in [s] ([_reached]).
  late final reached = _reached(this).toList();

  int skip(int i) {
    final passed = <int>[];
    while (i < s.length) {
      if (_to[i] > 0) {
        i = _to[i] - 1;
        break;
      }
      passed.add(i);
      final c = s.codeUnitAt(i);
      if (c == 0x25) {
        i = _comment(i);
      } else if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C || c == 0xFEFF) {
        i++; // a byte order mark, which LilyPond drops wherever a word may start (and says so)
      } else if (c == 0x5C) {
        final end = _dropped(i);
        if (end == null) break;
        i = end;
      } else {
        break;
      }
    }
    for (final p in passed) {
      _to[p] = i + 1;
    }
    return i;
  }

  /// Past the comment at [i]'s `%`.
  int _comment(int i) => i + 1 < s.length && s.codeUnitAt(i + 1) == 0x7B ? _close[i + 2] : _line[i];

  /// Where what starts at [i]'s `\` ends as LilyPond reads it, when it gives its parser nothing
  /// ([_drop]): with the string `\version` and `\sourcefilename` read after them (to the text's
  /// end, with no `"` to end it), the number `\sourcefileline` does; for what isn't there, one
  /// character, which LilyPond takes, says so and reads on (of one not ASCII its first byte, the
  /// rest then a word); at the text's end, what the file including this one goes on with
  /// ([_unended]). Null: none of them.
  int? _dropped(int i) {
    final m = _drop.matchAsPrefix(s, i);
    if (m == null) return null;
    if (m[1] == 'maininput') return i + 10;
    final at = m.end;
    if (at >= s.length) return at;
    if (m[1] == 'sourcefileline') {
      if (_lineNumber.matchAsPrefix(s, at) case final n?) return n.end;
    } else if (s.codeUnitAt(at) == 0x22) {
      final close = s.indexOf('"', at + 1);
      return close < 0 ? s.length : close + 1;
    }
    return s.codeUnitAt(at) < 0x80 ? at + 1 : at;
  }

  /// From [i] on, as LilyPond's lexer reads for the file an `\include` names: past blanks, comments
  /// and any character it can't read there, which it says and reads on past (`\include x "a.ly"`
  /// includes a.ly), to a string, a `\`, `#` or `$`, or the text's end.
  int including(int i) {
    final passed = <int>[];
    while (i < s.length) {
      if (_into[i] > 0) {
        i = _into[i] - 1;
        break;
      }
      passed.add(i);
      final c = s.codeUnitAt(i);
      if (c == 0x25) {
        i = _comment(i);
      } else if (c == 0x22 || c == 0x5C || c == 0x23 || c == 0x24) {
        break;
      } else {
        i++; // a blank, or a character LilyPond can't read here
      }
    }
    for (final p in passed) {
      _into[p] = i + 1;
    }
    return i;
  }
}

/// Whether every file of [texts] contains ONLY Scheme, includes, and commands that
/// [curaLilyPondGuard] allows Cura to add from scratch: no arbitrary user Scheme, no external
/// file access (`\epsfile`, `\image`, `\verbatim-file`, `\postscript`, `\bookOutputName`…),
/// and no `\include` outside [texts]. When true, LilyPond can be safely invoked to verify edits.
bool curaLilyPondIsSafe(Map<String, String> texts) {
  final files = texts.keys.toSet();
  // Each file is checked individually; passing `others` would re-check every other file N times (O(N^2)).
  for (final MapEntry(key: path, value: text) in texts.entries) {
    if (curaLilyPondGuard('', text, path: path, files: files) != null) return false;
  }
  return true;
}

/// Why [after] can't take [before]'s place in [path] as Cura wrote it; null: it can. [files]: the
/// score's files by their path under its root; [others]: the rest of them as they are.
///
/// LilyPond reads `#` and `$` as Scheme in places a reader of its modes would miss (in `#{ #}`
/// even inside comments, and a `%` in a lyric is no comment), so each one in the text is read as
/// Scheme wherever it is, as Guile reads it: what Cura adds there is only plain values and
/// [curaScheme]'s words, token for token; what was there (the user's, whatever it is) may stay,
/// move, or go, but what LilyPond ran none of (in a comment, a string or other Scheme) stays so: of
/// each, it may run no more than it surely did ([_Run]). Of the rest Cura adds: an `\include` only of
/// [files], nothing of [_reaching] (nor another file for one of the user's), no value for a word of
/// [curaScheme] that its Scheme could call ([_given]); of the user's, as of Scheme, none more where
/// LilyPond reads them than it surely did. And nothing at all while a file includes one, or names what one of
/// [_reaching] reaches, by a variable, by Scheme or by another file, which any string could point
/// elsewhere; nor while a value is given across files (an `=` first in a file or after an
/// `\include`, a value at a file's end or in an `\include`: LilyPond reads an included file's
/// words in its place), or a file ends before what `\include` or one of [_drop]'s words reads
/// after it. Each of those says where, in the file of [path] or of [others] (by their paths).
String? curaLilyPondGuard(String before, String after, {required String path, required Set<String> files, Map<String, String> others = const {}}) {
  // Each text's comments and blanks found once, for all that reads past them.
  final gaps = <String, _Gaps>{};
  _Gaps of(String text) => gaps.putIfAbsent(text, () => _Gaps(text));
  for (final (file, text) in [(path, before), (path, after), for (final MapEntry(:key, :value) in others.entries) (key, value)]) {
    String where(int at) => '$file line ${'\n'.allMatches(text.substring(0, at)).length + 1}';
    final includes = of(text).includes;
    if (includes.where((i) => i.name == null && i.end < text.length).firstOrNull case final i?) {
      return '$path: the score includes a file by a variable or by Scheme (${where(i.at)}; one in a comment counts too), which any '
          'change could point elsewhere, so changing it is the user’s';
    }
    if (of(text).reached.where((r) => r.named).firstOrNull case final r?) {
      return '$path: the score names the file ${r.shown} reaches by a variable, by Scheme or by another file (${where(r.at)}; one in a '
          'comment counts too), which any change could point elsewhere, so changing it is the user’s';
    }
    final unended = switch (includes.where((i) => i.name == null).firstOrNull) {
      final i? => (word: 'include', at: i.at),
      null => switch (_unended.firstMatch(text)) { final m? => (word: m[1]!, at: m.start), null => null },
    };
    if (unended case (:final word, :final at)?) {
      return '$path: the score has a file ending before what \\$word reads after it (${where(at)}), which it then reads from the '
          'file including that one, so changing it is the user’s';
    }
    if (of(text).given.where((g) => g.elsewhere || g.name.isEmpty && g.calls).firstOrNull case final g?) {
      return g.name.isEmpty
          ? '$path: the score has an = first in a file or after an \\include (${where(g.at)}), which gives a name in another file a '
              'value, so changing it is the user’s'
          : '$path: the score gives "${g.name}" a value from another file (${where(g.at)}), which any change could make one the '
              'Scheme you add calls, so changing it is the user’s';
    }
  }
  // How much of the Scheme is read, at most, each # and $ read to where its datum ends: Scheme in
  // Scheme is read again for each # in it, so a score nested past any real one's depth is the user's.
  var left = 16 * (before.length + after.length) + (1 << 20);
  final deep = '$path: the score’s Scheme is too long or nested too deep to check, so changing it is the user’s';
  final was = <String, int>{}, wasAt = <(String, int)>[], kept = <(String, int)>[];
  for (final at in _sigils(before)) {
    final end = _end(before, at);
    if ((left -= end - at) < 0) return deep;
    final text = before.substring(at, end);
    was[text] = (was[text] ?? 0) + 1;
    wasAt.add((text, at));
  }
  final bad = <String>{};
  var refused = 0;
  for (final at in _sigils(after)) {
    final strict = _Strict(after, at);
    if ((left -= strict.i - at) < 0) return deep;
    final word = strict.bad;
    if (word == null) continue;
    final end = _end(after, at);
    if ((left -= end - at) < 0) return deep;
    final text = after.substring(at, end);
    final n = was[text] ?? 0;
    if (n > 0) {
      was[text] = n - 1;
      kept.add((text, at));
    } else {
      bad.add(word);
      if (++refused == 6) break; // enough to say; each more could be read to the text's end
    }
  }
  if (bad.isNotEmpty) {
    final listed = [for (final w in bad.take(6)) '"$w"'].join(', ');
    return '$path: the Scheme you add may use only plain values and the words docs/scheme lists, not $listed (a # or \$ '
        'anywhere, even in a string or a comment, is read as Scheme)';
  }
  // What of the user's LilyPond runs none of (in a comment, a string or other Scheme) stays so: of each of it kept,
  // LilyPond may run no more now than it surely did ([_Run]).
  final ran = _Run(of(before)), runs = _Run(of(after));
  String line(String text, int at) => '$path line ${'\n'.allMatches(text.substring(0, at)).length + 1}';
  String? broughtOut<K>(List<(K, int)> was, List<(K, int)> kept, String Function(K) shown, {required bool scheme}) {
    final surely = <K, int>{}, unsure = <K>{}, may = <K, List<int>>{};
    for (final (key, at) in was) {
      if (scheme ? ran.runs(at) : ran.reads(at)) surely[key] = (surely[key] ?? 0) + 1;
      if (at >= ran.known) unsure.add(key);
    }
    for (final (key, at) in kept) {
      if (scheme ? runs.mayRun(at) : runs.mayRead(at)) (may[key] ??= []).add(at);
    }
    for (final MapEntry(:key, value: at) in may.entries) {
      if (at.length <= (surely[key] ?? 0)) continue;
      final where = at.last >= runs.known ? line(after, runs.known) : unsure.contains(key) ? line(before, ran.known) : null;
      return where == null
          ? '$path: the score has ${shown(key)} only where LilyPond runs none of it (in a comment, a string or other Scheme), so '
              'bringing it out (${line(after, at.last)}) is the user’s'
          : '$path: the score has text LilyPond reads one way in notes and another in lyrics or markup ($where), which leaves '
              'unknown whether it runs ${shown(key)} after it, so changing it is the user’s';
    }
    return null;
  }
  if (broughtOut(wasAt, kept, (text) => '"${text.length > 24 ? '${CuraTools.clip(text, 24)}…' : text}"', scheme: true) case final refused?) {
    return refused;
  }
  final reached = <(String, String), int>{}, reachedAt = [for (final r in of(before).reached) (r.key, r.at)], reaching = <((String, String), int)>[];
  for (final (key, _) in reachedAt) {
    reached[key] = (reached[key] ?? 0) + 1;
  }
  for (final r in of(after).reached) {
    final n = reached[r.key] ?? 0;
    if (n == 0) return '$path: ${r.shown} reaches outside the score (one in a comment counts too), so it is the user’s to add or point elsewhere';
    reached[r.key] = n - 1;
    reaching.add((r.key, r.at));
  }
  if (broughtOut(reachedAt, reaching, (key) => _reaching[key.$1]!.shown, scheme: false) case final refused?) return refused;
  final given = <(String, String), int>{}, givenAt = [for (final g in of(before).given) (g.given, g.at)], giving = <((String, String), int)>[];
  for (final (key, _) in givenAt) {
    given[key] = (given[key] ?? 0) + 1;
  }
  for (final g in of(after).given) {
    final n = given[g.given] ?? 0;
    if (n > 0) {
      given[g.given] = n - 1;
      if (g.calls) giving.add((g.given, g.at));
    } else if (g.calls) {
      return '$path: "${g.name} =" gives a word the Scheme you add may use a value of its own: name it otherwise';
    }
  }
  if (broughtOut(givenAt, giving, (key) => '"${key.$1} ="', scheme: false) case final refused?) return refused;
  final wasIncluded = <String, int>{}, includedAt = [for (final i in of(before).includes) (i.name!, i.at)], including = <(String, int)>[];
  for (final (name, _) in includedAt) {
    wasIncluded[name] = (wasIncluded[name] ?? 0) + 1;
  }
  final folder = path.contains('/') ? path.substring(0, path.lastIndexOf('/') + 1) : '';
  for (final (name: i!, :at, end: _) in of(after).includes) {
    final own = !i.startsWith('/') && !i.contains('..') && !i.contains(r'\') && (files.contains(i) || files.contains('$folder$i'));
    if (own) continue;
    final n = wasIncluded[i] ?? 0;
    if (n == 0) return '$path: \\include "$i" names none of the score’s files (${files.join(', ')})';
    wasIncluded[i] = n - 1;
    including.add((i, at));
  }
  return broughtOut(includedAt, including, (name) => '\\include "$name"', scheme: false);
}

/// Whether the value at [i] of [s] could be what a name holds that Cura's Scheme calls: a `\name`
/// (any of Guile's by its name), or Scheme not Cura's to add; not music, a string or a number.
bool _naming(String s, int i) =>
    i < s.length && (s[i] == r'\' || (s[i] == '#' || s[i] == r'$') && _Strict(s, i).bad != null);

/// Where each `#` and `$` of [s] is.
Iterable<int> _sigils(String s) sync* {
  for (var i = 0; i < s.length; i++) {
    if (s[i] == '#' || s[i] == r'$') yield i;
  }
}

/// Where the Scheme after [s]'s `#` or `$` at [at] ends, as Guile reads it (or further).
int _end(String s, int at) {
  final r = _Reader(s)..i = at + 1;
  if (r.i < s.length && s[r.i] == '@') r.i++; // $@ splices a list
  r._datum();
  return r.i.clamp(at + 1, s.length);
}

/// What of [gaps]' text LilyPond runs, as its lexer reads it in any mode (notes, lyrics, markup):
/// each `#` and `$` it reads as Scheme of the text's own ([runs]: not one in a comment, a string or
/// other Scheme), and each word it reads ([reads]: not one in a comment or a string, nor in Scheme's
/// own), as far as [known]. Past [known] the modes read the text otherwise, so what is there may run
/// or not: a `%` that is a comment in notes but part of a word in lyrics and markup (`la%`, and a
/// `\%`, a word in notes) with a string, Scheme, a `\` or a `%{` after it on its line, or a `%{`
/// itself; a `\#` or `\$` (Scheme in markup only); what isn't the string or number `\version`,
/// `\sourcefilename`, `\sourcefileline` and `\include` read (a character LilyPond takes and says
/// so, but not in markup), or a `\` in the file `\include` names, which ends it only there.
class _Run {
  _Run(_Gaps gaps)
      : s = gaps.s,
        known = gaps.s.length {
    var i = 0, bound = true; // whether a % at i is a comment in every mode
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (_white(c) || c == 0x7B || c == 0x7D) {
        i++;
        bound = true;
      } else if (c == 0x25) {
        if (!bound && !_clean(i)) {
          known = i;
          return;
        }
        i = _note(i, gaps._comment(i));
        bound = true;
      } else if (c == 0x22) {
        _strings.add(i);
        i = _note(i, _stringEnd(i));
        bound = true;
      } else if (c == 0x23 || c == 0x24) {
        _sigils.add(i);
        final r = _Reader(s, dead: _dead)..i = i + 1;
        if (r.i < s.length && s.codeUnitAt(r.i) == 0x40) r.i++; // $@ splices a list
        r._datum();
        i = math.max(r.i, i + 1);
        bound = true;
      } else if (c != 0x5C) {
        i++;
        bound = false;
      } else if (i + 1 == s.length) {
        i++;
      } else if (s.codeUnitAt(i + 1) case final d when !_letter(d)) {
        if (d == 0x23 || d == 0x24 || d == 0x25 && !_clean(i + 1)) {
          known = i;
          return;
        }
        if (d == 0x22) {
          i = _note(i, _stringEnd(i + 1)); // \"…": a word in quotes
        } else if (d == 0x25) {
          i = _note(i, gaps._line[i]);
        } else {
          // \\, or \ and a character: a word of its own but in markup, where the \ is none and the character
          // starts the next (in markup and elsewhere, what follows \\)
          i += 2;
        }
        bound = d == 0x22 || d == 0x25 || d == 0x5C || _white(d) || d == 0x7B || d == 0x7D;
      } else {
        final end = _wordEnd(s, i + 1), word = s.substring(i + 1, end);
        i = end;
        bound = true;
        if (word == 'include' || word == 'version' || word == 'sourcefilename' || word == 'sourcefileline') {
          // what LilyPond reads after it: past blanks (and comments, after \include only), the file's name or its
          // version, to the next " whatever is before it; the line's number
          while (i < s.length && (_white(s.codeUnitAt(i)) || word == 'include' && s.codeUnitAt(i) == 0x25)) {
            i = s.codeUnitAt(i) == 0x25 ? _note(i, gaps._comment(i)) : i + 1;
          }
          if (i == s.length) break;
          final d = s.codeUnitAt(i);
          if (word == 'sourcefileline') {
            if (_lineNumber.matchAsPrefix(s, i) case final m?) {
              i = m.end;
              bound = false; // a word in markup, a % after it part of it
              continue;
            }
          } else if (d == 0x22) {
            final close = s.indexOf('"', i + 1), end = close < 0 ? s.length : close + 1;
            if (!s.substring(i, end).contains(r'\')) {
              i = _note(i, end);
              continue;
            }
          } else if (word == 'include' && (d == 0x5C || d == 0x23 || d == 0x24)) {
            continue; // a file named by a variable or by Scheme, which the guard refuses
          }
          known = i;
          return;
        }
      }
    }
  }

  final String s;

  /// How far the text reads the same in every mode.
  int known;

  /// Where each `#` and `$` of the text's own Scheme is, and each string; where nothing is read that runs, in
  /// order and apart ([_deadSpan]).
  final _sigils = <int>{}, _strings = <int>{};
  final _dead = <(int, int)>[];

  static bool _white(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C;

  /// A letter to LilyPond's lexer: ASCII's, and every byte of a character that isn't ASCII.
  static bool _letter(int c) => c >= 0x41 && c <= 0x5A || c >= 0x61 && c <= 0x7A || c >= 0x80;

  int _note(int from, int to) {
    _deadSpan(_dead, from, to);
    return to;
  }

  /// Past the string whose `"` is at [i] (to the text's end if it never ends).
  int _stringEnd(int i) {
    for (i++; i < s.length && s.codeUnitAt(i) != 0x22; i++) {
      if (s.codeUnitAt(i) == 0x5C) i++;
    }
    return math.min(i + 1, s.length);
  }

  /// Whether the `%` at [p], a comment in notes but maybe part of a word in lyrics and markup, leaves
  /// the text read alike either way: not a `%{`, with no string, Scheme, `\` or `%{` after it on its
  /// line before a `%` after a blank or a brace, which is a comment either way.
  bool _clean(int p) {
    if (p + 1 < s.length && s.codeUnitAt(p + 1) == 0x7B) return false;
    for (var k = p + 1; k < s.length; k++) {
      switch (s.codeUnitAt(k)) {
        case 0x0A || 0x0D:
          return true;
        case 0x22 || 0x5C || 0x23 || 0x24:
          return false;
        case 0x25:
          if (k + 1 < s.length && s.codeUnitAt(k + 1) == 0x7B) return false;
          final b = s.codeUnitAt(k - 1);
          if (b == 0x20 || b == 0x09 || b == 0x0C || b == 0x7B || b == 0x7D) return true;
      }
    }
    return true;
  }

  bool _inDead(int at) {
    var lo = 0, hi = _dead.length; // spans starting at or before at
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_dead[mid].$1 <= at) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo > 0 && at < _dead[lo - 1].$2;
  }

  /// Whether LilyPond surely runs the Scheme at [at]'s `#` or `$`, and whether it may.
  bool runs(int at) => at < known && _sigils.contains(at);
  bool mayRun(int at) => at >= known || _sigils.contains(at);

  /// Whether LilyPond surely reads the word at [at] (a string's `"` as the word it may be), and
  /// whether it may.
  bool reads(int at) => at < known && (_strings.contains(at) || !_inDead(at));
  bool mayRead(int at) => at >= known || _strings.contains(at) || !_inDead(at);
}

/// Notes [from]…[to] in [dead], kept in order and apart: a span holding those noted last (a datum
/// left out, with its strings) takes their place.
void _deadSpan(List<(int, int)> dead, int from, int to) {
  while (dead.isNotEmpty && dead.last.$1 >= from) {
    dead.removeLast();
  }
  if (to > from) dead.add((from, to));
}

/// What in the Scheme after [s]'s `#` or `$` at [at] isn't Cura's to add ([bad]; null: none),
/// read token for token as Guile reads it, so what it takes Guile takes the same: lists, `'` at a
/// token's start, strings, and words up to Guile's delimiters, each a number, `#t`, `#f`, a word of
/// [curaScheme] or a grob callback (quoted: any plain word); `t` or `f` only as all that is read.
class _Strict {
  _Strict(this.s, this.at) : i = at + 1 {
    bad = _datum(quoted: false);
  }
  final String s;
  final int at;
  int i;
  late final String? bad;

  static const _blank = ' \t\r\n', _delimiters = ' \t\r\n()[]";';

  /// How deep lists and quotes go, and how long a word is, at most: past them nothing is Cura's.
  static const _deepest = 256, _longest = 256;
  var _depth = 0;
  static final _plain = RegExp(r'^[A-Za-z0-9_:?!<>=*/+.-]+$');
  static const _truth = {'#t', '#f', '#true', '#false'};

  /// What the second `#` of `##t` (or the `#` of `#t` in a list) reads: taken only as all it reads,
  /// never called; and never given a value ([_given]).
  static const _bare = {'t', 'f', 'true', 'false'};

  /// What LilyPond evaluates an argument of when it is a pair (paper.scm's lookup-paper-name), so
  /// only a size's name and a quoted word are theirs ([_paperArgument]).
  static const _paperSize = {'set-paper-size', 'set-default-paper-size'};

  /// An argument of [_paperSize]'s: a string or a quoted word (`'landscape`); else what it is, cut.
  String? _paperArgument() {
    final from = i;
    if (s[i] == '"') return _datum(quoted: false);
    if (s[i] == "'" && i + 1 < s.length && !_delimiters.contains(s[i + 1]) && s[i + 1] != "'") {
      i++;
      return _datum(quoted: true);
    }
    final end = _end(s, from - 1);
    return end - from > 24 ? '${CuraTools.clip(s.substring(from, end), 24)}…' : s.substring(from, end);
  }

  String? _datum({required bool quoted}) {
    if (_depth == _deepest) return i < s.length ? s[i] : s[at];
    _depth++;
    try {
      return _read(quoted: quoted);
    } finally {
      _depth--;
    }
  }

  String? _read({required bool quoted}) {
    if (i >= s.length) return s[at];
    final c = s[i];
    if (c == '(') {
      i++;
      String? head;
      while (true) {
        while (i < s.length && _blank.contains(s[i])) {
          i++;
        }
        if (i >= s.length) return '(';
        if (s[i] == ')') break;
        final from = i;
        if (!quoted && _paperSize.contains(head)) {
          if (_paperArgument() case final bad?) return '$head $bad';
        } else if (_datum(quoted: quoted) case final bad?) {
          return bad;
        }
        head ??= i - from <= _longest ? s.substring(from, i) : '';
      }
      i++;
      return null;
    }
    if (c == "'") {
      i++;
      return _datum(quoted: true);
    }
    if (c == '"') {
      i++;
      while (i < s.length && s[i] != '"') {
        i += s[i] == r'\' ? 2 : 1;
      }
      if (i >= s.length) return '"';
      i++;
      return null;
    }
    final from = i;
    while (i < s.length && i - from <= _longest && !_delimiters.contains(s[i])) {
      i++;
    }
    if (i - from > _longest) return '${CuraTools.clip(s.substring(from, i), 24)}…';
    final word = s.substring(from, i);
    if (word.isEmpty) return from == at + 1 ? s[at] : c;
    if (_number.hasMatch(word) || _truth.contains(word) || from == at + 1 && _bare.contains(word)) return null;
    if (quoted ? _plain.hasMatch(word) : curaScheme.contains(word) || _callback.hasMatch(word)) return null;
    return word;
  }
}

/// What is wrong with [text]'s shape, before LilyPond says more as it engraves: a brace or `<<`
/// not closed or closed twice, a string or a comment not ended; each with its line (from 1).
List<({int line, String message})> curaLilyPondShape(String text) {
  final r = _Reader(text)..read();
  return r.shape;
}

/// The docs Cura reads of a LilyPond score: what Curator reads of it, its settings ([settings], as
/// `curator.ly` is), the Scheme it may add, and LilyPond's words as the editor offers them.
List<({String topic, String text})> curaLilyPondDocs(String settings) => [
      (
        topic: 'curator',
        text: '# What Curator reads of a score\n\n'
            'Curator engraves the score with LilyPond, with its own settings (docs/settings) included first: the whole piece '
            'set on one endless line, no titles, headers or footers on a page, every graphical object tagged with what made it. '
            'It reads from that its contexts, bars, notes, clefs, keys, times, tempo and rehearsal marks, and draws and plays '
            'it as its own. So a score is written as music for one long line: page breaks, page layout and titles change '
            'nothing Curator shows, while staves, voices, lyrics, notes and marks are what it reads.\n\n'
            'When the user enables Cura auto-check on a safe score (no custom Scheme outside docs/scheme), '
            'you may run Engrave to verify your changes and read compiler problems directly; otherwise only the user '
            'engraves (Engrave, ⌘R, or Done), and problems show what LilyPond said when they last did (marked stale '
            'when files changed since). A score whose errors keep LilyPond from engraving can’t be taken: Done '
            'shows the errors instead.\n',
      ),
      (topic: 'settings', text: '# curator.ly, included before the score\n\n```lilypond\n${settings.trimRight()}\n```\n'),
      (
        topic: 'scheme',
        text: '# The Scheme you may add\n\n'
            'LilyPond runs a score’s Scheme as it engraves, with nothing to keep it from the computer, so what you add after # '
            'or \$ may use only plain values (numbers, strings, #t, #f, what is quoted: \'up, \'(1 . 2)), grob callbacks '
            '(ly:<name>::<name>) and these words:\n\n'
            '${curaScheme.join(' ')}\n\n'
            'set-paper-size and set-default-paper-size take a size’s name and \'landscape only ("a4", not a pair). Every # '
            'and \$ you add is read so, even in a string or a comment: write ♯ or \\sharp in text. No define, lambda, let, ` '
            'or ,; no markup in Scheme (write \\markup) and no variable of the score’s (write \\name); nothing that reads or '
            'writes files, runs programs or loads code; none of these words, a callback, t, f, true or false given a value '
            '(list = …). The user’s own text, its Scheme with it, may stay where it is, move, or go, but what of it LilyPond runs '
            'none of (in a comment, a string or other Scheme) stays so. \\include names only the '
            'score’s own files; \\epsfile, \\image, \\verbatim-file, \\postscript, \\bookOutputName, \\bookOutputSuffix, '
            'output-filename and output-suffix are the user’s to add or point elsewhere. A score that includes a file, or names '
            'the file one of these reaches, by a variable, by Scheme or from another file is the user’s to change; so is one that '
            'gives a value across files (an = first in a file or after an \\include, a value at a file’s end or in an '
            '\\include), or has a file ending before what \\include, \\version, \\sourcefilename or \\sourcefileline reads after '
            'it.\n',
      ),
      for (final (name, words) in [
        ('commands', LilyPondPrompts.commands),
        ('contexts', LilyPondPrompts.contexts),
        ('clefs', LilyPondPrompts.clefs),
        ('repeats', LilyPondPrompts.repeats),
        ('barlines', LilyPondPrompts.barlines),
        ('languages', LilyPondPrompts.languages),
        ('grobs', LilyPondPrompts.grobs),
        ('grob-properties', LilyPondPrompts.grobProperties),
        ('context-properties', LilyPondPrompts.contextProperties),
      ])
        (topic: 'words/$name', text: '# LilyPond’s $name, the most used first\n\n${words.join(' ')}\n'),
    ];

/// Reads a score's text as LilyPond does as far as its shape goes (its comments, strings, braces
/// and `<<`), its Scheme as Guile does: where a datum ends ([_datum]).
class _Reader {
  _Reader(this.s, {this.dead});
  final String s;
  var i = 0;

  /// Where to note what of the Scheme read runs nothing ([_deadSpan]): its strings and comments, and
  /// those of the LilyPond in it.
  final List<(int, int)>? dead;

  void _note(int from) {
    if (dead case final dead?) _deadSpan(dead, from, i);
  }
  final shape = <({int line, String message})>[];

  /// Where each line after the first starts.
  late final _starts = [for (var k = 0; k < s.length; k++) if (s.codeUnitAt(k) == 0x0A) k + 1];

  int _line(int at) {
    var lo = 0, hi = _starts.length; // lines starting at or before at
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_starts[mid] <= at) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo + 1;
  }

  void read() {
    final open = <(String, int)>[];
    while (i < s.length) {
      final c = s[i];
      if (s.startsWith('%{', i)) {
        final close = s.indexOf('%}', i + 2);
        if (close < 0) shape.add((line: _line(i), message: '%{ is never closed'));
        i = close < 0 ? s.length : close + 2;
      } else if (c == '%') {
        while (i < s.length && s[i] != '\n' && s[i] != '\r') {
          i++;
        }
      } else if (c == '"') {
        _string();
      } else if (c == '#' || c == r'$') {
        i++;
        if (i < s.length && s[i] == '@') i++;
        _datum();
      } else if (c == r'\') {
        i += 2;
      } else if (c == '{' || s.startsWith('<<', i)) {
        open.add((c == '{' ? '{' : '<<', i));
        i += c == '{' ? 1 : 2;
      } else if (c == '}' || s.startsWith('>>', i)) {
        final closing = c == '}' ? '{' : '<<';
        if (open.isEmpty) {
          shape.add((line: _line(i), message: '${c == '}' ? '}' : '>>'} closes nothing'));
        } else if (open.last.$1 != closing) {
          shape.add((line: _line(i), message: '${c == '}' ? '}' : '>>'} closes the ${open.last.$1} of line ${_line(open.last.$2)}'));
          open.removeLast();
        } else {
          open.removeLast();
        }
        i += c == '}' ? 1 : 2;
      } else {
        i++;
      }
    }
    for (final (what, at) in open) {
      shape.add((line: _line(at), message: '$what is never closed'));
    }
  }

  void _string() {
    final from = i;
    i++;
    while (i < s.length && s[i] != '"') {
      i += s[i] == r'\' ? 2 : 1;
    }
    if (i >= s.length) shape.add((line: _line(from), message: 'a string is never ended'));
    i = i >= s.length ? s.length : i + 1;
    _note(from);
  }

  /// Guile's: `'`, `` ` `` and `,` start a datum but end none.
  static const _delimiters = ' \t\r\n\f()[]";';

  void _word() {
    while (i < s.length && !_delimiters.contains(s[i])) {
      i++;
    }
  }

  void _space() {
    while (i < s.length) {
      final from = i;
      if (' \t\r\n\f'.contains(s[i])) {
        i++;
        continue;
      } else if (s[i] == ';') {
        final nl = s.indexOf('\n', i);
        i = nl < 0 ? s.length : nl;
      } else if (s.startsWith('#|', i)) {
        // nested, as Guile has them
        var depth = 0;
        while (i < s.length) {
          if (s.startsWith('#|', i)) {
            depth++;
            i += 2;
          } else if (s.startsWith('|#', i)) {
            i += 2;
            if (--depth == 0) break;
          } else {
            i++;
          }
        }
      } else if (s.startsWith('#!', i)) {
        final close = s.indexOf('!#', i + 2);
        i = close < 0 ? s.length : close + 2;
      } else if (s.startsWith('#;', i)) {
        i += 2;
        _datum(); // a datum left out
      } else {
        return;
      }
      _note(from);
    }
  }

  /// How deep a datum goes at most; one deeper is taken to the text's end (never less).
  static const _deepest = 1000;
  var _depth = 0;

  /// One Scheme datum, as Guile's reader takes it (never less).
  void _datum() {
    if (_depth == _deepest) {
      i = s.length;
      return;
    }
    _depth++;
    try {
      _read();
    } finally {
      _depth--;
    }
  }

  void _read() {
    _space();
    if (i >= s.length) return;
    final c = s[i];
    if (c == '(' || c == '[') {
      i++;
      while (true) {
        _space();
        if (i >= s.length) return shape.add((line: _line(i - 1), message: 'a Scheme ( is never closed'));
        if (s[i] == ')' || s[i] == ']') break;
        _datum();
      }
      i++;
    } else if (c == ')' || c == ']') {
      i++; // one too many: LilyPond says so
    } else if (c == "'" || c == '`' || c == ',') {
      i += s.startsWith(',@', i) ? 2 : 1;
      _datum();
    } else if (c == '"') {
      _string();
    } else if (c == '#' && i + 1 < s.length) {
      final d = s[i + 1];
      if (d == '{') {
        i += 2;
        _embedded();
      } else if (d == '(' || d == '[') {
        i++;
        _datum(); // a vector
      } else if (d == r'\') {
        i += 3; // a character, #\( one too
        _word();
      } else if ("'`,".contains(d)) {
        i += s.startsWith('#,@', i) ? 3 : 2;
        _datum();
      } else {
        _word(); // #t, #:keyword, #x1F; #u8(…) with its list
        if (i < s.length && (s[i] == '(' || s[i] == '[')) _datum();
      }
    } else {
      _word();
    }
  }

  /// LilyPond inside Scheme, after `#{`, to its `#}` as LilyPond's own reader finds it
  /// (read-lily-expression): every `#` and `$` Scheme, strings, comments, a `%{` ending at the
  /// first `%` and the character after it.
  void _embedded() {
    final from = i - 2;
    while (i < s.length) {
      final at = i, c = s[i++];
      if (c == '#' && i < s.length && s[i] == '}') {
        i++;
        return;
      }
      if (c == '#' || c == r'$') {
        if (i < s.length && s[i] == '@') i++;
        _datum();
      } else if (c == '"') {
        while (i < s.length) {
          final d = s[i++];
          if (d == '"') break;
          if (d == r'\') i++;
        }
        i = math.min(i, s.length);
        _note(at);
      } else if (c == '%' && i < s.length) {
        final d = s[i++];
        if (d == '{') {
          while (i < s.length && s[i++] != '%') {}
          i++;
        } else if (d != '\n') {
          while (i < s.length && s[i++] != '\n') {}
        }
        i = math.min(i, s.length);
        _note(at);
      }
    }
    i = s.length;
    shape.add((line: _line(from), message: '#{ is never closed'));
  }
}
