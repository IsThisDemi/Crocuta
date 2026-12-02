import AppIntents
import Flutter
import Foundation

// MARK: - The catalogue

/// The list of things Siri can name, plus the mailbox.
///
/// It lives in `UserDefaults` and not in memory for a precise reason: App
/// Intents can run in a process that is not the app's, and can run when
/// the app is not there at all. A static variable would be empty exactly
/// in the case that matters: "play X" with the phone in a pocket, with
/// Crocuta closed since yesterday.
enum SiriCatalog {
  private static let indexKey = "crocuta.siri.index"
  private static let commandKey = "crocuta.siri.command"

  struct Song: Codable {
    let id: String
    let title: String
    let artist: String
  }

  struct Named: Codable {
    let id: String
    let name: String
  }

  struct Index: Codable {
    var songs: [Song] = []
    var artists: [Named] = []
    var playlists: [Named] = []
  }

  /// Written by Dart on every change to the library.
  static func save(_ json: String) {
    UserDefaults.standard.set(json, forKey: indexKey)
  }

  static func load() -> Index {
    guard
      let json = UserDefaults.standard.string(forKey: indexKey),
      let data = json.data(using: .utf8),
      let index = try? JSONDecoder().decode(Index.self, from: data)
    else { return Index() }
    return index
  }

  /// An intent executes nothing: it drops the command here and leaves.
  static func put(_ action: String, _ value: String? = nil) {
    var command = ["action": action]
    if let value { command["value"] = value }
    UserDefaults.standard.set(command, forKey: commandKey)
  }

  /// Reads and deletes. The "and deletes" is the important part: it is what
  /// guarantees that the same command is not executed twice when Dart
  /// picks it up both on wake-up and on the wake-up message.
  static func takeCommand() -> [String: String]? {
    guard
      let command = UserDefaults.standard.dictionary(forKey: commandKey)
        as? [String: String]
    else { return nil }
    UserDefaults.standard.removeObject(forKey: commandKey)
    return command
  }
}

/// Comparison as a person would do it: without accents, without capitals.
/// Siri transcribes "Perche'" in a thousand different ways.
private func fuzzyMatch(_ haystack: String, _ needle: String) -> Bool {
  let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
  return haystack.range(of: needle, options: options) != nil
}

// MARK: - The entities

/// A track in your library.
///
/// Siri does not accept free text in phrases: it generates a phrase for
/// each value the app declares. This entity *is* the list of values, and
/// it is the reason why "play X on Crocuta" works for your own stuff and
/// not for YouTube Music's whole catalogue.
struct CrocutaSong: AppEntity {
  let id: String
  let title: String
  let artist: String

  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Brano" }
  static var defaultQuery = CrocutaSongQuery()

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(title)", subtitle: "\(artist)")
  }
}

struct CrocutaSongQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [CrocutaSong] {
    SiriCatalog.load().songs
      .filter { identifiers.contains($0.id) }
      .map { CrocutaSong(id: $0.id, title: $0.title, artist: $0.artist) }
  }

  func entities(matching string: String) async throws -> [CrocutaSong] {
    SiriCatalog.load().songs
      .filter { fuzzyMatch($0.title, string) || fuzzyMatch($0.artist, string) }
      .map { CrocutaSong(id: $0.id, title: $0.title, artist: $0.artist) }
  }

  /// The ones Siri suggests and indexes first. The order already arrives
  /// right from Dart (favorites, then playlists, then recents), so here
  /// it is just cut.
  func suggestedEntities() async throws -> [CrocutaSong] {
    SiriCatalog.load().songs
      .prefix(50)
      .map { CrocutaSong(id: $0.id, title: $0.title, artist: $0.artist) }
  }
}

/// An artist you follow.
struct CrocutaArtist: AppEntity {
  let id: String
  let name: String

  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Artista" }
  static var defaultQuery = CrocutaArtistQuery()

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)")
  }
}

struct CrocutaArtistQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [CrocutaArtist] {
    SiriCatalog.load().artists
      .filter { identifiers.contains($0.id) }
      .map { CrocutaArtist(id: $0.id, name: $0.name) }
  }

  func entities(matching string: String) async throws -> [CrocutaArtist] {
    SiriCatalog.load().artists
      .filter { fuzzyMatch($0.name, string) }
      .map { CrocutaArtist(id: $0.id, name: $0.name) }
  }

  func suggestedEntities() async throws -> [CrocutaArtist] {
    SiriCatalog.load().artists.map { CrocutaArtist(id: $0.id, name: $0.name) }
  }
}

/// One of your playlists.
struct CrocutaPlaylist: AppEntity {
  let id: String
  let name: String

  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Playlist" }
  static var defaultQuery = CrocutaPlaylistQuery()

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)")
  }
}

