import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart' show ChapterCue;

import '../app_colors.dart';
import '../l10n/l10n.dart';
import '../ui_kit.dart';

/// The primary circular play/pause button on the left of the floating transport bar.
class PlayPauseButton extends StatefulWidget {
  const PlayPauseButton({super.key, required this.playing, required this.onPressed});
  final bool playing;
  final VoidCallback onPressed;

  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton> {
  bool _hovered = false, _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tip = widget.playing ? 'Pause (Space)'.tr : 'Play (Space)'.tr;
    final fill = _pressed
        ? Color.lerp(colors.text, colors.surface, 0.22)!
        : _hovered
            ? Color.lerp(colors.text, colors.surface, 0.12)!
            : colors.text;
    return OverlaySemantics(
      child: Tooltip(
        message: tip,
        child: Semantics(
          button: true,
          label: tip,
          onTap: widget.onPressed,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => _pressed = true),
              onTapUp: (_) {
                setState(() => _pressed = false);
                widget.onPressed();
              },
              onTapCancel: () => setState(() => _pressed = false),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                curve: Curves.easeOutCubic,
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 140),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeIn,
                  child: Icon(
                    widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    key: ValueKey(widget.playing),
                    size: 20,
                    color: colors.surface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A compact 30x30 Refined icon button for the transport bar and drawer header.
/// [tooltip] is shown as given (plugins supply their own translated titles).
class TransportIconButton extends StatefulWidget {
  const TransportIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.iconSize = 18,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final double iconSize;

  @override
  State<TransportIconButton> createState() => _TransportIconButtonState();
}

class _TransportIconButtonState extends State<TransportIconButton> {
  bool _hovered = false, _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.onPressed != null;
    final fill = widget.selected
        ? colors.accentSoft
        : !enabled
            ? Colors.transparent
            : _pressed
                ? colors.text.withValues(alpha: dark ? 0.14 : 0.09)
                : _hovered
                    ? colors.text.withValues(alpha: dark ? 0.08 : 0.055)
                    : Colors.transparent;
    final ink = !enabled
        ? colors.textMuted.withValues(alpha: 0.4)
        : widget.selected
            ? colors.accentOn(colors.accentSoft, dark: dark)
            : (_hovered || _pressed)
                ? colors.text
                : Color.lerp(colors.text, colors.textMuted, 0.3)!;
    return OverlaySemantics(
      child: Tooltip(
        message: widget.tooltip,
        child: Semantics(
          button: true,
          enabled: enabled,
          selected: widget.selected,
          label: widget.tooltip,
          onTap: widget.onPressed,
          child: MouseRegion(
            cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
              onTapUp: enabled
                  ? (_) {
                      setState(() => _pressed = false);
                      widget.onPressed!();
                    }
                  : null,
              onTapCancel: () => setState(() => _pressed = false),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                curve: Curves.easeOutCubic,
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(7)),
                child: Icon(widget.icon, size: widget.iconSize, color: ink),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Custom sleek scrubber with hover-expandable track, chapter notches, and a floating time/chapter preview.
class TransportScrubber extends StatefulWidget {
  const TransportScrubber({
    super.key,
    required this.time,
    required this.start,
    required this.end,
    required this.playing,
    required this.chapters,
    required this.barColor,
    required this.onSeek,
    required this.onDragChanged,
    required this.formatClock,
  });

  final double time, start, end;
  final bool playing;
  final List<ChapterCue> chapters;
  final Color barColor;
  final ValueChanged<double> onSeek;
  final ValueChanged<bool> onDragChanged;
  final String Function(double seconds) formatClock;

  @override
  State<TransportScrubber> createState() => _TransportScrubberState();
}

class _TransportScrubberState extends State<TransportScrubber> {
  bool _hovered = false, _dragging = false;
  double? _hoverFraction;
  double _dragFraction = 0;

  double get _duration => math.max(0, widget.end - widget.start);

  double _fractionFor(double dx, double width) => width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);

  void _setDragging(bool dragging) {
    if (_dragging == dragging) return;
    setState(() => _dragging = dragging);
    widget.onDragChanged(dragging);
  }

  void _seekFraction(double fraction) {
    if (_duration <= 0) return;
    widget.onSeek(widget.start + fraction * _duration);
  }

  ChapterCue? _chapterAt(double seconds) {
    for (final c in widget.chapters) {
      if (seconds >= c.start - 1e-3 && seconds < c.end - 1e-3) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final duration = _duration;
    final currentFraction = duration > 0 ? ((widget.time - widget.start) / duration).clamp(0.0, 1.0) : 0.0;
    final shownFraction = _dragging ? _dragFraction : currentFraction;
    final active = _hovered || _dragging;
    final previewFraction = _dragging ? _dragFraction : _hoverFraction;
    final previewSeconds = previewFraction == null ? null : previewFraction * duration;
    final previewChapter = previewSeconds == null ? null : _chapterAt(previewSeconds);
    final activeColor = dark ? colors.accent : colors.accentStrong;
    final trackColor = colors.text.withValues(alpha: dark ? 0.16 : 0.12);
    final ghostColor = colors.text.withValues(alpha: dark ? 0.12 : 0.08);
    final knobOutline = dark ? RefinedGreys.dark500 : RefinedGreys.g300;
    final knobFill = dark ? RefinedGreys.dark100 : Colors.white;
    final targetHeight = active ? 5.0 : 3.0;
    final targetKnob = _dragging ? 6.5 : active ? 5.5 : (widget.playing ? 0.0 : 4.0);

    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      return Stack(clipBehavior: Clip.none, children: [
        Semantics(
          slider: true,
          value: widget.formatClock(widget.time - widget.start),
          increasedValue: duration > 0 ? widget.formatClock((widget.time + 5).clamp(widget.start, widget.end) - widget.start) : null,
          decreasedValue: duration > 0 ? widget.formatClock((widget.time - 5).clamp(widget.start, widget.end) - widget.start) : null,
          onIncrease: duration > 0 ? () => widget.onSeek((widget.time + 5).clamp(widget.start, widget.end)) : null,
          onDecrease: duration > 0 ? () => widget.onSeek((widget.time - 5).clamp(widget.start, widget.end)) : null,
          child: MouseRegion(
            cursor: duration > 0 ? SystemMouseCursors.click : MouseCursor.defer,
            onEnter: (e) => setState(() {
              _hovered = true;
              _hoverFraction = _fractionFor(e.localPosition.dx, width);
            }),
            onHover: (e) => setState(() => _hoverFraction = _fractionFor(e.localPosition.dx, width)),
            onExit: (_) => setState(() {
              _hovered = false;
              _hoverFraction = null;
            }),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              supportedDevices: const {
                PointerDeviceKind.mouse,
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
                PointerDeviceKind.invertedStylus,
                PointerDeviceKind.trackpad,
                PointerDeviceKind.unknown,
              },
              onTapDown: duration > 0
                  ? (d) {
                      final f = _fractionFor(d.localPosition.dx, width);
                      _dragFraction = f;
                      _seekFraction(f);
                    }
                  : null,
              onHorizontalDragStart: duration > 0
                  ? (d) {
                      _dragFraction = _fractionFor(d.localPosition.dx, width);
                      _setDragging(true);
                      _seekFraction(_dragFraction);
                    }
                  : null,
              onHorizontalDragUpdate: duration > 0
                  ? (d) {
                      setState(() => _dragFraction = _fractionFor(d.localPosition.dx, width));
                      _seekFraction(_dragFraction);
                    }
                  : null,
              onHorizontalDragEnd: (_) => _setDragging(false),
              onHorizontalDragCancel: () => _setDragging(false),
              child: SizedBox(
                height: 32,
                width: double.infinity,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: targetHeight),
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOutCubic,
                  builder: (context, trackHeight, _) => TweenAnimationBuilder<double>(
                    tween: Tween(end: targetKnob),
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    builder: (context, knobRadius, _) => CustomPaint(
                      painter: _ScrubberPainter(
                        progress: shownFraction,
                        hover: _hovered && !_dragging ? _hoverFraction : null,
                        trackHeight: trackHeight,
                        knobRadius: knobRadius,
                        activeColor: activeColor,
                        trackColor: trackColor,
                        ghostColor: ghostColor,
                        knobFill: knobFill,
                        knobOutline: knobOutline,
                        notchColor: widget.barColor,
                        notches: [
                          if (duration > 0)
                            for (final c in widget.chapters)
                              if (c.start > 0 && c.start < duration) (c.start / duration).clamp(0.0, 1.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (previewSeconds != null && duration > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 48,
            child: IgnorePointer(
              child: Align(
                alignment: Alignment((previewFraction! * 2 - 1).clamp(-1.0, 1.0), 1.0),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: math.min(260.0, math.max(80.0, width))),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: dark ? RefinedGreys.dark800 : RefinedGreys.g900.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(7),
                      border: dark ? Border.all(color: Colors.white.withValues(alpha: 0.12)) : null,
                      boxShadow: const [BoxShadow(color: Color(0x28000000), blurRadius: 10, offset: Offset(0, 3))],
                    ),
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(
                          text: widget.formatClock(previewSeconds),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: dark ? RefinedGreys.dark100 : Colors.white,
                          ),
                        ),
                        if (previewChapter != null)
                          TextSpan(
                            text: ' · ${previewChapter.name}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w400,
                              color: dark ? RefinedGreys.dark400 : RefinedGreys.g300,
                            ),
                          ),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

class _ScrubberPainter extends CustomPainter {
  const _ScrubberPainter({
    required this.progress,
    required this.hover,
    required this.trackHeight,
    required this.knobRadius,
    required this.activeColor,
    required this.trackColor,
    required this.ghostColor,
    required this.knobFill,
    required this.knobOutline,
    required this.notchColor,
    required this.notches,
  });

  final double progress;
  final double? hover;
  final double trackHeight, knobRadius;
  final Color activeColor, trackColor, ghostColor, knobFill, knobOutline, notchColor;
  final List<double> notches;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2, r = trackHeight / 2;
    final track = RRect.fromRectAndRadius(Rect.fromLTWH(0, cy - r, size.width, trackHeight), Radius.circular(r));
    canvas.save();
    canvas.clipRRect(track);
    canvas.drawRect(track.outerRect, Paint()..color = trackColor);
    if (hover case final h? when h > progress) {
      canvas.drawRect(Rect.fromLTWH(size.width * progress, cy - r, size.width * (h - progress), trackHeight), Paint()..color = ghostColor);
    }
    canvas.drawRect(Rect.fromLTWH(0, cy - r, size.width * progress, trackHeight), Paint()..color = activeColor);
    if (notches.isNotEmpty) {
      final notch = Paint()..color = notchColor;
      for (final f in notches) {
        final x = (size.width * f).clamp(2.0, math.max(2.0, size.width - 2.0));
        canvas.drawRect(Rect.fromLTWH(x - 0.75, cy - r, 1.5, trackHeight), notch);
      }
    }
    canvas.restore();

    if (knobRadius > 0.2) {
      final cx = (size.width * progress).clamp(knobRadius, math.max(knobRadius, size.width - knobRadius)).toDouble();
      final center = Offset(cx, cy);
      canvas.drawCircle(
        center.translate(0, 0.8),
        knobRadius,
        Paint()
          ..color = const Color(0x2E000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
      );
      canvas.drawCircle(center, knobRadius, Paint()..color = knobFill);
      canvas.drawCircle(
        center,
        knobRadius - 0.5,
        Paint()
          ..color = knobOutline
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(_ScrubberPainter old) =>
      old.progress != progress ||
      old.hover != hover ||
      old.trackHeight != trackHeight ||
      old.knobRadius != knobRadius ||
      old.activeColor != activeColor ||
      old.trackColor != trackColor ||
      old.ghostColor != ghostColor ||
      old.knobFill != knobFill ||
      old.knobOutline != knobOutline ||
      old.notchColor != notchColor ||
      !listEquals(old.notches, notches);
}

/// Mute button with an expandable mini volume slider on desktop widths.
class VolumeControl extends StatefulWidget {
  const VolumeControl({
    super.key,
    required this.volume,
    required this.muted,
    required this.showSlider,
    required this.onToggleMute,
    required this.onVolumeChanged,
    required this.onActiveChanged,
  });

  final double volume;
  final bool muted, showSlider;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<bool> onActiveChanged;

  @override
  State<VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<VolumeControl> {
  bool _hovered = false, _dragging = false;

  void _updateActive() => widget.onActiveChanged(_dragging || (_hovered && widget.showSlider));

  @override
  void didUpdateWidget(VolumeControl old) {
    super.didUpdateWidget(old);
    if (old.showSlider && !widget.showSlider && (_hovered || _dragging)) {
      _hovered = _dragging = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onActiveChanged(false);
      });
    }
  }

  @override
  void dispose() {
    if (_hovered || _dragging) {
      _hovered = _dragging = false;
      widget.onActiveChanged(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final effective = widget.muted ? 0.0 : widget.volume;
    final icon = effective <= 0
        ? Icons.volume_off_rounded
        : effective < 0.5
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded;
    final tip = effective <= 0 ? 'Unmute'.tr : 'Mute'.tr;
    final open = widget.showSlider && (_hovered || _dragging);
    const sliderWidth = 72.0;

    return MouseRegion(
      onEnter: (_) {
        if (_hovered) return;
        setState(() => _hovered = true);
        _updateActive();
      },
      onExit: (_) {
        if (!_hovered) return;
        setState(() => _hovered = false);
        _updateActive();
      },
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        TransportIconButton(icon: icon, tooltip: tip, onPressed: widget.onToggleMute, iconSize: 18),
        if (widget.showSlider)
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: open ? sliderWidth : 0,
            height: 30,
            clipBehavior: Clip.hardEdge,
            decoration: const BoxDecoration(),
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: sliderWidth,
              maxWidth: sliderWidth,
              child: Semantics(
                slider: true,
                label: 'Volume'.tr,
                value: '${(effective * 100).round()}%',
                increasedValue: '${((effective + 0.1).clamp(0.0, 1.0) * 100).round()}%',
                decreasedValue: '${((effective - 0.1).clamp(0.0, 1.0) * 100).round()}%',
                onIncrease: () => widget.onVolumeChanged((effective + 0.1).clamp(0.0, 1.0)),
                onDecrease: () => widget.onVolumeChanged((effective - 0.1).clamp(0.0, 1.0)),
                child: Padding(
                  padding: const EdgeInsets.only(left: 4, right: 6),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => widget.onVolumeChanged((d.localPosition.dx / (sliderWidth - 10)).clamp(0.0, 1.0)),
                    onHorizontalDragStart: (d) {
                      setState(() => _dragging = true);
                      _updateActive();
                      widget.onVolumeChanged((d.localPosition.dx / (sliderWidth - 10)).clamp(0.0, 1.0));
                    },
                    onHorizontalDragUpdate: (d) => widget.onVolumeChanged((d.localPosition.dx / (sliderWidth - 10)).clamp(0.0, 1.0)),
                    onHorizontalDragEnd: (_) {
                      setState(() => _dragging = false);
                      _updateActive();
                    },
                    onHorizontalDragCancel: () {
                      setState(() => _dragging = false);
                      _updateActive();
                    },
                    child: SizedBox(
                      height: 30,
                      width: sliderWidth - 10,
                      child: CustomPaint(
                        painter: _ScrubberPainter(
                          progress: effective.clamp(0.0, 1.0),
                          hover: null,
                          trackHeight: 3,
                          knobRadius: _dragging ? 5.0 : 4.2,
                          activeColor: dark ? colors.accent : colors.accentStrong,
                          trackColor: colors.text.withValues(alpha: dark ? 0.16 : 0.12),
                          ghostColor: Colors.transparent,
                          knobFill: dark ? RefinedGreys.dark100 : Colors.white,
                          knobOutline: dark ? RefinedGreys.dark500 : RefinedGreys.g300,
                          notchColor: Colors.transparent,
                          notches: const [],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Compact Refined segmented switch with natural-width items (or equal expanded items in the drawer).
class CompactSegmented<T> extends StatelessWidget {
  const CompactSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand = false,
    this.height = 28,
    this.horizontalPadding = 9,
    this.fontSize = 12,
  });

  final List<({T value, String label})> segments;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool expand;
  final double height, horizontalPadding, fontSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: height,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: colors.text.withValues(alpha: dark ? 0.08 : 0.045),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.line),
      ),
      child: Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, children: [
        for (final segment in segments)
          if (expand)
            Expanded(child: _CompactSegmentItem(segment: segment, selected: segment.value == selected, onTap: () => onChanged(segment.value), padding: horizontalPadding, fontSize: fontSize))
          else
            _CompactSegmentItem(segment: segment, selected: segment.value == selected, onTap: () => onChanged(segment.value), padding: horizontalPadding, fontSize: fontSize),
      ]),
    );
  }
}

class _CompactSegmentItem<T> extends StatefulWidget {
  const _CompactSegmentItem({
    required this.segment,
    required this.selected,
    required this.onTap,
    required this.padding,
    required this.fontSize,
  });

  final ({T value, String label}) segment;
  final bool selected;
  final VoidCallback onTap;
  final double padding, fontSize;

  @override
  State<_CompactSegmentItem<T>> createState() => _CompactSegmentItemState<T>();
}

class _CompactSegmentItemState<T> extends State<_CompactSegmentItem<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selected = widget.selected;
    final fill = selected
        ? (dark ? RefinedGreys.dark700 : Colors.white)
        : _hovered
            ? colors.text.withValues(alpha: dark ? 0.06 : 0.04)
            : Colors.transparent;
    final ink = selected ? colors.text : (_hovered ? colors.text : colors.textMuted);
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: widget.padding),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(6),
              border: selected ? Border.all(color: dark ? Colors.white.withValues(alpha: 0.12) : colors.line) : null,
              boxShadow: selected && !dark ? const [BoxShadow(color: Color(0x12000000), blurRadius: 2, offset: Offset(0, 1))] : null,
            ),
            child: Text(
              widget.segment.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: widget.fontSize, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: ink, height: 1.1),
            ),
          ),
        ),
      ),
    );
  }
}
