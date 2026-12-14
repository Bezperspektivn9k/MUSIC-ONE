class MusicTrack {
  final String id;
  final String title;
  final String artist;
  final String artistId;
  final String album;
  final String albumId;
  final List<String> genres;
  final String releaseDate;
  final String image;
  final String audio;
  final String license;
  final String shareUrl;
  final int duration;
  /// Position in the source album, when supplied by the catalogue.
  final int trackNumber;
  final String downloadUrl;
  final bool downloadAllowed;
  final bool downloadPermissionKnown;
  final String source;

  const MusicTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.artistId = '',
    required this.album,
    this.albumId = '',
    this.genres = const [],
    this.releaseDate = '',
    required this.image,
    required this.audio,
    required this.license,
    required this.shareUrl,
    required this.duration,
    this.trackNumber = 0,
    this.downloadUrl = '',
    this.downloadAllowed = false,
    this.downloadPermissionKnown = false,
    this.source = 'jamendo',
  });

  factory MusicTrack.fromAudiusJson(Map<String, dynamic> json) {
    final rawId = json['id']?.toString() ?? '';
    final user = json['user'] is Map
        ? Map<String, dynamic>.from(json['user'] as Map)
        : <String, dynamic>{};
    final artwork = json['artwork'] is Map
        ? Map<String, dynamic>.from(json['artwork'] as Map)
        : <String, dynamic>{};
    final rawTags = json['tags'];
    final tags = rawTags is List
        ? rawTags.map((value) => value.toString().trim()).where((value) => value.isNotEmpty).toList()
        : (rawTags?.toString() ?? '').split(',').map((value) => value.trim()).where((value) => value.isNotEmpty).toList();
    final genre = json['genre']?.toString().trim() ?? '';
    if (genre.isNotEmpty && !tags.contains(genre)) tags.insert(0, genre);
    final mood = json['mood']?.toString().trim() ?? '';
    if (mood.isNotEmpty && !tags.contains(mood)) tags.add(mood);
    final artistName = (user['name'] ?? user['handle'] ?? 'Неизвестный исполнитель').toString();
    final image = artwork['_480x480'] ?? artwork['_1000x1000'] ?? artwork['_150x150'] ?? '';
    final permalink = json['permalink']?.toString() ?? '';
    final duration = json['duration'];
    return MusicTrack(
      id: rawId.isEmpty ? '' : 'audius:$rawId',
      title: json['title']?.toString() ?? 'Без названия',
      artist: artistName,
      artistId: user['id']?.toString() ?? '',
      album: '',
      genres: tags,
      releaseDate: json['releaseDate']?.toString() ?? '',
      image: image.toString(),
      audio: rawId.isEmpty ? '' : 'https://api.audius.co/v1/tracks/$rawId/stream',
      license: json['license']?.toString() ?? '',
      shareUrl: permalink.isEmpty ? 'https://audius.co' : (permalink.startsWith('http') ? permalink : 'https://audius.co$permalink'),
      duration: duration is num ? duration.round() : int.tryParse(duration?.toString() ?? '') ?? 0,
      trackNumber: int.tryParse((json['position'] ?? json['track_number'] ?? json['track_position'] ?? '').toString()) ?? 0,
      downloadAllowed: json['downloadable'] == true,
      downloadPermissionKnown: json.containsKey('downloadable'),
      source: 'audius',
    );
  }

  factory MusicTrack.fromJson(Map<String, dynamic> json) {
    final musicInfo = json['musicinfo'];
    final tags = musicInfo is Map ? musicInfo['tags'] : null;
    final rawGenres = tags is Map ? tags['genres'] : null;
    final rawArtist = json['artist_name']?.toString().trim() ?? '';
    final genres = rawGenres is List
        ? rawGenres.map((value) => value.toString().trim()).where((value) => value.isNotEmpty).toList()
        : rawGenres is String
            ? rawGenres.split(',').map((value) => value.trim()).where((value) => value.isNotEmpty).toList()
            : <String>[];
    return MusicTrack(
        id: json['id']?.toString() ?? '',
        title: json['name']?.toString() ?? 'Без названия',
        artist: rawArtist.isEmpty ? 'Неизвестный исполнитель' : rawArtist,
        artistId: json['artist_id']?.toString() ?? '',
        album: json['album_name']?.toString() ?? '',
        albumId: json['album_id']?.toString() ?? '',
        genres: genres,
        releaseDate: json['releasedate']?.toString() ?? json['release_date']?.toString() ?? '',
        image: json['image']?.toString() ?? '',
        audio: json['audio']?.toString() ?? '',
        license: json['license_ccurl']?.toString() ?? '',
        shareUrl: json['shareurl']?.toString() ?? '',
        duration: int.tryParse(json['duration']?.toString() ?? '') ?? 0,
        trackNumber: int.tryParse((json['position'] ?? json['track_number'] ?? json['track_position'] ?? '').toString()) ?? 0,
        downloadUrl: json['audiodownload']?.toString() ?? '',
        downloadAllowed: json['audiodownload_allowed'] == true ||
            json['audiodownload_allowed']?.toString().toLowerCase() == 'true' ||
            json['audiodownload_allowed']?.toString() == '1',
        downloadPermissionKnown: json.containsKey('audiodownload_allowed') &&
            json['audiodownload_allowed'] != null,
        source: json['source']?.toString() ?? ((json['id']?.toString() ?? '').startsWith('audius:') ? 'audius' : 'jamendo'),
      );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': title,
        'artist_name': artist,
        'artist_id': artistId,
        'album_name': album,
        'album_id': albumId,
        'musicinfo': {'tags': {'genres': genres}},
        'releasedate': releaseDate,
        'image': image,
        'audio': audio,
        'license_ccurl': license,
        'shareurl': shareUrl,
        'duration': duration,
        'position': trackNumber > 0 ? trackNumber : null,
        'audiodownload': downloadUrl,
        'audiodownload_allowed': downloadPermissionKnown ? downloadAllowed : null,
        'source': source,
      };
}