struct CrocutaPlaylistQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [CrocutaPlaylist] {
    SiriCatalog.load().playlists
      .filter { identifiers.contains($0.id) }
      .map { CrocutaPlaylist(id: $0.id, name: $0.name) }
  }

  func entities(matching string: String) async throws -> [CrocutaPlaylist] {
    SiriCatalog.load().playlists
      .filter { fuzzyMatch($0.name, string) }
      .map { CrocutaPlaylist(id: $0.id, name: $0.name) }
  }

  func suggestedEntities() async throws -> [CrocutaPlaylist] {
    SiriCatalog.load().playlists.map { CrocutaPlaylist(id: $0.id, name: $0.name) }
  }
}

// MARK: - The intents

/// What every intent does: drops the command and wakes the app.
///
/// It does not touch the player, because the player is Dart and Dart may
/// not exist yet: it picks the command up as soon as it is ready.
///
/// They are all AudioPlaybackIntent, and no longer intents that open the
/// app: opening it is not possible with the phone locked or in CarPlay,
/// and Siri answered "there was a problem starting Crocuta". A playback
/// command, instead, the system executes in the app in the background,
/// starting it if needed, and the Flutter engine now starts with it (see
/// AppDelegate).
private func dispatch(_ action: String, _ value: String? = nil) {
  SiriCatalog.put(action, value)
  DispatchQueue.main.async { SiriBridge.shared.poke() }
}

struct PlaySongIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Riproduci un brano"
  static var description = IntentDescription("Riproduce un brano della tua libreria.")

  @Parameter(title: "Brano")
  var song: CrocutaSong

  func perform() async throws -> some IntentResult & ProvidesDialog {
    dispatch("song", song.id)
    return .result(dialog: "Riproduco \(song.title).")
  }
}

struct PlayArtistIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Riproduci un artista"
  static var description = IntentDescription(
    "Riproduce i brani migliori di un artista che segui, mescolati."
  )

  @Parameter(title: "Artista")
  var artist: CrocutaArtist

  func perform() async throws -> some IntentResult & ProvidesDialog {
    dispatch("artist", artist.id)
    return .result(dialog: "Ecco \(artist.name).")
  }
}

struct PlayPlaylistIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Riproduci una playlist"
  static var description = IntentDescription("Riproduce una delle tue playlist.")

  @Parameter(title: "Playlist")
  var playlist: CrocutaPlaylist

  func perform() async throws -> some IntentResult & ProvidesDialog {
    dispatch("playlist", playlist.id)
    return .result(dialog: "Riproduco \(playlist.name).")
  }
}

struct PlayFavoritesIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Riproduci i preferiti"
  static var description = IntentDescription("Riproduce i tuoi preferiti, mescolati.")

  func perform() async throws -> some IntentResult & ProvidesDialog {
    dispatch("favorites")
    return .result(dialog: "Riproduco i tuoi preferiti.")
  }
}

/// The only point where the text is free.
///
/// The spoken phrase does not carry the value (Siri does not allow that)
/// but nothing prevents Siri from *asking for it* right after. Two steps
/// instead of one, and it is the only way to reach a track you do not
/// have in your library.
struct SearchAndPlayIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Cerca e riproduci"
  static var description = IntentDescription(
    "Cerca su YouTube Music e riproduce il primo risultato."
  )

  @Parameter(title: "Cosa cercare", requestValueDialog: "Cosa vuoi ascoltare?")
  var query: String

  func perform() async throws -> some IntentResult & ProvidesDialog {
    dispatch("search", query)
    return .result(dialog: "Cerco \(query).")
  }
}

/// "Avvia la radio di X" ("Start X's radio"): the track starts and then
/// the similar ones.
struct StartRadioIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Avvia una radio"
  static var description = IntentDescription(
    "Fa partire un brano della tua libreria e poi i brani simili."
  )

  @Parameter(title: "Brano")
  var song: CrocutaSong

  func perform() async throws -> some IntentResult & ProvidesDialog {
    dispatch("radio", song.id)
    return .result(dialog: "Radio di \(song.title).")
  }
}

/// Smart playlists, by name.
enum SmartMix: String, AppEnum {
  case onRepeat, recentlyLiked, lateNight, forgotten

  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Playlist" }
  static var caseDisplayRepresentations: [SmartMix: DisplayRepresentation] = [
    .onRepeat: DisplayRepresentation(
      title: "On Repeat", synonyms: ["i piu' ascoltati", "i brani in loop"]),
    .recentlyLiked: DisplayRepresentation(
      title: "Recently Liked", synonyms: ["gli ultimi preferiti"]),
    .lateNight: DisplayRepresentation(
      title: "Late Night", synonyms: ["la musica della notte"]),
    .forgotten: DisplayRepresentation(
      title: "Forgotten Favorites", synonyms: ["i preferiti dimenticati"]),
  ]
}

