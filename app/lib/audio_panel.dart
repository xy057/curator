import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart';

import 'app_colors.dart';
import 'app_icons.dart';
import 'app_settings.dart' show AppSettings;
import 'edit_dialogs.dart';
import 'editor_controller.dart';
import 'error_text.dart';
import 'key_bindings.dart';
import 'lanes_common.dart';
import 'media_converter.dart';
import 'menu_kit.dart';
import 'take_lanes.dart';
import 'ui_kit.dart';
import 'l10n/l10n.dart';

/// Recordings: audio, or a video whose sound is taken out of it.
XTypeGroup get audioTypes => XTypeGroup(label: 'Audio or video'.tr, extensions: MediaFormats.all.toList());

/// MIDI files, for their tempo map.
final midiTypes = XTypeGroup(label: 'MIDI', extensions: MediaFormats.midi.toList());

const _anchorLaneHeight = 30.0;
const _tempoLaneHeight = 58.0;
const _grab = 7.0;

/// Audio tab: the recording, the anchors that pin the score to it, and the resulting tempo.
///
/// Tap mode (T): Space starts playback, then each Space marks the bar (or beat) sounding
/// now. ⌥-click adds an anchor · double-click one to type its position, or where it jumps
/// to (a warp) · W makes the selected anchor a warp, or adds one at the playhead.
///
/// Selection: click an anchor · ⇧-click extends · ⌘-click toggles · drag across the anchor
/// lane (or ⇧-drag anywhere) box-selects · ⌘A selects all. The selection then moves together:
/// drag it (the grabbed anchor snaps to note onsets; ⌘ = free) · ←/→ nudge (Settings ▸ General ▸ Anchor nudge; ⇧ 1 ms) ·
/// ↑/↓ re-point every selected anchor a bar or beat · Delete removes them.
///
/// With a MIDI tempo map (dropped on the window, or the toolbar's ⋯ menu) the sync
/// follows the file instead: the anchors, the waveform and tapping give way to the tempo map,
/// drawn large, and edited there (see [_MidiTempoLane]).
class AudioLanes extends StatefulWidget {
  const AudioLanes({super.key, required this.controller});
  final EditorController controller;

  @override
  State<AudioLanes> createState() => _AudioLanesState();
}

class _AudioLanesState extends State<AudioLanes> with SingleTickerProviderStateMixin, LaneCursor<AudioLanes> {
  EditorController get c => widget.controller;
  SyncMap get sync => c.sync!;

  // Dragging a selection: anchors as they were when the drag began, and the one grabbed.
  List<SyncAnchor>? _dragFrom;
  int? _grabbed;
  bool _scrubbing = false;
  bool _moved = false;
  Offset _downAt = Offset.zero;
  Size _lanesSize = const Size(800, 120);

  /// Box selection in progress (seconds); painted as a band across the lanes.
  final _marquee = ValueNotifier<(double, double)?>(null);
  Set<int> _marqueeKeep = const {};

  final _clicks = DoubleClicks();
  late final _autoScroll = EdgeAutoScroll(this, viewport: c.viewport, onStep: _moveAt);
  late final _dragEscape = DragEscape(_cancelDrag);

  /// Where the pointer was (in seconds) when the current drag began: kept, as the view may
  /// scroll under the drag (it follows the playhead).
  double _downSeconds = 0;

  void _cancelDrag() {
    _autoScroll.stop();
    if (_dragFrom != null) {
      _dragFrom = null;
      _grabbed = null;
      _moved = false;
      c.cancelEdit();
    } else if (_marquee.value != null) {
      if (mounted) _marquee.value = null;
      c.anchors.selectBetween(0, -1, keep: _marqueeKeep);
    } else if (_scrubbing) {
      _scrubbing = false;
      c.playback.endScrub();
    }
    if (mounted) showCursor(SystemMouseCursors.basic);
  }

  @override
  void dispose() {
    _dragEscape.stop();
    _autoScroll.dispose();
    if (_dragFrom != null) {
      _dragFrom = null;
      _grabbed = null;
      scheduleMicrotask(c.endEdit);
    }
    if (_scrubbing) {
      _scrubbing = false;
      scheduleMicrotask(c.playback.endScrub);
    }
    _marquee.dispose();
    super.dispose();
  }

  int? _anchorAt(Offset p) {
    if (p.dy >= _lanesSize.height - _tempoLaneHeight) return null;
    final anchors = sync.anchors;
    int? best;
    for (var i = 0; i < anchors.length; i++) {
      final d = (c.viewport.x(anchors[i].seconds) - p.dx).abs();
      if (d <= _grab && (best == null || d < (c.viewport.x(anchors[best].seconds) - p.dx).abs())) best = i;
    }
    return best;
  }

  double _snapToOnset(double seconds) {
    final waveform = c.track?.waveform;
    if (waveform == null || isCommandPressed) return seconds;
    return waveform.nearestOnset(seconds, 12 / c.viewport.pxPerSec) ?? seconds;
  }

