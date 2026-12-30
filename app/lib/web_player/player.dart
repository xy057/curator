import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart';

import '../app_colors.dart';
import '../key_bindings.dart';
import '../l10n/l10n.dart';
import '../player_map_paint.dart';
import '../scene_views.dart';
import '../ui_kit.dart';
import '../video_frame.dart';
import '../web_page.dart';
import 'page_api.dart';
import 'page_audio.dart';
import 'page_fullscreen.dart';
import 'page_loader.dart';
import 'player_controls.dart';
import 'playing_page.dart';

/// A page: the score scrolling as it is heard, the transport floating at the foot (hidden while
/// it plays and the pointer rests), and what the export left the viewer to choose, in a side
/// panel. What plays and shows is a [PlayingPage]'s; the page's plugins ([plugins]) are answered
/// by a [PageApi], and what they add (buttons, options, keys, room at the edges) shows here.
class PagePlayer extends StatefulWidget {
  const PagePlayer(this.loaded, {super.key, required this.audioFor, this.fullscreen, this.plugins});

  final LoadedPage loaded;

  /// The sound of a recording ([WebRecording.audio], beside the page; null: silent).
  final PageAudio Function(String? file) audioFor;

  /// Full-screen mode for the page; null when the host provides none.
  final PageFullscreen? fullscreen;

  /// Starts the page's plugins ([WebPage.plugins]) over the api, and gives what tells them of
  /// what happens; null (or giving null): the page runs none.
  final Future<PageListener?> Function(PageApi api)? plugins;

  @override
  State<PagePlayer> createState() => _PagePlayerState();
}

class _PagePlayerState extends State<PagePlayer> with SingleTickerProviderStateMixin {
  late final PlayingPage _c = PlayingPage(widget.loaded, audioFor: widget.audioFor)..addListener(_changed);
  late final PageApi _api = PageApi(_c)
    ..addListener(_changed)
    ..onMessage = _message
    ..onShowOptions = (() => _scaffold.currentState?.openEndDrawer());
  late final Ticker _ticker = createTicker((_) => _c.tick());
  final _scaffold = GlobalKey<ScaffoldState>();

  bool _barHovered = false, _scrubbing = false, _volumeActive = false, _drawerOpen = false;

  LoadedPage get _loaded => widget.loaded;
  WebPage get _page => _loaded.page;
  WebRecording get _heard => _c.heard;

  /// Where the frame is in the player's own room (the window less what plugins' panels take).
  Rect _frame = Rect.zero;

  @override
  void initState() {
    super.initState();
    widget.fullscreen?.addListener(_changed);
    _ticker.start();
    if (widget.plugins case final start? when _page.plugins.isNotEmpty) {
      start(_api).then((listener) {
        if (mounted) _c.listener = listener;
      });
    }
  }

