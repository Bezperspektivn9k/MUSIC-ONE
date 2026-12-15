import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Returns expired, malformed, and oldest cache keys that exceed the limit.
/// Kept pure so cache retention can be tested without network access.
List<String> lyricsCacheKeysToRemove(
  Map<String, String> cache, {
  DateTime? now,
  int maxEntries = 200,
}) {
  final current = now ?? DateTime.now();
  final expired = <String>[];
  final valid = <MapEntry<String, DateTime>>[];

  for (final entry in cache.entries) {
    try {
      final record = jsonDecode(entry.value);
      if (record is! Map) {
        expired.add(entry.key);
        continue;
      }
      final savedAt = DateTime.tryParse(record['savedAt']?.toString() ?? '');
      if (savedAt == null) {
        expired.add(entry.key);
        continue;
      }
      final maxAge = record['notFound'] == true
          ? const Duration(days: 1)
          : const Duration(days: 30);
      if (current.difference(savedAt) >= maxAge) {
        expired.add(entry.key);
      } else {
        valid.add(MapEntry(entry.key, savedAt));
      }
    } catch (_) {
      expired.add(entry.key);
    }
  }

  valid.sort((a, b) => a.value.compareTo(b.value));
  final safeLimit = maxEntries < 0 ? 0 : maxEntries;
  final overflow = valid.length - safeLimit;
  if (overflow > 0) {
    expired.addAll(valid.take(overflow).map((entry) => entry.key));
  }
  return expired;
}

class LyricsLine {
  final Duration timestamp;
  final String text;

  const LyricsLine({required this.timestamp, required this.text});
}

class TrackLyrics {
  final String trackName;
  final String artistName;
  final String albumName;
  final bool instrumental;
  final String plainLyrics;
  final String syncedLyrics;

  const TrackLyrics({
    required this.trackName,
    required this.artistName,
    required this.albumName,
    required this.instrumental,
    required this.plainLyrics,
    required this.syncedLyrics,
  });

  factory TrackLyrics.fromJson(Map<String, dynamic> json) => TrackLyrics(
    trackName: json['trackName']?.toString() ?? json['name']?.toString() ?? '',
    artistName: json['artistName']?.toString() ?? '',
    albumName: json['albumName']?.toString() ?? '',
    instrumental: json['instrumental'] == true,
    plainLyrics: json['plainLyrics']?.toString() ?? '',
    syncedLyrics: json['syncedLyrics']?.toString() ?? '',
  );

  Map<String, dynamic> toJson() => {
    'trackName': trackName,
    'artistName': artistName,
    'albumName': albumName,
    'instrumental': instrumental,
    'plainLyrics': plainLyrics,
    'syncedLyrics': syncedLyrics,
  };

  List<LyricsLine> get timedLines => parseSyncedLyrics(syncedLyrics);
}

List<LyricsLine> parseSyncedLyrics(String source) {
  final result = <LyricsLine>[];
  final timestampPattern = RegExp(r'\[(\d{2}):(\d{2})(?:\.(\d{1,3}))?\]');
  for (final rawLine in source.split('\n')) {
    final matches = timestampPattern.allMatches(rawLine).toList();
    if (matches.isEmpty) continue;

    // Some LRC files attach several timestamps to one lyric line. Expand
    // each timestamp into its own timed line instead of treating later tags
    // as part of the displayed lyric text.
    final text = rawLine.substring(matches.last.end).trim();
    if (text.isEmpty) continue;

    for (final match in matches) {
      final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
      final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
      final fraction = (match.group(3) ?? '0').padRight(3, '0');
      final milliseconds = int.tryParse(fraction) ?? 0;
      result.add(
        LyricsLine(
          timestamp: Duration(
            minutes: minutes,
            seconds: seconds,
            milliseconds: milliseconds,
          ),
          text: text,
        ),
      );
    }
  }
  result.sort((a, b) => a.timestamp.compareTo(b.timestamp));
  return result;
}

/// Finds the active line in timestamp-sorted lyrics in O(log n) time.
int activeLyricsLineIndex(List<LyricsLine> lines, Duration position) {
  var low = 0;
  var high = lines.length - 1;
  var active = -1;

  while (low <= high) {
    final middle = low + ((high - low) >> 1);
    if (lines[middle].timestamp <= position) {
      active = middle;
      low = middle + 1;
    } else {
      high = middle - 1;
    }
  }
  return active;
}

/// Estimates the currently sung character inside the active line.
///
/// LRCLIB normally provides line timestamps rather than word/character timing,
/// so this distributes the line's available time across its Unicode runes.
/// A short fallback window is used for the final line when track duration is
/// unavailable. The result is an estimate, not source-provided phoneme timing.
int activeLyricsCharacterIndex(
  List<LyricsLine> lines,
  Duration position, {
  Duration trackDuration = Duration.zero,
}) {
  final lineIndex = activeLyricsLineIndex(lines, position);
  if (lineIndex < 0) return -1;

  final line = lines[lineIndex];
  final runeCount = line.text.runes.length;
  if (runeCount == 0) return -1;

  final start = line.timestamp;
  final end = lineIndex + 1 < lines.length
      ? lines[lineIndex + 1].timestamp
      : trackDuration > start
      ? trackDuration
      : start + Duration(seconds: runeCount < 32 ? 4 : (runeCount / 8).ceil());
  final spanMicros = (end - start).inMicroseconds;
  if (spanMicros <= 0) return 0;

  final elapsedMicros = (position - start).inMicroseconds;
  final progress = (elapsedMicros / spanMicros).clamp(0.0, 0.999999);
  return (progress * runeCount).floor().clamp(0, runeCount - 1).toInt();
}

