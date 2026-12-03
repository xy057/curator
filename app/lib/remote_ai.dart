/// Whether the app asks remote models now: Settings ▸ General ▸ Hide AI features as it was at
/// launch, readable from anywhere (the web player's code too: nothing here reaches dart:io).
library;

import 'package:score_engine/score_engine.dart' show PluginApi;

/// Remote AI shown or hidden for this run. While [hidden], nothing that asks a remote model is
/// offered: Settings has no page of it (Remote AI Provider, Cura), and an app command that asks
/// one ([leaves]) is in no menu, toolbar, shortcut or plugin's list; [AiClient] refuses every
/// request all the same.
abstract final class RemoteAi {
  /// [AppSettings.aiHidden], set once by main(); false in tests unless one sets it.
  static bool hidden = false;

  /// Whether the app's command [id] is left out now: AI hidden, and one that asks a remote
  /// model ([ApiCommand.ai]). Left out, not greyed out; a key or a place on a toolbar set for it
  /// is kept for when AI is shown again.
  static bool leaves(String id) => hidden && (PluginApi.command(id)?.ai ?? false);
}
