import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/entities/catalog_entities.dart';
import '../../music_track.dart';
import '../../music_catalogue.dart';

const String jamendoClientId = '426dc8d5';

class _JamendoResponseCacheEntry {
  final List<Map<String, dynamic>> rows;
  final DateTime expiresAt;
  const _JamendoResponseCacheEntry({required this.rows, required this.expiresAt});
}

class JamendoService implements AudioCatalogueSource, JamendoCatalogueFeatures {
  static final http.Client _client = http.Client();
  static final Map<String, _JamendoResponseCacheEntry> _responseCache = {};
  static final Map<String, Future<List<Map<String, dynamic>>>> _inFlightRequests = {};
  // Keep the in-memory catalogue cache bounded: album responses can contain
  // hundreds of nested track objects each.
  static const int _maxCachedResponses = 48;
  static const String _baseUrl = 'https://api.jamendo.com/v3.0/tracks/';
  static const String _apiRoot = 'https://api.jamendo.com/v3.0/';

  @override
  Future<List<MusicTrack>> getPopular() => _request({
        'order': 'popularity_week',
        'limit': '100',
      });

  Future<List<MusicTrack>> getNewReleases() => _request({
        'order': 'releasedate_desc',
        'limit': '100',
      });

  @override
  Future<List<MusicTrack>> getLatest() => getNewReleases();

  @override
  Future<List<MusicTrack>> search(String query) => _request({
        'search': query,
        'limit': '100',
        'order': 'relevance',
      });

  @override
  Future<List<MusicTrack>> getTracksByGenre(String genre) => _request({
        'tags': genre,
        'limit': '40',
        'boost': 'popularity_month',
      });

  @override
  Future<List<MusicTrack>> getGenreRecommendations(List<String> genres) async {
    final batches = await Future.wait(
      genres.take(8).map((genre) async {
        try {
          // Use Jamendo's tag filter instead of free-text search so genre
          // preferences return tracks actually classified in that genre.
          return await getTracksByGenre(genre);
        } catch (_) {
          // An unavailable genre must not break the whole recommendation shelf.
          return <MusicTrack>[];
        }
      }),
    );
    final collected = <MusicTrack>[];
    final seen = <String>{};
    for (final batch in batches) {
      for (final track in batch) {
        if (seen.add(track.id)) collected.add(track);
      }
    }
    return collected.take(24).toList();
  }

  @override
  Future<List<MusicTrack>> getArtistRecommendations(List<MusicArtist> artists) async {
    final collected = <MusicTrack>[];
    final seen = <String>{};

    // Process every saved artist, but keep requests in small batches.
    // Stop as soon as the recommendation shelf has enough unique tracks.
    for (var start = 0; start < artists.length && collected.length < 24; start += 5) {
      final artistBatch = artists.skip(start).take(5);
      final results = await Future.wait(
        artistBatch.map((artist) async {
          try {
            return await getArtistTracks(artist.id, artistName: artist.name);
          } catch (_) {
            return <MusicTrack>[];
          }
        }),
      );

      for (final tracks in results) {
        for (final track in tracks) {
          if (seen.add(track.id)) {
            collected.add(track);
            if (collected.length == 24) break;
          }
        }
        if (collected.length == 24) break;
      }
    }

    return collected;
  }

  @override
  Future<List<MusicArtist>> searchArtists(String query) async {
    final rows = await _requestEndpoint('artists/', {'namesearch': query, 'limit': '30'});
    return rows.map(MusicArtist.fromJson).where((item) => item.id.isNotEmpty).toList();
  }

  @override
  Future<List<MusicAlbum>> searchAlbums(String query) async {
    final rows = await _requestEndpoint('albums/', {'namesearch': query, 'limit': '30', 'order': 'popularity_week'});
    return rows.map(MusicAlbum.fromJson).where((item) => item.id.isNotEmpty).toList();
  }

  @override
  Future<MusicArtist?> getArtist(String id) async {
    if (id.trim().isEmpty) return null;
    final rows = await _requestEndpoint('artists/', {'id': id, 'limit': '1', 'hasimage': 'true'});
    if (rows.isEmpty) return null;
    final artist = MusicArtist.fromJson(rows.first);
    return artist.id.isEmpty ? null : artist;
  }

  @override
  Future<MusicAlbum?> getAlbum(String id) async {
    if (id.trim().isEmpty) return null;
    final rows = await _requestEndpoint('albums/', {'id': id, 'limit': '1'});
    if (rows.isEmpty) return null;
    final album = MusicAlbum.fromJson(rows.first);
    return album.id.isEmpty ? null : album;
  }

  @override
  Future<ArtistMusicInfo> getArtistMusicInfo(String id) async {
    final rows = await _requestEndpoint('artists/musicinfo/', {'id': id, 'limit': '1'});
    if (rows.isEmpty) return const ArtistMusicInfo(tags: [], description: '');
    final musicInfo = rows.first['musicinfo'];
    if (musicInfo is! Map) return const ArtistMusicInfo(tags: [], description: '');
    final tagsRaw = musicInfo['tags'];
    final tags = tagsRaw is List ? tagsRaw.map((value) => value.toString()).where((value) => value.trim().isNotEmpty).toList() : <String>[];
    final descriptions = musicInfo['description'];
    final description = descriptions is Map ? (descriptions['en'] ?? descriptions['ru'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), ' ').trim() : '';
    return ArtistMusicInfo(tags: tags, description: description);
  }

