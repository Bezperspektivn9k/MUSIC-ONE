/// Domain entities returned by the music catalogue.
library;

class MusicArtist {
  final String id;
  final String name;
  final String image;
  final String website;
  final String shareUrl;
  final String shortUrl;
  /// Verified MusicBrainz artist UUID, when one has been matched.
  final String musicBrainzId;
  const MusicArtist({required this.id, required this.name, required this.image, this.website = '', this.shareUrl = '', this.shortUrl = '', this.musicBrainzId = ''});
  factory MusicArtist.fromJson(Map<String, dynamic> json) => MusicArtist(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? 'Неизвестный исполнитель',
    image: json['image']?.toString() ?? '',
    website: json['website']?.toString() ?? '',
    shareUrl: json['shareurl']?.toString() ?? '',
    shortUrl: json['shorturl']?.toString() ?? '',
    musicBrainzId: json['musicbrainz_id']?.toString() ?? '',
  );
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'image': image, 'website': website, 'shareurl': shareUrl, 'shorturl': shortUrl, 'musicbrainz_id': musicBrainzId};
}

class ArtistMusicInfo {
  final List<String> tags;
  final String description;
  const ArtistMusicInfo({required this.tags, required this.description});
}

class MusicAlbum {
  final String id;
  final String name;
  final String artist;
  final String image;
  final String artistId;
  final String releaseDate;
  final String shareUrl;
  /// Verified MusicBrainz release-group UUID, when one has been matched.
  final String musicBrainzId;
  const MusicAlbum({required this.id, required this.name, required this.artist, required this.image, this.artistId = '', this.releaseDate = '', this.shareUrl = '', this.musicBrainzId = ''});
  factory MusicAlbum.fromJson(Map<String, dynamic> json) => MusicAlbum(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? 'Без названия',
    artist: json['artist_name']?.toString() ?? 'Неизвестный исполнитель',
    image: json['image']?.toString() ?? '',
    artistId: json['artist_id']?.toString() ?? '',
    releaseDate: json['releasedate']?.toString() ?? '',
    shareUrl: json['shareurl']?.toString() ?? '',
    musicBrainzId: json['musicbrainz_id']?.toString() ?? '',
  );
  Map<String, dynamic> toJson() => {
    'id': id, 'name': name, 'artist_name': artist, 'image': image,
    'artist_id': artistId, 'releasedate': releaseDate, 'shareurl': shareUrl,
    'musicbrainz_id': musicBrainzId,
  };
}
