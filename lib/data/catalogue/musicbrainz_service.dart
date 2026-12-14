import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Metadata-only MusicBrainz adapter. It never supplies audio or artwork URLs.
class MusicBrainzArtist {
  final String id;
  final String name;
  final String sortName;
  final String disambiguation;
  final String country;
  final String type;
  final int? score;

  const MusicBrainzArtist({
    required this.id,
    required this.name,
    this.sortName = '',
    this.disambiguation = '',
    this.country = '',
    this.type = '',
    this.score,
  });

  factory MusicBrainzArtist.fromJson(Map<String, dynamic> json) =>
      MusicBrainzArtist(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        sortName: json['sort-name']?.toString() ?? '',
        disambiguation: json['disambiguation']?.toString() ?? '',
        country: json['country']?.toString() ?? '',
        type: json['type']?.toString() ?? '',
        score: json['score'] is num ? (json['score'] as num).round() : null,
      );
}

class MusicBrainzReleaseGroup {
  final String id;
  final String title;
  final String firstReleaseDate;
  final String primaryType;
  final List<String> secondaryTypes;
  final List<MusicBrainzArtist> artists;

  const MusicBrainzReleaseGroup({
    required this.id,
    required this.title,
    this.firstReleaseDate = '',
    this.primaryType = '',
    this.secondaryTypes = const [],
    this.artists = const [],
  });

  factory MusicBrainzReleaseGroup.fromJson(Map<String, dynamic> json) {
    final credits = json['artist-credit'];
    final artists = <MusicBrainzArtist>[];
    if (credits is List) {
      for (final credit in credits) {
        if (credit is Map && credit['artist'] is Map) {
          artists.add(MusicBrainzArtist.fromJson(
            Map<String, dynamic>.from(credit['artist'] as Map),
          ));
        }
      }
    }
    final secondary = json['secondary-types'];
    return MusicBrainzReleaseGroup(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      firstReleaseDate: json['first-release-date']?.toString() ?? '',
      primaryType: json['primary-type']?.toString() ?? '',
      secondaryTypes: secondary is List
          ? secondary.map((item) => item.toString()).toList()
          : const [],
      artists: artists,
    );
  }
}

/// A stable display category for artist discography filters.
String musicBrainzReleaseCategory(MusicBrainzReleaseGroup release) {
  switch (release.primaryType.trim().toLowerCase()) {
    case 'album':
      return 'albums';
    case 'ep':
      return 'eps';
    case 'single':
      return 'singles';
    default:
      return 'other';
  }
}

/// Sort newest releases first; undated or malformed dates are kept at the end.
List<MusicBrainzReleaseGroup> sortMusicBrainzDiscography(
  Iterable<MusicBrainzReleaseGroup> releases,
) {
  final result = releases.toList();
  result.sort((a, b) {
    final aDate = _musicBrainzDateKey(a.firstReleaseDate);
    final bDate = _musicBrainzDateKey(b.firstReleaseDate);
    if (aDate == null && bDate == null) {
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    }
    if (aDate == null) return 1;
    if (bDate == null) return -1;
    final dateOrder = bDate.compareTo(aDate);
    return dateOrder != 0
        ? dateOrder
        : a.title.toLowerCase().compareTo(b.title.toLowerCase());
  });
  return result;
}

