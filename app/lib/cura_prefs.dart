/// What the user keeps for Cura across conversations and projects, as Settings ▸ Cura keeps it:
/// the notes of its memory ([CuraNotes]) and the user's own commands ([CuraCommands]).
library;

import 'dart:convert';

import 'package:flutter/services.dart' show TextEditingValue, TextSelection;
import 'package:score_engine/score_engine.dart' show CuraMemory, CuraSession;

/// A note in the user's memory for Cura (Settings ▸ Cura ▸ Memory): its [id] (kept while it is
/// there), its [text] (a line), whether it is [on] (given to Cura), and whether Cura kept it
/// ([byCura]; one the user writes or changes is theirs).
typedef CuraNote = ({int id, String text, bool on, bool byCura});

/// The notes as the settings keep them: JSON, read as tidy as [tidy] makes them.
abstract final class CuraNotes {
  /// [text] as a note holds it: line breaks as spaces, trimmed, [CuraMemory.chars] UTF-16 units at
  /// most (a character of two kept whole or not at all).
  static String line(String text) {
    final t = flat(text);
    if (t.length <= CuraMemory.chars) return t;
    var end = CuraMemory.chars;
    if (t.codeUnitAt(end - 1) >= 0xD800 && t.codeUnitAt(end - 1) <= 0xDBFF) end--;
    return t.substring(0, end).trimRight();
  }

  /// [text] as [line] holds it before cutting it short: what is measured against
  /// [CuraMemory.chars] where it is refused rather than cut.
  static String flat(String text) => text.replaceAll(RegExp('[\r\n  ]+'), ' ').trim();

  /// The notes [json] keeps ([write]); none where it is damaged, or a newer version's.
  static List<CuraNote> read(String? json) {
    if (json == null || json.isEmpty) return const [];
    try {
      final list = jsonDecode(json);
      if (list is! List) return const [];
      return tidy([
        for (final x in list)
          if (x is Map && x['text'] is String) (id: x['id'] is int ? x['id'] as int : 0, text: x['text'] as String, on: x['on'] != false, byCura: x['by'] == 'cura'),
      ]);
    } on FormatException {
      return const [];
    }
  }

  static String write(List<CuraNote> notes) =>
      jsonEncode([for (final n in notes) {'id': n.id, 'text': n.text, if (!n.on) 'on': false, if (n.byCura) 'by': 'cura'}]);

  /// [notes] as they may be kept: each a [line], none empty, [CuraMemory.most] at most, ids unique
  /// and above 0 (one taken or missing given the next past them all).
  static List<CuraNote> tidy(Iterable<CuraNote> notes) {
    final out = <CuraNote>[], ids = <int>{};
    var next = notes.fold(0, (m, n) => n.id > m ? n.id : m) + 1;
    for (final n in notes) {
      if (out.length == CuraMemory.most) break;
      final text = line(n.text);
      if (text.isEmpty) continue;
      final id = n.id > 0 && !ids.contains(n.id) ? n.id : next++;
      ids.add(id);
      out.add((id: id, text: text, on: n.on, byCura: n.byCura));
    }
    return out;
  }
}

/// A command of the user's for Cura (Settings ▸ Cura ▸ Commands): typed as `/name`, sent as its
/// [text], a prompt, `{input}` in it standing for what is typed after the name.
typedef CuraCommand = ({String name, String text});

/// Commands for Cura: typed at a prompt's very start, read, and as the settings keep the user's.
abstract final class CuraCommands {
  /// Curator's own, before the user's: a new conversation, a note kept in memory.
  static const builtIns = ['clear', 'remember'];

  /// Names the user's may not take: the built-ins', and those kept for more.
  static const reserved = {'clear', 'remember', 'help', 'forget', 'memory'};

  /// Characters a name, and a prompt (UTF-16 units, as Cura's instructions).
  static const nameChars = 30, textChars = CuraSession.instructionsChars;

