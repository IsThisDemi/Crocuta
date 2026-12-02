import 'artist_names.dart';

/// A single playable track (a YouTube video used as an audio source).
class Track {
  final String id;
  final String title;
  final String author;
  final Duration? duration;
  final String thumbnailUrl;
  final bool isLive;

  /// YouTube Music browseId of the artist (for artist-page navigation).
  final String? artistId;

  /// YouTube Music browseId of the album (for album-page navigation).
  final String? albumId;

  /// Display name of the album (shown under the artist in the player).
  final String? albumName;

  /// Explicit content. YouTube Music declares it with a badge on every
  /// row, and declares it often: on the album I checked, 14 tracks out of
  /// 14.
  final bool isExplicit;

  /// The plays, as YouTube Music writes them ("3,8 Mln riproduzioni"). The
  /// string is kept and not a number: it arrives already abbreviated and
  /// translated, and reformatting it by hand would mean redoing that work
  /// worse.
  final String? plays;

  /// A video and not a song: a remix, a piece released only on YouTube,
  /// found among the search's videos. It is listened to and saved like any
  /// other track; in addition it can be watched, and it is its own video
  /// (see YouTubeService.musicVideoFor).
  final bool isVideo;

  const Track({
    required this.id,
    required this.title,
    required this.author,
    this.duration,
    required this.thumbnailUrl,
    this.isLive = false,
    this.artistId,
    this.albumId,
    this.albumName,
    this.plays,
    this.isExplicit = false,
    this.isVideo = false,
  });

  /// The plays without the final word: "3,8 Mln riproduzioni" ->
  /// "3,8 Mln". In a list row the word takes up three times the number and
  /// adds nothing, since the column is always the same.
  String? get playsShort {
    final raw = plays;
    if (raw == null || raw.isEmpty) return null;
    final cut = raw.split(
      RegExp(
        r'\s+(?:di\s+)?(?:riproduzioni|visualizzazioni|plays|views)',
        caseSensitive: false,
      ),
    );
    final head = cut.first.trim();
    return head.isEmpty ? raw : head;
  }

  /// This updated copy with the one just read from the network.
  ///
  /// It is not a replacement: a search result does not carry the album's
  /// id, and replacing would erase data we had. The new one is taken where
  /// there is one, the old one is kept where it is missing.
  Track refreshedFrom(Track fresh) {
    if (fresh.id != id) return this;
    return Track(
      id: id,
      title: fresh.title,
      author: fresh.author,
      duration: fresh.duration ?? duration,
      // A fallback cover must not displace a real one: some paths still
      // fall back to the video's frame, and accepting it would worsen a row
      // that was already fine.
      thumbnailUrl: fresh._isFallbackArt && !_isFallbackArt
          ? thumbnailUrl
          : fresh.thumbnailUrl,
      isExplicit: fresh.isExplicit || isExplicit,
      isLive: fresh.isLive,
      artistId: fresh.artistId ?? artistId,
      albumId: fresh.albumId ?? albumId,
      albumName: fresh.albumName ?? albumName,
      plays: fresh.plays ?? plays,
      isVideo: fresh.isVideo || isVideo,
    );
  }

  bool get _isFallbackArt =>
      thumbnailUrl.isEmpty || thumbnailUrl.contains('img.youtube.com/vi/');

  String get url => 'https://www.youtube.com/watch?v=$id';

  /// Link shared with other people: a music.youtube.com URL opens in the
  /// YouTube Music app when it is installed, unlike the www.youtube.com one.
  String get ytmUrl => 'https://music.youtube.com/watch?v=$id';

  Track copyWith({
    String? id,
    String? title,
    String? author,
    Duration? duration,
    String? thumbnailUrl,
    bool? isLive,
    String? artistId,
    String? albumId,
    String? plays,
    bool? isExplicit,
    String? albumName,
    bool? isVideo,
  }) {
    return Track(
      id: id ?? this.id,
      title: title ?? this.title,
      author: author ?? this.author,
      duration: duration ?? this.duration,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      isLive: isLive ?? this.isLive,
      artistId: artistId ?? this.artistId,
      albumId: albumId ?? this.albumId,
      albumName: albumName ?? this.albumName,
      plays: plays ?? this.plays,
      isExplicit: isExplicit ?? this.isExplicit,
      isVideo: isVideo ?? this.isVideo,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'duration': duration?.inSeconds,
    'thumbnailUrl': thumbnailUrl,
    'isLive': isLive,
    'artistId': artistId,
    'albumId': albumId,
    'albumName': albumName,
    'plays': plays,
    'isExplicit': isExplicit,
    if (isVideo) 'isVideo': true,
  };

  factory Track.fromJson(Map<String, dynamic> json) => Track(
    id: json['id'] as String,
    // Cleaned up also on reading, not only when the track arrives from the
    // network: favorites saved earlier still carry the feat group written
    // twice, and rewriting them all on disk for this would be
    // disproportionate.
    title: ArtistNames.dedupeFeatGroups(json['title'] as String),
    author: json['author'] as String,
    duration: json['duration'] != null
        ? Duration(seconds: json['duration'] as int)
        : null,
    thumbnailUrl: json['thumbnailUrl'] as String? ?? '',
    isLive: json['isLive'] as bool? ?? false,
    artistId: json['artistId'] as String?,
    albumId: json['albumId'] as String?,
    albumName: json['albumName'] as String?,
    plays: json['plays'] as String?,
    isExplicit: json['isExplicit'] as bool? ?? false,
    isVideo: json['isVideo'] as bool? ?? false,
  );

  @override
  bool operator ==(Object other) => other is Track && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