  void _onDown(PointerDownEvent e) {
    if (_dragFrom != null || _marquee.value != null || _scrubbing || e.buttons != kPrimaryButton) return;
    final keys = HardwareKeyboard.instance;
    final x = e.localPosition.dx;
    final seconds = c.viewport.seconds(x);
    final hit = _anchorAt(e.localPosition);
    final doubleClick = _clicks.press(e.timeStamp, e.localPosition);
    _downSeconds = seconds;
    _downAt = e.localPosition;
    _moved = false;

    if (hit != null) {
      if (isCommandPressed) {
        c.anchors.select(hit, toggle: true);
        return;
      }
      if (keys.isShiftPressed) {
        c.anchors.select(hit, extend: true);
        return;
      }
      if (doubleClick) {
        c.anchors.select(hit);
        _editPosition(hit);
        return;
      }
      // Grabbing an unselected anchor selects just it; grabbing a selected one drags them all.
      if (!c.anchors.selected.contains(hit)) {
        c.anchors.select(hit);
      } else {
        c.clearOtherSelections(keepAnchors: true);
      }
      c.beginEdit();
      _dragFrom = sync.anchors;
      _grabbed = hit;
      _dragEscape.start();
      showCursor(SystemMouseCursors.grabbing);
    } else if (keys.isAltPressed) {
      final at = _snapToOnset(seconds);
      c.anchors.add(SyncAnchor(sync.nearestGrid(sync.quarterAtSeconds(at), c.anchors.grid), at));
    } else if (e.localPosition.dy < _anchorLaneHeight || keys.isShiftPressed || isCommandPressed) {
      // Box selection: drag across the anchor lane (or ⇧/⌘-drag anywhere); ⇧/⌘ adds to it.
      _marqueeKeep = keys.isShiftPressed || isCommandPressed ? {...c.anchors.selected} : const {};
      _marquee.value = (seconds, seconds);
      _dragEscape.start();
      c.anchors.selectBetween(seconds, seconds, keep: _marqueeKeep);
    } else {
      c.anchors.select(null);
      _scrubbing = true;
      _dragEscape.start();
      c.playback.scrub(seconds);
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (!mounted) return;
    _moved |= (e.localPosition - _downAt).distance >= dragStart;
    _moveAt(e.localPosition);
    if ((_dragFrom != null && _moved) || _marquee.value != null || _scrubbing) {
      _autoScroll.update(e.localPosition, _lanesSize);
    }
  }

  void _moveAt(Offset p) {
    if (!mounted) return;
    final seconds = c.viewport.seconds(p.dx);
    final from = _dragFrom, grabbed = _grabbed;
    if (from != null && grabbed != null) {
      if (!_moved) return;
      final delta = _snapToOnset(seconds - (_downSeconds - from[grabbed].seconds)) - from[grabbed].seconds;
      c.anchors.drag(delta, from: from);
    } else if (_marquee.value != null) {
      _marquee.value = (_marquee.value!.$1, seconds);
      c.anchors.selectBetween(_marquee.value!.$1, seconds, keep: _marqueeKeep);
    } else if (_scrubbing) {
      c.playback.scrub(seconds);
    }
  }

  /// (The release still comes here when the lanes went mid-drag, the tab closed under it: the
  /// edit and the scrub end all the same, and nothing of this state is touched.)
  void _onUp(PointerEvent e) {
    _dragEscape.stop();
    _autoScroll.stop();
    _moved = false;
    if (_dragFrom != null) {
      c.endEdit();
      _dragFrom = null;
      _grabbed = null;
    }
    if (mounted) _marquee.value = null;
    if (_scrubbing) c.playback.endScrub();
    _scrubbing = false;
    if (mounted) showCursor(e is PointerCancelEvent ? SystemMouseCursors.basic : cursorAt(e.localPosition));
  }

  @override
  bool get cursorHeld => _dragFrom != null;

  @override
  MouseCursor cursorAt(Offset local) => _anchorAt(local) != null
      ? SystemMouseCursors.grab
      : HardwareKeyboard.instance.isAltPressed
          ? SystemMouseCursors.precise
          : SystemMouseCursors.basic;

  Future<void> _editPosition(int index) => _editAnchor(context, c, index);

  @override
  Widget build(BuildContext context) => Select(
        listenable: c,
        select: () => (sync: c.sync, midi: c.midiTempo, track: c.track, takes: c.takes, syncedTake: c.syncedTake, loading: c.isLoadingAudio),
        builder: (context, _) => _lanes(context),
      );

  Widget _lanes(BuildContext context) => Column(children: [
        if (c.takes.isNotEmpty) TakeLanes(controller: c),
        Expanded(
          child: c.editsSync
              ? _syncLanes(context)
              : Center(
                  child: Text('Click a recording to edit its sync'.tr,
                      style: TextStyle(color: context.colors.textMuted, fontSize: 12)),
                ),
        ),
      ]);

  Widget _syncLanes(BuildContext context) {
    if (c.midiTempo case final midi?) return _MidiTempoLane(controller: c, name: midi.name);
    final track = c.track;
    final colors = context.colors;
    final repaint = Listenable.merge([c.viewport, sync, c, _marquee]);
    final lanes = LayoutBuilder(builder: (context, constraints) {
      _lanesSize = constraints.biggest;
      return MouseRegion(
        cursor: laneCursor,
        onHover: cursorHover,
        onExit: cursorExit,
        child: Listener(
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          // One playhead through the three lanes.
          child: WithPlayhead(controller: c, child: Column(children: [
            SizedBox(
              height: _anchorLaneHeight,
              child: CustomPaint(size: Size.infinite, painter: _AnchorPainter(c, colors, _marquee, repaint)),
            ),
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                CustomPaint(painter: _WaveformPainter(c, colors, _marquee, repaint)),
                if (track == null)
                  Center(
                    child: Text(
                      (c.isLoadingAudio
                              ? 'Reading the recording…'
                              : 'Drop a recording or a MIDI file')
                          .tr,
                      style: TextStyle(color: colors.textMuted, fontSize: 12),
                    ),
                  ),
              ]),
            ),
            SizedBox(
              height: _tempoLaneHeight,
              child: CustomPaint(size: Size.infinite, painter: _TempoPainter(c, colors, repaint)),
            ),
          ])),
        ),
      );
    });

    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: kLaneHeaderWidth,
        child: Column(children: [
          LaneLabel(height: _anchorLaneHeight, child: Text('Anchors'.tr)),
          Expanded(
            child: LaneLabel(
              height: double.infinity,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Recording'.tr),
                  if (track != null)
                    Row(children: [
                      if (c.focusTake?.daw case final daw?) ...[
                        AttaccaMark(daw: daw, size: 11),
                        const SizedBox(width: 3),
                      ],
                      Flexible(
                        child: Text(c.focusTake?.label ?? track.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: colors.textMuted)),
                      ),
                    ]),
                ],
              ),
            ),
          ),
          LaneLabel(
            height: _tempoLaneHeight,
            child: Tip(message: 'Beats per minute'.tr, child: Text('Tempo'.tr)),
          ),
        ]),
      ),
      Expanded(child: lanes),
    ]);
  }
}

/// The MIDI tempo map in place of the anchors, the waveform and the tempo lane, edited as a
/// sequencer's tempo track is: drag a change (up and down its tempo, sideways its place,
/// snapped to beats; ⌘ = free, to a tenth of a beat a minute), or the step after it for its
/// tempo only; ⌥-click on the line adds a change at the nearest beat, ⌥-drag draws a step a
/// beat; ←/→ move the selected change a beat (⇧ a sixteenth), ↑/↓ its tempo a beat a minute
/// (⇧ a tenth); Delete removes it. A click elsewhere moves the playhead. Warps (W)
/// are lines across it; double-click one to change or remove it.
class _MidiTempoLane extends StatefulWidget {
  const _MidiTempoLane({required this.controller, required this.name});
  final EditorController controller;
  final String name;

  @override
  State<_MidiTempoLane> createState() => _MidiTempoLaneState();
}

class _MidiTempoLaneState extends State<_MidiTempoLane> with SingleTickerProviderStateMixin, LaneCursor<_MidiTempoLane> {
  EditorController get c => widget.controller;

  /// The scale held while a gesture lasts, so the lane doesn't re-fit under the pointer.
  final _scale = ValueNotifier<_TempoScale?>(null);
  Size _size = Size.zero;
  bool _scrubbing = false;
  bool _moved = false;
  late final _autoScroll = EdgeAutoScroll(this, viewport: c.viewport, onStep: _moveAt);
  late final _dragEscape = DragEscape(_cancelDrag);

  void _cancelDrag() {
    _autoScroll.stop();
    if (_editing) {
      _from = _drawFrom = null;
      _moved = false;
      if (mounted) _scale.value = null;
      c.cancelEdit();
    } else if (_scrubbing) {
      _scrubbing = false;
      c.playback.endScrub();
    }
    if (mounted) showCursor(SystemMouseCursors.basic);
  }

  // Dragging change [_index] of [_from]: taken by its dot ([_byDot]), also sideways
  // ([_sideways], once past a few pixels).
  MidiTempoMap? _from;
  int _index = 0;
  bool _byDot = false, _sideways = false;
  Offset _down = Offset.zero;
  double _downSeconds = 0;
  double _downBpm = 0;

  // Drawing over [_drawFrom]: the beats drawn (beats a minute by beat start), and the last point.
  // [_inserting]: ⌥ went down on the line, which put a change there; moving draws instead.
  MidiTempoMap? _drawFrom;
  bool _inserting = false;
  final _drawn = SplayTreeMap<double, double>();
  (double quarter, double bpm)? _last;

  /// The map the gesture under way last made: when the map is another (Undo meanwhile), the
  /// gesture is over.
  MidiTempoMap? _made;

  bool get _editing => _from != null || _drawFrom != null;

  /// Follows [map], made by the gesture under way.
  void _edit(MidiTempoMap map) {
    c.editMidiTempo(map);
    _made = c.midiTempo;
  }

