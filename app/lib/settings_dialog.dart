import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart' show CuraMemory, CuraSession, PluginPackage, RenderStyle, TextKind, verovioVersion;

import 'about_timeline.dart';
import 'ai_providers.dart' show AiFeature, AiModelInfo, AiModels;
import 'ai_usage.dart';
import 'ai_settings.dart';
import 'app_colors.dart';
import 'app_icons.dart';
import 'app_logo.dart';
import 'app_settings.dart';
import 'cura_mcp.dart' show CuraMcpServer, CuraMcpState;
import 'cura_prefs.dart' show CuraCommand, CuraCommands, CuraNote, CuraNotes;
import 'attacca_version.dart';
import 'color_dialog.dart';
import 'audio_panel.dart' show pickAudio;
import 'audio_track.dart' show AudioTrack;
import 'condensing_editor.dart';
import 'daw_follow_dialog.dart' show confirmAttaccaDowngrade;
import 'daw_link.dart';
import 'dialog_kit.dart';
import 'editor_controller.dart';
import 'engraving_settings.dart';
import 'extensions/extension.dart';
import 'extensions/extension_actions.dart';
import 'export_dialog.dart' show revealInFileManager;
import 'file_names.dart';
import 'font_settings.dart';
import 'key_bindings.dart';
import 'licenses_dialog.dart';
import 'lilypond.dart';
import 'menu_kit.dart';
import 'motion_settings.dart';
import 'pdf_ai_model_dialog.dart';
import 'typography_settings.dart';
import 'project_state.dart' show EditState, NameGroupInfo;
import 'edit_dialogs.dart' show confirmSavePath, showNameGroupDialog;
import 'error_text.dart';
import 'settings_file.dart';
import 'sections_editor.dart';
import 'shortcut_settings.dart';
import 'stems_dialog.dart';
import 'plugins/bundled.dart';
import 'plugins/plugin_actions.dart';
import 'plugins/plugins.dart';
import 'ui_kit.dart';
import 'update_dialog.dart';
import 'updater.dart';
import 'l10n/l10n.dart';
import 'lilypond_dialog.dart' show monospace;

/// Settings… (⌘,): the app's, for every project. Categories on the left, each a page of
/// items on the right.
///
/// Adding a setting is one [_Item] in [_categories]; adding a page is one [_Category]. The
/// search field filters items across every page. [page] (a category's label) opens that page;
/// [search] is searched for at once.
Future<void> showSettingsDialog(
  BuildContext context,
  AppSettings settings, {
  EditorController? controller,
  Updater? updater,
  String? page,
  String? search,
}) =>
    _showWindow(
      context,
      _SettingsWindow(
        kind: _Window.app,
        settings: settings,
        controller: controller,
        updater: updater ?? Updater(channel: settings.updateChannel),
        page: page,
        search: search,
      ),
    );

/// Edit ▸ Project Settings… (⇧⌘,): the open project's own settings, laid out as Settings
/// ([_projectCategories]). Each change is an edit: an Undo step, saved with the project.
/// [editScore] is Project Info's Edit…, called once this window is gone, as [engraveAgain] is
/// (Engrave Again, a LilyPond score's engraved by an older Curator); [replaceScore] its
/// Replace… (the app's, which asks first), called over it with a way to close it; [downloadHub]
/// opens Settings ▸ Download Hub, called once this window is gone (one settings window at a
/// time), where a LilyPond score's text font asks for LilyPond.
Future<void> showProjectSettingsDialog(BuildContext context, AppSettings settings, EditorController controller,
        {String? page,
        Future<void> Function()? editScore,
        Future<void> Function()? engraveAgain,
        Future<void> Function()? exportLilyPond,
        Future<void> Function()? watchLilyPond,
        String? Function()? watchedLilyPond,
        Future<void> Function(VoidCallback leave)? replaceScore,
        VoidCallback? downloadHub}) =>
    _showWindow(
      context,
      _SettingsWindow(
        kind: _Window.project,
        settings: settings,
        controller: controller,
        updater: Updater(), // nothing here asks it
        page: page,
        editScore: editScore,
        engraveAgain: engraveAgain,
        exportLilyPond: exportLilyPond,
        watchLilyPond: watchLilyPond,
        watchedLilyPond: watchedLilyPond,
        replaceScore: replaceScore,
        downloadHub: downloadHub,
      ),
    );

/// Closes an Engraving tab opened in a window of its own (Open in Window), if one is: its
/// project's tab no longer shows.
void closeEngravingWindow() => _EngravingWindow.close();

/// Whether a settings window, app's or project's, is up (until it is gone, its fade-out
/// included): opening another then does nothing, so ⌘, held down doesn't stack them.
bool _windowShown = false;

Future<void> _showWindow(BuildContext context, _SettingsWindow window) {
  if (_windowShown) return Future.value();
  _windowShown = true;
  return _presentWindow(context, window);
}

Future<void> _presentWindow(BuildContext context, _SettingsWindow window) => Navigator.of(context, rootNavigator: true).push<void>(
      RawDialogRoute<void>(
        barrierDismissible: true,
        barrierLabel: 'Close settings'.tr,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        // The shade over the window is drawn below, in the style as it is now: Settings ▸ Appearance
        // changes it under the window, and a route's barrier keeps the colour it opened with.
        barrierColor: Colors.transparent,
        transitionDuration: motion(context, 160),
        pageBuilder: (context, _, _) => window,
        transitionBuilder: (context, animation, _, child) {
          final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeOutCubic.flipped);
          // Sky's overlay, as under its dialogs; a light shade in Refined.
          final shade = SkyColors.maybeOf(context)?.overlay ?? Colors.black.withValues(alpha: 0.2);
          return FadeTransition(
            opacity: curved,
            alwaysIncludeSemantics: true, // see showAppDialog
            child: Stack(fit: StackFit.expand, children: [
              IgnorePointer(child: ColoredBox(color: shade)), // a click on it reaches the barrier, which closes the window
              ScaleTransition(scale: Tween(begin: 0.985, end: 1.0).animate(curved), child: child),
            ]),
          );
        },
      ),
    );

/// Which settings a window shows: the app's or the open project's.
enum _Window {
  app,
  project;

  /// Its pages: the app's without those of remote AI while it is hidden ([_Category.remoteAi]).
  List<_Category> categoriesFor({required bool aiHidden}) =>
      this == app ? [for (final c in _categories) if (!aiHidden || !c.remoteAi) c] : _projectCategories;
}

/// The app's Settings pages, by label, with AI [aiHidden] or not: what the in-step test checks
/// Hide AI features leaves out.
@visibleForTesting
List<String> settingsPages({required bool aiHidden}) => [for (final c in _Window.app.categoriesFor(aiHidden: aiHidden)) c.label];

/// Whether Cura's own harness is on: no agent of the user's in its place (its settings, commands
/// and memory are left out while one is: Settings ▸ Cura ▸ Bring your own agent).
bool _harness(_Context c) => !c.settings.curaOwnAgent;

/// One setting: a title and help on the left, its control on the right.
class _Item {
  const _Item(this.title, this.help, this.control,
      {this.note, this.keywords = '', this.shown, this.group, this.below, this.context});
  final String title;

  /// The context [title] is translated in, when the word alone means something else too
  /// ("Stems": 'audio', not a note's); null: none.
  final String? context;

  String get translatedTitle => context == null ? title.tr : title.trIn(context!);

  /// A strip under the row, across it (Language's invitation to translate); giving null, none.
  final Widget? Function(_Context)? below;

  /// The heading it is under on its page; items in a row with the same one share a group.
  /// Translated as a `heading` where it has such an entry ("Import", not the button's), and
  /// added to curator.pot by hand: it is not a literal `.tr`.
  final String? group;

  /// Whether it is offered now (on its page and in the search); null: always.
  final bool Function(_Context)? shown;

  /// Small and muted after the title (a version).
  final String? note;

  /// One short line under the title; null (or giving null) when the control says it all.
  final String? Function(_Context)? help;
  final Widget Function(_Context) control;
  final String keywords;
}

class _Category {
  const _Category(this.label, this.icon, this.items,
      {this.page, this.preview = false, this.saveDefault, this.title, this.dense = false, this.buttons, this.enabled, this.remoteAi = false})
      : tabs = null;

  /// One sidebar entry for several pages, chosen by a switch under its title, each its rows or a
  /// page of its own; a project's can each open in a window of its own ([_EngravingWindow]). Its
  /// items, every tab's, answer the search.
  _Category.tabbed(this.label, this.icon, List<_Category> this.tabs, {this.remoteAi = false})
      : items = [for (final t in tabs) ...t.items],
        page = null,
        preview = false,
        saveDefault = null,
        title = null,
        dense = false,
        buttons = null,
        enabled = null;

  /// Whether it is about AI reached over the internet: not there at all while AI is hidden
  /// ([RemoteAi.hidden]), in the sidebar or the search.
  final bool remoteAi;

  /// Whether it has anything for the project open; null: always. Else it is greyed out in the
  /// sidebar, and the search finds nothing of it.
  final bool Function(_Context)? enabled;

  final String label;
  final AppIcon icon;
  final List<_Item> items;
  final List<_Category>? tabs;

  /// Its name in a window of its own (a tab's label may lean on the page's: "Advanced").
  final String? title;

  /// The score as engraved above the page's rows, staying put while they scroll: an engraving
  /// page's, while [AppSettings.engravingPreview] (Hide Preview, by the page's title).
  final bool preview;

  /// A page of its own in place of the rows of [items], which then only answer the search.
  final Widget Function(_Context)? page;

  /// Its rows slimmer: many, each of a name and its control (Shortcuts).
  final bool dense;

  /// Beside the page's title, before Close.
  final List<Widget> Function(_Context)? buttons;

  /// A project page whose settings can become the app's, for other projects: a slim Save as
  /// Default button beside the page's title, and Reset to Default before it.
  final _SaveDefault? saveDefault;
}

/// Save as Default on a project page: [isDefault] while the app's already match the project's;
/// [save] makes them so, and [reset] the project's the app's (one Undo step). Offered while
/// [shown] (null: always).
///
/// The system's defaults are the app's own, as it comes (the house style), whatever was saved:
/// [isSystem] while the project's are those, [savedIsSystem] while the app's are (nothing saved
/// over them), and [resetToSystem] the project's those (one Undo step), the app's left as they are.
typedef _SaveDefault = ({
  bool Function(_Context)? shown,
  bool Function(_Context) isDefault,
  void Function(_Context) save,
  FutureOr<void> Function(_Context) reset,
  bool Function(_Context) isSystem,
  bool Function(_Context) savedIsSystem,
  FutureOr<void> Function(_Context) resetToSystem,
});

/// Save as Default for a page whose settings are [target]'s.
_SaveDefault _savesTo(DefaultsTarget Function(_Context) target) => (
      shown: null,
      isDefault: (c) => target(c).isDefault,
      save: (c) => target(c).saveAsDefault(),
      reset: (c) => target(c).resetToDefault(),
      isSystem: (c) => target(c).isSystem,
      savedIsSystem: (c) => target(c).savedIsSystem,
      resetToSystem: (c) => target(c).resetToSystem(),
    );

typedef _Context = ({
  AppSettings settings,
  EditorController? controller,
  Updater updater,
  Future<void> Function()? editScore,
  Future<void> Function()? engraveAgain,
  Future<void> Function()? exportLilyPond,
  Future<void> Function()? watchLilyPond,
  String? Function()? watchedLilyPond,
  Future<void> Function(VoidCallback leave)? replaceScore,
  VoidCallback? downloadHub, // Settings ▸ Download Hub, the window it is called from gone
});

