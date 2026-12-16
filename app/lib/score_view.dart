import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart' show DragStartBehavior, PointerScrollEvent, PointerScrollInertiaCancelEvent, kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart' show CuratedScene, Curation, ExtensionRuntime, GraphNode, HorizontalSpacer, ScenePatch, VerticalSpacer;

import 'app_colors.dart';
import 'editor_controller.dart';
import 'edit_dialogs.dart';
import 'error_text.dart';
import 'image_patch.dart';
import 'lanes_common.dart' show DragEscape, SideSwipe, dragStart, isCommandPressed, isZoomModifierPressed;
import 'player_map_paint.dart';
import 'plugins/plugins.dart';
import 'scene_views.dart';
import 'spacer_dialogs.dart';
import 'ui_kit.dart';
import 'video_export.dart';
import 'l10n/l10n.dart';

part 'score_view/attach_image.dart';
part 'score_view/page_anchors.dart';
part 'score_view/spacer_handles.dart';

/// Where the context menu was opened: the patch, caption or spacer there, the score quarter and
/// staff spaces down, and where the page takes an anchor there ([_PageAnchors]), the playhead's
/// time then (null where it doesn't).
typedef _MenuAt = ({int? patch, int? caption, String? spacer, int? gap, double quarter, double top, double? pinAt});

/// The curated score preview, drawn by CuratedScene.paint: a frame is a function of the
/// time alone, which video export reuses (CuratedScene.renderFrame, VideoExport). It shows
/// what the Video tab's View lane has at the time ([paintViews]): the score, the player map,
/// both, or a change between them (on the toolbar's MIDI View and Player Map too, while the
/// music plays: [AutomationEditing.playsViews]); images and spacers are put in and handled while the
/// score is in its place on the toolbar's Score page ([AutomationEditing.scoreInPlace]).
///
/// It shows the video's frame: its [aspectRatio], laid out like the video and scaled to fit
/// ([VideoFrame]), so resizing the window never changes what the score shows.
///
/// Double-click an instrument name to rename it (a text does nothing: editing the score's
/// texts is deprecated, see docs/architecture.md).
///
/// With Attach Image on (Project Settings ▸ Extensions), right-click adds an image (an SVG, PNG, GIF,
/// JPEG… file, or the clipboard's) where it was clicked; click one to select it, drag it to move it, drag a
/// corner to resize it; double-click it (or right-click ▸ Crop) and the handles crop it.
/// A file dropped on it is added as an image where it is dropped ([ScoreViewState.dropImage]).
///
/// Spacers (added in the bottom panel's Spacers lane) are outlined under the pointer: click one
/// to select it, drag it to move it, drag a handle to resize it ([_SpacerHandles]); double-click
/// one (or right-click it) to change or remove it. A horizontal one is the stretch it widens.
///
/// A sideways two-finger swipe scrubs: the score follows the fingers past the pointer, and glides
/// on after a flick ([SideSwipe]). A mouse's wheel scrubs too, turned either way.
///
/// With Captions on, right-click ▸ Add Caption… adds one from where it was clicked;
/// double-click the caption showing (or right-click it) to change or remove it.
class ScoreView extends StatefulWidget {
  const ScoreView({super.key, required this.controller, required this.aspectRatio});
  final EditorController controller;

  /// The video's width over its height: the frame shown.
  final double aspectRatio;

  @override
  State<ScoreView> createState() => ScoreViewState();
}

class ScoreViewState extends State<ScoreView> with _SpacerHandles, _AttachImage, _PageAnchors, SingleTickerProviderStateMixin {
  // MARK: Swiping

  /// Playing, the music waits for the swipe and its glide to be over ([Playback.scrub]).
  late final _swipe = SideSwipe(this, onMove: _swiped, onEnd: () => c.playback.endScrub());
  late final _dragEscape = DragEscape(_cancelActiveDrag);
  Timer? _wheelTimer;
  double _panScale = 1;
  bool _pinched = false;

  void _cancelActiveDrag() {
    if (_drag != null) {
      _drag = null;
      c.cancelEdit();
      return;
    }
    if (_spacerDrag case final sdrag?) {
      if (mounted) {
        setState(() => _spacerDrag = null);
      } else {
        _spacerDrag = null;
      }
      _spacerTick.value++;
      if (sdrag.vertical != null && sdrag.grip != _Grip.body) c.cancelEdit();
    }
  }