  @override
  Future<List<MusicArtist>> getSimilarArtists(List<String> tags, String currentArtistId) async {
    final batches = await Future.wait(
      tags.take(3).map((tag) async {
        try {
          return await _requestEndpoint('artists/musicinfo/', {
            'tag': tag,
            'limit': '12',
            'order': 'popularity_week',
            'hasimage': 'true',
          });
        } catch (_) {
          return <Map<String, dynamic>>[];
        }
      }),
    );
    final results = <MusicArtist>[];
    final seen = <String>{currentArtistId};
    for (final rows in batches) {
      for (final row in rows) {
        final artist = MusicArtist.fromJson(row);
        if (artist.id.isNotEmpty && seen.add(artist.id)) {
          results.add(artist);
          if (results.length >= 12) return results;
        }
      }
    }
    return results;
  }

  @override
  Future<List<MusicAlbum>> getArtistAlbums(String id) async {
    if (id.trim().isEmpty) return [];
    final rows = await _requestEndpoint('albums/', {
      'artist_id': id, 'limit': '30', 'order': 'popularity_week',
    });
    return rows.map(MusicAlbum.fromJson).where((item) => item.id.isNotEmpty).toList();
  }

  @override
  Future<List<MusicTrack>> getArtistTracks(String id, {String artistName = ''}) async {
    if (id.trim().isEmpty) return [];
    final rows = await _requestEndpoint('artists/tracks/', {
      'artist_id': id,
      // Jamendo allows up to 200 results per request; 40 was hiding
      // tracks from artists with larger catalogues.
      'limit': '200',
      'order': 'popularity_week',
      'track_type': 'single albumtrack',
      'audioformat': 'mp32',
    });
    return musicTracksFromJamendoRows(
      rows,
      fallbackArtistName: artistName,
      fallbackArtistId: id,
    ).where((item) => item.id.isNotEmpty && item.audio.isNotEmpty)
        .toList();
  }

  @override
  Future<List<MusicTrack>> getAlbumTracks(String id) async {
    if (id.trim().isEmpty) return [];
    List<Map<String, dynamic>> rows;
    try {
      // albums/tracks returns album objects containing a nested "tracks"
      // array, not flat track objects. Parse both response shapes centrally.
      rows = await _requestEndpoint('albums/tracks/', {
        'id': id,
        'limit': '200',
        'audioformat': 'mp32',
      });
    } catch (error) {
      // Fall back to the flat tracks endpoint during temporary gateway errors.
      if (!_isTemporaryServerError(error)) rethrow;
      rows = await _requestEndpoint('tracks/', {
        'album_id': id,
        'limit': '200',
        'audioformat': 'mp32',
        'type': 'albumtrack',
        'include': 'musicinfo',
      });
    }
    return musicTracksFromJamendoRows(rows)
        .where((item) => item.id.isNotEmpty && item.audio.isNotEmpty)
        .toList();
  }

  bool _isTemporaryServerError(Object error) {
    final message = error.toString();
    return message.contains('429') ||
        message.contains('502') ||
        message.contains('503') ||
        message.contains('504');
  }

  Future<List<Map<String, dynamic>>> _requestEndpoint(String endpoint, Map<String, String> parameters) {
    final uri = Uri.parse('$_apiRoot$endpoint').replace(queryParameters: {
      'client_id': jamendoClientId,
      'format': 'json',
      'audiodlformat': 'mp32',
      'imagesize': '300',
      ...parameters,
    });
    return _requestRows(uri);
  }

  Future<List<Map<String, dynamic>>> _requestRows(Uri uri) async {
    final key = uri.toString();
    final cached = _responseCache[key];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.rows;
    }
    if (cached != null) _responseCache.remove(key);

    final pending = _inFlightRequests[key];
    if (pending != null) return pending;

    final request = () async {
      http.Response response;
      for (var attempt = 0; ; attempt++) {
        response = await _client.get(uri).timeout(const Duration(seconds: 20));
        if (response.statusCode == 200) break;

        final retryable = response.statusCode == 429 ||
            response.statusCode == 502 ||
            response.statusCode == 503 ||
            response.statusCode == 504;
        if (!retryable || attempt >= 2) {
          throw Exception('Ошибка сервера: ${response.statusCode}');
        }
        // Jamendo occasionally returns gateway/rate-limit errors. Retry
        // briefly before surfacing the failure to the UI.
        await Future.delayed(Duration(milliseconds: 450 * (attempt + 1)));
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded['headers']?['status'] != 'success') {
        throw Exception(decoded['headers']?['error_message'] ?? 'Ошибка Jamendo API');
      }
      final rows = decoded['results'] as List<dynamic>? ?? [];
      return rows.map((item) => Map<String, dynamic>.from(item as Map)).toList(growable: false);
    }();

    _inFlightRequests[key] = request;
    try {
      final rows = await request;
      final ttl = uri.queryParameters.containsKey('search') ||
              uri.queryParameters.containsKey('namesearch')
          ? const Duration(minutes: 2)
          : const Duration(minutes: 10);
      _responseCache[key] = _JamendoResponseCacheEntry(
        rows: rows,
        expiresAt: DateTime.now().add(ttl),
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

  Future<List<MusicTrack>> _request(Map<String, String> parameters) async {
    final uri = Uri.parse(_baseUrl).replace(queryParameters: {
      'client_id': jamendoClientId,
      'format': 'json',
      'audioformat': 'mp32',
      'audiodlformat': 'mp32',
      'imagesize': '300',
      'include': 'musicinfo',
      'type': 'single albumtrack',
      ...parameters,
    });
    final results = await _requestRows(uri);
    return results
        .map(MusicTrack.fromJson)
        .where((track) => track.id.isNotEmpty && track.audio.isNotEmpty)
        .toList();
  }
}
