// What Cura may add to a LilyPond score, which LilyPond engraves as the user chooses Engrave: its
// Scheme runs as it does, with nothing to stop it, so what Cura adds of it is only plain values
// and the words curaScheme lists (curaLilyPondGuard); and the docs Cura reads of it.

import 'lilypond_language.dart';

/// The Scheme words Cura may add to a score (after `#` or `$`): values and functions that only
/// make one. Also: numbers, strings, `#t` and `#f`, what is quoted (`'up`, `'(1 . 2)`), the
/// variables the score defines, `make-<name>-markup` and grob callbacks (`ly:<name>::<name>`).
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
  // moments, durations, pitches, markup
  'ly:make-moment', 'make-moment', 'ly:make-duration', 'ly:make-pitch', 'markup', 'empty-stencil', 'point-stencil',
  // numbers, strings, lists
  '+', '-', '*', '/', 'min', 'max', 'abs', 'round', 'expt', 'exact->inexact', 'inexact->exact', 'quote', 'cons', 'list',
  'vector', 'string-append', 'number->string', 'symbol->string', 'string->symbol', '.',
};

final _markupMaker = RegExp(r'^make-[a-z][a-z0-9-]*-markup$');
final _callback = RegExp(r'^ly:[a-z][a-z0-9-]*::[a-z][a-z0-9-]*$');
final _number = RegExp(r'^[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?$|^[+-]?\d+/\d+$|^[+-]inf\.0$');

/// LilyPond's own words that reach files: Cura adds none of them.
const _reaching = {'bookOutputName', 'bookOutputSuffix', 'epsfile', 'verbatim-file'};