final _categories = <_Category>[
  _Category('General', AppIcon.general, [
    _Item(
      'Language',
      null,
      (c) => _Dropdown<AppLanguage>(
        value: c.settings.language,
        values: AppLanguage.values,
        label: (l) => l == AppLanguage.system ? 'System'.tr : l.label,
        onChanged: (v) => c.settings.language = v,
      ),
      below: (_) => const _TranslateBar(),
      keywords: 'language chinese english locale translation translate crowdin contribute 语言 中文 翻译',
    ),
    _Item(
      'Remember window',
      null,
      (c) => AppSwitch(value: c.settings.rememberWindow, onChanged: (v) => c.settings.rememberWindow = v),
      keywords: 'window size position screen monitor display restore reopen launch frame',
    ),
    _Item(
      'Hide AI features',
      (c) => c.settings.aiRestartPending ? 'Restart to apply.' : null,
      (c) => AppSwitch(value: c.settings.hideAi, onChanged: (v) => c.settings.hideAi = v),
      keywords: 'ai hide disable turn off remove artificial intelligence llm model read pdf providers privacy cura assistant statistics tokens',
    ),
    _Item(
      'Autosave',
      (_) => 'Saved projects only.',
      (c) => _Dropdown<Duration>(
        value: c.settings.autosave,
        values: AppSettings.autosaveChoices,
        label: _autosaveLabel,
        onChanged: (v) => c.settings.autosave = v,
      ),
      group: 'Projects',
      keywords: 'save interval',
    ),
    _Item(
      'Undo history',
      (_) => 'Per project.',
      (c) => _Dropdown<int>(
        value: c.settings.undoSteps,
        values: AppSettings.undoStepChoices,
        label: (n) => '{n} steps'.fill({'n': n}),
        onChanged: (v) => c.settings.undoSteps = v,
      ),
      group: 'Projects',
      keywords: 'undo redo steps',
    ),
    _Item(
      'Auto-curate imported scores',
      (_) => 'Off: every staff throughout.',
      (c) => AppSwitch(value: c.settings.autoCurateImported, onChanged: (v) => c.settings.autoCurateImported = v),
      group: 'Import',
      keywords: 'auto curate lanes import new score staves automatic',
    ),
    _Item(
      'Auto-curate PDF scores',
      null,
      (c) => AppSwitch(value: c.settings.autoCuratePdf, onChanged: (v) => c.settings.autoCuratePdf = v),
      group: 'Import',
      keywords: 'auto curate lanes pdf import scan staves automatic',
    ),
    _Item(
      'AI for PDF import',
      null,
      (c) => _PdfAiModel(settings: c.settings),
      shown: (c) => !c.settings.aiHidden,
      group: 'Import',
      keywords: 'ai model pdf import read scan names clefs keys barlines tempo llm openai anthropic gemini openrouter',
    ),
    _Item(
      'Align added recordings',
      (_) => 'When no anchors are set yet.',
      (c) => AppSwitch(value: c.settings.alignAddedRecordings, onChanged: (v) => c.settings.alignAddedRecordings = v),
      group: 'Import',
      keywords: 'align sync automatic anchors recording audio import add',
    ),
    _Item(
      'Fine seek',
      (_) => keysText('⌥←/→'.tr),
      (c) => _Dropdown<double>(
        value: c.settings.fineSeek,
        values: AppSettings.fineSeekChoices,
        label: (s) => '$s s',
        onChanged: (v) => c.settings.fineSeek = v,
      ),
      group: 'Keyboard',
      keywords: 'seek step nudge playhead arrow alt option keyboard playback position small',
    ),
    _Item(
      'Anchor nudge',
      (_) => keysText('←/→ · ⇧ 1 ms'.tr),
      (c) => _Dropdown<double>(
        value: c.settings.anchorNudge,
        values: AppSettings.anchorNudgeChoices,
        label: (s) => '${(s * 1000).round()} ms',
        onChanged: (v) => c.settings.anchorNudge = v,
      ),
      group: 'Keyboard',
      keywords: 'anchor nudge step arrow keyboard sync time move precise fine milliseconds',
    ),
    _Item(
      'Listen for Attacca',
      (_) => AttaccaPlugIns.supported ? null : 'Attacca is not available for this operating system.',
      (c) => AttaccaPlugIns.supported
          ? AppSwitch(value: c.settings.dawLink, onChanged: (v) => c.settings.dawLink = v)
          : const AppSwitch(value: false, onChanged: null),
      group: 'DAW',
      keywords: 'daw ara plugin plug-in link cubase logic studio one reaper nuendo tempo map transport playhead recording',
    ),
    _Item(
      'Attacca plug-in',
      null,
      (c) => AttaccaPlugIns.supported
          ? const _AttaccaPlugIns()
          : Builder(builder: (context) => Text('OS not supported'.tr, style: TextStyle(fontSize: 12, color: context.colors.textMuted))),
      group: 'DAW',
      keywords: 'install update daw ara plugin plug-in vst3 audio unit component cubase logic studio one reaper',
    ),
    _Item(
      'Attacca cache',
      null,
      (c) => const _AttaccaCache(),
      shown: (_) => AttaccaPlugIns.supported,
      group: 'DAW',
      keywords: 'cache clear delete remove disk space storage free recordings stems captures daw files',
    ),
  ]),
  _Category('Appearance', AppIcon.appearance, [
    _Item(
      'Theme',
      (_) => 'Dark also turns the score dark.',
      (c) => Builder(builder: (context) => AppSegmented<ThemeMode>(
        segments: [
          ButtonSegment(value: ThemeMode.system, icon: Icon(AppIcon.auto.of(context), size: 16), label: Text('Auto'.tr)),
          ButtonSegment(value: ThemeMode.light, icon: Icon(AppIcon.light.of(context), size: 16), label: Text('Light'.tr)),
          ButtonSegment(value: ThemeMode.dark, icon: Icon(AppIcon.dark.of(context), size: 16), label: Text('Dark'.tr)),
        ],
        selected: c.settings.themeMode,
        onChanged: (v) => c.settings.themeMode = v,
      )),
      keywords: 'dark light mode colour color',
    ),
    _Item(
      'Accent color',
      null,
      (c) => _AccentPicker(settings: c.settings),
      keywords: 'color colour scheme custom hex',
    ),
    _Item(
      'Style',
      null,
      (c) => AppSegmented<UiStyle>(
        // Sky is the style's name, not the accent's word (which some languages translate).
        segments: [for (final s in UiStyle.values) ButtonSegment(value: s, label: Text(s == UiStyle.sky ? s.label : s.label.tr))],
        selected: c.settings.uiStyle,
        onChanged: (v) => c.settings.uiStyle = v,
      ),
      keywords: 'look controls switch button classic refined sky theme',
    ),
    _Item(
      'Text size',
      null,
      (c) => AppSegmented<TextSize>(
        segments: [for (final s in TextSize.values) ButtonSegment(value: s, label: Text(s.label.tr))],
        selected: c.settings.textSize,
        onChanged: (v) => c.settings.textSize = v,
      ),
      keywords: 'font type bigger smaller larger scale zoom accessibility',
    ),
    _Item(
      'Density',
      null,
      (c) => AppSegmented<UiDensity>(
        segments: [for (final d in UiDensity.values) ButtonSegment(value: d, label: Text(d.label.tr))],
        selected: c.settings.density,
        onChanged: (v) => c.settings.density = v,
      ),
      keywords: 'compact comfortable spacing size toolbar rows tight roomy',
    ),
    _Item(
      'Reduce motion',
      null,
      (c) => AppSwitch(value: c.settings.reduceMotion, onChanged: (v) => c.settings.reduceMotion = v),
      keywords: 'animation animations fade slide still accessibility',
    ),
  ]),
  // Every command's keys, those of the menus' and the editor's the user's to change.
  _Category(
    'Shortcuts',
    AppIcon.keyboard,
    dense: true,
    buttons: (c) => [if (!c.settings.keys.isStandard) _ResetShortcuts(c.settings)],
    [
      for (final command in KeyCommand.values)
        _Item(
          command.label,
          (_) => switch (command.help) { final help? => keysText(help.tr), null => null },
          (c) => ShortcutKeys(command: command, settings: c.settings),
          group: command.group,
          shown: (_) => command.shown,
          keywords: 'shortcut shortcuts key keys keyboard hotkey ${KeyMap.standard.labelsOf(command).join(' ')}',
        ),
    ],
  ),
  // What changes the app itself, in every project: Curator's own, off until asked for, and the
  // ones the user added or wrote. The page is _PluginsPage; these rows are what the search finds.
  _Category(
    'Plugins',
    AppIcon.plugins,
    page: (_) => const _PluginsPage(),
    buttons: (_) => [
      Builder(
        builder: (context) => _HeaderIcon(
            tooltip: 'New Plugin'.tr,
            icon: AppIcon.add,
            onPressed: () {
              if (PluginScope.read(context) case final plugins?) PluginActions.create(context, plugins);
            }),
      ),
      Builder(
        builder: (context) => _HeaderIcon(
            tooltip: 'Add Plugin from File'.tr,
            icon: AppIcon.open,
            onPressed: () {
              if (PluginScope.read(context) case final plugins?) PluginActions.addFromFile(context, plugins);
            }),
      ),
    ],
    [
      for (final p in BundledPlugins.packages)
        _Item(p.name, (_) => p.summary.isEmpty ? null : p.summary, (_) => _PluginSwitch(p.id),
            note: p.version, keywords: '${p.keywords} plugin plugins package cgp lua script add-on addon menu command key toolbar customize extend new edit'),
    ],
  ),
  // What the app can download and keep on this computer, beside it: tools, and AI run here
  // (local AI), which Hide AI features leaves shown.
  _Category('Download Hub', AppIcon.downloads, [
    _Item(
      'LilyPond',
      (_) => _lilyPondHelp(),
      (_) => const _LilyPondControl(),
      note: LilyPond.version,
      keywords: 'lilypond download install remove engraver engrave ly notation text source',
    ),
    _Item(
      'LilyPond path',
      (c) => c.settings.lilyPondPath.isEmpty ? 'Uses the downloaded build.'.tr : c.settings.lilyPondPath,
      (c) => _LilyPondPathControl(settings: c.settings),
      keywords: 'lilypond custom executable binary path system homebrew',
    ),
    _Item(
      'Include folders',
      (c) => c.settings.lilyPondIncludes.isEmpty
          ? 'Extra folders searched by \\include.'.tr
          : c.settings.lilyPondIncludes.length == 1
              ? '1 folder'.tr
              : '{n} folders'.fill({'n': c.settings.lilyPondIncludes.length}),
      (c) => _LilyPondIncludesControl(settings: c.settings),
      below: (c) => c.settings.lilyPondIncludes.isEmpty ? null : _LilyPondIncludesList(settings: c.settings),
      keywords: 'lilypond include folders library openlilylib search path',
    ),
  ]),
  // AI services reached over the internet. The page is AiSettingsPage; this row is what the
  // search finds.
  _Category('Remote AI Provider', AppIcon.ai, remoteAi: true, page: (c) => AiSettingsPage(settings: c.settings, groupColor: _groupColor), [
    _Item('Providers', null, (_) => const SizedBox.shrink(),
        keywords: 'ai api key keys credentials token provider providers model models llm openai chatgpt gpt anthropic '
            'claude openrouter gemini google deepseek base url endpoint'),
  ]),
  // Cura, the assistant: the model it asks and how it works, and what remote AI took. Gone while
  // AI is hidden.
  _Category.tabbed('Cura', AppIcon.cura, remoteAi: true, [
    // Cura's own harness, or the user's own agent in its place: then only its address and port.
    _Category('Settings', AppIcon.cura, [
      _Item(
        'Bring your own agent',
        (_) => 'Cura’s tools for your agent, over MCP.',
        (c) => _OwnAgentSwitch(settings: c.settings),
        below: (c) => c.settings.curaOwnAgent ? _AgentAddress(settings: c.settings) : null,
        keywords: 'cura own agent byoa mcp model context protocol server claude code codex cursor external tools connect address',
      ),
      _Item(
        'Port',
        null,
        (c) => _AgentPort(settings: c.settings),
        shown: (c) => c.settings.curaOwnAgent,
        keywords: 'cura own agent mcp server port listen address',
      ),
      _Item(
        'Model',
        (c) => c.settings.aiProviders.models.isEmpty ? 'Turn on a provider in Remote AI Provider.' : null,
        (c) => _CuraModel(settings: c.settings),
        shown: _harness,
        keywords: 'cura assistant chat ai model llm provider',
      ),
      _Item(
        'Context',
        (_) => 'Tokens a request may hold.',
        (c) => _CuraContext(settings: c.settings),
        shown: _harness,
        keywords: 'cura assistant context window tokens budget history',
      ),
      _Item(
        'Helpers',
        (_) => 'Parts of a task handed to helpers.',
        (c) => AppSwitch(value: c.settings.curaHelpers, onChanged: (v) => c.settings.curaHelpers = v),
        shown: _harness,
        keywords: 'cura assistant helpers agents subagents orchestrate parallel',
      ),
      _Item(
        'Helpers can edit',
        null,
        (c) => AppSwitch(value: c.settings.curaHelpersWrite, onChanged: (v) => c.settings.curaHelpersWrite = v),
        shown: (c) => c.settings.curaHelpers && _harness(c),
        keywords: 'cura assistant helpers agents write change edit read only',
      ),
      _Item(
        'Answer in',
        null,
        (c) => _CuraLanguage(settings: c.settings),
        shown: _harness,
        keywords: 'cura assistant answer reply language preferences',
      ),
      _Item(
        'Detailed answers',
        null,
        (c) => AppSwitch(value: c.settings.curaDetailed, onChanged: (v) => c.settings.curaDetailed = v),
        shown: _harness,
        keywords: 'cura assistant answers length long short brief verbose explain preferences',
      ),
      _Item(
        'Ask before changing',
        null,
        (c) => AppSwitch(value: c.settings.curaAskFirst, onChanged: (v) => c.settings.curaAskFirst = v),
        shown: _harness,
        keywords: 'cura assistant ask confirm approve permission before changing edit preferences',
      ),
      _Item(
        'About you',
        null,
        (c) => _CuraText(text: c.settings.curaAbout, title: 'About You'.tr, onSaved: (v) => c.settings.curaAbout = v),
        shown: _harness,
        keywords: 'cura assistant about you profile personal preferences who',
      ),
      _Item(
        'Instructions',
        null,
        (c) => _CuraText(text: c.settings.curaInstructions, title: 'Cura Instructions'.tr, onSaved: (v) => c.settings.curaInstructions = v),
        shown: _harness,
        keywords: 'cura assistant instructions system prompt custom rules style',
      ),
    ]),
    // The page is _CuraCommandsPage; this row is what the search finds.
    _Category(
      'Commands',
      AppIcon.cura,
      page: (c) => _CuraCommandsPage(settings: c.settings),
      buttons: (c) => [_NewCommand(settings: c.settings)],
      [
        _Item(
          'Commands',
          null,
          (c) => Builder(builder: (context) => OutlinedButton(style: _rowButtonStyle, onPressed: () => _editCommand(context, c.settings, null), child: Text('New Command…'.tr))),
          shown: _harness,
          keywords: 'cura assistant commands slash custom prompts shortcuts clear remember',
        ),
      ],
    ),
    // The page is _CuraMemoryPage; this row is what the search finds.
    _Category(
      'Memory',
      AppIcon.cura,
      page: (c) => _CuraMemoryPage(settings: c.settings),
      buttons: (c) => [_AddNote(settings: c.settings), _ForgetNotes(settings: c.settings)],
      [
        _Item(
          'Memory',
          (_) => 'Given to Cura in every conversation.',
          (c) => AppSwitch(value: c.settings.curaMemoryOn, onChanged: (v) => c.settings.curaMemoryOn = v),
          shown: _harness,
          keywords: 'cura assistant memory remember notes forget preferences',
        ),
      ],
    ),
    // The page is _AiStatistics; these rows are what the search finds.
    _Category('Statistics', AppIcon.cura, page: (_) => const _AiStatistics(), buttons: (_) => const [_ResetUsage()], [
      _Item('Tokens', null, (_) => const _UsageValue(), keywords: 'ai cura statistics usage tokens requests input output cached most used tools areas models'),
    ]),
  ]),
  // The page is _AboutPage; these rows are what the search finds.
  _Category('About', AppIcon.about, page: (c) => _AboutPage(c), [
    _Item(
      'Version',
      null,
      (_) => Row(mainAxisSize: MainAxisSize.min, children: [_Value(_versionText), const _CopyButton()]),
      keywords: 'version build number commit about copy',
    ),
    _Item(
      'Updates',
      (c) => updateHelp(c.updater.status),
      (c) => _UpdateControl(updater: c.updater),
      keywords: 'update download release new version check latest',
    ),
    _Item(
      'Check at launch',
      (_) => 'Asks GitHub for a newer version each time the app starts.',
      (c) => _launchSwitch(c),
      keywords: 'update automatic startup',
    ),
    _Item(
      'Update channel',
      null,
      (c) => _channelControl(c),
      keywords: 'update channel release stable pre-release prerelease beta preview early test version',
    ),
    _Item('Website', null, (_) => const _Link(websiteUrl), keywords: 'website home page official site web open'),
    _Item('Changelog', null, (_) => const _Link(changelogUrl), keywords: 'changelog changes release notes what\'s new history website open'),
    _Item('Source code', null, (_) => const _Link(repositoryUrl), keywords: 'github repository repo source code website open'),
    _Item(
      'Licenses',
      null,
      (_) => const _LicensesButton(),
      note: 'GPL-3.0',
      keywords: 'license licenses gpl copyright notices open source third party credits acknowledgements fonts libraries about',
    ),
    _Item('Verovio', null, (_) => _Value(verovioVersion), keywords: 'engraver engine library about'),
    _Item('System', null, (_) => _Value(_systemText), keywords: 'os macos windows linux architecture about'),
  ]),
];

/// Whether the project open has an engraving to set: not a MIDI project, whose notes are drawn
/// in rows. What only an engraving has isn't offered for one (its pages greyed out, its rows gone).
bool _engraved(_Context c) => !c.controller!.isMidi;

/// Whether the project open is engraved by Verovio (not MIDI, LilyPond, or PDF): options that
/// only affect Verovio engraving (condensing, music font, Verovio layout flags) are hidden for
/// LilyPond and PDF scores so users aren't offered controls that have no effect.
bool _verovio(_Context c) => !c.controller!.isMidi && !c.controller!.isLilyPond && !c.controller!.isPdf;