  /// Ends the gesture under way (one Undo step).
  void _endEdit() {
    if (!_editing) return;
    _autoScroll.stop();
    _dragEscape.stop();
    c.endEdit();
    _from = _drawFrom = null;
    if (mounted) _scale.value = null;
  }

  @override
  void dispose() {
    _dragEscape.stop();
    _autoScroll.dispose();
    // Gone mid-gesture (Undo back past the MIDI file): the gesture ends here, after this frame
    // (ending it tells the controller's listeners), not at the pointer's release, which still
    // comes to this state's handlers.
    if (_editing) {
      _from = _drawFrom = null;
      scheduleMicrotask(c.endEdit);
    }
    if (_scrubbing) {
      _scrubbing = false;
      scheduleMicrotask(c.playback.endScrub);
    }
    _scale.dispose();
    super.dispose();
  }

  _TempoScale get _currentScale => _scale.value ?? _TempoScale.fit(c, _size.width, large: true);

  /// The map followed, in the score: where the file's quarters fall in it, and its beats.
  MidiInScore get _placed => MidiInScore(c.midiTempo!, c.sync!);

  static double _bpmOf(double value) =>
      !value.isFinite ? 120.0 : (isCommandPressed ? (value * 10).roundToDouble() / 10 : value.roundToDouble()).clamp(10.0, 600.0);

  double _x(MidiTempoMap midi, double quarter) => c.viewport.x(c.sync!.startSeconds + midi.secondsAt(quarter));

  /// The change under [p]: on its dot ([dot]), or on the step after it.
  ({int index, bool dot})? _hit(Offset p) {
    final midi = c.midiTempo, sync = c.sync;
    if (midi == null || sync == null) return null;
    final scale = _currentScale;
    ({int index, bool dot})? step;
    final end = _placed.end;
    for (final (i, t) in midi.tempos.indexed) {
      if (t.quarter >= end) break;
      final x = _x(midi, t.quarter), y = scale.y(t.quartersPerMinute / _placed.beatLength(t.quarter), _size);
      if ((p.dx - x).abs() <= _grab && (p.dy - y).abs() <= _grab + 2) return (index: i, dot: true);
      final next = i + 1 < midi.tempos.length ? math.min(midi.tempos[i + 1].quarter, end) : end;
      if (p.dx > x && p.dx < _x(midi, next) && (p.dy - y).abs() <= 5) step = (index: i, dot: false);
    }
    return step;
  }

  /// The warp (its place among the map's warps) whose line is under [p].
  int? _warpAt(Offset p) {
    for (final (i, seconds) in _placed.warpSeconds.indexed) {
      if ((c.viewport.x(seconds) - p.dx).abs() <= 6) return i;
    }
    return null;
  }

  final _clicks = DoubleClicks();

  void _onDown(PointerDownEvent e) {
    final midi = c.midiTempo;
    if (_editing || _scrubbing || e.buttons != kPrimaryButton || midi == null) return;
    final doubleClick = _clicks.press(e.timeStamp, e.localPosition);
    final hit = _hit(e.localPosition);
    final warp = hit == null ? _warpAt(e.localPosition) : null;
    if (doubleClick && warp != null && !HardwareKeyboard.instance.isAltPressed) {
      // Where it jumps from and to; an empty jump removes it.
      _scrubbing = false;
      c.playback.endScrub();
      editMidiWarp(context, c, index: warp);
    } else if (HardwareKeyboard.instance.isAltPressed) {
      c.beginEdit();
      _scale.value = _currentScale;
      _drawFrom = _made = midi;
      _drawn.clear();
      _last = null;
      _down = e.localPosition;
      _moved = false;
      _inserting = hit != null;
      if (_inserting) {
        // On the line: a change at the beat nearest, keeping its tempo; drawing once it moves.
        var quarter = midi.quarterAt(c.viewport.seconds(e.localPosition.dx) - c.sync!.startSeconds);
        if (!isCommandPressed) quarter = _placed.snap(quarter);
        final inserted = quarter < _placed.end ? midi.inserted(quarter) : midi;
        _edit(inserted);
        final index = inserted.tempos.indexWhere((t) => t.quarter == quarter);
        c.anchors.selectTempo(index < 0 ? null : index);
      } else {
        c.anchors.selectTempo(null);
        _draw(e.localPosition);
      }
      _dragEscape.start();
    } else if (hit != null) {
      c.anchors.selectTempo(hit.index);
      c.beginEdit();
      _scale.value = _currentScale;
      _from = _made = midi;
      _index = hit.index;
      _byDot = hit.dot;
      _sideways = false;
      _moved = false;
      _down = e.localPosition;
      _downSeconds = c.viewport.seconds(e.localPosition.dx);
      final t = midi.tempos[hit.index];
      _downBpm = t.quartersPerMinute / _placed.beatLength(t.quarter);
      _dragEscape.start();
    } else {
      c.anchors.selectTempo(null);
      _scrubbing = true;
      _dragEscape.start();
      c.playback.scrub(c.viewport.seconds(e.localPosition.dx));
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (!mounted) return;
    _moved |= (e.localPosition - _down).distance >= dragStart;
    _moveAt(e.localPosition);
    if ((_from != null && _moved) || (_drawFrom != null && !_inserting) || _scrubbing) {
      _autoScroll.update(e.localPosition, _size);
    }
  }

  void _moveAt(Offset p) {
    if (!mounted) return;
    if (_editing && c.midiTempo != _made) return _endEdit(); // undone meanwhile: what it began from is gone
    if (_drawFrom != null) {
      if (_inserting) {
        if ((p - _down).distance <= 4) return;
        _inserting = false;
        c.anchors.selectTempo(null);
        _draw(_down);
      }
      _draw(p);
    } else if (_from case final from?) {
      if (!_moved) return;
      final scale = _scale.value!, t = from.tempos[_index];
      final bpm = _bpmOf(_downBpm + scale.bpm(p.dy, _size) - scale.bpm(_down.dy, _size));
      var quarter = t.quarter;
      _sideways = _sideways || (_byDot && _index > 0 && (p.dx - _down.dx).abs() > 4);
      if (_sideways) {
        // Where the change is taken, as a quarter at the tempo before it (which holds up to it).
        final previous = from.tempos[_index - 1];
        final seconds = from.secondsAt(t.quarter) + c.viewport.seconds(p.dx) - _downSeconds;
        quarter = previous.quarter + (seconds - from.secondsAt(previous.quarter)) * previous.quartersPerMinute / 60;
        if (!isCommandPressed) quarter = _placed.snap(quarter);
        // Past a neighbour it stops at the beat this side of it, rather than going back.
        if (_index + 1 < from.tempos.length && quarter >= from.tempos[_index + 1].quarter) {
          quarter = _placed.beatAround(from.tempos[_index + 1].quarter - 1e-7).start;
        }
        if (quarter <= previous.quarter) quarter = _placed.beatAround(previous.quarter + 1e-7).end;
      }
      _edit(from.moved(_index, quarter: quarter, quartersPerMinute: bpm * _placed.beatLength(quarter)));
    } else if (_scrubbing) {
      c.playback.scrub(c.viewport.seconds(p.dx));
    }
  }

  /// Draws a step at every beat the pointer passed since the last point, the tempo going
  /// evenly from the last point's to this one's. The pointer is read on the map as the drawing
  /// began ([_drawFrom]): on the one drawn, each step would move the beats under it.
  void _draw(Offset p) {
    final sync = c.sync!, from = _drawFrom!, end = _placed.end;
    final quarter = from.quarterAt(c.viewport.seconds(p.dx) - sync.startSeconds).clamp(0.0, end - 1e-6);
    final bpm = _bpmOf(_scale.value!.bpm(p.dy, _size));
    final last = _last ?? (quarter, bpm);
    _last = (quarter, bpm);
    final lo = math.min(last.$1, quarter), hi = math.max(last.$1, quarter);
    for (var b = _placed.beatAround(lo).start;;) {
      final f = hi > lo ? ((b.clamp(lo, hi) - last.$1) / (quarter - last.$1)).clamp(0.0, 1.0) : 1.0;
      _drawn[b] = _bpmOf(last.$2 + (bpm - last.$2) * f);
      final next = _placed.beatAround(b + 1e-7).end;
      if (next <= b + 1e-9 || next > hi) break;
      b = next;
    }
    final until = _placed.beatAround(_drawn.lastKey()! + 1e-7).end;
    _edit(from.drawn([
      for (final MapEntry(key: q, value: bpm) in _drawn.entries) (quarter: q, quartersPerMinute: bpm * _placed.beatLength(q)),
    ], until: until > _drawn.lastKey()! ? until : end));
  }

  void _onUp(PointerEvent e) {
    _dragEscape.stop();
    _autoScroll.stop();
    _moved = false;
    _endEdit();
    if (_scrubbing) c.playback.endScrub();
    _scrubbing = false;
    if (mounted) showCursor(e is PointerCancelEvent ? SystemMouseCursors.basic : cursorAt(e.localPosition));
  }

  @override
  bool get cursorHeld => _editing;

  @override
  MouseCursor cursorAt(Offset local) {
    final hit = HardwareKeyboard.instance.isAltPressed ? null : _hit(local);
    return HardwareKeyboard.instance.isAltPressed
        ? SystemMouseCursors.precise
        : hit == null
            ? (_warpAt(local) != null ? SystemMouseCursors.click : SystemMouseCursors.basic)
            : hit.dot && hit.index > 0
                ? SystemMouseCursors.move
                : SystemMouseCursors.resizeUpDown;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final repaint = Listenable.merge([c.viewport, c.sync, c, _scale]);
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: kLaneHeaderWidth,
        child: LaneLabel(
          height: double.infinity,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tip(message: '${'Beats per minute'.tr}\n${shortcut('⌥ add, draw · ⌘ no snap'.tr)}', child: Text('MIDI tempo'.tr)),
              Text(widget.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: colors.textMuted)),
              if (c.track case final track?)
                Text('♪ ${track.name}', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: colors.textMuted)),
            ],
          ),
        ),
      ),
      Expanded(
        child: LayoutBuilder(builder: (context, constraints) {
          _size = constraints.biggest;
          return MouseRegion(
            cursor: laneCursor,
            onHover: cursorHover,
            onExit: cursorExit,
            child: Listener(
              onPointerDown: _onDown,
              onPointerMove: _onMove,
              onPointerUp: _onUp,
              onPointerCancel: _onUp,
              child: WithPlayhead(
                controller: c,
                child: CustomPaint(size: Size.infinite, painter: _TempoPainter(c, colors, repaint, large: true, scale: _scale)),
              ),
            ),
          );
        }),
      ),
    ]);
  }
}