/// Converts both flat Jamendo track responses and albums/tracks responses.
/// The latter wraps its songs in an album-level "tracks" array.
List<MusicTrack> musicTracksFromJamendoRows(
  Iterable<Map<String, dynamic>> rows, {
  String fallbackArtistName = '',
  String fallbackArtistId = '',
}) {
  final result = <MusicTrack>[];

  for (final row in rows) {
    final nestedTracks = row['tracks'];
    if (nestedTracks is List) {
      for (final rawTrack in nestedTracks) {
        if (rawTrack is! Map) continue;
        final track = Map<String, dynamic>.from(rawTrack);

        void inherit(String target, String source) {
          final current = track[target]?.toString().trim() ?? '';
          if (current.isEmpty) {
            final fallback = row[source];
            if (fallback != null && fallback.toString().trim().isNotEmpty) {
              track[target] = fallback;
            }
          }
        }

        inherit('artist_id', 'artist_id');
        inherit('artist_name', 'artist_name');
        inherit('album_id', 'id');
        inherit('album_name', 'name');
        inherit('releasedate', 'releasedate');
        inherit('image', 'image');

        final artistName = track['artist_name']?.toString().trim() ?? '';
        if (artistName.isEmpty && fallbackArtistName.trim().isNotEmpty) {
          track['artist_name'] = fallbackArtistName.trim();
        }
        final artistId = track['artist_id']?.toString().trim() ?? '';
        if (artistId.isEmpty && fallbackArtistId.trim().isNotEmpty) {
          track['artist_id'] = fallbackArtistId.trim();
        }
        result.add(MusicTrack.fromJson(track));
      }
    } else {
      final track = Map<String, dynamic>.from(row);
      final artistName = track['artist_name']?.toString().trim() ?? '';
      if (artistName.isEmpty && fallbackArtistName.trim().isNotEmpty) {
        track['artist_name'] = fallbackArtistName.trim();
      }
      final artistId = track['artist_id']?.toString().trim() ?? '';
      if (artistId.isEmpty && fallbackArtistId.trim().isNotEmpty) {
        track['artist_id'] = fallbackArtistId.trim();
      }
      result.add(MusicTrack.fromJson(track));
    }
  }

  return result;
}
