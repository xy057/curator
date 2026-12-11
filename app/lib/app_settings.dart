import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show Color, ThemeMode;
import 'package:score_engine/score_engine.dart'
    show CuraMemory, CuraPrefs, CuraSession, CuraWire, EngravingOptions, LaneMacro, MusicFont, PdfAiExamResult, ScoreMotion, ScoreTypography, TextDynamics, TextFonts;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_providers.dart';
import 'app_colors.dart';
import 'cura_prefs.dart';
import 'key_bindings.dart';
import 'l10n/l10n.dart';
import 'lilypond.dart' show LilyPond;
import 'remote_ai.dart';
import 'toolbar_layout.dart';
import 'updater.dart' show UpdateChannel;
import 'video_export.dart';
import 'window_chrome.dart' show WindowFrame;

/// Preferences that apply to every project (Settings…, ⌘,).
class AppSettings extends ChangeNotifier {
  AppSettings._(this._prefs)
      : _autosave = Duration(seconds: _prefs?.getInt(_autosaveKey) ?? defaultAutosave.inSeconds),
        _undoSteps = _prefs?.getInt(_undoKey) ?? defaultUndoSteps,
        _themeMode = ThemeMode.values.asNameMap()[_prefs?.getString(_themeKey)] ?? ThemeMode.system,
        _customAccent = _readColor(_prefs, _customAccentKey),
        _accent = AccentColor.named(_prefs?.getString(_accentKey)) ?? AccentColor.sky,
        _uiStyle = UiStyle.named(_prefs?.getString(_uiStyleKey)) ?? UiStyle.refined,
        _textSize = TextSize.values.asNameMap()[_prefs?.getString(_textSizeKey)] ?? TextSize.medium,
        _density = UiDensity.values.asNameMap()[_prefs?.getString(_densityKey)] ?? UiDensity.standard,
        _reduceMotion = _prefs?.getBool(_reduceMotionKey) ?? false,
        _alignAddedRecordings = _prefs?.getBool(_alignAddedKey) ?? true,
        _dawLink = _prefs?.getBool(_dawLinkKey) ?? true,
        _autoCurateImported = _prefs?.getBool(_autoCurateKey) ?? true,
        _autoCuratePdf = _prefs?.getBool(_autoCuratePdfKey) ?? false,
        _fineSeek = _readStep(_prefs, _fineSeekKey, fineSeekChoices, defaultFineSeek),
        _anchorNudge = _readStep(_prefs, _anchorNudgeKey, anchorNudgeChoices, defaultAnchorNudge),
        _language = AppLanguage.named(_prefs?.getString(_languageKey)),
        _transition = _prefs?.getDouble(_transitionKey) ?? defaultTransition,
        _musicFont = _prefs?.getString(_musicFontKey) ?? MusicFont.bravura.name,
        _textFont = _prefs?.getString(_textFontKey) ?? TextFonts.academico,
        _embedFont = _prefs?.getBool(_embedFontKey) ?? defaultEmbedFont,
        _mascotIcon = _prefs?.getBool(_mascotIconKey) ?? false,
        _scrollFollow = (_prefs?.getDouble(_scrollFollowKey) ?? defaultScrollFollow).clamp(0.0, 1.0),
        _motion = _readMotion(_prefs?.getString(_motionKey)),
        _typography = _readTypography(_prefs?.getString(_typographyKey)),
        _recent = List.unmodifiable(_prefs?.getStringList(_recentKey) ?? const <String>[]),
        _videoResolution =
            VideoResolution.values.asNameMap()[_prefs?.getString(_videoResolutionKey)] ?? defaultVideoResolution,
        _videoRatio = VideoRatio.parse(_prefs?.getString(_videoRatioKey) ?? '') ?? VideoRatio.widescreen,
        // Whole numbers until build 49 (24 and 25 were offered then: kept, as typed rates).
        _videoFps = _readFps(_prefs),
        _videoPaper = VideoPaper.values.asNameMap()[_prefs?.getString(_videoPaperKey)] ?? VideoPaper.light,
        _videoCodec = VideoCodec.values.asNameMap()[_prefs?.getString(_videoCodecKey)] ?? defaultVideoCodec,
        _videoTransparent = _prefs?.getBool(_videoTransparentKey) ?? false,
        _engraving = _readEngraving(_prefs?.getString(_engravingKey)),
        _checkForUpdates = _prefs?.getBool(_updatesKey) ?? true,
        _updateChannel = UpdateChannel.values.asNameMap()[_prefs?.getString(_updateChannelKey)] ?? UpdateChannel.release,
        _textDynamics = _prefs?.getBool(_textDynamicsKey) ?? defaultTextDynamics,
        _rehearsalInRow = _prefs?.getBool(_rehearsalInRowKey) ?? defaultRehearsalInRow,
        _centeredLyrics = _prefs?.getBool(_centeredLyricsKey) ?? defaultCenteredLyrics,
        _dynamicsBetween = _prefs?.getBool(_dynamicsBetweenKey) ?? defaultDynamicsBetween,
        legacyExtensions = _readLegacyExtensions(_prefs),
        _videoSubtitles = _prefs?.getBool(_videoSubtitlesKey) ?? false,
        _videoChapters = _prefs?.getBool(_videoChaptersKey) ?? true,
        _tabBar = _prefs?.getBool(_tabBarKey) ?? true,
        _playerMap = _prefs?.getBool(_playerMapKey) ?? false,
        _midiView = _prefs?.getBool(_midiViewKey) ?? false,
        _rememberWindow = _prefs?.getBool(_rememberWindowKey) ?? true,
        _windowFrame = WindowFrame.parse(_prefs?.getString(_windowFrameKey)),
        _aiProviders = List.unmodifiable(AiProvider.read(_prefs?.getString(_aiProvidersKey))),
        _pdfAiModel = _prefs?.getString(_pdfAiModelKey) ?? '',
        _pdfAiExams = _readPdfAiExams(_prefs?.getString(_pdfAiExamsKey)),
        _curaModel = _prefs?.getString(_curaModelKey) ?? '',
        _curaContext = switch (_prefs?.getInt(_curaContextKey)) { final n? when curaContexts.contains(n) => n, _ => 0 },
        _curaHelpers = _prefs?.getBool(_curaHelpersKey) ?? true,
        _curaHelpersWrite = _prefs?.getBool(_curaHelpersWriteKey) ?? true,
        _curaInstructions = _capped(_prefs?.getString(_curaInstructionsKey) ?? ''),
        _curaAbout = _capped(_prefs?.getString(_curaAboutKey) ?? ''),
        _curaLanguage = _prefs?.getString(_curaLanguageKey) ?? '',
        _curaDetailed = _prefs?.getBool(_curaDetailedKey) ?? false,
        _curaAskFirst = _prefs?.getBool(_curaAskFirstKey) ?? false,
        _curaMemoryOn = _prefs?.getBool(_curaMemoryOnKey) ?? true,
        _curaMemory = List.unmodifiable(CuraNotes.read(_prefs?.getString(_curaMemoryKey))),
        _curaCommands = List.unmodifiable(CuraCommands.read(_prefs?.getString(_curaCommandsKey))),
        _curaOwnAgent = RemoteAi.ownAgent = _prefs?.getBool(_curaOwnAgentKey) ?? false,
        _curaMcpPort = switch (_prefs?.getInt(_curaMcpPortKey)) { final n? when n >= curaMcpPorts.start && n <= curaMcpPorts.end => n, _ => defaultCuraMcpPort },
        _curaMcpToken = _prefs?.getString(_curaMcpTokenKey) ?? '',
        _hideAi = _prefs?.getBool(_hideAiKey) ?? false,
        aiHidden = _prefs?.getBool(_hideAiKey) ?? false,
        _engravingPreview = _prefs?.getBool(_engravingPreviewKey) ?? true,
        _pluginsOn = Set.unmodifiable(_prefs?.getStringList(_pluginsOnKey) ?? const <String>[]),
        _webPluginsOn = Set.unmodifiable(_prefs?.getStringList(_webPluginsOnKey) ?? const <String>[]),
        _keys = KeyMap.read(_prefs?.getString(_keysKey)),
        _macros = List.unmodifiable(LaneMacro.read(_prefs?.getString(_macrosKey))),
        _lilyPondPath = _prefs?.getString(_lilyPondPathKey) ?? '',
        _lilyPondIncludes = List.unmodifiable(_prefs?.getStringList(_lilyPondIncludesKey) ?? const <String>[]),
        _toolbars = {for (final kind in BarKind.values) kind: ToolbarLayout.read(kind, _prefs?.getString(_toolbarKey(kind)))} {
    LilyPond.customExecutable = _lilyPondPath;
    LilyPond.extraIncludes = _lilyPondIncludes;
    // Classic is gone: it opens as Refined (UiStyle.named), and is saved so from now on.
    if (_prefs?.getString(_uiStyleKey) == 'classic') _prefs?.setString(_uiStyleKey, _uiStyle.name);
    // A shortcut the app's own command has now: saved as left with none, told once ([keysTaken]).
    keysTaken = _keys.taken;
    if (keysTaken.isNotEmpty) _prefs?.setString(_keysKey, _keys.write());
    final custom = _customAccent;
    if (_prefs?.getString(_accentKey) == 'custom' && custom != null) _accent = AccentColor.custom(custom);
  }

