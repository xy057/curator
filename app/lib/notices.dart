// A tab's notices (its snack bars): what stays until the user closes it holds up none of the rest,
// and a word said again and again takes its own last one's place, never the others'.

import 'package:material_ui/material_ui.dart';

/// Where a tab's notices show (its [ScaffoldMessenger]): one that stays until the user closes it
/// ([NoticeShowing.showStanding]) shows only while no other shows or waits, stepping aside for each
/// one shown after it and coming back once they're done; one shown in place of the last of its kind
/// ([NoticeShowing.showInPlace]) takes only that one's place.
class Notices extends ScaffoldMessenger {
  const Notices({super.key, required super.child});

  @override
  ScaffoldMessengerState createState() => _NoticesState();
}

class _NoticesState extends ScaffoldMessengerState {
  /// The notices shown and not yet closed, in turn (the first showing); the kind of those shown in
  /// place of the last of theirs, and those of them a later one of their kind took the place of while
  /// they waited, closed as soon as their turn comes.
  final _open = <ScaffoldFeatureController<SnackBar, SnackBarClosedReason>>[];
  final _kinds = <ScaffoldFeatureController<SnackBar, SnackBarClosedReason>, Object>{};
  final _passed = <ScaffoldFeatureController<SnackBar, SnackBarClosedReason>>{};

  /// What stays until the user closes it, in turn, and the one of them showing.
  final _standing = <SnackBar>[];
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _stood;

  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(SnackBar snackBar, {AnimationStyle? snackBarAnimationStyle}) {
    if (_stood != null) hideCurrentSnackBar(); // it steps aside, and is back once the rest are done
    final shown = super.showSnackBar(snackBar, snackBarAnimationStyle: snackBarAnimationStyle);
    _open.add(shown);
    shown.closed.whenComplete(() {
      _open.remove(shown);
      _kinds.remove(shown);
      _passed.remove(shown);
      _next();
    });
    return shown;
  }

  @override
  void clearSnackBars() {
    // What waits is dropped, never closed: only the one showing closes.
    final showing = _stood == null ? _open.firstOrNull : null;
    _open.retainWhere((shown) => shown == showing);
    _kinds.removeWhere((shown, _) => shown != showing);
    _passed.retainWhere((shown) => shown == showing);
    super.clearSnackBars();
  }

  /// Once one closes: the next, passed over if a later one of its kind took its place, and what
  /// stands once none shows or waits.
  void _next() {
    if (!mounted || _stood != null) return;
    if (_passed.contains(_open.firstOrNull)) return removeCurrentSnackBar();
    _stand();
  }

  /// The first of [_standing] shown while nothing else shows or waits.
  void _stand() {
    if (!mounted || _stood != null || _open.isNotEmpty || _standing.isEmpty) return;
    final bar = _standing.first, shown = _stood = super.showSnackBar(bar);
    shown.closed.then((reason) {
      _stood = null;
      // Closed by the user (its close icon, swiped away, its action): gone. Stepped aside: back later.
      if (reason != SnackBarClosedReason.hide && reason != SnackBarClosedReason.remove) _standing.remove(bar);
      _next();
    });
  }

  void _showInPlace(SnackBar bar, Object kind) {
    _passed.addAll([for (final shown in _open) if (_kinds[shown] == kind) shown]);
    if (_stood == null && _passed.contains(_open.firstOrNull)) removeCurrentSnackBar();
    _kinds[showSnackBar(bar)] = kind;
  }
}

extension NoticeShowing on ScaffoldMessengerState {
  /// [bar] until the user closes it, holding up no other notice ([Notices]); where notices aren't a
  /// tab's, as any is.
  void showStanding(SnackBar bar) {
    if (this case final _NoticesState notices) {
      notices
        .._standing.add(bar)
        .._stand();
    } else {
      showSnackBar(bar);
    }
  }

  /// [bar] in place of the last of its [kind] (a command's word said again and again, Next Mark's, says
  /// where it is now): that one goes if it shows, and is passed over if it waits; the others shown or
  /// waiting stay. Where notices aren't a tab's, in place of them all.
  void showInPlace(SnackBar bar, {required Object kind}) {
    if (this case final _NoticesState notices) {
      notices._showInPlace(bar, kind);
    } else {
      this
        ..clearSnackBars()
        ..showSnackBar(bar);
    }
  }
}
