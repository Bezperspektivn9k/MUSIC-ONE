import 'dart:convert';

import 'music_track.dart';

class ListeningEvent {
  final MusicTrack track;
  final DateTime playedAt;

  const ListeningEvent({required this.track, required this.playedAt});

  Map<String, dynamic> toJson() => {
    'track': track.toJson(),
    'playedAt': playedAt.toIso8601String(),
  };

  factory ListeningEvent.fromJson(Map<String, dynamic> json) {
    final rawTrack = json['track'];
    final rawDate = json['playedAt']?.toString();
    if (rawTrack is! Map || rawDate == null) {
      throw const FormatException('Invalid listening event');
    }
    final playedAt = DateTime.tryParse(rawDate);
    if (playedAt == null) throw const FormatException('Invalid listening date');
    return ListeningEvent(
      track: MusicTrack.fromJson(Map<String, dynamic>.from(rawTrack)),
      playedAt: playedAt,
    );
  }
}

class DailyListeningCount {
  final DateTime date;
  final int plays;
  const DailyListeningCount(this.date, this.plays);
}

class TrackPlayCount {
  final MusicTrack track;
  final int plays;
  const TrackPlayCount(this.track, this.plays);
}

class ArtistPlayCount {
  final String artist;
  final int plays;
  const ArtistPlayCount(this.artist, this.plays);
}

class ListeningSummary {
  final int totalPlays;
  final int activeDays;
  final int currentStreak;
  final int bestStreak;
  final int playsLastSevenDays;
  final DateTime? lastPlayedAt;
  final List<DailyListeningCount> lastSevenDays;
  final List<TrackPlayCount> topTracks;
  final List<ArtistPlayCount> topArtists;

  const ListeningSummary({
    required this.totalPlays,
    required this.activeDays,
    required this.currentStreak,
    required this.bestStreak,
    required this.playsLastSevenDays,
    required this.lastPlayedAt,
    required this.lastSevenDays,
    required this.topTracks,
    required this.topArtists,
  });
}

String _dayKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

ListeningSummary buildListeningSummary(
  Iterable<ListeningEvent> source, {
  DateTime? now,
  int historyLimit = 500,
}) {
  final events = source.toList()
    ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
  final limited = events.take(historyLimit).toList();
  final daily = <String, int>{};
  final tracks = <String, TrackPlayCount>{};
  final artists = <String, int>{};
  final artistNames = <String, String>{};
  for (final event in limited) {
    final key = _dayKey(event.playedAt);
    daily[key] = (daily[key] ?? 0) + 1;
    final trackKey = event.track.id.isNotEmpty
        ? event.track.id
        : event.track.audio.toLowerCase();
    final existing = tracks[trackKey];
    tracks[trackKey] = TrackPlayCount(event.track, (existing?.plays ?? 0) + 1);
    final artist = event.track.artist.trim();
    if (artist.isNotEmpty) {
      final artistKey = artist.toLowerCase();
      artistNames.putIfAbsent(artistKey, () => artist);
      artists[artistKey] = (artists[artistKey] ?? 0) + 1;
    }
  }

  final today = now ?? DateTime.now();
  final todayDate = DateTime.utc(today.year, today.month, today.day);
  final sevenDays = List<DailyListeningCount>.generate(7, (index) {
    final date = todayDate.subtract(Duration(days: 6 - index));
    return DailyListeningCount(date, daily[_dayKey(date)] ?? 0);
  });
  final playsLastSevenDays = sevenDays.fold<int>(0, (sum, item) => sum + item.plays);

  final activeDates = daily.keys.map((key) {
    final parts = key.split('-').map(int.parse).toList();
    return DateTime.utc(parts[0], parts[1], parts[2]);
  }).toList()
    ..sort();
  final activeKeys = daily.keys.toSet();
  var currentStreak = 0;
  var cursor = activeKeys.contains(_dayKey(todayDate))
      ? todayDate
      : todayDate.subtract(const Duration(days: 1));
  while (activeKeys.contains(_dayKey(cursor))) {
    currentStreak++;
    cursor = cursor.subtract(const Duration(days: 1));
  }

  var bestStreak = 0;
  var runningStreak = 0;
  DateTime? previous;
  for (final date in activeDates) {
    if (previous != null && date.difference(previous).inDays == 1) {
      runningStreak++;
    } else {
      runningStreak = 1;
    }
    if (runningStreak > bestStreak) bestStreak = runningStreak;
    previous = date;
  }

  final topTracks = tracks.values.toList()
    ..sort((a, b) {
      final count = b.plays.compareTo(a.plays);
      return count != 0 ? count : a.track.title.toLowerCase().compareTo(b.track.title.toLowerCase());
    });
  final topArtists = artists.entries
      .map((entry) => ArtistPlayCount(artistNames[entry.key]!, entry.value))
      .toList()
    ..sort((a, b) {
      final count = b.plays.compareTo(a.plays);
      return count != 0 ? count : a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
    });

  return ListeningSummary(
    totalPlays: limited.length,
    activeDays: daily.length,
    currentStreak: currentStreak,
    bestStreak: bestStreak,
    playsLastSevenDays: playsLastSevenDays,
    lastPlayedAt: limited.isEmpty ? null : limited.first.playedAt,
    lastSevenDays: sevenDays,
    topTracks: topTracks.take(5).toList(),
    topArtists: topArtists.take(5).toList(),
  );
}

List<ListeningEvent> decodeListeningHistory(String raw, {int limit = 500}) {
  final decoded = jsonDecode(raw);
  if (decoded is! List) throw const FormatException('History must be a list');
  final events = <ListeningEvent>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    try {
      final event = ListeningEvent.fromJson(Map<String, dynamic>.from(item));
      if (event.track.id.isNotEmpty && event.track.audio.isNotEmpty) {
        events.add(event);
      }
    } catch (_) {}
  }
  events.sort((a, b) => b.playedAt.compareTo(a.playedAt));
  return events.take(limit).toList();
}
