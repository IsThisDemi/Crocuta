import AppKit
import Foundation

/// What the Mac's app and widget pass to each other: the current song, and
/// the buttons' commands.
///
/// Not an App Group as on the iPhone: the Mac app is ad-hoc signed,
/// without a profile, and macOS doesn't grant an App Group without a
/// profile. A folder outside the containers is used instead, which the app
/// can write and the widget read thanks to a sandbox exception limited to
/// it. Outside the containers on purpose: reading another app's container
/// makes macOS ask for a permission, which a widget has no way to ask for.
enum CrocutaShared {
  /// The folder, relative to home: the same one written in the sandbox
  /// exceptions of app and widget.
  static let folder = "Library/Application Support/Crocuta Widget"

  /// The real home: in the sandbox NSHomeDirectory() is the container's.
  static var realHome: URL {
    if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
      return URL(fileURLWithPath: String(cString: dir))
    }
    return FileManager.default.homeDirectoryForCurrentUser
  }

  static var directory: URL { realHome.appendingPathComponent(folder, isDirectory: true) }
  static var infoURL: URL { directory.appendingPathComponent("now_playing.json") }
  static var artworkURL: URL { directory.appendingPathComponent("now_playing.jpg") }

  struct NowPlaying: Codable, Equatable {
    var title: String
    var artist: String
    var playing: Bool
    var artworkURL: String
  }

  static func load() -> NowPlaying? {
    guard let data = try? Data(contentsOf: infoURL) else { return nil }
    return try? JSONDecoder().decode(NowPlaying.self, from: data)
  }

  static func save(_ info: NowPlaying) {
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(info) else { return }
    try? data.write(to: infoURL, options: .atomic)
  }

  static func clear() {
    try? FileManager.default.removeItem(at: infoURL)
  }

  static func artwork() -> NSImage? { NSImage(contentsOf: artworkURL) }

  static func saveArtwork(_ image: NSImage) {
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let side = 400
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
      try? data.write(to: artworkURL, options: .atomic)
    }
  }

  /// The buttons' commands, as system notifications: the widget, in the
  /// sandbox, can send them, and the app listens. On the Mac a widget's
  /// commands run in the widget, not in the app.
  static func notificationName(_ command: String) -> String {
    "crocuta.widget.\(command)"
  }

  static let commands = ["toggle", "next", "previous"]

  static func post(_ command: String) {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(notificationName(command) as CFString),
      nil, nil, true)
  }
}
