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
      };
}