/// Why [after] can't take [before]'s place in [path] as Cura wrote it; null: it can. Of what it
/// adds, Scheme may use only [curaScheme]'s words and the variables the score defines, and an
/// `\include` names one of [files] (the score's own, by their path under its root). What was there
/// (the user's) may stay, move, or go.
String? curaLilyPondGuard(String before, String after, {required String path, required Set<String> files}) {
  final was = _Reader(before)..read(), now = _Reader(after)..read();
  // A variable the score defines, named alone (`#color`): never called, which could reach a word
  // of Scheme's own of that name before the score defines it.
  final defined = {...LilyPondPrompts.variables(after), ...LilyPondPrompts.variables(before)};
  final left = <String, int>{};
  for (final e in was.scheme) {
    left[e.text] = (left[e.text] ?? 0) + 1;
  }
  final bad = <String>{};
  for (final e in now.scheme) {
    final n = left[e.text] ?? 0;
    if (n > 0) {
      left[e.text] = n - 1;
      continue;
    }
    bad.addAll(e.lone ? e.words.where((w) => !defined.contains(w)) : e.words);
    if (e.quasi) bad.add('`');
  }
  if (bad.isNotEmpty) {
    final listed = [for (final w in bad.take(6)) '"$w"'].join(', ');
    return '$path: the Scheme you add may use only plain values and the words docs/scheme lists, not $listed';
  }
  final wasWords = <String, int>{};
  for (final w in was.words) {
    wasWords[w] = (wasWords[w] ?? 0) + 1;
  }
  for (final w in now.words) {
    final n = wasWords[w] ?? 0;
    if (n > 0) {
      wasWords[w] = n - 1;
    } else if (_reaching.contains(w)) {
      return '$path: \\$w reaches files outside the score, so it is the user’s to add';
    }
  }
  final wasIncludes = <String, int>{};
  for (final i in was.includes) {
    wasIncludes[i] = (wasIncludes[i] ?? 0) + 1;
  }
  final folder = path.contains('/') ? path.substring(0, path.lastIndexOf('/') + 1) : '';
  for (final i in now.includes) {
    final n = wasIncludes[i] ?? 0;
    if (n > 0) {
      wasIncludes[i] = n - 1;
      continue;
    }
    final own = !i.startsWith('/') && !i.contains('..') && !i.contains(r'\') && (files.contains(i) || files.contains('$folder$i'));
    if (!own) return '$path: \\include "$i" names none of the score’s files (${files.join(', ')})';
  }
  return null;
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
            'Only the user engraves (Engrave, ⌘R, or Done): read problems for what LilyPond said when they last did, marked '
            'stale when the files have changed since. A score whose errors keep LilyPond from engraving can’t be taken: Done '
            'shows the errors instead.\n',
      ),
      (topic: 'settings', text: '# curator.ly, included before the score\n\n```lilypond\n${settings.trimRight()}\n```\n'),
      (
        topic: 'scheme',
        text: '# The Scheme you may add\n\n'
            'LilyPond runs a score’s Scheme as it engraves, with nothing to keep it from the computer, so what you add after # '
            'or \$ may use only plain values (numbers, strings, #t, #f, what is quoted: \'up, \'(1 . 2)), the variables the '
            'score defines, make-<name>-markup, grob callbacks (ly:<name>::<name>) and these words:\n\n'
            '${curaScheme.join(' ')}\n\n'
            'No define, lambda, let or `; nothing that reads or writes files, runs programs or loads code. The user’s own '
            'Scheme may stay where it is, move, or go. \\include names only the score’s own files; \\bookOutputName, '
            '\\bookOutputSuffix, \\epsfile and \\verbatim-file are the user’s to add.\n',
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

/// A Scheme expression in a score, as written ([text], its spaces made one), with the words in it
/// that aren't Cura's to add ([words]), whether it quasi-quotes ([quasi]) and whether it is a name
/// alone (`#melody`: [lone]).
typedef _Scheme = ({String text, List<String> words, bool quasi, bool lone});

/// Reads a score's text as LilyPond does as far as Cura needs: its comments and strings, its
/// Scheme, its `\include`s and its commands; what is wrong with its shape.
class _Reader {
  _Reader(this.s);
  final String s;
  var i = 0;
  final scheme = <_Scheme>[], includes = <String>[], words = <String>[];
  final shape = <({int line, String message})>[];

  int _line(int at) => '\n'.allMatches(s.substring(0, at.clamp(0, s.length))).length + 1;

  void read() => _lily(null);

  /// LilyPond up to [end] (`#}` in Scheme) or the text's end.
  void _lily(String? end) {
    final open = <(String, int)>[];
    while (i < s.length) {
      if (end != null && s.startsWith(end, i)) break;
      final c = s[i];
      if (s.startsWith('%{', i)) {
        final close = s.indexOf('%}', i + 2);
        if (close < 0) shape.add((line: _line(i), message: '%{ is never closed'));
        i = close < 0 ? s.length : close + 2;
      } else if (c == '%') {
        final nl = s.indexOf('\n', i);
        i = nl < 0 ? s.length : nl;
      } else if (c == '"') {
        _string();
      } else if (c == '#' || c == r'$') {
        final from = i;
        i++;
        final words = <String>[];
        var quasi = false;
        _datum(words, quoted: false, onQuasi: () => quasi = true);
        final text = s.substring(from, i).replaceAll(RegExp(r'\s+'), ' ');
        scheme.add((text: text, words: words, quasi: quasi, lone: RegExp(r'^[#$][A-Za-z][A-Za-z_-]*$').hasMatch(text)));
      } else if (c == r'\') {
        final m = RegExp(r'\\([A-Za-z][A-Za-z-]*)').matchAsPrefix(s, i);
        if (m == null) {
          i += 2;
          continue;
        }
        final word = m[1]!;
        words.add(word);
        i = m.end;
        if (word == 'include') {
          // A name written out; anything else (a variable, Scheme) is no file of the score's.
          final str = RegExp(r'\s*"((?:[^"\\]|\\.)*)"').matchAsPrefix(s, i);
          includes.add(str == null ? '?' : str[1]!);
          if (str != null) i = str.end;
        }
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
  }

  static const _delimiters = ' \t\r\n()[]";\'`,';

  void _space() {
    while (i < s.length) {
      if (' \t\r\n'.contains(s[i])) {
        i++;
      } else if (s[i] == ';') {
        final nl = s.indexOf('\n', i);
        i = nl < 0 ? s.length : nl;
      } else if (s.startsWith('#|', i)) {
        final close = s.indexOf('|#', i + 2);
        i = close < 0 ? s.length : close + 2;
      } else {
        return;
      }
    }
  }

  /// One Scheme datum: the words it uses that aren't Cura's added to [words] (none while
  /// [quoted]: data).
  void _datum(List<String> words, {required bool quoted, required void Function() onQuasi}) {
    _space();
    if (i >= s.length) return;
    final c = s[i];
    if (c == '(' || c == '[') {
      final close = c == '(' ? ')' : ']';
      i++;
      while (true) {
        _space();
        if (i >= s.length) return shape.add((line: _line(i - 1), message: 'a Scheme ( is never closed'));
        if (s[i] == close) break;
        _datum(words, quoted: quoted, onQuasi: onQuasi);
      }
      i++;
    } else if (c == "'") {
      i++;
      _datum(words, quoted: true, onQuasi: onQuasi);
    } else if (c == '`' || c == ',') {
      onQuasi();
      i += s.startsWith(',@', i) ? 2 : 1;
      _datum(words, quoted: quoted, onQuasi: onQuasi);
    } else if (c == '"') {
      _string();
    } else if (c == '#') {
      if (s.startsWith('#{', i)) {
        i += 2;
        _lily('#}');
        i = (i + 2).clamp(0, s.length);
      } else if (s.startsWith('#(', i)) {
        i++;
        _datum(words, quoted: true, onQuasi: onQuasi); // a vector: data
      } else if (s.startsWith(r'#\', i)) {
        i += 3;
        while (i < s.length && !_delimiters.contains(s[i])) {
          i++;
        }
      } else if (s.startsWith('#;', i)) {
        i += 2;
        _datum([], quoted: true, onQuasi: () {}); // a datum left out
        _datum(words, quoted: quoted, onQuasi: onQuasi);
      } else {
        // #t, #f, #:keyword, #u8(…)
        i++;
        final from = i;
        while (i < s.length && !_delimiters.contains(s[i])) {
          i++;
        }
        final word = s.substring(from, i);
        if (word == 'u8' && i < s.length && s[i] == '(') {
          _datum(words, quoted: true, onQuasi: onQuasi);
        } else if (!quoted && !{'t', 'f', 'true', 'false'}.contains(word) && !word.startsWith(':')) {
          words.add('#$word');
        }
      }
    } else if (c == ')' || c == ']') {
      i++; // one too many: LilyPond says so
    } else {
      final from = i;
      while (i < s.length && !_delimiters.contains(s[i])) {
        i++;
      }
      final word = s.substring(from, i);
      if (!quoted && !_number.hasMatch(word) && !curaScheme.contains(word) && !_markupMaker.hasMatch(word) && !_callback.hasMatch(word)) {
        words.add(word);
      }
    }
  }
}