/// Opens anchor [index]'s position and jump to edit ([warp]: starting with the jump).
Future<void> _editAnchor(BuildContext context, EditorController c, int index, {bool warp = false}) async {
  final sync = c.sync!;
  final a = sync.anchors[index];
  final set = await showAnchorDialog(context, beats: c.beats, quarter: a.quarter, jumpTo: a.jumpTo, warp: warp);
  if (set == null || !context.mounted || index >= sync.anchors.length) return;
  if (!c.anchors.setAnchor(index, set.quarter, jumpTo: set.jumpTo)) {
    _refused(context, set.jumpTo == a.jumpTo ? 'Pick a spot between the neighboring anchors.'.tr : null);
  }
}

void _refused(BuildContext context, String? why) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(why ?? 'That jump would put the anchors out of order or past the end.'.tr)));

/// Warp (W): makes the selected anchor jump (back for a repeat, on to a coda), or adds a
/// warp at the playhead, on the bar (or beat) sounding there.
Future<void> editWarp(BuildContext context, EditorController c) async {
  final sync = c.sync;
  if (sync == null) return;
  if (c.usesMidiTempo) return editMidiWarp(context, c);
  final selected = c.anchors.selected.where((i) => i < sync.anchors.length);
  if (selected.length == 1) return _editAnchor(context, c, selected.single, warp: true);

  var t = c.playback.time.value;
  final onset = c.anchors.snapToOnsets ? c.track?.waveform.nearestOnset(t, 0.08) : null;
  if (onset != null) t = onset;
  final quarter = sync.nearestGrid(sync.quarterAtSeconds(t), c.anchors.grid);
  final set = await showAnchorDialog(context, beats: c.beats, quarter: quarter, warp: true);
  if (set == null || !context.mounted) return;
  if (!c.anchors.addWarp(t, set.quarter, set.jumpTo)) _refused(context, null);
}

/// A MIDI tempo map's warp [index] to edit (an empty jump removes it), or with none, one to
/// add at the playhead, on the bar (or beat) sounding there. The file plays on through a warp:
/// moving where it arrives moves the moment the file jumps; the warps after it keep theirs.
/// Warps that don't fit the score (a damaged project's: not shown, not followed) go with it.
Future<void> editMidiWarp(BuildContext context, EditorController c, {int? index}) async {
  final sync = c.sync!, midi = c.midiTempo!;
  // The warps followed: the lines drawn, [index] one of them.
  final arrivals = midi.arrivals(sync.totalQuarters);
  final followed = midi.warps.take(arrivals.length).toList();
  final MidiWarp? warp = index != null && index < arrivals.length ? followed[index] : null;
  final double at, arrival;
  if (warp != null) {
    at = warp.at;
    arrival = arrivals[index!];
  } else {
    final t = c.playback.time.value, q = sync.quarterAtSeconds(t);
    arrival = sync.nearestGrid(q, c.anchors.grid);
    at = midi.quarterAt(t - sync.startSeconds) + arrival - q;
  }
  final set = await showAnchorDialog(context, beats: c.beats, quarter: arrival, jumpTo: warp?.jumpTo, warp: true);
  if (set == null || !context.mounted || c.midiTempo != midi) return;
  final others = [...followed]..remove(warp);
  final moved = at + set.quarter - arrival;
  if (set.jumpTo case final jumpTo?) {
    if (others.any((w) => (w.at - moved).abs() < 1e-6) || !c.setMidiWarps([...others, (at: moved, jumpTo: jumpTo)])) {
      _refused(context, null);
    }
  } else if (warp != null) {
    c.setMidiWarps(others);
  }
}

// The Audio tab's tools ([PanelItems] puts them on the timeline's bar): the recordings (Add;
// with two or more, the lanes' tools and the crossfade), the sync of the one edited (Align,
// filled while it has no anchors; tapping, warps, their step, where bar 1 starts) with the
// selection and its less used settings ([SyncMenu]), and the playback speed. Its menus are all
// one kind ([_ValueMenu]). Every control explains itself on hover.