  @override
  void didUpdateWidget(PagePlayer old) {
    super.didUpdateWidget(old);
    if (old.fullscreen != widget.fullscreen) {
      old.fullscreen?.removeListener(_changed);
      widget.fullscreen?.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.fullscreen?.removeListener(_changed);
    _ticker.dispose();
    _api.dispose();
    _c.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  void _syncPinned() => _c.controlsPinned = _barHovered || _scrubbing || _volumeActive || _drawerOpen;

  void _message(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final dark = Theme.of(context).brightness == Brightness.dark;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 78),
        elevation: 6,
        duration: const Duration(seconds: 3),
        backgroundColor: dark ? RefinedGreys.dark800 : RefinedGreys.g900.withValues(alpha: 0.94),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: dark ? Colors.white.withValues(alpha: 0.1) : Colors.transparent),
        ),
        content: Text(text, style: TextStyle(fontSize: 13, color: dark ? RefinedGreys.dark100 : Colors.white)),
      ));
  }

  /// The frame is at [frame] in the player's room, [scale] of its points a layout point: the
  /// controller is told where that is in the window, once this frame is built (a plugin told
  /// of it may change what is being laid out).
  void _laidOut(Rect frame, double scale) {
    _frame = frame;
    final inWindow = frame.shift(Offset(_api.insets[0], _api.insets[1]));
    if (inWindow == _c.frame && scale == _c.frameScale) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _c.setFrame(inWindow, scale);
    });
  }

  /// A plugin's key first: it wins over the player's own.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _api.keys.isEmpty) return KeyEventResult.ignored;
    final id = switch (KeyChord.of(event)) { final chord? => _api.keys[chord], null => null };
    if (id == null) return KeyEventResult.ignored;
    _api.keyed(id);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final paper = ScorePaper.paper(brightness), ink = ScorePaper.ink(brightness);
    final [left, top, right, bottom] = _api.insets;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.arrowLeft): _Skip(-5),
        SingleActivator(LogicalKeyboardKey.arrowRight): _Skip(5),
        SingleActivator(LogicalKeyboardKey.keyM): _MuteIntent(),
        SingleActivator(LogicalKeyboardKey.keyF): _FullscreenIntent(),
      },
      child: Actions(
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            _c.woke();
            return _c.playPause();
          }),
          _Skip: CallbackAction<_Skip>(onInvoke: (s) {
            _c.woke();
            _c.seek(_c.time.value + s.seconds);
            return null;
          }),
          _MuteIntent: CallbackAction<_MuteIntent>(onInvoke: (_) {
            if (_c.hasAudio) {
              _c.woke();
              _c.toggleMute();
            }
            return null;
          }),
          _FullscreenIntent: CallbackAction<_FullscreenIntent>(onInvoke: (_) {
            if (widget.fullscreen?.supported == true) {
              _c.woke();
              widget.fullscreen!.toggle();
            }
            return null;
          }),
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: _key,
          // The room plugins' panels take is left as paper: their elements lie over it.
          child: ColoredBox(
            color: paper,
            child: Padding(
              padding: EdgeInsets.fromLTRB(left, top, right, bottom),
              child: LayoutBuilder(builder: (context, constraints) {
                final width = constraints.maxWidth;
                final pluginW = _api.buttons.fold<double>(0, (s, b) => s + (b.text != null ? 96 : 36));
                final viewSegments = _viewSegments().length;
                // Reserve room for scrubber + play/clock + expanded volume slider + view switch + plugins.
                final wide = width >= 460 + (viewSegments > 1 ? viewSegments * 76 : 0) + pluginW;
                final showVolumeSlider = width >= 560 + pluginW;
                final showDuration = width >= 460;
                final choices = _choices(context, showView: !wide);
                // If choices emptied while the drawer was open, Scaffold drops endDrawer without
                // firing onEndDrawerChanged(false): reset drawer state so plugins and auto-hide recover.
                if (_drawerOpen && choices.isEmpty) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || !_drawerOpen) return;
                    _drawerOpen = false;
                    _syncPinned();
                    _c.listener?.call('options', {'open': false});
                  });
                }
                return Scaffold(
                  key: _scaffold,
                  backgroundColor: paper,
                  onEndDrawerChanged: (open) {
                    _drawerOpen = open;
                    _syncPinned();
                    _c.listener?.call('options', {'open': open});
                  },
                  endDrawer: choices.isEmpty ? null : _optionsDrawer(context, width, choices),
                  body: MouseRegion(
                    onHover: (_) => _c.woke(),
                    child: GestureDetector(
                      onTapUp: (tap) {
                        _c.woke();
                        final at = tap.localPosition - _frame.topLeft;
                        if (!_c.clicked(at.dx, at.dy)) _c.playPause();
                      },
                      child: Stack(children: [
                        Positioned.fill(child: _c.shows == PageShows.map ? _playerMap(context) : _score(paper, ink)),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: _controls(
                            context,
                            hasChoices: choices.isNotEmpty,
                            wide: wide,
                            showVolumeSlider: showVolumeSlider,
                            showDuration: showDuration,
                          ),
                        ),
                      ]),
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }

  Widget _score(Color paper, Color ink) => LayoutBuilder(builder: (context, constraints) {
        final ratio = _page.ratio, dpr = MediaQuery.devicePixelRatioOf(context);
        final frame = ratio == null ? VideoFrame.fill(constraints.biggest) : VideoFrame.fit(constraints.biggest, ratio, devicePixelRatio: dpr);
        _laidOut(frame.rect, frame.scale);
        return Stack(children: [
          Positioned.fromRect(
            rect: frame.rect,
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.infinite,
                painter: _ScorePainter(_c, frame.scale, dpr, paper, ink, Directionality.of(context)),
              ),
            ),
          ),
        ]);
      });

  Widget _playerMap(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
        const padding = EdgeInsets.fromLTRB(16, 16, 16, 84); // over the controls
        _laidOut(padding.deflateRect(Offset.zero & constraints.biggest), 1);
        return Padding(
          padding: padding,
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size.infinite,
              painter: PlayerMapPainter(map: _c.map!, pulses: _c.mapPulses, time: _c.time, aspect: _page.ratio, textDirection: Directionality.of(context)),
            ),
          ),
        );
      });

  bool get _hasViewSwitch => (_c.map != null || _c.hasRows) && _page.view.open;

  List<({PageShows value, String label})> _viewSegments() => [
        if (_c.follows) (value: PageShows.views, label: 'Auto'.tr),
        // A MIDI project's score is its rows of notes, named as the app names them.
        (value: PageShows.score, label: _loaded.score.isRoll ? 'MIDI View'.tr : 'Score'.tr),
        if (_c.hasRows) (value: PageShows.midi, label: 'MIDI View'.tr),
        if (_c.map != null) (value: PageShows.map, label: 'Player Map'.tr),
      ];

  Widget _controls(
    BuildContext context, {
    required bool hasChoices,
    required bool wide,
    required bool showVolumeSlider,
    required bool showDuration,
  }) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fullscreen = widget.fullscreen;
    final showFullscreen = fullscreen != null && fullscreen.supported;
    final showViewInBar = wide && _hasViewSwitch;
    final hasRightControls = _c.hasAudio || showViewInBar || _api.buttons.isNotEmpty || showFullscreen || hasChoices;
    final barBackground = dark ? RefinedGreys.dark800.withValues(alpha: 0.84) : Colors.white.withValues(alpha: 0.84);
    final barBorder = dark ? Colors.white.withValues(alpha: 0.10) : RefinedGreys.g200.withValues(alpha: 0.95);
    const barRadius = BorderRadius.all(Radius.circular(14));

    return ValueListenableBuilder(
      valueListenable: _c.controlsShown,
      builder: (context, shown, child) => AnimatedSlide(
        offset: shown ? Offset.zero : const Offset(0, 0.16),
        duration: Duration(milliseconds: shown ? 220 : 180),
        curve: shown ? Curves.easeOutCubic : Curves.easeIn,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: Duration(milliseconds: shown ? 220 : 180),
          curve: shown ? Curves.easeOutCubic : Curves.easeIn,
          child: IgnorePointer(ignoring: !shown, child: child),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: MouseRegion(
                onEnter: (_) {
                  _barHovered = true;
                  _syncPinned();
                },
                onExit: (_) {
                  _barHovered = false;
                  _syncPinned();
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {}, // a tap on the bar isn't one on the score
                  child: Stack(clipBehavior: Clip.none, children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: barRadius,
                          boxShadow: dark
                              ? const [BoxShadow(color: Color(0x66000000), blurRadius: 28, offset: Offset(0, 8))]
                              : const [
                                  BoxShadow(color: Color(0x14000000), blurRadius: 24, offset: Offset(0, 8)),
                                  BoxShadow(color: Color(0x0A000000), blurRadius: 4, offset: Offset(0, 1)),
                                ],
                        ),
                        child: ClipRRect(
                          borderRadius: barRadius,
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: barBackground,
                                borderRadius: barRadius,
                                border: Border.all(color: barBorder),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 48,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(children: [
                          PlayPauseButton(playing: _c.playing, onPressed: _c.playPause),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ValueListenableBuilder(
                              valueListenable: _c.time,
                              builder: (context, t, _) => Row(children: [
                                Expanded(
                                  child: TransportScrubber(
                                    time: t,
                                    start: _heard.start,
                                    end: _heard.end,
                                    playing: _c.playing,
                                    chapters: _c.chapters,
                                    barColor: dark ? RefinedGreys.dark800 : Colors.white,
                                    onSeek: _c.seek,
                                    onDragChanged: (dragging) {
                                      _scrubbing = dragging;
                                      _syncPinned();
                                    },
                                    formatClock: _clock,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(left: 10, right: 4),
                                  child: Text.rich(
                                    TextSpan(children: [
                                      TextSpan(
                                        text: _clock(t - _heard.start),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: colors.text,
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                      if (showDuration)
                                        TextSpan(
                                          text: ' / ${_clock(_heard.end - _heard.start)}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w400,
                                            color: colors.textMuted,
                                            fontFeatures: const [FontFeature.tabularFigures()],
                                          ),
                                        ),
                                    ]),
                                  ),
                                ),
                              ]),
                            ),
                          ),
                          if (hasRightControls)
                            Container(
                              width: 1,
                              height: 18,
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              color: colors.line,
                            ),
                          if (_c.hasAudio)
                            VolumeControl(
                              volume: _c.volume,
                              muted: _c.muted,
                              showSlider: showVolumeSlider,
                              onToggleMute: _c.toggleMute,
                              onVolumeChanged: (v) {
                                _c.volume = v;
                                if (v > 0 && _c.muted) {
                                  _c.muted = false;
                                } else if (v <= 0 && !_c.muted) {
                                  _c.muted = true;
                                }
                              },
                              onActiveChanged: (active) {
                                _volumeActive = active;
                                _syncPinned();
                              },
                            ),
                          if (showViewInBar)
                            Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: CompactSegmented<PageShows>(
                                segments: _viewSegments(),
                                selected: _c.shows,
                                onChanged: (s) => _c.shows = s,
                              ),
                            ),
                          for (final button in _api.buttons)
                            Padding(padding: const EdgeInsets.only(left: 2), child: _pluginButton(button)),
                          if (showFullscreen)
                            Padding(
                              padding: const EdgeInsets.only(left: 2),
                              child: TransportIconButton(
                                icon: fullscreen.active ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                                iconSize: 19,
                                tooltip: fullscreen.active ? 'Exit Full Screen'.tr : 'Enter Full Screen'.tr,
                                onPressed: fullscreen.toggle,
                              ),
                            ),
                          if (hasChoices)
                            Padding(
                              padding: const EdgeInsets.only(left: 2),
                              child: Builder(
                                builder: (context) => TransportIconButton(
                                  icon: Icons.tune_rounded,
                                  tooltip: 'Options'.tr,
                                  onPressed: () => Scaffold.of(context).openEndDrawer(),
                                ),
                              ),
                            ),
                        ]),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A plugin's button: its icon, else its text (or its name) as its face; its name is its tip.
  /// (The name is the plugin's, translated by it: never through `.tr`.)
  Widget _pluginButton(PageButton button) {
    final run = button.enabled ? () => _api.pressed(button.id) : null;
    if (pageIcons[button.icon] case final icon? when button.text == null) {
      return TransportIconButton(icon: icon, tooltip: button.title, selected: button.checked, onPressed: run);
    }
    return _PluginTextButton(label: button.text ?? button.title, tooltip: button.title, checked: button.checked, onPressed: run);
  }

  static String _clock(double seconds) {
    final s = seconds.clamp(0, double.infinity).floor();
    return '${s ~/ 60}:${'${s % 60}'.padLeft(2, '0')}';
  }

  Widget _optionsDrawer(BuildContext context, double viewportWidth, List<Widget> choices) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Drawer(
      width: math.min(320.0, viewportWidth * 0.88),
      backgroundColor: dark ? RefinedGreys.dark850 : RefinedGreys.g50,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      child: DecoratedBox(
        decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: colors.line))),
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              height: 48,
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: colors.line))),
              child: Row(children: [
                Expanded(
                  child: Text('Options'.tr, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: colors.text)),
                ),
                TransportIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Close'.tr,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                children: choices,
              ),
            ),
          ]),
        ),
      ),
    );
  }

  /// What the export left the viewer to choose, under the chapters to jump to; then what the
  /// page's plugins offer, each under its name.
  List<Widget> _choices(BuildContext context, {required bool showView}) {
    final colors = context.colors, edits = _loaded.edits;
    final hasCaptions = _c.extensions.captions.isNotEmpty;
    final chapters = _c.chapters;
    final sections = <Widget>[];
    void addHeading(String text) {
      sections.add(Padding(
        padding: EdgeInsets.only(top: sections.isEmpty ? 4 : 18, bottom: 8),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colors.textMuted)),
      ));
    }

    if (showView && _hasViewSwitch) {
      addHeading('View'.trIn('video'));
      sections.add(CompactSegmented<PageShows>(
        expand: true,
        segments: _viewSegments(),
        selected: _c.shows,
        onChanged: (s) => _c.shows = s,
      ));
    }
    if (chapters.isNotEmpty) {
      addHeading('Chapters'.tr);
      sections.add(ValueListenableBuilder(
        valueListenable: _c.time,
        builder: (context, t, _) => Column(children: [
          for (final cue in chapters)
            _ChapterTile(
              title: cue.name,
              time: _clock(cue.start),
              selected: t - _heard.start >= cue.start - 1e-3 && t - _heard.start < cue.end - 1e-3,
              onTap: () => _c.seek(_heard.start + cue.start),
            ),
        ]),
      ));
    }
    if (_page.recording.open && _page.recordings.length > 1) {
      addHeading('Recording'.tr);
      for (final (i, r) in _page.recordings.indexed) {
        sections.add(_RadioChoiceRow(
          label: r.label,
          selected: _c.recording == i,
          onTap: () => _c.pick(i),
        ));
      }
    }
    if (_page.speed.open) {
      addHeading('Speed'.tr);
      sections.add(Wrap(spacing: 6, runSpacing: 6, children: [
        for (final s in WebPage.speeds)
          _ChoicePill(label: '$s×', selected: _c.speed == s, onTap: () => _c.speed = s),
      ]));
    }
    if ((_page.captions.open && hasCaptions) || (_page.barNumbers.open && edits.barNumbers)) {
      addHeading('Show'.tr);
      if (_page.captions.open && hasCaptions) {
        sections.add(_SwitchRow(label: 'Captions'.tr, value: _c.captions, onChanged: (on) => _c.captions = on));
      }
      if (_page.barNumbers.open && edits.barNumbers) {
        sections.add(_SwitchRow(label: 'Bar numbers'.tr, value: _c.barNumbers, onChanged: (on) => _c.barNumbers = on));
      }
    }
    if (_page.instruments.open) {
      addHeading('Instruments'.tr);
      for (final part in _loaded.score.metadata.parts) {
        sections.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  edits.partNames[part.id]?.name ?? part.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: colors.text),
                ),
              ),
            ),
            CompactSegmented<PartShown>(
              height: 26,
              horizontalPadding: 7,
              fontSize: 11.5,
              segments: [
                (value: PartShown.curated, label: 'Auto'.tr),
                (value: PartShown.shown, label: 'Show'.tr),
                (value: PartShown.hidden, label: 'Hide'.tr),
              ],
              selected: _c.shown[part.id] ?? PartShown.curated,
              onChanged: (s) => _c.show(part.id, s),
            ),
          ]),
        ));
      }
    }
    for (final (i, option) in _api.options.indexed) {
      if (i == 0 || _api.options[i - 1].group != option.group) addHeading(option.group);
      sections.add(_pluginOption(context, option));
    }
    return sections;
  }

  /// A plugin's row of Options: a switch, a choice among its options, or something to do.
  Widget _pluginOption(BuildContext context, PageOption option) {
    final colors = context.colors;
    return switch (option.type) {
      'switch' => _SwitchRow(
          label: option.label,
          value: option.value == true,
          onChanged: option.enabled ? (on) => _api.changed(option.id, on) : null,
        ),
      'choice' => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(option.label, style: TextStyle(fontSize: 13, color: option.enabled ? colors.text : colors.textMuted)),
            ),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final choice in option.options)
                _ChoicePill(
                  label: choice.label,
                  selected: option.value == choice.value,
                  onTap: option.enabled ? () => _api.changed(option.id, choice.value) : null,
                ),
            ]),
          ]),
        ),
      _ => Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: OutlinedButton(onPressed: option.enabled ? () => _api.pressed(option.id) : null, child: Text(option.label)),
          ),
        ),
    };
  }
}