  @override
  void dispose() {
    _dragEscape.stop();
    if (_wheelTimer?.isActive ?? false) scheduleMicrotask(c.playback.endScrub);
    _wheelTimer?.cancel();
    _wheelTimer = null;
    final editing = _drag != null || (_spacerDrag != null && _spacerDrag!.vertical != null && _spacerDrag!.grip != _Grip.body);
    _drag = null;
    _spacerDrag = null;
    if (editing) scheduleMicrotask(c.endEdit);
    _swipe.dispose();
    super.dispose();
  }

  /// Moves the playhead so the score moves [dx] view points (left: on in time); false at either
  /// end of the piece.
  bool _swiped(double dx) {
    final frame = _frame;
    if (c.scene == null || frame == null) return false;
    final playback = c.playback, from = playback.time.value;
    playback.scrub(from - dx / _speedAt(from, frame));
    return playback.time.value != from;
  }

  /// A turn of a mouse's wheel scrubs: down (or to the right) moves on in time, the score going
  /// by as far as the wheel turned, as the lanes do under a sideways one. (A trackpad's swipe
  /// isn't a wheel: sideways it scrubs through [_swipe], up and down it does nothing.)
  void _wheel(PointerScrollEvent e) {
    final frame = _frame;
    final d = e.scrollDelta.dx.abs() >= e.scrollDelta.dy.abs() ? e.scrollDelta.dx : e.scrollDelta.dy;
    if (c.scene == null || frame == null || isZoomModifierPressed || d == 0) return;
    _swipe.stop();
    final playback = c.playback;
    playback.scrub(playback.time.value + d / _speedAt(playback.time.value, frame));
    _wheelTimer?.cancel();
    _wheelTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) c.playback.endScrub();
    });
  }

  /// How fast the score moves at [time], in view points a second (leftwards). Where it stands
  /// still (before the music, at rest after it) or jumps (a warp), a quarter of its average
  /// speed, so that a swipe still gets somewhere.
  double _speedAt(double time, VideoFrame frame) {
    // (As the MIDI view moves while the toolbar has it: its beats are as wide as each other.)
    final scene = (c.automation.rowsThroughout ? c.rowsScene : null) ?? c.scene!, size = frame.layout, end = math.max(1.0, c.playback.duration);
    double x(double t) => scene.frameXAtQuarter(0, t, size);
    const dt = 1 / 120;
    final slowest = math.max(1.0, (x(0) - x(end)) / end / 4);
    final speeds = [(x(time) - x(time + dt)) / dt, (x(time - dt) - x(time)) / dt].where((s) => s > slowest);
    return (speeds.isEmpty ? slowest : speeds.reduce(math.min)) * frame.scale;
  }

  void _onDoubleTap(TapDownDetails details, VideoFrame frame) {
    final scene = c.scene, curation = c.curation;
    if (scene == null || curation == null) return;
    // A double click whose first press pinned, or whose second is an ⌥-click on the music, is
    // the pin's (its down is heard before the Listener's, so [_pinTook] is still the first's).
    if (_pinTook || HardwareKeyboard.instance.isAltPressed && _pinPlace(details.localPosition, frame) != null) return;
    if (!frame.rect.contains(details.localPosition)) return;
    final p = frame.toLayout(details.localPosition);
    final size = frame.layout;

    if (_patchAt(p, frame) case final i?) {
      c.images.select(i, crop: !(c.images.selected == i && c.images.cropping));
      return;
    }
    if (_captionAt(p, frame) case final i?) {
      c.extensions.openCaption(i);
      return;
    }
    if (_gapAt(p, frame) case final i?) {
      showHorizontalSpacerDialog(context, c, i);
      return;
    }
    if (_spacerAt(p, frame) case final id?) {
      showVerticalSpacerDialog(context, c, id);
      return;
    }

    final partId = scene.partLabelAt(p, c.playback.time.value, curation, size);
    if (partId == null) return;
    // A shared staff's name follows its players' (renamed in their lanes).
    final part = c.score!.metadata.parts.where((x) => x.id == partId).firstOrNull;
    if (part != null) showRenameDialog(context, c, part);
  }

  // MARK: Context menu

  final _menu = MenuController();

  /// Where the context menu was opened: the patch, caption or spacer there, or the place a new
  /// image or caption goes.
  _MenuAt? _menuAt;

  /// The caption under [p] (layout points), when its text shows there.
  int? _captionAt(Offset p, VideoFrame frame) {
    final scene = c.scene, i = c.captions.enabled ? c.scene?.captionShowingAt(c.playback.time.value) : null;
    if (scene == null || i == null) return null;
    return scene.captionRect(i, frame.layout).inflate(6).contains(p) ? i : null;
  }
  void _openMenu(TapUpDetails d, VideoFrame frame) {
    final scene = c.scene;
    final extensions = c.extensions.menu('preview').isNotEmpty || c.extensions.menu('caption').isNotEmpty;
    final plugins = PluginScope.read(context)?.commandsWhere((command) => command.preview).isNotEmpty ?? false;
    final pins = _pinPlace(d.localPosition, frame) != null;
    if (!(c.images.enabled || extensions || plugins || pins) || scene == null || !frame.rect.contains(d.localPosition)) return;
    final p = frame.toLayout(d.localPosition);
    final hit = _patchAt(p, frame), caption = hit == null ? _captionAt(p, frame) : null;
    final gap = hit == null && caption == null ? _gapAt(p, frame) : null;
    final spacer = hit == null && caption == null && gap == null ? _spacerAt(p, frame) : null;
    if (hit != null && hit != c.images.selected) c.images.select(hit);
    final time = c.playback.time.value;
    setState(() => _menuAt = (
          patch: hit,
          caption: caption,
          spacer: spacer,
          gap: gap,
          quarter: scene.quarterAtFrameX(p.dx, time, frame.layout),
          top: p.dy / scene.style.staffSpace,
          pinAt: pins ? time : null,
        ));
    _menu.open(position: d.localPosition);
  }

  List<Widget> _menuItems() {
    final at = _menuAt;
    if (at == null) return const [];
    final patch = at.patch;
    if (patch != null) {
      if (patch >= c.images.patches.length) return const []; // removed (the menu is closing)
      final cropping = c.images.cropping && c.images.selected == patch;
      return [
        MenuItemButton(onPressed: () => c.images.select(patch, crop: !cropping), child: Text((cropping ? 'Done' : 'Crop').tr)),
        CheckboxMenuButton(
          value: c.images.patches[patch].ink,
          onChanged: (on) => c.images.update(patch, c.images.patches[patch].copyWith(ink: on)),
          child: Text('Score Ink'.tr),
        ),
        MenuItemButton(
          onPressed: () => c.images.remove(patch),
          shortcut: const SingleActivator(LogicalKeyboardKey.backspace),
          child: Text('Remove'.tr),
        ),
      ];
    }
    if (at.caption case final i?) {
      if (i >= c.extensions.captions.length) return const [];
      // What its extension offers for it (Edit Caption…, Remove Caption).
      return [
        for (final (:runtime, :command) in c.extensions.menu('caption')) _command(runtime, command, i + 1),
      ];
    }
    if (at.gap case final i?) {
      if (i >= c.spacers.horizontal.length) return const [];
      return [
        MenuItemButton(onPressed: () => showHorizontalSpacerDialog(context, c, i), child: Text('Edit Spacer…'.tr)),
        MenuItemButton(onPressed: () => c.spacers.removeHorizontal(i), child: Text('Remove Spacer'.tr)),
      ];
    }
    if (at.spacer case final id?) {
      if (c.spacers.verticalOf(id) == null) return const [];
      return [
        MenuItemButton(onPressed: () => showVerticalSpacerDialog(context, c, id), child: Text('Edit Spacer…'.tr)),
        MenuItemButton(onPressed: () => c.spacers.removeVertical(id), child: Text('Remove Spacer'.tr)),
      ];
    }
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    final others = [
      if (c.images.enabled) ...[
        MenuItemButton(onPressed: () => _addFromFile(at), child: Text('Add Image…'.tr)),
        MenuItemButton(
          onPressed: () => _paste(at),
          shortcut: SingleActivator(LogicalKeyboardKey.keyV, meta: mac, control: !mac),
          child: Text('Paste'.tr),
        ),
      ],
      // What the extensions offer for the place clicked (Add Caption…).
      for (final (:runtime, :command) in c.extensions.menu('preview')) _command(runtime, command, at.quarter),
      // And what plugins put here (app.command's `preview`), given the place too.
      if (PluginScope.read(context) case final plugins?)
        for (final entry in plugins.commandsWhere((command) => command.preview))
          MenuItemButton(onPressed: plugins.actionOf(entry, [at.quarter]), child: Text(plugins.titleOf(entry))),
    ];
    return [
      // A PDF's page in the Audio tab: the place clicked sounds at the playhead's time.
      if (at.pinAt case final time?) ...[
        MenuItemButton(onPressed: () => _pin(at.quarter, seconds: time), child: Text('Anchor Here'.tr)),
        if (others.isNotEmpty) const Divider(height: 1),
      ],
      ...others,
    ];
  }

  /// An extension's command as a menu item: greyed out while its `enabled` says no for [at]
  /// (the place clicked, or the caption's index).
  Widget _command(ExtensionRuntime runtime, GraphNode command, Object at) => MenuItemButton(
        onPressed: c.extensions.canRun(runtime, command, at) ? () => runtime.fire(command.id, 'run', args: [at]) : null,
        child: Text(switch (command.props['title']) { final String title => runtime.translate(title), _ => '' }),
      );
  @override
  Widget build(BuildContext context) => Select(
        listenable: c,
        select: () => (
          score: c.score, // and with it the scene
          images: c.images.enabled,
          selected: c.images.selected,
          cropping: c.images.cropping,
          patches: c.images.patches,
          captions: c.captions.enabled,
          captionList: c.extensions.captions,
          spacers: c.spacers.vertical,
          gaps: c.spacers.horizontal,
          reengraving: c.isReengraving,
          onPage: c.tab == BottomTab.audio && c.anchors.onPage,
        ),
        builder: (context, _) => ValueListenableBuilder(
          valueListenable: c.automation.scoreInPlace,
          builder: (context, inPlace, _) => _view(context, inPlace: inPlace),
        ),
      );

  Widget _view(BuildContext context, {required bool inPlace}) {
    return LayoutBuilder(builder: (context, constraints) {
      final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
      final frame = VideoFrame.fit(constraints.biggest, widget.aspectRatio, devicePixelRatio: devicePixelRatio);
      _frame = frame;
      final colors = context.colors;
      final panning = inPlace && (c.images.enabled || c.spacers.enabled) || _drag != null || _spacerDrag != null;
      return Stack(children: [
        Positioned.fill(child: ColoredBox(color: colors.surface)),
        Positioned.fromRect(
          rect: frame.rect,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(border: Border.all(color: colors.line)),
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _ScorePainter(c, devicePixelRatio, colors, scale: frame.scale, textDirection: Directionality.of(context)),
                size: Size.infinite,
              ),
            ),
          ),
        ),
        if (inPlace && c.spacers.enabled && (c.spacers.vertical.isNotEmpty || c.spacers.horizontal.isNotEmpty))
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _SpacerOverlay(this, frame, colors))),
          ),
        if (_pinning)
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _AnchorTicks(c, frame, colors))),
          ),
        if (inPlace && c.images.enabled && c.images.selected != null)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: _PatchOverlay(c, frame, colors, devicePixelRatio: devicePixelRatio)),
            ),
          ),
        Positioned.fill(
          // Kept as the overlay above comes and goes: rebuilt, it would drop a drag under way.
          key: const ValueKey('pointer'),
          child: MenuAnchor(
            controller: _menu,
            menuChildren: _menuItems(),
            child: MouseRegion(
              cursor: _drag?.grip.cursor ?? _spacerDrag?.grip.cursor ?? (_crossed ? SystemMouseCursors.precise : _cursor),
              onHover: (e) {
                _pinHover(e.localPosition);
                _onHover(e, frame);
              },
              onExit: (_) {
                _pinHover(null);
                _spacerLeft();
                if (_cursor != MouseCursor.defer) setState(() => _cursor = MouseCursor.defer);
              },
              child: Listener(
                behavior: HitTestBehavior.translucent, // the detector below has no child to hit
                onPointerDown: (e) {
                  _swipe.press();
                  if (!_pinPressed(e, frame)) _onPointerDown(e, frame);
                },
                onPointerSignal: (e) => switch (e) {
                  PointerScrollInertiaCancelEvent() => _swipe.stop(),
                  PointerScrollEvent() => _wheel(e),
                  _ => null,
                },
                onPointerPanZoomStart: (e) {
                  _panScale = 1;
                  _pinched = false;
                  if (!isZoomModifierPressed) _swipe.start(e);
                },
                onPointerPanZoomUpdate: (e) {
                  if (e.scale != _panScale) {
                    _panScale = e.scale;
                    _pinched = true;
                    _swipe.stop();
                  } else if (isZoomModifierPressed) {
                    _pinched = true;
                    _swipe.stop();
                  } else if (!_pinched) {
                    _swipe.update(e);
                  }
                },
                onPointerPanZoomEnd: (_) => _pinched || isZoomModifierPressed ? _swipe.stop() : _swipe.end(),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  supportedDevices: kDragDevices, // a swipe over an image or a spacer doesn't move it
                  dragStartBehavior: DragStartBehavior.down, // a drag takes what was pressed, not what the slop reached
                  onDoubleTapDown: inPlace ? (d) => _onDoubleTap(d, frame) : null,
                  onDoubleTap: inPlace ? () {} : null,
                  onSecondaryTapUp: inPlace ? (d) => _openMenu(d, frame) : null,
                  // Kept while a drag lasts: Attach Image turned off under it, its end still comes.
                  onPanStart: panning
                      ? (d) {
                          if (_pinTook) return; // an ⌥-click's: it pinned an anchor
                          _onPanStart(d, frame);
                          if (_drag == null) _spacerPanStart(d, frame);
                          if (_drag != null || _spacerDrag != null) _dragEscape.start();
                        }
                      : null,
                  onPanUpdate: panning
                      ? (d) => _spacerDrag != null ? _spacerPanUpdate(d, frame) : _onPanUpdate(d, frame)
                      : null,
                  onPanEnd: panning
                      ? (_) {
                          _dragEscape.stop();
                          _onPanEnd();
                          _spacerPanEnd();
                        }
                      : null,
                  onPanCancel: panning
                      ? () {
                          _dragEscape.stop();
                          _onPanEnd();
                          _spacerPanEnd(commit: false);
                        }
                      : null,
                ),
              ),
            ),
          ),
        ),
        // Engraving again, or a PDF score's pages for what is shown still being read.
        Positioned(
          right: 12,
          top: 10,
          child: ListenableBuilder(
            listenable: c.score?.pdf ?? const _Never(),
            builder: (context, _) {
              final text = c.isReengraving
                  ? 'Engraving…'
                  : (c.score?.pdf?.isWaiting ?? false)
                      ? 'Loading pages…'
                      : null;
              if (text == null) return const SizedBox.shrink();
              return Row(children: [
                const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 6),
                Text(text.tr, style: TextStyle(fontSize: 12, color: context.colors.textMuted)),
              ]);
            },
          ),
        ),
      ]);
    });
  }
}

