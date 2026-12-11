import 'main.dart';

List<MusicTrack> rankPersonalRecommendations({
  required Iterable<MusicTrack> source,
  required Iterable<String> preferredArtistNames,
  Iterable<String> excludedTrackIds = const [],
  int limit = 24,
  int maxPerArtist = 2,
}) {
  if (limit <= 0) return [];
  final preferred = preferredArtistNames
      .map((name) => name.trim().toLowerCase())
      .where((name) => name.isNotEmpty)
      .toSet();
  final excluded = excludedTrackIds.toSet();
  final unique = <String, MusicTrack>{};
  for (final track in source) {
    if (track.id.isNotEmpty && track.audio.isNotEmpty) {
      unique.putIfAbsent(track.id, () => track);
    }
  }

  final ranked = unique.values.toList()
    ..sort((a, b) {
      int score(MusicTrack track) {
        final artist = track.artist.toLowerCase();
        return preferred.any((name) => artist == name || artist.contains(name) || name.contains(artist))
            ? 2
            : 0;
      }

      final aScore = score(a) + (excluded.contains(a.id) ? 0 : 1);
      final bScore = score(b) + (excluded.contains(b.id) ? 0 : 1);
      return bScore.compareTo(aScore);
    });

  final result = <MusicTrack>[];
  final deferred = <MusicTrack>[];
  final artistCounts = <String, int>{};
  for (final track in ranked) {
    final artist = track.artist.trim().toLowerCase();
    final count = artistCounts[artist] ?? 0;
    if (count >= maxPerArtist) {
      deferred.add(track);
      continue;
    }
    result.add(track);
    artistCounts[artist] = count + 1;
    if (result.length == limit) return result;
  }
  for (final track in deferred) {
    result.add(track);
    if (result.length == limit) break;
  }
  return result;
}