class _PluginTextButton extends StatefulWidget {
  const _PluginTextButton({required this.label, required this.tooltip, required this.checked, required this.onPressed});
  final String label, tooltip;
  final bool checked;
  final VoidCallback? onPressed;

  @override
  State<_PluginTextButton> createState() => _PluginTextButtonState();
}

class _PluginTextButtonState extends State<_PluginTextButton> {
  bool _hovered = false, _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.onPressed != null;
    final fill = widget.checked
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
        : widget.checked
            ? colors.accentOn(colors.accentSoft, dark: dark)
            : (_hovered || _pressed)
                ? colors.text
                : Color.lerp(colors.text, colors.textMuted, 0.2)!;
    return OverlaySemantics(
      child: Tooltip(
        message: widget.tooltip,
        child: Semantics(
          button: true,
          enabled: enabled,
          selected: widget.checked,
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
                height: 28,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(7),
                  border: widget.checked ? Border.all(color: colors.accent.withValues(alpha: dark ? 0.5 : 0.45)) : null,
                ),
                child: Text(widget.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: ink)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChapterTile extends StatefulWidget {
  const _ChapterTile({required this.title, required this.time, required this.selected, required this.onTap});
  final String title, time;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ChapterTile> createState() => _ChapterTileState();
}

class _ChapterTileState extends State<_ChapterTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selected = widget.selected;
    final fill = selected
        ? colors.accentSoft
        : _hovered
            ? colors.text.withValues(alpha: dark ? 0.06 : 0.045)
            : Colors.transparent;
    final ink = selected ? colors.accentOn(colors.accentSoft, dark: dark) : colors.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        button: true,
        selected: selected,
        onTap: widget.onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              curve: Curves.easeOutCubic,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(7)),
              child: Row(children: [
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: selected ? FontWeight.w600 : FontWeight.w400, color: ink),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  widget.time,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: selected ? ink.withValues(alpha: 0.85) : colors.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _RadioChoiceRow extends StatefulWidget {
  const _RadioChoiceRow({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_RadioChoiceRow> createState() => _RadioChoiceRowState();
}

class _RadioChoiceRowState extends State<_RadioChoiceRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selected = widget.selected;
    final accent = dark ? colors.accent : colors.accentStrong;
    final fill = selected
        ? colors.accentSoft.withValues(alpha: dark ? 0.55 : 0.75)
        : _hovered
            ? colors.text.withValues(alpha: dark ? 0.06 : 0.045)
            : Colors.transparent;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        selected: selected,
        onTap: widget.onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              curve: Curves.easeOutCubic,
              constraints: const BoxConstraints(minHeight: 32),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(7)),
              child: Row(children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: selected ? accent : (dark ? RefinedGreys.dark500 : RefinedGreys.g400), width: selected ? 4.5 : 1.5),
                    color: selected ? (dark ? colors.surface : Colors.white) : Colors.transparent,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                      color: colors.text,
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoicePill extends StatefulWidget {
  const _ChoicePill({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_ChoicePill> createState() => _ChoicePillState();
}

class _ChoicePillState extends State<_ChoicePill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selected = widget.selected;
    final enabled = widget.onTap != null;
    final fill = selected
        ? colors.accentSoft
        : !enabled
            ? Colors.transparent
            : _hovered
                ? colors.text.withValues(alpha: dark ? 0.06 : 0.045)
                : (dark ? RefinedGreys.dark800 : Colors.white);
    final ink = !enabled
        ? colors.textMuted.withValues(alpha: 0.45)
        : selected
            ? colors.accentOn(colors.accentSoft, dark: dark)
            : colors.text;
    final edge = selected ? colors.accent.withValues(alpha: dark ? 0.55 : 0.5) : colors.line;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            curve: Curves.easeOutCubic,
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(14), border: Border.all(color: edge)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(widget.label, style: TextStyle(fontSize: 12.5, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: ink)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.label, required this.value, required this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = onChanged != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? () => onChanged!(!value) : null,
      child: SizedBox(
        height: 34,
        child: Row(children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: enabled ? colors.text : colors.textMuted),
            ),
          ),
          AppSwitch(value: value, onChanged: onChanged),
        ]),
      ),
    );
  }
}

