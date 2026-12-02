import Cocoa
import FlutterMacOS
import SwiftUI

/// The Mac mini player, like Window ▸ Mini Player in Apple Music.
///
/// It's native, not a second Flutter window: a second Flutter engine
/// costs tens of MB and state to keep in sync, while everything needed
/// here (title, artist, cover, position, play) already arrives
/// from the `crocuta/now_playing` channel that feeds Control Center.
/// `NowPlayingController` forwards it to us too, and commands go back to
/// Dart the same way as the F7–F9 keys (`crocuta/remote_commands`): the
/// player doesn't even know the mini player exists.
///
/// The window is a *non-activating* `NSPanel`, and that's deliberate: the
/// mini player is a remote control used while working in another
/// app, and a click on "next" must neither bring Crocuta to the front nor
/// steal the keyboard from the document being written. A normal panel
/// would activate the app on every click. The price is that it receives no
/// keys until it becomes key, but there's nothing to type here.
final class MiniPlayerController: NSObject, NSWindowDelegate, NSMenuItemValidation {
  static let shared = MiniPlayerController()

  private enum Keys {
    static let alwaysOnTop = "miniPlayer.alwaysOnTop"
    static let hidesMainWindow = "miniPlayer.hidesMainWindow"
  }

  /// Name under which AppKit saves position and size in the preferences.
  private static let frameName = "CrocutaMiniPlayer"

  let model = MiniPlayerModel()

  private var panel: MiniPlayerPanel?
  private var applyTint: ((NSColor?) -> Void)?

  /// True only if we hid the main window ourselves: when closing
  /// the mini player we put back what we removed, we don't bring out a
  /// window the user had put in the Dock.
  private var hidMainWindow = false

  /// True while the mini player is Crocuta's only window because it
  /// hid the big one. AppKit doesn't count panels as windows:
  /// after the big window's orderOut it concluded "last window
  /// closed" and, with applicationShouldTerminateAfterLastWindowClosed
  /// true, quit the app just as the mini player was opening.
  var holdsAppOpen: Bool { hidMainWindow && isVisible }

  private var artworkKey = ""
  private var artworkExpiry: DispatchWorkItem?
  private var keyMonitor: Any?

  var isVisible: Bool { panel?.isVisible == true }

  /// Above all windows, even those of other apps. On by default, as in
  /// Apple Music: a mini player that disappears behind the browser is useless.
  var alwaysOnTop: Bool {
    get { UserDefaults.standard.object(forKey: Keys.alwaysOnTop) as? Bool ?? true }
    set {
      UserDefaults.standard.set(newValue, forKey: Keys.alwaysOnTop)
      applyLevel()
    }
  }

  /// Opening the mini player hides the big window, and closing it
  /// brings it back: it's the swap Apple Music does. It can be turned off to
  /// keep both.
  var hidesMainWindow: Bool {
    get {
      UserDefaults.standard.object(forKey: Keys.hidesMainWindow) as? Bool ?? true
    }
    set { UserDefaults.standard.set(newValue, forKey: Keys.hidesMainWindow) }
  }

