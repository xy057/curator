/// Whether the app asks remote models now: Settings ▸ General ▸ Hide AI features as it was at
/// launch, readable from anywhere (the web player's code too: nothing here reaches dart:io); and
/// whether Cura's own harness is offered, or the user's own agent takes its place.
library;

import 'package:score_engine/score_engine.dart' show PluginApi;

/// Remote AI shown or hidden for this run. While [hidden], nothing that asks a remote model is
/// offered: Settings has no page of it (Remote AI Provider, Cura), and an app command that asks
/// one ([leaves]) is in no menu, toolbar, shortcut or plugin's list; [AiClient] refuses every
/// request all the same.
abstract final class RemoteAi {
  /// [AppSettings.aiHidden], set once by main(); false in tests unless one sets it.
  static bool hidden = false;

  /// Settings ▸ Cura ▸ Bring your own agent, as it is now ([AppSettings.curaOwnAgent] keeps it so):
  /// Cura's own harness off (its bar, its panels in the code editors, `\` and ⌘\), the user's own
  /// agent reaching Curator over MCP in its place.
  static bool ownAgent = false;

  /// Whether Cura's own harness is offered now: AI shown, and no agent of the user's in its place.
  static bool get harness => !hidden && !ownAgent;

  /// The app's commands that are Cura's own harness: left out while the user's own agent is on.
  static const _cura = {'cura'};

  /// Whether the app's command [id] is left out now: AI hidden, and one that asks a remote
  /// model ([ApiCommand.ai]); or the user's own agent on, and one of Cura's harness. Left out,
  /// not greyed out; a key or a place on a toolbar set for it is kept for when it is back.
  static bool leaves(String id) => hides(id) || ownAgent && _cura.contains(id);

  /// Whether the app's command [id] is left out for the whole run: AI hidden, and one that asks
  /// a remote model. Not one of Cura's harness while the user's own agent is on, which may be
  /// turned off any time ([KeyCommand.holdsKeys]).
  static bool hides(String id) => hidden && (PluginApi.command(id)?.ai ?? false);
}