String? _musicBrainzDateKey(String value) {
  final parts = value.trim().split('-');
  if (parts.isEmpty || parts.length > 3 || parts[0].length != 4) {
    return null;
  }
  if (parts.any((part) => part.isEmpty || int.tryParse(part) == null)) {
    return null;
  }
  if (parts.length > 1 &&
      (parts[1].length != 2 || int.parse(parts[1]) < 1 || int.parse(parts[1]) > 12)) {
    return null;
  }
  if (parts.length > 2 &&
      (parts[2].length != 2 || int.parse(parts[2]) < 1 || int.parse(parts[2]) > 31)) {
    return null;
  }
  final year = parts[0];
  final month = parts.length > 1 ? parts[1] : '00';
  final day = parts.length > 2 ? parts[2] : '00';
  return '$year-$month-$day';
}

  static const String _root = 'https://musicbrainz.org/ws/2/';
  static const String _userAgent =
      'MUSIC-ONE/2.30.0 (https://github.com/Bezperspektivn9k/MUSIC-ONE)';
  static const Duration _minimumInterval = Duration(seconds: 1);
  static const Duration _cacheDuration = Duration(hours: 6);
  static const int _maxAttempts = 3;
  static const Duration _requestTimeout = Duration(seconds: 20);

  final http.Client _client;
  final Duration _minimumRequestInterval;
  final Map<String, _CachedResponse> _cache = {};
  final Map<String, Future<Map<String, dynamic>>> _inFlight = {};
  Future<void> _queue = Future<void>.value();
  DateTime? _lastRequestAt;

  MusicBrainzService({
    http.Client? client,
    Duration minimumRequestInterval = _minimumInterval,
  })  : _client = client ?? http.Client(),
        _minimumRequestInterval = minimumRequestInterval;

  Future<List<MusicBrainzArtist>> searchArtists(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    final json = await _get('artist', {'query': clean, 'limit': '20'});
    final rows = json['artists'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => MusicBrainzArtist.fromJson(Map<String, dynamic>.from(row)))
        .where((artist) => artist.id.isNotEmpty && artist.name.isNotEmpty)
        .toList(growable: false);
  }

  Future<List<MusicBrainzReleaseGroup>> searchReleaseGroups(
    String title, {
    String artist = '',
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return const [];
    final query = artist.trim().isEmpty
        ? 'releasegroup:"$cleanTitle"'
        : 'releasegroup:"$cleanTitle" AND artist:"${artist.trim()}"';
    final json = await _get('release-group', {'query': query, 'limit': '20'});
    final rows = json['release-groups'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => MusicBrainzReleaseGroup.fromJson(
              Map<String, dynamic>.from(row),
            ))
        .where((release) => release.id.isNotEmpty && release.title.isNotEmpty)
        .toList(growable: false);
  }

  Future<List<MusicBrainzReleaseGroup>> getArtistReleaseGroups(
    String artistMbid, {
    int limit = 100,
  }) async {
    final id = artistMbid.trim();
    if (id.isEmpty) return const [];

    // MusicBrainz caps a page at 100 records. Walk every page so long
    // discographies are not silently truncated at the first response.
    final pageSize = limit.clamp(1, 100).toInt();
    final releases = <MusicBrainzReleaseGroup>[];
    final seenIds = <String>{};
    var offset = 0;

    while (true) {
      final json = await _get('release-group', {
        'artist': id,
        'limit': pageSize.toString(),
        'offset': offset.toString(),
      });
      final rows = json['release-groups'];
      if (rows is! List || rows.isEmpty) break;

      for (final row in rows.whereType<Map>()) {
        final release = MusicBrainzReleaseGroup.fromJson(
          Map<String, dynamic>.from(row),
        );
        if (release.id.isNotEmpty && seenIds.add(release.id)) {
          releases.add(release);
        }
      }

      if (rows.length < pageSize) break;
      offset += rows.length;
    }

    return releases;
  }

  Future<Map<String, dynamic>> _get(
    String resource,
    Map<String, String> parameters,
  ) async {
    final uri = Uri.parse('$_root$resource/').replace(queryParameters: {
      ...parameters,
      'fmt': 'json',
    });
    final key = uri.toString();
    final cached = _cache[key];
    if (cached != null) {
      if (cached.expiresAt.isAfter(DateTime.now())) return cached.value;
      _cache.remove(key);
    }

    // Share an in-progress request when several widgets ask for the same data.
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final request = _fetchAndCache(uri, key);
    _inFlight[key] = request;
    try {
      return await request;
    } finally {
      if (identical(_inFlight[key], request)) _inFlight.remove(key);
    }
  }

  Future<Map<String, dynamic>> _fetchAndCache(Uri uri, String key) async {
    for (var attempt = 0; attempt < _maxAttempts; attempt++) {
      try {
        final response = await _serialized(
          () => _client
              .get(
                uri,
                headers: {
                  'User-Agent': _userAgent,
                  'Accept': 'application/json',
                },
              )
              .timeout(_requestTimeout),
        );

        if (response.statusCode == 200) {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          if (decoded is! Map) {
            throw const FormatException('Invalid MusicBrainz response');
          }
          final value = Map<String, dynamic>.from(decoded);
          _cache[key] = _CachedResponse(
            value,
            DateTime.now().add(_cacheDuration),
          );
          return value;
        }

        if (!_isRetryableStatus(response.statusCode) ||
            attempt == _maxAttempts - 1) {
          throw Exception('MusicBrainz API: HTTP ${response.statusCode}');
        }

        await Future<void>.delayed(_retryDelay(attempt, response));
      } on TimeoutException {
        if (attempt == _maxAttempts - 1) rethrow;
        await Future<void>.delayed(_retryDelay(attempt));
      } on SocketException {
        if (attempt == _maxAttempts - 1) rethrow;
        await Future<void>.delayed(_retryDelay(attempt));
      } on http.ClientException {
        if (attempt == _maxAttempts - 1) rethrow;
        await Future<void>.delayed(_retryDelay(attempt));
      }
    }
    throw StateError('MusicBrainz request exhausted its retry attempts');
  }

  bool _isRetryableStatus(int statusCode) =>
      statusCode == 429 ||
      statusCode == 500 ||
      statusCode == 502 ||
      statusCode == 503 ||
      statusCode == 504;

  Duration _retryDelay(int attempt, [http.Response? response]) {
    final retryAfter = response?.headers['retry-after'];
    final seconds = retryAfter == null ? null : int.tryParse(retryAfter);
    if (seconds != null) {
      return Duration(seconds: seconds.clamp(1, 10).toInt());
    }
    return Duration(seconds: attempt + 1);
  }

  Future<T> _serialized<T>(Future<T> Function() action) async {
    final previous = _queue;
    final release = Completer<void>();
    _queue = release.future;
    await previous;
    try {
      final last = _lastRequestAt;
      if (last != null) {
        final elapsed = DateTime.now().difference(last);
        final remaining = _minimumRequestInterval - elapsed;
        if (remaining > Duration.zero) await Future<void>.delayed(remaining);
      }
      return await action();
    } finally {
      _lastRequestAt = DateTime.now();
      release.complete();
    }
  }

  void dispose() => _client.close();
}

