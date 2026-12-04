/// What the user keeps for Cura across conversations and projects, as Settings ▸ Cura keeps it:
/// the notes of its memory ([CuraNotes]).
library;

import 'dart:convert';

import 'package:score_engine/score_engine.dart' show CuraMemory;

/// A note in the user's memory for Cura (Settings ▸ Cura ▸ Memory): its [id] (kept while it is
/// there), its [text] (a line), whether it is [on] (given to Cura), and whether Cura kept it
/// ([byCura]; one the user writes or changes is theirs).
typedef CuraNote = ({int id, String text, bool on, bool byCura});

/// The notes as the settings keep them: JSON, read as tidy as [tidy] makes them.
abstract final class CuraNotes {
  /// [text] as a note holds it: line breaks as spaces, trimmed, [CuraMemory.chars] UTF-16 units at
  /// most (a character of two kept whole or not at all).
  static String line(String text) {
    final t = text.replaceAll(RegExp('[\r\n  ]+'), ' ').trim();
    if (t.length <= CuraMemory.chars) return t;
    var end = CuraMemory.chars;
    if (t.codeUnitAt(end - 1) >= 0xD800 && t.codeUnitAt(end - 1) <= 0xDBFF) end--;
    return t.substring(0, end).trimRight();
  }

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
