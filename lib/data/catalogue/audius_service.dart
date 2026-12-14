import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../music_track.dart';
import '../../music_catalogue.dart';

/// Read-only client for the Audius open music catalogue.
/// Tracks remain attributed to their original Audius artist pages.
class AudiusService implements AudioCatalogueSource {
  static final http.Client _client = http.Client();
  static const String _apiRoot = 'https://api.audius.co/v1/';

  @override
  Future<List<MusicTrack>> getPopular() => getTrending();

  Future<List<MusicTrack>> getTrending({int limit = 50}) async {
    final rows = await _request('tracks/trending', {
      'time': 'week',
      'limit': limit.clamp(1, 100).toString(),
    });
    return _parseTracks(rows);
  }

  @override
  Future<List<MusicTrack>> getLatest({int limit = 50}) async {
    final rows = await _request('tracks/latest', {
      'limit': limit.clamp(1, 100).toString(),
    });
    return _parseTracks(rows);
  }

  @override
  Future<List<MusicTrack>> search(String query, {int limit = 30}) async {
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
  }
}