class _CachedResponse {
  final Map<String, dynamic> value;
  final DateTime expiresAt;
  const _CachedResponse(this.value, this.expiresAt);
}
)
      .firstMatch(value.trim());
  if (match == null) return null;
  return '${match.group(1)}-${match.group(2) ?? '00'}-${match.group(3) ?? '00'}';
}

class MusicBrainzService {
  static const String _root = 'https://musicbrainz.org/ws/2/';
  static const String _userAgent =
      'MUSIC-ONE/2.30.0 (https://github.com/Bezperspektivn9k/MUSIC-ONE)';
  static const Duration _minimumInterval = Duration(seconds: 1);
  static const Duration _cacheDuration = Duration(hours: 6);
  static const int _maxAttempts = 3;
  static const Duration _requestTimeout = Duration(seconds: 20);

  final http.Client _client;
  final Duration _minimumRequestInterval;
  final Map<String, _CachedResponse> _cache = {};
  final Map<String, Future<Map<String, dynamic>>> _inFlight = {};
  Future<void> _queue = Future<void>.value();
  DateTime? _lastRequestAt;

  MusicBrainzService({
    http.Client? client,
    Duration minimumRequestInterval = _minimumInterval,
  })  : _client = client ?? http.Client(),
        _minimumRequestInterval = minimumRequestInterval;

  Future<List<MusicBrainzArtist>> searchArtists(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    final json = await _get('artist', {'query': clean, 'limit': '20'});
    final rows = json['artists'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => MusicBrainzArtist.fromJson(Map<String, dynamic>.from(row)))
        .where((artist) => artist.id.isNotEmpty && artist.name.isNotEmpty)
        .toList(growable: false);
  }

