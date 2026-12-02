import AppIntents
import Foundation
import UIKit
import WidgetKit

/// What the app and the widget pass to each other: the current track, in a
/// shared container (App Group).
///
/// The container's name isn't written here once and for all: AltStore,
/// re-signing with your Apple ID, adds your team to it, and a fixed name
/// would no longer exist. The app and the widget both read it from their
/// own signing profile, where AltStore put the real one.
enum CrocutaShared {
  /// The declared name, before AltStore changes it: it applies in Xcode and
  /// in the simulator, where there is no profile.
  static let declaredGroup = "group.dev.riccardo.demuslike"

  static let groupID: String = {
    if let url = Bundle.main.url(
      forResource: "embedded", withExtension: "mobileprovision"),
      let data = try? Data(contentsOf: url),
      let group = appGroup(inProvision: data)
    {
      return group
    }
    return declaredGroup
  }()

  /// The first App Group in the profile: a plist inside a signed envelope,
  /// from which it's enough to cut out the XML part.
  static func appGroup(inProvision data: Data) -> String? {
    guard
      let start = data.range(of: Data("<?xml".utf8)),
      let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
    else { return nil }
    let xml = data.subdata(in: start.lowerBound..<end.upperBound)
    guard
      let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil)
        as? [String: Any],
      let entitlements = plist["Entitlements"] as? [String: Any],
      let groups = entitlements["com.apple.security.application-groups"] as? [String]
    else { return nil }
    return groups.first
  }

  static var container: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
  }

  static var infoURL: URL? { container?.appendingPathComponent("now_playing.json") }
  static var artworkURL: URL? { container?.appendingPathComponent("now_playing.jpg") }

  struct NowPlaying: Codable, Equatable {
    var title: String
    var artist: String
    var playing: Bool
    var artworkURL: String
  }

  static func load() -> NowPlaying? {
    guard let url = infoURL, let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(NowPlaying.self, from: data)
  }

  static func save(_ info: NowPlaying) {
    guard let url = infoURL, let data = try? JSONEncoder().encode(info) else { return }
    try? data.write(to: url, options: .atomic)
  }

  static func artwork() -> UIImage? {
    guard let url = artworkURL else { return nil }
    return UIImage(contentsOfFile: url.path)
  }

  static func saveArtwork(_ image: UIImage) {
    guard let url = artworkURL else { return }
    // Small: a widget is never bigger than this, and the system limits its
    // memory.
    let side: CGFloat = 400
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
    let scaled = renderer.image { _ in
      image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
    }
    if let data = scaled.jpegData(compressionQuality: 0.85) {
      try? data.write(to: url, options: .atomic)
    }
  }

  /// Who runs the commands in the app. It stays empty in the widget: the
  /// system runs playback commands in the app's process.
  nonisolated(unsafe) static var perform: ((String) -> Void)?

  /// Who starts something in the app (a playlist, the favorites): it goes
  /// through the Siri command inbox. Empty in the widget, like [perform].
  nonisolated(unsafe) static var command: ((String, String?) -> Void)?

  static var playlistsURL: URL? { container?.appendingPathComponent("playlists.json") }

  /// Your playlists, to pick one in the "Play" widget: the app writes them
  /// together with the Siri index.
  static func savePlaylists(_ list: [PlayTarget.Stored]) {
    guard let url = playlistsURL, let data = try? JSONEncoder().encode(list) else { return }
    try? data.write(to: url, options: .atomic)
  }

  static func loadPlaylists() -> [PlayTarget.Stored] {
    guard let url = playlistsURL, let data = try? Data(contentsOf: url) else { return [] }
    return (try? JSONDecoder().decode([PlayTarget.Stored].self, from: data)) ?? []
  }
}

/// What the "Play" widget can start: shuffled favorites, a smart
/// playlist, one of your playlists, or resume.
struct PlayTarget: AppEntity {
  /// Encoded the way Dart understands it: "favorites", "smart:onRepeat",
  /// "playlist:3", "resume".
  let id: String
  let name: String

  struct Stored: Codable {
    let id: String
    let name: String
  }

  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Music" }
  static var defaultQuery = PlayTargetQuery()

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

  static let builtIn: [PlayTarget] = [
    PlayTarget(id: "favorites", name: "Liked Songs"),
    PlayTarget(id: "smart:onRepeat", name: "On Repeat"),
    PlayTarget(id: "smart:recentlyLiked", name: "Recently Liked"),
    PlayTarget(id: "smart:lateNight", name: "Late Night"),
    PlayTarget(id: "smart:forgotten", name: "Forgotten Favorites"),
    PlayTarget(id: "resume", name: "Resume"),
  ]

  static func all() -> [PlayTarget] {
    builtIn + CrocutaShared.loadPlaylists().map { PlayTarget(id: "playlist:\($0.id)", name: $0.name) }
  }

  /// The command for Dart: action and value, like Siri's.
  var command: (String, String?) {
    let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
    return (parts[0], parts.count > 1 ? parts[1] : nil)
  }

  /// The icon: the same as the smart playlists in the app.
  var symbol: String {
    switch id {
    case "favorites": return "heart.fill"
    case "smart:onRepeat": return "repeat"
    case "smart:recentlyLiked": return "heart.circle.fill"
    case "smart:lateNight": return "moon.stars.fill"
    case "smart:forgotten": return "clock.arrow.circlepath"
    case "resume": return "play.fill"
    default: return "music.note.list"
    }
  }
}

struct PlayTargetQuery: EntityQuery {
  func entities(for identifiers: [String]) async throws -> [PlayTarget] {
    PlayTarget.all().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [PlayTarget] { PlayTarget.all() }

  func defaultResult() async -> PlayTarget? { PlayTarget.builtIn.first }
}

/// Starts what the "Play" widget picked. AudioPlaybackIntent: it runs in
/// the app, even with the phone locked or in CarPlay, without opening it.
struct PlayTargetIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Play"

  @Parameter(title: "What")
  var target: PlayTarget

  init() {}
  init(target: PlayTarget) { self.target = target }

  func perform() async throws -> some IntentResult {
    let (action, value) = target.command
    await MainActor.run { CrocutaShared.command?(action, value) }
    return .result()
  }
}

/// The widget's choice: what it starts.
struct PlayTargetConfig: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Play"
  static let description = IntentDescription("Starts your music with one tap.")

  @Parameter(title: "What")
  var target: PlayTarget?
}

/// Play/pause from the widget. AudioPlaybackIntent: the system runs it in
/// the app, which is the one playing, and not in the widget.
struct TogglePlaybackIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Play or Pause"

  func perform() async throws -> some IntentResult {
    await MainActor.run { CrocutaShared.perform?("toggle") }
    return .result()
  }
}

struct NextTrackIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Next Song"

  func perform() async throws -> some IntentResult {
    await MainActor.run { CrocutaShared.perform?("next") }
    return .result()
  }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Previous Song"

  func perform() async throws -> some IntentResult {
    await MainActor.run { CrocutaShared.perform?("previous") }
    return .result()
  }
}
