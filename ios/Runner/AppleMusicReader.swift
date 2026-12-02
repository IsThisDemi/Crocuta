import Flutter
import MediaPlayer

/// Reads the iPhone's music library for the Apple Music import (see
/// lib/services/apple_music_library.dart).
///
/// With MediaPlayer: the system asks for permission the first time
/// (NSAppleMusicUsageDescription). With "Sync Library" on there are also
/// the songs added from Apple Music. The ids are the "persistent ids" in
/// hexadecimal, as in the Library.xml exported by Music.
enum AppleMusicReader {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "crocuta/apple_music",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "readLibrary" else {
        result(FlutterMethodNotImplemented)
        return
      }
      MPMediaLibrary.requestAuthorization { status in
        guard status == .authorized else {
          DispatchQueue.main.async {
            result(
              FlutterError(
                code: "denied",
                message: "Crocuta is not allowed to read your music library.",
                details: nil
              ))
          }
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let reply = read()
          DispatchQueue.main.async { result(reply) }
        }
      }
    }
  }

  static func hex(_ id: MPMediaEntityPersistentID) -> String {
    String(format: "%016llX", id)
  }

  static func read() -> [String: Any] {
    var songs: [[String: Any]] = []
    for item in MPMediaQuery.songs().items ?? [] {
      songs.append([
        "id": hex(item.persistentID),
        "title": item.title ?? "",
        "artist": item.artist ?? item.albumArtist ?? "",
        "album": item.albumTitle ?? "",
        "ms": Int(item.playbackDuration * 1000),
        "added": Int(item.dateAdded.timeIntervalSince1970 * 1000),
      ])
    }
    var playlists: [[String: Any]] = []
    for case let p as MPMediaPlaylist in MPMediaQuery.playlists().collections ?? [] {
      // Genius playlists are made by the system, not by someone.
      if p.playlistAttributes.contains(.genius) { continue }
      let items = p.items.map { hex($0.persistentID) }
      if items.isEmpty { continue }
      playlists.append([
        "id": hex(p.persistentID),
        "name": p.name ?? "Playlist",
        "items": items,
      ])
    }
    return ["songs": songs, "playlists": playlists]
  }
}
