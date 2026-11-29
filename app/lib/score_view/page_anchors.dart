part of '../score_view.dart';

/// A PDF's page takes anchors while the Audio tab shows its sync set by hand
/// ([SyncEditing.onPage]): ⌥-click a place on the music, or right-click it ▸ Anchor Here, and it
/// sounds at the playhead's time (⇧↑/↓ then move it a staff space along the page, ←/→ nudge it
/// in time); a tick at the frame's top marks each anchor's place ([_AnchorTicks]). A PDF has no
/// notes and its beats are a guess (its meter is the one typed at the import, or 4/4), so where
/// a thing is printed is the finest place there is. The names and the frozen zone at the left
/// cover music that has gone by: no place there is taken.
mixin _PageAnchors on State<ScoreView>, _AttachImage {
  /// Whether the page takes anchors now: the Audio tab showing a PDF's sync set by hand, the
  /// score in its place.
  bool get _pinning => c.tab == BottomTab.audio && c.anchors.onPage && c.automation.scoreInPlace.value;

  /// [quarter] sounds at [seconds] (the playhead's time when not given); said when it can't.
  void _pin(double quarter, {double? seconds}) {
    if (c.anchors.pin(quarter, seconds: seconds) || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Pick a spot between the neighboring anchors.'.tr)));
  }

  /// The score quarter at view point [view] where the page takes anchors there now: on the
  /// music, right of the names and the frozen zone; null elsewhere.
  double? _pinPlace(Offset view, VideoFrame frame) {
    final scene = c.scene, curation = c.curation, time = c.playback.time.value;
    if (!_pinning || scene == null || curation == null || !frame.rect.contains(view)) return null;
    final x = frame.toLayout(view).dx;
    if (x < _musicLeft(scene, curation, frame)) return null;
    return scene.quarterAtFrameX(x, time, frame.layout);
  }

  /// Where the music starts at the playhead's time, in layout points: right of the names and
  /// the frozen zone.
  double _musicLeft(CuratedScene scene, Curation curation, VideoFrame frame) =>
      scene.renderer.musicLeftFor(scene.keyColumnAt(c.playback.time.value, curation, frame.layout));

  /// Whether the last press was an ⌥-click that pinned (or meant to): the gesture is its, so
  /// no image or spacer is dragged and no double click opens a dialog under it.
  bool _pinTook = false;

  /// ⌥-click on the music: the place pressed sounds at the playhead's time. True when it took
  /// the press.
  bool _pinPressed(PointerDownEvent e, VideoFrame frame) {
    final place = e.buttons == kPrimaryButton && HardwareKeyboard.instance.isAltPressed ? _pinPlace(e.localPosition, frame) : null;
    _pinTook = place != null;
    if (place != null) _pin(place);
    return _pinTook;
  }

  // The cursor is a cross while ⌥ is held over a page that takes anchors.
  Offset? _over;
  bool _crossed = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_keyed);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keyed);
    super.dispose();
  }

  /// (The keyboard says what is held before its handlers hear it.)
  bool _keyed(KeyEvent _) {
    if (mounted) _cross();
    return false; // only watching
  }

  /// The pointer is at [view] (view points; null: gone from the view).
  void _pinHover(Offset? view) {
    _over = view;
    _cross();
  }

  void _cross() {
    final over = _over, frame = _frame;
    final crossed = over != null && frame != null && HardwareKeyboard.instance.isAltPressed && _pinPlace(over, frame) != null;
    if (crossed != _crossed) setState(() => _crossed = crossed);
  }
}

/// Where each anchor is pinned on the page ([_PageAnchors]): a tick down from the frame's top at
/// its place, for the anchors of the pass sounding (a warp's at the place it arrives at in the
/// pass it ends, and at the place it goes on from in its own), the selected in the accent; over
/// the music only, not the names and the frozen zone.
class _AnchorTicks extends CustomPainter {
  _AnchorTicks(this.c, this.frame, this.colors) : super(repaint: Listenable.merge([c.playback.repaint, c, ?c.sync]));
  final EditorController c;
  final VideoFrame frame;
  final AppColors colors;

  static const _half = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final scene = c.scene, sync = c.sync, curation = c.curation;
    if (scene == null || sync == null || curation == null) return;
    final time = c.playback.time.value, pass = sync.passAt(time), selected = c.anchors.selected;
    final musicLeft = scene.renderer.musicLeftFor(scene.keyColumnAt(time, curation, frame.layout));
    final r = frame.rect;
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(r.left + musicLeft * frame.scale, r.top, r.right, r.bottom));
    for (final (i, a) in sync.anchors.indexed) {
      // A warp's time is the pass it goes on in (see SyncMap.passAt).
      final k = sync.passAt(a.seconds);
      final place = k == pass ? a.departure : a.isWarp && k - 1 == pass ? a.quarter : null;
      if (place == null) continue;
      final x = r.left + scene.frameXAtQuarter(place, time, frame.layout) * frame.scale;
      if (x < r.left - _half || x > r.right + _half) continue;
      canvas.drawPath(
        Path()
          ..moveTo(x - _half, r.top)
          ..lineTo(x + _half, r.top)
          ..lineTo(x, r.top + 1.5 * _half)
          ..close(),
        Paint()..color = selected.contains(i) ? colors.accentStrong : colors.textMuted,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AnchorTicks old) => old.c != c || old.frame.rect != frame.rect || old.frame.scale != frame.scale || old.colors != colors;
}