/// The open project's settings (Edit ▸ Project Settings…): each change an edit.
final _projectCategories = <_Category>[
  _Category('Project Info', AppIcon.about, [
    _Item(
      'Score',
      (c) => c.controller!.fileName ?? '',
      (c) => Builder(builder: (context) {
        final open = c.controller?.score != null;
        return Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          OutlinedButton(
            // A MIDI project's notes are its file's: nothing written to edit.
            onPressed: c.editScore == null || !open || !_engraved(c)
                ? null
                : () {
                    Navigator.pop(context); // the editor takes the window
                    c.editScore!();
                  },
            child: Text('Edit…'.tr),
          ),
          // A LilyPond score engraved by an older Curator: what it didn't read (a form, hairpins,
          // titles) read as it is engraved again.
          if (c.engraveAgain != null && open && (c.controller!.lilypond?.outdated ?? false))
            Tip(
              message: 'Engraved by an older Curator'.tr,
              child: OutlinedButton(
                onPressed: () {
                  Navigator.pop(context); // LilyPond's dialog, and the replacement's question, take the window
                  c.engraveAgain!();
                },
                child: Text('Engrave Again'.tr),
              ),
            ),
          if (c.exportLilyPond != null && open && c.controller!.isLilyPond)
            OutlinedButton(
              onPressed: () => c.exportLilyPond!(),
              child: Text('Export Source…'.tr),
            ),
          if (c.watchLilyPond != null && open && c.controller!.isLilyPond)
            OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                c.watchLilyPond!();
              },
              child: Text(c.watchedLilyPond?.call() != null ? 'Stop Watching'.tr : 'Watch File…'.tr),
            ),
          OutlinedButton(
            onPressed: c.replaceScore == null || !open
                ? null
                : () => c.replaceScore!(() {
                      if (context.mounted) Navigator.pop(context); // a PDF's import takes the window
                    }),
            child: Text('Replace…'.tr),
          ),
        ]);
      }),
      keywords: 'edit editor replace swap another score file musicxml mei pdf midi import notes write',
    ),
    _Item(
      'Recording',
      // (Attacca's, taken from a DAW, says so.)
      (c) => switch ((c.controller!.track?.name, c.controller!.focusTake?.daw)) {
        (null, _) => 'None.'.tr,
        (final name?, null) => name,
        (final name?, _) => '$name · Attacca',
      },
      (c) => Builder(builder: (context) {
        final controller = c.controller!, busy = controller.isLoadingAudio;
        return Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          if (controller.track != null)
            OutlinedButton(onPressed: busy ? null : controller.removeAudio, child: Text('Remove'.tr)),
          OutlinedButton(
            onPressed: busy ? null : () => pickAudio(context, controller),
            child: Text((controller.track == null ? 'Add…' : 'Replace…').tr),
          ),
        ]);
      }),
      keywords: 'add remove delete recording audio file video sound',
    ),
    _Item(
      'Stems',
      context: 'audio',
      (c) => switch (c.controller!.stems.list) {
        [] => 'None.'.tr,
        final stems => stems.map((s) => s.name).join(', '),
      },
      (c) => Builder(
        builder: (context) => OutlinedButton(
          onPressed: c.controller!.stems.list.isEmpty ? null : () => showStemsDialog(context, c.controller!),
          child: Text('Edit…'.tr),
        ),
      ),
      keywords: 'stems stem tracks track daw solo spotlight instrument separate isolate parts attacca capture',
      // Only for a project that has some (one made before Capture Stems… was set aside): none can
      // be captured now, so "None." with its Edit… greyed out would offer nothing.
      shown: (c) => c.controller?.stems.list.isNotEmpty ?? false,
    ),
  ]),
  // How the score shows as it plays; how each of those moves is Animation's.
  _Category('Display', AppIcon.show, [
    _Item(
      'Staff transition',
      (_) => 'Regions can have their own.',
      (c) => _TransitionPicker(value: c.controller?.curation?.transition, onChanged: (s) => c.controller?.setTransition(s)),
      keywords: 'fade duration enter leave glide',
    ),
    _Item(
      'Scrolling',
      (c) => switch (c.controller!.scrollFollow) {
        0 => 'Glides from beat to beat: the speed changes only with the tempo.'.tr,
        1 => 'Every note is under the playhead exactly as it sounds: slower through long notes, quicker through runs.'.tr,
        final f => 'A blend: the beats land on time, and the speed follows the notes {percent}% of the way.'
            .fill({'percent': (f * 100).round()}),
      },
      (c) => _ScrollFollowSlider(controller: c.controller!),
      keywords: 'scroll speed smooth snap note beat follow onset glide motion pointer',
    ),
    _Item(
      'Bar numbers',
      null,
      (c) => AppSwitch(value: c.controller!.barNumbers, onChanged: c.controller!.setBarNumbers),
      keywords: 'bar measure numbers numbering count tempo row',
    ),
    _Item(
      'First bar number',
      null,
      (c) => _FirstBar(c.controller!),
      keywords: 'bar measure numbers numbering count start starts from first offset excerpt movement',
    ),
  ], saveDefault: (
    shown: null,
    isDefault: _displayIsDefault,
    save: (c) => c.settings
      ..transition = c.controller!.curation!.transition
      ..scrollFollow = c.controller!.scrollFollow,
    reset: (c) => c.controller!
      ..setTransition(c.settings.transition)
      ..setScrollFollow(c.settings.scrollFollow),
    isSystem: (c) =>
        c.controller!.curation!.transition == AppSettings.defaultTransition && c.controller!.scrollFollow == AppSettings.defaultScrollFollow,
    savedIsSystem: (c) => c.settings.transition == AppSettings.defaultTransition && c.settings.scrollFollow == AppSettings.defaultScrollFollow,
    resetToSystem: (c) => c.controller!
      ..setTransition(AppSettings.defaultTransition)
      ..setScrollFollow(AppSettings.defaultScrollFollow),
  )),
  _Category.tabbed('Engraving', AppIcon.music, [_engravingCategory(), _typographyCategory(), _advancedEngravingCategory()]),
  _Category('Instruments', AppIcon.score, page: (c) => _InstrumentsPage(c), [
    _Item(
      'Playback line color',
      null,
      (c) => _PlayheadColor(c.controller!),
      keywords: 'color colour playback line playhead pointer cursor position score video',
    ),
    _Item(
      'Color names',
      null,
      (c) => AppSwitch(value: c.controller!.colorNames, onChanged: c.controller!.setColorNames),
      keywords: 'color colour names labels instrument family section group woodwinds brass strings percussion',
    ),
    _Item('Groups', null, (_) => const SizedBox.shrink(),
        keywords: 'color colour group groups add remove rename family woodwinds brass strings percussion'),
  ]),
  _Category('Sections', AppIcon.lanes, page: (c) => _SectionsPage(c), enabled: _engraved, [
    _Item(
      'Group sections',
      null,
      (c) => AppSwitch(value: c.controller!.groupSections, onChanged: c.controller!.setGroupSections),
      keywords: 'bracket barline barlines group sections family instrument woodwinds brass strings percussion printed',
    ),
  ]),
  _Category('Condensing', AppIcon.condense, page: (c) => _CondensingPage(c), enabled: _verovio, [
    _Item(
      'All pairs',
      _condensedText,
      (c) => _allPairsSwitch(c.controller!),
      keywords: 'condense condensing pair players share staff a2',
    ),
  ]),
  // First-party components that are not part of the main work (import, curate, sync, export):
  // lower priority, each one optional, off by default. Each is a switch for this project only
  // (an Undo step, no app-wide default); what it adds works only while it is on.
  _Category(
    'Extensions',
    AppIcon.extensions,
    page: (c) => _ExtensionsPage(c),
    buttons: (c) => [
      Builder(
        builder: (context) =>
            _HeaderIcon(tooltip: 'New Extension'.tr, icon: AppIcon.add, onPressed: () => ExtensionActions.create(context, c.controller!)),
      ),
      Builder(
        builder: (context) => _HeaderIcon(
            tooltip: 'Add Extension from File'.tr, icon: AppIcon.open, onPressed: () => ExtensionActions.addFromFile(context, c.controller!)),
      ),
    ],
    [
      // The search's: Curator's own (the page lists the project's too).
      for (final e in Extensions.all)
        _Item(e.label, (_) => e.summary, (c) => AppSwitch(value: e.isOn(c.controller!), onChanged: (v) => e.set(c.controller!, v)),
            note: e.version, keywords: '${e.keywords} extension package cpe lua plugin add new edit'),
    ],
  ),
  // Fixes for how other programs write their files, on by default; a switch to turn one off.
  _Category('Flags', AppIcon.flags, enabled: _engraved, [
    _Item(
      'Dynamics typed as text',
      (_) => 'Engraves “f” set in a music font as a dynamic.',
      (c) => AppSwitch(value: c.controller!.textDynamics, onChanged: c.controller!.setTextDynamics),
      shown: _verovio,
      keywords: 'flag dynamics text words music font maestro opus sibelius finale import musicxml forte piano',
    ),
    _Item(
      'Rehearsal marks in bar numbers',
      (_) => 'With bar numbers, shows rehearsal marks beside them, out of the music.',
      (c) => AppSwitch(value: c.controller!.rehearsalInRow, onChanged: c.controller!.setRehearsalInRow),
      keywords: 'flag rehearsal marks letters box bar numbers row',
    ),
    _Item(
      'Centered lyrics',
      (_) => 'Centers syllables under their notes.',
      (c) => AppSwitch(value: c.controller!.centeredLyrics, onChanged: c.controller!.setCenteredLyrics),
      shown: _verovio,
      keywords: 'flag lyrics syllables words text centre center align alignment choral',
    ),
    _Item(
      'Dynamics between staves',
      (_) => 'Centers a piano’s or organ’s dynamics between its staves.',
      (c) => AppSwitch(value: c.controller!.dynamicsBetween, onChanged: c.controller!.setDynamicsBetween),
      shown: _verovio,
      keywords: 'flag dynamics hairpins wedges crescendo diminuendo between staves centre center middle grand staff piano organ keyboard harp',
    ),
  ], saveDefault: (
    shown: null,
    isDefault: _flagsAreDefault,
    save: (c) {
      c.settings
        ..textDynamics = c.controller!.textDynamics
        ..rehearsalInRow = c.controller!.rehearsalInRow
        ..centeredLyrics = c.controller!.centeredLyrics
        ..dynamicsBetween = c.controller!.dynamicsBetween;
    },
    reset: (c) => c.controller!.setFlags(
        textDynamics: c.settings.textDynamics,
        rehearsalInRow: c.settings.rehearsalInRow,
        centeredLyrics: c.settings.centeredLyrics,
        dynamicsBetween: c.settings.dynamicsBetween),
    isSystem: (c) =>
        c.controller!.textDynamics == AppSettings.defaultTextDynamics &&
        c.controller!.rehearsalInRow == AppSettings.defaultRehearsalInRow &&
        c.controller!.centeredLyrics == AppSettings.defaultCenteredLyrics &&
        c.controller!.dynamicsBetween == AppSettings.defaultDynamicsBetween,
    savedIsSystem: (c) =>
        c.settings.textDynamics == AppSettings.defaultTextDynamics &&
        c.settings.rehearsalInRow == AppSettings.defaultRehearsalInRow &&
        c.settings.centeredLyrics == AppSettings.defaultCenteredLyrics &&
        c.settings.dynamicsBetween == AppSettings.defaultDynamicsBetween,
    resetToSystem: (c) => c.controller!.setFlags(
        textDynamics: AppSettings.defaultTextDynamics,
        rehearsalInRow: AppSettings.defaultRehearsalInRow,
        centeredLyrics: AppSettings.defaultCenteredLyrics,
        dynamicsBetween: AppSettings.defaultDynamicsBetween),
  )),
  _animationCategory(),
];

/// Project Settings ▸ Animation: how the staves are spaced and how the score moves, every curve
/// and length of time in it ([MotionSetting.all]), each over the app's default (Save as default).
_Category _animationCategory() {
  MotionTarget target(_Context c) => MotionTarget(c.settings, c.controller!);
  return _Category(
    'Animation',
    AppIcon.transition,
    saveDefault: _savesTo(target),
    [
      for (final s in MotionSetting.all)
        _Item(
          s.title,
          null,
          (c) => MotionControl(target: target(c), setting: s),
          group: s.group,
          shown: switch (s.group) {
            MotionSetting.captions => (c) => c.controller!.captions.enabled,
            MotionSetting.barNumbers => (c) => c.controller!.barNumbers,
            _ => null,
          },
          keywords: 'animation motion curve easing equation ${s.group} ${s.keywords}',
        ),
    ],
  );
}

/// Project Settings ▸ Engraving ▸ Typography: how each kind of text in the score looks ([TypographySetting.all]),
/// over the app's default (Save as default), under the score as it shows them.
_Category _typographyCategory() {
  TypographyTarget target(_Context c) => TypographyTarget(c.settings, c.controller!);
  return _Category(
    'Typography',
    AppIcon.fonts,
    preview: true,
    saveDefault: _savesTo(target),
    [
      for (final s in TypographySetting.all)
        _Item(
          s.title,
          null,
          (c) => TypographyControl(target: target(c), setting: s),
          group: s.group,
          shown: switch (s.kind) {
            TextKind.captions => (c) => c.controller!.captions.enabled,
            TextKind.tonality => (c) => c.controller!.extensionOn('tonality'),
            TextKind.barNumbers || TextKind.tempoRow => (c) => c.controller!.barNumbers,
            TextKind(engraved: true) => _verovio,
            _ => null,
          },
          keywords: 'font text type typography engraving ${s.kind.label} ${s.kind.isSymbol ? 'music symbol smufl glyph ' : ''}${s.keywords}',
        ),
    ],
  );
}

/// Project Settings ▸ Engraving ▸ Advanced: every other engraving option ([EngravingSetting.advanced]),
/// by plain name as on Engraving, under the same preview; Save as default is Engraving's too.
_Category _advancedEngravingCategory() {
  EngravingTarget target(_Context c) => EngravingTarget(c.settings, c.controller!);
  return _Category(
    'Advanced',
    AppIcon.general,
    title: 'Advanced Engraving',
    preview: true,
    saveDefault: _savesTo(target),
    [
      for (final s in EngravingSetting.advanced)
        _Item(
          s.title,
          null,
          (c) => EngravingControl(target: target(c), setting: s),
          shown: _verovio,
          group: s.group,
          keywords: 'engrave engraving advanced verovio ${s.group} ${s.keywords} ${s.key}',
        ),
    ],
  );
}

/// Whether the project's flags are the app's default (Save as default).
bool _flagsAreDefault(_Context c) =>
    c.controller!.textDynamics == c.settings.textDynamics &&
    c.controller!.rehearsalInRow == c.settings.rehearsalInRow &&
    c.controller!.centeredLyrics == c.settings.centeredLyrics &&
    c.controller!.dynamicsBetween == c.settings.dynamicsBetween;

/// Whether the project's display is the app's default (Save as default).
bool _displayIsDefault(_Context c) =>
    c.settings.transition == c.controller!.curation!.transition && c.settings.scrollFollow == c.controller!.scrollFollow;

/// How many of the score's pairs share a staff.
String _condensedText(_Context c) {
  final pairs = c.controller!.condensable;
  return '{shared} of {all} share a staff.'
      .fill({'shared': pairs.where((p) => c.controller!.condensed.contains(p.id)).length, 'all': pairs.length});
}

/// On while every pair shares a staff; turning it on or off turns them all.
Widget _allPairsSwitch(EditorController c) {
  final pairs = c.condensable;
  final all = pairs.isNotEmpty && pairs.every((p) => c.condensed.contains(p.id));
  return AppSwitch(
    value: all,
    onChanged: pairs.isEmpty ? null : (_) => c.setCondensed([for (final p in pairs) p.id], on: !all),
  );
}

/// Project Settings ▸ Condensing, as in Dorico (Layout Options ▸ Condensing): which pairs of
/// players share a staff, each its own switch (an Undo step); and pairs of the user's own
/// ([CondensingAddPair]), which can be removed. The only place condensing is chosen.
class _CondensingPage extends StatelessWidget {
  const _CondensingPage(this.c);
  final _Context c;

  @override
  Widget build(BuildContext context) {
    final controller = c.controller!;
    final pairs = controller.condensable;
    return _Page(
      empty: 'No players in this score can share a staff.',
      groups: [
        if (pairs.length > 1)
          (null, [_SettingRow(title: 'All pairs', help: _condensedText(c), control: _allPairsSwitch(controller))]),
        if (pairs.isNotEmpty)
          ('Pairs', [
            for (final pair in pairs)
              _SettingRow(
                title: controller.pairName(pair),
                named: true,
                help: controller.pairs.contains(pair) ? 'Yours.'.tr : null,
                control: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (controller.pairs.contains(pair)) ...[
                    ToolbarButton(
                      icon: AppIcon.close.of(context),
                      tooltip: 'Remove pair'.tr,
                      onPressed: () => controller.removePair(pair),
                    ),
                    const SizedBox(width: 10),
                  ],
                  AppSwitch(
                    value: controller.condensed.contains(pair.id),
                    onChanged: (on) => controller.setCondensed([pair.id], on: on),
                  ),
                ]),
              ),
          ]),
        if (CondensingAddPair.offered(controller)) ('Add a pair', [CondensingAddPair(controller: controller)]),
      ],
    );
  }
}

/// Project Settings ▸ Sections: Group sections, and the brackets ([SectionsEditor]).
class _SectionsPage extends StatelessWidget {
  const _SectionsPage(this.c);
  final _Context c;

  /// Laid out as a [_Page], but the brackets fill the rest of it and scroll on their own, so
  /// their buttons stay in view.
  @override
  Widget build(BuildContext context) {
    final decoration = _groupDecoration(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DecoratedBox(
          decoration: decoration,
          child: _SettingRow(
              title: 'Group sections',
              help: null,
              control: AppSwitch(value: c.controller!.groupSections, onChanged: c.controller!.setGroupSections)),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: DecoratedBox(
            decoration: decoration,
            child: ClipRRect(borderRadius: AppStyle.of(context).radius(10), child: SectionsEditor(controller: c.controller!)),
          ),
        ),
      ]),
    );
  }
}

/// Project Settings ▸ Engraving ▸ Engraving: the fonts and the options most scores want changed
/// ([EngravingSetting.all]) under a preview of the score, every other one on the Advanced tab,
/// and Save as default (the app's, for other projects).
_Category _engravingCategory() {
  EngravingTarget target(_Context c) => EngravingTarget(c.settings, c.controller!);
  return _Category(
    'Engraving',
    AppIcon.music,
    preview: true,
    saveDefault: _savesTo(target),
    [
      _Item('Music font', null, (c) => MusicFontPicker(controller: c.controller!),
          shown: _verovio, group: 'Fonts', keywords: 'font smufl bravura leland petaluma notation'),
      _Item(
        'Embed font',
        null,
        (c) => EmbedFontSwitch(controller: c.controller!),
        shown: (c) => _verovio(c) && !c.controller!.fonts.music.isBundled, // a bundled one is in every copy of the app
        group: 'Fonts',
        keywords: 'font embed include file installed',
      ),
      _Item('Text font', null, (c) => TextFontPicker(controller: c.controller!, downloadHub: c.downloadHub),
          group: 'Fonts', keywords: 'font academico family typeface'),
      _Item(
        'Caption font',
        null,
        (c) => TextFontPicker(controller: c.controller!, caption: true),
        shown: (c) => c.controller!.captions.enabled,
        group: 'Fonts',
        keywords: 'font captions family typeface',
      ),
      for (final s in EngravingSetting.all)
        _Item(
          s.title,
          null,
          (c) => EngravingControl(target: target(c), setting: s),
          shown: _verovio,
          group: s.group,
          keywords: 'engrave engraving ${s.group} ${s.keywords} ${s.key}',
        ),
    ],
  );
}

Widget _launchSwitch(_Context c) =>
    AppSwitch(value: c.settings.checkForUpdates, onChanged: (v) => c.settings.checkForUpdates = v);

/// Settings ▸ About ▸ Update channel: the releases, or pre-releases too. A change asks GitHub
/// again, on the channel chosen.
Widget _channelControl(_Context c) => AppSegmented<UpdateChannel>(
      segments: [
        ButtonSegment(value: UpdateChannel.release, label: Text('Release'.trIn('update channel'))),
        ButtonSegment(value: UpdateChannel.prerelease, label: Text('Pre-release'.tr)),
      ],
      selected: c.settings.updateChannel,
      onChanged: (v) {
        c.settings.updateChannel = v;
        c.updater
          ..channel = v
          ..check();
      },
    );

/// The update window for [release] (update_dialog.dart), its notes on Settings' group fill: what
/// the launch notice's Update… opens.
Future<void> showUpdate(BuildContext context, Updater updater, Release release) =>
    showUpdateDialog(context, updater: updater, release: release, groupColor: _groupColor);

/// `0.3.0 (17)`, then the commit when the build knows it.
String get _versionText => '$appReleaseBuild${appCommit.isEmpty ? '' : ' · $appCommit'}';

/// `macOS 15.6 (24G84) · arm64`.
String get _systemText {
  final name = switch (Platform.operatingSystem) { 'macos' => 'macOS', 'windows' => 'Windows', 'linux' => 'Linux', final os => os };
  final version = Platform.operatingSystemVersion.replaceFirst(RegExp(r'^Version '), '').replaceFirst('(Build ', '(');
  return '$name $version · ${Abi.current().toString().split('_').last}';
}

/// What Copy puts on the clipboard: everything a bug report needs to say which build it is.
String get aboutText => 'Curator $_versionText\nVerovio $verovioVersion\n$_systemText';

/// Settings ▸ Download Hub ▸ LilyPond's line: what it is for, how far its download has got, or
/// why it failed.
String _lilyPondHelp() {
  final installer = LilyPondInstaller.instance, package = LilyPond.package;
  if (package == null) return 'Not available for this computer.'.tr;
  int mb(int bytes) => (bytes / 1e6).round();
  return switch (installer.stage) {
    LilyPondStage.downloading => 'Downloading… {received} of {total} MB'.fill({'received': mb(installer.received), 'total': mb(package.size)}),
    LilyPondStage.unpacking => 'Installing…'.tr,
    LilyPondStage.failed => describeLilyPondFailure(installer.failure),
    _ when LilyPond.installed => 'Engraves LilyPond scores.'.tr,
    _ => 'Engraves LilyPond scores. {size} MB.'.fill({'size': mb(package.size)}),
  };
}