/// What a tap, a click and ↑/↓ step by: "Bar ▾", or a beat.
class StepMenu extends StatelessWidget {
  const StepMenu({super.key, required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return _ValueMenu<SyncGrid>(
      tooltip: 'Step for taps, {click}, and ↑/↓'.fill({'click': shortcut('Option-click', 'Alt+click').tr}),
      label: (c.anchors.grid == SyncGrid.bar ? 'Bar' : 'Beat').tr,
      onSelected: (grid) => c.anchors.grid = grid,
      items: (context) => [
        for (final (grid, label) in const [(SyncGrid.bar, 'Bar'), (SyncGrid.beat, 'Beat')])
          checkedMenuItem(context, value: grid, checked: c.anchors.grid == grid, child: Text(label.tr)),
      ],
    );
  }
}

/// The anchors selected, two or more: "3 anchors ×", which deselects them.
class AnchorsChip extends StatelessWidget {
  const AnchorsChip({super.key, required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return FadeSlideSwitcher(
      alignment: Alignment.centerRight,
      child: !c.editsSync || c.anchors.selected.length < 2
          ? const SizedBox.shrink()
          : Padding(
              key: const ValueKey('selection'),
              padding: const EdgeInsets.only(right: 4),
              child: Tip(
                message: '↑/↓ re-point · ←/→ nudge · {key} remove'.fill({'key': shortcut('⌫', 'Delete')}),
                child: InputChip(
                  visualDensity: VisualDensity.compact,
                  label: Text('{n} anchors'.fill({'n': c.anchors.selected.length}), style: const TextStyle(fontSize: 12)),
                  onDeleted: () => c.anchors.select(null),
                  deleteButtonTooltipMessage: 'Deselect (Esc)'.tr,
                ),
              ),
            ),
    );
  }
}

/// The Audio tab's menus: a [ToolbarValueMenu] as tall as its controls, so they look and line
/// up alike.
class _ValueMenu<T> extends StatelessWidget {
  const _ValueMenu({required this.tooltip, this.icon, required this.label, required this.items, required this.onSelected});
  final String tooltip;
  final AppIcon? icon;
  final String label;
  final List<PopupMenuEntry<T>> Function(BuildContext context) items;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => ToolbarValueMenu<T>(
        tooltip: tooltip,
        icon: icon,
        label: label,
        items: items,
        onSelected: onSelected,
        style: TextButton.styleFrom(
          minimumSize: Size(0, AppStyle.of(context).control),
          padding: EdgeInsets.only(left: icon == null ? 8 : 6, right: 2),
          shape: RoundedRectangleBorder(borderRadius: AppStyle.of(context).radius(5)),
        ),
      );
}

/// The sync's less used settings, in a menu at the toolbar's right end: following a MIDI tempo
/// map (and its warps from the score), snapping anchors to notes, and removing them all.
class SyncMenu extends StatelessWidget {
  const SyncMenu({super.key, required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller, midi = c.midiTempo;
    return OverlaySemantics(
      child: AppPopupMenuButton<void Function()>(
        tooltip: 'Sync'.tr,
        iconSize: 16,
        padding: EdgeInsets.zero,
        style: ToolbarButton.styleOf(context),
        icon: Icon(AppIcon.more.of(context)),
        onSelected: (action) => action(),
        itemBuilder: (context) => [
          checkedMenuItem(context,
              value: () => c.usesMidiTempo ? c.useMidiTempo(null) : pickMidi(context, c),
              checked: c.usesMidiTempo,
              child: Text(midi == null ? 'MIDI Tempo Map…'.tr : 'Follow {name}'.fill({'name': midi.name}))),
          if (midi != null)
            checkedMenuItem(context,
                value: c.useScoreWarps,
                checked: false,
                enabled: c.scoreWarps.isNotEmpty && !listEquals(midi.warps, c.scoreWarps),
                child: Text('Warps from Score'.tr)),
          if (midi != null)
            checkedMenuItem(context, value: c.convertToAnchors, checked: false, child: Text('Convert to Anchors'.tr))
          else
            checkedMenuItem(context, value: c.convertToTempoMap, checked: false, child: Text('Convert to Tempo Map'.tr)),
          if (!c.usesMidiTempo) ...[
            checkedMenuItem(context,
                value: () => c.anchors.snapToOnsets = !c.anchors.snapToOnsets,
                checked: c.anchors.snapToOnsets,
                child: Text('Snap to Notes'.tr)),
            menuDivider(context),
            checkedMenuItem(context,
                value: c.anchors.clear, checked: false, enabled: c.sync!.anchors.isNotEmpty, child: Text('Remove All Anchors'.tr)),
          ],
        ],
      ),
    );
  }
}

/// How long one recording fades into the next: the region selected in a recording's lane (at
/// both its edges), else the project's, as the instruments' Transition menu is.
class CrossfadeMenu extends StatelessWidget {
  const CrossfadeMenu({super.key, required this.controller});
  final EditorController controller;

  /// The project's in the menu (a menu's null means it was dismissed).
  static const _project = -1.0;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final selected = c.takeSelection;
    final region = selected == null ? null : c.takes.firstWhere((t) => t.id == selected.take).regions[selected.index];
    final own = region == null ? null : (region.transitionIn ?? region.transitionOut);
    final shown = own ?? c.crossfade;
    return _ValueMenu<double>(
      tooltip: region == null ? 'Crossfade'.tr : (own == null ? 'Crossfade (the project’s)' : 'Crossfade (its own)').tr,
      icon: AppIcon.transition,
      label: '{n} s'.fill({'n': shown}),
      onSelected: (s) => region == null
          ? c.setCrossfade(s == _project ? null : s)
          : c.setCrossfade(s == _project ? null : s, id: selected!.take, region: selected.index),
      items: (context) => [
        if (region != null) ...[
          checkedMenuItem(context,
              value: _project, checked: own == null, child: Text("Project's ({n} s)".fill({'n': c.crossfade}))),
          menuDivider(context),
        ],
        for (final s in {...AppSettings.transitionChoices, shown}.toList()..sort())
          checkedMenuItem(context,
              value: s, checked: region == null ? s == c.crossfade : own == s, child: Text('{n} s'.fill({'n': s}))),
      ],
    );
  }
}

/// Playback speed: "⏲ 100% ▾".
class SpeedMenu extends StatelessWidget {
  const SpeedMenu({super.key, required this.controller});
  final EditorController controller;

