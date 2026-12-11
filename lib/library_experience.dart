import 'music_track.dart';

class SmartMix {
  final String id;
  final String title;
  final String description;
  final List<MusicTrack> tracks;
  const SmartMix({required this.id, required this.title, required this.description, required this.tracks});
}

class ArtistInsight {
  final String name;
  final int trackCount;
  const ArtistInsight(this.name, this.trackCount);
}

class LibraryInsights {
  final int uniqueTracks, playableTracks, uniqueArtists, uniqueAlbums, knownDurationSeconds;
  final MusicTrack? longestTrack;
  final List<ArtistInsight> topArtists;
  const LibraryInsights({required this.uniqueTracks, required this.playableTracks, required this.uniqueArtists, required this.uniqueAlbums, required this.knownDurationSeconds, required this.longestTrack, required this.topArtists});
  String get totalDurationLabel {
    if (knownDurationSeconds <= 0) return 'Нет данных';
    final hours = knownDurationSeconds ~/ 3600;
    final minutes = (knownDurationSeconds % 3600) ~/ 60;
    return hours > 0 ? '${hours} ч ${minutes} мин' : '${minutes} мин';
  }
}

String _smartTrackKey(MusicTrack track) => track.id.trim().isNotEmpty
    ? 'id:${track.id.trim()}'
    : 'url:${track.audio.trim().toLowerCase()}|${track.title.trim().toLowerCase()}|${track.artist.trim().toLowerCase()}';

List<MusicTrack> _uniquePlayable(Iterable<MusicTrack> tracks) {
  final seen = <String>{};
  return tracks.where((track) => track.audio.trim().isNotEmpty && seen.add(_smartTrackKey(track))).toList();
}

List<SmartMix> buildSmartMixes({
  required Iterable<MusicTrack> favorites,
  required Iterable<MusicTrack> recent,
  required Iterable<MusicTrack> playlists,
  required Iterable<MusicTrack> recommendations,
}) {
  final favoriteList = _uniquePlayable(favorites);
  final recentList = _uniquePlayable(recent);
  final recommendationList = _uniquePlayable(recommendations);
  final pool = _uniquePlayable([...recentList, ...favoriteList, ...recommendationList, ...playlists]);
  final recentKeys = recentList.map(_smartTrackKey).toSet();
  final freshFavorites = favoriteList.where((track) => !recentKeys.contains(_smartTrackKey(track))).toList();
  final shortTracks = pool.where((track) => track.duration > 0 && track.duration < 180).toList()
    ..sort((a, b) => a.duration.compareTo(b.duration));
  final longTracks = pool.where((track) => track.duration >= 300).toList()
    ..sort((a, b) => b.duration.compareTo(a.duration));
  final artistCounts = <String, int>{};
  for (final track in pool) {
    final artist = track.artist.trim().toLowerCase();
    if (artist.isNotEmpty) artistCounts[artist] = (artistCounts[artist] ?? 0) + 1;
  }
  final artistRadio = pool.where((track) {
    final artist = track.artist.trim().toLowerCase();
    return artist.isNotEmpty && (artistCounts[artist] ?? 0) >= 2;
  }).toList()..sort((a, b) {
    final byArtist = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
    return byArtist != 0 ? byArtist : a.title.toLowerCase().compareTo(b.title.toLowerCase());
  });
  final mixes = <SmartMix>[
    SmartMix(id: 'fresh_favorites', title: 'Избранное вне ротации', description: 'Любимые треки, которых нет в недавней истории', tracks: (freshFavorites.isEmpty ? favoriteList : freshFavorites).take(30).toList()),
    SmartMix(id: 'quick_listen', title: 'Быстрый перерыв', description: 'Короткие композиции до трёх минут', tracks: shortTracks.take(30).toList()),
    SmartMix(id: 'deep_listen', title: 'Долгое погружение', description: 'Композиции от пяти минут для долгого прослушивания', tracks: longTracks.take(30).toList()),
    SmartMix(id: 'artist_radio', title: 'Радио твоих исполнителей', description: 'Исполнители, у которых в коллекции несколько треков', tracks: artistRadio.take(40).toList()),
    SmartMix(id: 'library_flow', title: 'Мой музыкальный поток', description: 'Смешанная подборка из истории, избранного и рекомендаций', tracks: pool.take(40).toList()),
  ];
  return mixes.where((mix) => mix.tracks.isNotEmpty).toList();
}

LibraryInsights buildLibraryInsights({
  required Iterable<MusicTrack> favorites,
  required Iterable<MusicTrack> recent,
  required Iterable<MusicTrack> playlists,
}) {
  final allTracks = <MusicTrack>[];
  final seen = <String>{};
  for (final track in [...favorites, ...recent, ...playlists]) {
    if (seen.add(_smartTrackKey(track))) allTracks.add(track);
  }
  final tracks = allTracks;
  final counts = <String, int>{};
  final names = <String, String>{};
  final albums = <String>{};
  var seconds = 0;
  MusicTrack? longest;
  for (final track in tracks) {
    final artist = track.artist.trim();
    if (artist.isNotEmpty) {
      final key = artist.toLowerCase();
      names.putIfAbsent(key, () => artist);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    if (track.album.trim().isNotEmpty) albums.add(track.album.trim().toLowerCase());
    if (track.duration > 0) {
      seconds += track.duration;
      if (longest == null || track.duration > longest.duration) longest = track;
    }
  }
  final top = counts.entries.map((entry) => ArtistInsight(names[entry.key]!, entry.value)).toList()
    ..sort((a, b) {
      final count = b.trackCount.compareTo(a.trackCount);
      return count != 0 ? count : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  return LibraryInsights(
    uniqueTracks: tracks.length,
    playableTracks: _uniquePlayable(tracks).length,
    uniqueArtists: counts.length,
    uniqueAlbums: albums.length,
    knownDurationSeconds: seconds,
    longestTrack: longest,
    topArtists: top.take(5).toList(),
  );
}