String _autosaveLabel(Duration d) => switch (d) {
      Duration.zero => 'Off'.tr,
      Duration(inMinutes: 0, :final inSeconds) => 'Every {n} seconds'.fill({'n': inSeconds}),
      Duration(inMinutes: 1) => 'Every minute'.tr,
      Duration(:final inMinutes) => 'Every {n} minutes'.fill({'n': inMinutes}),
    };

class _SettingsWindow extends StatefulWidget {
  const _SettingsWindow(
      {required this.kind,
      required this.settings,
      this.controller,
      required this.updater,
      this.page,
      this.search,
      this.editScore,
      this.engraveAgain,
      this.exportLilyPond,
      this.watchLilyPond,
      this.watchedLilyPond,
      this.replaceScore,
      this.downloadHub});
  final _Window kind;

  /// Searched for when it opens (File ▸ Attacca ▸ Settings…: its rows); null: nothing.
  final String? search;
  final Future<void> Function()? editScore, engraveAgain, exportLilyPond, watchLilyPond;
  final String? Function()? watchedLilyPond;
  final Future<void> Function(VoidCallback leave)? replaceScore;
  final VoidCallback? downloadHub;
  final AppSettings settings;
  final EditorController? controller;
  final Updater updater;
  final String? page;

  @override
  State<_SettingsWindow> createState() => _SettingsWindowState();
}

class _SettingsWindowState extends State<_SettingsWindow> {
  static final _lastPages = <_Window, String>{}; // each window reopens where it was left, by its label
  static final _lastTabs = <String, int>{}; // a tabbed page's tab, by its label
  late final _categories = widget.kind.categoriesFor(aiHidden: widget.settings.aiHidden);
  late int _page = _lastPage = _open(widget.page) ?? _lastPage;

  /// The page named [name] (a page's label, or a tab's label or title, choosing the tab); none
  /// for no name (a tab without a title isn't one named so).
  int? _open(String? name) {
    if (name == null) return null;
    for (final (i, c) in _categories.indexed) {
      if (c.label == name) return i;
      final tab = c.tabs?.indexWhere((t) => t.label == name || t.title == name) ?? -1;
      if (tab >= 0) {
        _lastTabs[c.label] = tab;
        return i;
      }
    }
    return null;
  }

  /// Whether [cat] has anything for the project open ([_Category.enabled]).
  bool _enabled(_Category cat) => cat.enabled?.call(_ctx) ?? true;

  /// The page shown: the one chosen, or the first when that one has nothing for this project
  /// (it was left there in another's).
  _Category get _shownPage => _enabled(_categories[_page]) ? _categories[_page] : _categories.first;

  /// [cat]'s tabs with a row to show for the project open (a MIDI project has no Advanced
  /// engraving); null: it has no tabs.
  List<_Category>? _tabsOf(_Category cat) {
    final tabs = cat.tabs;
    if (tabs == null) return null;
    final shown = [for (final t in tabs) if (_shownItems(t).isNotEmpty) t];
    return shown.isEmpty ? tabs : shown;
  }

  /// [cat]'s tab shown, or [cat] itself.
  _Category _tabOf(_Category cat) {
    final tabs = _tabsOf(cat);
    if (tabs == null) return cat;
    final last = cat.tabs![_lastTabs[cat.label] ?? 0];
    return tabs.contains(last) ? last : tabs.first;
  }

  /// [tab] in a window of its own, over the editor, in place of this one.
  void _popOut(_Category tab) {
    final overlay = Overlay.of(context, rootOverlay: true), hub = widget.downloadHub;
    Navigator.pop(context);
    _EngravingWindow.show(overlay, tab, (
      settings: widget.settings,
      controller: widget.controller,
      updater: Updater(),
      editScore: null,
      engraveAgain: null,
      exportLilyPond: null,
      watchLilyPond: null,
      watchedLilyPond: null,
      replaceScore: null,
      downloadHub: hub == null
          ? null
          : () {
              _EngravingWindow.close();
              hub();
            },
    ));
  }

  /// Settings ▸ Download Hub, once this window is gone (see [dispose]).
  void _downloadHub() {
    _thenDownloadHub = true;
    Navigator.pop(context);
  }

  bool _thenDownloadHub = false;
  late final _search = TextEditingController(text: widget.search);

  int get _lastPage => math.max(0, _categories.indexWhere((c) => c.label == _lastPages[widget.kind]));
  set _lastPage(int page) => _lastPages[widget.kind] = _categories[page].label;

  @override
  void dispose() {
    widget.controller?.removeListener(_controllerChanged);
    _search.dispose();
    _windowShown = false;
    // Its fade-out over: the next window can open.
    if (_thenDownloadHub) WidgetsBinding.instance.addPostFrameCallback((_) => widget.downloadHub!());
    super.dispose();
  }

  _Context get _ctx => (
        settings: widget.settings,
        controller: widget.controller,
        updater: widget.updater,
        editScore: widget.editScore,
        engraveAgain: widget.engraveAgain,
        exportLilyPond: widget.exportLilyPond,
        watchLilyPond: widget.watchLilyPond,
        watchedLilyPond: widget.watchedLilyPond,
        replaceScore: widget.replaceScore,
        downloadHub: widget.downloadHub == null ? null : _downloadHub,
      );

  /// Items matching the search, with their category; null when not searching.
  List<(_Category, _Item)>? get _matches {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return null;
    return [
      for (final cat in _categories)
        if (_enabled(cat))
          for (final item in _shownItems(cat))
            if (_searched(cat, item).toLowerCase().contains(q)) (cat, item),
    ];
  }

  /// What the search looks in: [item]'s words in English and as shown.
  String _searched(_Category cat, _Item item) {
    final help = item.help?.call(_ctx) ?? '';
    return '${cat.label} ${cat.label.trIn('page')} ${item.title} ${item.translatedTitle} ${item.group?.trIn('heading') ?? ''} ${item.keywords} $help ${help.tr}';
  }

  /// The project closed under it (the menu bar works while it is open): it closes too
  /// ([_controllerChanged]), showing nothing meanwhile.
  bool get _closed => widget.kind == _Window.project && widget.controller?.score == null;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_controllerChanged);
  }

  @override
  void didUpdateWidget(_SettingsWindow old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?.removeListener(_controllerChanged);
      widget.controller?.addListener(_controllerChanged);
    }
  }

  void _controllerChanged() {
    if (!_closed || _closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
    });
  }

  Iterable<_Item> _shownItems(_Category cat) => _shown(cat, _ctx);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final refined = AppStyle.of(context).style == UiStyle.refined;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 760, maxHeight: (size.height - 64).clamp(360, 500)),
        child: Material(
          color: Theme.of(context).dialogTheme.backgroundColor,
          // Refined: a dialog's elevation, the top one. Sky: none, its edge a line of ink.
          elevation: refined ? 24 : 0,
          shadowColor: refined ? Theme.of(context).dialogTheme.shadowColor : Colors.transparent,
          // Its outline changes with the theme at once, as every other line does, not on a Material's
          // own shape animation, which would trail the window's cross-fade.
          animationDuration: Duration.zero,
          shape: floatingShape(context),
          clipBehavior: Clip.antiAlias,
          child: ListenableBuilder(
            listenable: Listenable.merge([widget.settings, _search, widget.updater, LilyPondInstaller.instance, ?widget.controller]),
            builder: (context, _) => _closed
                ? const SizedBox.shrink()
                : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _sidebar(context),
                    // Refined: the sidebar's tone alone parts it from the page, no line as well.
                    // Sky: a line of ink, as 晴空's rail is edged.
                    if (SkyColors.maybeOf(context) case final k?) VerticalDivider(width: 1, color: k.borderStrong),
                    Expanded(child: _content(context)),
                  ]),
          ),
        ),
      ),
    );
  }

  Widget _sidebar(BuildContext context) {
    final colors = context.colors;
    final searching = _search.text.trim().isNotEmpty;
    return Container(
      width: 200,
      color: _sidebarColor(context),
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(controller: _search, hint: 'Search'.tr),
        const SizedBox(height: 14),
        for (final (i, cat) in _categories.indexed)
          SidebarTile(
            icon: cat.icon.of(context),
            label: cat.label.trIn('page'),
            selected: !searching && cat == _shownPage,
            onTap: !_enabled(cat)
                ? null
                : () {
                    _search.clear();
                    setState(() => _page = _lastPage = i);
                  },
          ),
        const Spacer(),
        if (widget.kind == _Window.project && widget.controller != null) _SettingsFileButtons(widget.controller!),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Text(
            widget.kind == _Window.project ? widget.controller?.fileName ?? '' : 'Curator $appRelease',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.textMuted),
          ),
        ),
      ]),
    );
  }

  Widget _content(BuildContext context) {
    final matches = _matches;
    final cat = _shownPage;
    // A tabbed page: its tab's rows, preview and Save as Default under the page's title.
    final tab = _tabOf(cat);
    final tabs = _tabsOf(cat);
    Widget page;
    if (matches == null && cat.page != null) {
      page = KeyedSubtree(key: ValueKey(_page), child: cat.page!(_ctx));
    } else if (matches == null) {
      page = _pageBody(context, tab, _ctx,
          key: ValueKey(_page),
          rowsKey: ValueKey((_page, tab.label)),
          above: tabs == null
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                  child: Center(
                    child: AppSegmented<int>(
                      segments: [for (final (i, t) in tabs.indexed) ButtonSegment(value: i, label: Text(t.label.tr))],
                      selected: tabs.indexOf(tab),
                      onChanged: (i) => setState(() => _lastTabs[cat.label] = cat.tabs!.indexOf(tabs[i])),
                    ),
                  ),
                ));
    } else {
      // One group per page, in sidebar order, each under its page's name.
      page = _Page(
        key: const ValueKey('search'),
        empty: matches.isEmpty
            ? widget.kind == _Window.project
                ? 'Try another word, such as “font” or “transition”.'.tr
                : 'Try another word, such as “theme” or “update”.'.tr
            : null,
        groups: [
          for (final c in _categories)
            if (matches.where((m) => m.$1 == c).toList() case final inCat when inCat.isNotEmpty)
              (c.label.trIn('page'), [
                for (final (_, item) in inCat)
                  _row(item, withGroup: c.items.where((i) => i.title == item.title).length > 1, dense: c.dense),
              ]),
        ],
      );
    }
    final colors = context.colors;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // The header stays put while the page under it changes.
      Container(
        height: 52,
        padding: const EdgeInsets.only(left: 28, right: 10),
        child: _TitleBar(
            title: matches == null
                ? cat.label.trIn('page')
                : matches.isEmpty
                    ? 'No matching settings'.tr
                    : 'Search results'.tr,
            buttons: [
          if (matches == null && tabs != null && widget.kind == _Window.project)
            _HeaderIcon(tooltip: 'Open in Window'.tr, icon: AppIcon.popOut, onPressed: () => _popOut(tab)),
          if (matches == null) ..._pageButtons(context, tab, _ctx),
          if (widget.kind == _Window.project && (widget.controller?.isReengraving ?? false))
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          _HeaderIcon(tooltip: 'Close'.tr, icon: AppIcon.close, onPressed: () => Navigator.pop(context)),
        ]),
      ),
      Divider(height: 1, color: colors.line),
      Expanded(
        child: AnimatedSwitcher(
          duration: motion(context, 160),
          reverseDuration: motion(context, 90),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            alwaysIncludeSemantics: true, // a page's sliders: see showAppDialog
            child: SlideTransition(
              // A few points' rise as the page arrives; the leaving page only fades.
              position: Tween(begin: const Offset(0, 0.008), end: Offset.zero).animate(animation),
              child: child,
            ),
          ),
          layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
          child: page,
        ),
      ),
    ]);
  }

  Widget _row(_Item item, {bool withGroup = false, bool dense = false}) => _rowOf(item, _ctx, withGroup: withGroup, dense: dense);
}

Iterable<_Item> _shown(_Category cat, _Context ctx) => cat.items.where((item) => item.shown?.call(ctx) ?? true);

// Keyed, so a control keeps its state when a row above it comes or goes (`shown`). Found by a
// search, away from its heading, a row whose title its page repeats names its group
// ("Size · Lyrics").
Widget _rowOf(_Item item, _Context ctx, {bool withGroup = false, bool dense = false}) => _SettingRow(
    key: ObjectKey(item),
    dense: dense,
    title: withGroup && item.group != null ? '${item.translatedTitle} · ${item.group!.trIn('heading')}' : item.title,
    titleContext: item.context,
    note: item.note,
    help: item.help?.call(ctx),
    below: item.below?.call(ctx),
    control: item.control(ctx));

/// [cat]'s rows under their headings (or its own page), with [above] them a tabbed page's switch and an engraving
/// page's preview. Shown or hidden, the rows stay where they are: the same tree, keeping their
/// scroll ([rowsKey] tells one page's rows from another's).
Widget _pageBody(BuildContext context, _Category cat, _Context ctx,
    {required Key key, required Key rowsKey, Widget? above}) {
  final groups = <(String?, List<Widget>)>[];
  for (final item in _shown(cat, ctx)) {
    if (groups.isEmpty || groups.last.$1 != item.group) groups.add((item.group, []));
    groups.last.$2.add(_rowOf(item, ctx, dense: cat.dense));
  }
  // A tab of its own page (Cura's Statistics): that page, the switch above it.
  final rows = cat.page != null ? KeyedSubtree(key: rowsKey, child: cat.page!(ctx)) : _Page(key: rowsKey, groups: groups);
  if (!cat.preview && above == null) return KeyedSubtree(key: key, child: rows);
  final colors = context.colors;
  final preview = cat.preview && ctx.settings.engravingPreview;
  return Column(key: key, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    ?above,
    if (preview) ...[
      if (above != null) Divider(height: 1, color: colors.line),
      SizedBox(height: 170, child: EngravingPreviewHost(settings: ctx.settings, controller: ctx.controller, scale: 0.5)),
    ],
    if (above != null || preview) Divider(height: 1, color: colors.line),
    Expanded(key: const ValueKey('rows'), child: rows),
  ]);
}

/// By a page's title: Hide Preview on an engraving page, and Save as Default.
List<Widget> _pageButtons(BuildContext context, _Category cat, _Context ctx) {
  final settings = ctx.settings;
  final save = cat.saveDefault;
  return [
    if (cat.preview)
      _HeaderIcon(
        tooltip: settings.engravingPreview ? 'Hide Preview' : 'Show Preview',
        icon: settings.engravingPreview ? AppIcon.noImage : AppIcon.image,
        onPressed: () => settings.engravingPreview = !settings.engravingPreview,
      ),
    if (save != null && (save.shown?.call(ctx) ?? true))
      _SaveDefaultButton(
        isDefault: save.isDefault(ctx),
        isSystem: save.isSystem(ctx),
        savedIsSystem: save.savedIsSystem(ctx),
        onPressed: () => save.save(ctx),
        onReset: () => _oneStep(ctx, save.reset),
        onSystem: () => _oneStep(ctx, save.resetToSystem),
      ),
    ...?cat.buttons?.call(ctx),
  ];
}

/// A page's settings set back by [reset]: one Undo step however many it changes.
Future<void> _oneStep(_Context ctx, FutureOr<void> Function(_Context) reset) async {
  final controller = ctx.controller!..beginEdit();
  try {
    await reset(ctx);
  } finally {
    controller.endEdit();
  }
}

/// A page's title, and its buttons at the right: made smaller, not overflowing, when the line
/// can't hold them (a wider font, a longer title).
class _TitleBar extends StatelessWidget {
  const _TitleBar({required this.title, required this.buttons});
  final String title;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => Row(children: [
        Text(title.tr, maxLines: 1, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: context.colors.text)),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
          ),
        ),
      ]);
}

/// At the foot of Project Settings' sidebar: Import… and Export… the score-wide settings as a
/// settings file ([SettingsFile]), for other projects. An import is one Undo step.
class _SettingsFileButtons extends StatelessWidget {
  const _SettingsFileButtons(this.controller);
  final EditorController controller;

  static List<XTypeGroup> get _types => [XTypeGroup(label: 'Curator settings'.tr, extensions: const [SettingsFile.extension])];

  Future<void> _import(BuildContext context) async {
    final file = await openFile(acceptedTypeGroups: _types);
    if (file == null || !context.mounted) return;
    await _guard(context, 'Couldn’t Import Settings'.tr, () async {
      final (:settings, :olderFormat) = await SettingsFile.read(file.path);
      await controller.importSettings(settings);
      // Applied: Export writes them in the new format.
      if (olderFormat && context.mounted) await _tell(context, 'Settings Imported'.tr, 'This file is a little old. Export again to update it.'.tr);
    });
  }

  Future<void> _export(BuildContext context) async {
    final location = await getSaveLocation(
        acceptedTypeGroups: _types, suggestedName: '${stemOf(controller.fileName ?? 'Settings'.tr)}.${SettingsFile.extension}');
    if (location == null || !context.mounted) return;
    final path = await confirmSavePath(context, location.path, SettingsFile.extension);
    if (path == null || !context.mounted) return;
    await _guard(context, 'Couldn’t Export Settings'.tr, () => SettingsFile.write(path, controller.exportedSettings));
  }

  static Future<void> _guard(BuildContext context, String title, Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (context.mounted) await _tell(context, title, describeError(e));
    }
  }

  static Future<void> _tell(BuildContext context, String title, String message) => showAppDialog<void>(
        context: context,
        builder: (context) => AppDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(message)),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text('OK'.tr))],
        ),
      );

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Wrap(spacing: 2, children: [
          TextButton(onPressed: () => _import(context), child: Text('Import…'.tr)),
          TextButton(onPressed: () => _export(context), child: Text('Export…'.tr)),
        ]),
      );
}

