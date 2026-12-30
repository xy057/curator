import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show AppExitResponse;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show LicenseEntry, LicenseEntryWithLineBreaks, LicenseRegistry, ValueListenable, listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart';

import 'ai_providers.dart' show AiClient, AiModel;
import 'ai_settings.dart' show AiSettingsPage;
import 'ai_usage.dart';
import 'app_colors.dart';
import 'app_icons.dart';
import 'app_menus.dart';
import 'app_settings.dart';
import 'attacca_version.dart';
import 'audio_panel.dart';
import 'bottom_panel.dart';
import 'controller_settings.dart';
import 'daw_follow_dialog.dart';
import 'daw_link.dart';
import 'cura_bar.dart';
import 'cura_code.dart' show CuraCodeKinds, CuraCodeRuns;
import 'cura_mcp.dart';
import 'dialog_kit.dart';
import 'downloader.dart' show DownloadCancel, DownloadException;
import 'edit_dialogs.dart';
import 'editor_controller.dart';
import 'editor_toolbar.dart';
import 'error_text.dart';
import 'extensions/extensions_dialog.dart';
import 'export_dialog.dart';
import 'file_names.dart';
import 'home_screen.dart';
import 'key_bindings.dart';
import 'macros.dart';
import 'l10n/l10n.dart';
import 'lilypond.dart';
import 'lilypond_dialog.dart';
import 'lilypond_editor.dart';
import 'media_converter.dart';
import 'notices.dart';
import 'phrase_search_window.dart';
import 'pdf_ai_model_dialog.dart';
import 'player_map_view.dart';
import 'plugins/bundled.dart';
import 'plugins/plugin_actions.dart';
import 'plugins/plugins.dart';
import 'pdf_import.dart';
import 'project_document.dart';
import 'project_archive.dart' show ChangedOnDisk;
import 'project_file.dart';
import 'project_state.dart' show LilyPondProject;
import 'project_tabs.dart';
import 'remote_ai.dart';
import 'score_editor.dart';
import 'score_replacement.dart';
import 'score_view.dart';
import 'scratch_space.dart';
import 'settings_dialog.dart';
import 'panel_bar.dart';
import 'toolbar_customize.dart';
import 'toolbar_layout.dart';
import 'ui_kit.dart';
import 'updater.dart';
import 'video_export.dart';
import 'web_export_dialog.dart';
import 'window_chrome.dart';
import 'extensions/bundled.dart';

/// The files the app was started with (Windows: Open with ▸ Curator, a file dropped on
/// curator.exe, a command line; macOS hands them over as it opens them instead: [WindowChrome]).
var _launchFiles = const <String>[];

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isMacOS) _launchFiles = [for (final a in arguments) if (!a.startsWith('-') && FileSystemEntity.isFileSync(a)) a];
  // Clear out what earlier runs left behind (a crash can't clean up after itself).
  final keep = ScratchSpace.session.path;
  unawaited(Isolate.run(() => ScratchSpace.sweep(keep: keep)).catchError((_) {}));
  FontResources.workDirectory = ScratchSpace.folder('fonts').path; // metrics of fonts not bundled
  LicenseRegistry.addLicense(bundledLicenses);
  final (settings, usage, _, _, _) =
      await (AppSettings.load(), AiUsage.load(), _loadStrings(), BundledExtensions.load(rootBundle), BundledPlugins.load(rootBundle)).wait;
  RemoteAi.hidden = settings.aiHidden; // as AppSettings.load set it, before the keys were read
  AiUsage.shared = usage;
  AiClient.onUse = usage.add; // every request asking a model, counted where it leaves
  final plugins = await Plugins.load(settings);
  if (settings.rememberWindow) await WindowChrome.restoreFrame(settings.windowFrame);
  final updater = Updater(channel: settings.updateChannel);
  if (settings.checkForUpdates) unawaited(updater.check());
  runApp(CuratedScoreApp(
      settings: settings,
      updater: updater,
      plugins: plugins,
      dawLink: AttaccaPlugIns.supported ? DawLink.shared : null,
      curaMcp: CuraMcpServer(settings)));
}

/// The interface's languages: each translations file the bundle has.
Future<void> _loadStrings() async {
  var assets = const <String>[];
  try {
    assets = (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
  } on Object catch (e) {
    debugPrint('Couldn’t list the translations: $e');
  }
  await Strings.load(assets, rootBundle.loadString);
}

/// [locale] where Flutter's own text (menus, the licence page) has it, else English.
Locale _materialLocale(Locale locale) =>
    GlobalMaterialLocalizations.delegates.every((d) => d.isSupported(locale)) ? locale : const Locale('en');

/// The licences of what is bundled and pub doesn't list, which go with it: Curator's own (the
/// GPL), the fonts', those of the libraries shipped compiled (Verovio and PDFium, each with what
/// is built into it; what flutter_soloud builds in beside its own: SoLoud, the Xiph.Org codecs,
/// PFFFT, Signalsmith), and Basic Pitch's (Align's model). Read only when asked for (Settings ▸
/// About ▸ Licenses).
Stream<LicenseEntry> bundledLicenses() async* {
  for (final (package, file) in [
    ('Curator', 'assets/LICENSE.txt'),
    ('Material Symbols', 'assets/fonts/MaterialSymbols-LICENSE.txt'),
    ('IBM Plex Sans', 'assets/fonts/IBMPlexSans-OFL.txt'),
    ('Jost', 'assets/fonts/Jost-OFL.txt'),
    ('JetBrains Mono', 'assets/fonts/JetBrainsMono-OFL.txt'),
    for (final font in ['Bravura', 'Leland', 'Petaluma', 'Leipzig', 'Gootville', 'Academico'])
      (font, 'packages/score_engine/assets/fonts/$font-OFL.txt'),
    for (final library in ['Verovio', 'PDFium']) (library, 'packages/score_engine/assets/licenses/$library.txt'),
    ('flutter_soloud', 'assets/licenses/flutter_soloud.txt'), // beside its own, under its name
    ('Basic Pitch', 'assets/basic_pitch/LICENSE.txt'),
    ('Attacca', 'assets/daw_link/LICENSES.txt'), // the SDKs the DAW plug-in is built on
  ]) {
    yield LicenseEntryWithLineBreaks([package], await rootBundle.loadString(file));
  }
}

class CuratedScoreApp extends StatefulWidget {
  const CuratedScoreApp({super.key, this.settings, this.updater, this.plugins, this.dawLink, this.curaMcp});

  /// Stored preferences; in-memory defaults when not given (tests).
  final AppSettings? settings;

  /// The app's plugins (Settings ▸ Plugins); none added, kept nowhere, when not given (tests).
  final Plugins? plugins;

  /// Settings ▸ About; one that hasn't checked yet when not given (tests).
  final Updater? updater;

  /// Attacca's end here ([DawLink.shared]), listening while Settings say; none when not
  /// given (tests: no port opened, no discovery file written).
  final DawLink? dawLink;

  /// Cura's tools served to the user's own agent while Settings ▸ Cura ▸ Bring your own agent
  /// says; none when not given (tests: no port opened).
  final CuraMcpServer? curaMcp;

  @override
  State<CuratedScoreApp> createState() => _CuratedScoreAppState();
}

class _CuratedScoreAppState extends State<CuratedScoreApp> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final settings = widget.settings ?? AppSettings.memory();
  late final plugins = widget.plugins ?? Plugins(settings);

  // Appearance changes cross-fade: the theme changes at once, under a still of the window as it
  // was, which fades out. A lerped theme would rebuild every widget on every frame of the fade.
  final _windowKey = GlobalKey();
  final _before = ValueNotifier<ui.Image?>(null);
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 280))
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _showBefore(null);
    });
  late (Brightness, AccentColor, UiStyle, TextSize, UiDensity, AppLanguage) _appearance;

  (Brightness, AccentColor, UiStyle, TextSize, UiDensity, AppLanguage) get _currentAppearance => (
        switch (settings.themeMode) {
          ThemeMode.light => Brightness.light,
          ThemeMode.dark => Brightness.dark,
          ThemeMode.system => WidgetsBinding.instance.platformDispatcher.platformBrightness,
        },
        settings.accent,
        settings.uiStyle,
        settings.textSize,
        settings.density,
        settings.language.resolved,
      );

  @override
  void initState() {
    super.initState();
    Strings.use(settings.language);
    CuraCodeRuns.settings = settings;
    _appearance = _currentAppearance;
    settings.addListener(_appearanceChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangePlatformBrightness() => _appearanceChanged();

  @override
  void didChangeLocales(List<Locale>? locales) => _appearanceChanged(); // Language: System

  /// Before the window rebuilds in the new theme: a still of it as it is, to fade out over it.
  void _appearanceChanged() {
    final appearance = _currentAppearance;
    if (appearance == _appearance) return;
    final language = appearance.$6 != _appearance.$6;
    _appearance = appearance;
    appearanceChanging(); // before the window rebuilds in it
    if (language) _translate();
    if (settings.reduceMotion) return; // no cross-fade
    final boundary = _windowKey.currentContext?.findRenderObject() as _RenderStillBoundary?;
    final still = boundary?.still(View.of(context).devicePixelRatio);
    if (still == null) return;
    _showBefore(still);
    _fade.forward(from: 0);
  }

  /// Every widget built again in the new language: text is translated as it is built ([tr]), and
  /// most of the window is built once and kept (the page, its panels), so nothing else would ask.
  void _translate() {
    Strings.use(settings.language);
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    if (mounted) (context as Element).visitChildren(rebuild);
  }

  // Not a setState: only the still changes, and the rest of the window must not rebuild for it.
  void _showBefore(ui.Image? image) {
    final old = _before.value;
    _before.value = image;
    // Painted until the next frame; let go of it after that.
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    settings.removeListener(_appearanceChanged);
    WidgetsBinding.instance.removeObserver(this);
    _fade.dispose();
    _before.value?.dispose();
    _before.dispose();
    super.dispose();
  }

  // The same widget each build: a change of settings rebuilds only what reads them (or the theme).
  late final _home = AppWindow(settings: settings, updater: widget.updater, plugins: plugins, dawLink: widget.dawLink, curaMcp: widget.curaMcp);

  // Built once per accent, style, density and motion: a new ThemeData never equals the last (its extensions and button
  // styles compare by identity), so one per build would rebuild every widget that reads the
  // theme at any change of settings, each tick of a slider among them.
  (AccentColor, UiStyle, UiDensity, bool)? _themesFor;
  late ThemeData _light, _dark;

  void _buildThemes() {
    final key = (settings.accent, settings.uiStyle, settings.density, settings.reduceMotion);
    if (_themesFor == key) return;
    _themesFor = key;
    _light = AppColors.theme(accent: key.$1, brightness: Brightness.light, style: key.$2, density: key.$3, still: key.$4);
    _dark = AppColors.theme(accent: key.$1, brightness: Brightness.dark, style: key.$2, density: key.$3, still: key.$4);
  }

  @override
  Widget build(BuildContext context) {
    // Plugins too: the keys they give the app's commands reach every window.
    return ListenableBuilder(
      listenable: Listenable.merge([settings, plugins]),
      builder: (context, _) {
        _buildThemes();
        return MaterialApp(
          title: 'Curator',
          debugShowCheckedModeBanner: false,
          theme: _light,
          darkTheme: _dark,
          themeMode: settings.themeMode,
          themeAnimationDuration: Duration.zero,
          locale: _materialLocale(settings.language.locale),
          supportedLocales: {for (final l in AppLanguage.locales) _materialLocale(l)}.toList(),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          // The still fades over everything, open menus and dialogs too, and is part of the next still.
          // The keys as set (Settings ▸ Shortcuts) reach every window: tooltips name them.
          builder: (context, child) => PluginScope(
            plugins: plugins,
            child: KeyMapScope(
            keys: plugins.keysOver(settings.keys),
            // The macros reach every window too: a toolbar's buttons for them, by their names and icons.
            child: MacrosScope(
            macros: settings.macros,
            child: _StillBoundary(
              key: _windowKey,
              child: Stack(fit: StackFit.expand, children: [
                MediaQuery(
                  // Over the system's own text size (Windows has one).
                  data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(MediaQuery.textScalerOf(context).scale(1) * settings.textSize.scale),
                      disableAnimations: settings.reduceMotion || MediaQuery.disableAnimationsOf(context)),
                  // The LilyPond editor's code view (re_editor) is still built on package:flutter/material.dart,
                  // whose Theme and MaterialLocalizations aren't material_ui's: this gives it ours. Until it moves.
                  // ignore: deprecated_member_use
                  child: MaterialUiCompatibilityBridge(child: child!),
                ),
                ValueListenableBuilder(
                  valueListenable: _before,
                  builder: (context, before, _) => before == null
                      ? const SizedBox.shrink()
                      : IgnorePointer(
                          child: FadeTransition(
                            opacity: ReverseAnimation(CurvedAnimation(parent: _fade, curve: Curves.easeInOut)),
                            child: RawImage(image: before, fit: BoxFit.fill),
                          ),
                        ),
                ),
              ]),
            ),
            ),
            ),
          ),
          home: _home,
        );
      },
    );
  }
}

/// A repaint boundary that hands over what it last painted, even with a repaint pending (a click
/// on the theme switch has just left one).
class _StillBoundary extends RepaintBoundary {
  const _StillBoundary({super.key, super.child});

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) => _RenderStillBoundary();
}

class _RenderStillBoundary extends RenderRepaintBoundary {
  ui.Image? still(double pixelRatio) => switch (layer) {
        final OffsetLayer layer when hasSize =>
          withoutLeftOut(() => layer.toImageSync(Offset.zero & size, pixelRatio: pixelRatio)),
        _ => null,
      };
}

/// The window: Home and the projects open, a tab each ([ProjectTabs], shown once one is open).
/// The menus act on the tab showing; a project's tab keeps its editor as it was left while
/// another shows.
class AppWindow extends StatefulWidget {
  const AppWindow({super.key, this.settings, this.updater, this.plugins, this.dawLink, this.curaMcp});
  final AppSettings? settings;
  final Updater? updater;
  final Plugins? plugins;
  final DawLink? dawLink;
  final CuraMcpServer? curaMcp;

  @override
  State<AppWindow> createState() => _AppWindowState();
}

/// A project open in a tab.
class _OpenProject {
  _OpenProject(this.path)
      : lilypond = null,
        blank = false,
        label = ValueNotifier((name: stemOf(fileNameOf(path ?? sampleProjectAsset)), edited: false, path: path));

  /// A score written in the LilyPond editor (File ▸ New LilyPond Score…), as a new project.
  _OpenProject.lilypond(LilyPondEdit this.lilypond)
      : path = null,
        blank = false,
        label = ValueNotifier((name: stemOf(lilypond.source.name), edited: true, path: null));

  /// A blank score (File ▸ New Project), as a new project.
  _OpenProject.blank()
      : path = null,
        lilypond = null,
        blank = true,
        label = ValueNotifier((name: 'Untitled'.tr, edited: true, path: null));

  /// The project or score file it opened; null: the sample, a [lilypond] score, or a [blank] one.
  final String? path;

  /// The score written in the LilyPond editor it opened, in no file yet.
  final LilyPondEdit? lilypond;

  /// Whether it opened a blank score (File ▸ New Project).
  final bool blank;
  final key = GlobalKey<_ProjectPageState>();
  final messenger = GlobalKey<ScaffoldMessengerState>();
  final ValueNotifier<ProjectTabLabel> label;

  /// Closed: its tab is gone, its page kept (empty, out of sight) until the document has let go.
  bool closing = false;

  _ProjectPageState? get page => key.currentState;

  /// The file it is open from: its project's; a score's, opened as a project not saved yet (the
  /// score opened again shows that project, not a second one of it); or while it opens, the one
  /// it opens.
  String? get file => switch (page) {
        final page? when page.controller.score != null => page.document.path ?? path,
        _ => path,
      };

  bool get isSample => path == null && lilypond == null && !blank;
}

class _AppWindowState extends State<AppWindow> implements PluginWindow {
  late final settings = widget.settings ?? AppSettings.memory();
  late final updater = widget.updater ?? Updater(channel: settings.updateChannel);
  late final plugins = widget.plugins ?? Plugins(settings);
  late final _lifecycle = AppLifecycleListener(onExitRequested: _exitRequested);

  /// Every project open, those closing too (their pages stay until they have).
  final _projects = <_OpenProject>[];

  /// The tabs, in order.
  List<_OpenProject> get _tabs => [for (final p in _projects) if (!p.closing) p];

  /// The tab showing: a project, or null for Home.
  _OpenProject? _showing;

  final _windowMessenger = GlobalKey<ScaffoldMessengerState>();
  final _homeMessenger = GlobalKey<ScaffoldMessengerState>();
  final _homeKeys = FocusNode(debugLabel: 'Home shortcuts');

  /// The menus are built again when this changes: the project showing's state (see
  /// [_ProjectPageState._menusChanged]), or the tab showing.
  final _menus = ValueNotifier(0);
  late final _recent = ValueNotifier(settings.recentFiles);

  /// While a text field has the keyboard, Edit's items are off (see build).
  final _typing = ValueNotifier(false);

  /// Whether a file is dragged over Home.
  bool _dropping = false;

