import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../music_track.dart';
import '../../music_catalogue.dart';

class _AudiusResponseCacheEntry {
  final List<Map<String, dynamic>> rows;
  final DateTime expiresAt;

  const _AudiusResponseCacheEntry({
    required this.rows,
    required this.expiresAt,
  });
}

/// Read-only client for the Audius open music catalogue.
/// Tracks remain attributed to their original Audius artist pages.
class AudiusService implements AudioCatalogueSource {
  static final http.Client _sharedClient = http.Client();

  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _now;
  final Map<String, _AudiusResponseCacheEntry> _responseCache = {};
  final Map<String, Future<List<Map<String, dynamic>>>> _inFlightRequests = {};

  static const String _apiRoot = 'https://api.audius.co/v1/';
  static const int _maxCachedResponses = 48;

  AudiusService({http.Client? client, DateTime Function()? now})
      : _client = client ?? _sharedClient,
        _ownsClient = client != null,
        _now = now ?? DateTime.now;

  @override
  Future<List<MusicTrack>> getPopular() => getTrending();

  Future<List<MusicTrack>> getTrending({int limit = 100}) async {
    final rows = await _request('tracks/trending', {
      'time': 'week',
      'limit': limit.clamp(1, 100).toString(),
    });
    return _parseTracks(rows);
  }

  @override
  Future<List<MusicTrack>> getLatest({int limit = 100}) async {
    final rows = await _request('tracks/latest', {
      'limit': limit.clamp(1, 100).toString(),
    });
    return _parseTracks(rows);
  }

  @override
  Future<List<MusicTrack>> search(String query, {int limit = 100}) async {
    final clean = query.trim();
    if (clean.length < 2) return const <MusicTrack>[];
    final rows = await _request('tracks/search', {
      'query': clean,
      'limit': limit.clamp(1, 100).toString(),
      'sort_method': 'relevant',
    });
    return _parseTracks(rows);
  }

  List<MusicTrack> _parseTracks(List<Map<String, dynamic>> rows) {
    return rows
        .where((row) => row['isStreamable'] != false && row['isStreamable']?.toString() != 'false')
        .map(MusicTrack.fromAudiusJson)
        .where((track) => track.id.isNotEmpty && track.audio.isNotEmpty)
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> _request(
    String endpoint,
    Map<String, String> parameters,
  ) async {
    final uri = Uri.parse('$_apiRoot$endpoint').replace(
      queryParameters: parameters,
    );
    final key = uri.toString();
    final now = _now();
    final cached = _responseCache[key];
    if (cached != null) {
      if (cached.expiresAt.isAfter(now)) return cached.rows;
      _responseCache.remove(key);
    }

    // Share an in-progress request when several screens ask for the same data.
    final pending = _inFlightRequests[key];
    if (pending != null) return pending;

    final request = () async {
      final response = await _client.get(uri).timeout(const Duration(seconds: 18));
      if (response.statusCode != 200) {
        throw Exception('Audius API: HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map || decoded['data'] is! List) {
        throw const FormatException('Неожиданный ответ Audius API');
      }
      return (decoded['data'] as List)
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
    }();

    _inFlightRequests[key] = request;
    try {
      final rows = await request;
      // Search results change more frequently than curated catalogue shelves.
      final ttl = endpoint.endsWith('/search')
          ? const Duration(minutes: 2)
          : const Duration(minutes: 5);
      _responseCache[key] = _AudiusResponseCacheEntry(
        rows: rows,
        expiresAt: _now().add(ttl),
      );
      while (_responseCache.length > _maxCachedResponses) {
        _responseCache.remove(_responseCache.keys.first);
      }
      return rows;
    } finally {
      if (identical(_inFlightRequests[key], request)) {
        _inFlightRequests.remove(key);
      }
    }
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
