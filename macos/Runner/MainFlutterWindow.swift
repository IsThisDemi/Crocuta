import Cocoa
import FlutterMacOS

/// The automated tests (lib/dev/readme_shots.dart) on a Mac where someone
/// is working. With `CROCUTA_HIDDEN_WINDOW=1`, and only in debug builds, the
/// window exists and draws but is transparent, takes no clicks and does not
/// come to the front; the app is not in the Dock, does not register the
/// global shortcuts and does not write to "Now Playing": next to the real,
/// open Crocuta, it takes nothing away from it. The app photographs itself
/// from its widget tree. `CROCUTA_WINDOW_SIZE=430x932` sets the window size.
enum CrocutaDebug {
  static let hiddenWindow: Bool = {
    #if DEBUG
      return ProcessInfo.processInfo.environment["CROCUTA_HIDDEN_WINDOW"] == "1"
    #else
      return false
    #endif
  }()

  static var windowSize: NSSize? {
    guard hiddenWindow,
      let raw = ProcessInfo.processInfo.environment["CROCUTA_WINDOW_SIZE"]
    else { return nil }
    let parts = raw.split(separator: "x").compactMap { Double($0) }
    guard parts.count == 2 else { return nil }
    return NSSize(width: parts[0], height: parts[1])
  }
}

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // The interface is always dark, and the system glass needs to know:
    // without it, NSGlassEffectView follows the Mac's appearance, and with
    // the Mac in light mode it renders its light variant under text we draw
    // white. On iOS the same is declared by UIUserInterfaceStyle in the plist.
    NSApp.appearance = NSAppearance(named: .darkAqua)

    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // macOS has no FlutterImplicitEngineDelegate hook like iOS: this is the
    // registration point. Gives the app the Control Centre "Now Playing"
    // widget and the F7/F8/F9 media keys.
    NowPlayingController.register(
      messenger: flutterViewController.engine.binaryMessenger
    )
    // The native mini player (Window ▸ Mini Player, ⌥⌘M) and the global
    // shortcuts ⌃⌥⌘: both talk to Dart through NowPlayingController.
    MiniPlayerController.register(
      messenger: flutterViewController.engine.binaryMessenger
    )
    if !CrocutaDebug.hiddenWindow { GlobalHotKeys.shared.register() }
    // The subject of the embossed covers.
    SubjectLifter.register(
      messenger: flutterViewController.engine.binaryMessenger
    )
    // The Music app library, for the Apple Music import.
    AppleMusicReader.register(
      messenger: flutterViewController.engine.binaryMessenger
    )
    // The internal assistant's speech recognition, with the Mac's
    // microphone and not the AirPods'.
    VoiceRecognizer.register(
      messenger: flutterViewController.engine.binaryMessenger
    )

    // The full-screen window and back, for the music video (see
    // AppWindow in lib/services/app_window.dart).
    let windowChannel = FlutterMethodChannel(
      name: "crocuta/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    windowChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      let full = self.styleMask.contains(.fullScreen)
      switch call.method {
      case "isFullScreen":
        result(full)
      case "setFullScreen":
        let want = call.arguments as? Bool ?? !full
        if want != full { self.toggleFullScreen(nil) }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // Platform view hosting NSGlassEffectView: it serves to check in the
    // field whether the system glass refracts the Flutter content or only
    // the window background.
    let glassRegistrar = flutterViewController.engine.registrar(
      forPlugin: "GlassPlatformView"
    )
    glassRegistrar.register(
      GlassPlatformViewFactory(messenger: glassRegistrar.messenger),
      withId: GlassPlatformViewFactory.viewType
    )
    // The system AirPlay button, for the player.
    glassRegistrar.register(
      RoutePickerViewFactory(),
      withId: RoutePickerViewFactory.viewType
    )

    // Transparent title bar and full-window content, as Apple Music does:
    // the interface reaches the top edge and the traffic lights float
    // above. The Flutter side leaves the margin so as not to end up
    // underneath (see AppTopBar / AppShell).
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    self.isMovableByWindowBackground = true

    if CrocutaDebug.hiddenWindow {
      self.alphaValue = 0
      self.ignoresMouseEvents = true
      self.hasShadow = false
      self.setFrameAutosaveName("")
      NSApp.setActivationPolicy(.accessory)
      if let size = CrocutaDebug.windowSize {
        // After launch: the size saved last time arrives after
        // awakeFromNib and would override it.
        for delay in [0.0, 0.5, 1.5] {
          DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.setContentSize(size)
          }
        }
      }
    }

    super.awakeFromNib()
  }
}
