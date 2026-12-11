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
  final String downloadUrl;
  final bool downloadAllowed;
  final bool downloadPermissionKnown;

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
    this.downloadUrl = '',
    this.downloadAllowed = false,
    this.downloadPermissionKnown = false,
  });

  factory MusicTrack.fromJson(Map<String, dynamic> json) {
    final musicInfo = json['musicinfo'];
    final tags = musicInfo is Map ? musicInfo['tags'] : null;
    final rawGenres = tags is Map ? tags['genres'] : null;
    final genres = rawGenres is List
        ? rawGenres.map((value) => value.toString().trim()).where((value) => value.isNotEmpty).toList()
        : rawGenres is String
            ? rawGenres.split(',').map((value) => value.trim()).where((value) => value.isNotEmpty).toList()
            : <String>[];
    return MusicTrack(
        id: json['id']?.toString() ?? '',
        title: json['name']?.toString() ?? 'Без названия',
        artist: json['artist_name']?.toString() ?? 'Неизвестный исполнитель',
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
        downloadUrl: json['audiodownload']?.toString() ?? '',
        downloadAllowed: json['audiodownload_allowed'] == true ||
            json['audiodownload_allowed']?.toString().toLowerCase() == 'true' ||
            json['audiodownload_allowed']?.toString() == '1',
        downloadPermissionKnown: json.containsKey('audiodownload_allowed') &&
            json['audiodownload_allowed'] != null,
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
        'audiodownload': downloadUrl,
        'audiodownload_allowed': downloadPermissionKnown ? downloadAllowed : null,
      };
}