/// A page title's icon button: muted, 32 points square.
class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({required this.tooltip, required this.icon, required this.onPressed});
  final String tooltip;
  final AppIcon icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip.tr,
        iconSize: 18,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
        color: context.colors.textMuted,
        onPressed: onPressed,
        icon: Icon(icon.of(context)),
      );
}

/// A tab of Project Settings ▸ Engraving in a window of its own, floating over the editor (which
/// stays usable: the score re-engraves behind it), moved by its title. One at a time; it closes
/// with its Close or Escape, or when the project does.
class _EngravingWindow extends StatefulWidget {
  const _EngravingWindow({required this.page, required this.ctx, required this.onClose});
  final _Category page;
  final _Context ctx;
  final VoidCallback onClose;

  static OverlayEntry? _shown;
  static FocusNode? _before;

  static void show(OverlayState overlay, _Category page, _Context ctx) {
    final prior = _before ?? FocusManager.instance.primaryFocus;
    close(restoreFocus: false);
    _before = prior;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _EngravingWindow(
        page: page,
        ctx: ctx,
        onClose: () {
          if (_shown != entry) return;
          close();
        },
      ),
    );
    overlay.insert(_shown = entry);
  }

  static void close({bool restoreFocus = true}) {
    final before = _before;
    _before = null;
    _shown?.remove();
    _shown = null;
    if (restoreFocus && before != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (before.context != null &&
            before.canRequestFocus &&
            before is! FocusScopeNode &&
            (ModalRoute.of(before.context!)?.isCurrent ?? true)) {
          before.requestFocus();
        }
      });
    }
  }

  @override
  State<_EngravingWindow> createState() => _EngravingWindowState();
}

class _EngravingWindowState extends State<_EngravingWindow> {
  static const _width = 560.0;

  /// Its top left, once moved: at first by the editor's right edge, under the toolbar.
  Offset? _at;
  final _scope = FocusScopeNode(debugLabel: 'Engraving window');

  EditorController get _controller => widget.ctx.controller!;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_controllerChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_controllerChanged);
    _scope.dispose();
    super.dispose();
  }

  void _controllerChanged() {
    if (_controller.score == null) WidgetsBinding.instance.addPostFrameCallback((_) => widget.onClose());
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = MediaQuery.sizeOf(context);
    final height = math.min(620.0, size.height - 96);
    Offset clamp(Offset o) =>
        Offset(o.dx.clamp(0, math.max(0, size.width - _width)), o.dy.clamp(0, math.max(0, size.height - 52)));
    final at = clamp(_at ?? Offset(size.width - _width - 24, 72));
    final page = widget.page;
    final ctx = widget.ctx;
    final title = _TitleBar(title: page.title ?? page.label.trIn('page'), buttons: [
      ..._pageButtons(context, page, ctx),
      if (_controller.isReengraving)
        const Padding(
          padding: EdgeInsets.only(right: 8),
          child: SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      _HeaderIcon(tooltip: 'Close'.tr, icon: AppIcon.close, onPressed: widget.onClose),
    ]);
    return Positioned(
      left: at.dx,
      top: at.dy,
      width: _width,
      height: height,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onClose},
        child: FocusScope(
          node: _scope,
          autofocus: true,
          // Apart from the editor's frames: playback repaints the score under it every frame.
          child: RepaintBoundary(
            child: Material(
              color: Theme.of(context).dialogTheme.backgroundColor,
              elevation: floatingElevation(context, 16),
              shadowColor: Colors.black.withValues(alpha: 0.2),
              animationDuration: Duration.zero,
              shape: floatingShape(context),
              clipBehavior: Clip.antiAlias,
              child: ListenableBuilder(
                listenable: Listenable.merge([ctx.settings, _controller]),
                builder: (context, _) => _controller.score == null
                    ? const SizedBox.shrink()
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        // Moved by its title, as a window is.
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          supportedDevices: kDragDevices,
                          onTapDown: (_) => _scope.requestFocus(),
                          onPanUpdate: (d) => setState(() => _at = clamp(at + d.delta)),
                          child: Container(height: 52, padding: const EdgeInsets.only(left: 24, right: 10), child: title),
                        ),
                        Divider(height: 1, color: colors.line),
                        Expanded(
                          child: _pageBody(context, page, ctx, key: const ValueKey('page'), rowsKey: const ValueKey('rows')),
                        ),
                      ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sidebar's neutral tint: a step off the dialog's surface, without the accent, strong enough
/// to stand without a dividing line (light: the well, a step past the nearly white chrome); in
/// Sky the window's own paper, a line of ink beside it.
Color _sidebarColor(BuildContext context) {
  final colors = context.colors;
  if (SkyColors.maybeOf(context) case final k?) return k.layer01;
  return _lightChrome(colors) ? colors.well : Color.lerp(colors.surface, colors.line, 0.32)!;
}

bool _lightChrome(AppColors colors) => colors.chrome != colors.surface && colors.surface.computeLuminance() > 0.5;

/// A group's fill: a lighter step than the sidebar, so the groups sit on the page without borders
/// (Sky: the page's paper, the group drawn by its lines, [_groupDecoration]).
Color _groupColor(BuildContext context) {
  final colors = context.colors;
  if (SkyColors.maybeOf(context) case final k?) return k.layer01;
  return _lightChrome(colors) ? colors.chrome : Color.lerp(colors.surface, colors.line, 0.22)!;
}

/// A group of rows: Refined's tile of [_groupColor]; Sky's as 晴空's property list is, no card,
/// a line of ink over it and a rule under it.
BoxDecoration _groupDecoration(BuildContext context) => switch (SkyColors.maybeOf(context)) {
      final k? => BoxDecoration(border: Border(top: BorderSide(color: k.borderStrong), bottom: BorderSide(color: k.borderSubtle))),
      null => BoxDecoration(color: _groupColor(context), borderRadius: AppStyle.of(context).radius(10)),
    };

/// The line between a group's rows, and how far in from the group's ends it reaches (Sky's
/// rules run its whole width, as a property list's do).
Color _groupLine(BuildContext context) => SkyColors.maybeOf(context)?.borderSubtle ?? context.colors.line;
double _groupIndent(BuildContext context, double refined) => AppStyle.of(context).isSky ? 0 : refined;

/// Save as Default, slim beside a page's title: once saved (or already the same), a muted
/// check and "Default" in its place.
class _SaveDefaultButton extends StatelessWidget {
  const _SaveDefaultButton({
    required this.isDefault,
    required this.isSystem,
    required this.savedIsSystem,
    required this.onPressed,
    required this.onReset,
    required this.onSystem,
  });
  final bool isDefault;
  final VoidCallback onPressed;

  /// Whether the page is as the system's defaults (the app's own), and whether the saved ones are.
  final bool isSystem, savedIsSystem;

  /// Reset to Default: the page as the saved defaults (shown only while it differs). Once those
  /// are other than the system's, it is a menu of both, each greyed out while the page is so.
  final VoidCallback onReset;

  /// The page as the system's defaults, whatever was saved.
  final VoidCallback onSystem;

  /// Reset to Default's menu, under it: Saved Default, System Default.
  Future<void> _choose(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final under = Rect.fromPoints(box.localToGlobal(box.size.bottomLeft(const Offset(0, 4)), ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(const Offset(0, 4)), ancestor: overlay));
    final style = AppStyle.of(context);
    final picked = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(under, Offset.zero & overlay.size),
      popUpAnimationStyle: AnimationStyle(
          duration: style.menuOpen, reverseDuration: style.menuClose, curve: style.enterCurve, reverseCurve: style.exitCurve),
      items: [
        menuItem(context, value: onReset, enabled: !isDefault, child: Text('Saved Default'.tr)),
        menuItem(context, value: onSystem, enabled: !isSystem, child: Text('System Default'.tr)),
      ],
    );
    picked?.call();
  }

  @override
  Widget build(BuildContext context) {
    final style = _pageButtonStyle(context);
    // Saved defaults other than the system's: two to go back to.
    final both = !savedIsSystem;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (both && (!isDefault || !isSystem)) ...[
          Builder(
            builder: (context) => OutlinedButton(
              style: style.copyWith(padding: const WidgetStatePropertyAll(EdgeInsets.only(left: 10, right: 5))),
              onPressed: () => _choose(context),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 1, children: [
                Text('Reset to Default'.tr),
                Icon(AppIcon.dropDown.of(context), size: 16),
              ]),
            ),
          ),
          const SizedBox(width: 6),
        ] else if (!both && !isDefault) ...[
          Tip(
            message: 'Use the saved defaults here'.tr,
            child: OutlinedButton(style: style, onPressed: onReset, child: Text('Reset to Default'.tr)),
          ),
          const SizedBox(width: 6),
        ],
        Tip(
          message: isDefault ? 'Other projects start with these' : 'Use these for other projects',
          child: isDefault
              ? OutlinedButton.icon(
                  style: style.copyWith(side: const WidgetStatePropertyAll(BorderSide(color: Colors.transparent))),
                  onPressed: null,
                  icon: Icon(AppIcon.check.of(context), size: 13),
                  label: Text('Default'.tr),
                )
              : OutlinedButton(style: style, onPressed: onPressed, child: Text('Save as Default'.tr)),
        ),
      ]),
    );
  }
}

/// A row's own button (Install, Uninstall, Clear, the PDF import's model): a field's height.
final _rowButtonStyle =
    OutlinedButton.styleFrom(minimumSize: const Size(0, 32), padding: const EdgeInsets.symmetric(horizontal: 12), visualDensity: VisualDensity.compact);

/// A button beside a page's title: slimmer than the rows' buttons, as it belongs to the page, not
/// to a setting.
ButtonStyle _pageButtonStyle(BuildContext context) {
  final colors = context.colors;
  return OutlinedButton.styleFrom(
    minimumSize: const Size(0, 26),
    padding: const EdgeInsets.symmetric(horizontal: 10),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    shape: RoundedRectangleBorder(borderRadius: AppStyle.of(context).radius(13)),
    side: BorderSide(color: colors.line),
    // The theme's, so it keeps the app's font.
    textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 12, fontWeight: FontWeight.w500),
    disabledForegroundColor: colors.textMuted,
  );
}

/// Shortcuts' Reset to Default, beside its title while a command's keys are the user's: every
/// command's own again.
class _ResetShortcuts extends StatelessWidget {
  const _ResetShortcuts(this.settings);
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: OutlinedButton(
          style: _pageButtonStyle(context),
          onPressed: () => settings.keys = KeyMap.standard,
          child: Text('Reset to Default'.tr),
        ),
      );
}

/// A page: groups of rows, each group optionally under a small heading; [empty] when there are none.
class _Page extends StatelessWidget {
  const _Page({super.key, required this.groups, this.empty});
  final List<(String?, List<Widget>)> groups;
  final String? empty;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sky = SkyColors.maybeOf(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
      // Every row laid out and in the accessibility tree, however far down: a row past the
      // cache would be dropped from it, but not its slider's overlay (see OverlaySemantics).
      scrollCacheExtent: const ScrollCacheExtent.pixels(double.maxFinite),
      children: [
        for (final (i, (heading, rows)) in groups.indexed) ...[
          if (i > 0) const SizedBox(height: 18),
          if (heading != null)
            Padding(
              padding: EdgeInsets.only(left: sky != null ? 0 : 4, bottom: sky != null ? 8 : 6),
              child: sky != null
                  ? Text(skyLabel(heading.trIn('heading')), style: sky.label)
                  : Text(heading.trIn('heading'),
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: colors.textMuted, letterSpacing: 0.2)),
            ),
          DecoratedBox(
            decoration: _groupDecoration(context),
            child: Column(children: [
              for (final (j, row) in rows.indexed) ...[
                if (j > 0)
                  Divider(height: 1, indent: _groupIndent(context, 14), endIndent: _groupIndent(context, 14), color: _groupLine(context)),
                row,
              ],
            ]),
          ),
        ],
        if (groups.isEmpty && empty != null)
          Padding(
            padding: const EdgeInsets.only(top: 48),
            child: Text(empty!.tr, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: colors.textMuted)),
          ),
      ],
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow(
      {super.key,
      required this.title,
      this.named = false,
      this.note,
      required this.help,
      required this.control,
      this.below,
      this.leading,
      this.dense = false,
      this.titleContext});
  final String title;

  /// The context [title] is translated in ([_Item.context]); null: none.
  final String? titleContext;

  /// Slimmer, as a page of many short rows has them ([_Category.dense]).
  final bool dense;

  /// Before the title (About's update badge, or room as wide as it so titles line up).
  final Widget? leading;

  /// The title is a name the score or the user gave (an instrument's, a group's): shown as it
  /// is, and [help] with it (an extension's summary is its maker's). One that reads as a word
  /// of the interface ("Alto", "Bass": clefs) is not that word.
  final bool named;
  final String? note;
  final String? help;
  final Widget control;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: dense ? 42 : 52),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, dense ? 6 : 10, 12, dense ? 6 : 10),
        child: Row(children: [
          if (leading case final leading?) ...[leading, const SizedBox(width: 12)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text.rich(TextSpan(children: [
                TextSpan(text: named ? title : titleContext == null ? title.tr : title.trIn(titleContext!), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: colors.text)),
                if (note != null) TextSpan(text: '  $note', style: TextStyle(fontSize: 11.5, color: colors.textMuted)),
              ])),
              if (help != null) ...[
                const SizedBox(height: 2),
                AnimatedSwitcher(
                  duration: motion(context, 120),
                  layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                  child: Text(named ? help! : help!.tr, key: ValueKey(help), style: TextStyle(fontSize: 12, height: 1.35, color: colors.textMuted)),
                ),
              ],
            ]),
          ),
          const SizedBox(width: 20),
          control,
        ]),
      ),
    );
    if (below == null) return row;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      row,
      Padding(padding: const EdgeInsets.fromLTRB(14, 0, 12, 10), child: below),
    ]);
  }
}

/// Under Language: a slim strip asking for help translating, opening the Crowdin project.
class _TranslateBar extends StatefulWidget {
  const _TranslateBar();

  static const url = 'https://crowdin.com/project/curator-by-xy057/';

  @override
  State<_TranslateBar> createState() => _TranslateBarState();
}

class _TranslateBarState extends State<_TranslateBar> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = AppStyle.of(context);
    final link = _linkColor(context);
    return Semantics(
      link: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => openInBrowser(_TranslateBar.url),
          child: AnimatedContainer(
            duration: stateDuration(motion(context, 120)),
            curve: style.curve,
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: _hover ? 0.16 : 0.09),
              borderRadius: style.radius(8),
            ),
            child: Row(children: [
              Expanded(child: Text('Help translate Curator'.tr, style: TextStyle(fontSize: 12.5, color: colors.text))),
              const SizedBox(width: 12),
              Text('Crowdin', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: link)),
              const SizedBox(width: 6),
              Icon(AppIcon.popOut.of(context), size: 13, color: link),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({required this.value, required this.values, required this.label, required this.onChanged});
  final T value;
  final List<T> values;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => SettingsDropdown<T>(
        value: value,
        onChanged: onChanged,
        items: [for (final v in values) DropdownMenuItem(value: v, child: Text(label(v).tr))],
      );
}

/// Settings ▸ Cura ▸ Statistics: what remote AI took since the last Reset ([AiUsage.shared]),
/// as it changes: the tokens in all, what Cura used most, by what asked, by model.
class _AiStatistics extends StatelessWidget {
  const _AiStatistics();

  /// How many at most of Cura's most used, and of the models.
  static const most = 8;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AiUsage.shared,
        builder: (context, _) {
          final usage = AiUsage.shared;
          if (usage.isEmpty) return _Page(groups: const [], empty: 'No requests yet.'.tr);
          final total = usage.total;
          final tools = usage.tools.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
          final models = usage.models.entries.toList()
            ..sort((a, b) => (b.value.tally.input + b.value.tally.output).compareTo(a.value.tally.input + a.value.tally.output));
          // Rows' titles and help already in the interface's language (named: shown as given).
          Widget row(String title, String value, {String? help}) =>
              _SettingRow(title: title, named: true, help: help, control: _Value(value));
          return _Page(groups: [
            (null, [
              row('Tokens'.tr, _tokens(total.input + total.output), help: _requests(total.requests)),
              row('Input'.tr, _tokens(total.input), help: total.cached == 0 ? null : '{n} from cache'.fill({'n': _tokens(total.cached)})),
              row('Output'.tr, _tokens(total.output)),
            ]),
            if (tools.isNotEmpty)
              ('Most used', [
                for (final e in tools.take(most)) row(e.key.replaceFirst(' ', ' · '), '${e.value}'),
              ]),
            if (usage.features.isNotEmpty)
              ('By feature', [
                for (final f in AiFeature.values)
                  if (usage.features[f] case final t?)
                    row(_featureLabel(f), _tokens(t.input + t.output), help: _requests(t.requests)),
              ]),
            if (models.isNotEmpty)
              ('By model', [
                for (final e in models.take(most))
                  row(e.key.substring(e.key.indexOf('/') + 1), _tokens(e.value.tally.input + e.value.tally.output), help: e.value.provider),
              ]),
          ]);
        },
      );

  static String _tokens(int n) => AiModelInfo.short(n);

  static String _requests(int n) => n == 1 ? '1 request'.tr : '{n} requests'.fill({'n': n});

  static String _featureLabel(AiFeature f) => switch (f) {
        AiFeature.cura => 'Cura',
        AiFeature.pdfRead => 'Read with AI'.tr,
        AiFeature.pdfExam => 'Model exam'.tr,
        AiFeature.test => 'Test'.tr,
      };
}