class LyricsService {
  static const _baseUrl = 'https://lrclib.net/api';
  static const _cachePrefix = 'music_one_lyrics_cache_';
  static final http.Client _client = http.Client();
  static const _userAgent =
      'MUSIC ONE/2.3 (https://github.com/Bezperspektivn9k/MUSIC-ONE)';

  Future<void> _pruneCache(SharedPreferences prefs) async {
    final cache = <String, String>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(_cachePrefix)) continue;
      final value = prefs.getString(key);
      if (value != null) cache[key] = value;
    }
    for (final key in lyricsCacheKeysToRemove(cache)) {
      await prefs.remove(key);
    }
  }

  Future<TrackLyrics?> getLyrics({
    required String title,
    required String artist,
    String album = '',
    int durationSeconds = 0,
  }) async {
    final cleanTitle = title.trim();
    final cleanArtist = artist.trim();
    if (cleanTitle.isEmpty || cleanArtist.isEmpty) return null;

    final cacheKey = Uri.encodeComponent(
      '$cleanTitle|$cleanArtist|$album|$durationSeconds',
    );
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      // Lyrics lookup should still work if local caching is unavailable.
    }
    final cached = prefs?.getString('$_cachePrefix$cacheKey');
    if (cached != null) {
      try {
        final record = Map<String, dynamic>.from(jsonDecode(cached) as Map);
        final savedAt = DateTime.tryParse(record['savedAt']?.toString() ?? '');
        final notFound = record['notFound'] == true;
        final maxAge = notFound
            ? const Duration(days: 1)
            : const Duration(days: 30);
        if (savedAt != null && DateTime.now().difference(savedAt) < maxAge) {
          if (notFound) return null;
          final data = record['lyrics'];
          if (data is Map) {
            return TrackLyrics.fromJson(Map<String, dynamic>.from(data));
          }
        }
      } catch (_) {
        try {
          await prefs?.remove('$_cachePrefix$cacheKey');
        } catch (_) {}
      }
    }

    final headers = {'User-Agent': _userAgent, 'Accept': 'application/json'};
    TrackLyrics? lyrics;
    if (durationSeconds > 0 && durationSeconds <= 3600) {
      final exactParameters = <String, String>{
        'track_name': cleanTitle,
        'artist_name': cleanArtist,
        if (album.trim().isNotEmpty) 'album_name': album.trim(),
        'duration': durationSeconds.toString(),
      };
      final response = await _client
          .get(
            Uri.parse('$_baseUrl/get')
                .replace(queryParameters: exactParameters),
            headers: headers,
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final candidate = _decodeLyrics(response.body);
        if (candidate != null &&
            _normalize(candidate.trackName) == _normalize(cleanTitle) &&
            _normalize(candidate.artistName) == _normalize(cleanArtist)) {
          lyrics = candidate;
        }
      } else if (response.statusCode != 404) {
        throw Exception('LRCLIB returned HTTP ${response.statusCode}.');
      }
    }

    lyrics ??= await _searchExactMatch(
      title: cleanTitle,
      artist: cleanArtist,
      album: album,
      headers: headers,
    );

    final cacheRecord = <String, dynamic>{
      'savedAt': DateTime.now().toIso8601String(),
      'notFound': lyrics == null,
      if (lyrics != null) 'lyrics': lyrics.toJson(),
    };
    try {
      await prefs?.setString('$_cachePrefix$cacheKey', jsonEncode(cacheRecord));
      if (prefs != null) await _pruneCache(prefs);
    } catch (_) {
      // Do not fail a successful lyrics lookup because cache persistence failed.
    }
    return lyrics;
  }

  Future<TrackLyrics?> _searchExactMatch({
    required String title,
    required String artist,
    required String album,
    required Map<String, String> headers,
  }) async {
    final parameters = <String, String>{
      'track_name': title,
      'artist_name': artist,
      if (album.trim().isNotEmpty) 'album_name': album.trim(),
    };
    final response = await _client
        .get(
          Uri.parse('$_baseUrl/search').replace(queryParameters: parameters),
          headers: headers,
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw Exception('LRCLIB search returned HTTP ${response.statusCode}.');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! List) return null;
    for (final item in decoded) {
      if (item is! Map) continue;
      final record = Map<String, dynamic>.from(item);
      if (_normalize(
                record['trackName']?.toString() ??
                    record['name']?.toString() ??
                    '',
              ) ==
              _normalize(title) &&
          _normalize(record['artistName']?.toString() ?? '') ==
              _normalize(artist)) {
        return TrackLyrics.fromJson(record);
      }
    }
    return null;
  }

  TrackLyrics? _decodeLyrics(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    return TrackLyrics.fromJson(Map<String, dynamic>.from(decoded));
  }

  String _normalize(String value) => value.toLowerCase().replaceAll(
    RegExp(r'[^\p{L}\p{N}]', unicode: true),
    '',
  );
}