/// The icons a plugin's button may name (`Icon` in curator-web.d.ts).
const pageIcons = <String, IconData>{
  'play': Icons.play_arrow_rounded,
  'pause': Icons.pause_rounded,
  'stop': Icons.stop_rounded,
  'previous': Icons.skip_previous_rounded,
  'next': Icons.skip_next_rounded,
  'rewind': Icons.fast_rewind_rounded,
  'forward': Icons.fast_forward_rounded,
  'replay': Icons.replay_rounded,
  'loop': Icons.repeat_rounded,
  'shuffle': Icons.shuffle_rounded,
  'volume': Icons.volume_up_rounded,
  'mute': Icons.volume_off_rounded,
  'fullscreen': Icons.fullscreen_rounded,
  'exitFullscreen': Icons.fullscreen_exit_rounded,
  'link': Icons.link_rounded,
  'share': Icons.share_rounded,
  'copy': Icons.content_copy_rounded,
  'download': Icons.download_rounded,
  'info': Icons.info_outline_rounded,
  'help': Icons.help_outline_rounded,
  'settings': Icons.settings_rounded,
  'bookmark': Icons.bookmark_outline_rounded,
  'star': Icons.star_outline_rounded,
  'heart': Icons.favorite_outline_rounded,
  'search': Icons.search_rounded,
  'list': Icons.format_list_bulleted_rounded,
  'text': Icons.notes_rounded,
  'captions': Icons.closed_caption_outlined,
  'music': Icons.music_note_rounded,
  'piano': Icons.piano_rounded,
  'clock': Icons.schedule_rounded,
  'show': Icons.visibility_outlined,
  'hide': Icons.visibility_off_outlined,
  'zoomIn': Icons.zoom_in_rounded,
  'zoomOut': Icons.zoom_out_rounded,
  'close': Icons.close_rounded,
  'check': Icons.check_rounded,
  'add': Icons.add_rounded,
  'remove': Icons.remove_rounded,
  'more': Icons.more_horiz_rounded,
  'language': Icons.language_rounded,
};