/// Statistics' row for the search: the tokens in all, as they change.
class _UsageValue extends StatelessWidget {
  const _UsageValue();

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: AiUsage.shared, builder: (_, _) => _Value(AiModelInfo.short(AiUsage.shared.total.input + AiUsage.shared.total.output)));
}

/// By Statistics' title: Reset…, which asks first; there while something is counted.
class _ResetUsage extends StatelessWidget {
  const _ResetUsage();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AiUsage.shared,
        builder: (context, _) => AiUsage.shared.isEmpty
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(right: 8),
                child: OutlinedButton(
                  style: _pageButtonStyle(context),
                  onPressed: () async {
                    final reset = await showAppDialog<bool>(
                      context: context,
                      builder: (context) => AppDialog(
                        title: Text('Reset Statistics?'.tr),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
                          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text('Reset'.tr)),
                        ],
                        confirmsOnReturn: false,
                      ),
                    );
                    if (reset == true) AiUsage.shared.reset();
                  },
                  child: Text('Reset…'.tr),
                ),
              ),
      );
}

/// Settings ▸ Cura ▸ Model: None, or a model of a provider turned on, by its ID and provider.
class _CuraModel extends StatelessWidget {
  const _CuraModel({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final models = settings.aiProviders.models;
    return SettingsDropdown<String>(
      width: 240,
      value: settings.curaAi == null ? '' : settings.curaModel,
      onChanged: (v) => settings.curaModel = v,
      items: [
        DropdownMenuItem(value: '', child: Text('None'.tr)),
        for (final m in models)
          DropdownMenuItem(value: AiModels.keyOf(m), child: Text('${m.model} · ${m.provider.name}', overflow: TextOverflow.ellipsis)),
      ],
    );
  }
}

/// Settings ▸ Cura ▸ Context: Auto (what it comes to for the model chosen), or a size.
class _CuraContext extends StatelessWidget {
  const _CuraContext({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final model = settings.curaAi;
    return SettingsDropdown<int>(
      value: settings.curaContext,
      onChanged: (v) => settings.curaContext = v,
      items: [
        for (final n in AppSettings.curaContexts)
          DropdownMenuItem(
            value: n,
            child: Text(n != 0
                ? AiModelInfo.short(n)
                : model == null
                    ? 'Auto'.tr
                    : 'Auto ({size})'.fill({'size': AiModelInfo.short(settings.curaWindow(model))})),
          ),
      ],
    );
  }
}

/// Settings ▸ Cura ▸ Bring your own agent: on only once the user has read what turns off with it
/// and what their agent can't do that Cura does ([_confirmOwnAgent]); off at once.
class _OwnAgentSwitch extends StatelessWidget {
  const _OwnAgentSwitch({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => AppSwitch(
        value: settings.curaOwnAgent,
        onChanged: (on) async {
          if (on && !await _confirmOwnAgent(context)) return;
          settings.curaOwnAgent = on;
        },
      );
}

/// Before the user's own agent takes Cura's place: what turns off (Cura's bar and its key, its
/// panels in the code editors, its settings), and what Cura does that the agent can't over MCP.
/// True to turn it on.
Future<bool> _confirmOwnAgent(BuildContext context) async {
  final off = keyed(
    context,
    KeyCommand.cura,
    (key) => 'Cura’s bar ({key}), its panels in the code editors and its settings turn off. Your agent reaches Curator over MCP, from this computer only.'
        .fill({'key': key}),
    'Cura’s bar, its panels in the code editors and its settings turn off. Your agent reaches Curator over MCP, from this computer only.'.tr,
  );
  return await showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: Text('Bring Your Own Agent?'.tr),
          content: SizedBox(
            width: dialogWidth(context, 460),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(off),
              const SizedBox(height: 12),
              Text('Not available to your agent:'.tr),
              const SizedBox(height: 6),
              DialogBullets([
                'Cura in the LilyPond, extension and plugin editors'.tr,
                'Cura’s helpers, plans and questions'.tr,
                'Cura’s memory, commands and preferences'.tr,
                'One Undo step a prompt: each change is its own'.tr,
                'Token statistics'.tr,
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text('Turn On'.tr)),
          ],
          confirmsOnReturn: false,
        ),
      ) ==
      true;
}

/// Under Bring your own agent while it is on: the address an agent is given and Claude Code's
/// command adding it ([CuraMcpServer.claudeCode], a line each), the token in each shown as dots
/// and copied whole, where the server stands ([CuraMcpServer.state]), and New Address, which
/// leaves out every agent given the old one.
class _AgentAddress extends StatelessWidget {
  const _AgentAddress({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    String address() => CuraMcpServer.address(settings.curaMcpPort, settings.curaMcpToken);
    final dots = CuraMcpServer.address(settings.curaMcpPort, '••••••••');
    Widget line(String shown, String Function() copied) => Container(
          padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
          decoration: BoxDecoration(color: colors.line.withValues(alpha: 0.35), borderRadius: AppStyle.of(context).radius(7)),
          child: Row(children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  for (final text in shown.split('\n'))
                    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: monospace.copyWith(fontSize: 12.5, color: colors.text)),
                ]),
              ),
            ),
            _CopyButton(text: copied),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      line(dots, address),
      const SizedBox(height: 6),
      line(CuraMcpServer.claudeCode(settings.curaMcpPort, '••••••••'), () => CuraMcpServer.claudeCode(settings.curaMcpPort, settings.curaMcpToken)),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(
          child: ValueListenableBuilder<CuraMcpState>(
            valueListenable: CuraMcpServer.state,
            builder: (context, state, _) {
              final (text, bad) = switch (state) {
                (port: _?, agents: final agents, taken: _, error: _) when agents.isEmpty => ('Listening'.tr, false),
                (port: _?, agents: final agents, taken: _, error: _) => ('Listening · {agents}'.fill({'agents': agents.join(', ')}), false),
                (taken: final port?, port: _, agents: _, error: _) => ('Port {port} is in use.'.fill({'port': '$port'}), true),
                (error: final error?, port: _, agents: _, taken: _) => ('Couldn’t listen: {error}'.fill({'error': error}), true),
                _ => ('', false),
              };
              return Text(text, style: TextStyle(fontSize: 12, height: 1.35, color: bad ? Theme.of(context).colorScheme.error : colors.textMuted));
            },
          ),
        ),
        TextButton(onPressed: settings.newCuraMcpToken, child: Text('New Address'.tr)),
      ]),
    ]);
  }
}

/// Settings ▸ Cura ▸ Port: where the server listens, taken once typed (Return, or the field
/// left); one out of range is marked, and not taken.
class _AgentPort extends StatefulWidget {
  const _AgentPort({required this.settings});
  final AppSettings settings;

  @override
  State<_AgentPort> createState() => _AgentPortState();
}

class _AgentPortState extends State<_AgentPort> {
  late final _text = TextEditingController(text: '${widget.settings.curaMcpPort}');
  final _focus = FocusNode(debugLabel: 'MCP port');
  bool _bad = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _take();
    });
  }

  @override
  void dispose() {
    // Typed and gone with the keyboard still in it (another page chosen in the sidebar, which
    // takes no focus): taken after the frame, a change told while the tree is being taken down
    // reaching widgets that can't rebuild then.
    if (_port case final port? when port != widget.settings.curaMcpPort) {
      final settings = widget.settings;
      WidgetsBinding.instance.addPostFrameCallback((_) => settings.curaMcpPort = port);
    }
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The port typed, where it may be one.
  int? get _port {
    final port = int.tryParse(_text.text.trim()), ports = AppSettings.curaMcpPorts;
    return port != null && port >= ports.start && port <= ports.end ? port : null;
  }

  void _take() {
    final port = _port;
    setState(() => _bad = port == null);
    if (port != null) widget.settings.curaMcpPort = port;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 96,
        child: AppTextField(
          controller: _text,
          label: '',
          focusNode: _focus,
          bad: _bad,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
          onChanged: (_) {
            if (_bad) setState(() => _bad = _port == null);
          },
          onSubmitted: (_) => _take(),
        ),
      );
}

/// Settings ▸ Cura ▸ Answer in: the language the user writes in, Curator's, or one of the app's
/// languages, each by its own name.
class _CuraLanguage extends StatelessWidget {
  const _CuraLanguage({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => SettingsDropdown<String>(
        value: settings.curaLanguage,
        onChanged: (v) => settings.curaLanguage = v,
        items: [
          DropdownMenuItem(value: '', child: Text('Prompt’s language'.tr)),
          DropdownMenuItem(value: 'app', child: Text('Curator’s language'.tr)),
          for (final l in AppLanguage.values)
            if (l != AppLanguage.system) DropdownMenuItem(value: l.tag, child: Text(l.label)),
        ],
      );
}

/// Settings ▸ Cura ▸ About you and Instructions: Add… or Edit…, a dialog titled [title] (as it
/// reads) to write [text] in, what is saved given to [onSaved].
class _CuraText extends StatelessWidget {
  const _CuraText({required this.text, required this.title, required this.onSaved});
  final String text, title;
  final ValueChanged<String> onSaved;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        style: _rowButtonStyle,
        onPressed: () async {
          final written = await showAppDialog<String>(context: context, builder: (_) => _CuraTextDialog(title: title, text: text));
          if (written != null) onSaved(written);
        },
        child: Text(text.isEmpty ? 'Add…'.tr : 'Edit…'.tr),
      );
}

/// Text of Cura's as the user writes it, titled [title], at most [most] UTF-16 units, in [lines]
/// lines, a line where [oneLine] (a line break typed or pasted a space, and the line measured as
/// memory keeps it: trimmed): Save gives it, Cancel
/// nothing; with [needed], Save only while there is some (a note: Delete takes one out).
class _CuraTextDialog extends StatefulWidget {
  const _CuraTextDialog(
      {required this.title, required this.text, this.most = CuraSession.instructionsChars, this.lines = 8, this.oneLine = false, this.needed = false});
  final String title, text;
  final int most, lines;
  final bool oneLine, needed;

  @override
  State<_CuraTextDialog> createState() => _CuraTextDialogState();
}

class _CuraTextDialogState extends State<_CuraTextDialog> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void initState() {
    super.initState();
    if (widget.needed) _text.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppDialog(
        title: Text(widget.title),
        // Return starts a line here (a space in a line); Save is clicked.
        confirmsOnReturn: false,
        content: SizedBox(
          width: dialogWidth(context, 440),
          // Counted as the session cuts them (UTF-16 units: an emoji is two), not as the field
          // would by itself (characters), so that nothing typed is cut off later.
          child: AppTextField(controller: _text, label: '', lines: widget.lines, autofocus: true, inputFormatters: [
            if (widget.oneLine) TextInputFormatter.withFunction((before, after) => after.copyWith(text: after.text.replaceAll(RegExp('[\r\n\u2028\u2029]'), ' '))),
            // A note measured as memory keeps it (trimmed: a line pasted with its line break fits).
            TextInputFormatter.withFunction((before, after) => (widget.oneLine ? CuraNotes.flat(after.text) : after.text).length <= widget.most ? after : before),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
          FilledButton(onPressed: widget.needed && _text.text.trim().isEmpty ? null : () => Navigator.pop(context, _text.text), child: Text('Save'.tr)),
        ],
      );
}

/// Settings ▸ Cura ▸ Commands: the user's own, each `/name` over its prompt's first line, with a
/// menu (Edit…, Delete).
class _CuraCommandsPage extends StatelessWidget {
  const _CuraCommandsPage({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final commands = settings.curaCommands;
    if (commands.isEmpty) return _Page(groups: const [], empty: 'No commands yet.');
    return _Page(groups: [
      (null, [
        for (final c in commands)
          _SettingRow(
            key: ValueKey(c.name),
            title: '/${c.name}',
            named: true, // the user's own
            help: c.text.split('\n').first,
            dense: true,
            control: AppPopupMenuButton<VoidCallback>(
              tooltip: 'More'.tr,
              iconSize: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 150),
              icon: Icon(AppIcon.more.of(context), color: context.colors.textMuted),
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                menuItem(context, value: () => _editCommand(context, settings, c), child: Text('Edit…'.tr)),
                menuItem(context, value: () => settings.curaCommands = [for (final o in settings.curaCommands) if (o.name != c.name) o], child: Text('Delete'.tr)),
              ],
            ),
          ),
      ]),
    ]);
  }
}

/// A command of the user's written in a dialog: [command] changed (in its place), or a new one
/// after the others where it is null.
Future<void> _editCommand(BuildContext context, AppSettings settings, CuraCommand? command) async {
  final written = await showAppDialog<CuraCommand>(
      context: context, builder: (_) => _CuraCommandDialog(command: command, taken: {for (final c in settings.curaCommands) if (c.name != command?.name) c.name}));
  if (written == null) return;
  final all = settings.curaCommands;
  settings.curaCommands = command == null ? [...all, written] : [for (final c in all) c.name == command.name ? written : c];
}

/// Settings ▸ Cura ▸ Commands' New Command.
class _NewCommand extends StatelessWidget {
  const _NewCommand({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => _HeaderIcon(tooltip: 'New Command'.tr, icon: AppIcon.add, onPressed: () => _editCommand(context, settings, null));
}

/// A command written: its name (lower case letters, digits and hyphens, a leading / dropped, one
/// not [taken] nor kept for Curator's own) and its prompt; Save gives it once both read.
class _CuraCommandDialog extends StatefulWidget {
  const _CuraCommandDialog({required this.command, required this.taken});
  final CuraCommand? command;
  final Set<String> taken;

  @override
  State<_CuraCommandDialog> createState() => _CuraCommandDialogState();
}

class _CuraCommandDialogState extends State<_CuraCommandDialog> {
  late final _name = TextEditingController(text: widget.command?.name ?? ''), _text = TextEditingController(text: widget.command?.text ?? '');

  @override
  void initState() {
    super.initState();
    _name.addListener(_changed);
    _text.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text;
    final taken = name.isNotEmpty && (widget.taken.contains(name) || CuraCommands.reserved.contains(name));
    final ok = CuraCommands.valid(name) && !taken && _text.text.trim().isNotEmpty;
    return AppDialog(
      title: Text(widget.command == null ? 'New Command'.tr : 'Edit Command'.tr),
      // Return starts a line in the prompt; Save is clicked.
      confirmsOnReturn: false,
      content: SizedBox(
        width: dialogWidth(context, 440),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AppTextField(
            controller: _name,
            label: 'Name',
            autofocus: widget.command == null,
            bad: taken,
            helper: taken ? 'Taken' : null,
            textStyle: monospace,
            inputFormatters: [TextInputFormatter.withFunction(CuraCommands.naming)],
          ),
          const SizedBox(height: 14),
          AppTextField(
            controller: _text,
            label: 'Prompt',
            lines: 6,
            autofocus: widget.command != null,
            helper: '{input}: what is typed after the name.',
            // Counted as the session cuts them (UTF-16 units).
            inputFormatters: [TextInputFormatter.withFunction((before, after) => after.text.length <= CuraCommands.textChars ? after : before)],
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
        FilledButton(onPressed: ok ? () => Navigator.pop(context, (name: name, text: _text.text.trim())) : null, child: Text('Save'.tr)),
      ],
    );
  }
}

/// Settings ▸ Cura ▸ Memory: the switch, then each note with a menu (Edit…, Delete) and a switch
/// of its own, those Cura kept marked so.
class _CuraMemoryPage extends StatelessWidget {
  const _CuraMemoryPage({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final notes = settings.curaMemory;
    return _Page(groups: [
      (null, [
        _SettingRow(
          title: 'Memory',
          help: 'Given to Cura in every conversation.',
          control: AppSwitch(value: settings.curaMemoryOn, onChanged: (v) => settings.curaMemoryOn = v),
        ),
      ]),
      if (notes.isNotEmpty)
        (null, [
          for (final n in notes)
            _SettingRow(
              key: ValueKey(n.id),
              title: n.text,
              named: true, // the user's words, or Cura's
              note: n.byCura ? 'Cura' : null,
              help: null,
              dense: true,
              control: Row(mainAxisSize: MainAxisSize.min, children: [
                AppPopupMenuButton<VoidCallback>(
                  tooltip: 'More'.tr,
                  iconSize: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 150),
                  icon: Icon(AppIcon.more.of(context), color: context.colors.textMuted),
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    menuItem(context, value: () => _editNote(context, settings, n), child: Text('Edit…'.tr)),
                    menuItem(context, value: () => settings.keepCuraNote(n.id, null), child: Text('Delete'.tr)),
                  ],
                ),
                const SizedBox(width: 6),
                AppSwitch(value: n.on, onChanged: (v) => settings.setCuraNoteOn(n.id, v)),
              ]),
            ),
        ]),
    ]);
  }
}

/// A note of Cura's memory written in a dialog: [note] changed, or a new one where it is null. A
/// run goes on in the background, its memory tool too: a note Cura took out meanwhile is kept again
/// as a new one; memory it filled is said, so that nothing typed goes without a word.
Future<void> _editNote(BuildContext context, AppSettings settings, CuraNote? note) async {
  final written = await showAppDialog<String>(
      context: context, builder: (_) => _CuraTextDialog(title: 'Note'.tr, text: note?.text ?? '', most: CuraMemory.chars, lines: 3, oneLine: true, needed: true));
  if (written == null || written.trim().isEmpty) return;
  var refused = settings.keepCuraNote(note?.id, written);
  if (refused != null && note != null) refused = settings.keepCuraNote(null, written);
  if (refused != null && context.mounted) await showNotice(context, 'Couldn’t Keep the Note'.tr, 'Memory is full.'.tr);
}

/// Settings ▸ Cura ▸ Memory's Add Note, while there is room for one.
class _AddNote extends StatelessWidget {
  const _AddNote({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => settings.curaMemory.length >= CuraMemory.most
      ? const SizedBox.shrink()
      : _HeaderIcon(tooltip: 'Add Note'.tr, icon: AppIcon.add, onPressed: () => _editNote(context, settings, null));
}

/// Settings ▸ Cura ▸ Memory's Forget All…, while there are notes: every note gone, once asked.
class _ForgetNotes extends StatelessWidget {
  const _ForgetNotes({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => settings.curaMemory.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(right: 8),
          child: OutlinedButton(
            style: _pageButtonStyle(context),
            onPressed: () async {
              final forget = await showAppDialog<bool>(
                context: context,
                builder: (context) => AppDialog(
                  title: Text('Forget All Notes?'.tr),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
                    FilledButton(onPressed: () => Navigator.pop(context, true), child: Text('Forget All'.tr)),
                  ],
                  confirmsOnReturn: false,
                ),
              );
              if (forget == true) settings.forgetCuraMemory();
            },
            child: Text('Forget All…'.tr),
          ),
        );
}

/// What Attacca wrote for Curator ([AttaccaCache]): how much, and Clear, which leaves what a
/// project open still plays (off while a DAW is writing one).
class _AttaccaCache extends StatefulWidget {
  const _AttaccaCache();

  @override
  State<_AttaccaCache> createState() => _AttaccaCacheState();
}

class _AttaccaCacheState extends State<_AttaccaCache> {
  int? _bytes;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    final bytes = await AttaccaCache.size();
    if (mounted) setState(() => _bytes = bytes);
  }

  Future<void> _clear() async {
    setState(() => _busy = true);
    await AttaccaCache.clear(keep: AudioTrack.filesInUse);
    await _measure();
    if (mounted) setState(() => _busy = false);
  }

  static String _size(int n) => n < 1 << 20
      ? '${(n / (1 << 10)).ceil()} KB'
      : n < 1 << 30
          ? '${(n / (1 << 20)).toStringAsFixed(1)} MB'
          : '${(n / (1 << 30)).toStringAsFixed(2)} GB';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: DawLink.shared,
        builder: (context, _) => Row(mainAxisSize: MainAxisSize.min, children: [
          if (_bytes case final bytes?) Text(_size(bytes), style: TextStyle(fontSize: 12, color: context.colors.textMuted)),
          const SizedBox(width: 10),
          OutlinedButton(
            style: _rowButtonStyle,
            onPressed: _busy || (_bytes ?? 0) == 0 || DawLink.shared.busy ? null : _clear,
            child: Text('Clear'.tr),
          ),
        ]),
      );
}

/// Attacca's VST3s (and on macOS its Audio Unit) installed for DAWs ([AttaccaPlugIns]): the DAWs
/// connected now, then Install (Update when an older version is there, Reinstall when the one
/// this Curator bundles, [attaccaVersion]: a Curator update needn't bring a new Attacca;
/// Downgrade, asked first, when a newer Curator's is there). Shown anew as it changes, an
/// update Curator made by itself too ([AttaccaPlugIns.changes]).
class _AttaccaPlugIns extends StatefulWidget {
  const _AttaccaPlugIns();

  @override
  State<_AttaccaPlugIns> createState() => _AttaccaPlugInsState();
}

class _AttaccaPlugInsState extends State<_AttaccaPlugIns> {
  bool _busy = false;
  String? _problem;

  /// What is installed, read again only as it changes (never at each word from a DAW, which
  /// builds the row again): its version as it says it, and as compared.
  String? _installed;
  int? _version;

  void _read() {
    _installed = AttaccaPlugIns.installed();
    _version = AttaccaPlugIns.installedVersion();
  }

  void _changed() => setState(_read);

  @override
  void initState() {
    super.initState();
    _read();
    AttaccaPlugIns.changes.addListener(_changed);
  }

  @override
  void dispose() {
    AttaccaPlugIns.changes.removeListener(_changed);
    super.dispose();
  }

  /// The one this Curator bundles put in place of what is there: a newer one only once the
  /// user said so ([confirmAttaccaDowngrade]). What is there read again first: another Curator
  /// may have changed it ([AttaccaPlugIns.changes] tells only of this one's).
  Future<void> _install() async {
    setState(_read);
    if ((_version ?? 0) > attaccaVersion && !await confirmAttaccaDowngrade(context, _installed ?? '')) return;
    if (!mounted) return;
    await _change(() async {
      final bytes = await AttaccaPlugIns.bundle();
      if (bytes == null) throw StateError('This build of Curator has no Attacca.'.tr);
      await AttaccaPlugIns.install(bytes);
    });
  }

  /// Both bundles removed from where DAWs look (docs/daw-link.md says what a DAW keeps).
  Future<void> _uninstall() => _change(AttaccaPlugIns.uninstall);

  Future<void> _change(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await job();
    } catch (e) {
      _problem = switch (e) {
        StateError(:final message) => message,
        AttaccaInUse() => 'Quit your DAW first.'.tr,
        _ => describeError(e),
      };
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 12, color: context.colors.textMuted);
    return ListenableBuilder(
      listenable: DawLink.shared,
      builder: (context, _) {
        final hosts = {for (final s in DawLink.shared.sessions) if (s.host.isNotEmpty) s.host};
        final installed = _installed;
        return Row(mainAxisSize: MainAxisSize.min, children: [
          if (_problem != null)
            Flexible(child: Text(_problem!, style: muted.copyWith(color: Theme.of(context).colorScheme.error), overflow: TextOverflow.ellipsis, maxLines: 2))
          else if (hosts.isNotEmpty)
            Flexible(child: Text('Connected: {daws}'.fill({'daws': hosts.join(', ')}), style: muted, overflow: TextOverflow.ellipsis))
          else if (installed != null)
            Text(installed.isEmpty ? 'Installed'.tr : installed, style: muted),
          const SizedBox(width: 10),
          if (installed != null) ...[
            OutlinedButton(
              style: _rowButtonStyle,
              onPressed: _busy ? null : _uninstall,
              child: Text('Uninstall'.tr),
            ),
            const SizedBox(width: 8),
          ],
          OutlinedButton(
            style: _rowButtonStyle,
            onPressed: _busy ? null : _install,
            child: Text(installed == null
                ? 'Install'.tr
                : (_version ?? 0) > attaccaVersion
                    ? 'Downgrade…'.tr
                    : _version == attaccaVersion
                        ? 'Reinstall'.tr
                        : 'Update'.tr),
          ),
        ]);
      },
    );
  }
}

/// The model the PDF import's Read with AI asks ("model · provider", names as they are, and its
/// exam's result), or None: a click chooses one ([showPdfAiModelDialog]).
class _PdfAiModel extends StatelessWidget {
  const _PdfAiModel({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final chosen = settings.pdfAi;
    final result = chosen == null ? null : settings.pdfAiExam(settings.pdfAiModel);
    return OutlinedButton(
      style: _rowButtonStyle,
      onPressed: () => showPdfAiModelDialog(context, settings),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: Text(chosen == null ? 'None'.tr : '${chosen.model} · ${chosen.provider.name}',
              overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: context.colors.text)),
        ),
        if (result != null) ...[
          const SizedBox(width: 8),
          Text('{n}%'.fill({'n': pdfAiPercent(result)}),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: PdfAiVerdict.of(pdfAiPercent(result)).color(context))),
        ],
      ]),
    );
  }
}

