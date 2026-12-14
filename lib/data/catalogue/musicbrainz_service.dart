import 'dart:async';
import 'dart:convert';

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

class MusicBrainzService {
  static const String _root = 'https://musicbrainz.org/ws/2/';
  static const String _userAgent =
      'MUSIC-ONE/2.30.0 (https://github.com/Bezperspektivn9k/MUSIC-ONE)';
  static const Duration _minimumInterval = Duration(seconds: 1);
  static const Duration _cacheDuration = Duration(hours: 6);

  final http.Client _client;
  final Map<String, _CachedResponse> _cache = {};
  Future<void> _queue = Future<void>.value();
  DateTime? _lastRequestAt;

  MusicBrainzService({http.Client? client}) : _client = client ?? http.Client();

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
    final json = await _get('release-group', {
      'artist': id,
      'limit': limit.clamp(1, 100).toString(),
      'fmt': 'json',
    });
    final rows = json['release-groups'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => MusicBrainzReleaseGroup.fromJson(
              Map<String, dynamic>.from(row),
            ))
        .where((release) => release.id.isNotEmpty)
        .toList(growable: false);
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
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.value;
    }

    final response = await _serialized(() => _client
        .get(uri, headers: {'User-Agent': _userAgent, 'Accept': 'application/json'})
        .timeout(const Duration(seconds: 20)));
    if (response.statusCode != 200) {
      throw Exception('MusicBrainz API: HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) throw const FormatException('Invalid MusicBrainz response');
    final value = Map<String, dynamic>.from(decoded);
    _cache[key] = _CachedResponse(
      value,
      DateTime.now().add(_cacheDuration),
    );
    return value;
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
        final remaining = _minimumInterval - elapsed;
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
