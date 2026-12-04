import 'dart:math' as math;

import 'project_state.dart';

/// Where the history stood ([EditHistory.mark]): the steps Undo had, how many had been recorded,
/// how many of the oldest had been forgotten past [EditHistory.limit], and how many times it had
/// moved otherwise (Undo, Redo, a rewrite).
typedef HistoryMark = ({int depth, int recorded, int trimmed, int moved});

/// Undo and Redo: the states the document was in before each edit, as many as [limit].
class EditHistory {
  final _undo = <EditState>[];
  final _redo = <EditState>[];
  var _recorded = 0, _trimmed = 0, _moved = 0;

  /// Steps recorded since the history began.
  int get recorded => _recorded;

  /// Where it stands now, for [join].
  HistoryMark get mark => (depth: _undo.length, recorded: _recorded, trimmed: _trimmed, moved: _moved);

  /// The steps recorded since [from] made one, the state before the first kept: only while
  /// nothing else happened to the history meanwhile (no Undo, Redo or rewrite; the oldest steps
  /// forgotten only as long as that state is still kept, as it is in a full history). Whether
  /// there were two or more, so joined.
  bool join(HistoryMark from) {
    final steps = _recorded - from.recorded, start = from.depth - (_trimmed - from.trimmed);
    if (_moved != from.moved || steps < 2 || start < 0 || _undo.length - start != steps) return false;
    _undo.removeRange(start + 1, _undo.length);
    return true;
  }

  /// How many steps Undo can go back; older ones are forgotten.
  int get limit => _limit;
  int _limit = 200;
  set limit(int value) {
    _limit = math.max(1, value);
    if (_undo.length > _limit) {
      _trimmed += _undo.length - _limit;
      _undo.removeRange(0, _undo.length - _limit);
    }
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// An edit happened; [before] is the state it changed. Anything undone is gone for good.
  void record(EditState before) {
    _undo.add(before);
    _recorded++;
    if (_undo.length > _limit) {
      _undo.removeAt(0);
      _trimmed++;
    }
    _redo.clear();
  }

  /// The state to go back to from [current], or null when there is none.
  EditState? undo(EditState current) {
    if (_undo.isEmpty) return null;
    _moved++;
    _redo.add(current);
    return _undo.removeLast();
  }

  /// The state to go forward to from [current], or null when there is none.
  EditState? redo(EditState current) {
    if (_redo.isEmpty) return null;
    _moved++;
    _undo.add(current);
    return _redo.removeLast();
  }

  /// Changes every state kept by [change] (from [current], the state now, which it leaves
  /// as it is); a step that then changes nothing is dropped.
  void rewrite(EditState current, EditState Function(EditState) change) {
    List<EditState> changed(List<EditState> steps) {
      final kept = <EditState>[];
      var next = current;
      for (final state in steps.reversed.map(change)) {
        if (state == next) continue;
        kept.add(state);
        next = state;
      }
      return kept.reversed.toList();
    }

    final undo = changed(_undo), redo = changed(_redo);
    _moved++;
    _undo
      ..clear()
      ..addAll(undo);
    _redo
      ..clear()
      ..addAll(redo);
  }

  void clear() {
    _moved++;
    _undo.clear();
    _redo.clear();
  }
}