/// A row of colour swatches, then the user's own (a colour wheel until there is one), which asks
/// for a colour; the chosen one is ringed.
class _AccentPicker extends StatelessWidget {
  const _AccentPicker({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final style = AppStyle.of(context);
    // Each as the style shows it: Sky's flat 晴空 colour (square, as 晴空's swatches are).
    Color swatch(AccentColor accent) {
      final c = AppColors.of(accent, Theme.of(context).brightness, style.style);
      return dark || style.isSky ? c.accent : c.accentStrong;
    }

    final shape = style.rounded ? BoxShape.circle : BoxShape.rectangle;
    Widget item(String tip, bool chosen, Color ring, Decoration fill, VoidCallback onTap) => Tip(
          message: tip,
          child: GestureDetector(
            onTap: onTap,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: AnimatedContainer(
                duration: stateDuration(motion(context, 120)),
                curve: style.curve,
                width: 24,
                height: 24,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: shape,
                  border: Border.all(color: chosen ? ring : Colors.transparent, width: 2),
                ),
                child: DecoratedBox(decoration: fill),
              ),
            ),
          ),
        );

    final custom = settings.customAccent;
    final own = custom == null ? null : AccentColor.custom(custom);
    Future<void> pick() async {
      final color = await showColorDialog(context, initial: custom ?? settings.accent.color);
      if (color != null) settings.accent = AccentColor.custom(color);
    }

    return Wrap(spacing: 6, children: [
      for (final accent in AccentColor.values)
        item(accent.label, settings.accent == accent, swatch(accent), BoxDecoration(color: swatch(accent), shape: shape),
            () => settings.accent = accent),
      item(
        'Custom…',
        settings.accent.isCustom,
        own == null ? context.colors.text : swatch(own),
        own == null
            ? BoxDecoration(
                shape: shape,
                gradient: SweepGradient(colors: [
                  for (var d = 0; d <= 360; d += 60) HSLColor.fromAHSL(1, d % 360, 0.75, 0.6).toColor(),
                ]),
              )
            : BoxDecoration(color: swatch(own), shape: shape),
        pick,
      ),
    ]);
  }
}

/// Project Settings ▸ Instruments: Color names, then the groups (the families', which stay, and
/// the user's, added, renamed and removed here), each a colour; then which group each
/// instrument is in.
class _InstrumentsPage extends StatelessWidget {
  const _InstrumentsPage(this.c);
  final _Context c;

  @override
  Widget build(BuildContext context) {
    final controller = c.controller!;
    final groups = controller.nameGroups;
    final parts = controller.laneParts;
    int members(String id) => parts.where((p) => controller.nameGroupOf(p) == id).length;
    return _Page(groups: [
      (null, [
        _SettingRow(title: 'Playback line color', help: null, control: _PlayheadColor(controller)),
        _SettingRow(
            title: 'Color names',
            help: null,
            control: AppSwitch(value: controller.colorNames, onChanged: controller.setColorNames)),
      ]),
      if (controller.colorNames) ...[
        ('Groups', [
          for (final g in groups)
            _SettingRow(
              key: ValueKey(g.id),
              title: g.name,
              named: g.family == null, // a family's name is the interface's, the user's group's their own
              note: switch (members(g.id)) { 0 => null, final n => '$n' },
              help: null,
              control: Row(mainAxisSize: MainAxisSize.min, children: [
                if (g.family == null) ...[
                  TextButton(
                    onPressed: () async {
                      final name = await showNameGroupDialog(context, rename: g.name);
                      if (name != null) controller.renameNameGroup(g.id, name);
                    },
                    child: Text('Rename…'.tr),
                  ),
                  ToolbarButton(
                    icon: AppIcon.close.of(context),
                    tooltip: 'Remove group'.tr,
                    onPressed: () => controller.removeNameGroup(g.id),
                  ),
                ] else if (controller.ownNameGroupColor(g.id))
                  IconButton(
                    icon: Icon(AppIcon.reset.of(context), size: 15),
                    tooltip: 'Reset'.tr,
                    visualDensity: VisualDensity.compact,
                    color: context.colors.textMuted,
                    onPressed: () => controller.setNameGroupColor(g.id, null),
                  ),
                const SizedBox(width: 8),
                _ColorSwatch(
                  color: g.color,
                  title: g.family == null ? g.name : g.name.tr,
                  onChanged: (color) => controller.setNameGroupColor(g.id, color),
                ),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: Icon(AppIcon.add.of(context), size: 16),
                label: Text('Add Group…'.tr),
                onPressed: () async {
                  final name = await showNameGroupDialog(context);
                  if (name != null) controller.addNameGroup(name);
                },
              ),
            ),
          ),
        ]),
        ('Instruments', [
          for (final part in parts)
            _SettingRow(
              key: ValueKey(part.id),
              title: controller.laneName(part),
              named: true,
              help: null,
              control: Row(mainAxisSize: MainAxisSize.min, children: [
                if (controller.ownNameGroup(part))
                  IconButton(
                    icon: Icon(AppIcon.reset.of(context), size: 15),
                    tooltip: 'Reset'.tr,
                    visualDensity: VisualDensity.compact,
                    color: context.colors.textMuted,
                    onPressed: () => controller.resetNameGroup(part),
                  ),
                const SizedBox(width: 6),
                SettingsDropdown<String>(
                  value: controller.nameGroupOf(part) ?? '',
                  width: 170,
                  items: [
                    for (final g in groups)
                      DropdownMenuItem(value: g.id, child: _GroupLabel(g)),
                    DropdownMenuItem(value: '', child: Text('None'.tr)),
                  ],
                  onChanged: (id) => controller.setNameGroup(part, id.isEmpty ? null : id),
                ),
              ]),
            ),
        ]),
      ],
    ]);
  }
}

/// The playback line's colour (over the score, in the video too): its own blue until one is chosen,
/// which Reset gives back.
class _PlayheadColor extends StatelessWidget {
  const _PlayheadColor(this.controller);
  final EditorController controller;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        if (controller.playheadColor != null)
          IconButton(
            icon: Icon(AppIcon.reset.of(context), size: 15),
            tooltip: 'Reset'.tr,
            visualDensity: VisualDensity.compact,
            color: context.colors.textMuted,
            onPressed: () => controller.setPlayheadColor(null),
          ),
        const SizedBox(width: 8),
        _ColorSwatch(
          color: controller.playheadColor ?? const RenderStyle().pointer,
          title: 'Playback line'.tr,
          onChanged: controller.setPlayheadColor,
        ),
      ]);
}

/// A group in a menu: its colour, then its name.
class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.group);
  final NameGroupInfo group;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
              color: group.color, shape: AppStyle.of(context).rounded ? BoxShape.circle : BoxShape.rectangle),
        ),
        const SizedBox(width: 8),
        Flexible(child: Text(group.family == null ? group.name : group.name.tr, overflow: TextOverflow.ellipsis)),
      ]);
}

/// A colour that asks for another when clicked, in a dialog titled [title] (as shown: a group's
/// name may be the user's own).
class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({required this.color, required this.title, required this.onChanged});
  final Color color;
  final String title;
  final ValueChanged<Color> onChanged;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () async {
          final chosen = await showColorDialog(context, initial: color, title: title);
          if (chosen != null) onChanged(chosen);
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: color,
              shape: AppStyle.of(context).rounded ? BoxShape.circle : BoxShape.rectangle,
              border: Border.all(color: context.colors.text.withValues(alpha: 0.15)),
            ),
          ),
        ),
      );
}

/// A staff transition time; nothing when [value] is null.
class _TransitionPicker extends StatelessWidget {
  const _TransitionPicker({required this.value, required this.onChanged});
  final double? value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final current = value;
    if (current == null) return const SizedBox.shrink();
    return _Dropdown<double>(
      value: current,
      values: {...AppSettings.transitionChoices, current}.toList()..sort(),
      label: (s) => '$s s',
      onChanged: onChanged,
    );
  }
}

/// The number the project's first bar counts as, typed; Reset, once it is set, gives the
/// score's own numbers back.
class _FirstBar extends StatelessWidget {
  const _FirstBar(this.controller);
  final EditorController controller;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        SliderValueField(
            value: controller.shownFirstBar.toDouble(),
            min: 0,
            max: EditState.maxFirstBar.toDouble(),
            format: (v) => '${v.round()}',
            onChanged: (v) => controller.setFirstBar(v.round())),
        ResetSlot(changed: controller.firstBar != null, color: context.colors.textMuted, onReset: () => controller.setFirstBar(null)),
      ]);
}

/// Beats ⟷ Notes: how closely the project's scroll follows the notes, live in the score; a
/// drag is one Undo step.
class _ScrollFollowSlider extends StatelessWidget {
  const _ScrollFollowSlider({required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = TextStyle(fontSize: 12, color: colors.textMuted);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text('Beats'.tr, style: label),
      SizedBox(
        width: 150,
        child: OverlaySemantics(
          child: Slider(
            value: controller.scrollFollow,
            divisions: 20,
            label: '${(controller.scrollFollow * 100).round()}%',
            onChangeStart: (_) => controller.beginEdit(),
            onChanged: controller.setScrollFollow,
            onChangeEnd: (_) => controller.endEdit(),
          ),
        ),
      ),
      Text('Notes'.tr, style: label),
      SliderValueField(
          value: controller.scrollFollow,
          min: 0,
          max: 1,
          scale: 100,
          width: 52,
          format: (v) => '${(v * 100).round()}%',
          onChanged: controller.setScrollFollow),
    ]);
  }
}

/// Check, then Update… (the update window: what is new, and its Download), then Show in Finder:
/// the one button the update's state calls for.
class _UpdateControl extends StatelessWidget {
  const _UpdateControl({required this.updater});
  final Updater updater;

  static String get _revealLabel => (Platform.isMacOS
          ? 'Show in Finder'
          : Platform.isWindows
              ? 'Show in Explorer'
              : 'Open Folder')
      .tr;