class _ScorePainter extends CustomPainter {
  _ScorePainter(this.controller, this.devicePixelRatio, this.colors, {required this.scale, required this.textDirection})
      // A PDF score's staves arrive a system at a time: each is drawn as it comes.
      : super(repaint: Listenable.merge([controller.playback.repaint, ?controller.score?.pdf]));
  final EditorController controller;
  final double devicePixelRatio;
  final AppColors colors;

  /// View points a layout point ([VideoFrame.scale]): 1 when filling the view.
  final double scale;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final scene = controller.scene, curation = controller.curation;
    if (scene == null || curation == null || size.isEmpty) return;
    // Laid out at the frame's layout size, scaled to fit, as the export dialog's still is
    // (VideoExport.paintPreview).
    canvas
      ..clipRect(Offset.zero & size)
      ..scale(scale);
    final time = controller.playback.time.value, end = controller.playback.duration;
    final map = controller.playerMap.map, rows = controller.rowsScene;
    final mix = controller.automation.shown;
    void paint(CuratedScene scene, Canvas canvas, Size layout) => scene.paint(
          canvas,
          layout,
          time: time,
          curation: curation,
          // The frame's, even where a split draws it smaller: the renderer keeps its tiles for one
          // pixel ratio, and a change between views would draw them again every frame.
          devicePixelRatio: devicePixelRatio * scale,
          end: end,
          paper: colors.scorePaper,
          ink: colors.scoreInk,
        );
    paintViews(
      canvas,
      size / scale,
      mix,
      score: (canvas, layout) => paint(scene, canvas, layout),
      // The score's notes in rows (the MIDI view), once laid out: until then, the score.
      rows: rows == null ? null : (canvas, layout) => paint(rows, canvas, layout),
      map: map == null || !(mix.from.showsMap || mix.to.showsMap)
          ? null
          : (canvas, size) => PlayerMapPainter(map: map, pulses: controller.playerMap.pulses, time: controller.playback.time, textDirection: textDirection)
              .paintAt(canvas, size, time),
      paper: colors.scorePaper,
      ink: colors.scoreInk,
      fade: scene.endFadeAt(time, end),
    );
    // A PDF score's pages read a screenful ahead (after what is shown), so playing on finds them ready.
    scene.buffer(time, size / scale);
  }

  @override
  bool shouldRepaint(_ScorePainter old) =>
      old.controller != controller ||
      old.devicePixelRatio != devicePixelRatio ||
      old.scale != scale ||
      old.textDirection != textDirection ||
      old.colors.scorePaper != colors.scorePaper ||
      old.colors.scoreInk != colors.scoreInk;
}

/// A listenable that never says anything (no PDF score to listen to).
class _Never implements Listenable {
  const _Never();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
