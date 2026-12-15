import 'music_track.dart';

/// Ranks playable, unique tracks using the listener's selected artists and
/// genres. Previously heard/favorited tracks remain eligible, but fresh
/// discoveries are preferred. The source order is used as a stable tie-breaker.
List<MusicTrack> rankPersonalRecommendations({
  required Iterable<MusicTrack> source,
  required Iterable<String> preferredArtistNames,
  Iterable<String> preferredGenres = const [],
  Iterable<String> excludedTrackIds = const [],
  int limit = 24,
  int maxPerArtist = 2,
}) {
  if (limit <= 0) return const [];

  String normalize(String value) => value.trim().toLowerCase();

  final preferredArtists = preferredArtistNames
      .map(normalize)
      .where((value) => value.isNotEmpty)
      .toSet();
  final genres = preferredGenres
      .map(normalize)
      .where((value) => value.isNotEmpty)
      .toSet();
  final excluded = excludedTrackIds.toSet();

  final unique = <String, ({MusicTrack track, int order})>{};
  var order = 0;
  for (final track in source) {
    if (track.id.isNotEmpty && track.audio.trim().isNotEmpty) {
      unique.putIfAbsent(
        track.id,
        () => (track: track, order: order),
      );
    }
    order++;
  }

  int score(MusicTrack track) {
    final artist = normalize(track.artist);
    final matchesArtist = artist.isNotEmpty && preferredArtists.any(
      (name) => artist == name || artist.contains(name) || name.contains(artist),
    );
    final trackGenres = track.genres.map(normalize).toSet();
    final genreMatches = genres.intersection(trackGenres).length;
    final isKnown = excluded.contains(track.id);

    return (matchesArtist ? 6 : 0) +
        (genreMatches * 3) +
        (isKnown ? -3 : 2);
  }

  final ranked = unique.values.toList()
    ..sort((a, b) {
      final byScore = score(b.track).compareTo(score(a.track));
      return byScore != 0 ? byScore : a.order.compareTo(b.order);
    });

  final result = <MusicTrack>[];
  final deferred = <MusicTrack>[];
  final artistCounts = <String, int>{};

  for (final entry in ranked) {
    final track = entry.track;
    final artist = normalize(track.artist);
    final count = artistCounts[artist] ?? 0;
    if (count >= maxPerArtist) {
      deferred.add(track);
      continue;
    }
    result.add(track);
    artistCounts[artist] = count + 1;
    if (result.length >= limit) return result;
  }

  for (final track in deferred) {
    result.add(track);
    if (result.length >= limit) break;
  }
  return result;
}
