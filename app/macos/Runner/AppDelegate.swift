import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  /// Asks Dart whether the app may quit (MainFlutterWindow.askToQuit), set once the window's
  /// channel is there; nil before, when nothing is open to ask about.
  var askToQuit: (() -> Void)?

  /// Dart answered a quit: what it asked was answered, so the terminate that follows goes.
  var quitGranted = false

  /// Every quit (⌘Q, the close button, the Dock's Quit, logging out) is asked of Dart over the
  /// window channel, not by FlutterAppDelegate's own termination handler: that one takes a quit
  /// as granted from the moment it asks, so a second ⌘Q (or a second click on the close button)
  /// while "Save your changes?" was up quit at once, the changes lost.
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if quitGranted { return .terminateNow }
    guard let ask = askToQuit else { return super.applicationShouldTerminate(sender) }
    ask()
    return .terminateCancel
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
