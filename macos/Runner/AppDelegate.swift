import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Closing the window quits the app, except when it was hidden by the
    // mini player: there the app is alive, just smaller.
    return !MiniPlayerController.shared.holdsAppOpen
  }

  // Click on the Dock icon with the big window hidden by the mini
  // player: bring it back. FlutterAppDelegate doesn't implement this, so
  // no super.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    return MiniPlayerController.shared.handleReopen()
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