  static String _label(double speed) => '${(speed * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    final speed = controller.playback.speed;
    return _ValueMenu<double>(
      tooltip: 'Playback speed'.tr,
      icon: AppIcon.speed,
      label: _label(speed),
      onSelected: (s) => controller.playback.speed = s,
      items: (context) => [
        for (final s in const [0.5, 0.75, 1.0]) checkedMenuItem(context, value: s, checked: s == speed, child: Text(_label(s))),
      ],
    );
  }
}

/// Align: the first thing to do with a recording, so while it has no anchors a filled button
/// with its name; once it has, one more tool among the others. While it runs, how far it has got.
class AlignButton extends StatelessWidget {
  const AlignButton({super.key, required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller, done = c.anchors.aligning;
    final onPressed = done != null || c.track == null || c.isLoadingAudio ? null : () => align(context, c);
    final progress = SizedBox.square(dimension: 14, child: CircularProgressIndicator(value: done, strokeWidth: 2));
    if (c.sync!.anchors.isNotEmpty) {
      return done == null
          ? ToolbarButton(icon: AppIcon.align.of(context), tooltip: 'Align\nSet the anchors from the recording'.tr, onPressed: onPressed)
          : ToolbarButton(glyph: progress, tooltip: 'Aligning…'.tr, onPressed: null);
    }
    return Tip(
      message: 'Set the anchors from the recording'.tr,
      child: FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          minimumSize: Size(0, AppStyle.of(context).control),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          visualDensity: VisualDensity.compact,
          textStyle: context.colors.typeface(const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        ),
        icon: done == null ? Icon(AppIcon.align.of(context), size: 16) : progress,
        label: Text(done == null ? 'Align'.tr : 'Aligning…'.tr),
      ),
    );
  }
}

/// Tap mode (T): a record-like toggle that breathes while armed.
class TapButton extends StatelessWidget {
  const TapButton({super.key, required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final colors = context.colors;
    final size = AppStyle.of(context).control, radius = AppStyle.of(context).radius(5);
    return Tip(
      message: switch (KeyMap.of(context)[KeyCommand.tapAnchors]?.label) {
        final key? when c.anchors.tapArmed => 'Space marks · {key} or Esc stops'.fill({'key': key}),
        null when c.anchors.tapArmed => 'Space marks · Esc stops'.tr,
        final key? => 'Tap anchors ({key})'.fill({'key': key}),
        null => 'Tap anchors'.tr,
      },
      child: AnimatedContainer(
        duration: stateDuration(motion(context, 200)),
        curve: Curves.easeOut,
        height: size,
        padding: EdgeInsets.symmetric(horizontal: c.anchors.tapArmed ? 8 : 0),
        decoration: BoxDecoration(
          // The wash at no opacity, not Colors.transparent (black), which would dim it through grey.
          color: colors.recordingWash.withValues(alpha: c.anchors.tapArmed ? 1 : 0),
          borderRadius: radius,
        ),
        // At rest, a toolbar button like the others (its tip is the one around it).
        child: !c.anchors.tapArmed
            ? ToolbarButton(icon: AppIcon.tap.of(context), tooltip: null, onPressed: () => c.anchors.tapArmed = true)
            : InkWell(
                borderRadius: radius,
                onTap: () => c.anchors.tapArmed = false,
                child: SizedBox(
                  height: size,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    PulsingDot(color: colors.recording, size: 9),
                    const SizedBox(width: 4),
                    Text('Space'.tr, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colors.recording)),
                  ]),
                ),
              ),
      ),
    );
  }
}

/// Picks a recording for the one heard, or with [add] another take of the score.
Future<void> pickAudio(BuildContext context, EditorController c, {bool add = false}) async {
  final file = await openFile(acceptedTypeGroups: [audioTypes]);
  if (file == null) return;
  try {
    await (add ? c.addRecording(file.path) : c.loadAudio(file.path));
    if (context.mounted) await alignAdded(context, c);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn’t load the recording. {error}'.fill({'error': describeError(e)}))));
    }
  }
}

Future<void> pickMidi(BuildContext context, EditorController c) async {
  final file = await openFile(acceptedTypeGroups: [midiTypes]);
  if (file == null) return;
  try {
    final taken = await c.loadMidiTempo(file.path);
    if (context.mounted) showMidiWarpsTaken(context, c, taken);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn’t use the MIDI file. {error}'.fill({'error': describeError(e)}))));
    }
  }
}

/// After a recording is added: Align, when Settings say so ([SyncEditing.alignAdded]) and no
/// anchors are set yet (those tapped are never replaced unasked). Never for a score with no notes
/// to hear (a PDF's: its bars hold a stand-in note each, which Align would match the recording to).
Future<void> alignAdded(BuildContext context, EditorController c) async {
  if (c.anchors.alignAdded && c.hasNotes && !c.usesMidiTempo && (c.sync?.anchors.isEmpty ?? false)) await align(context, c);
}

/// Align: the anchors set by ear ([SyncEditing.align]), saying how many.
Future<void> align(BuildContext context, EditorController c) async {
  final String? message;
  try {
    final count = await c.anchors.align();
    message = count == null ? null : anchorsHeard(count);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn’t align. {error}'.fill({'error': describeError(e)}))));
    }
    return;
  }
  if (message != null && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// What Align says it did: [count] anchors set from the recording (none: the score wasn't heard
/// in it). A macro that sets them says so too.
String anchorsHeard(int count) => switch (count) {
      0 => 'Couldn’t hear the score in this recording.'.tr,
      1 => '1 anchor from the recording'.tr,
      _ => '{n} anchors from the recording'.fill({'n': count}),
    };

/// Says where the MIDI tempo map just read took its warps from ([EditorController.loadMidiTempo]),
/// when it took any, with Remove (one Undo step) for a file that plays straight through.
void showMidiWarpsTaken(BuildContext context, EditorController c, MidiWarpsTaken? taken) {
  if (taken == null) return;
  final map = c.midiTempo;
  final warps = (taken.count == 1 ? '1 warp' : '{n} warps').fill({'n': taken.count});
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    persist: false, // gone after its time: one with an action stays until it is pressed, the notices after it held up
    duration: const Duration(seconds: 10),
    content: Text(switch (taken.from) {
      MidiWarpsFrom.file => 'Kept {warps} from {file}'.fill({'warps': warps, 'file': taken.file}),
      MidiWarpsFrom.anchors => 'Kept {warps} from the anchors'.fill({'warps': warps}),
      MidiWarpsFrom.score => '{warps} from the score’s repeats'.fill({'warps': warps}),
    }),
    action: SnackBarAction(
      label: 'Remove'.tr,
      onPressed: () {
        if (c.midiTempo == map) c.setMidiWarps(const []);
      },
    ),
  ));
}

/// "Starts at": where bar 1 sounds in the recording (the blank time before the music).
class StartField extends StatefulWidget {
  const StartField({super.key, required this.controller});
  final EditorController controller;

  @override
  State<StartField> createState() => _StartFieldState();
}

class _StartFieldState extends State<StartField> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  /// What had the keyboard before the field took it (by a click, Tab or otherwise), given back on Enter.
  FocusNode? _before;

  void _track() {
    final now = FocusManager.instance.primaryFocus;
    if (now != _focus) _before = now;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_show);
    _focus.addListener(_focusChanged);
    FocusManager.instance.addListener(_track);
    _track();
    _show();
  }

  @override
  void didUpdateWidget(StartField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_show);
      widget.controller.addListener(_show);
      _show();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_show);
    FocusManager.instance.removeListener(_track);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Leaving the field (a click elsewhere, Tab) sets what was typed, as Enter does.
  void _focusChanged() {
    if (!_focus.hasFocus) _apply();
    _show();
  }

  void _apply() {
    final seconds = double.tryParse(_text.text), sync = widget.controller.sync;
    if (seconds != null && sync != null && _text.text != sync.startSeconds.toStringAsFixed(2)) {
      widget.controller.anchors.setStart(seconds);
    }
  }

  /// Shows the start as it is now, unless it is being typed.
  void _show() {
    final sync = widget.controller.sync;
    if (sync == null || _focus.hasFocus) return;
    final text = sync.startSeconds.toStringAsFixed(2);
    if (_text.text != text) _text.text = text;
  }

  /// Gives the keyboard back to what had it (the window, under its shortcuts); a bare unfocus
  /// would leave it on the route's scope, above them, and Space, T, ⌘Z… would stop working.
  void _leave() {
    final before = _before;
    if (before != null && before.context != null && before.canRequestFocus) {
      before.requestFocus();
    } else {
      _focus.unfocus();
    }
  }

  /// Escape: leaves the field as it was, keeping nothing typed (as the time readout does).
  void _cancel() {
    final sync = widget.controller.sync;
    if (sync != null) _text.text = sync.startSeconds.toStringAsFixed(2);
    _leave();
  }

  @override
  Widget build(BuildContext context) {
    return Tip(
      message: 'Silence before bar 1 (s)'.tr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(AppIcon.leadIn.of(context), size: 16, color: context.colors.textMuted),
        const SizedBox(width: 4),
        // Shaped as the time readout's field.
        SizedBox(
          width: 64,
          height: 26,
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
            child: TextField(
              controller: _text,
              focusNode: _focus,
              style: TextStyle(fontSize: 12.5, color: context.colors.text, fontFeatures: const [FontFeature.tabularFigures()]),
              textAlign: TextAlign.right,
              decoration: InputDecoration(
                isDense: true,
                suffixText: 's',
                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                enabledBorder: OutlineInputBorder(
                  borderRadius: AppStyle.of(context).radius(6),
                  borderSide: BorderSide(color: context.colors.line),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: AppStyle.of(context).radius(6),
                  borderSide: BorderSide(color: context.colors.accent),
                ),
              ),
              onSubmitted: (_) {
                _apply();
                _leave();
              },
            ),
          ),
        ),
      ]),
    );
  }
}