  Future<List<MusicBrainzReleaseGroup>> searchReleaseGroups(
    String title, {
    String artist = '',
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return const [];
    final query = artist.trim().isEmpty
        ? 'releasegroup:"$cleanTitle"'
        : 'releasegroup:"$cleanTitle" AND artist:"${artist.trim()}"';
    final json = await _get('release-group', {'query': query, 'limit': '20'});
    final rows = json['release-groups'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => MusicBrainzReleaseGroup.fromJson(
              Map<String, dynamic>.from(row),
            ))
        .where((release) => release.id.isNotEmpty && release.title.isNotEmpty)
        .toList(growable: false);
  }

  Future<List<MusicBrainzReleaseGroup>> getArtistReleaseGroups(
    String artistMbid, {
    int limit = 100,
  }) async {
    final id = artistMbid.trim();
    if (id.isEmpty) return const [];

    // MusicBrainz caps a page at 100 records. Walk every page so long
    // discographies are not silently truncated at the first response.
    final pageSize = limit.clamp(1, 100).toInt();
    final releases = <MusicBrainzReleaseGroup>[];
    final seenIds = <String>{};
    var offset = 0;

    while (true) {
      final json = await _get('release-group', {
        'artist': id,
        'limit': pageSize.toString(),
        'offset': offset.toString(),
      });
      final rows = json['release-groups'];
      if (rows is! List || rows.isEmpty) break;

      for (final row in rows.whereType<Map>()) {
        final release = MusicBrainzReleaseGroup.fromJson(
          Map<String, dynamic>.from(row),
        );
        if (release.id.isNotEmpty && seenIds.add(release.id)) {
          releases.add(release);
        }
      }

      if (rows.length < pageSize) break;
      offset += rows.length;
    }

    return releases;
  }

  Future<Map<String, dynamic>> _get(
    String resource,
    Map<String, String> parameters,
  ) async {
    final uri = Uri.parse('$_root$resource/').replace(queryParameters: {
      ...parameters,
      'fmt': 'json',
    });
    final key = uri.toString();
    final cached = _cache[key];
    if (cached != null) {
      if (cached.expiresAt.isAfter(DateTime.now())) return cached.value;
      _cache.remove(key);
    }

    // Share an in-progress request when several widgets ask for the same data.
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final request = _fetchAndCache(uri, key);
    _inFlight[key] = request;
    try {
      return await request;
    } finally {
      if (identical(_inFlight[key], request)) _inFlight.remove(key);
    }
  }

  Future<Map<String, dynamic>> _fetchAndCache(Uri uri, String key) async {
    for (var attempt = 0; attempt < _maxAttempts; attempt++) {
      try {
        final response = await _serialized(
          () => _client
              .get(
                uri,
                headers: {
                  'User-Agent': _userAgent,
                  'Accept': 'application/json',
                },
              )
              .timeout(_requestTimeout),
        );

        if (response.statusCode == 200) {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          if (decoded is! Map) {
            throw const FormatException('Invalid MusicBrainz response');
          }
          final value = Map<String, dynamic>.from(decoded);
          _cache[key] = _CachedResponse(
            value,
            DateTime.now().add(_cacheDuration),
          );
          return value;
        }

        if (!_isRetryableStatus(response.statusCode) ||
            attempt == _maxAttempts - 1) {
          throw Exception('MusicBrainz API: HTTP ${response.statusCode}');
        }

        await Future<void>.delayed(_retryDelay(attempt, response));
      } on TimeoutException {
        if (attempt == _maxAttempts - 1) rethrow;
        await Future<void>.delayed(_retryDelay(attempt));
      } on SocketException {
        if (attempt == _maxAttempts - 1) rethrow;
        await Future<void>.delayed(_retryDelay(attempt));
      } on http.ClientException {
        if (attempt == _maxAttempts - 1) rethrow;
        await Future<void>.delayed(_retryDelay(attempt));
      }
    }
    throw StateError('MusicBrainz request exhausted its retry attempts');
  }

  bool _isRetryableStatus(int statusCode) =>
      statusCode == 429 ||
      statusCode == 500 ||
      statusCode == 502 ||
      statusCode == 503 ||
      statusCode == 504;

  Duration _retryDelay(int attempt, [http.Response? response]) {
    final retryAfter = response?.headers['retry-after'];
    final seconds = retryAfter == null ? null : int.tryParse(retryAfter);
    if (seconds != null) {
      return Duration(seconds: seconds.clamp(1, 10).toInt());
    }
    return Duration(seconds: attempt + 1);
  }

  Future<T> _serialized<T>(Future<T> Function() action) async {
    final previous = _queue;
    final release = Completer<void>();
    _queue = release.future;
    await previous;
    try {
      final last = _lastRequestAt;
      if (last != null) {
        final elapsed = DateTime.now().difference(last);
        final remaining = _minimumRequestInterval - elapsed;
        if (remaining > Duration.zero) await Future<void>.delayed(remaining);
      }
      return await action();
    } finally {
      _lastRequestAt = DateTime.now();
      release.complete();
    }
  }

  void dispose() => _client.close();
}

class _CachedResponse {
  final Map<String, dynamic> value;
  final DateTime expiresAt;
  const _CachedResponse(this.value, this.expiresAt);
}
