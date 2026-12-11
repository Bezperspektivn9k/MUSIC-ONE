List<T> rankPersonalRecommendations<T>({
  required Iterable<T> source,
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
  final unique = <String, T>{};
  for (final track in source) {
    final item = track as dynamic;
    final id = item.id as String;
    final audio = item.audio as String;
    if (id.isNotEmpty && audio.isNotEmpty) {
      unique.putIfAbsent(id, () => track);
    }
  }

  int score(T track) {
    final item = track as dynamic;
    final artist = (item.artist as String).trim().toLowerCase();
    final id = item.id as String;
    final artistMatch = artist.isNotEmpty && preferred.any((name) =>
        artist == name || artist.contains(name) || name.contains(artist));
    return (artistMatch ? 1 : 0) + (excluded.contains(id) ? 0 : 2);
  }

  final rankedEntries = unique.values.toList().asMap().entries.toList()
    ..sort((a, b) {
      final scoreOrder = score(b.value).compareTo(score(a.value));
      return scoreOrder != 0 ? scoreOrder : a.key.compareTo(b.key);
    });
  final ranked = rankedEntries.map((entry) => entry.value).toList();
  final result = <T>[];
  final deferred = <T>[];
  final artistCounts = <String, int>{};
  for (final track in ranked) {
    final item = track as dynamic;
    final artist = (item.artist as String).trim().toLowerCase();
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