// MARK: - Painting

/// The box-selection band, drawn behind the anchors.
void _paintMarquee(Canvas canvas, Size size, EditorController c, AppColors colors, (double, double)? marquee) {
  if (marquee == null) return;
  final x0 = c.viewport.x(marquee.$1), x1 = c.viewport.x(marquee.$2);
  final rect = Rect.fromLTRB(math.min(x0, x1), 0, math.max(x0, x1), size.height);
  // As the Instruments tab draws its box.
  canvas.drawRect(rect, Paint()..color = colors.accentStrong.withValues(alpha: 0.08));
  canvas.drawRect(
    rect,
    Paint()
      ..style = PaintingStyle.stroke
      ..color = colors.accentStrong.withValues(alpha: 0.6),
  );
}

class _AnchorPainter extends CustomPainter {
  /// Its labels, laid out once.
  static final _labels = LabelCache();

  _AnchorPainter(this.c, this.colors, this.marquee, Listenable repaint) : super(repaint: repaint);
  final EditorController c;
  final AppColors colors;
  final ValueListenable<(double, double)?> marquee;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = c.anchors.tapArmed ? colors.recordingWash : colors.accentWash);
    canvas.drawLine(Offset(0, size.height - 0.5), Offset(size.width, size.height - 0.5), Paint()..color = colors.line);
    _paintMarquee(canvas, size, c, colors, marquee.value);
    final sync = c.sync!;
    final v = c.viewport;
    var lastLabelEnd = double.negativeInfinity;
    for (final (i, a) in sync.anchors.indexed) {
      final x = v.x(a.seconds);
      if (x < -20 || x > size.width + 20) continue;
      // The colour says whether it is selected; a warp says so by its ring and label.
      final selected = c.anchors.selected.contains(i);
      final color = selected ? colors.accentStrong : colors.accent;
      final y = size.height / 2 + 4;
      final diamond = Path()
        ..moveTo(x, y - 6)
        ..lineTo(x + 5, y)
        ..lineTo(x, y + 6)
        ..lineTo(x - 5, y)
        ..close();
      canvas.drawPath(diamond, Paint()..color = color);
      if (a.isWarp) {
        // A warp: ringed, and labelled with where it jumps to.
        final ring = Path()
          ..moveTo(x, y - 8)
          ..lineTo(x + 7, y)
          ..lineTo(x, y + 8)
          ..lineTo(x - 7, y)
          ..close();
        canvas.drawPath(
            ring,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2
              ..color = color);
      }
      // A label that would land on the last one drawn isn't drawn, nor laid out: a tapped piece
      // seen whole has hundreds of anchors, more than the labels kept.
      if (!selected && x <= lastLabelEnd + 3) continue;
      final label = a.isWarp
          ? '${c.beats.format(a.quarter, compact: true)}→${c.beats.format(a.jumpTo!, compact: true)}'
          : c.beats.format(a.quarter, compact: true);
      final tp = _labels.text(
          label,
          TextStyle(
            fontSize: 10.5,
            color: selected ? colors.accentStrong : a.isWarp ? colors.text : colors.textMuted,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ));
      if (selected || x - tp.width / 2 > lastLabelEnd + 3) {
        tp.paint(canvas, Offset(x - tp.width / 2, 1));
        lastLabelEnd = x + tp.width / 2;
      }
    }
  }

  @override
  bool shouldRepaint(_AnchorPainter old) => true;
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter(this.c, this.colors, this.marquee, Listenable repaint) : super(repaint: repaint);
  final EditorController c;
  final AppColors colors;
  final ValueListenable<(double, double)?> marquee;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.surface);
    final v = c.viewport;
    final sync = c.sync!;

    // Blank time before bar 1.
    final startX = v.x(sync.startSeconds);
    if (startX > 0) {
      canvas.drawRect(Rect.fromLTRB(0, 0, math.min(startX, size.width), size.height), Paint()..color = colors.grid.withValues(alpha: 0.6));
    }
    paintBarGrid(canvas, size, c, colors);

    final track = c.track;
    if (track != null) {
      final waveform = track.waveform;
      final mid = size.height / 2;
      final paint = Paint()
        ..color = colors.waveform
        ..strokeWidth = 1;
      final path = Path();
      for (var x = 0.0; x < size.width; x += 1) {
        final t0 = v.seconds(x), t1 = v.seconds(x + 1);
        if (t1 < 0 || t0 > track.length) continue;
        final h = math.max(0.5, math.sqrt(waveform.peak(math.max(0, t0), t1)) * (mid - 4));
        path
          ..moveTo(x + 0.5, mid - h)
          ..lineTo(x + 0.5, mid + h);
      }
      canvas.drawPath(path, paint..style = PaintingStyle.stroke);

      // Note onsets: small ticks, the targets taps and drags snap to.
      final onset = Paint()..color = colors.onset;
      final left = v.seconds(0), right = v.seconds(size.width);
      if ((right - left) < 120) {
        for (final o in waveform.onsets) {
          if (o < left || o > right) continue;
          final x = v.x(o);
          canvas.drawLine(Offset(x, 0), Offset(x, 5), onset);
        }
      }
    }

    // Anchors across the recording.
    for (final (i, a) in sync.anchors.indexed) {
      final x = v.x(a.seconds);
      if (x < 0 || x > size.width) continue;
      final width = a.isWarp ? 2.0 : 1.0; // a warp: where the score jumps
      canvas.drawRect(
        Rect.fromLTWH(x - width / 2, 0, width, size.height),
        Paint()
          ..color = c.anchors.selected.contains(i) ? colors.accentStrong : colors.accent.withValues(alpha: 0.7),
      );
    }
    _paintMarquee(canvas, size, c, colors, marquee.value);
  }

  @override
  bool shouldRepaint(_WaveformPainter old) => true;
}

