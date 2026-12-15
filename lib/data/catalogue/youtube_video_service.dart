import 'dart:convert';

import 'package:http/http.dart' as http;

class YouTubeVideoMatch {
  final String videoId;
  final String title;
  final String channel;
  final String thumbnailUrl;

  const YouTubeVideoMatch({
    required this.videoId,
    required this.title,
    required this.channel,
    required this.thumbnailUrl,
  });
}

class _YouTubeSearchCacheEntry {
  final List<YouTubeVideoMatch> results;
  final DateTime expiresAt;

  const _YouTubeSearchCacheEntry({
    required this.results,
    required this.expiresAt,
  });
}

/// Uses the official YouTube Data API search endpoint. The selected result is
/// still played through YouTube's official IFrame player in the app.
class YouTubeVideoService {
  static final http.Client _sharedClient = http.Client();
  static const int _maxCachedSearches = 24;
  static const Duration _cacheDuration = Duration(minutes: 5);

  final http.Client _client;
  final bool _ownsClient;
  final Map<String, _YouTubeSearchCacheEntry> _cache = {};
  final Map<String, Future<List<YouTubeVideoMatch>>> _inFlight = {};

  YouTubeVideoService({http.Client? client})
    : _client = client ?? _sharedClient,
      _ownsClient = client != null;

  Future<List<YouTubeVideoMatch>> search({
    required String query,
    required String apiKey,
  }) async {
    final cleanKey = apiKey.trim();
    final cleanQuery = query.trim();
    if (cleanKey.isEmpty) {
      throw Exception('Добавь YouTube API key в настройках видеоклипа.');
    }
    if (cleanQuery.isEmpty) return const <YouTubeVideoMatch>[];

    // The key is kept only in this in-memory cache key and is never persisted.
    final cacheKey = '$cleanKey\u0000${cleanQuery.toLowerCase()}';
    final now = DateTime.now();
    final cached = _cache[cacheKey];
    if (cached != null) {
      if (cached.expiresAt.isAfter(now)) return cached.results;
      _cache.remove(cacheKey);
    }

    final pending = _inFlight[cacheKey];
    if (pending != null) return pending;

    final request = _fetch(cleanQuery, cleanKey);
    _inFlight[cacheKey] = request;
    try {
      final results = await request;
      _cache[cacheKey] = _YouTubeSearchCacheEntry(
        results: results,
        expiresAt: DateTime.now().add(_cacheDuration),
      );
      while (_cache.length > _maxCachedSearches) {
        _cache.remove(_cache.keys.first);
      }
      return results;
    } finally {
      if (identical(_inFlight[cacheKey], request)) {
        _inFlight.remove(cacheKey);
      }
    }
  }

  Future<List<YouTubeVideoMatch>> _fetch(String query, String apiKey) async {
    final uri = Uri.https('www.googleapis.com', '/youtube/v3/search', {
      'part': 'snippet',
      'type': 'video',
      'videoEmbeddable': 'true',
      'videoSyndicated': 'true',
      'maxResults': '8',
      'q': query,
      'key': apiKey,
    });
    final response = await _client
        .get(uri)
        .timeout(const Duration(seconds: 18));
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode != 200) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = error is Map ? error['message']?.toString() : null;
      throw Exception(message ?? 'YouTube API: HTTP ${response.statusCode}');
    }
    if (decoded is! Map || decoded['items'] is! List) {
      throw const FormatException('Неожиданный ответ YouTube API');
    }

    return (decoded['items'] as List)
        .whereType<Map>()
        .map((item) {
          final id = item['id'] is Map
              ? item['id']['videoId']?.toString() ?? ''
              : '';
          final snippet = item['snippet'] is Map
              ? Map<String, dynamic>.from(item['snippet'] as Map)
              : <String, dynamic>{};
          final thumbnails = snippet['thumbnails'] is Map
              ? Map<String, dynamic>.from(snippet['thumbnails'] as Map)
              : <String, dynamic>{};
          final medium = thumbnails['medium'] is Map
              ? Map<String, dynamic>.from(thumbnails['medium'] as Map)
              : <String, dynamic>{};
          final high = thumbnails['high'] is Map
              ? Map<String, dynamic>.from(thumbnails['high'] as Map)
              : <String, dynamic>{};
          return YouTubeVideoMatch(
            videoId: id,
            title: snippet['title']?.toString() ?? '',
            channel: snippet['channelTitle']?.toString() ?? '',
            thumbnailUrl: (high['url'] ?? medium['url'] ?? '').toString(),
          );
        })
        .where((match) => match.videoId.isNotEmpty)
        .toList(growable: false);
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
