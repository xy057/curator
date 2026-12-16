// The web player: what File ▸ Export to Web… puts beside a page's score (`make web-player`
// builds it). It reads the page from `score/` next to it (see WebPage) and plays it.
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../app_colors.dart';
import '../l10n/l10n.dart';
import '../web_page.dart';
import 'html_audio.dart';
import 'html_fullscreen.dart';
import 'page_audio.dart';
import 'page_loader.dart';
import 'player.dart';
import 'plugin_host.dart';

void main() {
  // The page is one screen, and its address is its own: left to itself, Flutter reads what
  // follows `#` as a screen to show (none has that name, and it stops) and writes its own there,
  // where a link may say where the page starts ("#t=83", a plugin's to read).
  ui_web.urlStrategy = null;
  // Remove the CSS boot spinner so its infinite animation stops running once Flutter mounts.
  web.document.getElementById('curator-boot')?.remove();
  runApp(const _PageApp());
}

Future<Uint8List> _fetch(String path) async {
  final response = await web.window.fetch('${WebPage.folder}/$path'.toJS).toDart;
  if (!response.ok) throw FormatException('Couldn’t load {file} ({status}).'.fill({'file': path, 'status': response.status}));
  return (await response.arrayBuffer().toDart).toDart.asUint8List();
}

class _PageApp extends StatefulWidget {
  const _PageApp();

  @override
  State<_PageApp> createState() => _PageAppState();
}

class _PageAppState extends State<_PageApp> {
  late final _fullscreen = HtmlFullscreen();
  late final Future<LoadedPage> _page = LoadedPage.load(_fetch).then((p) {
    web.document.title = p.page.title;
    return p;
  });

  @override
  void dispose() {
    _fullscreen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => AppColors.theme(
          accent: AccentColor.sky,
          brightness: b,
          style: UiStyle.refined,
          fontFamily: 'IBM Plex Sans',
          fontFamilyFallback: const ['packages/score_engine/Academico'],
        );
    return MaterialApp(
      title: 'Curator',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: FutureBuilder(
        future: _page,
        builder: (context, page) {
          final brightness = Theme.of(context).brightness;
          final colors = context.colors;
          final paper = ScorePaper.paper(brightness);
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            child: switch (page) {
              AsyncSnapshot(:final data?) => PagePlayer(
                  data,
                  key: const ValueKey('player'),
                  audioFor: (file) => file == null ? SilentAudio() : HtmlAudio('${WebPage.folder}/$file'),
                  fullscreen: _fullscreen,
                  plugins: startPagePlugins,
                ),
              AsyncSnapshot(:final error?) => Scaffold(
                  key: const ValueKey('error'),
                  backgroundColor: paper,
                  body: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.error_outline_rounded, size: 28, color: colors.textMuted),
                          const SizedBox(height: 12),
                          Text(
                            error is FormatException ? error.message : '$error',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 14, height: 1.45, color: colors.text),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              _ => Scaffold(
                  key: const ValueKey('loading'),
                  backgroundColor: paper,
                  body: Center(
                    child: SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2, color: colors.textMuted.withValues(alpha: 0.65)),
                    ),
                  ),
                ),
            },
          );
        },
      ),
    );
  }
}
