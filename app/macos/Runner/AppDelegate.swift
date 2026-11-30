import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  /// Asks Dart whether the app may quit (MainFlutterWindow.askToQuit), set once the window's
  /// channel is there; nil before, when nothing is open to ask about.
  var askToQuit: (() -> Void)?

  /// Dart answered a quit: what it asked was answered, so the terminate that follows goes.
  var quitGranted = false

  /// Logging out, restarting or shutting down waits for Dart's answer (.terminateLater, answered
  /// by MainFlutterWindow.askToQuit): cancelled as a ⌘Q is, it would stop the logout outright,
  /// with nothing unsaved too, and the app quit after it anyway.
  var sessionEnding = false

  /// Whether the quit asked now is the system's for logging out, restarting or shutting down.
  private static var endsSession: Bool {
    guard let event = NSAppleEventManager.shared().currentAppleEvent,
      event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication,
      let reason = event.attributeDescriptor(forKeyword: kAEQuitReason)?.typeCodeValue
    else { return false }
    let ending: [OSType] = [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown]
      .map { OSType($0) }
    return ending.contains(reason)
  }

  /// Every quit (⌘Q, the close button, the Dock's Quit, logging out) is asked of Dart over the
  /// window channel, not by FlutterAppDelegate's own termination handler: that one takes a quit
  /// as granted from the moment it asks, so a second ⌘Q (or a second click on the close button)
  /// while "Save your changes?" was up quit at once, the changes lost.
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if quitGranted { return .terminateNow }
    guard let ask = askToQuit else { return super.applicationShouldTerminate(sender) }
    if AppDelegate.endsSession {
      sessionEnding = true
      ask()
      return .terminateLater
    }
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