  /// Defaults, kept in memory only (tests, or when there is no preferences store).
  AppSettings.memory() : this._(null);

  static Future<AppSettings> load() async {
    try {
      final prefs = await _store();
      // Before the keys are read: whether a command that asks a remote model is there (and has
      // its key) is this run's, the same while they are read as after.
      RemoteAi.hidden = prefs.getBool(_hideAiKey) ?? false;
      return AppSettings._(prefs);
    } catch (_) {
      return AppSettings.memory();
    }
  }

  /// The preferences store. On Windows it is a JSON file written over whole at each change: one
  /// that can't be read (cut off as it was written: the app quit by force, the power gone) is set
  /// aside (`shared_preferences.json.damaged`) and the store begins again, the settings as they
  /// first were, kept again from then on.
  static Future<SharedPreferences> _store() async {
    try {
      return await SharedPreferences.getInstance();
    } on FormatException {
      if (!Platform.isWindows) rethrow;
      final file = File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}shared_preferences.json');
      if (!file.existsSync()) rethrow;
      file.renameSync('${file.path}.damaged');
      return SharedPreferences.getInstance();
    }
  }

  final SharedPreferences? _prefs;

  static const _autosaveKey = 'autosaveSeconds', _undoKey = 'undoSteps';
  static const _themeKey = 'themeMode', _accentKey = 'accentColor', _transitionKey = 'transition';
  static const _uiStyleKey = 'uiStyle', _customAccentKey = 'customAccent', _textSizeKey = 'textSize';
  static const _densityKey = 'density', _reduceMotionKey = 'reduceMotion', _languageKey = 'language';
  static const _scrollFollowKey = 'scrollFollow', _motionKey = 'scoreMotion', _typographyKey = 'scoreTypography';
  static const _musicFontKey = 'musicFont', _textFontKey = 'textFont', _embedFontKey = 'embedFont';
  static const _mascotIconKey = 'mascotIcon', _alignAddedKey = 'alignAddedRecordings', _dawLinkKey = 'dawLink';
  static const _autoCurateKey = 'autoCurateImported', _autoCuratePdfKey = 'autoCuratePdf', _fineSeekKey = 'fineSeekSeconds';
  static const _anchorNudgeKey = 'anchorNudgeSeconds';
  static const _recentKey = 'recentFiles', _engravingKey = 'engravingOptions', _updatesKey = 'checkForUpdates';
  static const _updateChannelKey = 'updateChannel';
  static const _videoResolutionKey = 'videoResolution', _videoFpsKey = 'videoFps', _videoPaperKey = 'videoPaper';
  static const _videoRatioKey = 'videoRatio', _videoCodecKey = 'videoCodec';
  static const _videoTransparentKey = 'videoTransparent', _videoFrameRateKey = 'videoFrameRate';
  static const _tabBarKey = 'showTabBar', _playerMapKey = 'showPlayerMap', _midiViewKey = 'showMidiView';
  // macOS reads the flag itself, before Dart runs (MainFlutterWindow.swift: "flutter." + this).
  static const _rememberWindowKey = 'rememberWindow', _windowFrameKey = 'windowFrame';
  static const _aiProvidersKey = 'aiProviders', _pdfAiModelKey = 'pdfAiModel', _pdfAiExamsKey = 'pdfAiExams';
  static const _hideAiKey = 'hideAi', _keysKey = 'keyBindings', _pluginsOnKey = 'pluginsOn';
  static const _curaModelKey = 'curaModel', _curaContextKey = 'curaContext', _curaHelpersKey = 'curaHelpers';
  static const _curaHelpersWriteKey = 'curaHelpersWrite', _curaInstructionsKey = 'curaInstructions', _curaAboutKey = 'curaAbout';
  static const _curaLanguageKey = 'curaLanguage', _curaDetailedKey = 'curaDetailed', _curaAskFirstKey = 'curaAskFirst';
  static const _curaMemoryOnKey = 'curaMemoryOn', _curaMemoryKey = 'curaMemory', _curaCommandsKey = 'curaCommands';
  static const _curaOwnAgentKey = 'curaOwnAgent', _curaMcpPortKey = 'curaMcpPort', _curaMcpTokenKey = 'curaMcpToken';
  static const _webPluginsOnKey = 'webPluginsOn', _macrosKey = 'macros';
  /// The editor's toolbar under `toolbar`, the timeline's under `toolbar.audio`…
  static String _toolbarKey(BarKind kind) => kind == BarKind.editor ? 'toolbar' : 'toolbar.${kind.name}';
  static const _textDynamicsKey = 'textDynamics', _engravingPreviewKey = 'engravingPreview';
  static const _rehearsalInRowKey = 'rehearsalInRow', _centeredLyricsKey = 'centredLyrics'; // the flag's first spelling, kept
  static const _dynamicsBetweenKey = 'dynamicsBetween';
  static const _lilyPondPathKey = 'lilyPondPath', _lilyPondIncludesKey = 'lilyPondIncludes';

  static Color? _readColor(SharedPreferences? prefs, String key) {
    try {
      return switch (prefs?.getInt(key)) { final argb? => Color(argb), _ => null };
    } catch (_) {
      return null; // not a number
    }
  }

  /// A step saved under [key] (seconds), if one of [choices].
  static double _readStep(SharedPreferences? prefs, String key, List<double> choices, double fallback) {
    try {
      final seconds = prefs?.getDouble(key);
      return choices.contains(seconds) ? seconds! : fallback;
    } catch (_) {
      return fallback; // not a number
    }
  }

  static double _readFps(SharedPreferences? prefs) {
    try {
      return prefs?.getDouble(_videoFrameRateKey) ?? prefs?.getInt(_videoFpsKey)?.toDouble() ?? defaultVideoFps;
    } catch (_) {
      return defaultVideoFps; // not a number
    }
  }
  static const _extensionDefaultsKey = 'extensionDefaults'; // deprecated: read, never written
  static const _captionFontKey = 'captionFont';
  static const _captionCountdownKey = 'captionCountdown', _captionSizeKey = 'captionSize';
  static const _captionAlignKey = 'captionAlign', _captionPlateKey = 'captionPlate';
  static const _videoSubtitlesKey = 'videoSubtitles', _videoChaptersKey = 'videoChapters';
  static const defaultAutosave = Duration(minutes: 2);

  /// Choices offered for autosave; [Duration.zero] turns it off.
  static const autosaveChoices = [
    Duration.zero,
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
    Duration(minutes: 10),
  ];

  /// How often a saved project with changes is written again. Zero: never.
  Duration get autosave => _autosave;
  Duration _autosave;
  set autosave(Duration value) {
    if (value == _autosave) return;
    _autosave = value;
    _prefs?.setInt(_autosaveKey, value.inSeconds);
    notifyListeners();
  }

  static const defaultUndoSteps = 200;

  /// Choices offered for how many steps Undo can go back.
  static const undoStepChoices = [50, 100, 200, 500, 1000];

  /// How many steps Undo can go back (in the instrument lanes and in the sync, each).
  int get undoSteps => _undoSteps;
  int _undoSteps;
  set undoSteps(int value) {
    if (value == _undoSteps) return;
    _undoSteps = value;
    _prefs?.setInt(_undoKey, value);
    notifyListeners();
  }

  // MARK: Appearance

  /// Light, dark, or following the system.
  ThemeMode get themeMode => _themeMode;
  ThemeMode _themeMode;
  set themeMode(ThemeMode value) {
    if (value == _themeMode) return;
    _themeMode = value;
    _prefs?.setString(_themeKey, value.name);
    notifyListeners();
  }

  /// The colour of selections, regions, the playhead…: a swatch, or the user's own.
  AccentColor get accent => _accent;
  AccentColor _accent;
  set accent(AccentColor value) {
    if (value == _accent) return;
    _accent = value;
    _prefs?.setString(_accentKey, value.name);
    if (value.isCustom) {
      _customAccent = value.color;
      _prefs?.setInt(_customAccentKey, value.color.toARGB32());
    }
    notifyListeners();
  }

  /// The user's own accent colour, the last one chosen, kept while a swatch is the accent.
  Color? get customAccent => _customAccent;
  Color? _customAccent;

  /// How the controls look: quiet desktop ones, or Material's as before.
  UiStyle get uiStyle => _uiStyle;
  UiStyle _uiStyle;
  set uiStyle(UiStyle value) {
    if (value == _uiStyle) return;
    _uiStyle = value;
    _prefs?.setString(_uiStyleKey, value.name);
    notifyListeners();
  }

  /// How big the interface's text is.
  TextSize get textSize => _textSize;
  TextSize _textSize;
  set textSize(TextSize value) {
    if (value == _textSize) return;
    _textSize = value;
    _prefs?.setString(_textSizeKey, value.name);
    notifyListeners();
  }

  /// How tightly toolbars, rows and menus are set.
  UiDensity get density => _density;
  UiDensity _density;
  set density(UiDensity value) {
    if (value == _density) return;
    _density = value;
    _prefs?.setString(_densityKey, value.name);
    notifyListeners();
  }

  /// The interface's language; [AppLanguage.system] follows the system's, as does one whose
  /// translations the app no longer carries.
  AppLanguage get language => AppLanguage.values.contains(_language) ? _language : AppLanguage.system;
  AppLanguage _language;
  set language(AppLanguage value) {
    if (value == _language) return;
    _language = value;
    _prefs?.setString(_languageKey, value.name);
    notifyListeners();
  }

  /// The interface without motion: no fades, slides or cross-fades (the score still scrolls and
  /// its staves still come and go as the project says).
  bool get reduceMotion => _reduceMotion;
  bool _reduceMotion;
  set reduceMotion(bool value) {
    if (value == _reduceMotion) return;
    _reduceMotion = value;
    _prefs?.setBool(_reduceMotionKey, value);
    notifyListeners();
  }

  /// Whether a recording added to a score with no anchors yet is aligned at once (Align).
  bool get alignAddedRecordings => _alignAddedRecordings;
  bool _alignAddedRecordings;
  set alignAddedRecordings(bool value) {
    if (value == _alignAddedRecordings) return;
    _alignAddedRecordings = value;
    _prefs?.setBool(_alignAddedKey, value);
    notifyListeners();
  }

  /// Whether Curator listens for Attacca, the plug-in in a DAW (Settings ▸ General ▸ DAW;
  /// see `DawLink`). On unless turned off.
  bool get dawLink => _dawLink;
  bool _dawLink;
  set dawLink(bool value) {
    if (value == _dawLink) return;
    _dawLink = value;
    _prefs?.setBool(_dawLinkKey, value);
    notifyListeners();
  }

  /// Whether a score imported is auto-curated (its lanes where each part plays, fitted to the
  /// video's frame); off, every staff is shown throughout.
  bool get autoCurateImported => _autoCurateImported;
  bool _autoCurateImported;
  set autoCurateImported(bool value) {
    if (value == _autoCurateImported) return;
    _autoCurateImported = value;
    _prefs?.setBool(_autoCurateKey, value);
    notifyListeners();
  }

  /// Whether a PDF's project (no notes: only what each staff's bars hold) can be auto-curated:
  /// on import (with [autoCurateImported]), Auto-curate and Auto-Curate Lane. Off, its lanes
  /// are drawn by hand.
  bool get autoCuratePdf => _autoCuratePdf;
  bool _autoCuratePdf;
  set autoCuratePdf(bool value) {
    if (value == _autoCuratePdf) return;
    _autoCuratePdf = value;
    _prefs?.setBool(_autoCuratePdfKey, value);
    notifyListeners();
  }

  static const defaultFineSeek = 0.1;

  /// Choices offered for how far ⌥←/→ move the playhead, seconds.
  static const fineSeekChoices = [0.05, 0.1, 0.2, 0.5, 1.0];

  /// How far ⌥←/→ move the playhead, seconds.
  double get fineSeek => _fineSeek;
  double _fineSeek;
  set fineSeek(double value) {
    if (value == _fineSeek || !fineSeekChoices.contains(value)) return;
    _fineSeek = value;
    _prefs?.setDouble(_fineSeekKey, value);
    notifyListeners();
  }

  static const defaultAnchorNudge = 0.01;

  /// Choices offered for how far ←/→ nudge the selected anchors, seconds.
  static const anchorNudgeChoices = [0.001, 0.005, 0.01, 0.02, 0.05];

  /// How far ←/→ nudge the selected anchors, seconds (⇧ always 1 ms).
  double get anchorNudge => _anchorNudge;
  double _anchorNudge;
  set anchorNudge(double value) {
    if (value == _anchorNudge || !anchorNudgeChoices.contains(value)) return;
    _anchorNudge = value;
    _prefs?.setDouble(_anchorNudgeKey, value);
    notifyListeners();
  }

  // MARK: Animation

  static const defaultTransition = 0.3;

  /// Choices offered for how long a staff takes to enter or leave, seconds.
  static const transitionChoices = [0.15, 0.3, 0.5, 0.8, 1.2];

  /// The staff transition new projects start with (each project saves its own; Project
  /// Settings ▸ Display ▸ Save as default).
  double get transition => _transition;
  double _transition;
  set transition(double value) {
    if (value == _transition) return;
    _transition = value;
    _prefs?.setDouble(_transitionKey, value);
    notifyListeners();
  }

  // MARK: Fonts

  /// The music font new projects start with, by name: a bundled one or one installed here
  /// (each project saves its own; one not installed where a score is imported is Bravura).
  String get musicFont => _musicFont;
  String _musicFont;
  set musicFont(String value) {
    if (value == _musicFont || value.trim().isEmpty) return;
    _musicFont = value;
    _prefs?.setString(_musicFontKey, value);
    notifyListeners();
  }

  /// The text font family new projects start with (one not installed is Academico).
  String get textFont => _textFont;
  String _textFont;
  set textFont(String value) {
    if (value == _textFont || value.trim().isEmpty) return;
    _textFont = value;
    _prefs?.setString(_textFontKey, value);
    notifyListeners();
  }

  static const defaultEmbedFont = true;

  /// Whether new projects embed their music font (Project Settings ▸ Engraving ▸ Embed font).
  bool get embedFont => _embedFont;
  bool _embedFont;
  set embedFont(bool value) {
    if (value == _embedFont) return;
    _embedFont = value;
    _prefs?.setBool(_embedFontKey, value);
    notifyListeners();
  }

  /// The mascot in place of the app icon, in the app (AppLogo) and in the Dock or taskbar
  /// (WindowChrome.showAppIcon); a click on the icon in Settings ▸ About toggles it.
  bool get mascotIcon => _mascotIcon;
  bool _mascotIcon;
  set mascotIcon(bool value) {
    if (value == _mascotIcon) return;
    _mascotIcon = value;
    _prefs?.setBool(_mascotIconKey, value);
    notifyListeners();
  }

  static const defaultScrollFollow = 0.4;

  /// How closely the scroll follows the notes in a project without its own (Project Settings ▸
  /// Animation ▸ Save as default), 0–1: 0 glides from beat to beat (as
  /// before 0.2), 1 puts every note under the pointer exactly as it sounds; in between, a
  /// blend. It applies to the preview and to exported videos.
  double get scrollFollow => _scrollFollow;
  double _scrollFollow;
  set scrollFollow(double value) {
    value = value.isFinite ? value.clamp(0.0, 1.0) : defaultScrollFollow;
    if (value == _scrollFollow) return;
    _scrollFollow = value;
    _prefs?.setDouble(_scrollFollowKey, value);
    notifyListeners();
  }

  /// How the score moves in a project without its own (Project Settings ▸ Animation ▸ Save as
  /// default): the house style until then.
  ScoreMotion get motion => _motion;
  ScoreMotion _motion;
  set motion(ScoreMotion value) {
    if (value == _motion) return;
    _motion = value;
    _prefs?.setString(_motionKey, jsonEncode(value.toJson()));
    notifyListeners();
  }

  static ScoreMotion _readMotion(String? json) {
    try {
      return json == null ? ScoreMotion.standard : ScoreMotion.fromJson((jsonDecode(json) as Map).cast<String, Object?>());
    } catch (_) {
      return ScoreMotion.standard; // not a motion: a newer version's, or damaged
    }
  }

  /// How the score's texts look in a project without its own (Project Settings ▸ Typography ▸
  /// Save as default): the house style until then.
  ScoreTypography get typography => _typography;
  ScoreTypography _typography;
  set typography(ScoreTypography value) {
    if (value == _typography) return;
    _typography = value;
    _prefs?.setString(_typographyKey, jsonEncode(value.toJson()));
    notifyListeners();
  }

  static ScoreTypography _readTypography(String? json) {
    try {
      return json == null
          ? ScoreTypography.standard
          : ScoreTypography.fromJson((jsonDecode(json) as Map).cast<String, Object?>());
    } catch (_) {
      return ScoreTypography.standard; // not a typography: a newer version's, or damaged
    }
  }

  // MARK: Export Video (the choices made last time)

  /// What a video is until changed: an MP4 (H.264), 1080p at 30 frames a second.
  static const defaultVideoResolution = VideoResolution.hd1080, defaultVideoFps = 30.0;
  static const defaultVideoCodec = VideoCodec.h264;

  /// What the video is written as.
  VideoCodec get videoCodec => _videoCodec;
  VideoCodec _videoCodec;
  set videoCodec(VideoCodec value) {
    if (value == _videoCodec) return;
    _videoCodec = value;
    _prefs?.setString(_videoCodecKey, value.name);
    notifyListeners();
  }

  VideoResolution get videoResolution => _videoResolution;
  VideoResolution _videoResolution;
  set videoResolution(VideoResolution value) {
    if (value == _videoResolution) return;
    _videoResolution = value;
    _prefs?.setString(_videoResolutionKey, value.name);
    notifyListeners();
  }

  /// The video's shape: a preset, or one the user typed.
  VideoRatio get videoRatio => _videoRatio;
  VideoRatio _videoRatio;
  set videoRatio(VideoRatio value) {
    if (value == _videoRatio) return;
    _videoRatio = value;
    _prefs?.setString(_videoRatioKey, value.label);
    notifyListeners();
  }

  /// No paper behind the score, where the [videoCodec] keeps it ([VideoCodec.alpha]); the
  /// [videoPaper] then says which ink. Off by default.
  bool get videoTransparent => _videoTransparent;
  bool _videoTransparent;
  set videoTransparent(bool value) {
    if (value == _videoTransparent) return;
    _videoTransparent = value;
    _prefs?.setBool(_videoTransparentKey, value);
    notifyListeners();
  }

  /// The video these choices make; the preview's frame is its [VideoFormat.aspectRatio].
  VideoFormat get videoFormat =>
      VideoFormat.of(videoResolution, ratio: videoRatio, fps: videoFps, paper: videoPaper, codec: videoCodec, transparent: videoTransparent);

  /// Frames a second: one of [VideoFormat.frameRates] or one typed, [VideoFormat.minFps] to
  /// [VideoFormat.maxFps].
  double get videoFps => _videoFps >= VideoFormat.minFps && _videoFps <= VideoFormat.maxFps ? _videoFps : defaultVideoFps;
  double _videoFps;
  set videoFps(double value) {
    if (value == _videoFps || !value.isFinite) return;
    _videoFps = value;
    _prefs?.setDouble(_videoFrameRateKey, value);
    notifyListeners();
  }

  VideoPaper get videoPaper => _videoPaper;
  VideoPaper _videoPaper;
  set videoPaper(VideoPaper value) {
    if (value == _videoPaper) return;
    _videoPaper = value;
    _prefs?.setString(_videoPaperKey, value.name);
    notifyListeners();
  }

  /// View ▸ Show / Hide Tab Bar: the projects' tabs along the window's top, while one is open.
  /// On by default; hidden, the editor's toolbar has a Home button instead.
  bool get tabBar => _tabBar;
  bool _tabBar;
  set tabBar(bool value) {
    if (value == _tabBar) return;
    _tabBar = value;
    _prefs?.setBool(_tabBarKey, value);
    notifyListeners();
  }

  /// The toolbar's Score / Player Map switch (View ▸ Show Player Map / Show Score): the project's
  /// player map in the score's place (but for the View lane's views while the music plays,
  /// [AutomationEditing.playsViews]). Off by default.
  bool get playerMap => _playerMap;
  bool _playerMap;
  set playerMap(bool value) {
    if (value == _playerMap) return;
    _playerMap = value;
    _prefs?.setBool(_playerMapKey, value);
    notifyListeners();
  }

  /// The toolbar's MIDI View (View ▸ Show MIDI View / Show Score): a score's notes in rows where
  /// it is engraved, in a project whose score has notes and isn't rows already
  /// ([EditorController.hasMidiView]); under the player map while [playerMap]. Off by default.
  bool get midiView => _midiView;
  bool _midiView;
  set midiView(bool value) {
    if (value == _midiView) return;
    _midiView = value;
    _prefs?.setBool(_midiViewKey, value);
    notifyListeners();
  }

  /// Whether the window opens where and as big as it was left. The frame is kept either way.
  bool get rememberWindow => _rememberWindow;
  bool _rememberWindow;
  set rememberWindow(bool value) {
    if (value == _rememberWindow) return;
    _rememberWindow = value;
    _prefs?.setBool(_rememberWindowKey, value);
    notifyListeners();
  }

  /// Settings ▸ General ▸ Hide AI features: no remote AI anywhere, from the next launch on
  /// ([aiHidden]).
  bool get hideAi => _hideAi;
  bool _hideAi;
  set hideAi(bool value) {
    if (value == _hideAi) return;
    _hideAi = value;
    _prefs?.setBool(_hideAiKey, value);
    notifyListeners();
  }

  /// Whether AI is hidden while the app runs: [hideAi] as it was at launch. Nothing asks a remote
  /// model then (no Read with AI, no AI for PDF import), and Settings ▸ Remote AI Provider lies
  /// under a cover. AI run on this computer is never hidden: Align's Basic Pitch, and what
  /// Settings ▸ Download Hub downloads.
  final bool aiHidden;

  /// Whether [hideAi] has changed since launch: it applies once the app is opened again.
  bool get aiRestartPending => _hideAi != aiHidden;

  /// Settings ▸ Remote AI Provider: the AI services and their credentials, in the order listed;
  /// the built-in ones always among them ([AiProvider.read]).
  List<AiProvider> get aiProviders => _aiProviders;
  List<AiProvider> _aiProviders;
  set aiProviders(List<AiProvider> value) {
    if (listEquals(value, _aiProviders)) return;
    _aiProviders = List.unmodifiable(value);
    _prefs?.setString(_aiProvidersKey, AiProvider.write(value));
    notifyListeners();
  }

  /// The macros (Edit ▸ Macros…), in the order they are listed and their keys count them: the
  /// same for every project.
  List<LaneMacro> get macros => _macros;
  List<LaneMacro> _macros;
  set macros(List<LaneMacro> value) {
    if (listEquals(value, _macros)) return;
    _macros = List.unmodifiable(value);
    _prefs?.setString(_macrosKey, LaneMacro.write(value));
    notifyListeners();
  }

  /// [provider] in place of the one with its id, or after the others when there is none.
  void setAiProvider(AiProvider provider) {
    final i = _aiProviders.indexWhere((p) => p.id == provider.id);
    aiProviders = [
      for (final p in _aiProviders) p.id == provider.id ? provider : p,
      if (i < 0) provider,
    ];
  }

  /// The provider with [id] gone (only one of the user's).
  void removeAiProvider(String id) => aiProviders = [for (final p in _aiProviders) if (p.id != id || p.builtIn) p];

  /// The model the PDF import's Read with AI asks ([AiModels.keyOf]); '' for none. Kept while its
  /// provider is off or without it, though then nothing is asked ([pdfAi]).
  String get pdfAiModel => _pdfAiModel;
  String _pdfAiModel;
  set pdfAiModel(String value) {
    if (value == _pdfAiModel) return;
    _pdfAiModel = value;
    _prefs?.setString(_pdfAiModelKey, value);
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Model: the model Cura asks ([AiModels.keyOf]); '' for none.
  String get curaModel => _curaModel;
  String _curaModel;
  set curaModel(String value) {
    if (value == _curaModel) return;
    _curaModel = value;
    _prefs?.setString(_curaModelKey, value);
    notifyListeners();
  }

  /// The model Cura asks, while it is there to ask.
  AiModel? get curaAi => _curaModel.isEmpty ? null : _aiProviders.model(_curaModel);

  /// Settings ▸ Cura ▸ Context: the tokens a request of Cura's may hold, the answer's room in
  /// them ([curaWindow]), one of [curaContexts]; 0: Auto.
  int get curaContext => _curaContext;
  int _curaContext;
  set curaContext(int value) {
    if (value == _curaContext || !curaContexts.contains(value)) return;
    _curaContext = value;
    _prefs?.setInt(_curaContextKey, value);
    notifyListeners();
  }

  static const curaContexts = [0, 64000, 128000, 256000, 400000, 600000];

  /// The tokens a request of Cura's asking [model] may hold: [curaContext], or with Auto the
  /// model's context (64K when it isn't known); never more than the model's context.
  int curaWindow(AiModel model) {
    final context = model.provider.infoOf(model.model).context;
    final chosen = _curaContext == 0 ? context ?? 64000 : _curaContext;
    return context == null ? chosen : math.min(chosen, context);
  }

  /// The budget a Cura session asking [model] is given ([CuraSession.budget]): three quarters of
  /// what [curaWindow] leaves after an answer (a run goes on to a quarter again), never under 4K.
  int curaBudget(AiModel model) => math.max(4000, (curaWindow(model) - CuraWire.maxTokens) * 3 ~/ 4);

  /// Settings ▸ Cura ▸ Helpers: whether Cura may hand a part of a task to a helper.
  bool get curaHelpers => _curaHelpers;
  bool _curaHelpers;
  set curaHelpers(bool value) {
    if (value == _curaHelpers) return;
    _curaHelpers = value;
    _prefs?.setBool(_curaHelpersKey, value);
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Helpers can edit: whether a helper changes things when Cura asks it to.
  bool get curaHelpersWrite => _curaHelpersWrite;
  bool _curaHelpersWrite;
  set curaHelpersWrite(bool value) {
    if (value == _curaHelpersWrite) return;
    _curaHelpersWrite = value;
    _prefs?.setBool(_curaHelpersWriteKey, value);
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Instructions: the user's own, at the end of Cura's system text, at most
  /// [CuraSession.instructionsChars]; '' for none.
  String get curaInstructions => _curaInstructions;
  String _curaInstructions;
  set curaInstructions(String value) {
    value = _capped(value);
    if (value == _curaInstructions) return;
    _curaInstructions = value;
    _prefs?.setString(_curaInstructionsKey, value);
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ About you: what the user says about themselves, before their instructions
  /// in Cura's system text, at most [CuraSession.instructionsChars]; '' for none.
  String get curaAbout => _curaAbout;
  String _curaAbout;
  set curaAbout(String value) {
    value = _capped(value);
    if (value == _curaAbout) return;
    _curaAbout = value;
    _prefs?.setString(_curaAboutKey, value);
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Answer in: '' the language the user writes in, `app` Curator's ([language]),
  /// or a language's tag; one the app no longer has reads as ''.
  String get curaLanguage => _curaLanguage == '' || _curaLanguage == 'app' || AppLanguage.values.any((l) => l != AppLanguage.system && l.tag == _curaLanguage) ? _curaLanguage : '';
  String _curaLanguage;
  set curaLanguage(String value) {
    if (value == _curaLanguage) return;
    _curaLanguage = value;
    _prefs?.setString(_curaLanguageKey, value);
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Detailed answers: Cura answers in full, not briefly.
  bool get curaDetailed => _curaDetailed;
  bool _curaDetailed;
  set curaDetailed(bool value) {
    if (value == _curaDetailed) return;
    _curaDetailed = value;
    _prefs?.setBool(_curaDetailedKey, value);
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Ask before changing: Cura says what it will change and waits for the user's
  /// go-ahead, its tools refusing a prompt's changes until the user has answered one of its questions.
  bool get curaAskFirst => _curaAskFirst;
  bool _curaAskFirst;
  set curaAskFirst(bool value) {
    if (value == _curaAskFirst) return;
    _curaAskFirst = value;
    _prefs?.setBool(_curaAskFirstKey, value);
    notifyListeners();
  }

  /// How Cura is to answer and work, as its system text says it: [curaLanguage] by its name in
  /// English (Curator's as it is now, so that a change of it is a change of these).
  CuraPrefs get curaPrefs => (
        language: switch (curaLanguage) { '' => null, 'app' => language.englishName, final tag => AppLanguage.of(tag).englishName },
        detailed: _curaDetailed,
        askFirst: _curaAskFirst,
      );

  /// Settings ▸ Cura ▸ Memory: whether Cura is given the user's notes (those on), and may keep
  /// them. On at first.
  bool get curaMemoryOn => _curaMemoryOn;
  bool _curaMemoryOn;
  set curaMemoryOn(bool value) {
    if (value == _curaMemoryOn) return;
    _curaMemoryOn = value;
    _prefs?.setBool(_curaMemoryOnKey, value);
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Memory's notes, in order, as tidy as [CuraNotes.tidy] makes them.
  List<CuraNote> get curaMemory => _curaMemory;
  List<CuraNote> _curaMemory;
  set curaMemory(List<CuraNote> value) {
    value = List.unmodifiable(CuraNotes.tidy(value));
    if (listEquals(value, _curaMemory)) return;
    _curaMemory = value;
    _prefs?.setString(_curaMemoryKey, CuraNotes.write(value, over: _prefs.getString(_curaMemoryKey)));
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Memory's Forget All: every note, those this version can't read too.
  void forgetCuraMemory() {
    _curaMemory = const [];
    _prefs?.setString(_curaMemoryKey, CuraNotes.write(const []));
    notifyListeners();
  }

  /// [text] kept as note [id], or as a new one after the others where [id] is null (on); note [id]
  /// taken out where [text] is null. [byCura]: Cura keeps it, knowing only the notes that are on.
  /// A note given its own text again is left as it was (whose it is too). Null when done, else why
  /// not (in English: for Cura).
  String? keepCuraNote(int? id, String? text, {bool byCura = false}) {
    final notes = [..._curaMemory], at = notes.indexWhere((n) => n.id == id && (!byCura || n.on));
    if (id != null && at < 0) return 'there is no note m$id';
    if (text == null) {
      if (id == null) return 'memory needs the id of the note to take out';
      notes.removeAt(at);
    } else {
      final line = CuraNotes.line(text);
      if (line.isEmpty) return 'a note needs text';
      if (id == null) {
        if (notes.length >= CuraMemory.most) return 'memory is full (${CuraMemory.most} notes): change or take one out first';
        notes.add((id: notes.fold(0, (m, n) => n.id > m ? n.id : m) + 1, text: line, on: true, byCura: byCura));
      } else {
        if (line == notes[at].text) return null; // Edit… then Save: not a change
        notes[at] = (id: id, text: line, on: notes[at].on, byCura: byCura);
      }
    }
    curaMemory = notes;
    return null;
  }

  /// Note [id] given to Cura ([on]) or not.
  void setCuraNoteOn(int id, bool on) => curaMemory = [for (final n in _curaMemory) n.id == id ? (id: n.id, text: n.text, on: on, byCura: n.byCura) : n];

  /// Settings ▸ Cura ▸ Commands: the user's own, typed at a prompt's start as `/name`, as tidy as
  /// [CuraCommands.tidy] makes them.
  List<CuraCommand> get curaCommands => _curaCommands;
  List<CuraCommand> _curaCommands;
  set curaCommands(List<CuraCommand> value) {
    value = List.unmodifiable(CuraCommands.tidy(value));
    if (listEquals(value, _curaCommands)) return;
    _curaCommands = value;
    _prefs?.setString(_curaCommandsKey, CuraCommands.write(value, over: _prefs.getString(_curaCommandsKey)));
    notifyListeners();
  }

  /// Settings ▸ Cura ▸ Bring your own agent: Cura's own harness off (its bar, panels and keys), and
  /// the user's own agent reaching Curator over MCP in its place ([curaMcpPort], [curaMcpToken]).
  /// [RemoteAi.ownAgent] kept the same, for what reads it without the settings.
  bool get curaOwnAgent => _curaOwnAgent;
  bool _curaOwnAgent;
  set curaOwnAgent(bool value) {
    if (value == _curaOwnAgent) return;
    _curaOwnAgent = RemoteAi.ownAgent = value;
    _prefs?.setBool(_curaOwnAgentKey, value);
    notifyListeners();
  }

  /// The port Curator's MCP server listens on, on this computer only; and those it may take.
  int get curaMcpPort => _curaMcpPort;
  int _curaMcpPort;
  set curaMcpPort(int value) {
    if (value == _curaMcpPort || value < curaMcpPorts.start || value > curaMcpPorts.end) return;
    _curaMcpPort = value;
    _prefs?.setInt(_curaMcpPortKey, value);
    notifyListeners();
  }

  static const defaultCuraMcpPort = 7731;
  static const curaMcpPorts = (start: 1024, end: 49151);

  /// What an agent must give to reach Curator over MCP (in its address, or as its bearer token):
  /// made the first time it is asked for, kept until [newCuraMcpToken].
  String get curaMcpToken {
    if (_curaMcpToken.isEmpty) {
      _curaMcpToken = _token();
      _prefs?.setString(_curaMcpTokenKey, _curaMcpToken);
    }
    return _curaMcpToken;
  }

  String _curaMcpToken;

  /// A new token: agents given the old one no longer reach Curator.
  void newCuraMcpToken() {
    _curaMcpToken = _token();
    _prefs?.setString(_curaMcpTokenKey, _curaMcpToken);
    notifyListeners();
  }

  /// 24 random bytes, as base64url without padding (32 characters).
  static String _token() {
    final random = math.Random.secure();
    return base64Url.encode([for (var i = 0; i < 24; i++) random.nextInt(256)]);
  }

  /// The memory Cura's hosts give it ([CuraHost.memory]): the notes on, Cura's changes kept as its
  /// own; null while memory is off.
  CuraMemory? get curaMemoryView => _curaMemoryOn ? _curaMemoryView : null;
  late final _curaMemoryView = _CuraSettingsMemory(this);

  /// [text] trimmed, in [CuraSession.instructionsChars] UTF-16 units at most (as the session cuts
  /// it), a character of two kept whole or not at all.
  static String _capped(String text) {
    final t = text.trim();
    if (t.length <= CuraSession.instructionsChars) return t;
    var end = CuraSession.instructionsChars;
    if (t.codeUnitAt(end - 1) >= 0xD800 && t.codeUnitAt(end - 1) <= 0xDBFF) end--;
    return t.substring(0, end);
  }

  /// The model the PDF import reads with, while it is there to ask.
  AiModel? get pdfAi => _pdfAiModel.isEmpty ? null : _aiProviders.model(_pdfAiModel);

  /// How [model] ([AiModels.keyOf]) last did in the PDF import's exam ([PdfAiExam]); null: it hasn't
  /// taken this one.
  PdfAiExamResult? pdfAiExam(String model) => _pdfAiExams[model];
  Map<String, PdfAiExamResult> _pdfAiExams;
  void setPdfAiExam(String model, PdfAiExamResult result) {
    _pdfAiExams = Map.unmodifiable({..._pdfAiExams, model: result});
    _prefs?.setString(_pdfAiExamsKey, jsonEncode({for (final e in _pdfAiExams.entries) e.key: e.value.toJson()}));
    notifyListeners();
  }

  /// The results kept, those of this exam ([PdfAiExamResult.fromJson]).
  static Map<String, PdfAiExamResult> _readPdfAiExams(String? json) {
    try {
      if (jsonDecode(json ?? '{}') case final Map map) {
        return Map.unmodifiable({
          for (final MapEntry(:key, :value) in map.entries)
            if ((key, PdfAiExamResult.fromJson(value)) case (final String model, final result?)) model: result,
        });
      }
    } on FormatException {
      // Unreadable: none kept.
    }
    return const {};
  }

  /// The window as it was left (Windows and Linux; macOS keeps its own, NSWindow's autosave).
  WindowFrame? get windowFrame => _windowFrame;
  WindowFrame? _windowFrame;

  /// Waits for the write: this happens as the app quits.
  Future<void> saveWindowFrame(WindowFrame frame) async {
    if (frame == _windowFrame) return;
    _windowFrame = frame;
    await _prefs?.setString(_windowFrameKey, frame.encode());
  }

  // MARK: Extension

  /// Deprecated: the extensions the app once switched on for every project, by extension id
  /// (until build 69 a switch each in Settings, then Save as default). Nothing sets them any
  /// more: each project keeps its own (`EditState.extensions`). Read only for a project saved
  /// before it did, which takes one it uses that was on here ([EditorController.legacyExtensions]).
  final Map<String, bool> legacyExtensions;

  static Map<String, bool> _readLegacyExtensions(SharedPreferences? prefs) {
    try {
      if (prefs?.getString(_extensionDefaultsKey) case final json?) {
        return Map.unmodifiable({
          for (final MapEntry(:key, :value) in (jsonDecode(json) as Map<String, Object?>).entries)
            if (value is bool) key: value,
        });
      }
      return Map.unmodifiable({
        for (final id in const ['attachImage', 'captions']) id: ?prefs?.getBool(id),
      });
    } catch (_) {
      return const {}; // not readable: all off
    }
  }

  /// Whether Export writes the captions as an .srt beside a movie (Captions on, with captions).
  bool get videoSubtitles => _videoSubtitles;
  bool _videoSubtitles;
  set videoSubtitles(bool value) {
    if (value == _videoSubtitles) return;
    _videoSubtitles = value;
    _prefs?.setBool(_videoSubtitlesKey, value);
    notifyListeners();
  }

  /// What was kept since the app started, by extension (settings kept nowhere, a test's, are
  /// here alone).
  final _extensionSettings = <String, Object?>{};

  /// What extension [id] keeps for every project (`curator.settings` in its Lua), as JSON;
  /// null: nothing yet.
  Object? extensionSettings(String id) {
    if (_extensionSettings.containsKey(id)) return _extensionSettings[id];
    final saved = _prefs?.getString('extension.$id');
    if (saved == null) return id == 'captions' ? _captionsBefore : null;
    try {
      return jsonDecode(saved);
    } on FormatException {
      return null;
    }
  }

  /// Keeps [json] as extension [id]'s settings (`curator.save_settings`), and tells the
  /// listeners: what shows of them (its captions' look) follows.
  void setExtensionSettings(String id, Object? json) {
    _extensionSettings[id] = json;
    if (json == null) {
      _prefs?.remove('extension.$id');
    } else {
      _prefs?.setString('extension.$id', jsonEncode(json));
    }
    notifyListeners();
  }

  /// What was kept since the app started, by plugin (as [_extensionSettings]).
  final _pluginSettings = <String, Object?>{};

  /// What plugin [id] keeps (`curator.settings` in its Lua), as JSON; null: nothing yet.
  Object? pluginSettings(String id) {
    if (_pluginSettings.containsKey(id)) return _pluginSettings[id];
    final saved = _prefs?.getString('plugin.$id');
    if (saved == null) return null;
    try {
      return jsonDecode(saved);
    } on FormatException {
      return null;
    }
  }

  /// Keeps [json] as plugin [id]'s settings (`curator.save_settings`).
  void setPluginSettings(String id, Object? json) {
    _pluginSettings[id] = json;
    if (json == null) {
      _prefs?.remove('plugin.$id');
    } else {
      _prefs?.setString('plugin.$id', jsonEncode(json));
    }
    notifyListeners();
  }

  /// The plugins that are on (Settings ▸ Plugins), by id: each runs from the app's start. One
  /// never turned on is off.
  Set<String> get pluginsOn => _pluginsOn;
  Set<String> _pluginsOn;
  void setPluginOn(String id, bool on) {
    if (_pluginsOn.contains(id) == on) return;
    _pluginsOn = Set.unmodifiable(on ? {..._pluginsOn, id} : ({..._pluginsOn}..remove(id)));
    _prefs?.setStringList(_pluginsOnKey, _pluginsOn.toList()..sort());
    notifyListeners();
  }

  /// The web plugins that go into the pages exported (Export to Web's Plugins), by id.
  Set<String> get webPluginsOn => _webPluginsOn;
  Set<String> _webPluginsOn;
  void setWebPluginOn(String id, bool on) {
    if (_webPluginsOn.contains(id) == on) return;
    _webPluginsOn = Set.unmodifiable(on ? {..._webPluginsOn, id} : ({..._webPluginsOn}..remove(id)));
    _prefs?.setStringList(_webPluginsOnKey, _webPluginsOn.toList()..sort());
    notifyListeners();
  }

  /// What was set since the app started, by web plugin (as [_pluginSettings]).
  final _webPluginSettings = <String, Object?>{};

  /// Web plugin [id]'s settings as they were set in Export to Web, by the setting's id; null:
  /// none was.
  Object? webPluginSettings(String id) {
    if (_webPluginSettings.containsKey(id)) return _webPluginSettings[id];
    final saved = _prefs?.getString('webPlugin.$id');
    if (saved == null) return null;
    try {
      return jsonDecode(saved);
    } on FormatException {
      return null;
    }
  }

  void setWebPluginSettings(String id, Map<String, Object?> json) {
    _webPluginSettings[id] = json;
    _prefs?.setString('webPlugin.$id', jsonEncode(json));
    notifyListeners();
  }

  /// The captions' look as it was kept while Captions was written in the app (a setting each),
  /// which the extension takes as its own until it keeps them itself; null: none was changed.
  Object? get _captionsBefore {
    final font = _prefs?.getString(_captionFontKey), countdown = _prefs?.getString(_captionCountdownKey), size = _prefs?.getString(_captionSizeKey);
    final align = _prefs?.getString(_captionAlignKey), plate = _prefs?.getBool(_captionPlateKey);
    if (font == null && countdown == null && size == null && align == null && plate == null) return null;
    return {'font': ?font, 'countdown': ?countdown, 'size': ?size, 'align': ?align, 'plate': ?plate};
  }

  /// Whether Export puts the chapters in a movie, and their times beside it (Chapters on, with
  /// chapters). On by default.
  bool get videoChapters => _videoChapters;
  bool _videoChapters;
  set videoChapters(bool value) {
    if (value == _videoChapters) return;
    _videoChapters = value;
    _prefs?.setBool(_videoChaptersKey, value);
    notifyListeners();
  }

  // MARK: Advanced

  /// Verovio options every score is engraved with (those changed from the house style).
  EngravingOptions get engravingOptions => _engraving;
  EngravingOptions _engraving;
  set engravingOptions(EngravingOptions value) {
    if (value == _engraving) return;
    _engraving = value;
    _prefs?.setString(_engravingKey, jsonEncode(value.toJson()));
    notifyListeners();
  }

  /// Whether the engraving pages (Project Settings ▸ Engraving, Typography, Advanced Engraving)
  /// show the score above their rows. On by default.
  bool get engravingPreview => _engravingPreview;
  bool _engravingPreview;
  set engravingPreview(bool value) {
    if (value == _engravingPreview) return;
    _engravingPreview = value;
    _prefs?.setBool(_engravingPreviewKey, value);
    notifyListeners();
  }

  /// The keys the user gave the menus' and the editor's commands (Settings ▸ Shortcuts), the
  /// rest as they come.
  KeyMap get keys => _keys;

  /// The user's shortcuts the app's own commands have come to have, as the settings were read
  /// ([KeyMap.taken]): their commands left with none, and so saved; to be told of as the app starts.
  late final List<({KeyCommand command, KeyChord key, KeyCommand by})> keysTaken;
  KeyMap _keys;
  set keys(KeyMap value) {
    if (value == _keys) return;
    _keys = value;
    value.isStandard ? _prefs?.remove(_keysKey) : _prefs?.setString(_keysKey, value.write());
    notifyListeners();
  }

  /// Where each toolbar has its items (View ▸ Customize Toolbar…): the editor's and the
  /// timeline's, one for each of its tabs; as the app comes until the user moves one.
  ToolbarLayout toolbarOf(BarKind kind) => _toolbars[kind]!;
  final Map<BarKind, ToolbarLayout> _toolbars;
  void setToolbar(ToolbarLayout value) {
    if (value == _toolbars[value.kind]) return;
    _toolbars[value.kind] = value;
    final key = _toolbarKey(value.kind);
    value.isStandard ? _prefs?.remove(key) : _prefs?.setString(key, value.write());
    notifyListeners();
  }

  static EngravingOptions _readEngraving(String? json) {
    try {
      return EngravingOptions.fromJson(json == null ? null : jsonDecode(json));
    } on FormatException {
      return const EngravingOptions();
    }
  }

  // MARK: Flags

  static const defaultTextDynamics = true, defaultRehearsalInRow = true, defaultCenteredLyrics = false, defaultDynamicsBetween = false;

  /// Dynamics a notation program wrote as text ("f" in a music font) are engraved as dynamics
  /// ([TextDynamics]) in a project that hasn't chosen (Project Settings ▸ Flags ▸ Save as
  /// default). On by default.
  bool get textDynamics => _textDynamics;
  bool _textDynamics;
  set textDynamics(bool value) {
    if (value == _textDynamics) return;
    _textDynamics = value;
    _prefs?.setBool(_textDynamicsKey, value);
    notifyListeners();
  }

  /// While bar numbers are shown, rehearsal marks leave the music for their bars in that row
  /// ([CuratedScene.rehearsalInRow]), in a project that hasn't chosen. On by default.
  bool get rehearsalInRow => _rehearsalInRow;
  bool _rehearsalInRow;
  set rehearsalInRow(bool value) {
    if (value == _rehearsalInRow) return;
    _rehearsalInRow = value;
    _prefs?.setBool(_rehearsalInRowKey, value);
    notifyListeners();
  }

  /// Each syllable is centred under its notehead, but one an extender follows
  /// ([EngraveRequest.centeredLyrics]), in a project that hasn't chosen. Off by default.
  bool get centeredLyrics => _centeredLyrics;
  bool _centeredLyrics;
  set centeredLyrics(bool value) {
    if (value == _centeredLyrics) return;
    _centeredLyrics = value;
    _prefs?.setBool(_centeredLyricsKey, value);
    notifyListeners();
  }

  /// A dynamic, hairpin or text between two staves of one part is centred between them
  /// ([EngraveRequest.dynamicsBetween]), in a project that hasn't chosen. Off by default.
  bool get dynamicsBetween => _dynamicsBetween;
  bool _dynamicsBetween;
  set dynamicsBetween(bool value) {
    if (value == _dynamicsBetween) return;
    _dynamicsBetween = value;
    _prefs?.setBool(_dynamicsBetweenKey, value);
    notifyListeners();
  }

  // MARK: LilyPond

  /// Optional path to a user-installed LilyPond executable; empty uses Curator's downloaded build.
  String get lilyPondPath => _lilyPondPath;
  String _lilyPondPath;
  set lilyPondPath(String value) {
    final trimmed = value.trim();
    if (trimmed == _lilyPondPath) return;
    _lilyPondPath = trimmed;
    LilyPond.customExecutable = trimmed;
    _prefs?.setString(_lilyPondPathKey, trimmed);
    notifyListeners();
  }

  /// Extra `--include` directories passed to LilyPond (e.g. openLilyLib, custom style libraries).
  List<String> get lilyPondIncludes => _lilyPondIncludes;
  List<String> _lilyPondIncludes;
  set lilyPondIncludes(List<String> value) {
    final clean = List<String>.unmodifiable({for (final d in value) if (d.trim().isNotEmpty) d.trim()});
    if (listEquals(clean, _lilyPondIncludes)) return;
    _lilyPondIncludes = clean;
    LilyPond.extraIncludes = clean;
    _prefs?.setStringList(_lilyPondIncludesKey, clean);
    notifyListeners();
  }

  // MARK: Update

  /// Whether the app asks GitHub for a newer release when it starts.
  bool get checkForUpdates => _checkForUpdates;
  bool _checkForUpdates;
  set checkForUpdates(bool value) {
    if (value == _checkForUpdates) return;
    _checkForUpdates = value;
    _prefs?.setBool(_updatesKey, value);
    notifyListeners();
  }

  /// Which releases the updater offers: the releases, or pre-releases too.
  UpdateChannel get updateChannel => _updateChannel;
  UpdateChannel _updateChannel;
  set updateChannel(UpdateChannel value) {
    if (value == _updateChannel) return;
    _updateChannel = value;
    _prefs?.setString(_updateChannelKey, value.name);
    notifyListeners();
  }

  // MARK: Open Recent

  static const recentLimit = 10;

  /// Projects and scores opened or saved lately, most recent first.
  List<String> get recentFiles => _recent;
  List<String> _recent;

  void addRecent(String path) => _setRecent([path, ..._recent.where((p) => p != path)].take(recentLimit).toList());

  void removeRecent(String path) => _setRecent(_recent.where((p) => p != path).toList());

  void clearRecent() => _setRecent(const []);

  void _setRecent(List<String> paths) {
    if (listEquals(paths, _recent)) return;
    _recent = List.unmodifiable(paths);
    _prefs?.setStringList(_recentKey, _recent);
    notifyListeners();
  }
}

/// The user's memory as Cura is given it ([AppSettings.curaMemoryView]).
class _CuraSettingsMemory extends CuraMemory {
  _CuraSettingsMemory(this.settings);
  final AppSettings settings;

  @override
  List<({int id, String text})> get notes => [for (final n in settings.curaMemory) if (n.on) (id: n.id, text: n.text)];

  @override
  String? put(int? id, String? text) => settings.keepCuraNote(id, text, byCura: true);
}
