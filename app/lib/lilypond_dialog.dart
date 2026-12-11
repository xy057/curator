import 'package:material_ui/material_ui.dart';
import 'package:score_engine/score_engine.dart' show LilyPondBook, LilyPondEntry, TextFonts;

import 'app_colors.dart';
import 'dialog_kit.dart';
import 'downloader.dart';
import 'l10n/l10n.dart';
import 'lilypond.dart';
import 'ui_kit.dart';

/// Engraves [source] with LilyPond in a dialog saying so, its text in [textFont] (see
/// [LilyPond.textFontFor]), Cancel stopping it. Where LilyPond isn't
/// here yet, the dialog asks for it, from Settings ▸ Download Hub: Open Download Hub closes it and
/// calls [downloadHub], which opens there. A download under way there is waited for, and the
/// score engraved once it is in. Null when cancelled or gone to the Download Hub; throws what
/// running LilyPond threw.
Future<LilyPondRun?> engraveWithLilyPond(BuildContext context, LilySource source,
    {String textFont = TextFonts.academico, int? onlyScore, int? pickedIndex, required VoidCallback downloadHub}) async {
  final outcome = await _ask(context, source, textFont, downloadHub, onlyScore: onlyScore, pickedIndex: pickedIndex);
  if (outcome?.error case final error?) Error.throwWithStackTrace(error, outcome!.stack ?? StackTrace.current);
  return outcome?.run;
}

/// Whether LilyPond is here: true at once when it is; else it is asked for as
/// [engraveWithLilyPond] asks, true once a download under way is in.
Future<bool> ensureLilyPond(BuildContext context, {required VoidCallback downloadHub}) async =>
    LilyPond.installed || ((await _ask(context, null, TextFonts.academico, downloadHub))?.ready ?? false);

Future<_Outcome?> _ask(BuildContext context, LilySource? source, String textFont, VoidCallback downloadHub,
    {int? onlyScore, int? pickedIndex}) async {
  final outcome = await showAppDialog<_Outcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) => LilyPondDialog(source: source, textFont: textFont, onlyScore: onlyScore, pickedIndex: pickedIndex));
  if (outcome?.downloadHub ?? false) downloadHub();
  return outcome;
}

/// How [LilyPondDialog] ended: LilyPond's [run], or what it threw; [ready] when LilyPond came
/// with nothing to engrave; [downloadHub] when the user went to download it there.
class _Outcome {
  const _Outcome({this.run, this.error, this.stack, this.ready = false, this.downloadHub = false});
  final LilyPondRun? run;
  final Object? error;
  final StackTrace? stack;
  final bool ready, downloadHub;
}

/// [engraveWithLilyPond]'s dialog, and [ensureLilyPond]'s ([source] null: nothing to engrave).
@visibleForTesting
class LilyPondDialog extends StatefulWidget {
  const LilyPondDialog({super.key, this.source, this.textFont = TextFonts.academico, this.onlyScore, this.pickedIndex});
  final LilySource? source;
  final String textFont;
  final int? onlyScore, pickedIndex;

  @override
  State<LilyPondDialog> createState() => _LilyPondDialogState();
}

class _LilyPondDialogState extends State<LilyPondDialog> {
  final _installer = LilyPondInstaller.instance;

  /// The engraving under way, once LilyPond is here.
  DownloadCancel? _engraving;