  static final _name = RegExp(r'^[a-z0-9-]{1,30}$');

  /// Whether [name] may be the name of a command of the user's: lower case letters, digits and
  /// hyphens, [nameChars] at most, not [reserved].
  static bool valid(String name) => _name.hasMatch(name) && !reserved.contains(name);

  /// The commands [json] keeps ([write]); none where it is damaged, or a newer version's.
  static List<CuraCommand> read(String? json) {
    if (json == null || json.isEmpty) return const [];
    try {
      final list = jsonDecode(json);
      if (list is! List) return const [];
      return tidy([for (final x in list) if (x is Map && x['name'] is String && x['text'] is String) (name: x['name'] as String, text: x['text'] as String)]);
    } on FormatException {
      return const [];
    }
  }

  static String write(List<CuraCommand> commands) => jsonEncode([for (final c in commands) {'name': c.name, 'text': c.text}]);

  /// A command's name as [after] is typed over [before] (Settings ▸ Cura ▸ Commands' Name): lower
  /// case, a space a hyphen, a leading / gone, the rest dropped, the caret where it was among what
  /// is kept; [before] where it would pass [nameChars] (nothing typed taken off its end).
  static TextEditingValue naming(TextEditingValue before, TextEditingValue after) {
    String named(String text) =>
        text.toLowerCase().replaceFirst(RegExp('^[/／]'), '').replaceAll(RegExp(r'\s'), '-').replaceAll(RegExp('[^a-z0-9-]'), '');
    final text = named(after.text);
    if (text.length > nameChars) return before;
    if (text == after.text) return after;
    final at = after.selection.isValid ? named(after.text.substring(0, after.selection.extentOffset.clamp(0, after.text.length))).length : text.length;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: at.clamp(0, text.length)));
  }

  /// [commands] as they may be kept: each [valid], once (the first), its prompt trimmed, not empty,
  /// [textChars] at most (a character of two kept whole or not at all).
  static List<CuraCommand> tidy(Iterable<CuraCommand> commands) {
    final out = <CuraCommand>[], names = <String>{};
    for (final c in commands) {
      var text = c.text.trim();
      if (!valid(c.name) || text.isEmpty || !names.add(c.name)) continue;
      if (text.length > textChars) {
        var end = textChars;
        if (text.codeUnitAt(end - 1) >= 0xD800 && text.codeUnitAt(end - 1) <= 0xDBFF) end--;
        text = text.substring(0, end);
      }
      out.add((name: c.name, text: text));
    }
    return out;
  }

  /// [typed] as a command: its name (lower case) and what follows it, trimmed; null where it doesn't
  /// begin with one: / (or ／) at its very start, a name, then whitespace or its end (`/Users/x`
  /// isn't one, nor ` /clear`).
  static ({String name, String rest})? of(String typed) {
    final m = RegExp(r'^[/／]([A-Za-z0-9-]+)(?:\s([\s\S]*))?$').firstMatch(typed);
    return m == null ? null : (name: m[1]!.toLowerCase(), rest: (m[2] ?? '').trim());
  }

  /// [text] with what was typed after its name ([rest]): `{input}` replaced by it, else it after a
  /// blank line (nothing where there is none).
  static String expand(String text, String rest) =>
      text.contains('{input}') ? text.replaceAll('{input}', rest).trim() : rest.isEmpty ? text : '$text\n\n$rest';

  /// The [names] (in their order) that [draft] begins to type: / (or ／) and part of a name, nothing
  /// after it; all of them after / alone. Null where it isn't one being typed.
  static List<String>? matching(String draft, Iterable<String> names) {
    final m = RegExp(r'^[/／]([A-Za-z0-9-]*)$').firstMatch(draft);
    if (m == null) return null;
    final part = m[1]!.toLowerCase();
    return [for (final n in names) if (n.startsWith(part)) n];
  }
}