  // MARK: - Registration

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "crocuta/mini_player",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "toggle":
        shared.toggle()
        result(nil)
      case "show":
        shared.show()
        result(nil)
      case "hide":
        shared.hide()
        result(nil)
      case "isVisible":
        result(shared.isVisible)
      case "music":
        shared.model.music = Self.musicTrack(call.arguments)
        result(nil)
      case "musicIntensity":
        shared.model.musicIntensity = (call.arguments as? Double) ?? 1
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    shared.model.perform = { action in shared.perform(action) }
    shared.installKeyMonitor()
    // The xib's menu is already loaded, but the app hasn't finished
    // launching: on the next turn NSApp.windowsMenu is surely in place.
    DispatchQueue.main.async { shared.installMenuItems() }
  }

  /// The track's music from `MiniPlayerWindow.setMusic`: three Float32List
  /// and their rate. Nil (track changed, music not ready yet)
  /// and the blob just breathes.
  private static func musicTrack(_ args: Any?) -> SpotMusicTrack? {
    guard let a = args as? [String: Any], let rate = a["rate"] as? Double else { return nil }
    func floats(_ key: String) -> [Float]? {
      guard let d = a[key] as? FlutterStandardTypedData else { return nil }
      return d.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
    guard let pulse = floats("pulse"), let snap = floats("snap"), let energy = floats("energy")
    else { return nil }
    return SpotMusicTrack(rate: rate, pulse: pulse, snap: snap, energy: energy)
  }

  // MARK: - Data from Now Playing

  /// Called by `NowPlayingController` on every `update` from Dart. Updates
  /// arrive every ~2 s (plus track and state changes):
  /// the view makes the bar slide in between on its own.
  func nowPlayingDidUpdate(_ args: [String: Any]) {
    model.apply(
      title: args["title"] as? String ?? "",
      artist: args["artist"] as? String ?? "",
      playing: args["playing"] as? Bool == true,
      position: args["position"] as? Double ?? 0,
      duration: args["duration"] as? Double ?? 0
    )
    loadArtwork(args["artworkUrl"] as? String ?? "")
  }

  func nowPlayingDidClear() {
    model.clear()
    artworkKey = ""
    artworkExpiry?.cancel()
    applyTint?(nil)
  }

  // MARK: - Show and hide

  func toggle() {
    isVisible ? hide() : show()
  }

  func show() {
    let panel = self.panel ?? makePanel()
    self.panel = panel
    applyLevel()
    model.visible = true
    // If it appears already under the pointer, no mouseEntered arrives.
    model.hovering = panel.frame.contains(NSEvent.mouseLocation)
    // orderFrontRegardless: from the global shortcut the app isn't active,
    // and orderFront alone wouldn't bring the window above other apps.
    panel.orderFrontRegardless()
    panel.invalidateShadow()

    if hidesMainWindow, let main = mainWindow, main.isVisible,
      !main.isMiniaturized
    {
      main.orderOut(nil)
      hidMainWindow = true
    }
  }

  /// Closes the mini player. If it had hidden the big window it
  /// brings it back, unless `restoreMain: false` (the caller shows it itself).
  func hide(restoreMain: Bool = true) {
    guard let panel, panel.isVisible else { return }
    panel.orderOut(nil)
    model.visible = false
    model.hovering = false
    let restore = hidMainWindow && restoreMain
    hidMainWindow = false
    if restore { showMainWindow() }
  }

  /// Back to the big app, like Apple Music's arrows button.
  func expandToMainWindow() {
    hide(restoreMain: false)
    showMainWindow()
  }

  /// Click on the Dock icon while the big window is hidden by us:
  /// we bring it back (the mini player stays). Without this, the click would do
  /// nothing, because for AppKit a window removed with orderOut is neither
  /// minimized nor closed: it simply isn't there.
  func handleReopen() -> Bool {
    guard hidMainWindow, let main = mainWindow, !main.isVisible else {
      return true
    }
    hidMainWindow = false
    showMainWindow()
    return false
  }

  private var mainWindow: NSWindow? {
    NSApp.windows.first { $0 is MainFlutterWindow }
  }

  private func showMainWindow() {
    guard let main = mainWindow else { return }
    if main.isMiniaturized { main.deminiaturize(nil) }
    main.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  private func applyLevel() {
    guard let panel else { return }
    let onTop = alwaysOnTop
    panel.level = onTop ? .floating : .normal
    // Above everything also means on every desktop and above full-screen
    // apps; otherwise, the mini player is a window like the others.
    panel.collectionBehavior =
      onTop
      ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      : [.managed, .ignoresCycle]
  }

  // MARK: - Actions from the view

  private func perform(_ action: MiniPlayerAction) {
    switch action {
    case .togglePlay: send("toggle")
    case .next: send("next")
    case .previous: send("previous")
    case .seek(let seconds): send("seek", ["position": seconds])
    case .close: hide()
    case .expand: expandToMainWindow()
    }
  }

  private func send(_ command: String, _ args: [String: Any] = [:]) {
    NowPlayingController.shared?.send(command, args)
  }

  // MARK: - Window

  private func makePanel() -> MiniPlayerPanel {
    let width = MiniPlayerLayout.defaultWidth
    let panel = MiniPlayerPanel(
      contentRect: NSRect(
        x: 0, y: 0, width: width,
        height: MiniPlayerLayout.height(forWidth: width)),
      // No title bar: no traffic lights, only glass. .resizable
      // still gives the edges for resizing, with the proportions
      // kept by windowWillResize.
      styleMask: [.borderless, .nonactivatingPanel, .resizable],
      backing: .buffered,
      defer: false
    )
    // Stock panels disappear when the app goes to the background:
    // exactly when a mini player is needed.
    panel.hidesOnDeactivate = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    // Set explicitly, even though it's the starting value: a transparent
    // window lets clicks through where the system sees none of its pixels,
    // and with the blob drawn by SwiftUI on an empty background it let
    // them all through — dragging the mini player moved the windows
    // underneath. Set by hand, the window receives the mouse everywhere.
    panel.ignoresMouseEvents = false
    // Dragging is done by WindowDragHandle, only where needed: with
    // AppKit's "background" dragging the progress bar would also
    // move the window instead of seeking in the track, because to
    // AppKit the SwiftUI view is all background.
    panel.isMovableByWindowBackground = false
    panel.isExcludedFromWindowsMenu = true
    panel.animationBehavior = .utilityWindow
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.minSize = NSSize(
      width: MiniPlayerLayout.minWidth,
      height: MiniPlayerLayout.height(forWidth: MiniPlayerLayout.minWidth))
    panel.maxSize = NSSize(
      width: MiniPlayerLayout.maxWidth,
      height: MiniPlayerLayout.height(forWidth: MiniPlayerLayout.maxWidth))
    panel.delegate = self
    panel.onCancel = { [weak self] in self?.hide() }

    let host = MiniPlayerHostingView(
      rootView: MiniPlayerView(
        model: model,
        menu: { [weak self] in self?.makeContextMenu() }
      )
    )
    host.model = model
    // The size is decided by the window (see windowWillResize), not SwiftUI:
    // with the default options the view would push its ideal size
    // into the window as constraints, and the two would fight over the frame.
    host.sizingOptions = []
    panel.contentView = makeBackground(containing: host)

    placeInitially(panel)
    panel.setFrameAutosaveName(Self.frameName)
    return panel
  }

  /// The glass under everything: NSGlassEffectView on macOS 26, the HUD
  /// material before. Large radius, and the cover inside uses the concentric
  /// one (outer radius minus margin), as Liquid Glass wants.
  private func makeBackground(containing content: NSView) -> NSView {
    // Blob: the window has no background. The shape is drawn by the view
    // (the cover's blob), the rest is transparent and the system
    // shadow follows the solid pixels, hence the blob.
    content.translatesAutoresizingMaskIntoConstraints = false
    let base = NSView()
    base.addSubview(content)
    pin(content, to: base)
    return base
  }

  /// NSGlassEffectView only promises to put contentView "inside the
  /// glass", not where or how big: the constraints keep it flush. If the
  /// view weren't yet in its hierarchy, activating them would crash
  /// the app (no common ancestor): so we fall back to autoresizing.
  private func pin(_ view: NSView, to container: NSView) {
    guard view.isDescendant(of: container) else {
      view.translatesAutoresizingMaskIntoConstraints = true
      view.frame = container.bounds
      view.autoresizingMask = [.width, .height]
      return
    }
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      view.topAnchor.constraint(equalTo: container.topAnchor),
      view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
  }

  /// Rounded-corner mask for the pre-26 material: with capInsets it
  /// stretches to any size without being redrawn.
  private static func roundedMask(radius: CGFloat) -> NSImage {
    let side = radius * 2 + 1
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) {
      rect in
      NSColor.black.setFill()
      NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
      return true
    }
    image.capInsets = NSEdgeInsets(
      top: radius, left: radius, bottom: radius, right: radius)
    image.resizingMode = .stretch
    return image
  }

  /// The saved position, if there is one and it's still on a screen; otherwise
  /// top right, where Apple Music opens its own.
  private func placeInitially(_ panel: NSPanel) {
    if panel.setFrameUsingName(Self.frameName) {
      var frame = panel.frame
      frame.size = clampedSize(width: frame.width)
      frame.origin.y += panel.frame.height - frame.height
      let onScreen = NSScreen.screens.contains {
        $0.visibleFrame.intersects(frame)
      }
      if onScreen {
        panel.setFrame(frame, display: false)
        return
      }
    }
    guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
    let size = panel.frame.size
    let visible = screen.visibleFrame
    panel.setFrameOrigin(
      NSPoint(
        x: visible.maxX - size.width - 24,
        y: visible.maxY - size.height - 24))
  }

  private func clampedSize(width: CGFloat) -> NSSize {
    let w = min(max(width, MiniPlayerLayout.minWidth), MiniPlayerLayout.maxWidth)
    return NSSize(width: w, height: MiniPlayerLayout.height(forWidth: w))
  }

  // MARK: - NSWindowDelegate

  /// The window is square (the blob fits inside): the height is
  /// derived from the width. If a horizontal edge is dragged, the
  /// height rules.
  func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
    let extra = MiniPlayerLayout.height(forWidth: 0)
    let byWidth = frameSize.width
    let byHeight = frameSize.height - extra
    let current = sender.frame.width
    let width =
      abs(byWidth - current) >= abs(byHeight - current) ? byWidth : byHeight
    return clampedSize(width: width)
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    panel?.invalidateShadow()
  }

  // MARK: - Menu

  private func installMenuItems() {
    guard
      let menu = NSApp.windowsMenu
        ?? NSApp.mainMenu?.item(withTitle: "Window")?.submenu,
      !menu.items.contains(where: { $0.action == #selector(menuToggle(_:)) })
    else { return }

    let mini = NSMenuItem(
      title: "Mini Player", action: #selector(menuToggle(_:)),
      keyEquivalent: "m")
    mini.keyEquivalentModifierMask = [.command, .option]
    mini.target = self

    let onTop = NSMenuItem(
      title: "Keep Mini Player on Top",
      action: #selector(menuToggleAlwaysOnTop(_:)), keyEquivalent: "")
    onTop.target = self

    // Right after Minimize / Zoom, before "Bring All to Front".
    let zoom = menu.items.firstIndex {
      $0.action == #selector(NSWindow.performZoom(_:))
    }
    var index = zoom.map { $0 + 1 } ?? menu.items.count
    for item in [NSMenuItem.separator(), mini, onTop] {
      menu.insertItem(item, at: index)
      index += 1
    }
  }

  /// ⌥⌘M inside the app. It's caught before it reaches windows and menus: the
  /// system Window menu may have "Minimize All" as a hidden
  /// alternative of Minimize on ⌥⌘M itself, and the Flutter view takes
  /// all ⌘ keys before the menu. This way it always works, from any
  /// Crocuta window, and only once.
  private func installKeyMonitor() {
    guard keyMonitor == nil else { return }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
      [weak self] event in
      let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        .subtracting([.capsLock, .numericPad, .function])
      guard mods == [.command, .option],
        event.charactersIgnoringModifiers?.lowercased() == "m"
      else { return event }
      self?.toggle()
      return nil
    }
  }

  private func makeContextMenu() -> NSMenu {
    let menu = NSMenu()
    func item(_ title: String, _ action: Selector) {
      let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
      i.target = self
      menu.addItem(i)
    }
    item("Show Main Window", #selector(menuExpand(_:)))
    menu.addItem(.separator())
    item("Keep on Top", #selector(menuToggleAlwaysOnTop(_:)))
    item("Hide Main Window While Open", #selector(menuToggleHidesMain(_:)))
    menu.addItem(.separator())
    item("Close Mini Player", #selector(menuClose(_:)))
    return menu
  }

  @objc private func menuToggle(_ sender: Any?) { toggle() }
  @objc private func menuExpand(_ sender: Any?) { expandToMainWindow() }
  @objc private func menuClose(_ sender: Any?) { hide() }
  @objc private func menuToggleAlwaysOnTop(_ sender: Any?) {
    alwaysOnTop.toggle()
  }
  @objc private func menuToggleHidesMain(_ sender: Any?) {
    hidesMainWindow.toggle()
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    switch menuItem.action {
    case #selector(menuToggle(_:)):
      menuItem.state = isVisible ? .on : .off
    case #selector(menuToggleAlwaysOnTop(_:)):
      menuItem.state = alwaysOnTop ? .on : .off
    case #selector(menuToggleHidesMain(_:)):
      menuItem.state = hidesMainWindow ? .on : .off
    default:
      break
    }
    return true
  }

  // MARK: - Cover

  /// The mini player downloads the cover on its own, bigger than
  /// the Control Center one: the URL coming from Dart is often the
  /// 120 px thumbnail from search results, which at 260 pt on Retina
  /// is a smear. If the large version isn't there we fall back to the
  /// next, down to the original URL.
  private func loadArtwork(_ url: String) {
    guard url != artworkKey else { return }
    artworkKey = url
    artworkExpiry?.cancel()
    guard !url.isEmpty else {
      model.setArtwork(nil)
      applyTint?(nil)
      return
    }
    // The old cover stays until the new one arrives (usually an
    // instant, and so the placeholder doesn't flash on every track), but no
    // more than a second: if the download fails, better the placeholder than
    // the previous track's cover.
    let expiry = DispatchWorkItem { [weak self] in
      self?.model.setArtwork(nil)
      self?.applyTint?(nil)
    }
    artworkExpiry = expiry
    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: expiry)
    fetchArtwork(MiniPlayerArtwork.candidates(for: url), key: url)
  }

  private func fetchArtwork(_ candidates: [URL], key: String) {
    guard let url = candidates.first else { return }
    URLSession.shared.dataTask(with: url) { [weak self] data, response, _ in
      let status = (response as? HTTPURLResponse)?.statusCode ?? 200
      let image = (200..<300).contains(status) ? data.flatMap(NSImage.init(data:)) : nil
      let prepared = image.flatMap { MiniPlayerArtwork.prepare($0, from: url) }
      DispatchQueue.main.async {
        guard let self, self.artworkKey == key else { return }
        guard let prepared else {
          self.fetchArtwork(Array(candidates.dropFirst()), key: key)
          return
        }
        self.artworkExpiry?.cancel()
        self.model.setArtwork(prepared.image)
        self.model.setPalette(seed: key, accent: prepared.accent, second: prepared.second)
        // When the blob changes, the shadow must be recomputed: AppKit derives it
        // from the window's pixels only when asked.
        for delay in [0.05, 0.5] {
          DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.panel?.invalidateShadow()
          }
        }
      }
    }.resume()
  }
}

/// The panel: it can become key (for Esc) without ever activating the app.
final class MiniPlayerPanel: NSPanel {
  var onCancel: (() -> Void)?

  /// The move is done here, on the window's events, and not in a
  /// view: the window is a blob, and once SwiftUI has taken the
  /// click it follows the mouse by itself, without the movements passing through here.
  /// So on click we look at what happens before delivering it: if the
  /// button is released right away it was a click, and goes to the view as it was; if
  /// the mouse moves, it's a window move, and the view knows
  /// nothing about it. From the progress bar, instead, we seek in the track.
  override func sendEvent(_ event: NSEvent) {
    guard event.type == .leftMouseDown, !onProgressBar(event.locationInWindow)
    else {
      super.sendEvent(event)
      return
    }
    let start = NSEvent.mouseLocation
    let origin = frame.origin
    var moving = false
    while let next = nextEvent(
      matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
      inMode: .eventTracking, dequeue: true)
    {
      if next.type == .leftMouseUp {
        if !moving {
          // It was a click: we deliver it whole, press and release.
          super.sendEvent(event)
          super.sendEvent(next)
        }
        return
      }
      let now = NSEvent.mouseLocation
      if !moving, hypot(now.x - start.x, now.y - start.y) > 3 { moving = true }
      if moving {
        setFrameOrigin(NSPoint(x: origin.x + now.x - start.x, y: origin.y + now.y - start.y))
      }
    }
  }

  /// The progress bar: centered, at the bottom of the blob (see
  /// MiniPlayerView.info).
  private func onProgressBar(_ p: NSPoint) -> Bool {
    let w = frame.width, h = frame.height
    return p.x > w * 0.24 && p.x < w * 0.76 && p.y > h * 0.07 && p.y < h * 0.2
  }

  // A borderless panel by default never becomes key.
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// The SwiftUI view inside the panel, with two touch-ups that SwiftUI
/// doesn't give on its own.
final class MiniPlayerHostingView: NSHostingView<MiniPlayerView> {
  weak var model: MiniPlayerModel?
  private var hoverArea: NSTrackingArea?

  /// The first click must already press the button: the app is usually not
  /// active when the mini player is used, and without this the first click
  /// would only "wake up" the window.
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override var mouseDownCanMoveWindow: Bool { false }

  /// Mouse hover is tracked here with .activeAlways, because it must
  /// work even when Crocuta is in the background, i.e. almost
  /// always; SwiftUI's .onHover doesn't guarantee that in a non-key
  /// window of an inactive app.
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    super.mouseEntered(with: event)
    if event.trackingArea === hoverArea { model?.hovering = true }
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    if event.trackingArea === hoverArea { model?.hovering = false }
  }
}

/// Cover ready for the mini player: bigger URLs to try,
/// black bars removed, average color for the glass.
enum MiniPlayerArtwork {
  struct Prepared {
    let image: NSImage
    let accent: NSColor
    let second: NSColor?
  }

  /// The URLs to try in order, the original last. The same two forms
  /// as `hiResArtwork` in lib/services/artwork.dart.
  static func candidates(for raw: String) -> [URL] {
    var urls: [String] = []
    let full = NSRange(raw.startIndex..., in: raw)
    // YouTube Music covers: "=w120-h120-l90-rj" -> 600 px.
    if let re = try? NSRegularExpression(pattern: "=w\\d+-h\\d+"),
      re.firstMatch(in: raw, range: full) != nil
    {
      urls.append(
        re.stringByReplacingMatches(
          in: raw, range: full, withTemplate: "=w600-h600"))
    }
    // Video thumbnails: maxresdefault is full 16:9, without bars.
    if let re = try? NSRegularExpression(
      pattern: "(/vi/[A-Za-z0-9_-]+/)(?:mq|hq|sd)?default\\.jpg"),
      re.firstMatch(in: raw, range: full) != nil
    {
      urls.append(
        re.stringByReplacingMatches(
          in: raw, range: full, withTemplate: "$1maxresdefault.jpg"))
    }
    urls.append(raw)
    var seen = Set<String>()
    return urls.filter { seen.insert($0).inserted }.compactMap(URL.init(string:))
  }

  /// Runs off the main thread (inside URLSession's completion).
  static func prepare(_ image: NSImage, from url: URL) -> Prepared? {
    guard var cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    else { return nil }
    // YouTube rejects maxresdefault with a gray 120x90 image and a 404,
    // already discarded; but hqdefault is 4:3 with the 16:9 video in the middle and two
    // black bars above and below. Filling the square they would show: we
    // keep only the central 16:9 band.
    let w = CGFloat(cg.width)
    let h = CGFloat(cg.height)
    if url.path.contains("/vi/"), abs(w / h - 4.0 / 3.0) < 0.02 {
      let band = (w * 9 / 16).rounded()
      let crop = CGRect(x: 0, y: ((h - band) / 2).rounded(), width: w, height: band)
      if let cropped = cg.cropping(to: crop) { cg = cropped }
    }
    let result = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    let palette = MacchiaColors.palette(of: cg)
    return Prepared(image: result, accent: palette.accent, second: palette.second)
  }
}