  @override
  Widget build(BuildContext context) {
    final check = OutlinedButton(onPressed: updater.check, child: Text('Check for Updates'.tr));
    final Widget control = switch (updater.status) {
      UpdateIdle() || UpToDate() || UpdateFailed(release: null) => check,
      UpdateChecking() => const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      UpdateAvailable(:final release) =>
        FilledButton(onPressed: () => showUpdate(context, updater, release), child: Text('Update…'.tr)),
      UpdateDownloading(:final progress) => SizedBox(
          width: 140,
          child: LinearProgressIndicator(value: progress, borderRadius: AppStyle.of(context).radius(2)),
        ),
      UpdateDownloaded(:final path) =>
        OutlinedButton(onPressed: () => revealInFileManager(path), child: Text(_revealLabel)),
      UpdateFailed(release: final release?) =>
        OutlinedButton(onPressed: () => updater.download(release), child: Text('Try Again'.tr)),
    };
    return AnimatedSwitcher(duration: motion(context, 120), child: control);
  }
}

/// Settings ▸ Download Hub ▸ LilyPond's control: Download, its progress with Cancel, then
/// Remove.
class _LilyPondControl extends StatelessWidget {
  const _LilyPondControl();

  @override
  Widget build(BuildContext context) {
    final installer = LilyPondInstaller.instance;
    final Widget control = switch (installer.stage) {
      _ when LilyPond.package == null => const SizedBox.shrink(),
      LilyPondStage.downloading => Row(key: const ValueKey('downloading'), mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            width: 120,
            child: LinearProgressIndicator(
                value: installer.total > 0 ? installer.received / installer.total : null, borderRadius: AppStyle.of(context).radius(2)),
          ),
          const SizedBox(width: 10),
          OutlinedButton(onPressed: installer.cancel, child: Text('Cancel'.tr)),
        ]),
      LilyPondStage.unpacking => const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      _ when LilyPond.bundledInstalled => OutlinedButton(onPressed: installer.remove, child: Text('Remove'.tr)),
      LilyPondStage.failed => OutlinedButton(onPressed: installer.install, child: Text('Try Again'.tr)),
      _ => FilledButton(onPressed: installer.install, child: Text('Download'.tr)),
    };
    return AnimatedSwitcher(duration: motion(context, 120), child: control);
  }
}

class _LilyPondPathControl extends StatefulWidget {
  const _LilyPondPathControl({required this.settings});
  final AppSettings settings;

  @override
  State<_LilyPondPathControl> createState() => _LilyPondPathControlState();
}

class _LilyPondPathControlState extends State<_LilyPondPathControl> {
  late final String? _detected = LilyPond.detectSystemLilyPond();

  Future<void> _browse() async {
    final file = await openFile();
    if (file != null) widget.settings.lilyPondPath = file.path;
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final detected = settings.lilyPondPath.isEmpty ? _detected : null;
    return Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
      if (detected != null)
        OutlinedButton(onPressed: () => settings.lilyPondPath = detected, child: Text('Use System'.tr)),
      if (settings.lilyPondPath.isNotEmpty)
        OutlinedButton(onPressed: () => settings.lilyPondPath = '', child: Text('Reset'.tr)),
      OutlinedButton(onPressed: _browse, child: Text('Choose…'.tr)),
    ]);
  }
}

class _LilyPondIncludesControl extends StatelessWidget {
  const _LilyPondIncludesControl({required this.settings});
  final AppSettings settings;

  Future<void> _add() async {
    final dir = await getDirectoryPath();
    if (dir != null && dir.isNotEmpty) settings.lilyPondIncludes = [...settings.lilyPondIncludes, dir];
  }

  @override
  Widget build(BuildContext context) => OutlinedButton(onPressed: _add, child: Text('Add…'.tr));
}

class _LilyPondIncludesList extends StatelessWidget {
  const _LilyPondIncludesList({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          for (final dir in settings.lilyPondIncludes)
            Row(children: [
              Expanded(
                child: Text(dir, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: colors.textMuted)),
              ),
              IconButton(
                tooltip: 'Remove'.tr,
                icon: Icon(AppIcon.close.of(context), size: 14),
                onPressed: () => settings.lilyPondIncludes = [for (final d in settings.lilyPondIncludes) if (d != dir) d],
              ),
            ]),
        ],
      ),
    );
  }
}

/// Project Settings ▸ Extensions: Curator's own, then the ones the project carries, each with
/// its switch (this project's) and its menu (Edit…, Settings…,
/// Duplicate, Export…, Remove). New and Add from File are by the page's title.
class _ExtensionsPage extends StatelessWidget {
  const _ExtensionsPage(this.c);
  final _Context c;

  @override
  Widget build(BuildContext context) {
    final controller = c.controller!;
    final all = Extensions.of(controller);
    _SettingRow row(CuratorExtension e) => _SettingRow(
          key: ValueKey(e.id),
          title: e.label,
          named: e.origin == ExtensionOrigin.thirdParty, // its maker's name for it
          note: e.version,
          help: e.summary.isEmpty ? null : e.summary,
          control: Row(mainAxisSize: MainAxisSize.min, children: [
            if (e is PackageExtension) ExtensionMenu(controller: controller, extension: e),
            const SizedBox(width: 6),
            AppSwitch(value: e.isOn(controller), onChanged: (v) => e.set(controller, v)),
          ]),
        );
    final own = [for (final e in all) if (e.origin == ExtensionOrigin.builtIn) row(e)];
    final carried = [for (final e in all) if (e.origin == ExtensionOrigin.thirdParty) row(e)];
    return _Page(groups: [
      (null, own),
      if (carried.isNotEmpty) ('In This Project', carried),
    ]);
  }
}

/// Settings ▸ Plugins: Curator's own, then the ones the user added, each with its switch (the
/// app's, for every project) and its menu (Settings…, Edit…, Duplicate, Export…, Remove). What
/// went wrong in one that is on stands in for its summary. New and Add from File are by the
/// page's title.
class _PluginsPage extends StatelessWidget {
  const _PluginsPage();

  @override
  Widget build(BuildContext context) {
    final plugins = PluginScope.of(context);
    if (plugins == null) return const _Page(groups: []);
    return ValueListenableBuilder(
      valueListenable: plugins.problems,
      builder: (context, _, _) {
        _SettingRow row(PluginPackage p) => _SettingRow(
              key: ValueKey(p.id),
              title: p.name,
              named: !plugins.isOwn(p.id), // its maker's name for it
              note: p.version,
              help: (plugins.isOn(p.id) ? plugins.problemOf(p.id)?.message : null) ?? (p.summary.isEmpty ? null : p.summary),
              control: Row(mainAxisSize: MainAxisSize.min, children: [
                PluginMenu(plugins: plugins, package: p),
                const SizedBox(width: 6),
                _PluginSwitch(p.id),
              ]),
            );
        final own = [for (final p in plugins.packages) if (plugins.isOwn(p.id)) row(p)];
        final added = [for (final p in plugins.packages) if (!plugins.isOwn(p.id)) row(p)];
        return _Page(groups: [
          if (own.isNotEmpty) (null, own),
          if (added.isNotEmpty) ('Added', added),
        ]);
      },
    );
  }
}

/// A plugin's switch: on, it runs from now and each time the app starts.
class _PluginSwitch extends StatelessWidget {
  const _PluginSwitch(this.id);
  final String id;

  @override
  Widget build(BuildContext context) {
    final plugins = PluginScope.of(context);
    return AppSwitch(value: plugins?.isOn(id) ?? false, onChanged: plugins == null ? null : (v) => plugins.turn(id, v));
  }
}

/// An address that opens in the browser, shown as a person reads it ([_address]).
class _Link extends StatelessWidget {
  const _Link(this.url);
  final String url;

  @override
  Widget build(BuildContext context) => Tip(
        message: 'Open in the browser'.tr,
        child: TextButton(onPressed: () => openInBrowser(url), child: Text(_address(url), style: const TextStyle(fontSize: 13))),
      );
}

/// The accent as text on the page: its strong shade in the light.
Color _linkColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? context.colors.accent : context.colors.accentStrong;

/// A read-only value, selectable so it can be copied.
class _Value extends StatelessWidget {
  const _Value(this.text);
  final String text;

  @override
  Widget build(BuildContext context) =>
      SelectableText(text, style: TextStyle(fontSize: 13, color: context.colors.textMuted));
}

/// Copies [aboutText]; a check for a moment after.
class _CopyButton extends StatefulWidget {
  const _CopyButton({this.text});

  /// What it copies, as it is now; null: About's version text.
  final String Function()? text;

  /// How wide (and tall) it is.
  static const size = 32.0;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) => Tip(
        message: 'Copy'.tr,
        child: IconButton(
          iconSize: 16,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: _CopyButton.size, height: _CopyButton.size),
          color: context.colors.textMuted,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: widget.text?.call() ?? aboutText));
            if (!mounted) return;
            setState(() => _copied = true);
            await Future<void>.delayed(const Duration(milliseconds: 1500));
            if (mounted) setState(() => _copied = false);
          },
          icon: Icon(_copied ? AppIcon.check.of(context) : AppIcon.copy.of(context)),
        ),
      );
}

/// The app icon at the top of About. A click toggles the mascot in its place, everywhere the
/// app icon shows ([AppSettings.mascotIcon]).
class _AboutIcon extends StatelessWidget {
  const _AboutIcon(this.settings);
  final AppSettings settings;

  /// How wide (and tall) it is; the timeline behind it ([AboutTimeline]) takes its rows from this.
  static const size = 72.0;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => settings.mascotIcon = !settings.mascotIcon,
        child: AppLogo(settings: settings, size: size),
      );
}

/// Settings ▸ About, laid out as a score's title page: the icon over the name and the version,
/// in the middle, the icon on its timeline from side to side of the page, playing
/// ([AboutTimeline]); the updates as a card whose badge says where they stand, with whether they are
/// asked for at launch and on which channel; Website, Changelog,
/// Source code and Licenses as four tiles; Verovio and the system at the foot (with the
/// mascot's credit while it shows).
class _AboutPage extends StatelessWidget {
  const _AboutPage(this.c);
  final _Context c;

  /// The update badge's size; the card's titles start past it.
  static const badge = 32.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final muted = TextStyle(fontSize: 12, color: colors.textMuted);
    final status = c.updater.status;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: IntrinsicHeight(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AboutTimeline(seed: appBuild, iconSize: _AboutIcon.size, height: 104, child: _AboutIcon(c.settings)),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(
                      'Curator',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, height: 1.15, letterSpacing: -0.3, color: colors.text),
                    ),
                    Row(mainAxisAlignment: MainAxisAlignment.center, spacing: 6, children: [
                      // As wide as Copy, so the version sits under the name's middle.
                      const SizedBox(width: _CopyButton.size),
                      SelectableText('Version {version}'.fill({'version': appReleaseBuild}), style: TextStyle(fontSize: 13, color: colors.textMuted)),
                      if (appCommit.isNotEmpty) _Pill(appCommit, mono: true),
                      const _CopyButton(),
                    ]),
                    const SizedBox(height: 6),
                    _AboutGroup(indent: 14 + badge + 12, rows: [
                      _SettingRow(
                        leading: _UpdateBadge(status),
                        title: 'Updates',
                        help: updateHelp(status),
                        control: _UpdateControl(updater: c.updater),
                      ),
                      _SettingRow(leading: const SizedBox(width: badge), title: 'Check at launch', help: null, control: _launchSwitch(c), dense: true),
                      _SettingRow(leading: const SizedBox(width: badge), title: 'Update channel', help: null, control: _channelControl(c), dense: true),
                    ]),
                    const SizedBox(height: 10),
                    Row(spacing: 10, children: [
                      Expanded(child: _LinkTile(AppIcon.website, 'Website'.tr, url: websiteUrl)),
                      Expanded(child: _LinkTile(AppIcon.changelog, 'Changelog'.tr, url: changelogUrl)),
                      Expanded(child: _LinkTile(AppIcon.code, 'Source code'.tr, url: repositoryUrl)),
                      Expanded(child: _LinkTile(AppIcon.license, 'Licenses'.tr, onTap: () => showLicensesDialog(context, groupColor: _groupColor))),
                    ]),
                    const Spacer(),
                    const SizedBox(height: 4),
                    // The mascot's credit, only while it shows.
                    ListenableBuilder(
                      listenable: c.settings,
                      builder: (context, _) => AnimatedSwitcher(
                        duration: motion(context, 250),
                        switchInCurve: AppStyle.of(context).enterCurve,
                        switchOutCurve: AppStyle.of(context).exitCurve,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SizeTransition(sizeFactor: animation, alignment: Alignment.bottomCenter, child: child),
                        ),
                        child: c.settings.mascotIcon
                            ? Container(
                                key: const ValueKey(true),
                                width: double.infinity,
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Text('Created using EmoteLab'.tr, textAlign: TextAlign.center, style: muted),
                              )
                            : const SizedBox(key: ValueKey(false), width: double.infinity),
                      ),
                    ),
                    SelectableText('Verovio $verovioVersion  ·  $_systemText', textAlign: TextAlign.center, style: muted),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A group of About's rows on Settings' group fill, a line between each from [indent].
class _AboutGroup extends StatelessWidget {
  const _AboutGroup({required this.rows, this.indent = 14});
  final List<Widget> rows;
  final double indent;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: _groupDecoration(context),
        child: Column(children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0)
              Divider(height: 1, indent: _groupIndent(context, indent), endIndent: _groupIndent(context, 14), color: _groupLine(context)),
            row,
          ],
        ]),
      );
}

/// About's update badge: what the updates are doing, in the accent once there is news, in red
/// when they failed.
class _UpdateBadge extends StatelessWidget {
  const _UpdateBadge(this.status);
  final UpdateStatus status;

  @override
  Widget build(BuildContext context) {
    final style = AppStyle.of(context);
    final news = _linkColor(context);
    final (icon, color) = switch (status) {
      UpdateIdle() || UpdateChecking() => (AppIcon.update, context.colors.textMuted),
      UpToDate() => (AppIcon.check, news),
      UpdateAvailable() || UpdateDownloading() => (AppIcon.downloads, news),
      UpdateDownloaded() => (AppIcon.done, news),
      UpdateFailed() => (AppIcon.warning, Theme.of(context).colorScheme.error),
    };
    return AnimatedContainer(
      duration: stateDuration(motion(context, 120)),
      curve: style.curve,
      width: _AboutPage.badge,
      height: _AboutPage.badge,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: style.radius(8)),
      child: AnimatedSwitcher(
        duration: motion(context, 120),
        child: Icon(icon.of(context), key: ValueKey(icon), size: 18, color: color),
      ),
    );
  }
}

/// One of About's tiles: an icon over its name, shaded under the pointer, ringed when focused
/// (Return or Space opens it too). With [url], it opens that in the browser, its address the
/// tooltip and an arrow out in its corner; without, it calls [onTap].
class _LinkTile extends StatefulWidget {
  const _LinkTile(this.icon, this.label, {this.url, this.onTap});
  final AppIcon icon;
  final String label;
  final String? url;
  final VoidCallback? onTap;

  @override
  State<_LinkTile> createState() => _LinkTileState();
}

class _LinkTileState extends State<_LinkTile> {
  bool _hover = false, _focus = false;

  void _open() {
    if (widget.url case final url?) {
      openInBrowser(url);
    } else {
      widget.onTap?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = AppStyle.of(context);
    final k = SkyColors.maybeOf(context);
    final fill = _groupColor(context);
    final shade = k?.layerHover ?? colors.line.withValues(alpha: 0.45);
    final url = widget.url;
    final tile = FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: (on) => setState(() => _hover = on),
      onShowFocusHighlight: (on) => setState(() => _focus = on),
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _open())},
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _open,
        child: AnimatedContainer(
          duration: stateDuration(motion(context, 120)),
          curve: style.curve,
          height: 64,
          decoration: BoxDecoration(
            color: _hover ? Color.alphaBlend(shade, fill) : fill,
            borderRadius: style.radius(10),
            // Sky: framed in ink, as 晴空's tiles are.
            border: Border.all(
                color: _focus ? k?.focus ?? colors.accent : k?.borderStrong ?? Colors.transparent, width: _focus || k == null ? 2 : 1),
          ),
          child: Stack(children: [
            Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(widget.icon.of(context), size: 20, color: _linkColor(context)),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: colors.text),
                  ),
                ),
              ]),
            ),
            if (url != null)
              Positioned(top: 6, right: 6, child: Icon(AppIcon.popOut.of(context), size: 12, color: colors.textMuted)),
          ]),
        ),
      ),
    );
    return Semantics(
      link: url != null,
      button: url == null,
      child: url == null ? tile : Tip(message: _address(url), child: tile),
    );
  }
}

/// [url] as a person reads it: without its scheme, `#` part or last slash.
String _address(String url) => url.replaceFirst('https://', '').split('#').first.replaceFirst(RegExp(r'/$'), '');

/// Settings ▸ About ▸ Licenses, found by the search.
class _LicensesButton extends StatelessWidget {
  const _LicensesButton();

  @override
  Widget build(BuildContext context) =>
      OutlinedButton(onPressed: () => showLicensesDialog(context, groupColor: _groupColor), child: Text('Show Licenses'.tr));
}

/// A small rounded label: the build, the commit.
class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.mono = false});
  final String text;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      // A tag: a pill, or in Sky a square framed in a rule (晴空 has no round ends).
      decoration: switch (SkyColors.maybeOf(context)) {
        final k? => BoxDecoration(border: Border.all(color: k.borderSubtle)),
        null => BoxDecoration(color: _groupColor(context), borderRadius: BorderRadius.circular(20)),
      },
      child: SelectableText(
        text,
        style: TextStyle(
          fontSize: 11.5,
          color: colors.textMuted,
          fontFamily: mono ? 'Menlo' : null,
          fontFamilyFallback: mono ? const ['Consolas', 'monospace'] : null,
        ),
      ),
    );
  }
}
