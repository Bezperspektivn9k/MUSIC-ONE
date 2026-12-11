class MusicTrack {
  final String id;
  final String title;
  final String artist;
  final String album;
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
    required this.album,
    required this.image,
    required this.audio,
    required this.license,
    required this.shareUrl,
    required this.duration,
    this.downloadUrl = '',
    this.downloadAllowed = false,
    this.downloadPermissionKnown = false,
  });

  factory MusicTrack.fromJson(Map<String, dynamic> json) => MusicTrack(
        id: json['id']?.toString() ?? '',
        title: json['name']?.toString() ?? 'Без названия',
        artist: json['artist_name']?.toString() ?? 'Неизвестный исполнитель',
        album: json['album_name']?.toString() ?? '',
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': title,
        'artist_name': artist,
        'album_name': album,
        'image': image,
        'audio': audio,
        'license_ccurl': license,
        'shareurl': shareUrl,
        'duration': duration,
        'audiodownload': downloadUrl,
        'audiodownload_allowed': downloadPermissionKnown ? downloadAllowed : null,
      };
}