class _Skip extends Intent {
  const _Skip(this.seconds);
  final double seconds;
}

class _MuteIntent extends Intent {
  const _MuteIntent();
}

class _FullscreenIntent extends Intent {
  const _FullscreenIntent();
}

class _ScorePainter extends CustomPainter {
  _ScorePainter(this.state, this.scale, this.devicePixelRatio, this.paper, this.ink, this.textDirection)
      // A PDF score's systems arrive as they are fetched: drawn again then.
      : super(repaint: Listenable.merge([state.time, ?state.loaded.score.pdf]));
  final PlayingPage state;

  /// View points a layout point ([VideoFrame.scale]): 1 when filling the window.
  final double scale;
  final double devicePixelRatio;
  final Color paper, ink;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // As the editor's preview: laid out at the frame's layout size, scaled to fit, showing the
    // views as the project has them (the score throughout, unless the viewer asks for them).
    canvas
      ..clipRect(Offset.zero & size)
      ..scale(scale);
    final s = state, time = s.time.value, end = s.heard.end, map = s.map;
    final views = s.shows == PageShows.views;
    // The score's notes in rows, where the viewer or a view of the lane's has the MIDI view.
    final rows = s.shows == PageShows.midi || (views && s.viewsRows) ? s.rowsScene : null;
    final only = s.shows == PageShows.midi ? SceneView.midi : SceneView.score;
    void draw(CuratedScene scene, Canvas canvas, Size layout) =>
        scene.paint(canvas, layout, time: time, curation: s.curation, devicePixelRatio: devicePixelRatio * scale, end: end, paper: paper, ink: ink);
    paintViews(
      canvas,
      size / scale,
      views ? s.timedViews.at(time) : (from: only, to: only, mix: 0.0),
      score: (canvas, layout) => draw(s.scene, canvas, layout),
      rows: rows == null ? null : (canvas, layout) => draw(rows, canvas, layout),
      map: !views || map == null ? null : (canvas, size) => PlayerMapPainter(map: map, pulses: s.mapPulses, time: s.time, textDirection: textDirection).paintAt(canvas, size, time),
      paper: paper,
      ink: ink,
      fade: s.scene.endFadeAt(time, end),
    );
  }

  @override
  bool shouldRepaint(_ScorePainter old) => true;
}