  @override
  void initState() {
    super.initState();
    _installer.addListener(_installed);
    if (LilyPond.installed) {
      if (widget.source == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _installed());
      } else {
        _engrave();
      }
    }
  }

  @override
  void dispose() {
    _engraving?.cancel(); // closed from outside (quitting's Discard on the editor under it)
    _installer.removeListener(_installed);
    super.dispose();
  }

  void _installed() {
    if (!mounted) return;
    if (_engraving == null && !_installer.busy && LilyPond.installed) {
      if (widget.source == null) return _close(const _Outcome(ready: true));
      _engrave();
    } else {
      setState(() {});
    }
  }

  Future<void> _engrave() async {
    final cancel = _engraving = DownloadCancel();
    if (mounted) setState(() {});
    _Outcome outcome;
    try {
      var run = await LilyPond.engrave(widget.source!,
          textFont: widget.textFont, onlyScore: widget.onlyScore, pickedIndex: widget.pickedIndex, cancel: cancel);
      if (!run.engraved && widget.onlyScore != null && !cancel.cancelled) {
        run = await LilyPond.engrave(widget.source!, textFont: widget.textFont, cancel: cancel);
      }
      outcome = _Outcome(run: run);
    } catch (e, stack) {
      outcome = _Outcome(error: e, stack: stack);
    }
    if (mounted && !cancel.cancelled) _close(outcome);
  }

  void _cancel() {
    _engraving?.cancel();
    _close();
  }

  /// Closes its own route, whatever is over it ([closeRoute]): LilyPond can come, or finish,
  /// while quitting's question is up, which stays up for its answer.
  void _close([_Outcome? outcome]) => closeRoute(ModalRoute.of(context)!, outcome);

  @override
  Widget build(BuildContext context) {
    final name = widget.source?.name, package = LilyPond.package;
    int mb(int bytes) => (bytes / 1e6).round();
    final cancel = OutlinedButton(onPressed: _cancel, child: Text('Cancel'.tr));
    Widget bar(double? value) => LinearProgressIndicator(value: value, minHeight: 4, borderRadius: AppStyle.of(context).radius(2));
    Widget body(List<Widget> children) => SizedBox(
          width: dialogWidth(context, 380),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: children),
        );
    final muted = TextStyle(color: context.colors.textMuted);
    if (_engraving != null) {
      return AppDialog(
        title: Text('Engraving “{name}”'.fill({'name': name!})),
        content: body([const SizedBox(height: 4), bar(null)]),
        actions: [cancel],
        onEscape: _cancel,
      );
    }
    final failed = _installer.stage == LilyPondStage.failed;
    return AppDialog(
      title: Text('Download LilyPond?'.tr),
      content: body(switch (_installer.stage) {
        _ when package == null => [Text('Not available for this computer.'.tr)],
        LilyPondStage.downloading => [
            bar(_installer.total == 0 ? null : _installer.received / _installer.total),
            Text('Downloading… {received} of {total} MB'.fill({'received': mb(_installer.received), 'total': mb(package.size)}),
                style: muted),
          ],
        LilyPondStage.unpacking => [bar(null), Text('Installing…'.tr, style: muted)],
        _ => [
            Text(name == null
                ? 'LilyPond scores are engraved with LilyPond ({size} MB).'.fill({'size': mb(package.size)})
                : '“{name}” is engraved with LilyPond ({size} MB).'.fill({'name': name, 'size': mb(package.size)})),
            if (failed) Text(describeLilyPondFailure(_installer.failure), style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
      }),
      actions: [
        cancel,
        if (package != null && !_installer.busy)
          FilledButton(onPressed: () => Navigator.pop(context, const _Outcome(downloadHub: true)), child: Text('Open Download Hub'.tr)),
      ],
      onEscape: _cancel,
    );
  }
}

/// What a score of a file of several is called: its `\header`'s piece, else its title, else its
/// place ("Score 2"). Names, never translated.
String lilyPondScoreName(LilyPondEntry score) => switch ((score.piece, score.title)) {
      (final piece, _) when piece.isNotEmpty => piece,
      (_, final title) when title.isNotEmpty => title,
      _ => 'Score {n}'.fill({'n': score.index + 1}),
    };

/// Which of [after], a file's scores engraved again (some), is the one at [chosen] of [before],
/// those engraved the time before: the one of its name, where that names only it before and after;
/// else the one at its place, where the file has as many as before (renamed, or edited in place),
/// or none were before; else, of several, null (only the user knows which). Where [before] is a
/// project's kept score alone (not [whole]), its file's others unknown: the one of its name, where
/// that names one; else, of several, null (the one at its place may be another, one added or
/// taken out before it: the file's scores as the project's was engraved tell, [whole]).
int? followLilyPondScore(List<LilyPondEntry> before, List<LilyPondEntry> after, int chosen, {bool whole = true}) {
  String? name(LilyPondEntry e) => e.piece.isEmpty && e.title.isEmpty ? null : lilyPondScoreName(e);
  if (before.where((e) => e.index == chosen).firstOrNull case final was? when name(was) != null) {
    final named = [for (final e in after) if (name(e) == name(was)) e.index];
    if (named.length == 1 && (!whole || before.where((e) => name(e) == name(was)).length == 1)) return named.single;
  }
  final placed = after.any((e) => e.index == chosen);
  if (after.length > 1 && (!whole || before.isNotEmpty && after.length != before.length)) return null;
  return placed ? chosen : after.first.index;
}

