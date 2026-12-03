import 'dart:math' as math;

import 'project_state.dart';

/// Where the history stood ([EditHistory.mark]): the steps Undo had, how many had been recorded,
/// and how many times it had moved otherwise (Undo, Redo, a step forgotten).
typedef HistoryMark = ({int depth, int recorded, int moved});

/// Undo and Redo: the states the document was in before each edit, as many as [limit].
class EditHistory {
  final _undo = <EditState>[];
  final _redo = <EditState>[];
  var _recorded = 0, _moved = 0;

  /// Steps recorded since the history began.
  int get recorded => _recorded;

  /// Where it stands now, for [join].
  HistoryMark get mark => (depth: _undo.length, recorded: _recorded, moved: _moved);

  /// The steps recorded since [from] made one, the state before the first kept: only while
  /// nothing else happened to the history meanwhile (no Undo, Redo or step forgotten). Whether
  /// there were two or more, so joined.
  bool join(HistoryMark from) {
    final steps = _recorded - from.recorded;
    if (_moved != from.moved || steps < 2 || _undo.length - from.depth != steps) return false;
    _undo.removeRange(from.depth + 1, _undo.length);
    return true;
  }

  /// How many steps Undo can go back; older ones are forgotten.
  int get limit => _limit;
  int _limit = 200;
  set limit(int value) {
    _limit = math.max(1, value);
    if (_undo.length > _limit) {
      _undo.removeRange(0, _undo.length - _limit);
      _moved++;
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
      _moved++;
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
