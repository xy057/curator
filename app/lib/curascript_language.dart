/// CuraScript's data as the Script panel colours it ([curaScriptCode]): a line at a time, as each
/// says what it is by itself (a `|` line's text, a `-` item, a field's name and value, a module's
/// heading), so nothing runs over a line.
library;

import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';

import 'cura_code.dart' show CuraCodeController;
import 'lilypond_language.dart' show lilyPondTheme;

/// A value's runs: blanks, a comment, text in quotes (its closing quote may be missing), a
/// number, a word, anything else.
final _value = RegExp(r'''(\s+)|(#.*$)|("(?:[^"\\]|\\.)*"?)|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|([A-Za-z_][A-Za-z0-9_.\-]*)|(.)''');

/// [line]'s runs, each with its scope as [lilyPondTheme] names them (null: plain).
List<(String?, String)> curaScriptTokens(String line) {
  final out = <(String?, String)>[];
  var at = 0;
  while (at < line.length && (line[at] == ' ' || line[at] == '\t')) {
    at++;
  }
  if (at > 0) out.add((null, line.substring(0, at)));
  if (at >= line.length) return out;
  final indent = at;
  void add(String? scope, int to) {
    if (to > at) out.add((scope, line.substring(at, to)));
    at = to;
  }

  // The values from [at] on: words are true, false or none, else plain ([words] gives another
  // scope to each in turn).
  void values([List<String?> words = const []]) {
    var word = 0;
    for (final m in _value.allMatches(line, at)) {
      final String? scope;
      if (m[2] != null) {
        scope = 'comment';
      } else if (m[3] != null) {
        scope = 'string';
      } else if (m[4] != null) {
        scope = 'number';
      } else if (m[5] != null) {
        scope = word < words.length ? words[word++] : (const {'true', 'false', 'none'}.contains(m[5]!.toLowerCase()) ? 'literal' : null);
      } else {
        scope = null;
      }
      add(scope, m.end);
    }
  }

  switch (line[at]) {
    case '#':
      add('comment', line.length);
    case '|':
      add('meta', at + 1);
      add('string', line.length);
    case '-' when at + 1 == line.length || ' \t#'.contains(line[at + 1]):
      add('meta', at + 1);
      values();
    case '"':
      add('built_in', _value.matchAsPrefix(line, at)!.end);
      values();
    default:
      final name = RegExp(r'[A-Za-z_][A-Za-z0-9_.\-]*').matchAsPrefix(line, at);
      if (name == null) return out..add((null, line.substring(at)));
      if (indent == 0 && name[0] == 'module') {
        add('keyword', name.end);
        values(['title', 'keyword', 'keyword']); // its id, version, optional
      } else {
        add('built_in', name.end);
        values();
      }
  }
  return out;
}

final _themes = <Brightness, Map<String, TextStyle>>{};

/// CuraScript's text, [text] to begin with: a controller whose lines are coloured as they are
/// drawn ([curaScriptTokens]), in the code editors' colours; Cura's changes a step of their own
/// ([CuraCodeController]).
CodeLineEditingController curaScriptCode(String text) => CuraCodeController(CodeLineEditingController(
      codeLines: CodeLines.fromText(text),
      options: const CodeLineOptions(indentSize: 2),
      spanBuilder: ({required context, required index, required codeLine, required textSpan, required style}) {
        final brightness = Theme.of(context).brightness;
        final theme = _themes[brightness] ??= lilyPondTheme(brightness);
        return TextSpan(style: style, children: [
          for (final (scope, text) in curaScriptTokens(codeLine.text)) TextSpan(text: text, style: scope == null ? null : theme[scope]),
        ]);
      },
    ));