/// What a score of a file of several has: its parts, how many bars.
String lilyPondScoreDetail(LilyPondEntry score) {
  final parts = score.parts.join(', ');
  return switch ((parts.isEmpty, score.bars == 1)) {
    (true, true) => '1 bar'.tr,
    (true, false) => '{n} bars'.fill({'n': score.bars}),
    (false, true) => '{parts} · 1 bar'.fill({'parts': parts}),
    (false, false) => '{parts} · {n} bars'.fill({'parts': parts, 'n': score.bars}),
  };
}

/// Which of the scores LilyPond engraved of [name] ([book], several) the project is: their place
/// in the file; null when cancelled. [current]: the one marked first.
Future<int?> chooseLilyPondScore(BuildContext context, String name, LilyPondBook book, {int? current}) => showAppDialog<int>(
      context: context,
      builder: (context) {
        final colors = context.colors;
        return AppDialog(
          title: Text('Which Score?'.tr),
          content: SizedBox(
            width: dialogWidth(context, 420),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView(shrinkWrap: true, children: [
                for (final score in book.scores)
                  InkWell(
                    key: ValueKey('LilyPond score ${score.index}'),
                    autofocus: score.index == (current ?? book.scores.first.index),
                    borderRadius: AppStyle.of(context).radius(6),
                    onTap: () => Navigator.pop(context, score.index),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                        Text(lilyPondScoreName(score), style: TextStyle(color: colors.text)),
                        Text(lilyPondScoreDetail(score), style: TextStyle(fontSize: 12.5, color: colors.textMuted)),
                      ]),
                    ),
                  ),
              ]),
            ),
          ),
          actions: [OutlinedButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr))],
        );
      },
    );

/// The system's monospace font, as the app shows code: LilyPond's source, what it said.
const monospace = TextStyle(fontFamily: 'Menlo', fontFamilyFallback: ['Consolas', 'monospace']);

/// [problem] as LilyPond says it: `score.ly:12:5: syntax error…`.
String describeLilyProblem(LilyProblem problem) => switch (problem) {
      LilyProblem(:final file?, :final line?, :final column?) => '$file:$line:$column: ${problem.message}',
      LilyProblem(:final file?, line: null) => '$file: ${problem.message}', // convert-ly's
      _ => problem.message,
    };

/// The errors in what LilyPond said ([run]), as it says them: what it left out of the score.
List<String> lilyPondErrors(LilyPondRun run) => [
      for (final p in run.problems)
        if (p.error) describeLilyProblem(p),
    ];

/// LilyPond engraved nothing of [name] ([run]): its errors, or the end of what it said. With
/// [canEdit], Edit… is offered beside OK: true when it is chosen.
Future<bool> showLilyPondErrors(BuildContext context, String name, LilyPondRun run, {bool canEdit = false}) async {
  final errors = lilyPondErrors(run);
  final lines = errors.isNotEmpty ? errors : run.log.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
  final text = lines.length > 40 ? lines.sublist(lines.length - 40).join('\n') : lines.join('\n');
  return await showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: Text('LilyPond couldn’t engrave “{name}”'.fill({'name': name})),
          content: SizedBox(
            width: dialogWidth(context, 560),
            child:
                text.isEmpty ? Text('Nothing to engrave.'.tr) : SelectableText(text, style: monospace.copyWith(fontSize: 12.5, height: 1.45)),
          ),
          actions: [
            if (canEdit) OutlinedButton(onPressed: () => Navigator.pop(context, true), child: Text('Edit…'.tr)),
            FilledButton(onPressed: () => Navigator.pop(context), child: Text('OK'.tr)),
          ],
        ),
      ) ??
      false;
}