/// The tempo lane's steps: start and end (seconds), beats a minute, and whether extrapolated
/// (before the first anchor or after the last), one per segment between anchors.
List<(double, double, double, bool)> _tempoSteps(EditorController c, double width) {
  final sync = c.sync!;
  final v = c.viewport;
  final anchors = sync.anchors;
  final steps = <(double, double, double, bool)>[];
  final end = math.max(c.playback.duration, v.seconds(width));
  // Quarter notes a minute → the meter's beats a minute, at the beat where [seconds] falls.
  double bpm(double quartersPerMinute, double seconds) {
    final q = sync.quarterAtSeconds(seconds).clamp(0.0, sync.totalQuarters);
    final beat = sync.beats.beatAt(q.toDouble());
    final length = beat.end - beat.start;
    return length > 1e-9 ? quartersPerMinute / length : quartersPerMinute;
  }

  void add(double s0, double s1, double quartersPerMinute, bool extrapolated) =>
      steps.add((s0, s1, bpm(quartersPerMinute, math.max(s0, 0)), extrapolated));
  if (anchors.length < 2) {
    final start = anchors.isEmpty ? sync.startSeconds : anchors.first.seconds;
    add(start, end, sync.defaultTempo, true);
  } else {
    add(v.seconds(0), anchors.first.seconds, sync.segmentTempo(0), true);
    for (var i = 0; i + 1 < anchors.length; i++) {
      add(anchors[i].seconds, anchors[i + 1].seconds, sync.segmentTempo(i), false);
    }
    add(anchors.last.seconds, end, sync.segmentTempo(anchors.length - 2), true);
  }
  return steps;
}

/// The tempo lane's height: beats a minute from [lo] (at the bottom margin) to [hi] (at the top).
@immutable
class _TempoScale {
  const _TempoScale(this.lo, this.hi, {required this.large});

  /// Fits the steps in view, at least 20 beats a minute apart.
  factory _TempoScale.fit(EditorController c, double width, {required bool large, List<(double, double, double, bool)>? steps}) {
    final bpms = [for (final s in steps ?? _tempoSteps(c, width)) s.$3];
    var lo = bpms.reduce(math.min), hi = bpms.reduce(math.max);
    if (hi - lo < 20) {
      final m = (hi + lo) / 2;
      lo = m - 10;
      hi = m + 10;
    }
    return _TempoScale(lo, hi, large: large);
  }

  final double lo, hi;
  final bool large;

  double get _margin => large ? 24.0 : 8.0;
  double get _top => large ? 30.0 : 14.0;

  double _scaledMargin(double height) => height >= 64 ? _margin : (_margin * height / 64).clamp(2.0, _margin);
  double _scaledTop(double height) => height >= 64 ? _top : (_top * height / 64).clamp(2.0, _top);
  double _span(double height) => math.max(1.0, height - _scaledMargin(height) - _scaledTop(height));

  double y(double bpm, Size size) => size.height - _scaledMargin(size.height) - (bpm - lo) / (hi - lo) * _span(size.height);
  double bpm(double y, Size size) => lo + (size.height - _scaledMargin(size.height) - y) / _span(size.height) * (hi - lo);
}

/// The tempo track: one step per segment between anchors (dashed where it is extrapolated), in
/// beats a minute as the time signature counts them (6/8: dotted crotchets).
///
/// [large]: a MIDI tempo map, filling the lanes: over the bars, each change marked with a dot
/// (larger when selected), on [scale] while it is held.
class _TempoPainter extends CustomPainter {
  /// Its labels, laid out once.
  static final _labels = LabelCache();

  _TempoPainter(this.c, this.colors, Listenable repaint, {this.large = false, this.scale})
      : super(repaint: repaint);
  final EditorController c;
  final AppColors colors;
  final bool large;
  final ValueListenable<_TempoScale?>? scale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final sync = c.sync!;
    final v = c.viewport;
    if (large) {
      canvas.drawRect(Offset.zero & size, Paint()..color = colors.surface);
      final startX = v.x(sync.startSeconds);
      if (startX > 0) {
        canvas.drawRect(Rect.fromLTRB(0, 0, math.min(startX, size.width), size.height), Paint()..color = colors.grid.withValues(alpha: 0.6));
      }
      paintBarGrid(canvas, size, c, colors);
    } else {
      canvas.drawRect(Offset.zero & size, Paint()..color = colors.accentWash);
      canvas.drawLine(const Offset(0, 0.5), Offset(size.width, 0.5), Paint()..color = colors.line);
    }

    final segments = _tempoSteps(c, size.width);
    final fit = scale?.value ?? _TempoScale.fit(c, size.width, large: large, steps: segments);
    double y(double bpm) => fit.y(bpm, size);

    final line = Paint()
      ..color = colors.accentStrong
      ..strokeWidth = large ? 2 : 1.5;
    final faint = Paint()
      ..color = colors.accent.withValues(alpha: 0.5)
      ..strokeWidth = 1.2;
    Offset? previous;
    for (final (s0, s1, bpm, extrapolated) in segments) {
      final x0 = v.x(s0), x1 = v.x(s1);
      if (x1 < 0 || x0 > size.width) {
        previous = Offset(x1, y(bpm));
        continue;
      }
      final yy = y(bpm);
      if (previous != null && !extrapolated) canvas.drawLine(previous, Offset(x0, yy), faint);
      if (extrapolated) {
        for (var x = x0; x < x1; x += 8) {
          canvas.drawLine(Offset(x, yy), Offset(math.min(x + 4, x1), yy), faint);
        }
      } else {
        canvas.drawLine(Offset(x0, yy), Offset(x1, yy), line);
      }
      if (x1 - x0 > 34) {
        final tp = _labels.text('${bpm.round()}', TextStyle(fontSize: large ? 11.5 : 10, color: extrapolated ? colors.textMuted : colors.text));
        tp.paint(canvas, Offset(math.max(x0, 0) + 4, yy - tp.height - 1));
      }
      previous = Offset(x1, yy);
    }
    if (c.midiTempo case final midi? when large) _paintMidi(canvas, size, midi, y);
  }

  /// A MIDI tempo map's warps (a line, labelled where it jumps from and to) and its changes (a
  /// dot each, larger when selected).
  void _paintMidi(Canvas canvas, Size size, MidiTempoMap midi, double Function(double bpm) y) {
    final sync = c.sync!, v = c.viewport;
    var lastLabelEnd = double.negativeInfinity;
    for (final a in sync.anchors) {
      final x = v.x(a.seconds);
      if (!a.isWarp || x < -40 || x > size.width + 40) continue;
      canvas.drawRect(Rect.fromLTWH(x - 1, 0, 2, size.height), Paint()..color = colors.accent.withValues(alpha: 0.7));
      final tp = _labels.text(
          '${c.beats.format(a.quarter, compact: true)}→${c.beats.format(a.jumpTo!, compact: true)}', TextStyle(fontSize: 10.5, color: colors.text));
      if (x + 4 > lastLabelEnd + 3) {
        tp.paint(canvas, Offset(x + 4, 3));
        lastLabelEnd = x + 4 + tp.width;
      }
    }
    final end = sync.anchors.last.seconds, placed = MidiInScore(midi, sync);
    for (final (i, t) in midi.tempos.indexed) {
      final seconds = sync.startSeconds + midi.secondsAt(t.quarter);
      if (seconds >= end) break;
      final x = v.x(seconds);
      if (x < -6 || x > size.width + 6) continue;
      final at = Offset(x, y(t.quartersPerMinute / placed.beatLength(t.quarter)));
      final selected = c.anchors.selectedTempo == i;
      if (selected) canvas.drawCircle(at, 6, Paint()..color = colors.surface);
      canvas.drawCircle(at, selected ? 4.5 : 3, Paint()..color = colors.accentStrong);
    }
  }

  @override
  bool shouldRepaint(_TempoPainter old) => true;
}