struct PlaySmartMixIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Riproduci una playlist intelligente"
  static var description = IntentDescription(
    "On Repeat, Recently Liked, Late Night o Forgotten Favorites."
  )

  @Parameter(title: "Playlist")
  var mix: SmartMix

  func perform() async throws -> some IntentResult & ProvidesDialog {
    dispatch("smart", mix.rawValue)
    return .result(dialog: "Ecco la tua playlist.")
  }
}

/// "Riprendi la musica" ("Resume the music"): it restarts from where you
/// were.
struct ResumeIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Riprendi"
  static var description = IntentDescription("Riprende la musica da dove eri.")

  func perform() async throws -> some IntentResult {
    dispatch("resume")
    return .result()
  }
}

// MARK: - The phrases

/// Every phrase must contain the app's name: it is an Apple rule, not a
/// style choice. The maximum is ten shortcuts; here there are eight.
struct CrocutaShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: PlaySongIntent(),
      phrases: [
        "Riproduci \(\.$song) su \(.applicationName)",
        "Metti \(\.$song) su \(.applicationName)",
        "Ascolta \(\.$song) su \(.applicationName)",
        "Fammi sentire \(\.$song) su \(.applicationName)",
      ],
      shortTitle: "Riproduci brano",
      systemImageName: "music.note"
    )
    AppShortcut(
      intent: PlayArtistIntent(),
      phrases: [
        "Riproduci \(\.$artist) su \(.applicationName)",
        "Metti \(\.$artist) su \(.applicationName)",
        "Ascolta \(\.$artist) su \(.applicationName)",
      ],
      shortTitle: "Riproduci artista",
      systemImageName: "music.mic"
    )
    AppShortcut(
      intent: PlayPlaylistIntent(),
      phrases: [
        "Riproduci la playlist \(\.$playlist) su \(.applicationName)",
        "Metti la playlist \(\.$playlist) su \(.applicationName)",
      ],
      shortTitle: "Riproduci playlist",
      systemImageName: "music.note.list"
    )
    AppShortcut(
      intent: PlayFavoritesIntent(),
      phrases: [
        "Riproduci i preferiti su \(.applicationName)",
        "Riproduci i miei preferiti su \(.applicationName)",
        "Metti i preferiti su \(.applicationName)",
        "Metti i miei preferiti su \(.applicationName)",
        "Ascolta i miei preferiti su \(.applicationName)",
        "Riproduci la mia musica su \(.applicationName)",
        "Metti qualcosa su \(.applicationName)",
        "Fammi sentire qualcosa su \(.applicationName)",
      ],
      shortTitle: "Riproduci i preferiti",
      systemImageName: "heart.fill"
    )
    AppShortcut(
      intent: SearchAndPlayIntent(),
      phrases: [
        "Cerca su \(.applicationName)",
        "Cerca musica su \(.applicationName)",
      ],
      shortTitle: "Cerca e riproduci",
      systemImageName: "magnifyingglass"
    )
    AppShortcut(
      intent: StartRadioIntent(),
      phrases: [
        "Avvia la radio di \(\.$song) su \(.applicationName)",
        "Radio di \(\.$song) su \(.applicationName)",
      ],
      shortTitle: "Avvia una radio",
      systemImageName: "dot.radiowaves.left.and.right"
    )
    AppShortcut(
      intent: PlaySmartMixIntent(),
      phrases: [
        "Metti \(\.$mix) su \(.applicationName)",
        "Riproduci \(\.$mix) su \(.applicationName)",
      ],
      shortTitle: "Playlist intelligente",
      systemImageName: "sparkles"
    )
    AppShortcut(
      intent: ResumeIntent(),
      phrases: [
        "Riprendi la musica su \(.applicationName)",
        "Continua su \(.applicationName)",
      ],
      shortTitle: "Riprendi",
      systemImageName: "play.fill"
    )
  }
}

// MARK: - The channel

/// The native side of `lib/services/siri_service.dart`.
final class SiriBridge {
  static let shared = SiriBridge()

  private var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "crocuta/siri", binaryMessenger: messenger)
    shared.channel = channel

    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "publish":
        if let args = call.arguments as? [String: Any],
          let index = args["index"] as? String
        {
          SiriCatalog.save(index)
          // The playlists also to the "Play" widget, which lives in another
          // process and does not see the app's UserDefaults.
          if let data = index.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(SiriCatalog.Index.self, from: data)
          {
            CrocutaShared.savePlaylists(
              decoded.playlists.map { PlayTarget.Stored(id: $0.id, name: $0.name) })
          }
          // Without this, Siri does not know which tracks, artists and
          // playlists exist, and the phrases with a name in them ("Riproduci
          // Hope su Crocuta") never fire: it generates them for the values
          // the app declares.
          CrocutaShortcuts.updateAppShortcutParameters()
        }
        result(nil)
      case "takeCommand":
        result(SiriCatalog.takeCommand())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// "There is mail." Dart goes and fetches the content, so the mailbox
  /// stays the only copy of the command.
  func poke() {
    channel?.invokeMethod("poke", arguments: nil)
  }
}