  static const _scoreExtensions = ['musicxml', 'xml', 'mxl'];
  /// What Open… takes: a project, a MusicXML score, and whatever Import… does.
  static XTypeGroup get _openableTypes => XTypeGroup(
        label: 'Projects and scores'.tr,
        extensions: [ProjectFile.extension, ..._scoreExtensions, ..._importableTypes.extensions!],
      );
  static const _scoreTypes = XTypeGroup(label: 'MusicXML', extensions: _scoreExtensions);
  static const _pdfTypes = XTypeGroup(label: 'PDF', extensions: ['pdf']);
  static const _lilyPondTypes = XTypeGroup(label: 'LilyPond', extensions: LilyPond.extensions);
  static XTypeGroup get _midiTypes => XTypeGroup(label: 'MIDI', extensions: MediaFormats.midi.toList());
  /// What Import… takes: a PDF to set out in its import, a LilyPond score for LilyPond to
  /// engrave, or a MIDI file to show as rows of its notes.
  static XTypeGroup get _importableTypes =>
      XTypeGroup(label: 'Scores'.tr, extensions: ['pdf', ...LilyPond.extensions, ...MediaFormats.midi]);
  /// What Replace… takes: a score file, a PDF to set out in its import, a LilyPond score, or a
  /// MIDI file.
  static XTypeGroup get _replaceableTypes =>
      XTypeGroup(label: 'Scores'.tr, extensions: [..._scoreExtensions, 'pdf', ...LilyPond.extensions, ...MediaFormats.midi]);
  static XTypeGroup get _projectTypes => XTypeGroup(label: 'Curator project'.tr, extensions: const [ProjectFile.extension]);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusChanged);
    settings.addListener(_settingsChanged);
    _ownAgent = settings.curaOwnAgent;
    _lifecycle; // start listening for Quit
    QuitGuards.count.addListener(_tellUnsaved);
    _listenForDaw();
    widget.dawLink?.addListener(_dawsChanged);
    widget.curaMcp?.attach(_agentProjects);
    updater.addListener(_launchCheckAnswered);
    WindowChrome.listenForOpenedFiles(
      (paths) => paths.forEach(_openFromSystem),
      onQuit: () async => await _exitRequested() == AppExitResponse.exit,
    );
    // Those it was started with, once: as the system's are opened.
    final launched = _launchFiles;
    _launchFiles = const [];
    launched.forEach(_openFromSystem);
    WindowChrome.showAppIcon(mascot: settings.mascotIcon);
    // Once, after the window's first frame, not when a video's background is first made
    // transparent. (Not an idle task: one waits while anything animates, re-arming a timer on
    // every turn of the event loop, which spun and, in widget tests, filled memory.)
    WidgetsBinding.instance.addPostFrameCallback((_) => CuratedScene.warmUp());
    // The plugins that are on start once the window is up: one may show something as it does.
    plugins.attach(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) plugins.start();
    });
    // The user's shortcuts the app's own commands have now (a newer version's), told of once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tellKeysTaken();
    });
    // An older Attacca installed is updated, a newer one told of, once the window can say so.
    if (widget.dawLink != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _tellNewerAttacca();
        unawaited(_updateAttacca(tell: true));
      });
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    settings.removeListener(_settingsChanged);
    widget.dawLink?.removeListener(_dawsChanged);
    widget.curaMcp?.detach();
    updater.removeListener(_launchCheckAnswered);
    plugins.detach(this);
    QuitGuards.count.removeListener(_tellUnsaved);
    _lifecycle.dispose();
    _homeKeys.dispose();
    _menus.dispose();
    _attaccaLine.dispose();
    _recent.dispose();
    _typing.dispose();
    for (final p in _projects) {
      p.label.dispose();
    }
    super.dispose();
  }

  /// Each of the user's shortcuts that one of the app's own commands has come to have ([AppSettings.keysTaken]),
  /// its command left with none: said until closed.
  void _tellKeysTaken() {
    String name(KeyCommand command) => command.label.tr.replaceFirst(RegExp(r'(…|\.\.\.)$'), '');
    for (final (:command, :key, :by) in settings.keysTaken) {
      _messenger?.showStanding(SnackBar(
        persist: true,
        showCloseIcon: true,
        content: Text('{key} is now {taker}’s shortcut, so {command} has none.'.fill({'key': key.label, 'taker': name(by), 'command': name(command)})),
      ));
    }
  }

  /// Whether no dialog is over the window (its route is the one showing).
  bool _free = true;

  /// Files the system asked to open (the Finder, the Dock) while a dialog was up: opened once
  /// it has gone. A tab shown under a dialog would leave the dialog, which belongs to the tab it
  /// was opened in, over another project.
  final _waiting = <String>[];

  void _openFromSystem(String path) => _free ? _openPath(path) : _waiting.add(path);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _free = ModalRoute.of(context)?.isCurrent ?? true;
    if (!_free || _waiting.isEmpty) return;
    final paths = [..._waiting];
    _waiting.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) paths.forEach(_openPath);
    });
  }

  void _settingsChanged() {
    _listenForDaw();
    _recent.value = settings.recentFiles;
    WindowChrome.showAppIcon(mascot: settings.mascotIcon);
    if (settings.tabBar != _tabBar) {
      setState(() => _tabBar = settings.tabBar);
      _menus.value++;
    }
    // The user's own agent on, Cura's harness goes: its bar, and Edit ▸ Cura… (Home's menus too).
    if (settings.curaOwnAgent != _ownAgent) {
      _ownAgent = settings.curaOwnAgent;
      if (_ownAgent) CuraBar.close();
      _menus.value++;
    }
  }

  /// Settings ▸ Cura ▸ Bring your own agent, as the menus were last built for it (set as the
  /// window starts, not when first read: that is after it changed).
  bool _ownAgent = false;

  /// The projects open as the user's own agent reaches them ([CuraMcpServer]): each tab's whose
  /// page is up, by the name its tab shows, over the host its own Cura has.
  List<CuraMcpProject> _agentProjects() => [
        for (final p in _tabs)
          if (p.page case final page?)
            (
              name: p.label.value.name,
              host: page._curaRun.host,
              showing: p == _showing,
              selected: () => page.mounted ? page._curaRun.selection : null,
              stop: page._curaRun.host.stop,
            ),
      ];

  /// Attacca: listening while Settings ▸ General ▸ DAW says so.
  void _listenForDaw() {
    final link = widget.dawLink;
    if (link == null) return;
    // (Either does nothing when it is so already, and waits for one under way: asked by what
    // Settings say now, not by whether it listens yet.)
    unawaited((settings.dawLink ? link.start() : link.stop()).catchError((Object e) {
      if (settings.dawLink && mounted) {
        _messenger?.showSnackBar(SnackBar(content: Text('Couldn’t listen for Attacca: {problem}'.fill({'problem': describeError(e)}))));
      }
    }));
  }

  /// The DAWs connected that were told of: unsupported and outdated tracked apart so an outdated
  /// plug-in (or Capturer connecting first) never suppresses the unsupported notice once its
  /// document arrives, and cleaned up when a DAW disconnects.
  final _unsupportedSeen = Expando<bool>();
  final _outdatedSeen = Expando<bool>();
  final _unsupportedPids = <int>{};
  final _outdatedPids = <int>{};

  /// File ▸ Attacca's first line as last shown ([_attaccaState]): the menus are built again
  /// when it changes, not at every word from a DAW (a region dragged sends one an edit).
  late final _attaccaLine = ValueNotifier(_attaccaState);

  /// The DAWs whose newer Attacca was looked at ([_tellNewerAttacca]): apart from [_outdatedSeen],
  /// as it is known at hello, before the documents that say whether the DAW is supported.
  final _newerSeen = Expando<bool>();

  void _dawsChanged() {
    _attaccaLine.value = _attaccaState;
    final sessions = widget.dawLink?.sessions ?? const <DawSession>[];
    final livePids = {for (final s in sessions) if (s.pid > 0) s.pid};
    _unsupportedPids.retainAll(livePids);
    _outdatedPids.retainAll(livePids);
    for (final session in sessions) {
      if (session.newer && _newerSeen[session] != true) {
        _newerSeen[session] = true;
        _tellNewerAttacca();
      }
      if (!session.supported && _unsupportedSeen[session] != true && !_unsupportedPids.contains(session.pid)) {
        _unsupportedSeen[session] = true;
        if (session.pid > 0) _unsupportedPids.add(session.pid);
        _messenger?.showSnackBar(SnackBar(content: Text(attaccaUnsupported(session.host))));
      }
      if (session.outdated && _outdatedSeen[session] != true && !_outdatedPids.contains(session.pid)) {
        _outdatedSeen[session] = true;
        if (session.pid > 0) _outdatedPids.add(session.pid);
        // An older Attacca: the one installed updated first (unless it is so already), so what is
        // said is to reopen the DAW, or, when it couldn't be, to update it in Settings.
        unawaited(_updateAttacca(tell: false).then((_) {
          if (mounted) _messenger?.showSnackBar(SnackBar(content: Text(attaccaOutdated(session))));
        }));
      }
    }
  }

  /// The Attacca this Curator bundles put in place of an older one installed
  /// ([AttaccaPlugIns.update]), by itself: at launch, and when a DAW connects with an older one.
  /// When [tell], says that it did, or why it couldn't (a DAW connecting says which it is in
  /// its own words: [attaccaOutdated]).
  Future<void> _updateAttacca({required bool tell}) async {
    String? said;
    try {
      if (await AttaccaPlugIns.update()) said = 'Attacca updated to {version}.'.fill({'version': '$attaccaVersion'});
    } on AttaccaInUse {
      said = 'Quit your DAW, then update Attacca in Settings ▸ General.'.tr;
    } catch (e) {
      said = 'Attacca couldn’t be updated: {problem}'.fill({'problem': describeError(e)});
    }
    if (tell && said != null && mounted) _messenger?.showSnackBar(SnackBar(content: Text(said)));
  }

  /// Whether a newer Attacca installed was told of: once while Curator runs.
  bool _newerAttaccaTold = false;

  /// A newer Attacca installed ([AttaccaPlugIns.newer]: a newer Curator put it there) is never
  /// changed by itself: said once, at launch or as a DAW connects with it, with Downgrade… to
  /// put this Curator's in its place, asked first ([confirmAttaccaDowngrade]).
  void _tellNewerAttacca() {
    if (_newerAttaccaTold || !AttaccaPlugIns.newer()) return;
    _newerAttaccaTold = true;
    _messenger?.showSnackBar(SnackBar(
      persist: false, // gone after its time: one with an action stays until it is pressed, the notices after it held up
      showCloseIcon: true,
      duration: const Duration(seconds: 10),
      content: Text('Attacca {installed} is newer than this Curator’s.'.fill({'installed': AttaccaPlugIns.installed() ?? ''})),
      action: SnackBarAction(label: 'Downgrade…'.tr, onPressed: _downgradeAttacca),
    ));
  }

  Future<void> _downgradeAttacca() async {
    if (!mounted || !AttaccaPlugIns.newer() || !await confirmAttaccaDowngrade(context, AttaccaPlugIns.installed() ?? '')) return;
    String said;
    try {
      final bytes = await AttaccaPlugIns.bundle();
      if (bytes == null) throw StateError('This build of Curator has no Attacca.'.tr);
      await AttaccaPlugIns.install(bytes);
      said = 'Attacca downgraded to {version}.'.fill({'version': '$attaccaVersion'});
    } on AttaccaInUse {
      said = 'Quit your DAW first.'.tr;
    } on StateError catch (e) {
      said = e.message;
    } catch (e) {
      said = describeError(e);
    }
    if (mounted) _messenger?.showSnackBar(SnackBar(content: Text(said)));
  }

  /// View ▸ Show / Hide Tab Bar ([AppSettings.tabBar]).
  late bool _tabBar = settings.tabBar;

  void _focusChanged() =>
      _typing.value = textFieldFocused;

  /// The check made at launch (Settings ▸ About ▸ Check at launch) says so when there is a
  /// newer version for this system, once (its Update… opens the update window); failures, and
  /// a release without this system's download, stay quiet. Later checks are the About page's to
  /// show.
  void _launchCheckAnswered() {
    final status = updater.status;
    if (status is UpdateIdle || status is UpdateChecking) return;
    updater.removeListener(_launchCheckAnswered);
    if (status is! UpdateAvailable || status.release.download == null || !mounted) return;
    _messenger?.showSnackBar(SnackBar(
      persist: false, // gone after its time: one with an action stays until it is pressed, the notices after it held up
      showCloseIcon: true,
      duration: const Duration(seconds: 10),
      content: Text('Curator {version} is available! ☆'.fill({'version': status.release.version})),
      action: SnackBarAction(label: 'Update…'.tr, onPressed: () => _update(status.release)),
    ));
  }

  /// The update window: what [release] brings, and its download.
  void _update(Release release) {
    if (mounted) showUpdate(context, updater, release);
  }

  /// Window-wide notices (startup warnings, Attacca, updates), visible regardless of which tab shows.
  ScaffoldMessengerState? get _messenger => _windowMessenger.currentState ?? (_showing?.messenger ?? _homeMessenger).currentState;

  void _snack(String message) => _messenger?.showSnackBar(SnackBar(content: Text(message.tr)));

  // MARK: What plugins act on

  /// The app's own commands as the menus last had them, by id: what a plugin's `app.run` does,
  /// and a toolbar's button that is one of them.
  Map<String, VoidCallback?> _commands = const {};

  /// What the menus are built again for; a project's toolbar too, after them (it is under them).
  late final _menuState = Listenable.merge([_recent, _menus, _typing, plugins, _attaccaLine]);

  @override
  Map<String, VoidCallback?> get commands => _commands;
  @override
  BuildContext? get dialogContext => mounted ? context : null;
  @override
  EditorController? get controller => switch (_showing?.page) { final page? when page.controller.score != null => page.controller, _ => null };
  @override
  PluginProject? get project => _showing == null ? null : _asPlugins(_showing!);
  @override
  List<PluginProject> get projects => [for (final p in _tabs) _asPlugins(p)];
  @override
  int? get showing => _showing == null ? null : _tabs.indexOf(_showing!);
  @override
  void showTab(int? index) => _show(index == null ? null : _tabs[index]);
  @override
  void open(String path) => _openPath(path);
  @override
  // In place of its own last line: a command chosen again and again (Next Mark) says where it is now.
  void message(String text) => _messenger?.showInPlace(SnackBar(content: Text(text)), kind: #message);

  static PluginProject _asPlugins(_OpenProject project) => (name: project.label.value.name, path: project.label.value.path, edited: project.label.value.edited);

  void _settings({String? page, String? search}) =>
      showSettingsDialog(context, settings, controller: _showing?.page?.controller, updater: updater, page: page, search: search);

  /// File ▸ Attacca's first line: the DAWs connected, else why none is.
  String get _attaccaState {
    if (!AttaccaPlugIns.supported) return 'OS not supported'.tr;
    final link = widget.dawLink;
    if (link == null || !link.listening) return 'Not Listening'.tr;
    // (An outdated Attacca said so: [DawSession.outdated].)
    final hosts = {for (final s in link.sessions) if (s.host.isNotEmpty) s.outdated ? '{daw} (outdated)'.fill({'daw': s.host}) : s.host};
    return hosts.isEmpty ? 'Not Connected'.tr : 'Connected: {daws}'.fill({'daws': hosts.join(', ')});
  }

  // MARK: Tabs

  void _show(_OpenProject? project) {
    if (project == _showing) return;
    // Before the rebuild, not in it: pausing tells the controller's listeners, a dialog's or
    // a floating window's among them, which aren't the page's to rebuild then.
    _showing?.page?._hide();
    setState(() => _showing = project);
    _menus.value++;
    plugins.emit('project.shown', [Plugins.projectTable(project == null ? null : _asPlugins(project))]);
    if (project == null) {
      WindowChrome.showDocument();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showing == null) _homeKeys.requestFocus();
      });
    }
  }

  /// Show Next / Previous Tab: [step] tabs on, Home before the first and after the last.
  void _step(int step) {
    final tabs = <_OpenProject?>[null, ..._tabs];
    _show(tabs[(tabs.indexOf(_showing) + step) % tabs.length]);
  }

  /// A tab dragged along the strip: tab [from] takes tab [to]'s place (Show Next Tab follows
  /// the new order).
  void _moveTab(int from, int to) {
    final tabs = _tabs;
    if (from == to || from < 0 || to < 0 || from >= tabs.length || to >= tabs.length) return;
    final moved = tabs[from], target = tabs[to];
    setState(() {
      _projects.remove(moved);
      _projects.insert(_projects.indexOf(target) + (to > from ? 1 : 0), moved);
    });
    _menus.value++;
  }

  /// Open…, Open Recent, a drop, the Finder: the project or score at [path] in a tab of its own,
  /// or the tab it is open in already.
  void _openPath(String path) {
    if (!File(path).existsSync()) {
      settings.removeRecent(path);
      _snack('Can’t find “{name}”. Was it moved or deleted?'.fill({'name': fileNameOf(path)}));
      return;
    }
    // A plugin's file is added to the app, and shown where its switch is.
    if (path.toLowerCase().endsWith('.${PluginPackage.fileExtension}')) {
      unawaited(PluginActions.addFile(context, plugins, path).then((added) {
        if (added && mounted) _settings(page: 'Plugins');
      }));
      return;
    }
    final open = _tabs.where((p) => p.file == path).firstOrNull;
    _show(open ?? _add(_OpenProject(path)));
  }

  /// Open Sample: the sample in a tab, or its tab if it is open.
  void _openSample() => _show(_tabs.where((p) => p.isSample).firstOrNull ?? _add(_OpenProject(null)));

  _OpenProject _add(_OpenProject project) {
    setState(() => _projects.add(project));
    project.label.addListener(_tellUnsaved);
    _tellUnsaved();
    return project;
  }

  /// Tells the window whether quitting would ask anything now (an edited project, an editor
  /// open): Windows, shutting down, waits for the questions then ([WindowChrome.setUnsaved]).
  void _tellUnsaved() => WindowChrome.setUnsaved(
        QuitGuards.count.value > 0 || _projects.any((p) => !p.closing && p.label.value.edited),
        reason: 'Curator has unsaved changes.'.tr,
      );

  /// Open… (⌘O; Home's one button): a Curator project, or a score to start a new one (MusicXML,
  /// or what Import… takes), in a new tab.
  Future<void> _open() async {
    final file = await openFile(acceptedTypeGroups: [_openableTypes, _projectTypes, _scoreTypes, _pdfTypes, _lilyPondTypes, _midiTypes]);
    if (file != null && mounted) _openPath(file.path);
  }

  /// Import… (⌘I): a PDF score, set out in its import, a LilyPond score, engraved by LilyPond,
  /// or a MIDI file, shown as rows of its notes, to start a new project in a new tab.
  Future<void> _import() async {
    final file = await openFile(acceptedTypeGroups: [_importableTypes, _pdfTypes, _lilyPondTypes, _midiTypes]);
    if (file != null && mounted) _openPath(file.path);
  }

  /// File ▸ New Project (⌘N): a blank score as a new project in a tab of its own (not saved yet).
  void _newProject() => _show(_add(_OpenProject.blank()));

  /// New LilyPond Score…: a score written in the LilyPond editor from a few bars to start from;
  /// Done makes it a new project in a tab of its own (not saved yet). Without LilyPond, it is
  /// asked for first ([ensureLilyPond]).
  Future<void> _newLilyPond() async {
    if (!await ensureLilyPond(context, downloadHub: _downloadHub) || !mounted) return;
    final textFont = await LilyPond.textFontFor(settings.textFont); // a new project's
    if (!mounted) return;
    // Cura's conversation over it ends with the editor: it is of no project yet.
    final owner = Object();
    final edit = await showLilyPondEditor(context, LilySource.blank('${'Untitled'.tr}.ly', part: 'Melody'.tr),
        textFont: textFont, downloadHub: _downloadHub, cura: CuraCodeRuns.of(owner, 'lilypond', CuraCodeKinds.lilyPond));
    CuraCodeRuns.forget(owner);
    if (edit == null || !mounted) return;
    final project = _add(_OpenProject.lilypond(edit));
    // A frame before its page is built and reads it (asking then itself: its _onItsWay): quitting
    // meanwhile asks here, Discard letting it go.
    Future<bool> ask() async {
      if (project.page != null || !mounted) return true;
      final discard = await confirmDiscard(context);
      if (discard && mounted) {
        project.page?._letGo = true; // built meanwhile, reading it: told
        unawaited(_close(project, asking: false));
      }
      return discard;
    }

    QuitGuards.add(ask);
    _show(project);
    WidgetsBinding.instance.addPostFrameCallback((_) => QuitGuards.remove(ask));
  }

  /// Settings ▸ Download Hub, where LilyPond is downloaded: what a LilyPond score asks for
  /// without it.
  void _downloadHub() => _settings(page: 'Download Hub');

  /// File ▸ Close (⌘W), a tab's ×: offers to save unsaved changes (showing the project they're
  /// in), then the tab goes, the one after it showing (or before it, or Home). Not [asking]: what
  /// it holds was let go already ([ProjectPage.onDiscarded]).
  Future<void> _close(_OpenProject project, {bool asking = true}) async {
    if (project.closing) return;
    final page = project.page;
    Future<bool> asks() async {
      // An editor's work on its way into it first, as quitting asks ([_ProjectPageState._onItsWay]).
      for (final way in [if (asking) ...?page?._ways.reversed, if (asking) ?page?._unapplied]) {
        if (!await way.ask() || !mounted || project.closing) return false;
      }
      // Cura working on it: asked to stop first, stopped once it goes (Save?'s Cancel keeps it going).
      if (asking && page != null && (!await page._curaRun.mayClose() || !mounted || project.closing)) return false;
      if (asking && page != null && page.document.isDirty) {
        _show(project);
        if (!await page._confirmDiscard() || !mounted || project.closing) return false;
      }
      return true;
    }

    // What an editor's work puts up meanwhile waits for the answer ([_ProjectPageState._closeAsked]).
    final asked = Completer<bool>();
    page?._closeAsked = asked.future;
    var goes = false;
    try {
      // Not asking (let go already: [ProjectPage.onDiscarded]), it goes there and then, before
      // whoever let it go (quitting, another close) goes on; asked, unless another close took it.
      goes = !asking || (await asks() && !project.closing);
    } finally {
      if (!goes) {
        asked.complete(project.closing); // kept, or taken by another close meanwhile
        if (!project.closing && identical(page?._closeAsked, asked.future)) page?._closeAsked = null;
      }
    }
    if (!goes) return;
    // Cura's run on it stops now, nothing more asked (its yes above, or let go already).
    if (page != null && page._curaRun.busy) page._curaRun.stop();
    final tabs = _tabs, at = tabs.indexOf(project), closed = _asPlugins(project);
    tabs.remove(project);
    setState(() => project.closing = true); // its page drops the editor now
    asked.complete(true);
    if (_showing == project) _show(tabs.isEmpty ? null : tabs[math.min(at, tabs.length - 1)]);
    // After a save under way, if any; then the page goes, its controller with it.
    await page?.document.close();
    if (!mounted) return;
    setState(() => _projects.remove(project));
    _tellUnsaved();
    project.label.dispose();
    plugins.emit('project.closed', [Plugins.projectTable(closed)]);
  }

  /// Quitting's questions while they are asked: another request meanwhile (the close button on
  /// Windows) waits for their answer, asking nothing twice (nor letting go of everything twice).
  Future<AppExitResponse>? _quitting;

  Future<AppExitResponse> _exitRequested() => _quitting ??= _askToQuit().then((response) {
        // Kept open: what a question's yes would have stopped goes on ([QuitGuards.then]), and so
        // does the autosave of a project whose Save? was answered.
        if (response == AppExitResponse.cancel) {
          QuitGuards.stayed();
          for (final project in _projects) {
            if (!project.closing) project.page?.document.holdAutosave(false);
          }
        }
        return response;
      }).whenComplete(() => _quitting = null);

  Future<AppExitResponse> _askToQuit() async {
    try {
      // A save under way first: a project still being written is still unsaved (asked about, its
      // Don't Save would leave the save half written), and one saved as a copy (Save As…) still
      // embeds its recording from the scratch space quitting deletes.
      await _saves();
      // Seen: in front, out of the Dock or the taskbar, when anything may be asked.
      if (QuitGuards.count.value > 0 || _tabs.any((p) => p.page?.document.isDirty ?? false)) unawaited(WindowChrome.bringForward());
      // An editor over the window first ([QuitGuards]): its question is about what is on screen,
      // and Keep Editing there asks no project.
      if (!await QuitGuards.mayQuit()) return AppExitResponse.cancel;
      // Under a dialog still (Settings, the PDF import making its score) the tab stays: the dialog
      // is the tab's showing, as with files the system opens ([_waiting]); each question names its
      // project. An editor its Discard took away is no longer over it: asked after them.
      final free = mounted && (ModalRoute.of(context)?.isCurrent ?? true);
      for (final project in _tabs) {
        final page = project.page;
        if (page == null || !page.document.isDirty) continue;
        if (free) _show(project);
        if (!await page._confirmDiscard()) return AppExitResponse.cancel;
      }
      // Nothing more is asked: what a question's yes stops (Cura's run, an export) stops.
      await QuitGuards.quitting();
      await _saves(); // one a question's Save started
    } catch (error) {
      // A question that failed keeps the app open, saying why: quitting would lose what it asked
      // about (and on macOS an error answered would quit; on Windows the close would go unsaid).
      _snack('Couldn’t quit. {error}'.fill({'error': describeError(error)}));
      return AppExitResponse.cancel;
    }
    // What is let go of on the way out, each whatever the others do: none keeps the app open.
    Future<void> step(Future<void> Function() job) async {
      try {
        await job();
      } catch (_) {}
    }

    // A copy: a tab can close meanwhile (an import's, its editor's Discard answered).
    for (final project in [..._projects]) {
      await step(() async => project.page?.controller.audio.unload()); // lets go of its files, so they can be deleted
    }
    await step(() async => ScratchSpace.close());
    await step(() async => widget.dawLink?.stop()); // its discovery file goes: no plug-in knocks at a port no longer ours
    // An Attacca being updated (by itself, at launch) is let finish: a few hundred milliseconds.
    await step(() => AttaccaPlugIns.idle.timeout(const Duration(seconds: 10)));
    await step(() => AiUsage.shared.flush()); // what remote AI took, if not saved yet
    await step(() async {
      final frame = await WindowChrome.currentFrame(previous: settings.windowFrame);
      if (frame != null) await settings.saveWindowFrame(frame);
    });
    return AppExitResponse.exit;
  }

  /// Every project's save under way, if any ([ProjectDocument.saved]).
  Future<void> _saves() => Future.wait([
        for (final project in [..._projects])
          if (project.page case final page?) page.document.saved,
      ]);

  /// With no project showing, or the demo, there is nothing to save: says so instead.
  void _nothingToSave() => _snack('Nothing to save yet! Open a project or score first.');

  // MARK: Home's drops

  /// A MIDI file opens as a project of its own (on an open project's Audio tab it is that
  /// score's tempo map instead).
  void _droppedOnHome(String path) {
    if (MediaFormats.isRecording(path)) {
      _snack('Open a score first, then its recording.');
    } else {
      _openPath(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs, barShown = tabs.isNotEmpty && _tabBar;
    // The menus follow the tab showing; the window below them is built here and passed through.
    return ListenableBuilder(
      listenable: _menuState,
      builder: (context, window) {
        final page = _showing?.page;
        final open = page != null && page._hasScore.value;
        // A dialog is up: it belongs to the tab showing, so that tab stays showing and open
        // (on macOS the menus' keys still reach them: ⌘W meant for the dialog would close
        // the project under it, its controller with it).
        final free = ModalRoute.of(context)?.isCurrent ?? true;
        final customizing = page?._customizing ?? false;
        // Edit acts on the score, so not while a text field or a dialog has the keyboard:
        // a key the field leaves unused would otherwise reach the menu.
        final edit = page != null && !_typing.value && free && !customizing ? page._edit.value : null;
        final commands = page?._commands;
        // The MIDI menu's, for a MIDI project and a score in its MIDI view: a change of the
        // rows' look, greyed out when it changes nothing (a row at its tallest) or a dialog is up.
        final midi = open ? page._midi.value : null;
        VoidCallback? midiLook(MidiLook Function(MidiLook) change) {
          final look = midi?.look, next = look == null ? null : change(look);
          return next == null || next == look || !free || customizing ? null : () => unawaited(page!.controller.setMidiLook(next));
        }
        // Each of the app's commands as it can be chosen now, by its id: the menus' items, and
        // what a plugin runs.
        final does = _commands = <String, VoidCallback?>{
          'about': free ? () => _settings(page: 'About') : null,
          'settings': free ? _settings : null,
          'newProject': free ? _newProject : null,
          'newLilyPond': free ? _newLilyPond : null,
          'open': free ? _open : null,
          'importScore': free ? _import : null,
          'close': _showing == null || !free ? null : () => _close(_showing!),
          // Enabled but for the demo: Save explains when there is nothing to save.
          'save': !free ? null : page == null ? _nothingToSave : page._isSample.value ? null : page._save,
          'saveAs': !free ? null : page == null ? _nothingToSave : page._isSample.value ? null : page._saveAs,
          'exportVideo': open && free && !customizing && page._canExport.value ? page._exportVideo : null,
          'exportWeb': open && free && !customizing && page._canExport.value ? page._exportWeb : null,
          'followDaw': open && free && !customizing && (page._followsDaw.value || AttaccaPlugIns.supported) ? page._followDaw : null,
          // Off for now, always (StemEditing stays for Solo / Spotlight).
          // While following a DAW: its recording as the DAW plays it (Attacca Capturer).
          'recordFromDaw': open && free && !customizing && page._followsDaw.value ? page._recordFromDaw : null,
          'captureStems': null,
          'attaccaSettings': free ? () => _settings(search: 'Attacca') : null,
          'undo': edit != null && edit.undo ? page!.controller.undo : null,
          'redo': edit != null && edit.redo ? page!.controller.redo : null,
          'cut': edit != null && edit.copy ? commands!.cut : null,
          'copy': edit != null && edit.copy ? commands!.copy : null,
          'paste': edit != null && edit.paste ? page!._paste : null,
          'delete': edit != null && edit.delete ? commands!.delete : null,
          'selectAll': edit != null && commands!.canSelectAll ? commands.selectAll : null,
          'findPhrase': open && !_typing.value && free && !customizing && page.controller.hasNotes ? page._findPhrase : null,
          // Its key has no ⌘: not while a field has the keyboard, which types it (Cura's own too).
          'cura': open && !_typing.value && free && !customizing ? page._cura : null,
          'editMacros': open && free && !customizing ? page._editMacros : null,
          'editScore': open && free && !customizing && !page.controller.isMidi ? page._editScore : null,
          'projectSettings': open && free && !customizing ? page._projectSettings : null,
          'showPreview': open && free && !customizing ? () => page._showPreview(!page._previewShown) : null,
          'showTimeline': open && free && !customizing ? () => page._showTimeline(!page._timelineShown) : null,
          'maximizePreview': open && free && !customizing ? () => page._maximize(timeline: false) : null,
          'maximizeTimeline': open && free && !customizing ? () => page._maximize(timeline: true) : null,
          'showPlayerMap': open && free && !customizing ? () => settings.playerMap = !settings.playerMap : null,
          // A score's notes in rows where it is engraved, or back: out from under the map too.
          'showMidiView': open && free && !customizing && page._hasMidiView.value
              ? () {
                  settings.midiView = !settings.midiView;
                  settings.playerMap = false;
                }
              : null,
          'midiVelocity': midiLook((look) => look.copyWith(velocity: !look.velocity)),
          'midiSharedRange': midiLook((look) => look.copyWith(sharedRange: !look.sharedRange)),
          'midiTallerRows': midiLook((look) => look.rows(1)),
          'midiShorterRows': midiLook((look) => look.rows(-1)),
          'midiWiderBeats': midiLook((look) => look.beats(1)),
          'midiNarrowerBeats': midiLook((look) => look.beats(-1)),
          'midiFileTempo': midi == null || !midi.file || midi.fileTempo || !free || customizing ? null : page!.controller.useFileTempo,
          'showTabBar': free ? () => settings.tabBar = !_tabBar : null,
          'showAllTabs': _tabBar || !free ? null : () => settings.tabBar = true,
          'customizeToolbar': open && free ? page._customizeToolbar : null,
          'previousTab': tabs.isEmpty || !free ? null : () => _step(-1),
          'nextTab': tabs.isEmpty || !free ? null : () => _step(1),
          // The editor's keys, in no menu.
          if (open && free && !customizing) ...page._editorCommands,
        }..removeWhere((id, _) => RemoteAi.leaves(id)); // none that asks a remote model while AI is hidden
        return AppMenus(
          keys: KeyMap.of(context),
          plugins: plugins,
          free: free && !customizing,
          typing: _typing.value,
          does: does,
          recentFiles: _recent.value,
          onOpenRecent: free ? _openPath : null,
          onClearRecent: free ? settings.clearRecent : null,
          previewShown: page?._previewShown ?? true,
          timelineShown: page?._timelineShown ?? true,
          playerMapShown: settings.playerMap,
          midiViewShown: open && page._hasMidiView.value ? settings.midiView : null,
          tabBarShown: _tabBar,
          attacca: (state: _attaccaState, following: open && page._followsDaw.value),
          midi: midi == null ? null : (velocity: midi.look.velocity, sharedRange: midi.look.sharedRange, fileTempo: midi.fileTempo),
          onMenuClosed: _refocusTab,
          child: window!,
        );
      },
      // Under everything: no part of the window ever shows its black backing.
      child: Notices(
        key: _windowMessenger,
        child: Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          body: Column(children: [
          // The strip itself slides up under the menu as it goes (clipped), not a gap: its
          // place left empty while it shrank showed the window's black backing.
          ClipRect(
            child: AnimatedAlign(
              duration: motion(context, 220),
              curve: AppStyle.of(context).curve,
              alignment: Alignment.bottomCenter,
              heightFactor: barShown ? 1 : 0,
              child: IgnorePointer(
                ignoring: !barShown,
                child: ExcludeSemantics(
                  excluding: !barShown,
                  child: ExcludeFocus(
                    excluding: !barShown,
                    child: ProjectTabs(
                      labels: [for (final p in tabs) p.label],
                      shown: _showing == null ? null : tabs.indexOf(_showing!),
                      onShow: (i) => _show(i == null ? null : tabs[i]),
                      onClose: (i) => _close(tabs[i]),
                      onMove: _moveTab,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              _tab(
                key: const ValueKey('home'),
                showing: _showing == null,
                messenger: _homeMessenger,
                child: Focus(focusNode: _homeKeys, autofocus: true, child: _home()),
              ),
              for (final project in _projects)
                _tab(
                  key: ObjectKey(project),
                  showing: _showing == project,
                  messenger: project.messenger,
                  child: ProjectPage(
                    key: project.key,
                    settings: settings,
                    plugins: plugins,
                    path: project.path,
                    lilypond: project.lilypond,
                    blank: project.blank,
                    showing: _showing == project,
                    closing: project.closing,
                    label: project.label,
                    onMenusChanged: () => _menus.value++,
                    commands: () => _commands,
                    commandsChanged: _menuState,
                    onOpen: _openPath,
                    openElsewhere: (path) => _tabs.any((p) => p != project && p.file == path),
                    onDownloadHub: _downloadHub,
                    onFailed: () => _close(project),
                    onDiscarded: () => _close(project, asking: false),
                    onShow: () => _show(project),
                  ),
                ),
            ]),
          ),
        ]),
        ),
      ),
    );
  }

  /// A tab's page: while another shows, kept as it is, out of sight, its animations stopped and
  /// its keyboard focus let go.
  static Widget _tab({required Key key, required bool showing, required GlobalKey<ScaffoldMessengerState> messenger, required Widget child}) =>
      Offstage(
        key: key,
        offstage: !showing,
        child: TickerMode(
          enabled: showing,
          child: ExcludeFocus(excluding: !showing, child: Notices(key: messenger, child: child)),
        ),
      );

  void _refocusTab() {
    if (!mounted || !_free) return;
    if (_showing case final project?) {
      final page = project.page;
      if (page != null && page.mounted && page.widget.showing) page._keys.requestFocus();
    } else {
      _homeKeys.requestFocus();
    }
  }

  Widget _home() => DropTarget(
        enable: _showing == null && _free,
        onDragEntered: (_) => setState(() => _dropping = true),
        onDragExited: (_) => setState(() => _dropping = false),
        onDragDone: (details) {
          setState(() => _dropping = false);
          // Several dropped together: a tab each.
          for (final file in details.files) {
            _droppedOnHome(file.path);
          }
        },
        child: Scaffold(
          body: Stack(children: [
            Positioned.fill(
              child: ValueListenableBuilder(
                valueListenable: _recent,
                builder: (context, recent, _) => HomeScreen(
                  settings: settings,
                  recentFiles: recent,
                  // As the menus' items do them: what a plugin put around one is what its button does.
                  onOpen: () => plugins.invoke('open', _open),
                  onOpenRecent: _openPath,
                  onRemoveRecent: settings.removeRecent,
                  onClearRecent: settings.clearRecent,
                  onOpenSample: _openSample,
                ),
              ),
            ),
            _DropHint(area: _DropArea.home, visible: _dropping, rect: null, attachImage: false),
          ]),
        ),
      );
}

/// A project's tab: the editor around one document, opened from [path] (or the sample) as it
/// is first built. Its keys, drops and messages are its own; the menus reach it through
/// [AppWindow].
class ProjectPage extends StatefulWidget {
  const ProjectPage({
    super.key,
    required this.settings,
    this.plugins,
    required this.path,
    this.lilypond,
    this.blank = false,
    required this.showing,
    required this.closing,
    required this.label,
    required this.onMenusChanged,
    this.commands,
    this.commandsChanged,
    required this.onOpen,
    required this.openElsewhere,
    required this.onDownloadHub,
    required this.onFailed,
    required this.onDiscarded,
    required this.onShow,
  });

  final AppSettings settings;

  /// The app's plugins, told what happens to the project.
  final Plugins? plugins;

  /// The project or score it opens; null: the sample, [lilypond], or [blank].
  final String? path;

  /// A score written in the LilyPond editor, which it opens as a new project.
  final LilyPondEdit? lilypond;

  /// Whether it opens a blank score as a new project (File ▸ New Project).
  final bool blank;

  /// Whether its tab shows (before it stops, [_ProjectPageState._hide] has stopped it playing and
  /// closed its floating windows).
  final bool showing;

  /// Closed: it builds nothing more while the document lets go.
  final bool closing;

  /// What its tab says, kept up to date here.
  final ValueNotifier<ProjectTabLabel> label;

  /// What the menus offer changed, while it shows.
  final VoidCallback onMenusChanged;

  /// The app's commands as the menus have them now, by id, and what says they changed: what
  /// the toolbar's buttons that are commands do ([EditorToolbar.commands]).
  final Map<String, VoidCallback?> Function()? commands;
  final Listenable? commandsChanged;

  /// Another project or score to open (one dropped on the timeline), in a tab of its own.
  final ValueChanged<String> onOpen;

  /// Whether the file at a path is open in another tab.
  final bool Function(String path) openElsewhere;

  /// Opens Settings ▸ Download Hub: a LilyPond score asks for LilyPond there.
  final VoidCallback onDownloadHub;

  /// It didn't open (said why already): its tab goes.
  final VoidCallback onFailed;

  /// What it was opened with was let go as it was made (quitting's Discard on an editor's work):
  /// its tab goes, asking nothing.
  final VoidCallback onDiscarded;

  /// Shows its tab: what is asked of it (the work on its way into it, [_ProjectPageState._onItsWay])
  /// is asked over it.
  final VoidCallback onShow;

  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> with SingleTickerProviderStateMixin {
  late final controller = EditorController(vsync: this);
  AppSettings get settings => widget.settings;
  late final document = ProjectDocument(controller, settings)
    ..onAutosaveError = _autosaveFailed
    ..onAutosaveHeld = _autosaveHeld;

  /// Cura's conversation over this tab's project (Edit ▸ Cura…, `\`), made with the page so the
  /// toolbar's button finds it ([CuraRun.of]).
  late final CuraRun _curaRun;
  /// Where a file being dragged over the window would go; null: none is.
  _DropArea? _drop;
  _DropArea _lastDrop = _DropArea.home; // the hint's text while it fades out
  final _scoreView = GlobalKey<ScoreViewState>(), _timeline = GlobalKey(), _dropStack = GlobalKey();
  double _timelineHeight = 300;

  /// View ▸ Hide / Show: the preview and the timeline; one of them always shows.
  bool _previewShown = true, _timelineShown = true;

  /// Whether a score is open: the menus' Score items follow it.
  final _hasScore = ValueNotifier(false);

  /// Whether the score's notes can be shown in rows where it is engraved (View ▸ Show MIDI View).
  final _hasMidiView = ValueNotifier(false);

  /// Whether a video can be made now: not while the score is engraved again (the toolbar's
  /// button is greyed out then too).
  final _canExport = ValueNotifier(false);

  /// Whether the demo is open: Save and Save As are off for it.
  final _isSample = ValueNotifier(false);

  /// What the Edit menu can do; the menus rebuild when it changes, not on every edit.
  final _edit = ValueNotifier((undo: false, redo: false, copy: false, paste: false, delete: false));

  /// The settings the page shows: it rebuilds when one of them changes, not at every change of
  /// settings (a slider in Settings changes them many times a second).
  late final _shown = ValueNotifier(_shownSettings);

  ({VideoRatio videoRatio, bool tabBar, bool playerMap, bool midiView, List<ToolbarLayout> toolbars}) get _shownSettings => (
        videoRatio: settings.videoRatio,
        tabBar: settings.tabBar,
        playerMap: settings.playerMap,
        midiView: settings.midiView,
        toolbars: _layouts,
      );

  /// The toolbars' layouts, the same list while none has changed (so [_shown] hasn't either).
  List<ToolbarLayout> get _layouts {
    final now = [for (final kind in BarKind.values) settings.toolbarOf(kind)];
    return listEquals(now, _toolbars) ? _toolbars : _toolbars = now;
  }

  List<ToolbarLayout> _toolbars = const [];

  /// The rows' look, for a MIDI project ([file]) and a score in its MIDI view, and whether a
  /// MIDI project plays by its file's own tempo map: what the MIDI menu shows; null for any
  /// other project (and no such menu).
  final _midi = ValueNotifier<({MidiLook look, bool file, bool fileTempo})?>(null);

  /// Whether a DAW is followed (File ▸ Attacca ▸ Connect Attacca…, ticked).
  final _followsDaw = ValueNotifier(false);

  /// Settings ▸ Cura ▸ Bring your own agent: the toolbar's Cura button and Edit ▸ Cura… go with it.
  late final _ownAgent = ValueNotifier(settings.curaOwnAgent);

  late final _menuState = Listenable.merge([_hasScore, _hasMidiView, _canExport, _isSample, _edit, _midi, _followsDaw, _ownAgent]);

  void _settingsChanged() {
    controller.takeSettings(settings);
    controller.showsMidiView = settings.midiView;
    controller.showsPlayerMap = settings.playerMap;
    // The script is in the lanes' place only while the Instruments bar has its button (on the
    // bar or in its menu), the one way back to the lanes: taken off (Restore Defaults has
    // none), it takes the lanes back with it.
    if (!settings.toolbarOf(BarKind.instruments).holds(BarItem.script)) controller.lanes.scripting = false;
    _shown.value = _shownSettings;
    _ownAgent.value = settings.curaOwnAgent;
  }

  @override
  void initState() {
    super.initState();
    controller.extensions.window = () => mounted ? context : null;
    _curaRun = CuraRun(controller,
        settings: settings,
        title: () => document.title ?? '',
        commandOf: _curaCommand,
        free: () => _curaFree,
        confirmStop: ({required closing}) async {
          if (!mounted) return true;
          // Asked about with its project showing, as its Save question is (not under a dialog:
          // the dialog is the tab's showing), and named, quitting asking it of each.
          if (!widget.showing && (ModalRoute.of(context)?.isCurrent ?? true)) widget.onShow();
          return await confirmStopCura(context, closing: closing, name: document.title ?? widget.label.value.name);
        },
        onAsked: () {
          // Shown (under a dialog that's up), the keyboard left where it is while a field or a dialog has it.
          if (mounted && widget.showing) CuraBar.show(_curaRun, focus: !textFieldFocused && (ModalRoute.of(context)?.isCurrent ?? true));
        },
        onFinished: _curaFinished);
    controller.extensionSettings = settings.extensionSettings;
    controller.saveExtensionSettings = settings.setExtensionSettings;
    PhraseSearchWindow.restoreTo(controller, _restoreKeys);
    controller.text.unapplied.addListener(_unappliedChanged);
    FocusManager.instance.addListener(_focusChanged);
    document.addListener(_updateWindowTitle);
    document.addListener(_sampleChanged);
    controller.addListener(_scoreChanged);
    controller.engravingFailure.addListener(_engravingFailed);
    settings.addListener(_settingsChanged);
    _menuState.addListener(_menusChanged);
    _updateWindowTitle();
    controller.takeSettings(settings);
    controller.showsMidiView = settings.midiView;
    controller.showsPlayerMap = settings.playerMap;
    document.onChangedOnDisk = _changedOnDisk;
    _resumed = AppLifecycleListener(onResume: _lookAtDisk);
    unawaited(_load());
    // Home had the keyboard: it comes here, as it does when the tab is shown again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.showing) _keys.requestFocus();
    });
  }

  @override
  void didUpdateWidget(ProjectPage old) {
    super.didUpdateWidget(old);
    if (widget.showing == old.showing) return;
    if (widget.showing) {
      _updateWindowTitle();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.showing) return;
        _keys.requestFocus();
        // Asked once its tab shows, after the build that shows it: a dialog isn't pushed in a build.
        if (document.changedOnDisk) unawaited(_changedOnDisk());
        // Cura's question asked while it was hidden ([CuraRun]'s onAsked shows it only while seen),
        // shown as it would have been then.
        if (_curaRun.question != null) CuraBar.show(_curaRun, focus: ModalRoute.of(context)?.isCurrent ?? true);
      });
    }
  }

  void _restoreKeys() {
    if (mounted && widget.showing && (ModalRoute.of(context)?.isCurrent ?? true)) _keys.requestFocus();
  }

  /// Its tab is about to stop showing ([AppWindow] calls it before its rebuild): heard only
  /// while seen, and its windows over the editor would float over another's.
  void _hide() {
    controller.playback.pause();
    PhraseSearchWindow.close(restoreFocus: false);
    closeEngravingWindow();
    CuraBar.close(restoreFocus: false); // the run goes on
  }

  void _menusChanged() {
    if (widget.showing) widget.onMenusChanged();
  }

  bool _playing = false;

  void _scoreChanged() {
    // Plugins hear the project showing start and stop.
    if (controller.playback.isPlaying != _playing) {
      _playing = !_playing;
      if (widget.showing) widget.plugins?.emit(_playing ? 'playback.started' : 'playback.stopped');
    }
    final open = controller.score != null;
    _hasScore.value = open;
    _hasMidiView.value = controller.hasMidiView;
    _canExport.value = controller.canExport;
    _midi.value = controller.isMidi || controller.showsMidiView
        ? (look: controller.midiLook, file: controller.isMidi, fileTempo: controller.followsFileTempo)
        : null;
    _followsDaw.value = controller.daw.following != null;
    _edit.value = (
      undo: controller.canUndo,
      redo: controller.canRedo,
      copy: _commands.canCopy,
      paste: _commands.canPaste,
      delete: _commands.canDelete,
    );
  }

  void _sampleChanged() => _isSample.value = document.isSample;

  /// An edit that couldn't be engraved: the score stays as it was, and Undo steps back.
  void _engravingFailed() {
    final error = controller.engravingFailure.value;
    if (error == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn’t engrave. {error}'.fill({'error': describeError(error)}))));
  }

  /// The document's name (without extension) and edited state, in its tab and, while it
  /// shows, the native title bar.
  void _updateWindowTitle() {
    final title = document.title;
    if (title != null) widget.label.value = (name: stemOf(title), edited: document.isDirty, path: document.path);
    if (title != null) controller.daw.name = stemOf(title); // what a DAW followed is told
    if (!widget.showing || widget.closing) return;
    WindowChrome.showDocument(
      name: title == null ? widget.label.value.name : stemOf(title),
      edited: document.isDirty,
      path: document.path,
    );
  }

  @override
  void dispose() {
    _stopLilyWatcher();
    controller.text.unapplied.removeListener(_unappliedChanged);
    if (_unapplied case final way?) QuitGuards.remove(way.ask);
    _resumed.dispose();
    _diskLater?.cancel();
    FocusManager.instance.removeListener(_focusChanged);
    document.removeListener(_updateWindowTitle);
    document.removeListener(_sampleChanged);
    controller.removeListener(_scoreChanged);
    controller.engravingFailure.removeListener(_engravingFailed);
    settings.removeListener(_settingsChanged);
    _menuState.removeListener(_menusChanged);
    _hasScore.dispose();
    _hasMidiView.dispose();
    _canExport.dispose();
    _isSample.dispose();
    _midi.dispose();
    _followsDaw.dispose();
    _ownAgent.dispose();
    _edit.dispose();
    _shown.dispose();
    _keys.dispose();
    if (CuraBar.shown.value == _curaRun) CuraBar.close(restoreFocus: false);
    _curaRun.dispose();
    CuraCodeRuns.forget(controller); // its code's conversations
    document.dispose();
    controller.dispose();
    super.dispose();
  }

  /// While a text field has focus, keys go to it (Space, T, arrows…), not to the shortcuts.
  bool _typing = false;

  /// Where the window's shortcuts listen: the keyboard comes back here from a field.
  final _keys = FocusNode(debugLabel: 'Window shortcuts');

  void _focusChanged() {
    final typing = textFieldFocused;
    if (typing != _typing && mounted) setState(() => _typing = typing);
  }

  // MARK: Files

  /// Opens what the tab is for: a project, a score (a new project), or the sample. When it
  /// doesn't open, it has said why, and the tab goes.
  Future<void> _load() async {
    final path = widget.path;
    if (widget.lilypond case (:final source, :final run, :final score)) {
      await _guard(() async {
        // The editor's work: let go meanwhile, the tab goes, asking nothing.
        await _onItsWay((way) async {
          await document.newLilyPond(source.name, utf8.encode(source.text), run.keep(source, score: score));
          _letGo |= await way.discarded();
        }, made: true);
        if (_letGo) return;
        if (controller.fonts.music.isMissing && mounted) _fontMissing(controller.fonts.music.name); // the default's
        final left = [...lilyPondErrors(run), ...?controller.score?.warnings];
        if (left.isNotEmpty && mounted) await showImportWarnings(context, source.name, left);
      }, title: 'Couldn’t Create LilyPond Score'.tr);
    } else if (widget.blank) {
      await _guard(() async {
        await document.newScore('${'Untitled'.tr}.musicxml', 'Melody'.tr);
        if (controller.fonts.music.isMissing && mounted) _fontMissing(controller.fonts.music.name); // the default's
      }, title: 'Couldn’t Create Project'.tr);
    } else if (path == null) {
      await _guard(() async {
        final problem = await document.openSample();
        if (problem != null && mounted) _recordingProblem(problem);
      }, title: 'Couldn’t Open Sample'.tr);
    } else if (path.toLowerCase().endsWith('.${ProjectFile.extension}')) {
      await _guard(() async => _told(await document.open(path)), title: 'Couldn’t Open Project'.tr);
    } else if (path.toLowerCase().endsWith('.pdf')) {
      await _guard(() => _importPdf(path), title: 'Couldn’t Import PDF'.tr);
    } else if (LilyPond.isLilyPond(path)) {
      await _guard(() => _importLilyPond(path), title: 'Couldn’t Import LilyPond Score'.tr);
    } else if (MediaFormats.isMidi(path)) {
      await _guard(() => document.importMidi(path), title: 'Couldn’t Import MIDI File'.tr);
    } else {
      await _guard(() async {
        await document.importScore(path);
        if (controller.fonts.music.isMissing && mounted) _fontMissing(controller.fonts.music.name); // the default's
        final warnings = controller.score?.warnings ?? const [];
        if (warnings.isNotEmpty && mounted) await showImportWarnings(context, controller.fileName ?? path, warnings);
      });
    }
    if (!mounted) return;
    if (_letGo) return widget.onDiscarded();
    if (controller.score == null) return widget.onFailed();
    widget.plugins?.emit('project.opened', [Plugins.projectTable(_asPlugins)]);
  }

  /// What opening a project (or reading it again) says: [problem] with its recording, and what it
  /// keeps, lacks or carries.
  Future<void> _told(String? problem) async {
    // First: a notice waits for the one before it to be dismissed, and edits made meanwhile would be lost unwarned.
    if (document.keepsNewerModules && mounted) _newerModules();
    if (controller.fonts.music.isMissing && mounted) _fontMissing(controller.fonts.music.name);
    if (problem != null && mounted) _recordingProblem(problem);
    if (document.isOlderFormat && mounted) _olderFormat();
    if (mounted) await promptForExtensions(context, controller);
  }

  // MARK: Changed on disk

  late final AppLifecycleListener _resumed;

  /// The project's file looked at as Curator comes back to the front.
  void _lookAtDisk() {
    if (document.path == null) return;
    unawaited(document.checkDisk().then((changed) {
      if (changed) unawaited(_changedOnDisk());
    }, onError: (Object _) {}));
  }

  /// Whether the project is the page's to read again now: nothing over it (a dialog or an editor,
  /// whose copy of what it edits would put back the project as it was), and nothing under way that
  /// reads or changes it (Cura, an editor's work on its way, an align, recordings loading, a save,
  /// a DAW writing a file for Curator), nor the DAW followed playing (reading it again would stop
  /// the DAW, and move it back).
  bool get _mayReload =>
      mounted &&
      !widget.closing &&
      _closeAsked == null &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      !_curaRun.busy &&
      _ways.isEmpty &&
      !_readingScore &&
      !document.isSaving &&
      !controller.isLoading &&
      !controller.isLoadingAudio &&
      controller.anchors.aligning == null &&
      !DawLink.shared.busy &&
      !controller.playback.followsDaw;

  /// Looks again a second later while the project isn't the page's to read again ([_mayReload]).
  Timer? _diskLater;

  /// The change being asked about or read again, done once it is ([_handlingDisk]): Save waits for it.
  Future<void>? _onDisk;

  /// [job] as the change on disk's handling, one at a time ([_onDisk]).
  Future<T> _handlingDisk<T>(Future<T> Function() job) async {
    final done = Completer<void>();
    _onDisk = done.future;
    try {
      return await job();
    } finally {
      _onDisk = null;
      done.complete();
    }
  }

  /// Reload chosen before a save, to be done once it may be: over the edits as they were then
  /// ([EditorController.editRevision]); edited since, it is asked again.
  int? _reloadChosen;

  /// Whether Reload was chosen over what is unsaved now.
  bool get _reloadAgreed => _reloadChosen == controller.editRevision.value;

  /// The project's file changed elsewhere ([ProjectDocument.changedOnDisk]): read again in place
  /// when nothing here is unsaved, else asked; once its tab shows and it may be ([_mayReload]).
  Future<void> _changedOnDisk() async {
    if (_onDisk != null || !mounted || !document.changedOnDisk) return;
    // Once its tab shows: what reading it again says (its notices, the extensions it uses) is said over it.
    if (!widget.showing) return;
    if (!_mayReload) {
      _diskLater ??= Timer(const Duration(seconds: 1), () {
        _diskLater = null;
        unawaited(_changedOnDisk());
      });
      return;
    }
    // Tried, and it failed: again once it changes again, or Reload is chosen again (Save's question, Try Again).
    if (!document.isDirty && document.reloadFailed && !_reloadAgreed) return;
    await _handlingDisk(() async {
      // What may be replaced: what is unsaved as it is now, or as Reload was chosen.
      final revision = controller.editRevision.value;
      if (document.isDirty && !_reloadAgreed) {
        final reload = await _askReload();
        if (!mounted || reload == null) return;
        if (!reload) {
          _reloadChosen = null;
          return await document.keepMine();
        }
      }
      await _reload(revision);
    });
  }

  /// Reload, or Keep Mine (null: neither yet), when the project's file has changed elsewhere and
  /// there are unsaved changes here.
  Future<bool?> _askReload() => showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: Text('“{name}” changed on disk.'.fill({'name': document.title ?? ''})),
          content: Text('Reload it? What you haven’t saved here would be lost.'.tr),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Keep Mine'.tr)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text('Reload'.tr)),
          ],
        ),
      );

  /// The project read again in place ([ProjectDocument.reload]), said; one that doesn't read left
  /// as it is here, still changed on disk: an autosave doesn't write over it, and Save asks.
  /// Edited here meanwhile ([EditedMeanwhile]), it is asked again, the edits kept.
  Future<void> _reload(int revision) async {
    _reloadChosen = null;
    final name = document.title ?? '';
    final String? problem;
    try {
      problem = await document.reload(revision);
    } on EditedMeanwhile {
      Timer.run(() => unawaited(_changedOnDisk())); // (once this question is over)
      return;
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Couldn’t reload “{name}”. {error}'.fill({'name': name, 'error': describeError(e)})),
          // Tried again over the edits as they were (edited since: asked first). Gone by itself, not to
          // hold up notices after it: Save asks again.
          persist: false,
          showCloseIcon: true,
          duration: const Duration(seconds: 12),
          action: SnackBarAction(
              label: 'Try Again'.tr,
              onPressed: () {
                _reloadChosen = revision;
                unawaited(_changedOnDisk());
              }),
        ));
      }
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reloaded “{name}”: it changed on disk.'.fill({'name': name}))));
    await _told(problem);
    if (mounted) widget.plugins?.emit('project.opened', [Plugins.projectTable(_asPlugins)]);
  }

  /// The project as plugins are told of it.
  PluginProject get _asPlugins => (name: widget.label.value.name, path: document.path, edited: document.isDirty);

  void _snack(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message.tr)));
  }

  /// The model the PDF import's Read with AI asks (as Settings has it when it reads: Settings can
  /// be opened over the import), and how one is chosen when there is none: neither while AI is
  /// hidden ([AppSettings.aiHidden]), and the import has no Read with AI.
  AiModel? Function()? get _pdfAi => settings.aiHidden ? null : () => settings.pdfAi;
  Future<AiModel?> Function()? get _choosePdfAi => settings.aiHidden ? null : () => showPdfAiModelDialog(context, settings);

  /// Settings ▸ Remote AI Provider at a model's provider, over the import: where what Read with
  /// AI says of its settings is put right.
  void Function(AiModel model)? get _pdfAiSettings => settings.aiHidden
      ? null
      : (model) {
          AiSettingsPage.reopenOn(model.provider.id);
          showSettingsDialog(context, settings, controller: controller, page: 'Remote AI Provider');
        };

  /// The PDF at [path]'s bytes, refused before it is read when it is bigger than a project reads
  /// back as its score ([ScoreFile.maxBytes]: a project of it couldn't be opened again), as a
  /// score file is ([EditorController.openFile]).
  static Future<Uint8List> _readPdf(String path) async {
    if (await File(path).length() > ScoreFile.maxBytes) throw const FormatException('That score is too big. Use one under 256 MB.');
    return File(path).readAsBytes();
  }

  /// A PDF score: read and set out in the PDF import ([showPdfImport]), which makes a new project
  /// of it before it leaves (what goes wrong said there, its work kept). Cancelled, nothing opens.
  Future<void> _importPdf(String path) async {
    final bytes = await _readPdf(path);
    final pages = await PdfPages.open(bytes);
    var opened = false; // the pages are the project's then
    try {
      if (mounted) {
        final kept = await showPdfImport(context, pages, name: fileNameOf(path), ai: _pdfAi, chooseAi: _choosePdfAi, aiSettings: _pdfAiSettings,
            onImport: (layout) async {
          if (!mounted) return; // the tab gone under it: nothing to open in
          await document.importPdf(path, bytes, pages, layout);
          opened = true;
        }, onLetGo: () {
          // Quitting's Discard as it is made: the tab goes now, asking nothing, before quitting
          // asks about the project it makes.
          _letGo = true;
          widget.onDiscarded();
        });
        if (opened && kept == null) _letGo = true; // made, then let go
      }
    } finally {
      if (!opened) pages.close();
    }
    if (opened && !_letGo && controller.fonts.music.isMissing && mounted) _fontMissing(controller.fonts.music.name); // the default's
  }

  /// [source] engraved by LilyPond (asked for from Settings ▸ Download Hub when it isn't here),
  /// its text in the project's text font, [fonts]' ([LilyPond.textFontFor]); of a file of several
  /// scores, the one chosen ([chooseLilyPondScore]). Written for an older LilyPond and engraving
  /// nothing, its syntax is updated (convert-ly: [LilyPond.convert]) and kept so where that
  /// engraves, which is said; where convert-ly said what it couldn't update, it is shown in the
  /// LilyPond editor first, with that. Where it engraves nothing, its errors are said, and Edit…
  /// opens the LilyPond editor to put them right: what is done there is what it gives. Null when
  /// cancelled, or nothing engraved.
  Future<LilyPondEdit?> _engraveLilyPond(LilySource source, ScoreFonts fonts) async {
    final textFont = await LilyPond.textFontFor(fonts.text);
    if (!mounted) return null;
    final run = await engraveWithLilyPond(context, source, textFont: textFont, downloadHub: widget.onDownloadHub);
    if (run == null || !mounted) return null;
    final older = run.engraved || !LilyPond.canConvert ? const <String, String>{} : LilyPond.olderIn(source.texts, source.path);
    if (older.isNotEmpty) {
      final converted = await LilyPond.convert(source.texts, source.path)
          .catchError((Object _) => (texts: const <String, String>{}, problems: const <LilyProblem>[]));
      final updated = source.withTexts(converted.texts);
      if (!mounted) return null;
      if (!updated.sameAs(source)) {
        final again = await engraveWithLilyPond(context, updated, textFont: textFont, downloadHub: widget.onDownloadHub);
        if (again == null || !mounted) return null;
        if (again.engraved) {
          var edit = await _chosen(updated, again);
          if (edit != null && mounted && converted.problems.isNotEmpty) {
            edit = await _editLilyPondImport(updated, again, textFont, score: edit.score, notes: converted.problems);
          }
          if (edit != null && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text('“{name}” updated from LilyPond {version}.'.fill({'name': source.name, 'version': older[source.path] ?? older.values.first}))));
          }
          return edit;
        }
      }
    }
    if (run.engraved) return _chosen(source, run);
    if (!await showLilyPondErrors(context, source.name, run, canEdit: true) || !mounted) return null;
    return _editLilyPondImport(source, run, textFont);
  }

  /// [source], a score on its way into a project, in the LilyPond editor ([showLilyPondEditor]):
  /// as [run] engraved it, the score at [score] shown, what convert-ly said of it ([notes], its
  /// syntax updated so: Done gives it back unchanged too).
  Future<LilyPondEdit?> _editLilyPondImport(LilySource source, LilyPondRun run, String textFont,
      {int score = 0, List<LilyProblem> notes = const []}) async {
    // Cura's conversation over it ends with the editor: the score isn't the project's yet.
    final owner = Object();
    final edit = await showLilyPondEditor(context, source,
        run: run,
        score: score,
        changed: notes.isNotEmpty,
        notes: notes,
        textFont: textFont,
        downloadHub: widget.onDownloadHub,
        cura: CuraCodeRuns.of(owner, 'lilypond', CuraCodeKinds.lilyPond));
    CuraCodeRuns.forget(owner);
    return edit;
  }

  /// [run]'s score of [source]: of several, the one chosen ([chooseLilyPondScore]); null when
  /// cancelled.
  Future<LilyPondEdit?> _chosen(LilySource source, LilyPondRun run) async {
    if (run.book.scores.length < 2) return (source: source, run: run, score: run.book.scores.firstOrNull?.index ?? 0);
    final score = await chooseLilyPondScore(context, source.name, run.book);
    return score == null || !mounted ? null : (source: source, run: run, score: score);
  }

  /// A LilyPond score: engraved by LilyPond (asked for when it isn't here), then a new project of
  /// it. Cancelled, nothing opens; nor when LilyPond engraved nothing, which says why.
  Future<void> _importLilyPond(String path) async {
    final read = await LilySource.readApart(path);
    final fonts = (await controller.defaultFonts()).fonts; // the new project's
    if (!mounted) return;
    final engraved = await _engraveLilyPond(read, fonts);
    if (engraved == null || !mounted) return;
    final (:source, :run, :score) = engraved;
    // Put right in the LilyPond editor (changed there), it is in no file: unsaved, and its work on
    // its way while it is read.
    final edited = !source.sameAs(read);
    Future<void> import() => document.importLilyPond(path, utf8.encode(source.text), run.keep(source, score: score), edited: edited);
    if (!edited) {
      await import();
    } else {
      // Let go meanwhile: the tab goes, asking nothing.
      await _onItsWay((way) async {
        await import();
        _letGo |= await way.discarded();
      }, made: true);
      if (_letGo) return;
    }
    if (controller.fonts.music.isMissing && mounted) _fontMissing(controller.fonts.music.name); // the default's
    final left = [
      if (read.truncated) 'Some included files were left out (too many or too large).'.tr,
      ...lilyPondErrors(run),
      ...?controller.score?.warnings,
    ];
    if (left.isNotEmpty && mounted) await showImportWarnings(context, source.name, left);
  }

  /// The project opened, but not its recording: says why, and offers to pick it.
  void _recordingProblem(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      persist: false, // gone after its time: one with an action stays until it is pressed, the notices after it held up
      showCloseIcon: true,
      duration: const Duration(seconds: 12),
      content: Text(message.tr),
      action: SnackBarAction(label: 'Locate…'.tr, onPressed: () => pickAudio(context, controller)),
    ));
  }

  /// The project's music font isn't embedded, nor installed here: Bravura stands in until it is
  /// closed (dismissed by the user).
  void _fontMissing(String name) {
    ScaffoldMessenger.of(context).showStanding(SnackBar(
      persist: true,
      showCloseIcon: true,
      content: Text('Can’t find the font “{name}”, so Bravura is filling in.'.fill({'name': name})),
    ));
  }

  /// The project was saved by Curator 0.11.0-beta1 or before: saving it here (an autosave too) updates
  /// it, and they can't open it then (dismissed by the user).
  void _olderFormat() {
    ScaffoldMessenger.of(context).showStanding(SnackBar(
      persist: true,
      showCloseIcon: true,
      content: Text('A project from an older Curator! Saving updates it, so older versions won’t open it after.'.tr),
    ));
  }

  /// The project keeps parts a newer Curator wrote, of ones this version has, as they came: they
  /// show as nothing, and a save writes them back without changes made to them (dismissed by
  /// the user).
  void _newerModules() {
    ScaffoldMessenger.of(context).showStanding(SnackBar(
      persist: true,
      showCloseIcon: true,
      content: Text('A project from a newer Curator! Parts of it can’t be shown here, and changes to them won’t be saved. Update to edit them!'.tr),
    ));
  }

  /// Save (⌘S). Returns false when nothing was saved (cancelled or failed). Saves even
  /// without changes.
  Future<bool> _save() async {
    if (!_canSave()) return false;
    // Changed elsewhere since (or being written there): asked before it is written over.
    if (document.path != null && await document.checkDisk(writing: true)) {
      if (!mounted) return false;
      // Asked about (or read again) already, as quitting's or closing's Save is chosen over its
      // question: its answer first, then saved as that leaves it.
      if (_onDisk case final asked?) {
        await asked;
        return mounted && await _save();
      }
      final revision = controller.editRevision.value;
      final reload = await _handlingDisk(_askReload);
      if (!mounted || reload == null) return false;
      _reloadChosen = reload ? revision : null;
      if (reload) {
        await _changedOnDisk(); // once it may be
        return false;
      }
      await document.keepMine();
    }
    return document.path == null ? _saveAs() : _write(null);
  }

  /// Save As… (⇧⌘S).
  Future<bool> _saveAs() async {
    if (!_canSave()) return false;
    final location = await getSaveLocation(
      acceptedTypeGroups: [_AppWindowState._projectTypes],
      suggestedName: document.suggestedFileName,
    );
    if (location == null || !mounted) return false;
    final path = await confirmSavePath(context, location.path, ProjectFile.extension);
    if (path == null || !mounted) return false;
    // Two tabs on one file would each save over the other (an autosave too).
    if (widget.openElsewhere(path)) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('“{name}” is open in another tab. Close it there first.'.fill({'name': fileNameOf(path)}))));
      return false;
    }
    return _write(path);
  }

  /// With no score open (yet), or the demo, there is nothing to save: says so instead of saving.
  bool _canSave() {
    if (controller.score != null && !document.isSample) return true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text((document.isSample
                ? 'The sample is just for looking. Open a score to start your own!'
                : 'Nothing to save yet! Open a project or score first.')
            .tr)));
    return false;
  }

  Future<bool> _write(String? path) async {
    var saved = false, changed = false;
    await _guard(() async {
      try {
        await document.save(path);
        saved = true;
      } on ChangedOnDisk {
        changed = true;
      }
    }, title: 'Couldn’t Save Project'.tr);
    // Changed on disk as it was written over: left, and asked about.
    if (changed && mounted) return _save();
    if (saved && mounted) widget.plugins?.emit('project.saved', [Plugins.projectTable(_asPlugins)]);
    return saved;
  }

  void _autosaveFailed(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn’t autosave. {error}'.fill({'error': describeError(error)}))));
  }

  /// Autosaves held back ([ProjectDocument.onAutosaveHeld]) by a change made elsewhere, or by the
  /// file [gone] from where it was saved: said while the tab shows and the change isn't being asked
  /// about or read again; else by a later autosave.
  bool _autosaveHeld({required bool gone}) {
    if (!mounted || !widget.showing || _onDisk != null) return false;
    final name = {'name': document.title ?? ''};
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      showCloseIcon: true,
      duration: const Duration(seconds: 10),
      content: Text(gone ? 'Couldn’t autosave “{name}”: it was moved or deleted.'.fill(name) : 'Couldn’t autosave “{name}”: it changed on disk.'.fill(name)),
    ));
    return true;
  }

  /// Before the project goes: offers to save unsaved changes. False: stay. Asked once at a time: a
  /// close and a quit meanwhile (⌘Q in the menu bar) have the one question, and its answer. Its
  /// autosave waits for the answer (one under way finished first: what it wrote isn't asked about),
  /// and is off from a yes as the project goes ([ProjectDocument.holdAutosave]).
  Future<bool> _confirmDiscard() => _discardAsked ??= _askDiscard().whenComplete(() => _discardAsked = null);
  Future<bool>? _discardAsked;

  Future<bool> _askDiscard() async {
    if (!document.isDirty) return true;
    document.holdAutosave(true);
    var goes = false;
    try {
      await document.saved;
      if (!mounted || !document.isDirty) return goes = true; // (gone: its autosave too)
      final choice = await showAppDialog<String>(
        context: context,
        builder: (context) => AppDialog(
          title: Text('Save your changes to “{name}” first?'.fill({'name': document.title})),
          content: Text('If you don’t, they’ll be lost.'.tr),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, 'discard'), child: Text('Don’t Save'.tr)),
            TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
            FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: Text((document.path == null ? 'Save…' : 'Save').tr)),
          ],
        ),
      );
      return goes = switch (choice) { 'discard' => true, 'save' => await _save(), _ => false };
    } finally {
      if (!goes) document.holdAutosave(false);
    }
  }

  Future<void> _guard(Future<void> Function() action, {String? title}) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      unawaited(showAppDialog<void>(
        context: context,
        builder: (context) => AppDialog(
          title: Text(title ?? 'Couldn’t Open Score'.tr),
          content: SingleChildScrollView(child: Text(describeError(e))),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text('OK'.tr))],
        ),
      ));
    }
  }

  EditCommands get _commands => controller.commands;

  void _toggleTapMode() {
    if (controller.score == null) return;
    controller.tab = BottomTab.audio;
    controller.anchors.tapArmed = !controller.anchors.tapArmed;
  }

  void _toggleMetronome() {
    if (controller.score == null) return;
    controller.playback.metronome = !controller.playback.metronome;
  }

  /// W: make the selected anchor a warp, or add one at the playhead (in the Audio tab).
  void _warp() {
    if (controller.score == null) return;
    controller.tab = BottomTab.audio;
    controller.playback.pause(); // a dialog asks where it jumps to
    unawaited(editWarp(context, controller));
  }

  final _readout = GlobalKey<TimeReadoutState>();

  void _goTo() {
    if (controller.score == null) return;
    if (_readout.currentState?.canEdit == true) {
      _readout.currentState!.edit();
      return;
    }
    unawaited(showAppDialog<void>(context: context, builder: (_) => _GoToDialog(controller: controller)));
  }

  /// Find Phrase… (⌘F): its window over the editor.
  void _findPhrase() {
    if (controller.score == null) return;
    PhraseSearchWindow.show(Overlay.of(context), controller, onClosed: _restoreKeys);
  }

  /// Edit ▸ Cura… (`\`): its bar over the editor, the prompt given the keyboard.
  void _cura() {
    if (controller.score == null) return;
    CuraBar.show(_curaRun);
  }

  /// A prompt's run ended with Cura's bar closed: what it came to, said under the tab while it
  /// shows, Show opening the bar.
  void _curaFinished() {
    final last = _curaRun.lines.lastOrNull;
    // Cura turned off (the user's own agent taking its place stopped the run): nothing said of it
    // nor offered, its bar not to be shown.
    if (!mounted || !widget.showing || !RemoteAi.harness || CuraBar.shown.value == _curaRun || last == null) return;
    ScaffoldMessenger.maybeOf(context)?.showInPlace(SnackBar(
      persist: false, // gone after its time: one with an action stays until it is pressed, the notices after it held up
      showCloseIcon: true,
      duration: const Duration(seconds: 10),
      content: Text('Cura: {said}'.fill({'said': curaPlain(last.text)}), maxLines: 2, overflow: TextOverflow.ellipsis),
      action: SnackBarAction(label: 'Show'.tr, onPressed: () => mounted && widget.showing ? CuraBar.show(_curaRun) : null),
    ), kind: #cura);
  }

  /// What app command [id] does now in this tab, for Cura ([CuraTools.commands]): as the menus and
  /// keys do it, a plugin's wrapping it too; null while it can't be done, a plugin hid it, a dialog
  /// is up over the tab, or another tab shows (a command acts on what the user sees, and some on
  /// the window's: its panels, the app's settings).
  /// Whether Cura may change the project now: not under a dialog, whose own copy of what it edits
  /// would put back what Cura changed, nor while quitting asks ([QuitGuards.asking]).
  bool get _curaFree => mounted && !QuitGuards.asking && (ModalRoute.of(context)?.isCurrent ?? true);

  VoidCallback? _curaCommand(String id) {
    if (!_curaFree || !widget.showing || !_hasScore.value) return null;
    final plugins = widget.plugins, action = _curaAction(id);
    if (plugins == null) return action;
    return plugins.hides(id) ? null : plugins.wrapped(id, action);
  }

  VoidCallback? _curaAction(String id) {
    final midi = _midi.value;
    VoidCallback? look(MidiLook Function(MidiLook) change) {
      final now = midi?.look, next = now == null ? null : change(now);
      return next == null || next == now ? null : () => unawaited(controller.setMidiLook(next));
    }

    return switch (id) {
      'showPreview' => () => _showPreview(!_previewShown),
      'showTimeline' => () => _showTimeline(!_timelineShown),
      'maximizePreview' => () => _maximize(timeline: false),
      'maximizeTimeline' => () => _maximize(timeline: true),
      'showPlayerMap' => () => settings.playerMap = !settings.playerMap,
      'showMidiView' => _hasMidiView.value
          ? () {
              settings.midiView = !settings.midiView;
              settings.playerMap = false;
            }
          : null,
      'showTabBar' => () => settings.tabBar = !settings.tabBar,
      'midiVelocity' => look((l) => l.copyWith(velocity: !l.velocity)),
      'midiSharedRange' => look((l) => l.copyWith(sharedRange: !l.sharedRange)),
      'midiTallerRows' => look((l) => l.rows(1)),
      'midiShorterRows' => look((l) => l.rows(-1)),
      'midiWiderBeats' => look((l) => l.beats(1)),
      'midiNarrowerBeats' => look((l) => l.beats(-1)),
      'midiFileTempo' => midi == null || !midi.file || midi.fileTempo ? null : controller.useFileTempo,
      'selectAll' => _commands.canSelectAll ? _commands.selectAll : null,
      'delete' => _edit.value.delete ? _commands.delete : null,
      _ => _editorCommands[id],
    };
  }

  /// Paste: regions copied in the Instruments tab, while it shows; else Attach Image's image.
  void _paste() => _commands.pastesRegions ? _commands.pasteRegions() : _pasteImage();

  Future<void> _pasteImage() async {
    if (!_commands.pastesImage) return;
    String? problem;
    try {
      if (!await controller.images.paste()) problem = 'There’s no image to paste.'.tr;
    } catch (e) {
      problem = 'Couldn’t paste the image. {error}'.fill({'error': describeError(e)});
    }
    if (problem != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
  }

  /// A drop goes by where it lands: before the score is open anything opens (in a tab of its
  /// own); over the score it is an image; over the timeline, the Instruments tab opens a
  /// project or score and the Audio tab takes a MIDI tempo map or a recording.
  _DropArea _areaAt(Offset global) {
    if (controller.score == null) return _DropArea.home;
    final timelineTop = _top(_timeline);
    if (!_previewShown || timelineTop != null && global.dy >= timelineTop) {
      return controller.tab == BottomTab.audio ? _DropArea.audio : _DropArea.project;
    }
    return _DropArea.image;
  }

  /// The top of [key]'s widget in the window.
  static double? _top(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    return box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero).dy;
  }

  void _dragAt(Offset global) {
    final area = _areaAt(global);
    if (area != _drop) setState(() => _drop = _lastDrop = area);
  }

  /// Where the drop hint for [area] is drawn, in the window's page; null: all of it.
  Rect? _dropRect(_DropArea area) {
    final stack = _dropStack.currentContext?.findRenderObject() as RenderBox?, top = _top(_timeline);
    if (area == _DropArea.home || stack == null || !stack.hasSize || top == null) return null;
    final split = stack.globalToLocal(Offset(0, top)).dy;
    return area == _DropArea.image
        ? Rect.fromLTRB(0, 0, stack.size.width, split)
        : Rect.fromLTRB(0, split, stack.size.width, stack.size.height);
  }

  void _dropped(String path, _DropArea area, Offset global) {
    switch (area) {
      case _DropArea.image:
        _scoreView.currentState?.dropImage(path, global);
      case _DropArea.project:
        if (MediaFormats.isMidi(path) || MediaFormats.isRecording(path)) {
          _snack('Recordings and MIDI files go on the Audio tab!');
        } else {
          widget.onOpen(path);
        }
      case _DropArea.audio:
        if (!_addMedia(path)) _snack('Try a MIDI file or a recording.');
      case _DropArea.home:
        if (MediaFormats.isMidi(path) || MediaFormats.isRecording(path)) {
          _snack('Recordings and MIDI files go on the Audio tab!');
        } else {
          widget.onOpen(path);
        }
    }
  }

  /// Adds the MIDI tempo map or the recording at [path] to the score open; false when it is
  /// neither.
  bool _addMedia(String path) {
    if (MediaFormats.isMidi(path)) {
      unawaited(_guard(() async {
        final taken = await controller.loadMidiTempo(path);
        if (mounted) showMidiWarpsTaken(context, controller, taken);
      }, title: 'Couldn’t Use MIDI File'.tr));
    } else if (MediaFormats.isRecording(path)) {
      unawaited(_guard(() async {
        await controller.loadAudio(path);
        if (mounted) await alignAdded(context, controller);
      }, title: 'Couldn’t Load Recording'.tr));
    } else {
      return false;
    }
    return true;
  }

  /// Edit ▸ Macros…: the app's macros, put together from choices and tried on this project.
  void _editMacros() => showMacrosDialog(context, settings, controller);

  /// A macro's key (⌃1–9 as the app comes): the macro at [index] of the list, where it can be
  /// run ([macroAction]).
  void _runMacro(int index) {
    if (index < settings.macros.length) macroAction(context, controller, settings.macros[index])?.call();
  }

  void _projectSettings() =>
      showProjectSettingsDialog(context, settings, controller,
          editScore: _editScore,
          engraveAgain: _engraveAgain,
          exportLilyPond: _exportLilyPondSource,
          watchLilyPond: _watchLilyPondSource,
          watchedLilyPond: () => _lilyWatcher?.filePath,
          replaceScore: _replaceScore,
          downloadHub: widget.onDownloadHub);

  /// Project Settings ▸ Project Info ▸ Score ▸ Replace…: another score file under this project's
  /// edits and recording, read over the settings window ([leave] unused); or another PDF, set
  /// out in its import first, which takes the window ([leave] closes it). Asks first when the
  /// two differ; picked a score file, the project is a score's, a PDF, a PDF's.
  Future<void> _replaceScore(VoidCallback leave) async {
    final file = await openFile(acceptedTypeGroups: [
      _AppWindowState._replaceableTypes,
      _AppWindowState._scoreTypes,
      _AppWindowState._pdfTypes,
      _AppWindowState._midiTypes,
    ]);
    if (file == null || !mounted || controller.score == null) return;
    if (file.path.toLowerCase().endsWith('.pdf')) {
      leave();
      await _guard(() => _replaceWithPdf(file.path), title: 'Couldn’t Import PDF'.tr);
    } else if (LilyPond.isLilyPond(file.path)) {
      await _guard(() => _replaceWithLilyPond(file.path), title: 'Couldn’t Import LilyPond Score'.tr);
    } else if (MediaFormats.isMidi(file.path)) {
      await _guard(() async {
        final bytes = await File(file.path).readAsBytes();
        await _putInPlace(await document.prepareReplacementWith(fileNameOf(file.path), bytes, midi: true));
      }, title: 'Couldn’t Import MIDI File'.tr);
    } else {
      await _guard(() async => _putInPlace(await document.prepareReplacement(file.path)));
    }
  }

  /// Replace… with the PDF at [path]: set out in its import as one opened is (nothing detected
  /// carried from the open score), which makes the replacement before it leaves (what goes wrong
  /// said there, its work kept), then put in place of the score. Cancelled, nothing changes.
  Future<void> _replaceWithPdf(String path) async {
    final name = fileNameOf(path), bytes = await _readPdf(path);
    final pages = await PdfPages.open(bytes);
    ScoreReplacement? replacement;
    try {
      if (!mounted) return;
      final kept = await showPdfImport(context, pages, name: name, ai: _pdfAi, chooseAi: _choosePdfAi, aiSettings: _pdfAiSettings,
          onImport: (layout) async {
        if (!mounted) return;
        replacement = await document.prepareReplacementWith(name, bytes, pdf: layout, pages: pages);
      });
      // Made, then let go (quitting's Discard as it was made): its pages with it.
      if (kept == null && replacement != null) {
        controller.discardReplacement(replacement!);
        replacement = null;
        return;
      }
    } finally {
      if (replacement == null) pages.close(); // else the replacement's, let go with it
    }
    if (replacement case final made?) await _onItsWay((way) => _putInPlace(made, way: way));
  }

  /// Replace… with the LilyPond score at [path]: engraved by LilyPond (asked for when it isn't
  /// here), then put in place of the score. Cancelled, or engraving nothing, nothing changes.
  Future<void> _replaceWithLilyPond(String path) async {
    final read = await LilySource.readApart(path);
    if (!mounted) return;
    final engraved = await _engraveLilyPond(read, controller.fonts);
    if (engraved == null || !mounted) return;
    final (:source, :run, :score) = engraved;
    Future<void> put([_OnItsWay? way]) async => _putInPlace(
        await document.prepareReplacementWith(source.name, utf8.encode(source.text), lilypond: run.keep(source, score: score)),
        way: way);
    // Put right in the LilyPond editor: its work on its way.
    source.sameAs(read) ? await put() : await _onItsWay(put);
  }

  /// Puts [replacement] in place of the score once the user agrees to what differs (when
  /// anything does), then says what the new file's import found odd. Declined, or let go as an
  /// editor's work on its [way] ([_onItsWay]: its question answered Discard, waited for while it
  /// is up), nothing changes.
  Future<void> _putInPlace(ScoreReplacement replacement, {_OnItsWay? way}) async {
    Future<bool> gone() async => !mounted || widget.closing || (await way?.discarded() ?? false);
    // Closing's questions for its tab answered first (not in its turn below: closing's save is
    // queued behind that).
    Future<bool> closes() async => !mounted || (await _closeAsked ?? false);
    if (await gone() ||
        await closes() ||
        replacement.differences.isNotEmpty &&
            (!mounted || !await confirmReplaceScore(context, replacement.name, replacement.differences)) ||
        await gone()) {
      return controller.discardReplacement(replacement);
    }
    final installed = await document.replaceScore(replacement, gone: gone); // asked again as it goes in
    way?.arrived(); // the project's own question asks from here
    if (!installed) return; // let go as it went in: nothing to say of it
    _stopLilyWatcher();
    final warnings = replacement.score.warnings;
    if (warnings.isEmpty) return;
    // Its tab closed as it went in (closing's save question answered Save, the replacement
    // queued behind that save): built by the next frame, and nothing said over another tab.
    await WidgetsBinding.instance.endOfFrame;
    if (await closes() || !mounted || widget.closing) return;
    await showImportWarnings(context, replacement.name, warnings);
  }

  /// [job] bringing an editor's work into the project (the score made of it, "Replace with …?"
  /// asked, a new project read) once the editor has gone: quitting meanwhile asks first
  /// ([QuitGuards]: Discard Your Changes?, the score staying as it was, or nothing said of one
  /// for a project [made] of it) rather than losing it unasked, until it is in
  /// ([_OnItsWay.arrived]) or the job ends.
  Future<void> _onItsWay(Future<void> Function(_OnItsWay way) job, {bool made = false}) async {
    final way = _OnItsWay(() async {
      if (!mounted || _letGo) return true;
      // Over its own tab, as a project's question is; under a dialog (whose tab that is), it says
      // whose changes they are: as the project's question names it, or its tab before it is read.
      final shown = ModalRoute.of(context)?.isCurrent ?? true;
      if (shown) widget.onShow();
      final discard = await confirmDiscard(context,
          title: shown ? null : 'Discard Your Changes to “{name}”?'.fill({'name': document.title ?? widget.label.value.name}),
          content: made ? null : 'The score stays as it was.'.tr);
      // A project made of it goes now, before quitting (or closing) asks its own question.
      if (discard && made && mounted) {
        _letGo = true;
        widget.onDiscarded();
      }
      return discard;
    });
    QuitGuards.add(way.ask);
    _ways.add(way);
    try {
      await job(way);
    } finally {
      way.arrived();
      QuitGuards.remove(way.ask);
      _ways.remove(way);
    }
  }

  /// The editors' work on its way into the project ([_onItsWay]): asked about before its tab
  /// closes too.
  final _ways = <_OnItsWay>[];

  /// The Script panel's text not applied ([TextEditing.unapplied]): asked about before quitting
  /// or closing the tab as an editor's work on its way in is, the panel shown with it; not one of
  /// [_ways], as reading the project again takes what changed into it.
  _OnItsWay? _unapplied;

  void _unappliedChanged() {
    final pending = controller.text.unapplied.value != null;
    if (pending == (_unapplied != null)) return;
    if (!pending) {
      QuitGuards.remove(_unapplied!.ask);
      _unapplied = null;
      return;
    }
    final way = _unapplied = _OnItsWay(asksAgain: true, () async {
      if (!mounted || _letGo || controller.text.unapplied.value == null) return true;
      final shown = ModalRoute.of(context)?.isCurrent ?? true;
      if (shown) {
        widget.onShow();
        // The Script shown with it where it can be left again: its button on the Instruments
        // tab's bar ([_settingsChanged]), the timeline shown.
        if (settings.toolbarOf(BarKind.instruments).holds(BarItem.script)) {
          if (!_timelineShown) _showTimeline(true);
          controller
            ..tab = BottomTab.instruments
            ..lanes.scripting = true;
        }
      }
      return confirmDiscard(context,
          title: shown ? null : 'Discard Your Changes to “{name}”?'.fill({'name': document.title ?? widget.label.value.name}),
          content: 'The project stays as it was.'.tr);
    });
    QuitGuards.add(way.ask);
  }

  /// Closing's questions for this tab while they are asked (its save question, a Save panel), then
  /// whether it went ([_AppWindowState._close]): "Replace with …?" and an import's warnings wait
  /// for the answer ([_putInPlace]), and aren't put over another tab once it has gone.
  Future<bool>? _closeAsked;

  /// What the tab was opened with was made and then let go ([ProjectPage.onDiscarded]).
  bool _letGo = false;

  /// Whether [_editScore] is reading the score for the editor.
  bool _readingScore = false;

  /// Project Settings ▸ Project Info ▸ Score ▸ Edit…: the score's MusicXML in the score editor;
  /// what is edited there replaces the score (this project's edits and recording kept; asks
  /// first when the two differ).
  Future<void> _editScore() async {
    final loaded = controller.score;
    if (loaded == null || controller.isMidi) return; // a MIDI project's notes are its file's
    if (loaded.pdf case final pdf?) return _editPdf(pdf.layout);
    if (controller.lilypond case final lilypond?) return _editLilyPond(lilypond);
    final name = '${stemOf(controller.fileName ?? document.title ?? 'Score')}.musicxml';
    // Read off the main isolate (the window would stand still for a long score); another score
    // opened meanwhile isn't this one's to edit (the same engraved again is), and a second
    // Edit… waits for the first.
    if (_readingScore) return;
    _readingScore = true;
    final EditableScore score;
    try {
      score = await EditableScore.parseApart(loaded.musicXML);
    } on Object catch (e) {
      await _guard(() => Future.error(e), title: 'Couldn’t Edit Score'.tr);
      return;
    } finally {
      _readingScore = false;
    }
    if (!mounted || controller.score?.musicXML != loaded.musicXML) return;
    // Its bars numbered as the project shows them.
    if (controller.firstBar case final first?) score.barNumberShift = first - loaded.metadata.firstBarNumber;
    // Prepare and confirm the replacement before leaving the editor so a Verovio error or a
    // cancelled differences dialog keeps all edits intact inside the score editor.
    ScoreReplacement? replacement;
    final kept = await showScoreEditor(
      context,
      score,
      name: name,
      onDone: (xml, barMap) async {
        if (!mounted) return false;
        if (controller.score?.musicXML != loaded.musicXML) throw StateError('Another score was opened meanwhile.');
        final made = await document.prepareReplacementWith(name, utf8.encode(xml), barMap: barMap);
        if (!mounted) {
          controller.discardReplacement(made);
          return false;
        }
        if (made.differences.isNotEmpty && !await confirmReplaceScore(context, made.name, made.differences)) {
          controller.discardReplacement(made);
          return false;
        }
        if (replacement case final previous?) controller.discardReplacement(previous);
        replacement = made;
        return true;
      },
    );
    if (replacement case final made?) {
      if (kept == null) return controller.discardReplacement(made);
      // Differences were already confirmed in onDone; install directly.
      await _guard(
          () => _onItsWay((way) => _putInPlace(
                ScoreReplacement(
                  name: made.name,
                  bytes: made.bytes,
                  score: made.score,
                  state: made.state,
                  differences: const [],
                  replacing: made.replacing,
                  opened: made.opened,
                  revision: made.revision,
                  pages: made.pages,
                ),
                way: way,
              )),
          title: 'Couldn’t Edit Score'.tr);
    }
  }

  /// Project Info ▸ Score ▸ Edit… for a PDF score: its import again, which makes the replacement
  /// before it leaves (what goes wrong said there, its work kept); what is set there replaces the
  /// score, as the score editor's does.
  Future<void> _editPdf(PdfScoreLayout layout) async {
    final pages = controller.pdfPages, bytes = controller.source?.bytes;
    final name = controller.fileName ?? 'Score.pdf';
    if (pages == null || bytes == null) return;
    ScoreReplacement? replacement;
    final kept = await showPdfImport(context, pages, name: name, layout: layout, ai: _pdfAi, chooseAi: _choosePdfAi, aiSettings: _pdfAiSettings,
        onImport: (next) async {
      if (!mounted) return;
      // The layout is the PDF's the import is open on: another score opened meanwhile isn't it.
      if (controller.pdfPages != pages) throw StateError('Another score was opened meanwhile.');
      replacement = await document.prepareReplacementWith(name, bytes, pdf: next);
    });
    if (replacement case final made?) {
      // Made, then let go (quitting's Discard as it was made).
      if (kept == null) return controller.discardReplacement(made);
      await _guard(() => _onItsWay((way) => _putInPlace(made, way: way)), title: 'Couldn’t Edit Score'.tr);
    }
  }

  /// Project Info ▸ Score ▸ Edit… for a LilyPond score: its source in the LilyPond editor, as
  /// LilyPond last engraved it (or as it engraved it again just now, [run]: Done keeps that
  /// unchanged too); what is engraved there replaces the score, as the score editor's does.
  Future<void> _editLilyPond(LilyPondProject lilypond, {LilyPondRun? run}) async {
    final name = controller.fileName ?? 'score.ly';
    final source = LilySource.of(name, utf8.decode(controller.source!.bytes, allowMalformed: true), lilypond);
    final textFont = await LilyPond.textFontFor(controller.fonts.text);
    if (!mounted) return;
    final edit = await showLilyPondEditor(context, source,
        run: run ?? LilyPondRun.of(lilypond),
        score: LilyPondBook.pickedIn(lilypond.data),
        outdated: run == null && lilypond.outdated,
        changed: run != null,
        textFont: textFont,
        downloadHub: widget.onDownloadHub,
        cura: CuraCodeRuns.of(controller, 'lilypond', CuraCodeKinds.lilyPond, controller: controller));
    if (edit == null || !mounted) return;
    await _guard(
        () => _onItsWay((way) async => _putInPlace(
            await document.prepareReplacementWith(name, utf8.encode(edit.source.text), lilypond: edit.run.keep(edit.source, score: edit.score)),
            way: way)),
        title: 'Couldn’t Edit Score'.tr);
  }

  /// Project Info ▸ Score ▸ Engrave Again, for a LilyPond score engraved by an older Curator (or
  /// an older LilyPond): its source engraved again as it is, the same of a file's several scores,
  /// and put in place of the score as the editor's Done does. Where LilyPond engraves nothing, its
  /// errors are said, and Edit… opens the editor; where it says of errors, the editor shows them
  /// with what it engraved, which its Done keeps.
  Future<void> _engraveAgain() async {
    final lilypond = controller.lilypond, bytes = controller.source?.bytes;
    if (lilypond == null || bytes == null) return;
    final name = controller.fileName ?? 'score.ly';
    final source = LilySource.of(name, utf8.decode(bytes, allowMalformed: true), lilypond);
    final textFont = await LilyPond.textFontFor(controller.fonts.text);
    if (!mounted) return;
    LilyPondRun? run;
    final picked = LilyPondBook.pickedIn(lilypond.data), top = LilyPondBook.layoutPositionIn(lilypond.data);
    await _guard(
        () async => run = await engraveWithLilyPond(context, source,
            textFont: textFont, onlyScore: top, pickedIndex: picked, downloadHub: widget.onDownloadHub),
        title: 'Couldn’t Edit Score'.tr);
    // Another score put in meanwhile: this one's engraving isn't its.
    if (run == null || !mounted || !identical(controller.lilypond, lilypond)) return;
    if (!run!.engraved) {
      if (await showLilyPondErrors(context, name, run!, canEdit: true) && mounted && identical(controller.lilypond, lilypond)) {
        await _editLilyPond(lilypond);
      }
      return;
    }
    if (run!.problems.any((p) => p.error)) return _editLilyPond(lilypond, run: run);
    final kept = run!.keep(source, score: LilyPondBook.pickedIn(lilypond.data));
    await _guard(() => _onItsWay((way) async => _putInPlace(await document.prepareReplacementWith(name, bytes, lilypond: kept), way: way)),
        title: 'Couldn’t Edit Score'.tr);
  }

  /// Active watcher syncing an external LilyPond file on disk into this project on save.
  LilySourceWatcher? _lilyWatcher;
  DownloadCancel? _lilyWatchCancel;

  void _stopLilyWatcher() {
    _lilyWatcher?.dispose();
    _lilyWatcher = null;
    _lilyWatchCancel?.cancel();
    _lilyWatchCancel = null;
  }

  /// Project Info ▸ Score ▸ Export Source…: writes the LilyPond main file and included files into
  /// a chosen folder on disk.
  Future<void> _exportLilyPondSource() async {
    final lilypond = controller.lilypond, bytes = controller.source?.bytes;
    if (lilypond == null || bytes == null) return;
    final dir = await getDirectoryPath(confirmButtonText: 'Export'.tr);
    if (dir == null || !mounted) return;
    final name = controller.fileName ?? 'score.ly';
    final source = LilySource.of(name, utf8.decode(bytes, allowMalformed: true), lilypond);
    await _guard(() async {
      source.exportTo(Directory(dir));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Exported “{name}”.'.fill({'name': name}))));
      }
    }, title: 'Couldn’t Export Source'.tr);
  }

  /// Project Info ▸ Score ▸ Watch File… / Stop Watching: links an external `.ly` file on disk so
  /// saving it in Frescobaldi, VS Code, or Neovim automatically re-engraves and reloads here.
  Future<void> _watchLilyPondSource() async {
    if (_lilyWatcher != null) {
      _stopLilyWatcher();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Stopped watching LilyPond file.'.tr)));
      }
      return;
    }
    final file = await openFile(acceptedTypeGroups: [_AppWindowState._lilyPondTypes]);
    if (file == null || !mounted || !controller.isLilyPond) return;
    if (!await ensureLilyPond(context, downloadHub: widget.onDownloadHub) || !mounted || !controller.isLilyPond) return;
    await _guard(() async {
      final initial = await LilySource.readApart(file.path);
      if (!mounted || !controller.isLilyPond) return;
      _stopLilyWatcher();
      final watcher = LilySourceWatcher(filePath: file.path, onChanged: _reloadWatchedLilyPond);
      await watcher.start(initial: initial);
      if (!mounted || !controller.isLilyPond) {
        watcher.dispose();
        return;
      }
      _lilyWatcher = watcher;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Watching “{name}” for changes.'.fill({'name': fileNameOf(file.path)}))));
    }, title: 'Couldn’t Open Score'.tr);
  }

  Future<void> _reloadWatchedLilyPond(LilySource fresh) async {
    final lilypond = controller.lilypond;
    if (!mounted || lilypond == null) return;
    _lilyWatchCancel?.cancel();
    final cancel = _lilyWatchCancel = DownloadCancel();
    try {
      final textFont = await LilyPond.textFontFor(controller.fonts.text);
      final picked = LilyPondBook.pickedIn(lilypond.data), top = LilyPondBook.layoutPositionIn(lilypond.data);
      var run = await LilyPond.engrave(fresh, textFont: textFont, onlyScore: top, pickedIndex: picked, cancel: cancel);
      if (!run.engraved && !cancel.cancelled) {
        run = await LilyPond.engrave(fresh, textFont: textFont, cancel: cancel);
      }
      if (!mounted || cancel.cancelled || !identical(controller.lilypond, lilypond)) return;
      if (!run.engraved) {
        final msg = lilyPondErrors(run).firstOrNull ?? 'LilyPond found an error.'.tr;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        return;
      }
      final kept = run.keep(fresh, score: picked);
      final replacement = await document.prepareReplacementWith(fresh.name, utf8.encode(fresh.text), lilypond: kept);
      if (!mounted || cancel.cancelled || !identical(controller.lilypond, lilypond)) {
        return controller.discardReplacement(replacement);
      }
      final installed = await document.replaceScore(replacement, gone: () async => !mounted || cancel.cancelled);
      if (installed && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reloaded “{name}”.'.fill({'name': fresh.name}))));
      }
    } on DownloadException {
      // superseded by a newer save
    } catch (e) {
      if (mounted && !cancel.cancelled) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(describeError(e))));
      }
    } finally {
      if (_lilyWatchCancel == cancel) _lilyWatchCancel = null;
    }
  }

  /// File ▸ Export Video… (⌘E): offers the project's (or the score's) name for the video.
  void _exportVideo() {
    if (!controller.canExport) return;
    showExportDialog(context, controller, settings, suggestedName: stemOf(document.title ?? 'Curator'));
  }

  /// File ▸ Export to Web…: offers the project's (or the score's) name for the page.
  void _exportWeb() {
    if (!controller.canExport) return;
    showWebExportDialog(context, controller, settings, suggestedName: stemOf(document.title ?? 'Curator'));
  }

  /// File ▸ Attacca ▸ Connect Attacca…: a recording in a DAW to follow; while one is, stops.
  void _followDaw() {
    if (controller.score == null) return;
    controller.daw.following != null ? controller.daw.stop() : showDawFollowDialog(context, controller);
  }

  /// File ▸ Attacca ▸ Record from DAW…: the recording followed, as the DAW plays it.
  void _recordFromDaw() {
    if (controller.daw.following != null) recordFromDaw(context, controller);
  }

  // MARK: View

  /// View ▸ Hide / Show Preview: hiding it shows the timeline if that was hidden.
  void _showPreview(bool on) {
    setState(() {
      _previewShown = on;
      if (!on) _timelineShown = true;
    });
    _menusChanged();
  }

  /// View ▸ Hide / Show Timeline: hiding it shows the preview if that was hidden.
  void _showTimeline(bool on) {
    setState(() {
      _timelineShown = on;
      if (!on) _previewShown = true;
    });
    _menusChanged();
  }

  /// View ▸ Customize Toolbar…: a toolbar's items are dragged, the rest to add listed in the
  /// editor's place, until Done, Esc or the item again: the editor's toolbar, or
  /// ([_customizingPanel]) the timeline's in the tab it shows.
  bool _customizing = false, _customizingPanel = false;

  void _customizeToolbar({bool panel = false}) {
    setState(() {
      _customizing = !_customizing;
      _customizingPanel = panel;
    });
    _menusChanged();
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreKeys());
  }

  /// The toolbar being customized; null while none is.
  BarKind? get _customized => !_customizing ? null : _customizingPanel ? BarKind.ofTab(controller.tab.index) : BarKind.editor;

  /// View ▸ Maximize Preview / Timeline: both shown, the other at its smallest (and kept so as
  /// the window is resized, until the divider is dragged).
  void _maximize({required bool timeline}) {
    setState(() {
      _previewShown = _timelineShown = true;
      _timelineHeight = timeline ? double.infinity : _minTimeline;
    });
    _menusChanged();
  }

  @override
  Widget build(BuildContext context) {
    // Closed: the editor goes before the document it shows does.
    if (widget.closing) return const SizedBox.shrink();
    return CuraBarPortal(
      run: _curaRun,
      onClosed: _restoreKeys,
      child: CallbackShortcuts(
        bindings: _customizing ? {const SingleActivator(LogicalKeyboardKey.escape): _customizeToolbar} : _typing ? const {} : _bindings(KeyMap.of(context)),
        child: Focus(
          focusNode: _keys,
          autofocus: true,
          // A click outside a field of the window's (the time, Starts at) hands the keyboard
          // back to its shortcuts, not to the route above them, where Space, T, ⌘Z… would stop.
          child: Actions(
            actions: {
              EditableTextTapOutsideIntent: CallbackAction<EditableTextTapOutsideIntent>(onInvoke: (intent) {
                if (intent.focusNode.hasFocus) _keys.requestFocus();
                return null;
              }),
            },
            child: DropTarget(
              enable: widget.showing && !_customizing && (ModalRoute.of(context)?.isCurrent ?? true),
              onDragEntered: (d) => _dragAt(d.globalPosition),
              onDragUpdated: (d) => _dragAt(d.globalPosition),
              onDragExited: (_) => setState(() => _drop = null),
              onDragDone: (details) {
                final area = _areaAt(details.globalPosition);
                setState(() => _drop = null);
                // Projects and scores dropped together open in a tab each; an image, a recording
                // or a MIDI tempo map is one, the first.
                final opens = area == _DropArea.project || area == _DropArea.home;
                for (final file in opens ? details.files : details.files.take(1)) {
                  _dropped(file.path, area, details.globalPosition);
                }
              },
              // Rebuilt when a score opens, not at every edit: the toolbar, the score and the
              // timeline each follow what they show.
              child: Select(
                listenable: Listenable.merge([controller, _shown]),
                select: () => (score: controller.score, loading: controller.isLoading, shown: _shown.value),
                builder: (context, _) => Scaffold(
                  body: Stack(
                    key: _dropStack,
                    children: [
                      AnimatedSwitcher(
                        duration: motion(context, 320),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        // Semantics stay through the fade (see showAppDialog: the size slider).
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          alwaysIncludeSemantics: true,
                          child: ScaleTransition(scale: Tween(begin: 0.985, end: 1.0).animate(animation), child: child),
                        ),
                        child: controller.score == null
                            ? const SizedBox.expand(key: ValueKey('opening'))
                            : KeyedSubtree(key: const ValueKey('editor'), child: _editor(context)),
                      ),
                      // Until it has opened, too: the score is read before it is engraved.
                      _Busy(visible: controller.isLoading || controller.score == null, stage: controller.loadStage),
                      _DropHint(
                          area: _lastDrop,
                          visible: _drop != null,
                          rect: _dropRect(_lastDrop),
                          attachImage: controller.images.enabled,
                          onScore: controller.automation.scoreInPlace.value),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The window's keys: those the user can change as [keys] has them (Settings ▸ Shortcuts), after
  /// the rest, which are listed as [KeyCommand]s too (a key here is added there, where it keeps
  /// the user from giving it to another command).
  Map<ShortcutActivator, VoidCallback> _bindings(KeyMap keys) {
    // Each as plugins have it when its key is pressed (one may wrap or hide it after this is
    // built): what one put around a command is what its key does, and one hidden does nothing.
    VoidCallback own(String id, VoidCallback action) => switch (widget.plugins) {
          final plugins? => () {
              if (!plugins.hides(id)) plugins.invoke(id, action);
            },
          null => action,
        };
    final does = {for (final MapEntry(:key, :value) in _editorCommands.entries) key: own(key, value)};
    final undo = own('undo', controller.undo), redo = own('redo', controller.redo), paste = own('paste', _paste);
    final copy = own('copy', _commands.copy), cut = own('cut', _commands.cut);
    final delete = own('delete', _commands.delete), selectAll = own('selectAll', _commands.selectAll);
    return {
      // Space plays / pauses — or, in tap mode, marks the bar or beat sounding now.
      const SingleActivator(LogicalKeyboardKey.space): () => _commands.taps ? _commands.space() : does['playPause']!(),
      const SingleActivator(LogicalKeyboardKey.enter): does['playPause']!,
      const SingleActivator(LogicalKeyboardKey.numpadEnter): does['playPause']!,
      // P too: tap mode takes Space.
      const SingleActivator(LogicalKeyboardKey.keyP): does['playPause']!,
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _commands.arrow(-1, fine: false),
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => _commands.arrow(1, fine: false),
      const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true): () => _commands.arrow(-1, fine: true),
      const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true): () => _commands.arrow(1, fine: true),
      const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => _commands.arrow(-1, fine: true, nudge: true),
      const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () => _commands.arrow(1, fine: true, nudge: true),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _commands.vertical(-1),
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _commands.vertical(1),
      const SingleActivator(LogicalKeyboardKey.arrowUp, shift: true): () => _commands.vertical(-1, fine: true),
      const SingleActivator(LogicalKeyboardKey.arrowDown, shift: true): () => _commands.vertical(1, fine: true),
      const SingleActivator(LogicalKeyboardKey.keyA, meta: true): selectAll,
      const SingleActivator(LogicalKeyboardKey.keyA, control: true): selectAll,
      const SingleActivator(LogicalKeyboardKey.delete): delete,
      const SingleActivator(LogicalKeyboardKey.backspace): delete,
      const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): undo,
      const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): redo,
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true): undo,
      const SingleActivator(LogicalKeyboardKey.keyY, control: true): redo,
      // Windows' and Linux's other Redo, as the score editor takes it.
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): redo,
      // Esc ends Customize Toolbar… first.
      const SingleActivator(LogicalKeyboardKey.escape): () => _customizing ? _customizeToolbar() : does['deselect']!(),
      // Instruments tab: the selected regions. Paste: those, or Attach Image's image at the pointer.
      const SingleActivator(LogicalKeyboardKey.keyC, meta: true): copy,
      const SingleActivator(LogicalKeyboardKey.keyC, control: true): copy,
      const SingleActivator(LogicalKeyboardKey.keyX, meta: true): cut,
      const SingleActivator(LogicalKeyboardKey.keyX, control: true): cut,
      const SingleActivator(LogicalKeyboardKey.keyV, meta: true): paste,
      const SingleActivator(LogicalKeyboardKey.keyV, control: true): paste,
      for (final command in const [
        KeyCommand.goToStart,
        KeyCommand.goToEnd,
        KeyCommand.goTo,
        KeyCommand.metronome,
        KeyCommand.tapAnchors,
        KeyCommand.warp,
        KeyCommand.selectTool,
        KeyCommand.drawTool,
        KeyCommand.eraseTool,
        KeyCommand.trimStart,
        KeyCommand.trimEnd,
      ])
        if (keys[command] case final key?) key.activator: does[command.name]!,
      for (final (i, command) in KeyCommand.macros.indexed)
        if (keys[command] case final key?) key.activator: () => _runMacro(i),
    };
  }

  /// The editor's commands that are in no menu, by id ([PluginApi.commands]): what their keys
  /// do, and what a plugin runs.
  Map<String, VoidCallback> get _editorCommands => {
        'playPause': controller.playback.togglePlay,
        'goToStart': () => controller.playback.seek(0),
        'goToEnd': () => controller.playback.seek(controller.playback.duration),
        'goTo': _goTo, // a bar or a time: the toolbar's readout, typed
        'metronome': _toggleMetronome,
        'tapAnchors': _toggleTapMode,
        'warp': _warp,
        // Instruments tab: tools, and trimming the selected regions to the playhead.
        'selectTool': () => _commands.tool(LaneTool.select),
        'drawTool': () => _commands.tool(LaneTool.draw),
        'eraseTool': () => _commands.tool(LaneTool.erase),
        'trimStart': () => _commands.trim(start: true),
        'trimEnd': () => _commands.trim(start: false),
        'deselect': _commands.escape,
      };

  static const _minTimeline = 150.0, _minScore = 180.0;
  double _resizeStart = 0;

  Widget _editor(BuildContext context) {
    // Built here, not in the layout builder: resizing the window lays them out again, the
    // same widgets, without rebuilding them at every step of the drag.
    final toolbar = EditorToolbar(
      controller: controller,
      document: document,
      // As plugins have them: the toolbar's Export does what the menu's does.
      onExportVideo: () => (widget.plugins?.wrapped('exportVideo', _exportVideo) ?? _exportVideo)(),
      onExportWeb: () => (widget.plugins?.wrapped('exportWeb', _exportWeb) ?? _exportWeb)(),
      videoRatio: settings.videoRatio,
      onVideoRatio: (r) => settings.videoRatio = r,
      // While the tab bar is hidden, its tabs (Home among them) are a click away.
      onShowTabBar: settings.tabBar ? null : () => settings.tabBar = true,
      readout: _readout,
      onReadoutClosed: _restoreKeys,
      playerMap: settings.playerMap,
      onPlayerMap: (on) => settings.playerMap = on,
      onMidiView: (on) => settings.midiView = on,
      layout: settings.toolbarOf(BarKind.editor),
      onLayout: settings.setToolbar,
      customizing: _customizing && !_customizingPanel,
      onCustomize: _customizeToolbar,
      commands: widget.commands,
      commandsChanged: widget.commandsChanged,
    );
    final view = ScoreView(
      key: _scoreView,
      controller: controller,
      aspectRatio: settings.videoFormat.aspectRatio,
    );
    // The toolbar's switch (View ▸ Show Player Map): the map in the score's place. The score is
    // kept, offstage, so it comes back as it was, and shows while the music plays what the
    // Video tab's View lane has.
    final score = Expanded(
      child: Select<bool>(
        listenable: controller,
        select: () => settings.playerMap && !controller.automation.playsViews,
        builder: (context, map) => Stack(fit: StackFit.expand, children: [
          Offstage(offstage: map, child: view),
          if (map) PlayerMapPanel(controller: controller, aspectRatio: settings.videoFormat.aspectRatio),
        ]),
      ),
    );
    // Working in the timeline leaves the image selected in the score.
    // Keyed so it keeps its state when the preview is hidden or shown around it.
    final timeline = KeyedSubtree(
      key: _timeline,
      child: Listener(
        onPointerDown: (_) => controller.images.select(null),
        child: BottomPanel(
          controller: controller,
          layoutOf: settings.toolbarOf,
          onLayout: settings.setToolbar,
          onCustomize: () => _customizeToolbar(panel: true),
          commands: widget.commands,
          commandsChanged: widget.commandsChanged,
        ),
      ),
    );
    final parts = LayoutBuilder(builder: (context, constraints) {
      final maxTimeline = math.max(_minTimeline, constraints.maxHeight - _minScore - 7);
      final timelineHeight = _timelineHeight.clamp(_minTimeline, maxTimeline);
      // View ▸ Hide: the part left takes the whole height.
      return Column(
        children: [
          if (_previewShown) score,
          if (_previewShown && _timelineShown)
            _ResizeHandle(
              height: timelineHeight,
              min: _minTimeline,
              max: maxTimeline,
              onDragStart: () => _resizeStart = timelineHeight,
              onDrag: (totalDy) => setState(() => _timelineHeight = (_resizeStart - totalDy).clamp(_minTimeline, maxTimeline)),
              onReset: () => setState(() => _timelineHeight = 300.0.clamp(_minTimeline, maxTimeline)),
              onStep: (dy) => setState(() => _timelineHeight = (timelineHeight + dy).clamp(_minTimeline, maxTimeline)),
            ),
          if (_timelineShown)
            _previewShown ? SizedBox(height: timelineHeight, child: timeline) : Expanded(child: timeline),
        ],
      );
    });
    return Column(children: [
      // (While the timeline's is customized, the editor's is there to be seen.)
      IgnorePointer(
        ignoring: _customizing && _customizingPanel,
        child: ExcludeFocus(
          excluding: _customizing && _customizingPanel,
          child: Opacity(opacity: _customizing && _customizingPanel ? 0.45 : 1, child: toolbar),
        ),
      ),
      Expanded(
        // View ▸ Customize Toolbar…: what can be added, over the editor, which keeps its state
        // under it, with the timeline's bar under the editor's. Which toolbar it is of follows
        // the timeline's tab, once it is the timeline's.
        child: Stack(fit: StackFit.expand, children: [
          ExcludeFocus(excluding: _customizing, child: parts),
          if (_customizing)
            Select(
              listenable: controller,
              select: () => controller.tab,
              builder: (context, _) => ToolbarCustomizer(
                layout: settings.toolbarOf(_customized!),
                onLayout: settings.setToolbar,
                onKind: (kind) {
                  setState(() => _customizingPanel = kind != BarKind.editor);
                  if (kind.tab case final tab?) controller.tab = BottomTab.values[tab];
                },
                onDone: _customizeToolbar,
                bar: PanelBar(
                  controller: controller,
                  layoutOf: settings.toolbarOf,
                  onLayout: settings.setToolbar,
                  customizing: _customizingPanel,
                  commands: widget.commands,
                  commandsChanged: widget.commandsChanged,
                ),
              ),
            ),
        ]),
      ),
    ]);
  }
}

/// Compact dialog fallback for Go To (⌘G) when the toolbar readout isn't visible or focusable.
class _GoToDialog extends StatefulWidget {
  const _GoToDialog({required this.controller});
  final EditorController controller;

  @override
  State<_GoToDialog> createState() => _GoToDialogState();
}

class _GoToDialogState extends State<_GoToDialog> {
  final _field = TextEditingController();
  bool _wrong = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    if (widget.controller.playback.goTo(_field.text)) {
      Navigator.pop(context);
    } else {
      setState(() => _wrong = true);
    }
  }

  @override
  Widget build(BuildContext context) => AppDialog(
        title: Text('Go to bar or time'.tr),
        content: SizedBox(
          width: dialogWidth(context, 260),
          child: AppTextField(
            controller: _field,
            label: '',
            hint: 'Bar or m:ss',
            autofocus: true,
            bad: _wrong,
            onChanged: (_) {
              if (_wrong) setState(() => _wrong = false);
            },
            onSubmitted: (_) => _submit(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
          FilledButton(onPressed: _submit, child: Text('Go'.tr)),
        ],
      );
}

/// The divider between the score and the timeline: drag it to share the height, double-click to reset.
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({
    required this.height,
    required this.min,
    required this.max,
    required this.onDragStart,
    required this.onDrag,
    required this.onReset,
    required this.onStep,
  });
  final double height, min, max;
  final VoidCallback onDragStart, onReset;
  final ValueChanged<double> onDrag, onStep;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  bool _hover = false, _dragging = false;
  double _dragOriginY = 0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final active = _hover || _dragging;
    final canInc = widget.height < widget.max, canDec = widget.height > widget.min;
    return Semantics(
      slider: true,
      value: '${widget.height.round()}',
      increasedValue: canInc ? '${math.min(widget.max, widget.height + 24).round()}' : null,
      decreasedValue: canDec ? '${math.max(widget.min, widget.height - 24).round()}' : null,
      onIncrease: canInc ? () => widget.onStep(24) : null,
      onDecrease: canDec ? () => widget.onStep(-24) : null,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeUpDown,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          supportedDevices: kDragDevices,
          onDoubleTap: widget.onReset,
          onVerticalDragStart: (d) {
            _dragOriginY = d.globalPosition.dy;
            setState(() => _dragging = true);
            widget.onDragStart();
          },
          onVerticalDragEnd: (_) => setState(() => _dragging = false),
          onVerticalDragCancel: () => setState(() => _dragging = false),
          onVerticalDragUpdate: (d) => widget.onDrag(d.globalPosition.dy - _dragOriginY),
          child: AnimatedContainer(
            duration: stateDuration(motion(context, 150)),
            height: 7,
            decoration: BoxDecoration(
              color: active ? colors.accentWash : colors.chrome,
              border: Border(top: BorderSide(color: colors.line)),
            ),
            alignment: Alignment.center,
            child: AnimatedContainer(
              duration: stateDuration(motion(context, 150)),
              width: active ? 44 : 32,
              height: 3,
              decoration: BoxDecoration(
                color: active ? colors.accent : colors.activity,
                borderRadius: AppStyle.of(context).radius(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A veil with a spinner while a score is engraved; fades in and out (then lets go of the
/// spinner, which would otherwise turn on unseen).
/// Over the page while a score opens: how far it has got, a bar creeping on to where its stage
/// ends ([LoadStage]; before it is read, a bar running to and fro).
class _Busy extends StatefulWidget {
  const _Busy({required this.visible, required this.stage});
  final bool visible;
  final ValueListenable<LoadStage?> stage;

  @override
  State<_Busy> createState() => _BusyState();
}

class _BusyState extends State<_Busy> {
  late bool _built = widget.visible; // until it has faded out

  @override
  void didUpdateWidget(_Busy old) {
    super.didUpdateWidget(old);
    if (widget.visible) _built = true;
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: !widget.visible,
        child: AnimatedOpacity(
          opacity: widget.visible ? 1 : 0,
          duration: motion(context, 200),
          onEnd: () {
            if (!widget.visible && mounted) setState(() => _built = false);
          },
          child: !_built
              ? const SizedBox.expand()
              : ColoredBox(
                  color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.75),
                  child: Center(
                    child: ValueListenableBuilder<LoadStage?>(
                      valueListenable: widget.stage,
                      builder: (context, stage, _) => Column(mainAxisSize: MainAxisSize.min, children: [
                        const SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
                        const SizedBox(height: 14),
                        Text(
                            switch (stage) {
                              null => 'Opening…',
                              LoadStage.reading => 'Reading score…',
                              LoadStage.engraving => 'Engraving…',
                              LoadStage.measuring => 'Measuring…',
                            }
                                .tr,
                            style: TextStyle(color: context.colors.textMuted)),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: 220,
                          child: stage == null
                              ? LinearProgressIndicator(minHeight: 4, borderRadius: AppStyle.of(context).radius(2))
                              // Each stage's share, crept over in about the time it takes.
                              : TweenAnimationBuilder<double>(
                                  tween: Tween(
                                      begin: 0,
                                      end: switch (stage) {
                                    LoadStage.reading => 0.35,
                                    LoadStage.engraving => 0.85,
                                    LoadStage.measuring => 0.97,
                                  }),
                                  duration: Duration(milliseconds: stage == LoadStage.engraving ? 2500 : 900),
                                  curve: Curves.easeOutCubic,
                                  builder: (context, value, _) => LinearProgressIndicator(
                                      value: value, minHeight: 4, borderRadius: AppStyle.of(context).radius(2)),
                                ),
                        ),
                      ]),
                    ),
                  ),
                ),
        ),
      );
}

/// Shown while a file is dragged over the window.
/// Where a dropped file goes (see [_ProjectPageState._areaAt]).
enum _DropArea { home, image, project, audio }

class _DropHint extends StatelessWidget {
  const _DropHint({required this.area, required this.visible, required this.rect, required this.attachImage, this.onScore = true});
  final _DropArea area;
  final bool visible;

  /// Where it is drawn; null: the whole page.
  final Rect? rect;

  /// Whether Attach Image is on, and whether the preview is the score in its place on the
  /// toolbar's Score page ([AutomationEditing.scoreInPlace]): an image goes in only with both.
  final bool attachImage, onScore;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (icon, title, detail) = switch (area) {
      _DropArea.home => (AppIcon.drop.of(context), 'Drop to open', 'A project, or a MusicXML, PDF or LilyPond score'),
      _DropArea.project => (AppIcon.drop.of(context), 'Drop to open', 'A project, or a MusicXML, PDF or LilyPond score'),
      _DropArea.audio => (AppIcon.audio.of(context), 'Drop to add', 'A MIDI tempo map or a recording'),
      _DropArea.image when !attachImage => (AppIcon.noImage.of(context), 'Attach Image is off', 'Turn on in Project Settings ▸ Extensions'),
      _DropArea.image when !onScore => (AppIcon.noImage.of(context), 'Images go on the score', 'Show the score first'),
      _DropArea.image => (AppIcon.image.of(context), 'Drop to add an image', 'SVG, PNG, GIF, JPEG…'),
    };
    final hint = IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: motion(context, 160),
        child: AnimatedScale(
          scale: visible ? 1 : 0.98,
          duration: motion(context, 200),
          curve: Curves.easeOutCubic,
          child: Container(
            margin: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.accentWash.withValues(alpha: 0.85),
              border: Border.all(color: colors.accent, width: 2),
              borderRadius: AppStyle.of(context).radius(16),
            ),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 40, color: colors.accentStrong),
                const SizedBox(height: 10),
                Text(title.tr, style: Theme.of(context).textTheme.titleLarge?.copyWith(color: colors.text)),
                const SizedBox(height: 4),
                Text(detail.tr, style: TextStyle(fontSize: 12.5, color: colors.textMuted)),
              ]),
            ),
          ),
        ),
      ),
    );
    final r = rect;
    return r == null ? Positioned.fill(child: hint) : Positioned.fromRect(rect: r, child: hint);
  }
}

/// An editor's work on its way into the project, once the editor has gone
/// ([_ProjectPageState._onItsWay]): asked about before quitting until it is in.
class _OnItsWay {
  _OnItsWay(this._confirm, {this.asksAgain = false});

  /// Discard Your Changes?: true lets it go.
  final Future<bool> Function() _confirm;

  /// Whether a Discard answers only the question it was given to, the work staying where it is
  /// (the Script panel's text: a close or quit given up at a later question keeps it, and the
  /// next asks again).
  final bool asksAgain;

  bool _arrived = false, _discarded = false;
  Future<bool>? _asking;

  /// Quitting's question ([QuitGuards]): asked again while it is up, the answer is that one's;
  /// nothing asked once it is in the project or let go. True: the app may quit.
  Future<bool> ask() => _arrived || _discarded && !asksAgain
      ? Future.value(true)
      : _asking ??= _confirm().then((discard) => _discarded = discard).whenComplete(() => _asking = null);

  /// Whether it was let go: with the question up, once it is answered (what is made meanwhile
  /// waits for it, as an editor's Done does).
  Future<bool> discarded() async {
    await _asking;
    return _discarded;
  }

  /// In the project (or no longer coming): its project's own question asks from here.
  void arrived() => _arrived = true;
}
