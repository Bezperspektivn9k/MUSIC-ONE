import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'audio_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:palette_generator/palette_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'account_service.dart';
import 'account_panel.dart';

import 'lyrics_service.dart';
import 'recommendation_service.dart';
import 'music_track.dart';
import 'library_experience.dart';
import 'listening_history.dart';
import 'offline_downloads.dart';
import 'audio_sections.dart';
import 'catalogue_tools.dart';

export 'music_track.dart' show MusicTrack, musicTracksFromJamendoRows;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AccountService.initialize();
  initializeAudioEngine();
  runApp(const MusicOneApp());
}

const String jamendoClientId = '426dc8d5';
const Color defaultAccent = Color(0xFFE54868);

List<MusicTrack> buildPlaybackQueue({
  required Iterable<MusicTrack> source,
  required MusicTrack selected,
  required bool shuffle,
  Random? random,
}) {
  final unique = <String, MusicTrack>{};
  for (final track in source) {
    if (track.id.isNotEmpty && track.audio.isNotEmpty) {
      unique[track.id] = track;
    }
  }
  unique[selected.id] = selected;
  final remaining = unique.values
      .where((track) => track.id != selected.id)
      .toList();
  if (shuffle) remaining.shuffle(random ?? Random());
  return [selected, ...remaining];
}

/// Filters a local collection by title, artist, or album and sorts a copy.
/// The source collection is never mutated, preserving custom playlist order.
List<MusicTrack> reorderMusicTracks({
  required Iterable<MusicTrack> tracks,
  required int oldIndex,
  required int newIndex,
}) {
  final result = List<MusicTrack>.from(tracks);
  if (oldIndex < 0 || oldIndex >= result.length ||
      newIndex < 0 || newIndex >= result.length || oldIndex == newIndex) {
    return result;
  }
  final track = result.removeAt(oldIndex);
  result.insert(newIndex, track);
  return result;
}

List<MusicTrack> removeUnplayableMusicTracks(Iterable<MusicTrack> tracks) =>
    tracks.where((track) => track.audio.trim().isNotEmpty).toList();

List<MusicTrack> removeDuplicateMusicTracks(Iterable<MusicTrack> tracks) {
  final seen = <String>{};
  final result = <MusicTrack>[];
  for (final track in tracks) {
    final fallback = '${track.audio.trim().toLowerCase()}|${track.title.trim().toLowerCase()}|${track.artist.trim().toLowerCase()}';
    final key = track.id.isNotEmpty ? 'id:${track.id}' : 'fallback:$fallback';
    if (seen.add(key)) result.add(track);
  }
  return result;
}

String buildM3uPlaylist(Iterable<MusicTrack> tracks) {
  final playable = tracks.where((track) => track.audio.trim().isNotEmpty);
  final lines = <String>['#EXTM3U'];
  for (final track in playable) {
    final title = track.title.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    final artist = track.artist.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    lines
      ..add('#EXTINF:${track.duration > 0 ? track.duration : -1},$artist - $title')
      ..add(track.audio.trim());
  }
  return lines.join('\n');
}

/// Parses extended M3U into playable online tracks. Local paths are ignored.
List<MusicTrack> parseM3uPlaylist(String raw) {
  final tracks = <MusicTrack>[];
  final seenUrls = <String>{};
  String? pendingTitle;
  var pendingDuration = 0;

  for (final sourceLine in raw.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'))) {
    final line = sourceLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF:')) {
      final comma = line.indexOf(',');
      if (comma < 0) {
        pendingTitle = null;
        pendingDuration = 0;
        continue;
      }
      pendingDuration = int.tryParse(line.substring(8, comma).trim()) ?? 0;
      pendingTitle = line.substring(comma + 1).trim();
      continue;
    }
    if (line.startsWith('#')) continue;

    final uri = Uri.tryParse(line);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      pendingTitle = null;
      pendingDuration = 0;
      continue;
    }
    final audio = uri.toString();
    if (!seenUrls.add(audio.toLowerCase())) {
      pendingTitle = null;
      pendingDuration = 0;
      continue;
    }

    var title = pendingTitle ?? '';
    var artist = '';
    final separator = title.indexOf(' - ');
    if (separator > 0) {
      artist = title.substring(0, separator).trim();
      title = title.substring(separator + 3).trim();
    }
    if (title.isEmpty) {
      final segment = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
      if (segment.isEmpty) {
        title = 'Без названия';
      } else {
        try {
          title = Uri.decodeComponent(segment);
        } on FormatException {
          title = segment;
        }
      }
    }
    tracks.add(MusicTrack(
      id: 'm3u:$audio',
      title: title,
      artist: artist.isEmpty ? 'Неизвестный исполнитель' : artist,
      album: '',
      image: '',
      audio: audio,
      license: '',
      shareUrl: '',
      duration: pendingDuration > 0 ? pendingDuration : 0,
    ));
    pendingTitle = null;
    pendingDuration = 0;
  }
  return tracks;
}

Set<String> togglePlaylistTrackSelection({
  required Iterable<String> selectedIds,
  required Iterable<MusicTrack> visibleTracks,
}) {
  final result = Set<String>.from(selectedIds);
  final visibleIds = visibleTracks.map((track) => track.id).toSet();
  if (visibleIds.isEmpty) return result;

  if (visibleIds.every(result.contains)) {
    result.removeAll(visibleIds);
  } else {
    result.addAll(visibleIds);
  }
  return result;
}

Set<String> invertPlaylistTrackSelection({
  required Iterable<String> selectedIds,
  required Iterable<MusicTrack> visibleTracks,
}) {
  final result = Set<String>.from(selectedIds);
  for (final track in visibleTracks) {
    if (!result.add(track.id)) result.remove(track.id);
  }
  return result;
}

List<MusicTrack> mergeMusicTracks({
  required Iterable<MusicTrack> existing,
  required Iterable<MusicTrack> incoming,
}) {
  final result = <MusicTrack>[];
  final seen = <String>{};
  for (final track in [...existing, ...incoming]) {
    final fallback = '${track.audio.trim().toLowerCase()}|${track.title.trim().toLowerCase()}|${track.artist.trim().toLowerCase()}';
    final key = track.id.isNotEmpty ? 'id:${track.id}' : 'fallback:$fallback';
    if (seen.add(key)) result.add(track);
  }
  return result;
}

List<MusicTrack> appendTracksToPlaybackQueue({
  required Iterable<MusicTrack> queue,
  required Iterable<MusicTrack> incoming,
  MusicTrack? currentTrack,
}) {
  final existing = queue.toList();
  if (existing.isEmpty && currentTrack != null) existing.add(currentTrack);
  return mergeMusicTracks(existing: existing, incoming: incoming);
}

({List<MusicTrack> source, List<MusicTrack> destination}) moveMusicTracksBetweenPlaylists({
  required Iterable<MusicTrack> source,
  required Iterable<MusicTrack> destination,
  required Set<String> selectedIds,
}) {
  final moving = source.where((track) => selectedIds.contains(track.id)).toList();
  final remaining = source.where((track) => !selectedIds.contains(track.id)).toList();
  return (
    source: remaining,
    destination: mergeMusicTracks(existing: destination, incoming: moving),
  );
}

String summarizePlaylist(Iterable<MusicTrack> tracks) {
  final items = tracks.toList();
  if (items.isEmpty) return 'Плейлист пуст';

  var totalSeconds = 0;
  final artists = <String>{};
  for (final track in items) {
    if (track.duration > 0) totalSeconds += track.duration;
    final artist = track.artist.trim();
    if (artist.isNotEmpty) artists.add(artist.toLowerCase());
  }

  final durationLabel = totalSeconds <= 0
      ? 'длительность неизвестна'
      : totalSeconds >= 3600
          ? '${totalSeconds ~/ 3600} ч ${(totalSeconds % 3600) ~/ 60} мин'
          : '${totalSeconds ~/ 60} мин';
  return '${items.length} композиций · $durationLabel · ${artists.length} исполнителей';
}

List<MapEntry<String, List<MusicTrack>>> filterAndSortPlaylists({
  required Map<String, List<MusicTrack>> playlists,
  required String query,
  required String sortMode,
}) {
  final normalizedQuery = query.trim().toLowerCase();
  final result = playlists.entries.where((entry) {
    if (normalizedQuery.isEmpty) return true;
    if (entry.key.toLowerCase().contains(normalizedQuery)) return true;
    return entry.value.any((track) =>
        track.title.toLowerCase().contains(normalizedQuery) ||
        track.artist.toLowerCase().contains(normalizedQuery) ||
        track.album.toLowerCase().contains(normalizedQuery));
  }).toList();

  switch (sortMode) {
    case 'nameAsc':
      result.sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
      break;
    case 'nameDesc':
      result.sort((a, b) => b.key.toLowerCase().compareTo(a.key.toLowerCase()));
      break;
    case 'tracksDesc':
      result.sort((a, b) {
        final byCount = b.value.length.compareTo(a.value.length);
        return byCount != 0 ? byCount : a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
      break;
    case 'tracksAsc':
      result.sort((a, b) {
        final byCount = a.value.length.compareTo(b.value.length);
        return byCount != 0 ? byCount : a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
      break;
    case 'durationDesc':
      int duration(List<MusicTrack> tracks) =>
          tracks.fold(0, (total, track) => total + (track.duration > 0 ? track.duration : 0));
      result.sort((a, b) {
        final byDuration = duration(b.value).compareTo(duration(a.value));
        return byDuration != 0 ? byDuration : a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
      break;
  }
  return result;
}

int? parseSleepTimerMinutes(String value) {
  final minutes = int.tryParse(value.trim());
  if (minutes == null || minutes < 1 || minutes > 720) return null;
  return minutes;
}

Map<String, dynamic> buildMusicOneBackup(Map<String, Object?> preferences) {
  final data = <String, Object?>{};
  for (final entry in preferences.entries) {
    if ((entry.key.startsWith('music_one_') || entry.key == 'jamendo_favorites') && entry.key != 'music_one_playback_session') {
      data[entry.key] = entry.value;
    }
  }
  return {'format': 'music-one-backup', 'version': 1, 'createdAt': DateTime.now().toUtc().toIso8601String(), 'data': data};
}

Map<String, Object?> parseMusicOneBackup(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map || decoded['format'] != 'music-one-backup' || decoded['version'] != 1 || decoded['data'] is! Map) {
    throw const FormatException('Неподдерживаемый формат резервной копии.');
  }
  final result = <String, Object?>{};
  for (final entry in Map<String, dynamic>.from(decoded['data'] as Map).entries) {
    if ((!entry.key.startsWith('music_one_') && entry.key != 'jamendo_favorites') || entry.key == 'music_one_playback_session') continue;
    final value = entry.value;
    if (value is String || value is bool || value is int || value is double || (value is List && value.every((item) => item is String))) {
      result[entry.key] = value;
    }
  }
  if (result.isEmpty) throw const FormatException('В резервной копии нет данных MUSIC ONE.');
  return result;
}
List<MusicTrack> filterAndSortLibraryTracks({
  required Iterable<MusicTrack> tracks,
  required String query,
  required String sortMode,
  String durationFilter = 'all',
  bool playableOnly = false,
  String genreFilter = 'all',
}) {
  final tokens = query.trim().toLowerCase().split(RegExp(r'\s+'))
    ..removeWhere((token) => token.isEmpty);
  final result = tracks.where((track) {
    final title = track.title.trim().toLowerCase();
    final artist = track.artist.trim().toLowerCase();
    final album = track.album.trim().toLowerCase();

    // Every search term must match. Field prefixes make large collections
    // easier to navigate without changing ordinary free-text search.
    for (final token in tokens) {
      final separator = token.indexOf(':');
      final field = separator > 0 ? token.substring(0, separator) : '';
      final value = separator > 0 ? token.substring(separator + 1) : token;
      if (value.isEmpty) continue;
      final matches = switch (field) {
        'title' => title.contains(value),
        'artist' => artist.contains(value),
        'album' => album.contains(value),
        _ => title.contains(value) || artist.contains(value) || album.contains(value),
      };
      if (!matches) return false;
    }

    if (playableOnly && track.audio.trim().isEmpty) return false;
    if (genreFilter != 'all' && !track.genres.any((genre) => genre.toLowerCase() == genreFilter.toLowerCase())) return false;
    switch (durationFilter) {
      case 'short':
        if (track.duration <= 0 || track.duration >= 180) return false;
        break;
      case 'medium':
        if (track.duration < 180 || track.duration >= 300) return false;
        break;
      case 'long':
        if (track.duration < 300) return false;
        break;
      case 'unknown':
        if (track.duration > 0) return false;
        break;
    }
    return true;
  }).toList();

  switch (sortMode) {
    case 'title':
      result.sort((a, b) =>
          a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      break;
    case 'artist':
      result.sort((a, b) =>
          a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
      break;
    case 'genre':
      result.sort((a, b) {
        final genreA = a.genres.isEmpty ? 'яяяя' : a.genres.first.toLowerCase();
        final genreB = b.genres.isEmpty ? 'яяяя' : b.genres.first.toLowerCase();
        final byGenre = genreA.compareTo(genreB);
        return byGenre != 0 ? byGenre : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
      break;
    case 'album':
      result.sort((a, b) {
        final byAlbum = a.album.toLowerCase().compareTo(b.album.toLowerCase());
        return byAlbum != 0
            ? byAlbum
            : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
      break;
    case 'duration':
      result.sort((a, b) => b.duration.compareTo(a.duration));
      break;
    case 'durationAsc':
      result.sort((a, b) {
        if (a.duration <= 0) return b.duration <= 0 ? 0 : 1;
        if (b.duration <= 0) return -1;
        return a.duration.compareTo(b.duration);
      });
      break;
  }
  return result;
}

class MusicArtist {
  final String id;
  final String name;
  final String image;
  final String website;
  final String shareUrl;
  final String shortUrl;
  const MusicArtist({required this.id, required this.name, required this.image, this.website = '', this.shareUrl = '', this.shortUrl = ''});
  factory MusicArtist.fromJson(Map<String, dynamic> json) => MusicArtist(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? 'Неизвестный исполнитель',
    image: json['image']?.toString() ?? '',
    website: json['website']?.toString() ?? '',
    shareUrl: json['shareurl']?.toString() ?? '',
    shortUrl: json['shorturl']?.toString() ?? '',
  );
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'image': image, 'website': website, 'shareurl': shareUrl, 'shorturl': shortUrl};
}

class ArtistMusicInfo {
  final List<String> tags;
  final String description;
  const ArtistMusicInfo({required this.tags, required this.description});
}

class MusicAlbum {
  final String id;
  final String name;
  final String artist;
  final String image;
  final String artistId;
  final String releaseDate;
  final String shareUrl;
  const MusicAlbum({required this.id, required this.name, required this.artist, required this.image, this.artistId = '', this.releaseDate = '', this.shareUrl = ''});
  factory MusicAlbum.fromJson(Map<String, dynamic> json) => MusicAlbum(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? 'Без названия',
    artist: json['artist_name']?.toString() ?? 'Неизвестный исполнитель',
    image: json['image']?.toString() ?? '',
    artistId: json['artist_id']?.toString() ?? '',
    releaseDate: json['releasedate']?.toString() ?? '',
    shareUrl: json['shareurl']?.toString() ?? '',
  );
}

class _JamendoResponseCacheEntry {
  final List<Map<String, dynamic>> rows;
  final DateTime expiresAt;
  const _JamendoResponseCacheEntry({required this.rows, required this.expiresAt});
}

class JamendoService {
  static final http.Client _client = http.Client();
  static final Map<String, _JamendoResponseCacheEntry> _responseCache = {};
  static final Map<String, Future<List<Map<String, dynamic>>>> _inFlightRequests = {};
  // Keep the in-memory catalogue cache bounded: album responses can contain
  // hundreds of nested track objects each.
  static const int _maxCachedResponses = 48;
  static const String _baseUrl = 'https://api.jamendo.com/v3.0/tracks/';
  static const String _apiRoot = 'https://api.jamendo.com/v3.0/';

  Future<List<MusicTrack>> getPopular() => _request({
        'order': 'popularity_week',
        'limit': '30',
      });

  Future<List<MusicTrack>> getNewReleases() => _request({
        'order': 'releasedate_desc',
        'limit': '80',
      });

  Future<List<MusicTrack>> search(String query) => _request({
        'search': query,
        'limit': '40',
        'order': 'relevance',
      });

  Future<List<MusicTrack>> getTracksByGenre(String genre) => _request({
        'tags': genre,
        'limit': '40',
        'boost': 'popularity_month',
      });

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

  Future<List<MusicArtist>> searchArtists(String query) async {
    final rows = await _requestEndpoint('artists/', {'namesearch': query, 'limit': '30'});
    return rows.map(MusicArtist.fromJson).where((item) => item.id.isNotEmpty).toList();
  }

  Future<List<MusicAlbum>> searchAlbums(String query) async {
    final rows = await _requestEndpoint('albums/', {'namesearch': query, 'limit': '30', 'order': 'popularity_week'});
    return rows.map(MusicAlbum.fromJson).where((item) => item.id.isNotEmpty).toList();
  }

  Future<MusicArtist?> getArtist(String id) async {
    if (id.trim().isEmpty) return null;
    final rows = await _requestEndpoint('artists/', {'id': id, 'limit': '1', 'hasimage': 'true'});
    if (rows.isEmpty) return null;
    final artist = MusicArtist.fromJson(rows.first);
    return artist.id.isEmpty ? null : artist;
  }

  Future<MusicAlbum?> getAlbum(String id) async {
    if (id.trim().isEmpty) return null;
    final rows = await _requestEndpoint('albums/', {'id': id, 'limit': '1'});
    if (rows.isEmpty) return null;
    final album = MusicAlbum.fromJson(rows.first);
    return album.id.isEmpty ? null : album;
  }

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

  Future<List<MusicAlbum>> getArtistAlbums(String id) async {
    if (id.trim().isEmpty) return [];
    final rows = await _requestEndpoint('albums/', {
      'artist_id': id, 'limit': '30', 'order': 'popularity_week',
    });
    return rows.map(MusicAlbum.fromJson).where((item) => item.id.isNotEmpty).toList();
  }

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

class MusicOneApp extends StatelessWidget {
  const MusicOneApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'MUSIC ONE',
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en'), Locale('ru')],
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          fontFamily: defaultTargetPlatform == TargetPlatform.windows ? 'Segoe UI' : null,
          scaffoldBackgroundColor: const Color(0xFF09070C),
          colorScheme: ColorScheme.fromSeed(
            seedColor: defaultAccent,
            brightness: Brightness.dark,
            surface: const Color(0xFF130E18),
          ).copyWith(
            surfaceContainerLowest: const Color(0xFF09070C),
            surfaceContainerLow: const Color(0xFF100B14),
            surfaceContainer: const Color(0xFF19111D),
            surfaceContainerHigh: const Color(0xFF241729),
            outline: const Color(0xFF3A2638),
          ),
          dividerColor: const Color(0xFF392536).withValues(alpha: .72),
          cardTheme: CardThemeData(
            color: const Color(0xFF17101B),
            elevation: 0,
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: Colors.white.withValues(alpha: .065)),
            ),
          ),
          listTileTheme: const ListTileThemeData(
            iconColor: Color(0xFF9AA8B8),
            textColor: Color(0xFFF0F3F8),
            minVerticalPadding: 9,
          ),
          chipTheme: ChipThemeData(
            backgroundColor: const Color(0xFF1B2531),
            selectedColor: defaultAccent.withValues(alpha: .17),
            side: BorderSide(color: Colors.white.withValues(alpha: .075)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
            labelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
          dialogTheme: DialogThemeData(
            backgroundColor: const Color(0xFF17212D),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          ),
          bottomSheetTheme: const BottomSheetThemeData(
            backgroundColor: Color(0xFF141E2A),
            surfaceTintColor: Colors.transparent,
            showDragHandle: true,
            dragHandleColor: Color(0xFF657487),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              backgroundColor: defaultAccent,
              foregroundColor: const Color(0xFF10140E),
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFEAF0F7),
              side: BorderSide(color: Colors.white.withValues(alpha: .14)),
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
              foregroundColor: defaultAccent,
              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          progressIndicatorTheme: const ProgressIndicatorThemeData(
            color: defaultAccent,
            linearTrackColor: Color(0xFF2A3746),
            circularTrackColor: Color(0xFF2A3746),
          ),
          popupMenuTheme: PopupMenuThemeData(
            color: const Color(0xFF1B2531),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(17),
              side: BorderSide(color: Colors.white.withValues(alpha: .09)),
            ),
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFF111923),
            contentPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 16),
            hintStyle: const TextStyle(color: Color(0xFF8391A1), fontSize: 13),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: .075))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: .075))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: defaultAccent, width: 1.25)),
          ),
          snackBarTheme: SnackBarThemeData(
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xFF202B38),
            contentTextStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          navigationBarTheme: NavigationBarThemeData(
            height: 74,
            backgroundColor: const Color(0xFF0D141D),
            surfaceTintColor: Colors.transparent,
            indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
            labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
              fontSize: 10,
              fontWeight: states.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w500,
            )),
            iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
              size: 21,
              color: states.contains(WidgetState.selected) ? defaultAccent : const Color(0xFF91A0B0),
            )),
          ),
        ),
        home: const MusicHomePage(),
      );
}

class MusicHomePage extends StatefulWidget {
  const MusicHomePage({super.key});

  @override
  State<MusicHomePage> createState() => _MusicHomePageState();
}

class _MusicHomePageState extends State<MusicHomePage> with WidgetsBindingObserver {
  final JamendoService _service = JamendoService();
  final AudioPlayer _player = AudioPlayer();
  final OfflineDownloadService _offlineService = OfflineDownloadService();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _librarySearchController = TextEditingController();
  final TextEditingController _playlistSearchController = TextEditingController();
  final Random _random = Random();

  List<MusicTrack> _popular = [];
  List<MusicTrack> _searchResults = [];
  List<MusicTrack> _favorites = [];
  List<MusicTrack> _recentTracks = [];
  List<MusicTrack> _blacklistedTracks = [];
  Set<String> get _blacklistedTrackIds => _blacklistedTracks.map((track) => track.id).toSet();
  List<ListeningEvent> _listeningHistory = [];
  List<OfflineTrack> _offlineTracks = [];
  final Set<String> _downloadingTrackIds = <String>{};
  String _librarySearchQuery = '';
  String _librarySortMode = 'custom';
  final String _libraryDurationFilter = 'all';
  String _libraryGenreFilter = 'all';
  bool _libraryPlayableOnly = false;
  String _playlistSearchQuery = '';
  String _playlistSortMode = 'custom';
  Map<String, List<MusicTrack>> _playlists = {};
  String? _activePlaylistName;
  bool _playlistSelectionMode = false;
  final Set<String> _selectedPlaylistTrackIds = {};
  List<MusicTrack> _queue = [];
  List<MusicTrack> _personalRecommendations = [];
  List<MusicTrack> _dailyMix = [];
  List<MusicTrack> _monthlyMix = [];
  List<MusicTrack> _newReleases = [];
  Map<String, List<MusicTrack>> _genreDiscoveries = {};
  List<String> _preferredGenres = [];
  List<MusicArtist> _preferredArtists = [];
  MusicArtist? _catalogDetailArtist;
  MusicAlbum? _catalogDetailAlbum;
  List<MusicArtist> _artistResults = [];
  List<MusicAlbum> _albumResults = [];
  List<MusicAlbum> _artistAlbumResults = [];
  int _trackListVisibleLimit = 8;
  int _artistAlbumsVisibleLimit = 6;
  int _similarArtistsVisibleLimit = 4;
  int _artistProfileTab = 0;
  String _artistTrackFilter = 'all';
  List<MusicArtist> _similarArtistResults = [];
  bool _similarArtistsLoading = false;
  bool _artistAlbumsLoading = false;
  String? _artistAlbumsError;
  String _catalogReturnQuery = '';
  int _catalogReturnMode = 0;
  int _catalogMode = 0;
  String _catalogSortMode = 'relevance';
  bool _catalogPlayableOnly = false;
  bool _catalogDownloadableOnly = false;
  int _searchRequestId = 0;
  int _catalogRequestId = 0;
  int _recommendationRequestId = 0;
  int _popularRequestId = 0;
  List<String> _searchHistory = [];
  bool _catalogLoading = false;
  Timer? _catalogSearchDebounce;
  String? _catalogError;
  int _playCount = 0;
  String _themePreset = 'Graphite';
  String _appLanguage = 'system';
  bool _compactMode = false;
  bool _showPopularShelf = true;
  bool _showFavoritesShelf = true;
  double _sidebarWidth = 205;
  bool _sidebarCollapsed = false;
  String _displayName = 'Слушатель';
  String _profileAvatarPath = '';
  String _profileBannerPath = '';
  String _profileBio = '';
  double _uiScale = 1.0;
  MusicTrack? _currentTrack;
  Timer? _sleepTimer;
  DateTime? _sleepTimerEnd;
  bool _sleepAfterCurrentTrack = false;
  Timer? _sessionSaveTimer;
  Duration _pendingResumePosition = Duration.zero;
  bool _sessionRestored = false;

  int _selectedTab = 0;
  int _queueIndex = -1;
  int _volumePercent = 70;
  double _playbackRate = 1.0;
  Duration _position = Duration.zero;
  final ValueNotifier<Duration> _positionNotifier = ValueNotifier(Duration.zero);
  Duration _duration = Duration.zero;
  PlayerState _playerState = PlayerState.stopped;
  Color _accent = defaultAccent;
  Color _background = const Color(0xFF0D0C0A);

  bool _loading = false;
  bool _searching = false;
  bool _loadingLibrary = true;
  bool _shuffle = false;
  bool _repeatOne = false;
  bool _repeatAll = false;
  String? _error;
  String? _searchError;

  StreamSubscription<PlayerState>? _stateSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<Duration>? _durationSubscription;
  StreamSubscription<void>? _completeSubscription;
  StreamSubscription<String>? _errorSubscription;

  bool get _isPlaying => _playerState == PlayerState.playing;
  List<MusicTrack> get _visibleCatalogResults =>
      filterAndSortCatalogueTracks(
        _searchResults,
        playableOnly: _catalogPlayableOnly,
        downloadableOnly: _catalogDownloadableOnly,
        sortMode: _catalogSortMode,
      );

  List<MusicTrack> get _visibleTracks => _selectedTab == 1
      ? _searchResults
      : _selectedTab == 2
          ? _favorites
          : _popular;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadFavorites();
    _loadBlacklist();
    _loadOfflineTracks();
    _loadSettings();
    _loadPlaybackSession();
    _loadPopular();
    SharedPreferences.getInstance().then((prefs) {
      final savedVolume = prefs.getInt('music_one_volume');
      if (savedVolume != null && mounted) {
        setState(() => _volumePercent = savedVolume.clamp(0, 100).toInt());
        _player.setVolume(_volumePercent / 100);
      } else {
        _player.setVolume(_volumePercent / 100);
      }
    });

    _stateSubscription = _player.onPlayerStateChanged.listen((state) {
      if (mounted) {
        setState(() => _playerState = state);
        if (state == PlayerState.paused) {
          // A pause is an intentional stopping point: persist it immediately.
          _sessionSaveTimer?.cancel();
          _sessionSaveTimer = null;
          _savePlaybackSession();
        } else if (state == PlayerState.stopped) {
          _schedulePlaybackSessionSave();
        }
      }
    });
    _positionSubscription = _player.onPositionChanged.listen((value) {
      // Keep the exact playback position, but avoid rebuilding the entire
      // home screen for every audio progress event.
      _position = value;
      _positionNotifier.value = value;
      _schedulePlaybackSessionSave();
    });
    _durationSubscription = _player.onDurationChanged.listen((value) {
      if (mounted) setState(() => _duration = value);
    });
    _errorSubscription = _player.onPlayerError.listen((message) {
      if (!mounted) return;
      debugPrint('MUSIC ONE media engine error: $message');
      setState(() => _playerState = PlayerState.stopped);
      _showMessage('Не удалось воспроизвести аудио. Проверь ссылку или подключение и попробуй другой источник.');
    });
    _completeSubscription = _player.onPlayerComplete.listen((_) async {
      // A live radio stream must never advance the song queue or trigger
      // "sleep after current track" when a server reports a false EOF.
      if (_currentTrack?.id.startsWith('radio:') ?? false) return;
      if (_sleepAfterCurrentTrack) {
        _sleepAfterCurrentTrack = false;
        _sleepTimer?.cancel();
        _sleepTimer = null;
        if (mounted) setState(() => _sleepTimerEnd = null);
        await _player.stop();
        _showMessage('Таймер сна: воспроизведение остановлено после трека.');
        await _savePlaybackSession();
        return;
      }
      if (_repeatOne && _currentTrack != null) {
        // Replaying the same track is not a new listening-history entry.
        _playTrack(_currentTrack!, resetQueue: false, recordPlay: false);
      } else {
        _playNext();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sleepTimer?.cancel();
    _catalogSearchDebounce?.cancel();
    _sessionSaveTimer?.cancel();
    _stateSubscription?.cancel();
    _positionSubscription?.cancel();
    _positionNotifier.dispose();
    _durationSubscription?.cancel();
    _completeSubscription?.cancel();
    _errorSubscription?.cancel();
    _searchController.dispose();
    _librarySearchController.dispose();
    _playlistSearchController.dispose();
    _offlineService.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _saveAppLanguage(String language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_one_language', language);
    await AccountService.markDirty('music_one_language');
    if (!mounted) return;
    setState(() => _appLanguage = language);
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedAccent = prefs.getInt('music_one_accent');
      final savedTheme = prefs.getString('music_one_theme') ?? 'Graphite';
      if (!mounted) return;
      setState(() {
        // Migrate the previous default Nordic look to the new MUSIC ONE brand.
        final wasDefaultNordic = savedTheme == 'Nordic' && savedAccent == const Color(0xFF91B8C8).toARGB32();
        _accent = wasDefaultNordic ? defaultAccent : (savedAccent != null ? Color(savedAccent) : defaultAccent);
        _themePreset = wasDefaultNordic ? 'After Hours' : savedTheme;
        _appLanguage = prefs.getString('music_one_language') ?? 'system';
        _compactMode = prefs.getBool('music_one_compact') ?? false;
        _showPopularShelf = prefs.getBool('music_one_show_popular') ?? true;
        _showFavoritesShelf = prefs.getBool('music_one_show_favorites') ?? true;
        _sidebarWidth = prefs.getDouble('music_one_sidebar_width') ?? 205;
        _sidebarCollapsed = prefs.getBool('music_one_sidebar_collapsed') ?? false;
        _displayName = prefs.getString('music_one_display_name') ?? 'Слушатель';
        _profileAvatarPath = prefs.getString('music_one_profile_avatar') ?? '';
        _profileBannerPath = prefs.getString('music_one_profile_banner') ?? '';
        _profileBio = prefs.getString('music_one_profile_bio') ?? '';
        _uiScale = prefs.getDouble('music_one_ui_scale') ?? 1.0;
        final savedRate = prefs.getDouble('music_one_playback_rate') ?? 1.0;
        _playbackRate = const [0.75, 1.0, 1.25, 1.5, 2.0].contains(savedRate) ? savedRate : 1.0;
        _playCount = prefs.getInt('music_one_play_count') ?? 0;
        _preferredGenres = prefs.getStringList('music_one_preferred_genres') ?? [];
        _searchHistory = prefs.getStringList('music_one_search_history') ?? [];
        final savedArtists = prefs.getStringList('music_one_preferred_artists') ?? [];
        _preferredArtists = savedArtists.map((item) {
          try {
            return MusicArtist.fromJson(Map<String, dynamic>.from(jsonDecode(item)));
          } catch (_) {
            return null;
          }
        }).whereType<MusicArtist>().toList();
        final rawPlaylists = prefs.getString('music_one_playlists');
        if (rawPlaylists != null) {
          try {
            final decoded = Map<String, dynamic>.from(jsonDecode(rawPlaylists));
            _playlists = decoded.map((name, items) => MapEntry(name,
              (items as List<dynamic>).map((item) => MusicTrack.fromJson(Map<String, dynamic>.from(item as Map))).toList()));
          } catch (_) { _playlists = {}; }
        }
        final recent = prefs.getStringList('music_one_recent') ?? [];
        _recentTracks = recent.map((item) {
          try { return MusicTrack.fromJson(Map<String, dynamic>.from(jsonDecode(item))); }
          catch (_) { return null; }
        }).whereType<MusicTrack>().toList();
        final rawListeningHistory = prefs.getString('music_one_listening_history');
        if (rawListeningHistory != null) {
          try {
            _listeningHistory = decodeListeningHistory(rawListeningHistory);
          } catch (_) {
            _listeningHistory = [];
          }
        }
      });
      await _loadPersonalRecommendations();
      await _refreshHomeMixes();
      await _loadNewReleases();
      await _loadGenreDiscoveries();
    } catch (_) {}
  }

  Future<void> _savePreferredGenres() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('music_one_preferred_genres', _preferredGenres);
    await AccountService.markDirty('music_one_preferred_genres');
    await _loadPersonalRecommendations();
    await _loadGenreDiscoveries();
  }

  Future<void> _loadGenreDiscoveries() async {
    final genres = _preferredGenres.take(5).toList();
    if (genres.isEmpty) { if (mounted) setState(() => _genreDiscoveries = {}); return; }
    final listened = _listeningHistory.map((event) => event.track.id).toSet();
    final batches = await Future.wait(genres.map((genre) async {
      try { return await _service.getTracksByGenre(genre); }
      catch (_) { return <MusicTrack>[]; }
    }));
    final seen = <String>{...listened};
    final results = <String, List<MusicTrack>>{};
    for (var index = 0; index < genres.length; index++) {
      results[genres[index]] = batches[index]
          .where((track) => track.id.isNotEmpty && seen.add(track.id))
          .take(12).toList();
    }
    if (mounted) setState(() => _genreDiscoveries = results);
  }

  Future<void> _loadNewReleases() async {
    try {
      final catalog = await _service.getNewReleases();
      final listened = _listeningHistory.map((event) => event.track.id).toSet();
      final now = DateTime.now();
      final fresh = catalog.where((track) {
        if (track.id.isEmpty || listened.contains(track.id) || track.releaseDate.isEmpty) return false;
        final date = DateTime.tryParse(track.releaseDate);
        if (date == null) return false;
        final age = now.difference(date).inDays;
        return age >= 0 && age <= 60;
      }).toList();
      if (mounted) setState(() => _newReleases = fresh.take(24).toList());
    } catch (_) {
      if (mounted) setState(() => _newReleases = []);
    }
  }

  Future<void> _refreshHomeMixes() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final dayKey = '${now.year}-${now.month}-${now.day}';
    final monthKey = '${now.year}-${now.month}';
    final listenedIds = _listeningHistory.map((event) => event.track.id).toSet();
    final recentWindow = now.subtract(const Duration(days: 30));
    final monthlyWindow = now.subtract(const Duration(days: 90));
    List<MusicTrack> ranked(DateTime since) {
      final counts = <String, int>{};
      final tracks = <String, MusicTrack>{};
      for (final event in _listeningHistory.where((event) => event.playedAt.isAfter(since))) {
        final id = event.track.id;
        if (id.isEmpty) continue;
        counts[id] = (counts[id] ?? 0) + 1;
        tracks[id] = event.track;
      }
      final ids = counts.keys.toList()..sort((a,b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));
      return ids.map((id) => tracks[id]!).toList();
    }
    List<MusicTrack> decode(String? raw) {
      if (raw == null) return [];
      try { return (jsonDecode(raw) as List).map((e) => MusicTrack.fromJson(Map<String,dynamic>.from(e))).toList(); }
      catch (_) { return []; }
    }
    String encode(List<MusicTrack> tracks) => jsonEncode(tracks.map((e) => e.toJson()).toList());
    var daily = prefs.getString('music_one_daily_mix_date') == dayKey
        ? decode(prefs.getString('music_one_daily_mix')) : <MusicTrack>[];
    if (daily.isEmpty) {
      final familiar = ranked(recentWindow).take(5).toList();
      final unseen = _personalRecommendations.where((track) => !listenedIds.contains(track.id) && !familiar.any((item) => item.id == track.id)).take(9);
      daily = [...familiar, ...unseen];
      await prefs.setString('music_one_daily_mix_date', dayKey);
      await prefs.setString('music_one_daily_mix', encode(daily));
    }
    var monthly = prefs.getString('music_one_monthly_mix_month') == monthKey
        ? decode(prefs.getString('music_one_monthly_mix')) : <MusicTrack>[];
    if (monthly.isEmpty) {
      final familiar = ranked(monthlyWindow).take(8).toList();
      final familiarIds = familiar.map((track) => track.id).toSet();
      final unseen = _personalRecommendations.where((track) => !listenedIds.contains(track.id) && !familiarIds.contains(track.id)).take(12);
      monthly = [...familiar, ...unseen];
      await prefs.setString('music_one_monthly_mix_month', monthKey);
      await prefs.setString('music_one_monthly_mix', encode(monthly));
    }
    if (mounted) setState(() { _dailyMix = daily; _monthlyMix = monthly; });
  }

  Future<void> _loadPersonalRecommendations() async {
    final requestId = ++_recommendationRequestId;
    final genres = <String>{..._preferredGenres};
    final artists = List<MusicArtist>.from(_preferredArtists);
    final artistIds = artists.map((artist) => artist.id).toSet();

    // Learn from recent listening as well as explicit taste settings. This
    // keeps recommendations useful before the listener manually follows anyone.
    for (final track in _recentTracks.take(30)) {
      for (final genre in track.genres) {
        if (genre.trim().isNotEmpty && genres.length < 8) genres.add(genre);
      }
      if (track.artistId.trim().isNotEmpty && artistIds.add(track.artistId)) {
        artists.add(MusicArtist(
          id: track.artistId,
          name: track.artist,
          image: '',
        ));
      }
      if (artists.length >= 8 && genres.length >= 8) break;
    }

    final recommendationGenres = genres.take(8).toList();
    final recommendationArtists = artists.take(8).toList();
    if (recommendationGenres.isEmpty && recommendationArtists.isEmpty) {
      if (mounted && requestId == _recommendationRequestId) {
        setState(() {
          _personalRecommendations = [];
        });
      }
      return;
    }
    try {
      final batches = await Future.wait([
        if (recommendationGenres.isNotEmpty)
          _service.getGenreRecommendations(recommendationGenres),
        if (recommendationArtists.isNotEmpty)
          _service.getArtistRecommendations(recommendationArtists),
      ]);
      final tracks = <MusicTrack>[];
      final seen = <String>{};
      for (final batch in batches) {
        for (final track in batch) {
          if (track.id.isNotEmpty && track.audio.isNotEmpty && seen.add(track.id)) {
            tracks.add(track);
          }
        }
      }
      if (!mounted || requestId != _recommendationRequestId) return;
      final excludedTrackIds = {
        ..._recentTracks.map((track) => track.id),
        ..._favorites.map((track) => track.id),
      };
      final rankedTracks = rankPersonalRecommendations(
        source: tracks,
        preferredArtistNames: recommendationArtists.map((artist) => artist.name),
        preferredGenres: recommendationGenres,
        excludedTrackIds: excludedTrackIds,
        limit: 24,
      );
      setState(() {
        _personalRecommendations = rankedTracks;
      });
      await _refreshHomeMixes();
    } catch (_) {
      if (!mounted || requestId != _recommendationRequestId) return;
    }
  }

  void _togglePreferredGenre(String genre) {
    setState(() {
      if (_preferredGenres.contains(genre)) {
        _preferredGenres.remove(genre);
      } else {
        if (_preferredGenres.length >= 5) {
          _showMessage('Выбери не больше пяти любимых жанров.');
          return;
        }
        _preferredGenres.add(genre);
      }
    });
    _savePreferredGenres();
  }

  Future<void> _savePreferredArtists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'music_one_preferred_artists',
      _preferredArtists.map((artist) => jsonEncode(artist.toJson())).toList(),
    );
    await AccountService.markDirty('music_one_preferred_artists');
    await _loadPersonalRecommendations();
  }

  void _togglePreferredArtist(MusicArtist artist) {
    setState(() {
      if (_preferredArtists.any((saved) => saved.id == artist.id)) {
        _preferredArtists.removeWhere((saved) => saved.id == artist.id);
      } else {
        _preferredArtists.add(artist);
      }
    });
    _savePreferredArtists();
  }

  Future<void> _setAccent(Color color) async {
    setState(() => _accent = color);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('music_one_accent', color.toARGB32());
    await AccountService.markDirty('music_one_accent');
  }

  Future<void> _saveAppearance() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_one_theme', _themePreset);
    await prefs.setBool('music_one_compact', _compactMode);
    await prefs.setBool('music_one_show_popular', _showPopularShelf);
    await prefs.setBool('music_one_show_favorites', _showFavoritesShelf);
    await prefs.setDouble('music_one_sidebar_width', _sidebarWidth);
    await prefs.setBool('music_one_sidebar_collapsed', _sidebarCollapsed);
    await prefs.setDouble('music_one_ui_scale', _uiScale);
    for (final key in const ['music_one_theme', 'music_one_compact', 'music_one_show_popular', 'music_one_show_favorites', 'music_one_sidebar_width', 'music_one_sidebar_collapsed', 'music_one_ui_scale']) {
      await AccountService.markDirty(key);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _sessionSaveTimer?.cancel();
      _savePlaybackSession();
    }
  }

  Future<void> _loadPlaybackSession() async {
    try {
      await _loadBlacklist();
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('music_one_playback_session');
      if (raw != null) {
        final data = Map<String, dynamic>.from(jsonDecode(raw));
        final restoredQueue = <MusicTrack>[];
        final rawQueue = data['queue'];
        if (rawQueue is List) {
          for (final item in rawQueue) {
            try {
              final track = MusicTrack.fromJson(Map<String, dynamic>.from(item as Map));
              if (track.id.isNotEmpty && track.audio.isNotEmpty &&
                  !_blacklistedTrackIds.contains(track.id) &&
                  !restoredQueue.any((saved) => saved.id == track.id)) {
                restoredQueue.add(track);
              }
            } catch (_) {}
          }
        }
        MusicTrack? restoredTrack;
        final rawTrack = data['currentTrack'];
        if (rawTrack is Map) {
          try {
            restoredTrack = MusicTrack.fromJson(Map<String, dynamic>.from(rawTrack));
            if (restoredTrack.id.isEmpty || restoredTrack.audio.isEmpty ||
                _blacklistedTrackIds.contains(restoredTrack.id)) {
              restoredTrack = null;
            }
          } catch (_) {}
        }
        final savedPosition = (data['positionMs'] as num?)?.toInt() ?? 0;
        final savedIndex = (data['queueIndex'] as num?)?.toInt() ?? -1;
        if (restoredTrack != null && !restoredQueue.any((item) => item.id == restoredTrack!.id)) {
          restoredQueue.insert(0, restoredTrack);
        }
        if (!mounted) return;
        setState(() {
          _queue
            ..clear()
            ..addAll(restoredQueue);
          _currentTrack = restoredTrack;
          _queueIndex = restoredTrack == null
              ? -1
              : restoredQueue.indexWhere((item) => item.id == restoredTrack!.id);
          if (_queueIndex < 0 && restoredQueue.isNotEmpty) {
            _queueIndex = savedIndex.clamp(0, restoredQueue.length - 1).toInt();
          }
          _shuffle = data['shuffle'] == true;
          _repeatOne = data['repeatOne'] == true;
          // A malformed/older session must not restore two repeat modes at once.
          _repeatAll = !_repeatOne && data['repeatAll'] == true;
          final maxResumeMs = restoredTrack != null && restoredTrack.duration > 0
              ? restoredTrack.duration * 1000
              : 86400000;
          _pendingResumePosition = Duration(
            milliseconds: savedPosition.clamp(0, maxResumeMs).toInt(),
          );
          _position = _pendingResumePosition;
      _positionNotifier.value = _pendingResumePosition;
          if (restoredTrack != null && restoredTrack.duration > 0) {
            _duration = Duration(seconds: restoredTrack.duration);
          }
        });
      }
    } catch (_) {
      // Ignore a damaged or outdated playback session and start with an empty queue.
    } finally {
      _sessionRestored = true;
    }
  }

  void _schedulePlaybackSessionSave() {
    if (!_sessionRestored || _sessionSaveTimer?.isActive == true) return;
    // Persist often enough that an unexpected app close loses at most a
    // small amount of progress, without writing on every audio position tick.
    _sessionSaveTimer = Timer(const Duration(seconds: 1), () {
      _sessionSaveTimer = null;
      _savePlaybackSession();
    });
  }

  Future<void> _savePlaybackSession() async {
    if (!_sessionRestored) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final track = _currentTrack;
      final position = _pendingResumePosition > Duration.zero
          ? _pendingResumePosition
          : _position;
      final payload = <String, dynamic>{
        'queue': _queue.map((item) => item.toJson()).toList(),
        'currentTrack': track?.toJson(),
        'queueIndex': _queueIndex,
        'positionMs': position.inMilliseconds,
        'shuffle': _shuffle,
        'repeatOne': _repeatOne,
        'repeatAll': _repeatAll,
      };
      await prefs.setString('music_one_playback_session', jsonEncode(payload));
    } catch (_) {}
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (minutes == -1) {
      setState(() {
        _sleepAfterCurrentTrack = true;
        _sleepTimerEnd = null;
      });
      _showMessage('Музыка остановится после текущего трека.');
      return;
    }
    if (minutes <= 0) {
      setState(() {
        _sleepAfterCurrentTrack = false;
        _sleepTimerEnd = null;
      });
      _showMessage('Таймер сна отключён.');
      return;
    }
    setState(() {
      _sleepAfterCurrentTrack = false;
      _sleepTimerEnd = DateTime.now().add(Duration(minutes: minutes));
    });
    _sleepTimer = Timer(Duration(minutes: minutes), () async {
      await _player.pause();
      if (mounted) setState(() => _sleepTimerEnd = null);
      _sleepTimer = null;
      _schedulePlaybackSessionSave();
    });
  }

  void _addToQueue(MusicTrack track) {
    if (_queue.any((item) => item.id == track.id)) {
      _showMessage('Трек уже есть в очереди.');
      return;
    }
    setState(() {
      if (_queue.isEmpty && _currentTrack != null) {
        _queue.add(_currentTrack!);
        _queueIndex = 0;
      }
      _queue.add(track);
    });
    _schedulePlaybackSessionSave();
    _showMessage('Добавлено в очередь.');
  }

  void _addNextInQueue(MusicTrack track) {
    if (track.id == _currentTrack?.id) {
      _showMessage('Этот трек уже играет.');
      return;
    }
    final existing = _queue.indexWhere((item) => item.id == track.id);
    setState(() {
      if (_queue.isEmpty && _currentTrack != null) {
        _queue.add(_currentTrack!);
        _queueIndex = 0;
      }
      if (existing >= 0) {
        final queued = _queue.removeAt(existing);
        if (existing < _queueIndex) _queueIndex--;
        final insertAt = (_queueIndex + 1).clamp(0, _queue.length).toInt();
        _queue.insert(insertAt, queued);
      } else {
        final insertAt = (_queueIndex + 1).clamp(0, _queue.length).toInt();
        _queue.insert(insertAt, track);
      }
    });
    _schedulePlaybackSessionSave();
    _showMessage('Добавлено следующим треком.');
  }

  void _clearQueue() {
    final current = _currentTrack;
    setState(() {
      _queue.clear();
      if (current != null) _queue.add(current);
      _queueIndex = current == null ? -1 : 0;
    });
    _schedulePlaybackSessionSave();
  }

  void _setShuffle(bool value) {
    setState(() {
      if (value && !_shuffle && _queue.length > 1) {
        // Turn the queue into the actual shuffled play order, keeping the
        // currently playing track fixed at the front.
        if (_queueIndex >= 0 && _queueIndex < _queue.length) {
          final current = _queue.removeAt(_queueIndex);
          _queue.shuffle(_random);
          _queue.insert(0, current);
          _queueIndex = 0;
        } else {
          _queue.shuffle(_random);
        }
      }
      _shuffle = value;
    });
    _schedulePlaybackSessionSave();
  }

  void _setRepeatOne(bool value) {
    setState(() {
      _repeatOne = value;
      if (value) _repeatAll = false;
    });
    _schedulePlaybackSessionSave();
  }

  void _setRepeatAll(bool value) {
    setState(() {
      _repeatAll = value;
      if (value) _repeatOne = false;
    });
    _schedulePlaybackSessionSave();
  }

  Future<void> _saveRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('music_one_recent',
        _recentTracks.take(30).map((track) => jsonEncode(track.toJson())).toList());
      await prefs.setInt('music_one_play_count', _playCount);
      await AccountService.markDirty('music_one_recent');
      await AccountService.markDirty('music_one_play_count');
    } catch (_) {
      // Local history is optional; storage issues must not interrupt playback.
    }
  }

  Future<void> _saveListeningHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'music_one_listening_history',
        jsonEncode(_listeningHistory.map((event) => event.toJson()).toList()),
      );
      await AccountService.markDirty('music_one_listening_history');
    } catch (_) {
      // Playback must never depend on optional local analytics storage.
    }
  }

  Future<bool> _confirmClearList(String title, String description) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB94B4B)),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить всё'),
          ),
        ],
      ),
    );
    return confirmed == true && mounted;
  }

  Future<void> _confirmClearRecent() async {
    if (_recentTracks.isEmpty && _playCount == 0 && _listeningHistory.isEmpty) return;
    if (!await _confirmClearList('Очистить историю?', 'Будут удалены недавно прослушанные треки, журнал запусков и счётчик воспроизведения.')) return;
    setState(() { _recentTracks.clear(); _listeningHistory.clear(); _playCount = 0; });
    await _saveRecent();
    await _saveListeningHistory();
    if (mounted) _showMessage('История прослушивания очищена.');
  }

  Future<void> _confirmClearCurrentLibraryList(String name) async {
    final tracks = switch (name) {
      '__favorites__' => _favorites,
      '__recent__' => _recentTracks,
      '__downloads__' => _offlineTracks.map((item) => item.track).toList(),
      '__blacklist__' => _blacklistedTracks,
      _ => _playlists[name] ?? <MusicTrack>[],
    };
    if (tracks.isEmpty) return;
    final label = switch (name) {
      '__favorites__' => 'избранное',
      '__recent__' => 'историю',
      '__downloads__' => 'офлайн-загрузки',
      '__blacklist__' => 'чёрный список',
      _ => 'плейлист «$name»',
    };
    if (!await _confirmClearList('Удалить весь список?', 'Будут удалены все элементы из раздела «$label». Это действие нельзя отменить.')) return;
    if (!mounted) return;
    switch (name) {
      case '__favorites__':
        setState(_favorites.clear);
        await _saveFavorites();
        break;
      case '__recent__':
        setState(() { _recentTracks.clear(); _listeningHistory.clear(); _playCount = 0; });
        await _saveRecent();
        await _saveListeningHistory();
        break;
      case '__downloads__':
        for (final item in List<OfflineTrack>.from(_offlineTracks)) {
          try { await _offlineService.delete(item.path); } catch (_) {}
        }
        if (!mounted) return;
        setState(_offlineTracks.clear);
        await _saveOfflineTracks();
        break;
      case '__blacklist__':
        setState(_blacklistedTracks.clear);
        await _saveBlacklist();
        break;
      default:
        setState(() => _playlists[name]?.clear());
        await _savePlaylists();
        break;
    }
    if (mounted) _showMessage('Список очищен.');
  }

  Future<void> _exportPlaylist(String name) async {
    final tracks = _playlists[name];
    if (tracks == null) return;
    final payload = <String, dynamic>{
      'format': 'music-one-playlist',
      'version': 1,
      'name': name,
      'tracks': tracks.map((track) => track.toJson()).toList(),
    };
    await Clipboard.setData(ClipboardData(text: jsonEncode(payload)));
    if (mounted) _showMessage('Плейлист «$name» скопирован в формате MUSIC ONE.');
  }

  Future<void> _importPlaylist() async {
    final controller = TextEditingController();
    try {
      controller.text = (await Clipboard.getData('text/plain'))?.text ?? '';
    } catch (_) {}
    if (!mounted) {
      controller.dispose();
      return;
    }
    final raw = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Импорт плейлиста'),
        content: SizedBox(
          width: 520,
          child: TextField(
            controller: controller,
            minLines: 5,
            maxLines: 10,
            decoration: const InputDecoration(
              hintText: 'Вставь сюда JSON плейлиста MUSIC ONE',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Импортировать')),
        ],
      ),
    );
    controller.dispose();
    if (raw == null || raw.isEmpty || !mounted) return;
    try {
      final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (decoded['format'] != 'music-one-playlist' || decoded['version'] != 1) {
        throw const FormatException('Неподдерживаемый формат плейлиста.');
      }
      final importedName = decoded['name']?.toString().trim();
      final rawTracks = decoded['tracks'];
      if (importedName == null || importedName.isEmpty || rawTracks is! List) {
        throw const FormatException('В файле нет названия или списка треков.');
      }
      final imported = <MusicTrack>[];
      final seen = <String>{};
      for (final item in rawTracks) {
        if (item is! Map) continue;
        final track = MusicTrack.fromJson(Map<String, dynamic>.from(item));
        if (track.id.isNotEmpty && track.audio.isNotEmpty && seen.add(track.id)) {
          imported.add(track);
        }
      }
      if (imported.isEmpty) throw const FormatException('В плейлисте нет пригодных треков.');
      final baseName = importedName.length > 32 ? importedName.substring(0, 32).trimRight() : importedName;
      var finalName = baseName;
      var suffix = 2;
      while (_playlists.keys.any((name) => name.toLowerCase() == finalName.toLowerCase())) {
        final ending = ' ($suffix)';
        finalName = '${baseName.substring(0, baseName.length.clamp(1, 40 - ending.length).toInt())}$ending';
        suffix++;
      }
      setState(() {
        _playlists[finalName] = imported;
        _activePlaylistName = finalName;
        _selectedTab = 2;
      });
      await _savePlaylists();
      if (mounted) _showMessage('Импортировано: «$finalName», ${imported.length} треков.');
    } catch (error) {
      _showMessage('Не удалось импортировать плейлист: $error');
    }
  }

  Future<void> _savePlaylists() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = _playlists.map((name, tracks) =>
        MapEntry(name, tracks.map((track) => track.toJson()).toList()));
      await prefs.setString('music_one_playlists', jsonEncode(encoded));
      await AccountService.markDirty('music_one_playlists');
    } catch (_) {
      if (mounted) _showMessage('Не удалось сохранить плейлисты на этом устройстве.');
    }
  }

  Future<void> _createPlaylist() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Новый плейлист'),
        content: TextField(controller: controller, autofocus: true, maxLength: 40,
          decoration: const InputDecoration(hintText: 'Название плейлиста'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Создать')),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    if (_playlists.keys.any((item) => item.toLowerCase() == name.toLowerCase())) {
      _showMessage('Плейлист с таким названием уже существует.');
      return;
    }
    setState(() { _playlists[name] = []; _activePlaylistName = name; _selectedTab = 2; });
    await _savePlaylists();
  }

  Future<void> _duplicatePlaylist(String sourceName) async {
    final source = _playlists[sourceName];
    if (source == null) return;
    var suffix = 1;
    final copyLabel = ' (копия)';
    final baseName = sourceName.length > 40 - copyLabel.length
        ? sourceName.substring(0, 40 - copyLabel.length).trimRight()
        : sourceName;
    var newName = '$baseName$copyLabel';
    while (_playlists.keys.any((name) => name.toLowerCase() == newName.toLowerCase())) {
      suffix++;
      final ending = ' ($suffix)';
      final baseLimit = 40 - ending.length;
      final base = baseName.length > baseLimit ? baseName.substring(0, baseLimit).trimRight() : baseName;
      newName = '$base$ending';
    }
    setState(() {
      _playlists[newName] = List<MusicTrack>.from(source);
      _activePlaylistName = newName;
    });
    await _savePlaylists();
    if (mounted) _showMessage('Создана копия «$newName».');
  }

  Future<void> _renamePlaylist(String oldName) async {
    final controller = TextEditingController(text: oldName);
    final newName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Переименовать плейлист'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(hintText: 'Название плейлиста'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Сохранить')),
        ],
      ),
    );
    controller.dispose();
    if (newName == null || newName.isEmpty || newName == oldName || !mounted) return;
    if (_playlists.keys.any((item) => item != oldName && item.toLowerCase() == newName.toLowerCase())) {
      _showMessage('Плейлист с таким названием уже существует.');
      return;
    }
    setState(() {
      final tracks = _playlists.remove(oldName);
      if (tracks != null) _playlists[newName] = tracks;
      if (_activePlaylistName == oldName) _activePlaylistName = newName;
    });
    await _savePlaylists();
  }

  Future<void> _addToPlaylist(MusicTrack track) async {
    if (_playlists.isEmpty) {
      await _createPlaylist();
      final name = _activePlaylistName;
      if (name == null || !mounted) return;
      setState(() => _playlists[name]!.add(track));
      await _savePlaylists();
      if (mounted) _showMessage('Плейлист «$name» создан, трек добавлен.');
      return;
    }
    await showModalBottomSheet<void>(
      context: context, backgroundColor: const Color(0xFF1B1A16),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (sheetContext) => SafeArea(child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
        const Padding(padding: EdgeInsets.fromLTRB(8, 4, 8, 12), child: Text('ДОБАВИТЬ В ПЛЕЙЛИСТ', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.2))),
        ListTile(
          leading: Icon(Icons.add_circle_outline_rounded, color: _accent),
          title: const Text('Создать новый плейлист'),
          onTap: () async {
            Navigator.pop(sheetContext);
            await _createPlaylist();
            final name = _activePlaylistName;
            if (name == null || !mounted) return;
            setState(() => _playlists[name]!.add(track));
            await _savePlaylists();
            if (mounted) _showMessage('Плейлист «$name» создан, трек добавлен.');
          },
        ),
        ..._playlists.entries.map((entry) => ListTile(
          leading: Icon(Icons.queue_music_rounded, color: _accent), title: Text(entry.key),
          subtitle: Text(summarizePlaylist(entry.value)),
          onTap: () async {
            final exists = entry.value.any((item) => item.id == track.id);
            if (!exists) {
              setState(() => _playlists[entry.key]!.add(track));
              await _savePlaylists();
            }
            if (!sheetContext.mounted) return;
            Navigator.pop(sheetContext);
            if (!mounted) return;
            _showMessage(exists ? 'Трек уже есть в этом плейлисте.' : 'Добавлено в «${entry.key}».');
          },
        )),
      ])),
    );
  }

  void _togglePlaylistTrackSelection(String trackId) {
    setState(() {
      if (!_selectedPlaylistTrackIds.add(trackId)) {
        _selectedPlaylistTrackIds.remove(trackId);
      }
      if (_selectedPlaylistTrackIds.isEmpty) {
        _playlistSelectionMode = false;
      }
    });
  }

  void _toggleSelectAllVisiblePlaylistTracks(Iterable<MusicTrack> tracks) {
    final updatedSelection = togglePlaylistTrackSelection(
      selectedIds: _selectedPlaylistTrackIds,
      visibleTracks: tracks,
    );
    setState(() {
      _selectedPlaylistTrackIds
        ..clear()
        ..addAll(updatedSelection);
      _playlistSelectionMode = _selectedPlaylistTrackIds.isNotEmpty;
    });
  }

  void _addSelectedTracksToQueue(String sourceName) {
    final source = _playlists[sourceName];
    if (source == null || _selectedPlaylistTrackIds.isEmpty) return;
    final selected = source
        .where((track) => _selectedPlaylistTrackIds.contains(track.id))
        .toList();
    if (selected.isEmpty) return;

    final queueWasEmpty = _queue.isEmpty;
    final queueSeededWithCurrent = queueWasEmpty && _currentTrack != null;
    final nextQueue = appendTracksToPlaybackQueue(
      queue: _queue,
      incoming: selected,
      currentTrack: _currentTrack,
    );
    final previousLength = _queue.length + (queueSeededWithCurrent ? 1 : 0);
    final addedCount = nextQueue.length - previousLength;

    setState(() {
      _queue = nextQueue;
      if (queueSeededWithCurrent) _queueIndex = 0;
      _selectedPlaylistTrackIds.clear();
      _playlistSelectionMode = false;
    });
    _schedulePlaybackSessionSave();
    _showMessage(addedCount > 0
        ? 'В очередь добавлено: $addedCount.'
        : 'Выбранные треки уже находятся в очереди.');
  }

  Future<void> _playSelectedPlaylistTracks(String sourceName) async {
    final source = _playlists[sourceName];
    if (source == null || _selectedPlaylistTrackIds.isEmpty) return;
    final selected = source
        .where((track) =>
            _selectedPlaylistTrackIds.contains(track.id) &&
            track.audio.trim().isNotEmpty)
        .toList();
    if (selected.isEmpty) {
      _showMessage('Среди выбранных треков нет доступных для воспроизведения.');
      return;
    }

    final playbackQueue = buildPlaybackQueue(
      source: selected,
      selected: selected.first,
      shuffle: _shuffle,
      random: _random,
    );
    setState(() {
      _queue = playbackQueue;
      _queueIndex = 0;
      _selectedPlaylistTrackIds.clear();
      _playlistSelectionMode = false;
    });
    await _playTrack(playbackQueue.first, resetQueue: false);
  }

  Future<void> _deleteSelectedPlaylistTracks(String name) async {
    final tracks = _playlists[name];
    if (tracks == null || _selectedPlaylistTrackIds.isEmpty) return;
    final selectedIds = Set<String>.from(_selectedPlaylistTrackIds);
    final removedCount = tracks.where((track) => selectedIds.contains(track.id)).length;
    setState(() {
      tracks.removeWhere((track) => selectedIds.contains(track.id));
      _selectedPlaylistTrackIds.clear();
      _playlistSelectionMode = false;
    });
    await _savePlaylists();
    if (mounted) _showMessage('Удалено треков: $removedCount.');
  }

  Future<void> _copySelectedPlaylistTracks(String sourceName) async {
    final source = _playlists[sourceName];
    if (source == null || _selectedPlaylistTrackIds.isEmpty) return;
    final selected = source
        .where((track) => _selectedPlaylistTrackIds.contains(track.id))
        .toList();
    if (selected.isEmpty) return;
    final targetName = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1B1A16),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 4, 8, 12),
              child: Text(
                'КОПИРОВАТЬ В ПЛЕЙЛИСТ',
                style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.2),
              ),
            ),
            ..._playlists.keys
                .where((name) => name != sourceName)
                .map((name) => ListTile(
                      leading: Icon(Icons.queue_music_rounded, color: _accent),
                      title: Text(name),
                      subtitle: Text('${_playlists[name]?.length ?? 0} треков'),
                      onTap: () => Navigator.pop(sheetContext, name),
                    )),
            if (_playlists.keys.every((name) => name == sourceName))
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Создай ещё один плейлист, чтобы скопировать туда выбранные композиции.'),
              ),
          ],
        ),
      ),
    );
    if (targetName == null || !mounted) return;
    final target = _playlists[targetName];
    if (target == null) return;
    final before = target.length;
    setState(() {
      _playlists[targetName] = mergeMusicTracks(existing: target, incoming: selected);
      _selectedPlaylistTrackIds.clear();
      _playlistSelectionMode = false;
    });
    await _savePlaylists();
    if (mounted) {
      _showMessage('Скопировано в «$targetName»: ${_playlists[targetName]!.length - before} новых треков.');
    }
  }

  Future<void> _moveSelectedPlaylistTracks(String sourceName) async {
    final source = _playlists[sourceName];
    if (source == null || _selectedPlaylistTrackIds.isEmpty) return;
    final selectedIds = Set<String>.from(_selectedPlaylistTrackIds);
    final selected = source.where((track) => selectedIds.contains(track.id)).toList();
    if (selected.isEmpty) return;
    final targetName = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1B1A16),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 4, 8, 12),
              child: Text(
                'ПЕРЕМЕСТИТЬ В ПЛЕЙЛИСТ',
                style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.2),
              ),
            ),
            ..._playlists.keys.where((name) => name != sourceName).map((name) =>
              ListTile(
                leading: Icon(Icons.drive_file_move, color: _accent),
                title: Text(name),
                subtitle: Text('${_playlists[name]?.length ?? 0} треков'),
                onTap: () => Navigator.pop(sheetContext, name),
              )),
          ],
        ),
      ),
    );
    if (targetName == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Переместить выбранные треки?'),
        content: Text(
          '${selected.length} треков будут перенесены из «$sourceName» в «$targetName». '
          'Повторы в целевом плейлисте не добавятся.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Переместить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final currentSource = _playlists[sourceName];
    final currentDestination = _playlists[targetName];
    if (currentSource == null || currentDestination == null) return;
    final result = moveMusicTracksBetweenPlaylists(
      source: currentSource,
      destination: currentDestination,
      selectedIds: selectedIds,
    );
    final movedCount = currentSource.length - result.source.length;
    setState(() {
      _playlists[sourceName] = result.source;
      _playlists[targetName] = result.destination;
      _selectedPlaylistTrackIds.clear();
      _playlistSelectionMode = false;
    });
    await _savePlaylists();
    if (mounted) {
      _showMessage('Перемещено: $movedCount треков в «$targetName».');
    }
  }

  Future<void> _addSelectedTracksToFavorites(String sourceName) async {
    final source = _playlists[sourceName];
    if (source == null || _selectedPlaylistTrackIds.isEmpty) return;
    final selected = source.where((track) => _selectedPlaylistTrackIds.contains(track.id)).toList();
    if (selected.isEmpty) return;
    final before = _favorites.length;
    setState(() {
      _favorites = mergeMusicTracks(existing: _favorites, incoming: selected);
      _selectedPlaylistTrackIds.clear();
      _playlistSelectionMode = false;
    });
    await _saveFavorites();
    if (mounted) _showMessage('В избранное добавлено: ${_favorites.length - before}.');
  }

  void _invertVisiblePlaylistSelection(Iterable<MusicTrack> tracks) {
    final updated = invertPlaylistTrackSelection(
      selectedIds: _selectedPlaylistTrackIds,
      visibleTracks: tracks,
    );
    setState(() {
      _selectedPlaylistTrackIds
        ..clear()
        ..addAll(updated);
      _playlistSelectionMode = _selectedPlaylistTrackIds.isNotEmpty;
    });
  }

  Future<void> _reorderPlaylistTracks(String name, int oldIndex, int newIndex) async {
    final tracks = _playlists[name];
    if (tracks == null || oldIndex < 0 || oldIndex >= tracks.length ||
        newIndex < 0 || newIndex >= tracks.length || oldIndex == newIndex) {
      return;
    }
    final queueMirrorsPlaylist = _queue.length == tracks.length &&
        tracks.every((item) => _queue.any((queued) => queued.id == item.id));
    final reorderedTracks = reorderMusicTracks(
      tracks: tracks,
      oldIndex: oldIndex,
      newIndex: newIndex,
    );
    setState(() {
      _playlists[name] = reorderedTracks;
      if (queueMirrorsPlaylist) {
        final reorderedQueue = reorderMusicTracks(
          tracks: _queue,
          oldIndex: oldIndex,
          newIndex: newIndex,
        );
        _queue = reorderedQueue;
        if (_queueIndex == oldIndex) {
          _queueIndex = newIndex;
        } else if (oldIndex < _queueIndex && newIndex >= _queueIndex) {
          _queueIndex--;
        } else if (oldIndex > _queueIndex && newIndex <= _queueIndex) {
          _queueIndex++;
        }
      }
    });
    await _savePlaylists();
    if (queueMirrorsPlaylist) _schedulePlaybackSessionSave();
  }

  Future<void> _deletePlaylist(String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Удалить плейлист?'),
        content: Text('«$name» будет удалён вместе со списком треков. Это действие нельзя отменить.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB94B4B)),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _playlists.remove(name);
      if (_activePlaylistName == name) _activePlaylistName = null;
    });
    await _savePlaylists();
    if (mounted) _showMessage('Плейлист «$name» удалён.');
  }

  Future<void> _loadOfflineTracks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('music_one_offline_tracks');
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final restored = <OfflineTrack>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          final offline = OfflineTrack.fromJson(Map<String, dynamic>.from(item));
          if (offline.track.id.isNotEmpty && await File(offline.path).exists()) {
            restored.add(offline);
          }
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() => _offlineTracks = restored);
      if (restored.length != decoded.length) await _saveOfflineTracks();
    } catch (_) {
      // Missing or damaged download metadata must not prevent the library from opening.
    }
  }

  Future<void> _saveOfflineTracks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'music_one_offline_tracks',
        jsonEncode(_offlineTracks.map((item) => item.toJson()).toList()),
      );
      await AccountService.markDirty('music_one_offline_tracks');
    } catch (_) {
      if (mounted) _showMessage('Не удалось сохранить список офлайн-композиций.');
    }
  }

  Future<void> _downloadTrack(MusicTrack track) async {
    if (!canDownloadTrack(track)) {
      _showMessage(downloadAvailabilityMessage(track));
      return;
    }
    if (_offlineTracks.any((item) => item.track.id == track.id)) {
      _showMessage('Композиция уже сохранена для офлайн-прослушивания.');
      return;
    }
    if (_downloadingTrackIds.contains(track.id)) {
      _showMessage('Эта композиция уже скачивается.');
      return;
    }
    setState(() => _downloadingTrackIds.add(track.id));
    _showMessage('Скачивание «${track.title}»…');
    try {
      final path = await _offlineService.download(track);
      if (!mounted) return;
      setState(() {
        _offlineTracks = [
          ..._offlineTracks,
          OfflineTrack(track: track, path: path),
        ];
      });
      await _saveOfflineTracks();
      if (mounted) _showMessage('Композиция сохранена для офлайн-прослушивания.');
    } catch (error) {
      if (mounted) _showMessage('Не удалось скачать композицию: $error');
    } finally {
      if (mounted) setState(() => _downloadingTrackIds.remove(track.id));
    }
  }

  Future<void> _removeOfflineTrack(MusicTrack track) async {
    final index = _offlineTracks.indexWhere((item) => item.track.id == track.id);
    if (index < 0) return;
    if (_currentTrack?.id == track.id &&
        (_playerState == PlayerState.playing || _playerState == PlayerState.paused)) {
      _showMessage('Сначала останови воспроизведение этой композиции.');
      return;
    }
    final offline = _offlineTracks[index];
    try {
      await _offlineService.delete(offline.path);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _offlineTracks.removeWhere((item) => item.track.id == track.id));
    await _saveOfflineTracks();
    if (mounted) _showMessage('Офлайн-копия удалена.');
  }

  Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList('jamendo_favorites') ?? [];
      final restored = <MusicTrack>[];
      for (final value in saved) {
        try {
          restored.add(MusicTrack.fromJson(
            Map<String, dynamic>.from(jsonDecode(value)),
          ));
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _favorites = restored;
        _loadingLibrary = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingLibrary = false);
    }
  }

  Future<void> _saveFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'jamendo_favorites',
        _favorites.map((track) => jsonEncode(track.toJson())).toList(),
      );
      await prefs.setBool('music_one_favorites_dirty', true);
      await AccountService.markDirty('jamendo_favorites');
    } catch (_) {
      if (mounted) _showMessage('Не удалось сохранить избранное на этом устройстве.');
    }
  }

  Future<void> _loadPopular() async {
    final requestId = ++_popularRequestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tracks = await _service.getPopular();
      if (!mounted || requestId != _popularRequestId) return;
      setState(() {
        _popular = tracks;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || requestId != _popularRequestId) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  static const List<String> _allMoodGenres = [
    'pop', 'rock', 'alternative', 'indie', 'indie pop', 'indie rock',
    'electronic', 'house', 'deep house', 'techno', 'trance', 'ambient',
    'downtempo', 'drum and bass', 'dubstep', 'disco', 'funk', 'soul',
    'r&b', 'hip hop', 'rap', 'trap', 'lo-fi', 'jazz', 'blues',
    'classical', 'soundtrack', 'opera', 'metal', 'heavy metal',
    'punk', 'hardcore', 'folk', 'country', 'singer-songwriter',
    'reggae', 'ska', 'latin', 'salsa', 'reggaeton', 'afrobeats',
    'world', 'k-pop', 'j-pop', 'gospel', 'new age', 'acoustic',
    'chill', 'easy listening', 'dance', 'progressive rock',
  ];

  Future<void> _showMoodGenrePicker() async {
    final selected = Set<String>.from(_preferredGenres);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          backgroundColor: const Color(0xFF1B1A16),
          title: const Text('Выбери свои жанры'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Выбирай любое количество направлений — они будут влиять на рекомендации и музыкальные подборки.',
                    style: TextStyle(color: Colors.white60, fontSize: 12, height: 1.4)),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final genre in _allMoodGenres)
                        FilterChip(
                          label: Text(_genreLabel(genre)),
                          selected: selected.contains(genre),
                          selectedColor: _accent.withValues(alpha: .22),
                          checkmarkColor: _accent,
                          side: BorderSide(color: selected.contains(genre) ? _accent : Colors.white12),
                          onSelected: (value) {
                            refresh(() {
                              if (value) {
                                selected.add(genre);
                              } else {
                                selected.remove(genre);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Выбрано жанров: ${selected.length}',
                    style: TextStyle(color: _accent, fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => refresh(() => selected.clear()),
              child: const Text('Сбросить'),
            ),
            FilledButton(
              onPressed: () async {
                setState(() {
                  _preferredGenres
                    ..clear()
                    ..addAll(selected);
                });
                Navigator.pop(dialogContext);
                await _savePreferredGenres();
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _playAlbum(MusicAlbum album) async {
    if (album.id.trim().isEmpty) {
      _showMessage('У этого релиза нет идентификатора в каталоге.');
      return;
    }
    _showMessage('Загружаю треки альбома «${album.name}»…');
    try {
      final tracks = await _service.getAlbumTracks(album.id);
      if (!mounted) return;
      if (tracks.isEmpty) {
        _showMessage('В этом альбоме пока нет доступных для воспроизведения треков.');
        return;
      }
      await _playCollection(tracks);
    } catch (error) {
      if (mounted) _showMessage('Не удалось загрузить альбом: $error');
    }
  }

  Future<void> _openGenre(String query) async {
    setState(() {
      _selectedTab = 1;
      _catalogMode = 0;
      _searchController.text = query;
      _searchResults = [];
      _searchError = null;
      _catalogError = null;
    });
    await _runCatalogSearch(query);
  }

  Future<void> _runCatalogSearch(String query) async {
    final requestId = ++_catalogRequestId;
    _searchRequestId++;
    final clean = query.trim();
    if (clean.isEmpty) {
      setState(() {
        _searchResults = [];
        _artistResults = [];
        _albumResults = [];
        _searchError = null;
        _catalogError = null;
        _searching = false;
        _catalogLoading = false;
      });
      return;
    }
    if (clean.length < 2) {
      setState(() {
        _searchResults = [];
        _artistResults = [];
        _albumResults = [];
        _searchError = null;
        _catalogError = null;
        _searching = false;
        _catalogLoading = false;
      });
      return;
    }
    if (_catalogMode == 0) {
      setState(() { _catalogError = null; _searchError = null; });
      await _search(clean);
      return;
    }
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
      _searchError = null;
      _searching = false;
    });
    try {
      if (_catalogMode == 1) {
        final rows = await _service.searchArtists(clean);
        if (!mounted || requestId != _catalogRequestId) return;
        setState(() {
          _artistResults = rows;
          _catalogError = null;
        });
      } else {
        final rows = await _service.searchAlbums(clean);
        if (!mounted || requestId != _catalogRequestId) return;
        setState(() {
          _albumResults = rows;
          _catalogError = null;
        });
      }
      await _rememberSearch(clean);
    } catch (error) {
      if (!mounted || requestId != _catalogRequestId) return;
      setState(() => _catalogError = error.toString());
    } finally {
      // A timed-out, failed, or successful current request must always release
      // the catalog spinner. Older requests must never alter a newer search.
      if (mounted && requestId == _catalogRequestId) {
        setState(() => _catalogLoading = false);
      }
    }
  }

  Future<void> _openArtistFromTrack(MusicTrack track) async {
    // The selected track already contains its artist ID, name and artwork.
    if (track.artistId.trim().isNotEmpty && track.artist.trim().isNotEmpty) {
      final artist = MusicArtist(id: track.artistId, name: track.artist, image: '');
      unawaited(_openCatalogTracks(
        () => _service.getArtistTracks(artist.id, artistName: artist.name),
        artist.name,
        artist: artist,
        initialTracks: [track],
      ));
      return;
    }

    try {
      if (track.artist.trim().isEmpty) {
        _showMessage('Страница исполнителя пока недоступна в каталоге.');
        return;
      }
      final matches = await _service.searchArtists(track.artist);
      if (!mounted) return;
      MusicArtist? artist;
      for (final candidate in matches) {
        if (candidate.name.trim().toLowerCase() == track.artist.trim().toLowerCase()) {
          artist = candidate;
          break;
        }
      }
      if (artist == null) {
        _showMessage('Страница исполнителя пока недоступна в каталоге.');
        return;
      }
      unawaited(_openCatalogTracks(
        () => _service.getArtistTracks(artist!.id, artistName: artist.name),
        artist.name,
        artist: artist,
      ));
    } catch (error) {
      if (mounted) _showMessage('Не удалось открыть исполнителя: $error');
    }
  }
  Future<void> _openAlbumFromTrack(MusicTrack track) async {
    final releaseName = track.album.trim().isNotEmpty ? track.album.trim() : track.title;
    final album = MusicAlbum(
      id: track.albumId,
      name: releaseName,
      artist: track.artist,
      image: track.image,
      artistId: track.artistId,
      releaseDate: track.releaseDate,
    );

    // Reuse the album ID and artwork already supplied by the track result.
    if (track.albumId.trim().isNotEmpty) {
      unawaited(_openCatalogTracks(
        () => _service.getAlbumTracks(track.albumId),
        releaseName,
        album: album,
        initialTracks: [track],
      ));
      return;
    }

    // Standalone tracks without an album ID still open without a name lookup.
    unawaited(_openCatalogTracks(
      () async => [track],
      releaseName,
      album: album,
      initialTracks: [track],
    ));
  }
  Widget _trackMetadataLinks(MusicTrack track) {
    final linkStyle = TextStyle(color: _accent, fontSize: 12, decoration: TextDecoration.underline, decorationColor: _accent.withValues(alpha: 0.55));
    return Wrap(
      spacing: 7,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        InkWell(
          onTap: track.artist.trim().isEmpty ? null : () => _openArtistFromTrack(track),
          child: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: linkStyle),
        ),
        if (track.genres.isNotEmpty) ...[
          const Text('·', style: TextStyle(color: Colors.white38, fontSize: 12)),
          Text(track.genres.take(2).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 11)),
        ],
        const Text('·', style: TextStyle(color: Colors.white38, fontSize: 12)),
        InkWell(
          onTap: () => _openAlbumFromTrack(track),
          child: Text(track.album.trim().isNotEmpty ? track.album : 'Релиз',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: linkStyle),
        ),
      ],
    );
  }

  Future<void> _openCatalogTracks(
    Future<List<MusicTrack>> Function() load,
    String label, {
    MusicArtist? artist,
    MusicAlbum? album,
    List<MusicTrack> initialTracks = const [],
  }) async {
    final requestId = ++_catalogRequestId;
    _searchRequestId++;

    // Capture the search state only when entering the first details page.
    // Opening an album from an artist page must still return to the original search.
    if (_catalogDetailArtist == null && _catalogDetailAlbum == null) {
      _catalogReturnQuery = _searchController.text;
      _catalogReturnMode = _catalogMode;
    }

    setState(() {
      _selectedTab = 1;
      _catalogMode = 0;
      _searchController.text = label;
      _catalogDetailArtist = artist;
      _catalogDetailAlbum = album;
      _searchResults = List<MusicTrack>.of(initialTracks);
      _trackListVisibleLimit = 8;
      _artistAlbumsVisibleLimit = 6;
      _similarArtistsVisibleLimit = 4;
      _searchError = null;
      _catalogError = null;
      _catalogLoading = true;
      _searching = false;
      _artistProfileTab = 0;
      _artistTrackFilter = 'all';
      _artistAlbumsLoading = artist != null;
      _similarArtistsLoading = artist != null;
      _artistAlbumResults = [];
      _similarArtistResults = [];
      _artistAlbumsError = null;
    });

    final tasks = <Future<void>>[];

    // Refresh the main track list; keep the seed track if the API returns
    // an empty list or temporarily fails.
    tasks.add(() async {
      try {
        final rows = await load();
        if (!mounted || requestId != _catalogRequestId) return;
        setState(() {
          if (rows.isNotEmpty) _searchResults = rows;
          _searchError = null;
          _catalogError = rows.isEmpty && initialTracks.isEmpty
              ? 'В каталоге пока нет доступных треков.'
              : null;
          _catalogLoading = false;
        });
      } catch (error) {
        if (!mounted || requestId != _catalogRequestId) return;
        setState(() {
          _catalogLoading = false;
          if (initialTracks.isEmpty) _catalogError = error.toString();
        });
        if (initialTracks.isEmpty) {
          _showMessage('Не удалось загрузить треки: $error');
        }
      }
    }());

    final selectedArtist = artist;
    if (selectedArtist != null && selectedArtist.id.trim().isNotEmpty) {
      // Refresh the artist profile from Jamendo whenever the page opens.
      // Search results and track metadata can contain an empty or stale image URL.
      tasks.add(() async {
        try {
          final details = await _service.getArtist(selectedArtist.id);
          if (!mounted ||
              requestId != _catalogRequestId ||
              details == null ||
              _catalogDetailArtist?.id != selectedArtist.id) {
            return;
          }
          setState(() {
            _catalogDetailArtist = MusicArtist(
              id: details.id,
              name: details.name.isNotEmpty ? details.name : selectedArtist.name,
              image: details.image.trim().isNotEmpty
                  ? details.image
                  : selectedArtist.image,
              website: details.website.trim().isNotEmpty
                  ? details.website
                  : selectedArtist.website,
              shareUrl: details.shareUrl.trim().isNotEmpty
                  ? details.shareUrl
                  : selectedArtist.shareUrl,
              shortUrl: details.shortUrl.trim().isNotEmpty
                  ? details.shortUrl
                  : selectedArtist.shortUrl,
            );
          });
        } catch (_) {
          // Keep the page usable with the metadata already available.
        }
      }());

      tasks.add(() async {
        try {
          final albums = await _service.getArtistAlbums(selectedArtist.id);
          if (!mounted || requestId != _catalogRequestId) return;
          setState(() {
            _artistAlbumResults = albums;
            _artistAlbumsError = null;
            _artistAlbumsLoading = false;
          });
        } catch (error) {
          if (!mounted || requestId != _catalogRequestId) return;
          setState(() {
            _artistAlbumsError = error.toString();
            _artistAlbumsLoading = false;
          });
        }
      }());

      tasks.add(() async {
        try {
          final info = await _service.getArtistMusicInfo(selectedArtist.id);
          final similar = info.tags.isEmpty
              ? <MusicArtist>[]
              : await _service.getSimilarArtists(info.tags, selectedArtist.id);
          if (!mounted || requestId != _catalogRequestId) return;
          setState(() {
            _similarArtistResults = similar;
            _similarArtistsLoading = false;
          });
        } catch (_) {
          if (!mounted || requestId != _catalogRequestId) return;
          setState(() => _similarArtistsLoading = false);
        }
      }());
    }

    await Future.wait(tasks);
  }
  void _closeArtistPage() {
    _catalogSearchDebounce?.cancel();
    setState(() {
      _catalogRequestId++;
      _catalogDetailArtist = null;
      _catalogDetailAlbum = null;
      _catalogMode = _catalogReturnMode;
      _searchController.text = _catalogReturnQuery;
      _searchResults = [];
      _catalogLoading = false;
      _artistAlbumsLoading = false;
      _catalogError = null;
      _artistAlbumsError = null;
    });
    if (_catalogReturnQuery.trim().length >= 2) {
      _runCatalogSearch(_catalogReturnQuery);
    }
  }

  Future<void> _search(String query) async {
    if (_catalogDetailArtist != null || _catalogDetailAlbum != null) {
      setState(() {
        _catalogDetailArtist = null;
        _catalogDetailAlbum = null;
      });
    }
    final requestId = ++_searchRequestId;
    _catalogRequestId++;
    if (query.trim().isEmpty) {
      setState(() {
        _searchResults = [];
        _searchError = null;
        _searching = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final tracks = await _service.search(query.trim());
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _searchResults = tracks;
        _searching = false;
      });
      await _rememberSearch(query);
    } catch (error) {
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _searching = false;
        _searchError = error.toString();
      });
    }
  }

  Future<void> _rememberSearch(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    setState(() {
      _searchHistory.removeWhere((item) => item.toLowerCase() == clean.toLowerCase());
      _searchHistory.insert(0, clean);
      if (_searchHistory.length > 8) _searchHistory = _searchHistory.take(8).toList();
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('music_one_search_history', _searchHistory);
    } catch (_) {
      // Search remains successful even if local history cannot be saved.
    }
  }

  Future<void> _clearSearchHistory() async {
    setState(() => _searchHistory.clear());
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('music_one_search_history');
    } catch (_) {}
  }

  Future<void> _updateArtworkTheme(MusicTrack track) async {
    if (track.image.isEmpty) {
      if (mounted) {
        setState(() {
          _accent = defaultAccent;
          _background = const Color(0xFF0D0C0A);
        });
      }
      return;
    }
    try {
      final palette = await PaletteGenerator.fromImageProvider(
        ResizeImage(NetworkImage(track.image), width: 256, height: 256),
        maximumColorCount: 16,
      ).timeout(const Duration(seconds: 8));
      if (!mounted || _currentTrack?.id != track.id) return;
      final picked = palette.vibrantColor?.color ??
          palette.darkVibrantColor?.color ??
          palette.dominantColor?.color ??
          defaultAccent;
      final dark = Color.lerp(picked, Colors.black, 0.78) ??
          const Color(0xFF0D0C0A);
      setState(() {
        _accent = picked;
        _background = dark;
      });
    } catch (_) {
      if (mounted && _currentTrack?.id == track.id) {
        setState(() {
          _accent = defaultAccent;
          _background = const Color(0xFF0D0C0A);
        });
      }
    }
  }

  Future<void> _playOrToggleTrack(MusicTrack track) async {
    if (_currentTrack?.id == track.id) {
      await _togglePlayback();
    } else {
      await _playTrack(track);
    }
  }

  Future<void> _playCollection(List<MusicTrack> tracks, {bool shuffle = false}) async {
    final unique = <String, MusicTrack>{};
    for (final track in tracks) {
      if (track.id.isNotEmpty && track.audio.isNotEmpty && !_blacklistedTrackIds.contains(track.id)) unique[track.id] = track;
    }
    if (unique.isEmpty) {
      _showMessage('В этой подборке пока нет доступных треков.');
      return;
    }
    final collection = unique.values.toList();
    if (shuffle) collection.shuffle(Random());
    setState(() {
      _queue = collection;
      _queueIndex = 0;
      _shuffle = shuffle;
    });
    _schedulePlaybackSessionSave();
    await _playTrack(collection.first, resetQueue: false);
  }

  Future<void> _playTrack(
    MusicTrack track, {
    bool resetQueue = true,
    bool recordPlay = true,
  }) async {
    if (_blacklistedTrackIds.contains(track.id)) {
      _showMessage('Этот трек находится в чёрном списке.');
      return;
    }
    if (recordPlay) {
      _recentTracks.removeWhere((item) => item.id == track.id);
      _recentTracks.insert(0, track);
      _playCount++;
      _listeningHistory.insert(0, ListeningEvent(track: track, playedAt: DateTime.now()));
      _refreshHomeMixes();
      if (_listeningHistory.length > 500) {
        _listeningHistory = _listeningHistory.take(500).toList();
      }
      _saveRecent();
      _saveListeningHistory();
    }
    if (resetQueue) {
      final activePlaylist = _activePlaylistName == '__favorites__'
          ? _favorites
          : _activePlaylistName == '__recent__'
              ? _recentTracks
              : (_activePlaylistName == null ? null : _playlists[_activePlaylistName]);
      final source = activePlaylist?.isNotEmpty == true
          ? filterAndSortLibraryTracks(
              tracks: activePlaylist!,
              query: _librarySearchQuery,
              sortMode: _librarySortMode,
              durationFilter: _libraryDurationFilter,
              playableOnly: _libraryPlayableOnly,
              genreFilter: _libraryGenreFilter,
            )
          : (_visibleTracks.isNotEmpty ? _visibleTracks : _popular);
      _queue = buildPlaybackQueue(
        source: source,
        selected: track,
        shuffle: _shuffle,
        random: _random,
      );
      _queueIndex = 0;
    }
    final resumeAt = track.id == _currentTrack?.id
        ? _pendingResumePosition
        : Duration.zero;
    setState(() {
      _currentTrack = track;
      _position = Duration.zero;
      _positionNotifier.value = Duration.zero;
      _duration = Duration.zero;
    });
    _updateArtworkTheme(track);
    _schedulePlaybackSessionSave();
    try {
      // Player.open replaces the current media itself; an explicit stop()
      // here only adds another native round-trip before every track/station.
      await _player.setVolume(_volumePercent / 100);
      final isRadio = track.id.startsWith('radio:');
      String? offlinePath;
      if (!isRadio) {
        final offlineMatches =
            _offlineTracks.where((item) => item.track.id == track.id).toList();
        offlinePath = offlineMatches.isEmpty ? null : offlineMatches.first.path;
      }
      final useOfflineFile = offlinePath != null && await File(offlinePath).exists();
      final source = useOfflineFile
          ? DeviceFileSource(offlinePath)
          : UrlSource(track.audio, isLive: track.id.startsWith('radio:'));
      // Radio streams go straight to the shared engine without a filesystem
      // lookup; normal tracks still prefer a valid downloaded copy.
      await _player.play(source);
      await _player.setPlaybackRate(_playbackRate);
      if (resumeAt > Duration.zero) {
        await _player.seek(resumeAt);
        _position = resumeAt;
      _positionNotifier.value = resumeAt;
      }
      // Keep the restored position until playback and seek have both
      // succeeded, so an early autosave cannot replace it with zero.
      _pendingResumePosition = Duration.zero;
      _schedulePlaybackSessionSave();
    } catch (error) {
      if (mounted) {
        setState(() {
          _playerState = PlayerState.stopped;
          _position = Duration.zero;
          _positionNotifier.value = Duration.zero;
          _duration = Duration.zero;
        });
        final details = error.toString();
        debugPrint('MUSIC ONE playback error [${track.id}]: $details');
        if (!track.id.startsWith('radio:')) {
          _showMessage(details.contains('80072EE2') || details.contains('Failed to set source')
              ? 'Не удалось подключиться к аудиосерверу. Он может быть временно недоступен — попробуй другую станцию или трек.'
              : 'Не удалось воспроизвести аудио. Проверь подключение и попробуй ещё раз.');
        }
      }
      // Let the radio section try the station's original URL if its resolved
      // redirect is stale or blocked by the stream host.
      if (track.id.startsWith('radio:')) rethrow;
    }
  }

  Future<void> _togglePlayback() async {
    if (_currentTrack == null) {
      if (_queue.isNotEmpty) {
        _queueIndex = _queueIndex.clamp(0, _queue.length - 1).toInt();
        await _playTrack(_queue[_queueIndex], resetQueue: false);
      } else {
        final tracks = _visibleTracks;
        if (tracks.isNotEmpty) await _playTrack(tracks.first);
      }
      return;
    }
    if (_isPlaying) {
      await _player.pause();
    } else if (_playerState == PlayerState.paused) {
      await _player.resume();
    } else {
      await _playTrack(_currentTrack!, resetQueue: false);
    }
  }

  Future<void> _playQueueTrack(MusicTrack track) async {
    final index = _queue.indexWhere((item) => item.id == track.id);
    if (index >= 0) _queueIndex = index;
    await _playTrack(track, resetQueue: false);
  }

  Future<void> _playNext() async {
    if (_queue.isEmpty) return;
    var next = _queueIndex + 1;
    var checked = 0;
    while (checked < _queue.length) {
      if (next >= _queue.length) {
        if (!_repeatAll) return;
        next = 0;
      }
      final candidate = _queue[next];
      if (!_blacklistedTrackIds.contains(candidate.id)) {
        _queueIndex = next;
        await _playTrack(candidate, resetQueue: false);
        return;
      }
      next++;
      checked++;
    }
    _showMessage('В очереди остались только треки из чёрного списка.');
  }

  Future<void> _playPrevious() async {
    if (_position.inSeconds > 3) {
      final current = _currentTrack;
      if (current != null) {
        await _playTrack(current, resetQueue: false, recordPlay: false);
      } else {
        await _player.seek(Duration.zero);
      }
      return;
    }
    if (_queue.isEmpty) return;
    var previous = _queueIndex - 1;
    var checked = 0;
    while (checked < _queue.length) {
      if (previous < 0) {
        if (_repeatAll && _queue.length > 1) {
          previous = _queue.length - 1;
        } else {
          await _player.seek(Duration.zero);
          return;
        }
      }
      final candidate = _queue[previous];
      if (!_blacklistedTrackIds.contains(candidate.id)) {
        _queueIndex = previous;
        await _playTrack(candidate, resetQueue: false);
        return;
      }
      previous--;
      checked++;
    }
    _showMessage('В очереди нет доступных треков вне чёрного списка.');
  }

  void _removeQueueTrack(MusicTrack track) {
    final index = _queue.indexWhere((item) => item.id == track.id);
    if (index < 0 || track.id == _currentTrack?.id) return;
    setState(() {
      _queue.removeAt(index);
      if (index < _queueIndex) _queueIndex--;
      if (_queue.isEmpty) _queueIndex = -1;
    });
    _schedulePlaybackSessionSave();
  }

  void _reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex < 0 || newIndex >= _queue.length || newIndex == oldIndex) return;
    setState(() {
      final track = _queue.removeAt(oldIndex);
      _queue.insert(newIndex, track);
      if (_queueIndex == oldIndex) {
        _queueIndex = newIndex;
      } else if (oldIndex < _queueIndex && newIndex >= _queueIndex) {
        _queueIndex--;
      } else if (oldIndex > _queueIndex && newIndex <= _queueIndex) {
        _queueIndex++;
      }
    });
    _schedulePlaybackSessionSave();
  }

  Future<void> _setPlaybackRate(double value) async {
    const allowed = <double>[0.75, 1.0, 1.25, 1.5, 2.0];
    final exact = allowed.contains(value) ? value : 1.0;
    setState(() => _playbackRate = exact);
    if (_playerState == PlayerState.playing || _playerState == PlayerState.paused) {
      await _player.setPlaybackRate(exact);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('music_one_playback_rate', exact);
  }

  Future<void> _exportBackup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final values = <String, Object?>{
        for (final key in prefs.getKeys())
          if (key.startsWith('music_one_') || key == 'jamendo_favorites') key: prefs.get(key),
      };
      final backup = buildMusicOneBackup(values);
      final bytes = Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(backup)));
      final path = await FilePicker.saveFile(
        dialogTitle: 'Сохранить резервную копию MUSIC ONE',
        fileName: 'music_one_backup.json',
        bytes: bytes,
      );
      if (path != null && mounted) _showMessage('Резервная копия MUSIC ONE сохранена.');
    } catch (error) {
      if (mounted) _showMessage('Не удалось создать копию: $error');
    }
  }

  Future<void> _importBackup() async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['json']);
      if (picked.isEmpty) return;
      final bytes = await picked.single.readAsBytes();
      final restored = parseMusicOneBackup(utf8.decode(bytes));
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF1B1A16),
          title: const Text('Восстановить резервную копию?'),
          content: Text('Будут заменены настройки, избранное, история и плейлисты. Текущая очередь и позиция воспроизведения останутся без изменений. Разделов данных: ${restored.length}.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Восстановить')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().where((key) => (key.startsWith('music_one_') || key == 'jamendo_favorites') && key != 'music_one_playback_session').toList()) {
        await prefs.remove(key);
      }
      for (final entry in restored.entries) {
        final value = entry.value;
        if (value is String) {
          await prefs.setString(entry.key, value);
        } else if (value is bool) {
          await prefs.setBool(entry.key, value);
        } else if (value is int) {
          await prefs.setInt(entry.key, value);
        } else if (value is double) {
          await prefs.setDouble(entry.key, value);
        } else if (value is List && value.every((item) => item is String)) {
          await prefs.setStringList(entry.key, value.cast<String>());
        }
      }
      await _loadFavorites();
      await _loadSettings();
      if (_playerState == PlayerState.playing || _playerState == PlayerState.paused) {
        await _player.setPlaybackRate(_playbackRate);
      }
      final restoredVolume = prefs.getInt('music_one_volume');
      if (restoredVolume != null && mounted) {
        setState(() => _volumePercent = restoredVolume.clamp(0, 100).toInt());
        await _player.setVolume(_volumePercent / 100);
      }
      if (mounted) _showMessage('Резервная копия восстановлена.');
    } catch (error) {
      if (mounted) _showMessage('Не удалось восстановить копию: $error');
    }
  }

  Future<void> _setVolume(int value) async {
    final exact = value.clamp(0, 100).toInt();
    setState(() => _volumePercent = exact);
    await _player.setVolume(exact / 100.0);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('music_one_volume', exact);
  }

  Future<void> _loadBlacklist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('music_one_blacklisted_tracks') ?? <String>[];
      final restored = <MusicTrack>[];
      for (final value in raw) {
        try { restored.add(MusicTrack.fromJson(Map<String, dynamic>.from(jsonDecode(value)))); } catch (_) {}
      }
      if (mounted) setState(() => _blacklistedTracks = restored);
    } catch (_) {}
  }

  Future<void> _saveBlacklist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('music_one_blacklisted_tracks',
      _blacklistedTracks.map((track) => jsonEncode(track.toJson())).toList());
    await AccountService.markDirty('music_one_blacklisted_tracks');
  }

  Future<void> _toggleBlacklist(MusicTrack track) async {
    final exists = _blacklistedTrackIds.contains(track.id);
    setState(() {
      _blacklistedTracks.removeWhere((item) => item.id == track.id);
      if (!exists) _blacklistedTracks.add(track);
    });
    await _saveBlacklist();
    if (!exists && _currentTrack?.id == track.id) {
      await _player.stop();
      if (mounted) setState(() { _playerState = PlayerState.stopped; _currentTrack = null; });
      await _playNext();
    }
    if (mounted) _showMessage(exists ? 'Трек удалён из чёрного списка.' : 'Трек добавлен в чёрный список.');
  }

  Future<void> _toggleFavorite(MusicTrack track) async {
    setState(() {
      final index = _favorites.indexWhere((item) => item.id == track.id);
      if (index >= 0) {
        _favorites.removeAt(index);
      } else {
        _favorites.add(track);
      }
    });
    await _saveFavorites();
  }

  bool _isFavorite(MusicTrack track) =>
      _favorites.any((item) => item.id == track.id);

  String _formatTrackDuration(int seconds) {
    if (seconds <= 0) return 'Неизвестно';
    final duration = Duration(seconds: seconds);
    final minutes = duration.inMinutes;
    final remainder = duration.inSeconds % 60;
    final secondsText = remainder.toString().padLeft(2, '0');
    return '$minutes:$secondsText';
  }

  Future<void> _showTrackActions(MusicTrack track) async {
    final actions = <({String id, String title, IconData icon})>[
      (id: 'like', title: _isFavorite(track) ? 'Убрать из медиатеки' : 'Нравится', icon: _isFavorite(track) ? Icons.favorite : Icons.favorite_border),
      (id: 'trailer', title: 'Трейлер', icon: Icons.movie_outlined),
      (id: 'radio', title: 'Моя волна по треку', icon: Icons.graphic_eq_rounded),
      (id: 'next', title: 'Играть следующим', icon: Icons.skip_next_rounded),
      (id: 'end', title: 'Добавить в конец очереди', icon: Icons.queue_music_rounded),
      (id: 'dislike', title: 'Не нравится', icon: Icons.thumb_down_alt_outlined),
      (id: 'blacklist', title: _blacklistedTrackIds.contains(track.id) ? 'Убрать из чёрного списка' : 'В чёрный список', icon: Icons.block_rounded),
      (id: 'playlist', title: 'Добавить в плейлист', icon: Icons.playlist_add_rounded),
      (id: 'share', title: 'Поделиться', icon: Icons.share_outlined),
      (id: 'album', title: 'Перейти к альбому', icon: Icons.album_outlined),
      (id: 'artist', title: 'Перейти к исполнителю', icon: Icons.person_outline_rounded),
      (id: 'info', title: 'О треке', icon: Icons.info_outline_rounded),
      (id: 'download', title: 'Скачать', icon: Icons.download_for_offline_outlined),
      (id: 'report', title: 'Сообщить о проблеме', icon: Icons.flag_outlined),
    ];
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1B1A16),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 18),
          children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: 16),
            Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(9), child: SizedBox(width: 48, height: 48,
                child: track.image.isNotEmpty ? Image.network(track.image, fit: BoxFit.cover,
                    cacheWidth: 128,
                    cacheHeight: 128,
                  errorBuilder: (_, _, _) => _coverPlaceholder()) : _coverPlaceholder())),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 12)),
              ])),
            ]),
            const Divider(color: Colors.white12, height: 24),
            for (final action in actions)
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: Icon(action.icon, color: action.id == 'like' ? const Color(0xFFEE83A5) : Colors.white70),
                title: Text(action.title, style: const TextStyle(fontSize: 14)),
                onTap: () => Navigator.pop(sheetContext, action.id),
              ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'like':
        await _toggleFavorite(track);
        break;
      case 'next':
        _addNextInQueue(track);
        break;
      case 'end':
        _addToQueue(track);
        break;
      case 'playlist':
        await _addToPlaylist(track);
        break;
      case 'share':
        final link = track.shareUrl.trim();
        if (link.isEmpty) {
          _showMessage('Для этого трека ссылка пока недоступна.');
        } else {
          await Clipboard.setData(ClipboardData(text: link));
          if (mounted) _showMessage('Ссылка на трек скопирована — можно отправить её.');
        }
        break;
      case 'album':
        await _openAlbumFromTrack(track);
        break;
      case 'artist':
        await _openArtistFromTrack(track);
        break;
      case 'info':
        await _showTrackInfo(track);
        break;
      case 'download':
        await _downloadTrack(track);
        break;
      case 'radio':
        _showMessage('Подбираем похожие композиции…');
        try {
          final related = await _service.search(track.artist);
          if (!mounted) return;
          final mix = related.where((item) => item.id != track.id).toList();
          if (mix.isEmpty) {
            _showMessage('Пока не удалось собрать волну по этому треку.');
          } else {
            _playCollection([track, ...mix]);
            _showMessage('Запущена волна по треку «${track.title}».');
          }
        } catch (_) {
          if (mounted) _showMessage('Не удалось собрать волну. Попробуй позже.');
        }
        break;
      case 'trailer':
        _showMessage('Трейлер для этой композиции пока не предоставлен каталогом.');
        break;
      case 'blacklist':
        await _toggleBlacklist(track);
        break;
      case 'dislike':
        final prefs = await SharedPreferences.getInstance();
        final disliked = prefs.getStringList('music_one_disliked_tracks') ?? <String>[];
        if (!disliked.contains(track.id)) disliked.add(track.id);
        await prefs.setStringList('music_one_disliked_tracks', disliked);
        if (mounted) _showMessage('Отметка «Не нравится» сохранена на этом устройстве.');
        break;
      case 'report':
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: const Color(0xFF1B1A16),
            title: const Text('Сообщить о проблеме'),
            content: const Text('Что не так с этой композицией? Сейчас отправка обращений ещё не подключена.'),
            actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Закрыть'))],
          ),
        );
        break;
    }
  }

  Future<void> _showTrackInfo(MusicTrack track) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: Text(track.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(track.artist, style: TextStyle(color: _accent, fontWeight: FontWeight.w700)),
                const SizedBox(height: 14),
                _infoLine('Альбом', track.album.isEmpty ? 'Не указан' : track.album),
                _infoLine('Длительность', _formatTrackDuration(track.duration)),
                _infoLine(
                  'Офлайн-загрузка',
                  _offlineTracks.any((item) => item.track.id == track.id)
                      ? 'Сохранено на этом устройстве'
                      : _downloadingTrackIds.contains(track.id)
                          ? 'Скачивается…'
                          : downloadAvailabilityMessage(track),
                ),
                const SizedBox(height: 10),
                const Text('ЛИЦЕНЗИЯ', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                const SizedBox(height: 5),
                SelectableText(track.license.isEmpty ? 'Сведения о лицензии не предоставлены.' : track.license),
                if (track.shareUrl.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('СТРАНИЦА ТРЕКА', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                  const SizedBox(height: 5),
                  SelectableText(track.shareUrl),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (track.shareUrl.isNotEmpty)
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: track.shareUrl));
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) _showMessage('Ссылка на трек скопирована.');
              },
              child: const Text('Копировать ссылку'),
            ),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Закрыть')),
        ],
      ),
    );
  }

  Widget _infoLine(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 105, child: Text(label, style: const TextStyle(color: Colors.white54))),
        Expanded(child: Text(value)),
      ],
    ),
  );

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _saveQueueAsPlaylist() async {
    final tracks = _queue.where((track) => track.id.isNotEmpty && track.audio.isNotEmpty).toList();
    if (tracks.isEmpty) {
      _showMessage('В очереди пока нет треков для сохранения.');
      return;
    }
    final controller = TextEditingController(text: 'Моя очередь');
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Сохранить очередь как плейлист'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(hintText: 'Название плейлиста'),
          onSubmitted: (name) => Navigator.pop(dialogContext, name.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Сохранить')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    final baseName = value.trim();
    if (baseName.isEmpty) {
      _showMessage('Введи название плейлиста.');
      return;
    }
    final base = baseName.length > 40 ? baseName.substring(0, 40).trimRight() : baseName;
    var name = base;
    var suffix = 2;
    while (_playlists.keys.any((item) => item.toLowerCase() == name.toLowerCase())) {
      final ending = ' ($suffix)';
      name = '${base.substring(0, base.length.clamp(1, 40 - ending.length).toInt())}$ending';
      suffix++;
    }
    setState(() {
      _playlists[name] = List<MusicTrack>.from(tracks);
      _activePlaylistName = name;
      _selectedTab = 2;
    });
    await _savePlaylists();
    if (mounted) _showMessage('Очередь сохранена как «$name» · ${tracks.length} треков.');
  }

  Future<void> _copyQueueM3u() async {
    final content = buildM3uPlaylist(_queue);
    if (content == '#EXTM3U') {
      _showMessage('В очереди нет доступных интернет-ссылок на аудио.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: content));
    if (mounted) _showMessage('Очередь скопирована в формате M3U.');
  }

  Future<void> _exportQueueM3uFile() async {
    final content = buildM3uPlaylist(_queue);
    if (content == '#EXTM3U') {
      _showMessage('В очереди нет доступных интернет-ссылок на аудио.');
      return;
    }
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: 'Сохранить очередь MUSIC ONE',
        fileName: 'music_one_queue.m3u',
        bytes: Uint8List.fromList(utf8.encode(content)),
      );
      if (path != null && mounted) _showMessage('Очередь сохранена в M3U-файл.');
    } catch (error) {
      if (mounted) _showMessage('Не удалось сохранить очередь: $error');
    }
  }

  void _openQueueSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF151713),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * 0.76,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'ОЧЕРЕДЬ ВОСПРОИЗВЕДЕНИЯ',
                          style: TextStyle(
                            fontSize: 12,
                            letterSpacing: 1.3,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      Text(
                        '${_queue.length} треков',
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Действия с очередью',
                        onSelected: (action) {
                          if (action == 'playlist') _saveQueueAsPlaylist();
                          if (action == 'copy_m3u') _copyQueueM3u();
                          if (action == 'save_m3u') _exportQueueM3uFile();
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(value: 'playlist', child: ListTile(
                            dense: true, leading: Icon(Icons.playlist_add_rounded), title: Text('Сохранить как плейлист'))),
                          PopupMenuItem(value: 'copy_m3u', child: ListTile(
                            dense: true, leading: Icon(Icons.copy_rounded), title: Text('Копировать M3U'))),
                          PopupMenuItem(value: 'save_m3u', child: ListTile(
                            dense: true, leading: Icon(Icons.save_alt_rounded), title: Text('Сохранить M3U-файл'))),
                        ],
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Очистить очередь, оставив текущий трек',
                        onPressed: _queue.length > (_currentTrack == null ? 0 : 1)
                            ? () {
                                _clearQueue();
                                setSheetState(() {});
                              }
                            : null,
                        icon: const Icon(Icons.clear_all_rounded),
                      ),
                    ],
                  ),
                  const Divider(color: Colors.white12),
                  Expanded(
                    child: _queue.isEmpty
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.queue_music_rounded, size: 42, color: Colors.white30),
                                SizedBox(height: 10),
                                Text('Очередь пока пуста', style: TextStyle(color: Colors.white54)),
                                SizedBox(height: 4),
                                Text(
                                  'Добавляй треки через меню композиции.',
                                  style: TextStyle(color: Colors.white38, fontSize: 12),
                                ),
                              ],
                            ),
                          )
                        : ReorderableListView.builder(
                            buildDefaultDragHandles: false,
                            itemCount: _queue.length,
                            onReorderItem: (oldIndex, newIndex) {
                              _reorderQueue(oldIndex, newIndex);
                              setSheetState(() {});
                            },
                            itemBuilder: (context, index) {
                              final item = _queue[index];
                              final active = item.id == _currentTrack?.id;
                              return Material(
                                key: ValueKey(item.id),
                                color: active
                                    ? _accent.withValues(alpha: 0.10)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                                  leading: ReorderableDragStartListener(
                                    index: index,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                          width: 22,
                                          child: active
                                              ? Icon(Icons.equalizer_rounded, color: _accent, size: 18)
                                              : Text(
                                                  '${index + 1}',
                                                  textAlign: TextAlign.center,
                                                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                                                ),
                                        ),
                                        const SizedBox(width: 8),
                                        const Icon(Icons.drag_indicator_rounded, color: Colors.white30),
                                      ],
                                    ),
                                  ),
                                  title: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                                    ),
                                  ),
                                  subtitle: Text(
                                    active ? 'Сейчас играет • ${item.artist}' : item.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: active ? _accent : Colors.white54,
                                    ),
                                  ),
                                  trailing: active
                                      ? const Icon(Icons.volume_up_rounded, color: Colors.white54, size: 18)
                                      : IconButton(
                                          tooltip: 'Убрать из очереди',
                                          onPressed: () {
                                            _removeQueueTrack(item);
                                            setSheetState(() {});
                                          },
                                          icon: const Icon(Icons.close_rounded, color: Colors.white54),
                                        ),
                                  onTap: () {
                                    Navigator.of(sheetContext).pop();
                                    _playQueueTrack(item);
                                  },
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openArtistFromSongScreen(MusicTrack track) async {
    await Navigator.of(context).maybePop();
    if (mounted) await _openArtistFromTrack(track);
  }

  Future<void> _openAlbumFromSongScreen(MusicTrack track) async {
    await Navigator.of(context).maybePop();
    if (mounted) await _openAlbumFromTrack(track);
  }

  void _openSongScreen() {
    final track = _currentTrack;
    if (track == null) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SongScreen(
        track: track,
        getCurrentTrack: () => _currentTrack ?? track,
        player: _player,
        queue: _queue,
        getPosition: () => _position,
        getDuration: () => _duration,
        isPlaying: () => _isPlaying,
        volumePercent: _volumePercent,
        onVolumeChanged: _setVolume,
        onPlayPause: _togglePlayback,
        onNext: _playNext,
        onPrevious: _playPrevious,
        onSeek: (value) => _player.seek(value),
        onSelectQueueTrack: _playQueueTrack,
        onRemoveQueueTrack: _removeQueueTrack,
        onReorderQueue: _reorderQueue,
        onClearQueue: _clearQueue,
        onSleepTimerChanged: _setSleepTimer,
        sleepTimerEnd: _sleepTimerEnd,
        sleepAfterCurrentTrack: _sleepAfterCurrentTrack,
        accent: _accent,
        background: _background,
        shuffle: _shuffle,
        repeatOne: _repeatOne,
        repeatAll: _repeatAll,
        onShuffleChanged: _setShuffle,
        onRepeatChanged: _setRepeatOne,
        onRepeatAllChanged: _setRepeatAll,
        onOpenArtist: (selectedTrack) => unawaited(_openArtistFromSongScreen(selectedTrack)),
        onOpenAlbum: (selectedTrack) => unawaited(_openAlbumFromSongScreen(selectedTrack)),
        isFavorite: _isFavorite,
        onToggleFavorite: _toggleFavorite,
        onMoreActions: _showTrackActions,
      ),
    ));
  }

  Widget _header() {
    final title = _catalogDetailArtist?.name ??
        _catalogDetailAlbum?.name ??
        const ['Главная', 'Поиск', 'Моя медиатека', 'Профиль', 'Настройки', 'Радио']
            .elementAt(_selectedTab.clamp(0, 5).toInt());
    final subtitle = _catalogDetailArtist != null
        ? 'ИСПОЛНИТЕЛЬ'
        : _catalogDetailAlbum != null
            ? 'АЛЬБОМ'
            : const ['ТВОЁ МУЗЫКАЛЬНОЕ ПРОСТРАНСТВО', 'ОТКРЫВАЙ НОВОЕ', 'ТВОЯ КОЛЛЕКЦИЯ', 'ЛИЧНОЕ ПРОСТРАНСТВО', 'НАСТРОЙ ПОД СЕБЯ', 'СТАНЦИИ СО ВСЕГО МИРА']
                .elementAt(_selectedTab.clamp(0, 5).toInt());
    return Container(
      height: 82,
      padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < 760 ? 18 : 34),
      decoration: BoxDecoration(
        color: const Color(0xFF0B1119).withValues(alpha: .97),
        border: Border(bottom: BorderSide(color: const Color(0xFF263342).withValues(alpha: .72))),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .22), blurRadius: 22, offset: const Offset(0, 6))],
      ),
      child: Row(children: [
        if (_catalogDetailArtist != null || _catalogDetailAlbum != null)
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: IconButton(tooltip: 'Назад к поиску', onPressed: _closeArtistPage,
              icon: const Icon(Icons.arrow_back_rounded, size: 19)),
          ),
        Expanded(child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -.45)),
            const SizedBox(height: 3),
            Text(subtitle, maxLines: 1, style: TextStyle(color: _accent.withValues(alpha: .78),
              fontSize: 8, fontWeight: FontWeight.w900, letterSpacing: 1.55)),
          ],
        )),
        if (defaultTargetPlatform == TargetPlatform.android)
          IconButton(
            tooltip: 'Настройки',
            onPressed: () => setState(() => _selectedTab = 4),
            icon: Icon(Icons.settings_outlined,
              color: _selectedTab == 4 ? _accent : const Color(0xFFB5B8AE), size: 21),
          ),
        InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => setState(() => _selectedTab = 3),
          child: CircleAvatar(
            radius: 17,
            backgroundColor: _accent.withValues(alpha: .14),
            backgroundImage: _profileAvatarPath.isNotEmpty && File(_profileAvatarPath).existsSync()
                ? FileImage(File(_profileAvatarPath)) : null,
            child: _profileAvatarPath.isEmpty || !File(_profileAvatarPath).existsSync()
                ? Icon(Icons.person_rounded, color: _accent, size: 18) : null,
          ),
        ),
      ]),
    );
  }

  Widget _featuredHomeCard(MusicTrack track, {required bool wide}) {
    final artworkSize = wide ? 176.0 : 142.0;
    return Container(
      constraints: const BoxConstraints(minHeight: 206),
      padding: EdgeInsets.all(wide ? 20 : 14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF401525), Color(0xFF21101F), Color(0xFF100B16)]),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: _accent.withValues(alpha: .19)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .30), blurRadius: 34, offset: const Offset(0, 14)), BoxShadow(color: _accent.withValues(alpha: .10), blurRadius: 34, spreadRadius: -8, offset: const Offset(0, 2))],
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              width: artworkSize,
              height: artworkSize,
              child: track.image.isNotEmpty
                  ? Image.network(track.image, fit: BoxFit.cover,
                      cacheWidth: 420, cacheHeight: 420,
                      errorBuilder: (_, _, _) => _coverPlaceholder())
                  : _coverPlaceholder(),
            ),
          ),
          SizedBox(width: wide ? 25 : 17),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 6, height: 6,
                    decoration: BoxDecoration(color: _accent, shape: BoxShape.circle)),
                  const SizedBox(width: 7),
                  Text('В ЦЕНТРЕ ВНИМАНИЯ',
                    style: TextStyle(color: _accent, fontSize: 9,
                      fontWeight: FontWeight.w900, letterSpacing: 1.5)),
                ]),
                const SizedBox(height: 11),
                Text(track.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: wide ? 25 : 19, height: 1.08,
                    fontWeight: FontWeight.w900, letterSpacing: -.55)),
                const SizedBox(height: 6),
                Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 14),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: _accent,
                    foregroundColor: const Color(0xFF10120D),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                  onPressed: () => _playOrToggleTrack(track),
                  icon: const Icon(Icons.play_arrow_rounded, size: 19),
                  label: const Text('Слушать',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12)),
                ),
              ],
            ),
          ),
          if (wide) ...[
            const SizedBox(width: 16),
            SizedBox(width: 170, child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('AFTER', style: TextStyle(color: _accent.withValues(alpha: .18), fontSize: 42, height: .9, fontWeight: FontWeight.w900, letterSpacing: -2.5)),
                Text('HOURS', style: TextStyle(color: _accent.withValues(alpha: .30), fontSize: 42, height: .9, fontWeight: FontWeight.w900, letterSpacing: -2.5)),
                const SizedBox(height: 10),
                Text('MUSIC ONE  /  XO EDITION', textAlign: TextAlign.right, style: TextStyle(color: _accent.withValues(alpha: .72), fontSize: 8, fontWeight: FontWeight.w900, letterSpacing: 1.3)),
              ],
            )),
          ],
        ],
      ),
    );
  }

  Widget _homePage() => LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1050;
        final tracks = _popular.take(wide ? 10 : 6).toList();
        final greeting = DateTime.now().hour < 12
            ? 'Доброе утро'
            : DateTime.now().hour < 18
                ? 'Добрый день'
                : 'Добрый вечер';

        Widget trackCard(MusicTrack track, {double width = 170}) => SizedBox(
              width: width,
              child: InkWell(
                onTap: () => _openAlbumFromTrack(track),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _openAlbumFromTrack(track),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: Stack(fit: StackFit.expand, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(15),
                          child: track.image.isNotEmpty
                              ? Image.network(track.image, fit: BoxFit.cover,
                    cacheWidth: 320,
                    cacheHeight: 320,
                                  errorBuilder: (context, error, stack) => _coverPlaceholder())
                              : _coverPlaceholder(),
                        ),
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: Material(
                            color: _accent,
                            shape: const CircleBorder(),
                            elevation: 5,
                            child: IconButton(
                              tooltip: _currentTrack?.id == track.id && _isPlaying
                                  ? 'Пауза'
                                  : 'Воспроизвести',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(width: 38, height: 38),
                              iconSize: 23,
                              color: Colors.black,
                              onPressed: () => _playOrToggleTrack(track),
                              icon: Icon(
                                _currentTrack?.id == track.id && _isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 5,
                          right: 5,
                          child: Material(
                            color: Colors.black.withValues(alpha: .62),
                            shape: const CircleBorder(),
                            child: IconButton(
                              tooltip: 'Действия с треком',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                              icon: const Icon(Icons.more_horiz_rounded, color: Colors.white, size: 19),
                              onPressed: () => _showTrackActions(track),
                            ),
                          ),
                        ),
                        ]),
                      ),
                    ),
                    const SizedBox(height: 11),
                    Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.15,
                        )),
                    const SizedBox(height: 3),
                    InkWell(
                      onTap: () => _openArtistFromTrack(track),
                      child: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: _accent,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.05,
                        )),
                    ),
                    const SizedBox(height: 2),
                    InkWell(
                      onTap: () => _openAlbumFromTrack(track),
                      child: Text(track.album.trim().isNotEmpty ? track.album : 'Открыть релиз',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          letterSpacing: 0.05,
                        )),
                    ),
                  ]),
                ),
              ),
            );

        Widget shelfTitle(
          String title, {
          String? trailing,
          VoidCallback? onTap,
          VoidCallback? onPlayAll,
          VoidCallback? onShuffle,
          VoidCallback? onRefresh,
        }) => Padding(
              padding: const EdgeInsets.only(bottom: 13),
              child: Row(children: [
                Flexible(child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -0.65),
                )),
                const SizedBox(width: 7),
                if (trailing != null)
                  Expanded(child: Text(trailing, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFF77736C), fontSize: 10))),
                if (onRefresh != null)
                  IconButton(
                    tooltip: 'Обновить подборку',
                    visualDensity: VisualDensity.compact,
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                  ),
                const Spacer(),
                if (onTap != null)
                  IconButton(
                    tooltip: 'Показать все',
                    visualDensity: VisualDensity.compact,
                    onPressed: onTap,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                  ),
              ]),
            );

        return ListView(
          padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 22, wide ? 34 : 18, 42),
          children: [
            // Cinematic editorial header: a full-bleed featured release,
            // paired with a personal listening rotation.
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('MUSIC ONE  /  THE SOUNDTRACK OF YOU',
                  style: TextStyle(color: _accent, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 2.0)),
                const SizedBox(height: 7),
                Text('Твоя музыка.\nТвои правила.',
                  style: TextStyle(fontSize: wide ? 34 : 27, height: 1.0, fontWeight: FontWeight.w900, letterSpacing: -1.3)),
              ])),
              if (_loading)
                SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: _accent))
              else
                IconButton(tooltip: 'Обновить каталог', onPressed: _loadPopular,
                  icon: const Icon(Icons.refresh_rounded, color: Color(0xFFAAA49A), size: 19)),
            ]),
            const SizedBox(height: 20),
            if (_popular.isNotEmpty)
              LayoutBuilder(builder: (context, heroConstraints) {
                final desktopHero = heroConstraints.maxWidth >= 850;
                final featured = _popular.first;
                Widget featureArtwork() => ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Stack(fit: StackFit.expand, children: [
                    if (featured.image.isNotEmpty)
                      Image.network(featured.image, fit: BoxFit.cover, cacheWidth: 900, cacheHeight: 700,
                        errorBuilder: (_, _, _) => _coverPlaceholder())
                    else
                      _coverPlaceholder(),
                    DecoratedBox(decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight,
                        colors: [const Color(0xFF09070C).withValues(alpha: .96), const Color(0xFF09070C).withValues(alpha: .72), Colors.transparent]),
                    )),
                    DecoratedBox(decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter,
                        colors: [const Color(0xFF09070C).withValues(alpha: .75), Colors.transparent]),
                    )),
                    Padding(padding: const EdgeInsets.all(22), child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(color: _accent, borderRadius: BorderRadius.circular(5)),
                          child: const Text('FEATURED TONIGHT', style: TextStyle(color: Color(0xFF100A10), fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.2))),
                        const Spacer(),
                        Text(featured.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: desktopHero ? 32 : 25, height: 1.0, fontWeight: FontWeight.w900, letterSpacing: -1.0)),
                        const SizedBox(height: 5),
                        Text(featured.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 13)),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: () => _playOrToggleTrack(featured),
                          icon: const Icon(Icons.play_arrow_rounded, size: 20),
                          label: const Text('Включить'),
                          style: FilledButton.styleFrom(backgroundColor: _accent, foregroundColor: const Color(0xFF100A10),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                        ),
                      ],
                    )),
                    Positioned(top: 18, right: 18, child: Text('M1', style: TextStyle(color: Colors.white.withValues(alpha: .45), fontSize: 13, fontWeight: FontWeight.w900, letterSpacing: 2))),
                  ]),
                );
                Widget rotationPanel() => Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(color: const Color(0xFF130E18), borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: _accent.withValues(alpha: .20))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text('ТВОЯ РОТАЦИЯ', style: TextStyle(color: _accent, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.6))),
                      const Icon(Icons.graphic_eq_rounded, size: 17),
                    ]),
                    const SizedBox(height: 5),
                    const Text('Продолжай слушать', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -.4)),
                    const SizedBox(height: 15),
                    if (_recentTracks.isEmpty)
                      const Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Text('Твои последние треки появятся здесь.', style: TextStyle(color: Colors.white54, fontSize: 12)))
                    else
                      for (final recent in _recentTracks.take(4))
                        Padding(padding: const EdgeInsets.only(bottom: 11), child: InkWell(
                          onTap: () => _playOrToggleTrack(recent),
                          borderRadius: BorderRadius.circular(10),
                          child: Row(children: [
                            ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 46, height: 46,
                              child: recent.image.isNotEmpty ? Image.network(recent.image, fit: BoxFit.cover, cacheWidth: 100, cacheHeight: 100,
                                errorBuilder: (_, _, _) => _coverPlaceholder()) : _coverPlaceholder())),
                            const SizedBox(width: 10),
                            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(recent.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                              const SizedBox(height: 3),
                              Text(recent.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 10)),
                            ])),
                            Icon(Icons.play_circle_fill_rounded, color: _accent, size: 23),
                          ]),
                        )),
                    const Spacer(),
                    SizedBox(width: double.infinity, child: OutlinedButton(
                      onPressed: () => setState(() => _selectedTab = 2),
                      style: OutlinedButton.styleFrom(foregroundColor: _accent, side: BorderSide(color: _accent.withValues(alpha: .4)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                      child: const Text('ОТКРЫТЬ МЕДИАТЕКУ', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: .7)),
                    )),
                  ]),
                );
                if (desktopHero) {
                  return SizedBox(height: 330, child: Row(children: [
                    Expanded(flex: 7, child: featureArtwork()),
                    const SizedBox(width: 16),
                    Expanded(flex: 4, child: rotationPanel()),
                  ]));
                }
                return Column(children: [
                  SizedBox(height: 300, child: featureArtwork()),
                  const SizedBox(height: 13),
                  rotationPanel(),
                ]);
              }),
            const SizedBox(height: 22),
            Material(
              color: const Color(0xFF130E18),
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: () => setState(() => _selectedTab = 1),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  child: Row(children: [
                    Icon(Icons.search_rounded, color: _accent, size: 20),
                    const SizedBox(width: 12),
                    const Expanded(child: Text('Найти трек, альбом или исполнителя', style: TextStyle(color: Color(0xFFAAA49A), fontSize: 12))),
                    Icon(Icons.arrow_outward_rounded, color: _accent, size: 17),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 24),
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('ОТКРОЙ СВОЁ ЗВУЧАНИЕ', style: TextStyle(color: _accent, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
                const SizedBox(height: 4),
                const Text('Выбери настроение', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.5)),
              ])),
              TextButton(onPressed: _showMoodGenrePicker, child: Text('НАСТРОИТЬ', style: TextStyle(color: _accent, fontSize: 10, fontWeight: FontWeight.w900))),
            ]),
            const SizedBox(height: 12),
            SizedBox(height: 48, child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final genre in <({String label, String query, IconData icon, Color color})>[
                  (label: 'Поп', query: 'pop', icon: Icons.graphic_eq_rounded, color: Color(0xFF9B7048)),
                  (label: 'Рок', query: 'rock', icon: Icons.bolt_rounded, color: Color(0xFF914C4C)),
                  (label: 'Электроника', query: 'electronic', icon: Icons.album_rounded, color: Color(0xFF526E9A)),
                  (label: 'Хип-хоп', query: 'hip hop', icon: Icons.mic_rounded, color: Color(0xFF80639A)),
                  (label: 'Джаз', query: 'jazz', icon: Icons.piano_rounded, color: Color(0xFF8A7948)),
                  (label: 'Чилл', query: 'chill', icon: Icons.nights_stay_rounded, color: Color(0xFF4F827D)),
                  (label: 'Эмбиент', query: 'ambient', icon: Icons.spa_rounded, color: Color(0xFF637C65)),
                  (label: 'Классика', query: 'classical', icon: Icons.music_note_rounded, color: Color(0xFF777777)),
                  (label: 'Метал', query: 'metal', icon: Icons.flash_on_rounded, color: Color(0xFF795B65)),
                  (label: 'Инди', query: 'indie', icon: Icons.explore_rounded, color: Color(0xFF657D91)),
                  (label: 'Альтернатива', query: 'alternative', icon: Icons.alt_route_rounded, color: Color(0xFF7D6650)),
                  (label: 'R&B', query: 'r&b', icon: Icons.favorite_rounded, color: Color(0xFF98647B)),
                  (label: 'Рэп', query: 'rap', icon: Icons.record_voice_over_rounded, color: Color(0xFF79669A)),
                ])
                  Padding(padding: const EdgeInsets.only(right: 8), child: OutlinedButton.icon(
                    onPressed: () => _openGenre(genre.query),
                    icon: Icon(genre.icon, size: 15),
                    label: Text(genre.label),
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.white70,
                      side: BorderSide(color: _accent.withValues(alpha: .22)),
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
                  )),
              ],
            )),
            const SizedBox(height: 24),
            if (_newReleases.isNotEmpty) ...[
              const SizedBox(height: 25),
              shelfTitle('Новинки для тебя', trailing: 'ЕЩЁ НЕ СЛУШАЛ',
                onPlayAll: () => _playCollection(_newReleases),
                onShuffle: () => _playCollection(_newReleases, shuffle: true)),
              SizedBox(height: 270, child: ListView.separated(
                scrollDirection: Axis.horizontal, itemCount: _newReleases.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(_newReleases[index], width: wide ? 186 : 166))),
            ],
            if (_preferredGenres.isEmpty && _preferredArtists.isEmpty) ...[
              const SizedBox(height: 24),
              Material(
                color: const Color(0xFF171512),
                borderRadius: BorderRadius.circular(5),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(children: [
                    Container(
                      width: 52,
              height: 52,
                      decoration: BoxDecoration(
                        color: _accent.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Icon(Icons.auto_awesome_rounded, color: _accent),
                    ),
                    const SizedBox(width: 13),
                    const Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Собери свою музыкальную волну',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                        SizedBox(height: 4),
                        Text('Выбери любимые жанры и исполнителей — главная станет персональнее.',
                          style: TextStyle(color: Color(0xFF9A958B), fontSize: 11, height: 1.35)),
                      ],
                    )),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Настроить музыкальные вкусы',
                      onPressed: () => setState(() => _selectedTab = 4),
                      icon: Icon(Icons.arrow_forward_rounded, color: _accent),
                    ),
                  ]),
                ),
              ),
            ],
            if (_recentTracks.isNotEmpty) ...[
              const SizedBox(height: 23),
              shelfTitle(
                'Недавно прослушано',
                trailing: '${_recentTracks.length} ТРЕКОВ',
                onPlayAll: () => _playCollection(_recentTracks),
                onShuffle: () => _playCollection(_recentTracks, shuffle: true),
              ),
              SizedBox(height: 270, child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _recentTracks.take(12).length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(_recentTracks[index], width: wide ? 160 : 144),
              )),
            ],
            if (_personalRecommendations.isNotEmpty) ...[
              const SizedBox(height: 25),
              shelfTitle(
                'Подобрано для тебя',
                trailing: 'ТВОИ МУЗЫКАЛЬНЫЕ ВКУСЫ',
                onPlayAll: () => _playCollection(_personalRecommendations),
                onShuffle: () => _playCollection(_personalRecommendations, shuffle: true),
              ),
              SizedBox(
                height: 270,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _personalRecommendations.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 13),
                  itemBuilder: (context, index) => trackCard(
                    _personalRecommendations[index],
                    width: wide ? 160 : 144,
                  ),
                ),
              ),
            ],
            if (_dailyMix.isNotEmpty) ...[
              const SizedBox(height: 25),
              shelfTitle('Микс на сегодня', trailing: 'ОБНОВЛЯЕТСЯ КАЖДЫЙ ДЕНЬ',
                onPlayAll: () => _playCollection(_dailyMix),
                onShuffle: () => _playCollection(_dailyMix, shuffle: true)),
              SizedBox(height: 270, child: ListView.separated(
                scrollDirection: Axis.horizontal, itemCount: _dailyMix.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(_dailyMix[index], width: wide ? 160 : 144))),
            ],
            if (_monthlyMix.isNotEmpty) ...[
              const SizedBox(height: 25),
              shelfTitle('Подборка месяца', trailing: 'ОБНОВЛЯЕТСЯ РАЗ В МЕСЯЦ',
                onPlayAll: () => _playCollection(_monthlyMix),
                onShuffle: () => _playCollection(_monthlyMix, shuffle: true)),
              SizedBox(height: 270, child: ListView.separated(
                scrollDirection: Axis.horizontal, itemCount: _monthlyMix.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(_monthlyMix[index], width: wide ? 160 : 144))),
            ],
            for (final entry in _genreDiscoveries.entries)
              if (entry.value.isNotEmpty) ...[
                const SizedBox(height: 25),
                shelfTitle('Больше из жанра «${_genreLabel(entry.key)}»',
                  trailing: 'НОВОЕ ДЛЯ ТЕБЯ',
                  onPlayAll: () => _playCollection(entry.value),
                  onShuffle: () => _playCollection(entry.value, shuffle: true)),
                SizedBox(height: 270, child: ListView.separated(
                  scrollDirection: Axis.horizontal, itemCount: entry.value.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 13),
                  itemBuilder: (context, index) => trackCard(entry.value[index], width: wide ? 160 : 144))),
              ],
            if (_showPopularShelf && _popular.isNotEmpty) ...[
              const SizedBox(height: 27),
              shelfTitle(
                'Популярное сейчас',
                trailing: 'JAMENDO',
                onTap: () => setState(() => _selectedTab = 1),
                onPlayAll: () => _playCollection(tracks),
                onShuffle: () => _playCollection(tracks, shuffle: true),
              ),
              SizedBox(height: 270, child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: tracks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(tracks[index], width: wide ? 160 : 144),
              )),
            ],
            if (_showFavoritesShelf && _favorites.isNotEmpty) ...[
              const SizedBox(height: 13),
              shelfTitle(
                'Твоя коллекция',
                trailing: '${_favorites.length} ТРЕКОВ',
                onTap: () => setState(() => _selectedTab = 2),
                onPlayAll: () => _playCollection(_favorites),
                onShuffle: () => _playCollection(_favorites, shuffle: true),
              ),
              SizedBox(height: 270, child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _favorites.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(_favorites[index], width: wide ? 160 : 144),
              )),
            ],
          ],
        );
      });

  Future<void> _showProfileImage(String url) async {
    if (url.trim().isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: const Color(0xFF151410),
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 760),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(padding: const EdgeInsets.fromLTRB(18, 12, 8, 8), child: Row(children: [
              const Expanded(child: Text('Просмотр изображения', style: TextStyle(fontWeight: FontWeight.w800))),
              IconButton(onPressed: () => Navigator.pop(dialogContext), icon: const Icon(Icons.close_rounded)),
            ])),
            Flexible(child: InteractiveViewer(child: Image.network(url, fit: BoxFit.contain,
              errorBuilder: (_, _, _) => _coverPlaceholder()))),
            const SizedBox(height: 14),
          ]),
        ),
      ),
    );
  }

  bool _isArtistCollaboration(MusicTrack track, MusicArtist artist) {
    final credit = track.artist.toLowerCase();
    final name = artist.name.toLowerCase();
    return credit.contains(' feat') || credit.contains(' ft.') || credit.contains(' featuring ') ||
        credit.contains(' & ') || credit.contains(' x ') || credit.contains(',') ||
        (name.isNotEmpty && credit.contains(name) && credit.trim() != name);
  }

  Widget _profileTabButton(String label, int index) => Expanded(
    child: InkWell(
      onTap: () => setState(() => _artistProfileTab = index),
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: _artistProfileTab == index ? _accent.withValues(alpha: .16) : Colors.white.withValues(alpha: .035),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _artistProfileTab == index ? _accent.withValues(alpha: .65) : Colors.white12)),
        child: Center(child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
          color: _artistProfileTab == index ? _accent : Colors.white70))),
      ),
    ),
  );

  Widget _artistPage(MusicArtist artist) {
    final followed = _preferredArtists.any((saved) => saved.id == artist.id);
    final tracks = _searchResults;
    final addedTracks = _favorites.where((track) => track.artistId == artist.id ||
      (track.artistId.isEmpty && track.artist.toLowerCase().contains(artist.name.toLowerCase()))).toList();
    final filteredTracks = tracks.where((track) {
      final collaboration = _isArtistCollaboration(track, artist);
      if (_artistTrackFilter == 'solo') return !collaboration;
      if (_artistTrackFilter == 'featured') return collaboration;
      return true;
    }).toList();
    final newAlbums = _artistAlbumResults.where((album) {
      final date = DateTime.tryParse(album.releaseDate);
      return date != null && DateTime.now().difference(date).inDays >= 0 &&
        DateTime.now().difference(date).inDays <= 7;
    }).take(2).toList();
    final visibleAlbums = _artistAlbumResults.take(_artistAlbumsVisibleLimit).toList();
    final visibleSimilarArtists = _similarArtistResults.take(_similarArtistsVisibleLimit).toList();
    final isWide = MediaQuery.sizeOf(context).width >= 1000;
    Widget releasePanel() => Container(
      width: isWide ? 290 : double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: _accent.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(18), border: Border.all(color: _accent.withValues(alpha: .35))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(Icons.fiber_new_rounded, color: _accent), const SizedBox(width: 8),
          const Expanded(child: Text('НОВЫЙ РЕЛИЗ', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: 1.1)))]),
        const SizedBox(height: 12),
        if (newAlbums.isEmpty)
          const Text('Новых релизов за последние 7 дней пока нет.',
            style: TextStyle(color: Colors.white60, fontSize: 12))
        else
          ...newAlbums.map((album) => InkWell(
            onTap: () => _openCatalogTracks(() => _service.getAlbumTracks(album.id), album.name, album: album),
            child: Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(9), child: SizedBox(width: 64, height: 64,
                child: album.image.isNotEmpty ? GestureDetector(
                  onTap: () => _showProfileImage(album.image),
                  child: Image.network(album.image, fit: BoxFit.cover,
                    cacheWidth: 160,
                    cacheHeight: 160,
                    errorBuilder: (_, _, _) => _coverPlaceholder()))
                  : _coverPlaceholder())),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(album.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(album.releaseDate, style: const TextStyle(color: Colors.white54, fontSize: 11)),
              ])),
            ])),
          )),
      ]),
    );
    Widget tracksSection() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Expanded(child: Text('ТРЕКИ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.2))),
        Text('${filteredTracks.length}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
      ]),
      const SizedBox(height: 10),
      Wrap(spacing: 7, children: [
        for (final option in [('all', 'Все'), ('solo', 'Сольные'), ('featured', 'С участием')])
          ChoiceChip(label: Text(option.$2), selected: _artistTrackFilter == option.$1,
            onSelected: (_) => setState(() => _artistTrackFilter = option.$1)),
      ]),
      const SizedBox(height: 10),
      if (_catalogLoading && tracks.isEmpty)
        const Center(child: Padding(padding: EdgeInsets.all(25), child: CircularProgressIndicator()))
      else if (_catalogError != null && tracks.isEmpty)
        _messageState('Не удалось загрузить треки', _catalogError!)
      else if (filteredTracks.isEmpty)
        _messageState('Нет композиций в этом фильтре', 'Попробуй выбрать другой вариант.')
      else
        _trackContent(filteredTracks, showCatalogHeader: false),
    ]);
    Widget albumsSection() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('АЛЬБОМЫ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
      const SizedBox(height: 10),
      if (_artistAlbumsLoading)
        const Center(child: Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator()))
      else if (_artistAlbumsError != null)
        _messageState('Не удалось загрузить альбомы', _artistAlbumsError!)
      else if (_artistAlbumResults.isEmpty)
        _messageState('Альбомы не найдены', 'В каталоге пока нет альбомов этого исполнителя.')
      else ...[
        ...visibleAlbums.map((album) => Card(color: const Color(0xFF171512), child: ListTile(
          leading: GestureDetector(
            onTap: album.image.isEmpty ? null : () => _showProfileImage(album.image),
            child: ClipRRect(borderRadius: BorderRadius.circular(9), child: SizedBox(width: 54, height: 54,
              child: album.image.isNotEmpty ? Image.network(album.image, fit: BoxFit.cover,
                    cacheWidth: 144,
                    cacheHeight: 144,
                errorBuilder: (_, _, _) => _coverPlaceholder()) : _coverPlaceholder())),
          ),
          title: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(album.releaseDate.isEmpty ? album.artist : '${album.artist} · ${album.releaseDate}',
            maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Воспроизвести альбом по порядку',
              onPressed: () => _playAlbum(album),
              icon: Icon(Icons.play_circle_fill_rounded, color: _accent, size: 29),
            ),
            Icon(Icons.chevron_right_rounded, color: _accent),
          ]),
          onTap: () => _openCatalogTracks(() => _service.getAlbumTracks(album.id), album.name, album: album),
        ))),
        if (_artistAlbumResults.length > visibleAlbums.length)
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: () => setState(() => _artistAlbumsVisibleLimit = (_artistAlbumsVisibleLimit + 6).clamp(0, _artistAlbumResults.length).toInt()),
            icon: const Icon(Icons.expand_more_rounded),
            label: Text('Показать ещё альбомы (${_artistAlbumResults.length - visibleAlbums.length})'),
          )),
      ],
    ]);
    Widget clipsSection() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('КЛИПЫ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
      const SizedBox(height: 12),
      _messageState('Видеоклипы пока не индексируются', 'Jamendo предоставляет аудиокаталог, но не отдаёт проверенный список официальных клипов.'),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: () => launchUrl(Uri.parse('https://www.youtube.com/results?search_query=${Uri.encodeComponent(artist.name)}+official+channel&sp=EgIQAg%253D%253D'), mode: LaunchMode.externalApplication),
        icon: const Icon(Icons.ondemand_video_rounded), label: const Text('Найти клипы на YouTube')),
    ]);
    Widget addedSection() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('ДОБАВЛЕННОЕ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
      const SizedBox(height: 10),
      if (addedTracks.isEmpty)
        _messageState('Пока ничего не добавлено', 'Треки этого исполнителя, добавленные в избранное, появятся здесь.')
      else
        _trackContent(addedTracks, showCatalogHeader: false),
    ]);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(
          onPressed: _closeArtistPage, icon: const Icon(Icons.arrow_back_rounded), label: const Text('Назад к поиску'))),
        const SizedBox(height: 8),
        Container(
          width: double.infinity, padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [_accent.withValues(alpha: .34), const Color(0xFF171512), const Color(0xFF171512)]),
            border: Border.all(color: _accent.withValues(alpha: .3))),
          child: Column(children: [
            GestureDetector(
              onTap: artist.image.isEmpty ? null : () => _showProfileImage(artist.image),
              child: Stack(alignment: Alignment.bottomRight, children: [
                ClipRRect(borderRadius: BorderRadius.circular(100), child: SizedBox(width: 154, height: 154,
                  child: artist.image.isNotEmpty ? Image.network(artist.image, fit: BoxFit.cover,
                    cacheWidth: 320,
                    cacheHeight: 320,
                    errorBuilder: (_, _, _) => _coverPlaceholder()) : _coverPlaceholder())),
                if (artist.image.isNotEmpty) CircleAvatar(radius: 17, backgroundColor: _accent,
                  child: const Icon(Icons.zoom_in_rounded, color: Colors.black, size: 19)),
              ]),
            ),
            const SizedBox(height: 17),
            Text('СТРАНИЦА ИСПОЛНИТЕЛЯ', style: TextStyle(color: _accent, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.7)),
            const SizedBox(height: 7),
            Text(artist.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w900)),
            const SizedBox(height: 5),
            const Text('Музыкальный каталог · Jamendo', style: TextStyle(color: Colors.white54, fontSize: 12)),
            if (artist.website.trim().isNotEmpty || artist.shareUrl.trim().isNotEmpty || artist.shortUrl.trim().isNotEmpty) ...[
              const SizedBox(height: 13),
              Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                if (artist.website.trim().isNotEmpty) _artistExternalLink('Официальный сайт', artist.website),
                if (artist.shareUrl.trim().isNotEmpty) _artistExternalLink('Страница Jamendo', artist.shareUrl),
                if (artist.shortUrl.trim().isNotEmpty) _artistExternalLink('Профиль артиста', artist.shortUrl),
              ]),
            ],
            const SizedBox(height: 17),
            Wrap(alignment: WrapAlignment.center, spacing: 9, runSpacing: 8, children: [
              FilledButton.icon(onPressed: tracks.isEmpty ? null : () => _playCollection(tracks),
                icon: const Icon(Icons.play_arrow_rounded), label: const Text('Слушать все')),
              OutlinedButton.icon(onPressed: tracks.isEmpty ? null : () => _playCollection(tracks, shuffle: true),
                icon: const Icon(Icons.shuffle_rounded), label: const Text('Перемешать')),
              OutlinedButton.icon(onPressed: () => _togglePreferredArtist(artist),
                icon: Icon(followed ? Icons.star_rounded : Icons.star_border_rounded),
                label: Text(followed ? 'В любимых' : 'Следить')),
            ]),
          ]),
        ),
        const SizedBox(height: 20),
        Row(children: [
          _profileTabButton('Треки', 0), const SizedBox(width: 8),
          _profileTabButton('Клипы', 1), const SizedBox(width: 8),
          _profileTabButton('Добавленное', 2),
        ]),
        const SizedBox(height: 16),
        if (_artistProfileTab == 0)
          LayoutBuilder(builder: (context, constraints) {
            if (constraints.maxWidth >= 760) {
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(children: [tracksSection(), const SizedBox(height: 22), albumsSection()])),
                const SizedBox(width: 18),
                releasePanel(),
              ]);
            }
            return Column(children: [releasePanel(), const SizedBox(height: 18), tracksSection(), const SizedBox(height: 22), albumsSection()]);
          })
        else if (_artistProfileTab == 1) clipsSection()
        else addedSection(),
        const SizedBox(height: 24),
        const Text('ПОХОЖИЕ ИСПОЛНИТЕЛИ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
        const SizedBox(height: 10),
        if (_similarArtistsLoading)
          const Center(child: CircularProgressIndicator())
        else if (_similarArtistResults.isEmpty)
          _messageState('Похожие исполнители не найдены', 'Каталог пока не вернул совпадения по жанровым тегам.')
        else ...[
          Wrap(spacing: 12, runSpacing: 12, children: visibleSimilarArtists.map((similar) => SizedBox(width: 150,
            child: InkWell(
              onTap: () => _openCatalogTracks(() => _service.getArtistTracks(similar.id, artistName: similar.name), similar.name, artist: similar),
              borderRadius: BorderRadius.circular(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ClipRRect(borderRadius: BorderRadius.circular(14), child: SizedBox(width: 150, height: 150,
                  child: similar.image.isNotEmpty ? Image.network(similar.image, fit: BoxFit.cover,
                    cacheWidth: 320,
                    cacheHeight: 320,
                    errorBuilder: (_, _, _) => _coverPlaceholder()) : _coverPlaceholder())),
                const SizedBox(height: 6),
                Text(similar.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
              ]),
            ))).toList()),
          if (_similarArtistResults.length > visibleSimilarArtists.length)
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: () => setState(() => _similarArtistsVisibleLimit = (_similarArtistsVisibleLimit + 4).clamp(0, _similarArtistResults.length).toInt()),
              icon: const Icon(Icons.expand_more_rounded),
              label: Text('Показать ещё (${_similarArtistResults.length - visibleSimilarArtists.length})'),
            )),
        ],
      ],
    );
  }

  Widget _artistExternalLink(String label, String url) => OutlinedButton.icon(
    onPressed: () async {
      final uri = Uri.tryParse(url.trim());
      if (uri == null || !uri.hasScheme || !['http', 'https'].contains(uri.scheme)) {
        await Clipboard.setData(ClipboardData(text: url));
        if (mounted) _showMessage('Ссылка скопирована: $label');
        return;
      }
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) _showMessage('Не удалось открыть ссылку. Она скопирована.');
      if (!opened) await Clipboard.setData(ClipboardData(text: url));
    },
    icon: const Icon(Icons.open_in_new_rounded, size: 15),
    label: Text(label),
  );

  Widget _albumPage(MusicAlbum album) {
    final tracks = _searchResults;
    final date = album.releaseDate.trim();
    final artist = album.artist.trim();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(
          onPressed: _closeArtistPage,
          icon: const Icon(Icons.arrow_back_rounded), label: const Text('Назад к каталогу'))),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [_accent.withValues(alpha: .28), const Color(0xFF171512)]),
            border: Border.all(color: _accent.withValues(alpha: .24))),
          child: Column(children: [
            GestureDetector(
              onTap: album.image.isEmpty ? null : () => _showProfileImage(album.image),
              child: ClipRRect(borderRadius: BorderRadius.circular(17), child: SizedBox(
                width: 190, height: 190,
                child: album.image.isNotEmpty
                  ? Image.network(album.image, fit: BoxFit.cover,
                    cacheWidth: 384,
                    cacheHeight: 384,
                      errorBuilder: (_, _, _) => _coverPlaceholder())
                  : _coverPlaceholder())),
            ),
            const SizedBox(height: 17),
            Text(album.id.isEmpty ? 'СИНГЛ / ОТДЕЛЬНЫЙ РЕЛИЗ' : 'АЛЬБОМ',
              style: TextStyle(color: _accent, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.6)),
            const SizedBox(height: 8),
            Text(album.name, textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
            if (artist.isNotEmpty) ...[
              const SizedBox(height: 7),
              InkWell(
                onTap: () {
                  final matching = tracks.isNotEmpty ? tracks.first : null;
                  if (matching != null) {
                    _openArtistFromTrack(matching);
                  } else if (album.artistId.isNotEmpty) {
                    final artistInfo = MusicArtist(
                      id: album.artistId,
                      name: artist,
                      image: '',
                    );
                    unawaited(_openCatalogTracks(
                      () => _service.getArtistTracks(album.artistId, artistName: artist),
                      artist,
                      artist: artistInfo,
                    ));
                  }
                },
                child: Text(artist, style: TextStyle(color: _accent, decoration: TextDecoration.underline, fontWeight: FontWeight.w600)),
              ),
            ],
            const SizedBox(height: 8),
            Text(date.isNotEmpty ? 'Дата релиза: $date' : 'Дата релиза не указана в каталоге',
              style: const TextStyle(color: Colors.white60, fontSize: 12)),
            const SizedBox(height: 15),
            Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
              FilledButton.icon(onPressed: tracks.isEmpty ? null : () => _playCollection(tracks),
                icon: const Icon(Icons.play_arrow_rounded), label: const Text('Слушать')),
              OutlinedButton.icon(onPressed: tracks.isEmpty ? null : () => _playCollection(tracks, shuffle: true),
                icon: const Icon(Icons.shuffle_rounded), label: const Text('Перемешать')),
            ]),
          ]),
        ),
        const SizedBox(height: 22),
        Text('ТРЕКИ РЕЛИЗА · ${tracks.length}',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
        const SizedBox(height: 10),
        if (_catalogLoading && tracks.isEmpty)
          const Center(child: Padding(padding: EdgeInsets.all(25), child: CircularProgressIndicator()))
        else if (_catalogError != null && tracks.isEmpty)
          _messageState('Не удалось загрузить релиз', _catalogError!)
        else if (tracks.isEmpty)
          _messageState('Треков пока нет', 'Каталог не вернул композиции этого релиза.')
        else
          _trackContent(tracks, showCatalogHeader: false),
        if (album.shareUrl.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          _artistExternalLink('Открыть страницу релиза', album.shareUrl),
        ],
      ],
    );
  }

  Widget _searchPage() => _catalogDetailArtist != null
      ? _artistPage(_catalogDetailArtist!)
      : _catalogDetailAlbum != null
          ? _albumPage(_catalogDetailAlbum!)
          : ListView(
        padding: const EdgeInsets.fromLTRB(20, 5, 20, 25),
        children: [
          const Text('Поиск', style: TextStyle(fontSize: 27, fontWeight: FontWeight.w800, letterSpacing: -.7)),
          const SizedBox(height: 4),
          const Text('Открой для себя что-то новое', style: TextStyle(color: Colors.white38, fontSize: 12, letterSpacing: .15)),
          const SizedBox(height: 16),
          TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onChanged: (value) {
              _catalogSearchDebounce?.cancel();

              // Invalidate every previous search immediately, regardless of
              // the selected catalogue type (tracks, artists, or albums).
              final requestId = ++_catalogRequestId;
              _searchRequestId++;
              final hasEnoughText = value.trim().length >= 2;
              setState(() {
                _searching = _catalogMode == 0 && hasEnoughText;
                _catalogLoading = _catalogMode != 0 && hasEnoughText;
                _searchError = null;
                _catalogError = null;
                _searchResults = [];
                _artistResults = [];
                _albumResults = [];
              });
              if (!hasEnoughText) return;

              _catalogSearchDebounce = Timer(const Duration(milliseconds: 450), () {
                if (mounted && requestId == _catalogRequestId) {
                  _runCatalogSearch(value);
                }
              });
            },
            onSubmitted: (value) {
              _catalogSearchDebounce?.cancel();
              _runCatalogSearch(value);
            },
            decoration: InputDecoration(
              hintText: 'Трек, исполнитель, альбом',
              hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
              prefixIcon: Icon(Icons.search_rounded, color: _accent.withValues(alpha: .8), size: 20),
              suffixIcon: IconButton(
                tooltip: 'Найти',
                onPressed: () {
                  _catalogSearchDebounce?.cancel();
                  _runCatalogSearch(_searchController.text);
                },
                icon: Icon(Icons.arrow_forward_rounded, color: _accent, size: 19),
              ),
              filled: true,
              fillColor: const Color(0xFF171512),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: Colors.white.withValues(alpha: .055)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: _accent.withValues(alpha: .45)),
              ),
            ),
          ),
          if (_searchHistory.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(children: [
              const Expanded(child: Text('НЕДАВНИЕ ЗАПРОСЫ', style: TextStyle(
                color: Colors.white54, fontSize: 10, letterSpacing: 1.2,
                fontWeight: FontWeight.w800))),
              TextButton(
                onPressed: _clearSearchHistory,
                child: const Text('Очистить', style: TextStyle(fontSize: 11)),
              ),
            ]),
            Wrap(
              spacing: 7,
              runSpacing: 5,
              children: _searchHistory.map((query) => ActionChip(
                avatar: const Icon(Icons.history_rounded, size: 14),
                label: Text(query, maxLines: 1, overflow: TextOverflow.ellipsis),
                onPressed: () {
                  _searchController.text = query;
                  _runCatalogSearch(query);
                },
                backgroundColor: const Color(0xFF211F1B),
                side: const BorderSide(color: Colors.white12),
              )).toList(),
            ),
          ],
          const SizedBox(height: 14),
          Row(children: [
            for (final option in <(int, String)>[(0, 'Треки'), (1, 'Исполнители'), (2, 'Альбомы')])
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: option.$1 == 2 ? 0 : 7),
                  child: ChoiceChip(
                    showCheckmark: false,
                    label: Center(child: Text(option.$2, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800))),
                    selected: _catalogMode == option.$1,
                    onSelected: (_) {
                      setState(() {
                        _catalogMode = option.$1;
                        _catalogLoading = false;
                        _searching = false;
                        _searchError = null;
                      });
                      if (_searchController.text.trim().isNotEmpty) {
                        _runCatalogSearch(_searchController.text);
                      }
                    },
                    labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 9),
                    backgroundColor: const Color(0xFF171512),
                    selectedColor: _accent.withValues(alpha: .16),
                    side: BorderSide(
                      color: _catalogMode == option.$1
                          ? _accent.withValues(alpha: .45)
                          : Colors.white.withValues(alpha: .06),
                    ),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                  ),
                ),
              ),
          ]),
          if (_catalogMode == 0 && _searchResults.isNotEmpty) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    'РЕЗУЛЬТАТЫ · ${_visibleCatalogResults.length} ИЗ ${_searchResults.length}',
                    style: const TextStyle(color: Colors.white54, fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w800),
                  ),
                ),
                DropdownButton<String>(
                  value: _catalogSortMode,
                  underline: const SizedBox.shrink(),
                  dropdownColor: const Color(0xFF211F1B),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                  items: const [
                    DropdownMenuItem(value: 'relevance', child: Text('По релевантности')),
                    DropdownMenuItem(value: 'title', child: Text('По названию')),
                    DropdownMenuItem(value: 'artist', child: Text('По исполнителю')),
                    DropdownMenuItem(value: 'duration', child: Text('Сначала короче')),
                    DropdownMenuItem(value: 'duration_desc', child: Text('Сначала длиннее')),
                  ],
                  onChanged: (value) { if (value != null) setState(() => _catalogSortMode = value); },
                ),
              ],
            ),
            Wrap(spacing: 8, runSpacing: 4, children: [
              FilterChip(
                label: const Text('Только доступные'),
                selected: _catalogPlayableOnly,
                onSelected: (value) => setState(() => _catalogPlayableOnly = value),
              ),
              FilterChip(
                label: const Text('Можно скачать'),
                selected: _catalogDownloadableOnly,
                onSelected: (value) => setState(() => _catalogDownloadableOnly = value),
              ),
            ]),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 12),
          if ((_catalogMode == 0 && _searching) || (_catalogMode != 0 && _catalogLoading))
            const Center(child: Padding(padding: EdgeInsets.all(25), child: CircularProgressIndicator()))
          else if (_searchError != null || _catalogError != null)
            _messageState('Не удалось выполнить поиск', _searchError ?? _catalogError!)
          else if (_searchController.text.isEmpty)
            _messageState('Найди свою музыку', 'Введи запрос и выбери: треки, исполнители или альбомы.')
          else if (_searchController.text.trim().length < 2)
            _messageState('Продолжи ввод', 'Для поиска введи хотя бы 2 символа.')
          else if (_catalogMode == 0 && _visibleCatalogResults.isEmpty)
            _messageState('Ничего не найдено', 'Попробуй другой запрос.')
          else if (_catalogMode == 0)
            _trackContent(_visibleCatalogResults)
          else if (_catalogMode == 1 && _searchController.text.trim().length < 2)
            _messageState('Продолжи ввод', 'Для поиска исполнителя введи хотя бы 2 символа.')
          else if (_catalogMode == 1 && _artistResults.isEmpty)
            _messageState('Исполнители не найдены', 'Попробуй изменить запрос.')
          else if (_catalogMode == 1)
            ..._artistResults.map((artist) => Card(
              color: const Color(0xFF171512),
              child: ListTile(
                leading: _artistAvatar(artist.image, size: 42),
                title: Text(artist.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: const Text('Исполнитель · Jamendo'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: _preferredArtists.any((saved) => saved.id == artist.id)
                          ? 'Убрать из любимых исполнителей'
                          : 'Добавить в любимые исполнители',
                      onPressed: () => _togglePreferredArtist(artist),
                      icon: Icon(
                        _preferredArtists.any((saved) => saved.id == artist.id)
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        color: _preferredArtists.any((saved) => saved.id == artist.id)
                            ? _accent
                            : Colors.white54,
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: _accent),
                  ],
                ),
                onTap: () => _openCatalogTracks(
                  () => _service.getArtistTracks(artist.id, artistName: artist.name),
                  artist.name,
                  artist: artist,
                ),
              ),
            ))
          else if (_albumResults.isEmpty)
            _messageState('Альбомы не найдены', 'Попробуй изменить запрос.')
          else
            ..._albumResults.map((album) => Card(
              color: const Color(0xFF171512),
              child: ListTile(
                leading: ClipRRect(borderRadius: BorderRadius.circular(7),
                  child: SizedBox(width: 52, height: 52, child: album.image.isNotEmpty
                    ? Image.network(album.image, fit: BoxFit.cover,
                    cacheWidth: 144,
                    cacheHeight: 144, errorBuilder: (_, _, _) => _coverPlaceholder())
                    : _coverPlaceholder())),
                title: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(album.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Воспроизвести альбом по порядку',
                      onPressed: () => _playAlbum(album),
                      icon: Icon(Icons.play_circle_fill_rounded, color: _accent, size: 29),
                    ),
                    Icon(Icons.chevron_right_rounded, color: _accent),
                  ],
                ),
                onTap: () => _openCatalogTracks(
                  () => _service.getAlbumTracks(album.id),
                  album.name,
                  album: album,
                ),
              ),
            )),
        ],
      );

  Future<void> _exportPlaylistM3u(String name) async {
    final tracks = _playlists[name];
    if (tracks == null) return;
    final content = buildM3uPlaylist(tracks);
    if (content == '#EXTM3U') {
      _showMessage('В плейлисте нет треков с доступной ссылкой на аудио.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: content));
    if (mounted) {
      _showMessage('M3U-плейлист «$name» скопирован. В нём сохранены ссылки на потоковое аудио.');
    }
  }

  Future<void> _exportPlaylistM3uFile(String name) async {
    final tracks = _playlists[name];
    if (tracks == null) return;
    final content = buildM3uPlaylist(tracks);
    if (content == '#EXTM3U') {
      _showMessage('В плейлисте нет треков с доступной ссылкой на аудио.');
      return;
    }
    try {
      final safeName = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final path = await FilePicker.saveFile(
        dialogTitle: 'Сохранить M3U-плейлист',
        fileName: '$safeName.m3u',
        bytes: Uint8List.fromList(utf8.encode(content)),
      );
      if (path != null && mounted) _showMessage('M3U-файл «$name» сохранён.');
    } catch (error) {
      if (mounted) _showMessage('Не удалось сохранить M3U-файл: $error');
    }
  }

  Future<void> _importM3uPlaylist() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['m3u', 'm3u8'],
      );
      if (picked.isEmpty) return;
      final file = picked.single;
      final raw = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      final imported = parseM3uPlaylist(raw);
      if (imported.isEmpty) {
        _showMessage('В M3U-файле не найдено доступных интернет-ссылок на аудио.');
        return;
      }

      var baseName = file.name.replaceFirst(RegExp(r'\.m3u8?$', caseSensitive: false), '').trim();
      if (baseName.isEmpty) baseName = 'Импортированный плейлист';
      if (baseName.length > 32) baseName = baseName.substring(0, 32).trimRight();
      var finalName = baseName;
      var suffix = 2;
      while (_playlists.keys.any((item) => item.toLowerCase() == finalName.toLowerCase())) {
        final ending = ' ($suffix)';
        finalName = '${baseName.substring(0, baseName.length.clamp(1, 40 - ending.length).toInt())}$ending';
        suffix++;
      }
      if (!mounted) return;
      setState(() {
        _playlists[finalName] = imported;
        _activePlaylistName = finalName;
        _selectedTab = 2;
      });
      await _savePlaylists();
      if (mounted) _showMessage('Импортировано: «$finalName», ${imported.length} интернет-треков.');
    } catch (error) {
      if (mounted) _showMessage('Не удалось импортировать M3U: $error');
    }
  }

  Future<void> _removeUnavailablePlaylistTracks(String name) async {
    final tracks = _playlists[name];
    if (tracks == null) return;
    final playableTracks = removeUnplayableMusicTracks(tracks);
    final removedCount = tracks.length - playableTracks.length;
    if (removedCount == 0) {
      _showMessage('В плейлисте нет треков без аудио-ссылки.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Удалить недоступные треки?'),
        content: Text('Будет удалено треков без ссылки на аудио: $removedCount.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Удалить')),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_playlists.containsKey(name)) return;
    final oldTracks = _playlists[name]!;
    final queueMirrorsPlaylist = _queue.length == oldTracks.length &&
        oldTracks.every((item) => _queue.any((queued) => queued.id == item.id));
    final currentId = _currentTrack?.id;
    setState(() {
      _playlists[name] = playableTracks;
      if (queueMirrorsPlaylist) {
        _queue = List<MusicTrack>.from(playableTracks);
        _queueIndex = currentId == null
            ? -1
            : _queue.indexWhere((item) => item.id == currentId);
      }
      _selectedPlaylistTrackIds.removeWhere(
        (id) => !playableTracks.any((track) => track.id == id),
      );
    });
    await _savePlaylists();
    if (queueMirrorsPlaylist) _schedulePlaybackSessionSave();
    if (mounted) _showMessage('Удалено недоступных треков: $removedCount.');
  }

  Future<void> _removeDuplicatePlaylistTracks(String name) async {
    final tracks = _playlists[name];
    if (tracks == null) return;
    final uniqueTracks = removeDuplicateMusicTracks(tracks);
    final removedCount = tracks.length - uniqueTracks.length;
    if (removedCount == 0) {
      _showMessage('Повторов в этом плейлисте не найдено.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Удалить повторяющиеся треки?'),
        content: Text('Будет удалено повторов: $removedCount. Первое вхождение каждого трека останется на месте.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Удалить повторы')),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_playlists.containsKey(name)) return;
    final oldTracks = _playlists[name]!;
    final queueMirrorsPlaylist = _queue.length == oldTracks.length &&
        oldTracks.every((item) => _queue.any((queued) => queued.id == item.id));
    final currentId = _currentTrack?.id;
    setState(() {
      _playlists[name] = uniqueTracks;
      if (queueMirrorsPlaylist) {
        _queue = List<MusicTrack>.from(uniqueTracks);
        _queueIndex = currentId == null
            ? -1
            : _queue.indexWhere((item) => item.id == currentId);
      }
      _selectedPlaylistTrackIds.removeWhere(
        (id) => !uniqueTracks.any((track) => track.id == id),
      );
    });
    await _savePlaylists();
    if (queueMirrorsPlaylist) _schedulePlaybackSessionSave();
    if (mounted) _showMessage('Удалено повторов: $removedCount.');
  }

  Widget _libraryControls(List<MusicTrack> tracks) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _librarySearchController,
            onChanged: (value) => setState(() => _librarySearchQuery = value),
            decoration: InputDecoration(
              hintText: 'Поиск: название, исполнитель, альбом…',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _librarySearchQuery.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Очистить поиск',
                      onPressed: () {
                        _librarySearchController.clear();
                        setState(() => _librarySearchQuery = '');
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
              filled: true,
              fillColor: const Color(0xFF171512),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(13),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              const Icon(Icons.sort_rounded, size: 17, color: Colors.white54),
              const SizedBox(width: 7),
              const Text(
                'Сортировка',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const Spacer(),
              DropdownButton<String>(
                value: _librarySortMode,
                underline: const SizedBox.shrink(),
                isDense: true,
                items: const [
                  DropdownMenuItem(value: 'custom', child: Text('Порядок')),
                  DropdownMenuItem(value: 'title', child: Text('Название')),
                  DropdownMenuItem(value: 'artist', child: Text('Исполнитель')),
                   DropdownMenuItem(value: 'genre', child: Text('Жанр')),
                  DropdownMenuItem(value: 'album', child: Text('Альбом')),
                  DropdownMenuItem(value: 'durationAsc', child: Text('Короткие сначала')),
                  DropdownMenuItem(value: 'duration', child: Text('Длительность ↓')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _librarySortMode = value);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 7,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                label: const Text('Все жанры'),
                selected: _libraryGenreFilter == 'all',
                onSelected: (_) => setState(() => _libraryGenreFilter = 'all'),
                visualDensity: VisualDensity.compact,
              ),
              for (final genre in (tracks.expand((track) => track.genres).toSet().toList()..sort()).take(24))
                FilterChip(
                  label: Text(_genreLabel(genre)),
                  selected: _libraryGenreFilter.toLowerCase() == genre.toLowerCase(),
                  onSelected: (_) => setState(() => _libraryGenreFilter = genre),
                  visualDensity: VisualDensity.compact,
                ),
              FilterChip(
                label: const Text('Доступные для воспроизведения'),
                selected: _libraryPlayableOnly,
                onSelected: (value) => setState(() => _libraryPlayableOnly = value),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${filterAndSortLibraryTracks(
                tracks: tracks,
                query: _librarySearchQuery,
                 sortMode: _librarySortMode,
                 durationFilter: _libraryDurationFilter,
                 playableOnly: _libraryPlayableOnly,
                 genreFilter: _libraryGenreFilter,
               ).length} из ${tracks.length} треков',
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ),
        ],
      );

  Widget _libraryPage() {
    final visiblePlaylists = filterAndSortPlaylists(
      playlists: _playlists,
      query: _playlistSearchQuery,
      sortMode: _playlistSortMode,
    );
    final activeName = _activePlaylistName;
    final smartMixes = buildSmartMixes(
      favorites: _favorites,
      recent: _recentTracks,
      playlists: _playlists.values.expand((tracks) => tracks),
      recommendations: _personalRecommendations,
    );
    final matchingSmartMixes = activeName != null && activeName.startsWith('__smart_')
        ? smartMixes.where((mix) => activeName == '__smart_${mix.id}__').toList()
        : <SmartMix>[];
    final activeSmartMix = matchingSmartMixes.isEmpty ? null : matchingSmartMixes.first;
    final activeTracks = activeSmartMix?.tracks ??
        (activeName == '__downloads__' ? _offlineTracks.map((item) => item.track).toList() :
        activeName == '__favorites__' ? _favorites : activeName == '__recent__'
            ? _recentTracks : activeName == '__blacklist__' ? _blacklistedTracks : (activeName == null ? null : _playlists[activeName]));
    final visibleActiveTracks = activeTracks == null
        ? <MusicTrack>[]
        : filterAndSortLibraryTracks(
            tracks: activeTracks,
            query: _librarySearchQuery,
            sortMode: _librarySortMode,
            durationFilter: _libraryDurationFilter,
            playableOnly: _libraryPlayableOnly,
             genreFilter: _libraryGenreFilter,
          );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 5, 20, 25),
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(17, 15, 12, 15),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [const Color(0xFF20251D), const Color(0xFF151713).withValues(alpha: .92)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _accent.withValues(alpha: .16)),
            boxShadow: [
              BoxShadow(color: _accent.withValues(alpha: .045), blurRadius: 22, spreadRadius: 1),
            ],
          ),
          child: Row(children: [
            Container(
              width: 43,
              height: 43,
              decoration: BoxDecoration(
                color: _accent.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                activeName == '__favorites__' ? Icons.favorite_rounded :
                activeName == '__downloads__' ? Icons.download_done_rounded :
                activeName == '__recent__' ? Icons.history_rounded :
                activeName == '__blacklist__' ? Icons.block_rounded :
                Icons.library_music_rounded,
                color: _accent,
                size: 22,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(child: Text(
              activeName == '__downloads__' ? 'Офлайн-загрузки' :
              activeName == '__favorites__' ? 'Избранное' :
              activeName == '__recent__' ? 'Недавно прослушано' :
              activeName == '__blacklist__' ? 'Чёрный список' :
              activeSmartMix?.title ?? (activeName ?? 'Моя медиатека'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 25, height: 1.08, fontWeight: FontWeight.w900, letterSpacing: -.55),
            )),
            if (activeName == null) ...[
              IconButton(tooltip: 'Импортировать плейлист', onPressed: _importPlaylist, icon: const Icon(Icons.file_download_outlined, color: Colors.white70)),
              IconButton(tooltip: 'Импортировать M3U / M3U8', onPressed: _importM3uPlaylist, icon: const Icon(Icons.playlist_add_check_rounded, color: Colors.white70)),

            ]
            else IconButton(
              tooltip: 'Все плейлисты',
              onPressed: () => setState(() {
                _activePlaylistName = null;
                _playlistSelectionMode = false;
                _selectedPlaylistTrackIds.clear();
              }),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
          ]),
        ),
        const SizedBox(height: 7),
        Text(
          activeName == null
              ? 'Твоя музыка и собственные подборки.'
              : activeSmartMix != null ? activeSmartMix.description :
          activeName == '__downloads__' || activeName == '__favorites__' || activeName == '__recent__' || activeName == '__blacklist__'
              ? '${activeTracks?.length ?? 0} треков'
              : summarizePlaylist(activeTracks ?? const <MusicTrack>[]),
          style: const TextStyle(color: Colors.white54),
        ),
        const SizedBox(height: 18),
        if (activeName == '__downloads__' || activeName == '__favorites__' || activeName == '__recent__' || activeName == '__blacklist__' || activeName?.startsWith('__smart_') == true) ...[
          Row(children: [
            Expanded(child: FilledButton.icon(
              onPressed: visibleActiveTracks.isEmpty ? null : () => _playCollection(visibleActiveTracks),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Слушать всё'),
            )),
            IconButton(
              tooltip: 'Перемешать',
              onPressed: visibleActiveTracks.isEmpty
                  ? null
                  : () => _playCollection(visibleActiveTracks, shuffle: true),
              icon: const Icon(Icons.shuffle_rounded, color: Colors.white70),
            ),
            if (activeName == '__recent__' || activeName == '__favorites__' ||
                activeName == '__downloads__' || activeName == '__blacklist__')
              IconButton(
                tooltip: 'Удалить весь список',
                onPressed: visibleActiveTracks.isEmpty ? null : () => _confirmClearCurrentLibraryList(activeName!),
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
              ),
          ]),
          const SizedBox(height: 12),
          if (activeTracks == null || activeTracks.isEmpty)
            _messageState(
              activeSmartMix?.title ?? (activeName == '__downloads__' ? 'Офлайн-библиотека пуста' : activeName == '__recent__' ? 'История пока пуста' : activeName == '__blacklist__' ? 'Чёрный список пуст' : 'Пока здесь пусто'),
              activeSmartMix?.description ?? (activeName == '__downloads__' ? 'Сохраняй разрешённые к загрузке композиции через меню трека — они будут доступны без интернета.' : activeName == '__recent__' ? 'Запускай композиции — они появятся здесь.' : activeName == '__blacklist__' ? 'Добавляй треки через меню с тремя точками, чтобы MUSIC ONE больше не включал их.' : 'Добавляй треки в избранное сердечком.'),
            )
          else ...[
            _libraryControls(activeTracks),
            const SizedBox(height: 12),
            if (visibleActiveTracks.isEmpty)
              _messageState('Ничего не найдено', 'Попробуй изменить поисковый запрос.')
            else
              _trackContent(visibleActiveTracks),
          ],
        ] else if (activeName != null) ...[
          Row(children: [
            Expanded(child: FilledButton.icon(
              onPressed: visibleActiveTracks.isEmpty ? null : () => _playCollection(visibleActiveTracks),
              icon: const Icon(Icons.play_arrow_rounded), label: const Text('Слушать всё'))),
            const SizedBox(width: 9),
            IconButton(
              tooltip: 'Перемешать плейлист',
              onPressed: visibleActiveTracks.isEmpty
                  ? null
                  : () => _playCollection(visibleActiveTracks, shuffle: true),
              icon: const Icon(Icons.shuffle_rounded, color: Colors.white70),
            ),
            if (_playlistSelectionMode) ...[
              Text('${_selectedPlaylistTrackIds.length}', style: TextStyle(color: _accent, fontWeight: FontWeight.w800)),
              IconButton(
                tooltip: visibleActiveTracks.isNotEmpty &&
                        visibleActiveTracks.every((track) => _selectedPlaylistTrackIds.contains(track.id))
                    ? 'Снять выбор с видимых треков'
                    : 'Выбрать все видимые треки',
                onPressed: visibleActiveTracks.isEmpty
                    ? null
                    : () => _toggleSelectAllVisiblePlaylistTracks(visibleActiveTracks),
                icon: const Icon(Icons.checklist_rounded, color: Colors.white70),
              ),
              PopupMenuButton<String>(
                tooltip: 'Дополнительные действия с выбором',
                onSelected: (action) {
                  if (action == 'play') _playSelectedPlaylistTracks(activeName);
                  if (action == 'queue') _addSelectedTracksToQueue(activeName);
                  if (action == 'copy') _copySelectedPlaylistTracks(activeName);
                  if (action == 'move') _moveSelectedPlaylistTracks(activeName);
                  if (action == 'favorites') _addSelectedTracksToFavorites(activeName);
                  if (action == 'invert') _invertVisiblePlaylistSelection(visibleActiveTracks);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'play', child: ListTile(
                    dense: true, leading: Icon(Icons.play_arrow_rounded), title: Text('Слушать выбранные'))),
                  PopupMenuItem(value: 'queue', child: ListTile(
                    dense: true, leading: Icon(Icons.queue_music_rounded), title: Text('Добавить в очередь'))),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'copy', child: ListTile(
                    dense: true, leading: Icon(Icons.playlist_add_rounded), title: Text('Копировать в другой плейлист'))),
                  PopupMenuItem(value: 'move', child: ListTile(
                    dense: true, leading: Icon(Icons.drive_file_move), title: Text('Переместить в другой плейлист'))),
                  PopupMenuItem(value: 'favorites', child: ListTile(
                    dense: true, leading: Icon(Icons.favorite_border_rounded), title: Text('Добавить в избранное'))),
                  PopupMenuItem(value: 'invert', child: ListTile(
                    dense: true, leading: Icon(Icons.flip_rounded), title: Text('Инвертировать видимый выбор'))),
                ],
                icon: const Icon(Icons.more_vert_rounded, color: Colors.white70),
              ),
              IconButton(
                tooltip: 'Удалить выбранные треки',
                onPressed: _selectedPlaylistTrackIds.isEmpty
                    ? null
                    : () => _deleteSelectedPlaylistTracks(activeName),
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
              ),
              IconButton(
                tooltip: 'Отменить выбор',
                onPressed: () => setState(() {
                  _playlistSelectionMode = false;
                  _selectedPlaylistTrackIds.clear();
                }),
                icon: const Icon(Icons.close_rounded, color: Colors.white54),
              ),
            ] else ...[
              IconButton(
                tooltip: 'Выбрать несколько треков',
                onPressed: () => setState(() => _playlistSelectionMode = true),
                icon: const Icon(Icons.checklist_rounded, color: Colors.white54),
              ),
              PopupMenuButton<String>(
                tooltip: 'Экспорт и обслуживание плейлиста',
                onSelected: (action) {
                  if (action == 'json') _exportPlaylist(activeName);
                  if (action == 'm3u') _exportPlaylistM3u(activeName);
                  if (action == 'm3uFile') _exportPlaylistM3uFile(activeName);
                  if (action == 'dedupe') _removeDuplicatePlaylistTracks(activeName);
                  if (action == 'unplayable') _removeUnavailablePlaylistTracks(activeName);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'json', child: ListTile(
                    dense: true, leading: Icon(Icons.data_object_rounded), title: Text('Копировать MUSIC ONE JSON'))),
                  PopupMenuItem(value: 'm3u', child: ListTile(
                    dense: true, leading: Icon(Icons.playlist_play_rounded), title: Text('Копировать M3U'))),
                  PopupMenuItem(value: 'm3uFile', child: ListTile(
                    dense: true, leading: Icon(Icons.save_alt_rounded), title: Text('Сохранить M3U-файл'))),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'dedupe', child: ListTile(
                    dense: true, leading: Icon(Icons.auto_fix_high_rounded), title: Text('Удалить повторы'))),
                  PopupMenuItem(value: 'unplayable', child: ListTile(
                    dense: true, leading: Icon(Icons.link_off_rounded), title: Text('Удалить недоступные треки'))),
                ],
                icon: const Icon(Icons.more_horiz_rounded, color: Colors.white54),
              ),
              IconButton(tooltip: 'Переименовать плейлист', onPressed: () => _renamePlaylist(activeName), icon: const Icon(Icons.edit_rounded, color: Colors.white54)),
              IconButton(tooltip: 'Удалить весь список треков', onPressed: visibleActiveTracks.isEmpty ? null : () => _confirmClearCurrentLibraryList(activeName), icon: const Icon(Icons.delete_sweep_outlined, color: Colors.redAccent)),
              IconButton(tooltip: 'Удалить плейлист', onPressed: () => _deletePlaylist(activeName), icon: const Icon(Icons.delete_outline_rounded, color: Colors.white54)),
            ],
          ]),
          const SizedBox(height: 12),
          if (activeTracks == null || activeTracks.isEmpty)
            _messageState('Плейлист пока пуст', 'Добавляй композиции через меню у трека.')
          else ...[
            _libraryControls(activeTracks),
            const SizedBox(height: 12),
            if (visibleActiveTracks.isEmpty)
              _messageState('Ничего не найдено', 'Попробуй изменить поисковый запрос.')
            else
              _trackContent(
                visibleActiveTracks,
                reorderPlaylistName: _librarySortMode == 'custom' &&
                        _librarySearchQuery.trim().isEmpty &&
                        !_playlistSelectionMode
                    ? activeName
                    : null,
              ),
          ],
        ] else ...[
          Material(color: const Color(0xFF171D17), borderRadius: BorderRadius.circular(15), child: ListTile(
            leading: Icon(Icons.history_rounded, color: _accent, size: 27), title: const Text('Недавно прослушано', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${_recentTracks.length} композиций'), trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => setState(() => _activePlaylistName = '__recent__'))),
          const SizedBox(height: 10),
          Material(color: const Color(0xFF171D17), borderRadius: BorderRadius.circular(15), child: ListTile(
            leading: Icon(Icons.download_done_rounded, color: _accent, size: 27), title: const Text('Офлайн-загрузки', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${_offlineTracks.length} композиций · доступны без интернета'), trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => setState(() => _activePlaylistName = '__downloads__'))),
          const SizedBox(height: 10),
          Material(color: const Color(0xFF171D17), borderRadius: BorderRadius.circular(15), child: ListTile(
            leading: Icon(Icons.favorite_rounded, color: _accent, size: 27), title: const Text('Любимые треки', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${_favorites.length} композиций'), trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => setState(() => _activePlaylistName = '__favorites__'))),
          const SizedBox(height: 10),
          Material(color: const Color(0xFF171D17), borderRadius: BorderRadius.circular(15), child: ListTile(
            leading: Icon(Icons.block_rounded, color: _accent, size: 27),
            title: const Text('Чёрный список', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${_blacklistedTracks.length} треков, которые не будут воспроизводиться'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => setState(() => _activePlaylistName = '__blacklist__'))),
          const SizedBox(height: 12),
          Row(children: [
            const Expanded(child: Text('ТВОИ ПЛЕЙЛИСТЫ', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.4, color: Colors.white60))),
            TextButton.icon(onPressed: _createPlaylist, icon: const Icon(Icons.add_rounded, size: 16), label: const Text('Создать')),
          ]),
          if (_playlists.isEmpty)
            _messageState('Создай первый плейлист', 'Собирай любимые композиции в собственные подборки.')
          else ...[
            TextField(
              controller: _playlistSearchController,
              onChanged: (value) => setState(() => _playlistSearchQuery = value),
              decoration: InputDecoration(
                hintText: 'Найти плейлист, трек или исполнителя…',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _playlistSearchQuery.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Очистить поиск плейлистов',
                        onPressed: () {
                          _playlistSearchController.clear();
                          setState(() => _playlistSearchQuery = '');
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
                filled: true,
                fillColor: const Color(0xFF171512),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(13),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 7),
            Row(children: [
              Expanded(
                child: Text(
                  '${visiblePlaylists.length} из ${_playlists.length} плейлистов',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ),
              DropdownButton<String>(
                value: _playlistSortMode,
                underline: const SizedBox.shrink(),
                isDense: true,
                items: const [
                  DropdownMenuItem(value: 'custom', child: Text('Мой порядок')),
                  DropdownMenuItem(value: 'nameAsc', child: Text('А–Я')),
                  DropdownMenuItem(value: 'nameDesc', child: Text('Я–А')),
                  DropdownMenuItem(value: 'tracksDesc', child: Text('Больше треков')),
                  DropdownMenuItem(value: 'tracksAsc', child: Text('Меньше треков')),
                  DropdownMenuItem(value: 'durationDesc', child: Text('Дольше слушать')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _playlistSortMode = value);
                },
              ),
            ]),
            if (visiblePlaylists.isEmpty)
              _messageState('Плейлисты не найдены', 'Измени запрос или очисти поиск.')
            else ...visiblePlaylists.map((entry) => Card(color: const Color(0xFF171512), child: ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 46,
                height: 46,
                child: entry.value.isNotEmpty && entry.value.first.image.isNotEmpty
                    ? Image.network(entry.value.first.image, fit: BoxFit.cover,
                    cacheWidth: 128,
                    cacheHeight: 128,
                        errorBuilder: (context, error, stackTrace) => Container(
                          color: _accent.withValues(alpha: .12),
                          child: Icon(Icons.queue_music_rounded, color: _accent),
                        ))
                    : Container(
                        color: _accent.withValues(alpha: .12),
                        child: Icon(Icons.queue_music_rounded, color: _accent),
                      ),
              ),
            ),
            title: Text(entry.key, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${entry.value.length} треков'),
            trailing: PopupMenuButton<String>(
              tooltip: 'Действия с плейлистом',
              onSelected: (action) {
                if (action == 'export') _exportPlaylist(entry.key);
                if (action == 'duplicate') _duplicatePlaylist(entry.key);
                if (action == 'rename') _renamePlaylist(entry.key);
                if (action == 'delete') _deletePlaylist(entry.key);
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'export', child: Text('Экспортировать')),
                PopupMenuItem(value: 'duplicate', child: Text('Создать копию')),
                PopupMenuItem(value: 'rename', child: Text('Переименовать')),
                PopupMenuItem(value: 'delete', child: Text('Удалить')),
              ],
            ),
            onTap: () => setState(() {
              _activePlaylistName = entry.key;
              _playlistSelectionMode = false;
              _selectedPlaylistTrackIds.clear();
            }),
          ))),
          ],
          const SizedBox(height: 18),
          const Text('ИЗБРАННОЕ', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.4, color: Colors.white60)),
          const SizedBox(height: 10),
          if (_loadingLibrary) const Center(child: CircularProgressIndicator())
          else if (_favorites.isEmpty) _messageState('Пока здесь пусто', 'Нажимай на сердечко у понравившихся композиций.')
          else _trackContent(_favorites),
        ],
      ],
    );
  }

  String _genreLabel(String value) {
    const labels = <String, String>{
      'pop': 'Поп',
      'rock': 'Рок',
      'electronic': 'Электроника',
      'hip hop': 'Хип-хоп',
      'jazz': 'Джаз',
      'chill': 'Чилл',
      'ambient': 'Эмбиент',
      'classical': 'Классика',
      'metal': 'Метал',
      'indie': 'Инди',
      'folk': 'Фолк',
      'reggae': 'Регги',
      'alternative': 'Альтернатива',
      'indie pop': 'Инди-поп',
      'indie rock': 'Инди-рок',
      'house': 'Хаус',
      'deep house': 'Дип-хаус',
      'techno': 'Техно',
      'trance': 'Транс',
      'downtempo': 'Даунтемпо',
      'drum and bass': 'Драм-н-бейс',
      'dubstep': 'Дабстеп',
      'disco': 'Диско',
      'funk': 'Фанк',
      'soul': 'Соул',
      'r&b': 'R&B',
      'rap': 'Рэп',
      'trap': 'Трэп',
      'lo-fi': 'Лоу-фай',
      'blues': 'Блюз',
      'soundtrack': 'Саундтреки',
      'opera': 'Опера',
      'heavy metal': 'Хэви-метал',
      'punk': 'Панк',
      'hardcore': 'Хардкор',
      'country': 'Кантри',
      'singer-songwriter': 'Авторская песня',
      'ska': 'Ска',
      'latin': 'Латина',
      'salsa': 'Сальса',
      'reggaeton': 'Реггетон',
      'afrobeats': 'Афробит',
      'world': 'Этническая музыка',
      'k-pop': 'K-pop',
      'j-pop': 'J-pop',
      'gospel': 'Госпел',
      'new age': 'Нью-эйдж',
      'acoustic': 'Акустика',
      'easy listening': 'Лёгкая музыка',
      'dance': 'Танцевальная',
      'progressive rock': 'Прогрессивный рок',
    };
    return labels[value] ?? value;
  }

  Widget _settingsPage() => ListView(
        padding: const EdgeInsets.fromLTRB(22, 5, 22, 30),
        children: [
          const Text('Настройки', style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800)),
          const SizedBox(height: 7),
          const Text('Настрой MUSIC ONE под себя.', style: TextStyle(color: Colors.white54)),
          const SizedBox(height: 25),
          _settingsGroup('ЯЗЫК ПРИЛОЖЕНИЯ', [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.translate_rounded, color: _accent),
              title: const Text('Язык интерфейса'),
              subtitle: const Text('Выбор языка сохраняется в настройках. Перевод остальных экранов будет подключаться к этой общей настройке поэтапно.'),
              trailing: DropdownButton<String>(
                value: _appLanguage,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'system', child: Text('Авто')),
                  DropdownMenuItem(value: 'ru', child: Text('Русский')),
                  DropdownMenuItem(value: 'en', child: Text('English')),
                  DropdownMenuItem(value: 'uk', child: Text('Українська')),
                  DropdownMenuItem(value: 'de', child: Text('Deutsch')),
                  DropdownMenuItem(value: 'fr', child: Text('Français')),
                  DropdownMenuItem(value: 'es', child: Text('Español')),
                  DropdownMenuItem(value: 'tr', child: Text('Türkçe')),
                  DropdownMenuItem(value: 'zh', child: Text('中文')),
                  DropdownMenuItem(value: 'ja', child: Text('日本語')),
                ],
                onChanged: (value) { if (value != null) _saveAppLanguage(value); },
              ),
            ),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('THEME STUDIO · ТЕМА', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.palette_outlined, color: _accent),
              title: const Text('Цветовая схема'), subtitle: Text(_themePreset)),
            Wrap(spacing: 9, runSpacing: 9, children: [
              for (final entry in <String, Color>{
                'After Hours': const Color(0xFFE54868),
                'XO Violet': const Color(0xFFB56CFF),
                'Graphite': const Color(0xFFD7FF3F),
                'Nordic': const Color(0xFF91B8C8),
                'Sepia': const Color(0xFFE5C07B),
                'Rose': const Color(0xFFD98C9B),
                'Lavender': const Color(0xFFB9A3E3),
                'Snow': const Color(0xFFE5E5E5),
                'Emerald': const Color(0xFF75D6A1),
              }.entries)
                InkWell(onTap: () { setState(() { _themePreset = entry.key; _accent = entry.value; }); _setAccent(entry.value); _saveAppearance(); },
                  borderRadius: BorderRadius.circular(8),
                  child: Container(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(color: const Color(0xFF211F1B), borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _themePreset == entry.key ? entry.value : Colors.white12)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [CircleAvatar(radius: 6, backgroundColor: entry.value), const SizedBox(width: 7), Text(entry.key, style: const TextStyle(fontSize: 11))]))),
            ]),
            const SizedBox(height: 13),
            const Text('Акцентный цвет', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 9),
            Wrap(spacing: 12, children: [
              for (final color in <Color>[defaultAccent, const Color(0xFFB8D96A), const Color(0xFFE5C07B), const Color(0xFFD98C9B), const Color(0xFF91B8C8), const Color(0xFFC2B7A5), const Color(0xFFE5E5E5)])
                InkWell(onTap: () { setState(() => _accent = color); _setAccent(color); },
                  child: Container(width: 29, height: 29, decoration: BoxDecoration(color: color, shape: BoxShape.circle,
                    border: Border.all(color: _accent.toARGB32() == color.toARGB32() ? Colors.white : Colors.transparent, width: 2)))),
            ]),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('ТВОИ МУЗЫКАЛЬНЫЕ ВКУСЫ', [
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                'Выбери жанры — MUSIC ONE будет собирать отдельную подборку из подходящих треков.',
                style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final genre in _allMoodGenres)
                  FilterChip(
                    label: Text(_genreLabel(genre)),
                    selected: _preferredGenres.contains(genre),
                    onSelected: (_) => _togglePreferredGenre(genre),
                    selectedColor: _accent.withValues(alpha: .22),
                    checkmarkColor: _accent,
                    side: BorderSide(
                      color: _preferredGenres.contains(genre)
                          ? _accent.withValues(alpha: .65)
                          : Colors.white12,
                    ),
                  ),
              ],
            ),
            if (_preferredGenres.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() => _preferredGenres.clear());
                    _savePreferredGenres();
                  },
                  icon: const Icon(Icons.restart_alt_rounded, size: 16),
                  label: const Text('Сбросить жанры'),
                ),
              ),
            const Divider(height: 26, color: Colors.white12),
            const Text(
              'ЛЮБИМЫЕ ИСПОЛНИТЕЛИ',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: Colors.white60),
            ),
            const SizedBox(height: 8),
            const Text(
              'Добавляй исполнителей прямо в разделе поиска. Здесь можно посмотреть или убрать сохранённых.',
              style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
            ),
            if (_preferredArtists.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Пока никого не добавлено.', style: TextStyle(color: Colors.white38, fontSize: 12)),
              )
            else ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: _preferredArtists.map((artist) => InputChip(
                  avatar: _artistAvatar(artist.image, size: 26),
                  label: Text(artist.name),
                  onPressed: () => _openCatalogTracks(
                    () => _service.getArtistTracks(artist.id, artistName: artist.name),
                    artist.name,
                    artist: artist,
                  ),
                  onDeleted: () => _togglePreferredArtist(artist),
                  deleteIconColor: Colors.white54,
                  backgroundColor: _accent.withValues(alpha: .12),
                )).toList(),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() => _preferredArtists.clear());
                    _savePreferredArtists();
                  },
                  icon: const Icon(Icons.restart_alt_rounded, size: 16),
                  label: const Text('Очистить список'),
                ),
              ),
            ],
          ]),
          const SizedBox(height: 15),
          _settingsGroup('ИНТЕРФЕЙС', [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(Icons.view_sidebar_outlined, color: _accent),
              title: const Text('Сворачиваемая боковая панель'),
              subtitle: const Text('На компьютере панель можно свернуть до значков'),
              value: _sidebarCollapsed,
              onChanged: (value) {
                setState(() => _sidebarCollapsed = value);
                _saveAppearance();
              },
            ),
            SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.view_compact_alt_outlined, color: _accent),
              title: const Text('Компактные списки'), subtitle: const Text('Меньше отступов в списках треков'),
              value: _compactMode, onChanged: (v) { setState(() => _compactMode = v); _saveAppearance(); }),
            ListTile(contentPadding: EdgeInsets.zero, title: const Text('Масштаб интерфейса'), subtitle: Text('${(_uiScale * 100).round()}%')),
            Slider(min: .8, max: 1.2, divisions: 8, value: _uiScale, activeColor: _accent,
              onChanged: (v) { setState(() => _uiScale = v); _saveAppearance(); }),
            ListTile(contentPadding: EdgeInsets.zero, title: const Text('Ширина боковой панели'), subtitle: Text('${_sidebarWidth.round()} px')),
            Slider(min: 170, max: 280, divisions: 11, value: _sidebarWidth, activeColor: _accent,
              onChanged: (v) { setState(() => _sidebarWidth = v); _saveAppearance(); }),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Показывать «Популярное сейчас»'),
              value: _showPopularShelf, onChanged: (v) { setState(() => _showPopularShelf = v); _saveAppearance(); }),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Показывать избранное на главной'),
              value: _showFavoritesShelf, onChanged: (v) { setState(() => _showFavoritesShelf = v); _saveAppearance(); }),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('ВОСПРОИЗВЕДЕНИЕ', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.volume_up_rounded, color: _accent), title: const Text('Громкость'), subtitle: Text('$_volumePercent%')),
            Slider(min: 0, max: 100, divisions: 100, value: _volumePercent.toDouble(), activeColor: _accent, onChanged: (v) => _setVolume(v.round())),
            SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.shuffle_rounded, color: _accent), title: const Text('Случайное воспроизведение'), value: _shuffle, onChanged: (v) => setState(() => _shuffle = v)),
            SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.repeat_rounded, color: _accent), title: const Text('Повторять всю очередь'), subtitle: const Text('После последнего трека очередь начнётся сначала'), value: _repeatAll, onChanged: (v) { setState(() { _repeatAll = v; if (v) _repeatOne = false; }); _schedulePlaybackSessionSave(); }),
            SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.repeat_one_rounded, color: _accent), title: const Text('Повторять текущий трек'), value: _repeatOne, onChanged: (v) { setState(() { _repeatOne = v; if (v) _repeatAll = false; }); _schedulePlaybackSessionSave(); }),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.speed_rounded, color: _accent),
              title: const Text('Скорость воспроизведения'),
              subtitle: const Text('Сохраняется между запусками приложения'),
              trailing: DropdownButton<double>(
                value: _playbackRate,
                underline: const SizedBox.shrink(),
                items: const [0.75, 1.0, 1.25, 1.5, 2.0].map((rate) => DropdownMenuItem<double>(value: rate, child: Text('$rate×'))).toList(),
                onChanged: (rate) { if (rate != null) _setPlaybackRate(rate); },
              ),
            ),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('РАДИО', [
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.radio_rounded, color: defaultAccent),
              title: Text('Полная перепроверка радиостанций'),
              subtitle: Text('Игнорирует 30-дневный кэш. Проверка начнётся при следующем открытии раздела «Радио».'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setBool('music_one_radio_force_scan_on_open', true);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Полная перепроверка запланирована. Открой раздел «Радио», чтобы начать.'),
                  ),
                );
              },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Перепроверить все станции'),
            ),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('РЕЗЕРВНАЯ КОПИЯ', [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('Сохрани избранное, историю, плейлисты и настройки в один файл. Резервную копию можно перенести на другое устройство.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4)),
            ),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _exportBackup, icon: const Icon(Icons.save_alt_rounded), label: const Text('Создать копию'))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton.icon(onPressed: _importBackup, icon: const Icon(Icons.settings_backup_restore_rounded), label: const Text('Восстановить'))),
            ]),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('СТАТИСТИКА И ДАННЫЕ', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.headphones_rounded, color: _accent), title: const Text('Запусков воспроизведения'), trailing: Text('$_playCount')),
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.history_rounded, color: _accent), title: const Text('Недавно прослушано'), trailing: Text('${_recentTracks.length}')),
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.insights_rounded, color: _accent), title: const Text('Записей в журнале'), trailing: Text('${_listeningHistory.length} / 500')),
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.favorite_rounded, color: _accent), title: const Text('Избранные треки'), trailing: Text('${_favorites.length}')),
            TextButton.icon(onPressed: _confirmClearRecent, icon: const Icon(Icons.delete_outline_rounded), label: const Text('Очистить историю прослушивания')),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('О ПРИЛОЖЕНИИ', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.music_note_rounded, color: _accent), title: const Text('MUSIC ONE 2.21'), subtitle: const Text('Твоя музыкальная платформа')),
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.library_music_outlined, color: _accent), title: const Text('Каталог'), subtitle: const Text('Jamendo · треки, исполнители и альбомы')),
            const Padding(padding: EdgeInsets.only(top: 5), child: Text('Каталог предоставляется Jamendo. Доступность отдельных треков и права на их использование определяются лицензией источника. Экспорт плейлистов переносит список композиций, но не сами аудиофайлы.', style: TextStyle(color: Colors.white38, fontSize: 11))),
          ]),
        ],
      );

  Widget _settingsGroup(String title, List<Widget> children) => Material(
        color: const Color(0xFF171512),
        borderRadius: BorderRadius.circular(19),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(17, 15, 17, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(color: _accent, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Future<void> _editDisplayName() async {
    final controller = TextEditingController(text: _displayName);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Имя профиля'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          decoration: const InputDecoration(
            hintText: 'Как тебя называть?',
            counterText: '',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Сохранить')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    final name = value.isEmpty ? 'Слушатель' : value.substring(0, min(24, value.length));
    setState(() => _displayName = name);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_one_display_name', name);
  }

  Future<void> _chooseProfileAvatar() async {
    try {
      final result = await FilePicker.pickFile(type: FileType.image);
      if (result == null || !mounted) return;
      final path = result.path;
      if (path == null || path.trim().isEmpty) {
        _showMessage('Не удалось открыть выбранное изображение.');
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('music_one_profile_avatar', path);
      if (!mounted) return;
      setState(() => _profileAvatarPath = path);
      _showMessage('Аватар обновлён.');
    } catch (_) {
      if (mounted) _showMessage('Не удалось добавить аватар. Попробуй другое изображение.');
    }
  }

  Future<void> _chooseProfileBanner() async {
    try {
      final result = await FilePicker.pickFile(type: FileType.image);
      if (result == null || !mounted) return;
      final path = result.path;
      if (path == null || path.trim().isEmpty) {
        _showMessage('Не удалось открыть выбранное изображение.');
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('music_one_profile_banner', path);
      if (!mounted) return;
      setState(() => _profileBannerPath = path);
      _showMessage('Фон профиля обновлён.');
    } catch (_) {
      if (mounted) _showMessage('Не удалось добавить фон. Попробуй другое изображение.');
    }
  }

  Future<void> _removeProfileImage({required bool avatar}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(avatar ? 'music_one_profile_avatar' : 'music_one_profile_banner');
    if (!mounted) return;
    setState(() {
      if (avatar) {
        _profileAvatarPath = '';
      } else {
        _profileBannerPath = '';
      }
    });
    _showMessage(avatar ? 'Аватар удалён.' : 'Фон профиля удалён.');
  }

  Future<void> _manageProfileImages() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1B1A16),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Изображения профиля',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
              const SizedBox(height: 5),
              const Text('Выбери, что хочешь изменить или удалить.',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
              const SizedBox(height: 18),
              _profileImageManageRow(
                title: 'Аватар',
                subtitle: 'Рекомендуемый размер: 512 × 512 px · квадрат',
                exists: _profileAvatarPath.isNotEmpty && File(_profileAvatarPath).existsSync(),
                onChange: () {
                  Navigator.pop(sheetContext);
                  unawaited(_chooseProfileAvatar());
                },
                onDelete: () {
                  Navigator.pop(sheetContext);
                  unawaited(_removeProfileImage(avatar: true));
                },
              ),
              const SizedBox(height: 14),
              _profileImageManageRow(
                title: 'Фон профиля',
                subtitle: 'Рекомендуемый размер: 1600 × 540 px · широкий формат 3:1',
                exists: _profileBannerPath.isNotEmpty && File(_profileBannerPath).existsSync(),
                onChange: () {
                  Navigator.pop(sheetContext);
                  unawaited(_chooseProfileBanner());
                },
                onDelete: () {
                  Navigator.pop(sheetContext);
                  unawaited(_removeProfileImage(avatar: false));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _profileImageManageRow({
    required String title,
    required String subtitle,
    required bool exists,
    required VoidCallback onChange,
    required VoidCallback onDelete,
  }) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .045),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: .07)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 11)),
            const SizedBox(height: 11),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onChange,
                    icon: const Icon(Icons.image_outlined, size: 17),
                    label: Text(exists ? 'Изменить' : 'Добавить'),
                  ),
                ),
                if (exists) ...[
                  const SizedBox(width: 9),
                  OutlinedButton.icon(
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: const Text('Удалить'),
                  ),
                ],
              ],
            ),
          ],
        ),
      );

  Future<void> _editProfileBio() async {
    final controller = TextEditingController(text: _profileBio);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('О себе'),
        content: StatefulBuilder(
          builder: (context, refreshDialog) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                maxLength: 200,
                maxLines: 4,
                minLines: 3,
                maxLengthEnforcement: MaxLengthEnforcement.enforced,
                decoration: const InputDecoration(
                  hintText: 'Расскажи немного о себе…',
                  alignLabelWithHint: true,
                ),
                onChanged: (_) => refreshDialog(() {}),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Text('${controller.text.length}/200',
                  style: const TextStyle(color: Colors.white38, fontSize: 11)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, ''),
            child: const Text('Очистить'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    final bio = value.characters.take(200).toString();
    setState(() => _profileBio = bio);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_one_profile_bio', bio);
  }

  Widget _profilePage() {
    final compact = defaultTargetPlatform == TargetPlatform.android;
    return ListView(
        padding: EdgeInsets.fromLTRB(compact ? 15 : 22, 12, compact ? 15 : 22, 26),
        children: [
          Text('Профиль', style: TextStyle(fontSize: compact ? 24 : 27, fontWeight: FontWeight.w800, letterSpacing: -.6)),
          const SizedBox(height: 14),
          Container(
            padding: EdgeInsets.fromLTRB(compact ? 14 : 20, compact ? 15 : 22, compact ? 14 : 20, compact ? 16 : 20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [_accent.withValues(alpha: .16), const Color(0xFF1B1A16), const Color(0xFF151411)],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: _accent.withValues(alpha: .20)),
            ),
            child: Column(children: [
              SizedBox(
                height: compact ? 204 : 244,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: compact ? 204 : 244,
                        child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF25251F),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Colors.white.withValues(alpha: .08)),
                          image: _profileBannerPath.isNotEmpty && File(_profileBannerPath).existsSync()
                              ? DecorationImage(
                                  image: FileImage(File(_profileBannerPath)),
                                  fit: BoxFit.cover,
                                )
                              : null,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Stack(
                            children: [
                              if (_profileBannerPath.isEmpty || !File(_profileBannerPath).existsSync())
                                Positioned.fill(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          _accent.withValues(alpha: .25),
                                          const Color(0xFF25251F),
                                          const Color(0xFF171A17),
                                        ],
                                      ),
                                    ),
                                    child: Center(
                                      child: Icon(Icons.landscape_rounded,
                                        size: 38, color: Colors.white.withValues(alpha: .22)),
                                    ),
                                  ),
                                ),
                              Positioned(
                                right: 10,
                                top: 10,
                                child: Material(
                                  color: Colors.black.withValues(alpha: .62),
                                  borderRadius: BorderRadius.circular(20),
                                  child: InkWell(
                                    onTap: _manageProfileImages,
                                    borderRadius: BorderRadius.circular(20),
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 8),
                                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                                        Icon(Icons.tune_rounded, size: 15, color: Colors.white),
                                        SizedBox(width: 6),
                                        Text(compact ? 'Изменить' : 'Изображения профиля',
                                          style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                                      ]),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 12,
                       child: Center(
                         child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF171512),
                              shape: BoxShape.circle,
                              border: Border.all(color: const Color(0xFF171512), width: 2),
                              boxShadow: [
                                BoxShadow(color: Colors.black.withValues(alpha: .35), blurRadius: 14, offset: const Offset(0, 5)),
                              ],
                            ),
                            child: CircleAvatar(
                              radius: compact ? 48 : 58,
                              backgroundColor: _accent.withValues(alpha: .14),
                              backgroundImage: _profileAvatarPath.isNotEmpty && File(_profileAvatarPath).existsSync()
                                  ? FileImage(File(_profileAvatarPath))
                                  : null,
                              child: _profileAvatarPath.isEmpty || !File(_profileAvatarPath).existsSync()
                                  ? Icon(Icons.person_rounded, color: _accent, size: compact ? 40 : 48)
                                  : null,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 13),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(child: Text(_displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: compact ? 19 : 21, fontWeight: FontWeight.w800, letterSpacing: -.3))),
                const SizedBox(width: 5),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Изменить имя',
                  onPressed: _editDisplayName,
                  icon: Icon(Icons.edit_rounded, color: _accent, size: 17),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        _profileBio.isEmpty ? 'Твоя музыка. Твоя коллекция.' : _profileBio,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _profileBio.isEmpty ? Colors.white54 : Colors.white70,
                          fontSize: compact ? 13 : 12,
                          height: 1.4,
                          letterSpacing: .1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Изменить текст «О себе»',
                      onPressed: _editProfileBio,
                      icon: Icon(Icons.edit_rounded, color: _accent, size: 14),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 5),
              Text('ЛИЧНОЕ ПРОСТРАНСТВО', style: TextStyle(
                color: _accent.withValues(alpha: .8), fontSize: 9,
                letterSpacing: 1.8, fontWeight: FontWeight.w800)),
            ]),
          ),
          const SizedBox(height: 14),
          AccountPanel(displayName: _displayName, bio: _profileBio),
          const SizedBox(height: 22),
          Row(children: [
            const Expanded(child: Text('Моя коллекция', style: TextStyle(
              fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -.4))),
            Text('${_favorites.length + _playlists.values.fold<int>(0, (sum, tracks) => sum + tracks.length)} элементов',
              style: const TextStyle(color: Colors.white38, fontSize: 10)),
          ]),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _profileCollectionCard(
              icon: Icons.favorite_rounded,
              title: 'Избранное',
              subtitle: '${_favorites.length} треков',
              accent: _accent,
              onTap: () => setState(() {
                _selectedTab = 2;
                _activePlaylistName = '__favorites__';
              }),
            )),
            const SizedBox(width: 11),
            Expanded(child: _profileCollectionCard(
              icon: Icons.queue_music_rounded,
              title: 'Плейлисты',
              subtitle: '${_playlists.length} подборок',
              accent: _accent,
              onTap: () => setState(() {
                _selectedTab = 2;
                _activePlaylistName = null;
              }),
            )),
          ]),
        ],
      );
  }

  Widget _profileCollectionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color accent,
    required VoidCallback onTap,
  }) => Material(
        color: const Color(0xFF191814),
        borderRadius: BorderRadius.circular(19),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(19),
          child: Container(
            constraints: const BoxConstraints(minHeight: 128),
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(19),
              border: Border.all(color: accent.withValues(alpha: .18)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 39, height: 39,
                decoration: BoxDecoration(color: accent.withValues(alpha: .13), borderRadius: BorderRadius.circular(13)),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(height: 15),
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 11)),
            ]),
          ),
        ),
      );

  Widget _messageState(String title, String subtitle) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 35),
        child: Column(children: [
          Icon(Icons.music_note_rounded, color: _accent, size: 43),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
          const SizedBox(height: 7),
          Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54)),
        ]),
      );

  Widget _coverPlaceholder() => Container(
        color: const Color(0xFF292722),
        child: const Icon(Icons.music_note_rounded, color: defaultAccent),
      );

  Widget _artistAvatar(String image, {double size = 40}) {
    final icon = Icon(Icons.person_rounded, color: _accent, size: size * 0.58);
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: const Color(0xFF292722),
      child: image.trim().isEmpty
          ? icon
          : ClipOval(
              child: Image.network(
                image,
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: (size * 2).round(),
                cacheHeight: (size * 2).round(),
                errorBuilder: (_, _, _) => icon,
              ),
            ),
    );
  }

  void _addCatalogResultsToQueue(List<MusicTrack> tracks) {
    final playable = tracks.where((track) =>
        track.id.isNotEmpty && track.audio.trim().isNotEmpty).toList();
    final before = _queue.length;
    final current = _currentTrack;
    final updated = appendTracksToPlaybackQueue(
      queue: _queue,
      incoming: playable,
      currentTrack: current,
    );
    final added = updated.length - before -
        (_queue.isEmpty && current != null ? 1 : 0);
    if (added <= 0) {
      _showMessage('Все доступные треки уже находятся в очереди.');
      return;
    }
    setState(() {
      _queue = updated;
      if (_queueIndex < 0 && current != null) _queueIndex = 0;
    });
    _schedulePlaybackSessionSave();
    _showMessage('В очередь добавлено: $added.');
  }

  Future<void> _addCatalogResultsToFavorites(List<MusicTrack> tracks) async {
    final playable = tracks.where((track) =>
        track.id.isNotEmpty && track.audio.trim().isNotEmpty).toList();
    final before = _favorites.length;
    final updated = mergeMusicTracks(existing: _favorites, incoming: playable);
    final added = updated.length - before;
    if (added <= 0) {
      _showMessage('Все доступные треки уже в избранном.');
      return;
    }
    setState(() => _favorites = updated);
    await _saveFavorites();
    if (mounted) _showMessage('В избранное добавлено: $added.');
  }

  Widget _catalogBatchActions(List<MusicTrack> tracks) {
    final playableCount = tracks.where((track) =>
        track.id.isNotEmpty && track.audio.trim().isNotEmpty).length;
    if (playableCount == 0) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF171512),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'ДЕЙСТВИЯ С ПОДБОРКОЙ',
                  style: TextStyle(
                    color: _accent,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.1,
                  ),
                ),
              ),
              Text(
                '$playableCount доступно',
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _playCollection(tracks),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Слушать все'),
              ),
              OutlinedButton.icon(
                onPressed: () => _playCollection(tracks, shuffle: true),
                icon: const Icon(Icons.shuffle_rounded, size: 17),
                label: const Text('Перемешать'),
              ),
              OutlinedButton.icon(
                onPressed: () => _addCatalogResultsToQueue(tracks),
                icon: const Icon(Icons.queue_music_rounded, size: 17),
                label: const Text('В очередь'),
              ),
              OutlinedButton.icon(
                onPressed: () => _addCatalogResultsToFavorites(tracks),
                icon: const Icon(Icons.favorite_border_rounded, size: 17),
                label: const Text('В избранное'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _catalogDetailHeader() {
    final artist = _catalogDetailArtist;
    final album = _catalogDetailAlbum;
    if (artist == null && album == null) return const SizedBox.shrink();

    final isArtist = artist != null;
    final title = artist?.name ?? album!.name;
    final subtitle = isArtist ? 'Исполнитель · Jamendo' : album!.artist;
    final image = artist?.image ?? album!.image;
    final followed = artist != null &&
        _preferredArtists.any((saved) => saved.id == artist.id);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            _accent.withValues(alpha: 0.22),
            const Color(0xFF171512),
            const Color(0xFF171512),
          ],
        ),
        border: Border.all(color: _accent.withValues(alpha: 0.22)),
      ),
      child: LayoutBuilder(builder: (context, constraints) {
        final compact = constraints.maxWidth < 520;
        final artwork = ClipRRect(
          borderRadius: BorderRadius.circular(isArtist ? 70 : 13),
          child: SizedBox(
            width: compact ? 88 : 112,
            height: compact ? 88 : 112,
            child: image.isNotEmpty
                ? Image.network(
                    image,
                    fit: BoxFit.cover,
                    cacheWidth: 256,
                    cacheHeight: 256,
                    errorBuilder: (_, _, _) => _coverPlaceholder(),
                  )
                : _coverPlaceholder(),
          ),
        );
        final details = Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isArtist ? 'ИСПОЛНИТЕЛЬ' : 'АЛЬБОМ',
                style: TextStyle(
                  color: _accent,
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.4,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 5),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              if (artist != null) ...[
                const SizedBox(height: 9),
                OutlinedButton.icon(
                  onPressed: () => _togglePreferredArtist(artist),
                  icon: Icon(
                    followed ? Icons.star_rounded : Icons.star_border_rounded,
                    size: 17,
                  ),
                  label: Text(followed ? 'В любимых' : 'Следить за артистом'),
                ),
              ],
            ],
          ),
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            artwork,
            const SizedBox(width: 16),
            details,
          ],
        );
      }),
    );
  }

  Widget _trackContent(
    List<MusicTrack> tracks, {
    String? reorderPlaylistName,
    bool showCatalogHeader = true,
  }) {
    if (_loading && _selectedTab == 0 && tracks.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()));
    }
    if (_error != null && _selectedTab == 0 && tracks.isEmpty) {
      return _messageState('Ошибка загрузки каталога', _error!);
    }
    if (tracks.isEmpty) return _messageState('Композиции не найдены', 'Попробуй позже.');

    // Album endpoints can return up to 200 tracks. Building every row and
    // starting every cover image request at once can freeze the Windows UI.
    // Render a small first page and let the user reveal more when needed.
    final visibleTracks = tracks.take(_trackListVisibleLimit).toList();
    final rows = visibleTracks.map((track) {
        final current = _currentTrack?.id == track.id;
        final favorite = _isFavorite(track);
        return Container(
          key: ValueKey('playlist-track-${track.id}'),
          margin: const EdgeInsets.only(bottom: 9),
          child: Material(
            color: current ? const Color(0xFF292722) : const Color(0xFF171512),
            borderRadius: BorderRadius.circular(17),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              onTap: _playlistSelectionMode && reorderPlaylistName == null
                  ? () => _togglePlaylistTrackSelection(track.id)
                  : () => _playOrToggleTrack(track),
              onLongPress: _activePlaylistName != null &&
                      _activePlaylistName != '__favorites__' &&
                      _activePlaylistName != '__recent__' &&
                      _activePlaylistName != '__downloads__'
                  ? () {
                      if (!_playlistSelectionMode) {
                        setState(() => _playlistSelectionMode = true);
                      }
                      _togglePlaylistTrackSelection(track.id);
                    }
                  : null,
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: _compactMode ? 0 : 4),
              visualDensity: _compactMode ? VisualDensity.compact : VisualDensity.standard,
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: SizedBox(
                  width: 49,
                  height: 49,
                  child: track.image.isNotEmpty
                      ? Image.network(track.image, fit: BoxFit.cover,
                    cacheWidth: 128,
                    cacheHeight: 128, errorBuilder: (context, error, stackTrace) => _coverPlaceholder())
                      : _coverPlaceholder(),
                ),
              ),
              title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: _trackMetadataLinks(track),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (_playlistSelectionMode &&
                    _activePlaylistName != null &&
                    _activePlaylistName != '__favorites__' &&
                    _activePlaylistName != '__recent__')
                  Checkbox(
                    value: _selectedPlaylistTrackIds.contains(track.id),
                    onChanged: (_) => _togglePlaylistTrackSelection(track.id),
                    activeColor: _accent,
                  ),
                if (_activePlaylistName == '__recent__')
                  IconButton(
                    tooltip: 'Убрать из истории',
                    onPressed: () async {
                      setState(() => _recentTracks.removeWhere((item) => item.id == track.id));
                      await _saveRecent();
                    },
                    icon: const Icon(Icons.delete_outline_rounded, color: Colors.white38),
                  ),
                if (_activePlaylistName == '__downloads__')
                  IconButton(
                    tooltip: 'Удалить из офлайн-загрузок',
                    onPressed: () => _removeOfflineTrack(track),
                    icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFFF7777)),
                  ),
                if (_activePlaylistName != null &&
                    _activePlaylistName != '__favorites__' &&
                    _activePlaylistName != '__recent__' &&
                    _activePlaylistName != '__downloads__' &&
                    !_playlistSelectionMode)
                  TextButton.icon(
                    onPressed: () async {
                      final name = _activePlaylistName!;
                      if (name == '__blacklist__') {
                        await _toggleBlacklist(track);
                      } else {
                        setState(() => _playlists[name]?.removeWhere((item) => item.id == track.id));
                        await _savePlaylists();
                      }
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: const Text('Удалить'),
                    style: TextButton.styleFrom(foregroundColor: Colors.redAccent, visualDensity: VisualDensity.compact),
                  ),
                IconButton(
                  tooltip: favorite ? 'Убрать из избранного' : 'В избранное',
                  onPressed: () => _toggleFavorite(track),
                  icon: Icon(favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: favorite ? const Color(0xFFEE83A5) : Colors.white38),
                ),
                if (!_playlistSelectionMode)
                  IconButton(
                    tooltip: 'Действия с треком',
                    onPressed: () => _showTrackActions(track),
                    icon: const Icon(Icons.more_horiz_rounded, color: Colors.white54),
                  ),
                if (!_playlistSelectionMode) ...[
                  IconButton(tooltip: 'Добавить в плейлист', onPressed: () => _addToPlaylist(track), icon: const Icon(Icons.playlist_add_rounded, color: Colors.white54)),
                  Icon(current && _isPlaying ? Icons.equalizer_rounded : Icons.play_circle_outline_rounded, color: _accent),
                ],
              ]),
            ),
          ),
        );
      }).toList();

    if (reorderPlaylistName == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showCatalogHeader && _selectedTab == 1 && _catalogMode == 0) ...[
            _catalogDetailHeader(),
            _catalogBatchActions(tracks),
          ],
          ...rows,
          if (tracks.length > visibleTracks.length)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: OutlinedButton.icon(
                  onPressed: () => setState(() {
                    _trackListVisibleLimit = (_trackListVisibleLimit + 12)
                        .clamp(0, tracks.length)
                        .toInt();
                  }),
                  icon: const Icon(Icons.expand_more_rounded),
                  label: Text('Показать ещё (${tracks.length - visibleTracks.length})'),
                ),
              ),
            ),
        ],
      );
    }
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: true,
      itemCount: rows.length,
      onReorderItem: (oldIndex, newIndex) {
        _reorderPlaylistTracks(reorderPlaylistName, oldIndex, newIndex);
      },
      itemBuilder: (context, index) => rows[index],
    );
  }

  Widget _miniPlayer() {
    final track = _currentTrack;
    if (track == null) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth < 760;
      final trackInfo = InkWell(
        onTap: _openSongScreen,
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: SizedBox(
              width: 56,
              height: 56,
              child: track.image.isNotEmpty
                  ? Image.network(track.image, fit: BoxFit.cover,
                    cacheWidth: 144,
                    cacheHeight: 144,
                      errorBuilder: (context, error, stack) => _coverPlaceholder())
                  : _coverPlaceholder(),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
              Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Color(0xFF938E85))),
            ],
          )),
        ]),
      );

      return Container(
        margin: EdgeInsets.fromLTRB(compact ? 9 : 16, 8, compact ? 9 : 16, 8),
        decoration: BoxDecoration(
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF24111F), Color(0xFF120E18)]),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: _accent.withValues(alpha: .28), width: .9),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .24), blurRadius: 24, offset: const Offset(0, 7))],
        ),
        padding: EdgeInsets.fromLTRB(compact ? 8 : 18, 10, compact ? 8 : 18, 7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            if (compact)
              Expanded(child: trackInfo)
            else
              SizedBox(width: 242, child: trackInfo),
            if (!compact) ...[
              IconButton(
                tooltip: 'В избранное',
                onPressed: () => _toggleFavorite(track),
                icon: Icon(
                  _isFavorite(track) ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  size: 17,
                  color: _isFavorite(track) ? _accent : const Color(0xFF938E85),
                ),
              ),
              IconButton(
                tooltip: 'Действия с треком',
                onPressed: () => _showTrackActions(track),
                icon: const Icon(Icons.more_horiz_rounded, size: 23),
              ),
              const Spacer(),
            ],
            if (!compact) ...[
              IconButton(
                tooltip: 'Перемешать',
                onPressed: () => _setShuffle(!_shuffle),
                icon: Icon(Icons.shuffle_rounded, size: 17,
                  color: _shuffle ? _accent : const Color(0xFF938E85)),
              ),
              IconButton(
                tooltip: 'Очередь воспроизведения · ${_queue.length} треков',
                visualDensity: VisualDensity.compact,
                onPressed: _openQueueSheet,
                icon: const Icon(Icons.queue_music_rounded, size: 22),
              ),
            ],
            IconButton(
              tooltip: 'Предыдущий трек',
              visualDensity: VisualDensity.compact,
              onPressed: _playPrevious,
              icon: const Icon(Icons.skip_previous_rounded, size: 21),
            ),
            IconButton(
              tooltip: _isPlaying ? 'Пауза' : 'Воспроизвести',
              visualDensity: VisualDensity.compact,
              onPressed: _togglePlayback,
              iconSize: compact ? 29 : 30,
              color: _accent,
              icon: Icon(_isPlaying ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded),
            ),
            IconButton(
              tooltip: 'Следующий трек',
              visualDensity: VisualDensity.compact,
              onPressed: _playNext,
              icon: const Icon(Icons.skip_next_rounded, size: 21),
            ),
            if (compact) IconButton(
              tooltip: 'Действия с треком',
              visualDensity: VisualDensity.compact,
              onPressed: () => _showTrackActions(track),
              icon: const Icon(Icons.more_horiz_rounded, size: 23),
            ),
            if (!compact) ...[
              IconButton(
                tooltip: 'Повтор текущего трека',
                onPressed: () {
                  setState(() { _repeatOne = !_repeatOne; if (_repeatOne) _repeatAll = false; });
                  _schedulePlaybackSessionSave();
                },
                icon: Icon(Icons.repeat_one_rounded, size: 17,
                  color: _repeatOne ? _accent : const Color(0xFF938E85)),
              ),
              IconButton(
                tooltip: 'Повтор очереди',
                onPressed: () {
                  setState(() { _repeatAll = !_repeatAll; if (_repeatAll) _repeatOne = false; });
                  _schedulePlaybackSessionSave();
                },
                icon: Icon(Icons.repeat_rounded, size: 17,
                  color: _repeatAll ? _accent : const Color(0xFF938E85)),
              ),
              const Spacer(),
              const Icon(Icons.volume_down_rounded, size: 20, color: Color(0xFF938E85)),
              SizedBox(
                width: 290,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
                    activeTrackColor: _accent,
                    thumbColor: _accent,
                    inactiveTrackColor: Colors.white12,
                  ),
                  child: Slider(
                    min: 0,
                    max: 100,
                    value: _volumePercent.toDouble(),
                    onChanged: (value) => _setVolume(value.round()),
                  ),
                ),
              ),
            ],
          ]),
          ValueListenableBuilder<Duration>(
            valueListenable: _positionNotifier,
            builder: (context, position, _) {
              final isRadio = _currentTrack?.id.startsWith('radio:') ?? false;
              if (isRadio) {
                return Row(children: [
                  SizedBox(width: compact ? 4 : 52),
                  Icon(Icons.radio_rounded, size: 13, color: _accent),
                  const SizedBox(width: 7),
                  Text('ПРЯМОЙ ЭФИР',
                    style: TextStyle(fontSize: 9, color: _accent, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
                  const Spacer(),
                  Text(_formatDuration(position),
                    style: const TextStyle(fontSize: 9, color: Color(0xFF77736C))),
                  const SizedBox(width: 5),
                ]);
              }
              final max = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
              final progress = (position.inMilliseconds / max).clamp(0.0, 1.0);
              return Row(children: [
            SizedBox(width: compact ? 4 : 52),
            Text(_formatDuration(position),
              style: const TextStyle(fontSize: 9, color: Color(0xFF77736C))),
            const SizedBox(width: 9),
            Expanded(child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 7),
                activeTrackColor: _accent,
                thumbColor: _accent,
                inactiveTrackColor: const Color(0xFF302D27),
              ),
              child: Slider(
                min: 0,
                max: 1000,
                value: progress * 1000,
                onChanged: _duration.inMilliseconds > 0
                    ? (value) => _player.seek(Duration(
                        milliseconds: (_duration.inMilliseconds * value / 1000).round()))
                    : null,
              ),
            )),
            const SizedBox(width: 9),
            Text(_formatDuration(_duration),
              style: const TextStyle(fontSize: 9, color: Color(0xFF77736C))),
            const SizedBox(width: 5),
              ]);
            },
          ),
        ]),
      );
    });
  }

  String _formatDuration(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Widget _currentPage() {
    switch (_selectedTab) {
      case 0:
        return _homePage();
      case 1:
        return _searchPage();
      case 2:
        return _libraryPage();
      case 3:
        return _profilePage();
      case 4:
        return _settingsPage();
      case 5:
        return AudioSectionPage(key: const ValueKey('radio'), accent: _accent, onPlay: _playTrack);
      default:
        return _homePage();
    }
  }

  Widget _navigationItem(int index, IconData icon, String label) {
    final selected = _selectedTab == index;
    return Tooltip(
      message: _sidebarCollapsed ? label : '',
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: _sidebarCollapsed ? 7 : 9, vertical: 2),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            dense: true,
            minLeadingWidth: 22,
            contentPadding: EdgeInsets.symmetric(horizontal: _sidebarCollapsed ? 14 : 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            selected: selected,
            selectedTileColor: _accent.withValues(alpha: .14),
            leading: Icon(icon, size: 19, color: selected ? _accent : const Color(0xFF91A0B0)),
            title: _sidebarCollapsed ? null : Text(label, style: TextStyle(
              fontSize: 12,
              color: selected ? Colors.white : const Color(0xFFB2BECC),
              fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
            )),
            onTap: () {
              if (index == 1 &&
                  (_catalogDetailArtist != null || _catalogDetailAlbum != null)) {
                _closeArtistPage();
                return;
              }
              setState(() {
               _selectedTab = index;
               if (index == 2) {
                 _activePlaylistName = null;
                 _playlistSelectionMode = false;
                 _selectedPlaylistTrackIds.clear();
                 _librarySearchQuery = '';
                 _librarySearchController.clear();
               }
              });
            },
          ),
        ),
      ),
    );
  }

  Widget _desktopSidebar() => Container(
        width: _sidebarCollapsed ? 66 : _sidebarWidth,
        decoration: const BoxDecoration(
          color: Color(0xFF090F17),
          border: Border(right: BorderSide(color: Color(0xFF253140), width: .8)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 16),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: _sidebarCollapsed ? 8 : 14),
            child: Row(
              mainAxisAlignment: _sidebarCollapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                if (!_sidebarCollapsed) ...[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _accent.withValues(alpha: .13),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: _accent.withValues(alpha: .18)),
                    ),
                    child: Icon(Icons.graphic_eq_rounded, color: _accent, size: 20),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('MUSIC ONE', style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w900, letterSpacing: 1.2))),
                  IconButton(
                    tooltip: 'Свернуть панель',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() => _sidebarCollapsed = true);
                      _saveAppearance();
                    },
                    icon: const Icon(Icons.chevron_left_rounded, color: Colors.white54),
                  ),
                ] else
                  IconButton(
                    tooltip: 'Развернуть панель',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() => _sidebarCollapsed = false);
                      _saveAppearance();
                    },
                    icon: Icon(Icons.graphic_eq_rounded, color: _accent, size: 21),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 25),
          if (!_sidebarCollapsed)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text('МЕНЮ', style: TextStyle(
                color: Color(0xFF687267), fontSize: 9,
                letterSpacing: 1.6, fontWeight: FontWeight.w800,
              )),
            ),
          _navigationItem(0, Icons.home_rounded, 'Главная'),
          _navigationItem(1, Icons.search_rounded, 'Поиск'),
          _navigationItem(2, Icons.library_music_outlined, 'Моя медиатека'),
          if (!_sidebarCollapsed)
            const Padding(padding: EdgeInsets.fromLTRB(20, 20, 20, 7),
              child: Text('РАДИО', style: TextStyle(
                color: Color(0xFF77736C), fontSize: 9, letterSpacing: 1.5, fontWeight: FontWeight.w800))),
          _navigationItem(5, Icons.radio_outlined, 'Радио'),
          const Spacer(),
          _navigationItem(4, Icons.settings_outlined, 'Настройки'),
          const SizedBox(height: 15),
        ]),
      );

  Widget _mobileNavigationItem(int index, IconData icon, String label) {
    final selected = _selectedTab == index;
    return Expanded(
      child: InkWell(
        onTap: () {
          if (index == 1 && (_catalogDetailArtist != null || _catalogDetailAlbum != null)) {
            _closeArtistPage();
            return;
          }
          setState(() {
            _selectedTab = index;
            if (index == 2) {
              _activePlaylistName = null;
              _playlistSelectionMode = false;
              _selectedPlaylistTrackIds.clear();
              _librarySearchQuery = '';
              _librarySearchController.clear();
            }
          });
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
              decoration: BoxDecoration(
                color: selected ? _accent.withValues(alpha: .15) : Colors.transparent,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(icon, size: 21, color: selected ? _accent : const Color(0xFF9AA8B7)),
            ),
            const SizedBox(height: 3),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                color: selected ? Colors.white : const Color(0xFF9AA8B7))),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
        final desktop = defaultTargetPlatform != TargetPlatform.android && constraints.maxWidth >= 760;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(_uiScale)),
          child: Scaffold(
          backgroundColor: const Color(0xFF080B10),
          body: Container(
            decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF080B10), Color(0xFF0C131C), Color(0xFF080B10)])),
            child: SafeArea(child: Column(children: [
            Expanded(child: Row(children: [
              if (desktop) _desktopSidebar(),
              Expanded(child: Column(children: [
                _header(),
                Expanded(child: _currentPage()),
              ])),
            ])),
            if (desktop) _miniPlayer(),
          ]))),
          bottomNavigationBar: desktop ? null : Column(mainAxisSize: MainAxisSize.min, children: [
            _miniPlayer(),
            SafeArea(
              top: false,
              child: Container(
                height: 64,
                decoration: const BoxDecoration(
                  color: Color(0xFF0D141D),
                  border: Border(top: BorderSide(color: Color(0xFF253140), width: .7)),
                ),
                child: Row(children: [
                  _mobileNavigationItem(0, Icons.home_outlined, 'Главная'),
                  _mobileNavigationItem(1, Icons.search_rounded, 'Поиск'),
                  _mobileNavigationItem(2, Icons.library_music_outlined, 'Медиатека'),
                  _mobileNavigationItem(3, Icons.person_outline_rounded, 'Профиль'),
                  _mobileNavigationItem(5, Icons.radio_outlined, 'Радио'),
                ]),
              ),
            ),
          ]),
        ));
      });

}

class SongScreen extends StatefulWidget {
  final MusicTrack track;
  final MusicTrack Function() getCurrentTrack;
  final AudioPlayer player;
  final List<MusicTrack> queue;
  final Duration Function() getPosition;
  final Duration Function() getDuration;
  final bool Function() isPlaying;
  final int volumePercent;
  final Future<void> Function(int) onVolumeChanged;
  final Future<void> Function() onPlayPause;
  final Future<void> Function() onNext;
  final Future<void> Function() onPrevious;
  final Future<void> Function(Duration) onSeek;
  final Future<void> Function(MusicTrack) onSelectQueueTrack;
  final ValueChanged<MusicTrack> onRemoveQueueTrack;
  final void Function(int, int) onReorderQueue;
  final VoidCallback onClearQueue;
  final ValueChanged<int> onSleepTimerChanged;
  final DateTime? sleepTimerEnd;
  final bool sleepAfterCurrentTrack;
  final Color accent;
  final Color background;
  final bool shuffle;
  final bool repeatOne;
  final bool repeatAll;
  final ValueChanged<bool> onShuffleChanged;
  final ValueChanged<bool> onRepeatChanged;
  final ValueChanged<bool> onRepeatAllChanged;
  final ValueChanged<MusicTrack> onOpenArtist;
  final ValueChanged<MusicTrack> onOpenAlbum;
  final bool Function(MusicTrack) isFavorite;
  final Future<void> Function(MusicTrack) onToggleFavorite;
  final Future<void> Function(MusicTrack) onMoreActions;

  const SongScreen({
    super.key,
    required this.track,
    required this.getCurrentTrack,
    required this.player,
    required this.queue,
    required this.getPosition,
    required this.getDuration,
    required this.isPlaying,
    required this.volumePercent,
    required this.onVolumeChanged,
    required this.onPlayPause,
    required this.onNext,
    required this.onPrevious,
    required this.onSeek,
    required this.onSelectQueueTrack,
    required this.onRemoveQueueTrack,
    required this.onReorderQueue,
    required this.onClearQueue,
    required this.onSleepTimerChanged,
    required this.sleepTimerEnd,
    required this.sleepAfterCurrentTrack,
    required this.accent,
    required this.background,
    required this.shuffle,
    required this.repeatOne,
    required this.repeatAll,
    required this.onShuffleChanged,
    required this.onRepeatChanged,
    required this.onRepeatAllChanged,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onMoreActions,
  });

  @override
  State<SongScreen> createState() => _SongScreenState();
}

class _SongScreenState extends State<SongScreen> {
  bool _showCover = true;
  bool _showLyrics = false;
  bool _showVideo = false;
  bool _showArtist = true;
  bool _showQueue = true;
  late int _volume;
  late bool _shuffle;
  late bool _repeat;
  late bool _repeatAll;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  String? _lastTrackId;
  Timer? _timer;
  final LyricsService _lyricsService = LyricsService();
  final ScrollController _lyricsScrollController = ScrollController();
  TrackLyrics? _lyrics;
  List<LyricsLine> _timedLyricsLines = const <LyricsLine>[];
  bool _lyricsLoading = false;
  String? _lyricsError;
  int _lyricsRequestId = 0;
  int _lastActiveLyricsIndex = -2;

  @override
  void initState() {
    super.initState();
    _volume = widget.volumePercent;
    _shuffle = widget.shuffle;
    _repeat = widget.repeatOne;
    _repeatAll = widget.repeatAll;
    _lastTrackId = widget.getCurrentTrack().id;
    _loadDisplaySettings();
    _sync();
    _timer = Timer.periodic(const Duration(milliseconds: 350), (_) => _sync());
  }

  void _sync() {
    if (!mounted) return;
    final position = widget.getPosition();
    final duration = widget.getDuration();
    final playing = widget.isPlaying();
    final trackId = widget.getCurrentTrack().id;
    final trackChanged = trackId != _lastTrackId;
    if (position == _position && duration == _duration && playing == _playing && !trackChanged) return;
    setState(() {
      _position = position;
      _duration = duration;
      _playing = playing;
      _lastTrackId = trackId;
    });
    if (trackChanged && _showLyrics) _loadLyrics();
    final activeIndex = activeLyricsLineIndex(_timedLyricsLines, position);
    if (activeIndex != _lastActiveLyricsIndex) {
      _lastActiveLyricsIndex = activeIndex;
      if (activeIndex >= 0 && _lyricsScrollController.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_lyricsScrollController.hasClients) return;
          final target = (activeIndex * 54.0)
              .clamp(0.0, _lyricsScrollController.position.maxScrollExtent)
              .toDouble();
          _lyricsScrollController.animateTo(
            target,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOut,
          );
        });
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lyricsScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadDisplaySettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _showCover = prefs.getBool('music_one_player_show_cover') ?? true;
        _showLyrics = prefs.getBool('music_one_player_show_lyrics') ?? false;
        _showVideo = prefs.getBool('music_one_player_show_video') ?? false;
        _showArtist = prefs.getBool('music_one_player_show_artist') ?? true;
        _showQueue = prefs.getBool('music_one_player_show_queue') ?? true;
      });
      if (_showLyrics) _loadLyrics();
    } catch (_) {}
  }

  Future<void> _saveDisplaySettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('music_one_player_show_cover', _showCover);
      await prefs.setBool('music_one_player_show_lyrics', _showLyrics);
      await prefs.setBool('music_one_player_show_video', _showVideo);
      await prefs.setBool('music_one_player_show_artist', _showArtist);
      await prefs.setBool('music_one_player_show_queue', _showQueue);
      for (final key in const ['music_one_player_show_cover', 'music_one_player_show_lyrics', 'music_one_player_show_video', 'music_one_player_show_artist', 'music_one_player_show_queue']) {
        await AccountService.markDirty(key);
      }
    } catch (_) {}
  }

  Future<void> _loadLyrics() async {
    final requestId = ++_lyricsRequestId;
    final track = widget.getCurrentTrack();
    setState(() {
      _lyricsLoading = true;
      _lyricsError = null;
      _lyrics = null;
      _timedLyricsLines = const <LyricsLine>[];
      _lastActiveLyricsIndex = -2;
    });
    try {
      final result = await _lyricsService.getLyrics(
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationSeconds: track.duration,
      );
      if (!mounted || requestId != _lyricsRequestId ||
          widget.getCurrentTrack().id != track.id) {
        return;
      }
      // Parse and sort synchronized lyrics once per track, not on every
      // 350 ms player update or widget rebuild.
      final lines = result?.timedLines ?? const <LyricsLine>[];
      setState(() {
        _lyrics = result;
        _timedLyricsLines = lines;
        _lyricsLoading = false;
      });
      final activeIndex = activeLyricsLineIndex(lines, widget.getPosition());
      _lastActiveLyricsIndex = activeIndex;
      if (activeIndex >= 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_lyricsScrollController.hasClients) return;
          final target = (activeIndex * 54.0)
              .clamp(0.0, _lyricsScrollController.position.maxScrollExtent)
              .toDouble();
          _lyricsScrollController.jumpTo(target);
        });
      }
    } catch (_) {
      if (!mounted || requestId != _lyricsRequestId) return;
      setState(() {
        _lyricsError = 'Не удалось загрузить текст. Проверь подключение и попробуй ещё раз.';
        _lyricsLoading = false;
      });
    }
  }

  Widget _lyricsPanel() {
    final lyrics = _lyrics;
    final timedLines = _timedLyricsLines;
    final activeIndex = activeLyricsLineIndex(timedLines, _position);
    final activeCharacterIndex = activeLyricsCharacterIndex(
      timedLines,
      _position,
      trackDuration: _duration,
    );
    Widget message(String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Text(value, style: const TextStyle(color: Colors.white60, fontSize: 13)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('ТЕКСТ ПЕСНИ', style: TextStyle(
                fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w900,
              )),
            ),
            IconButton(
              tooltip: 'Обновить текст песни',
              onPressed: _lyricsLoading ? null : _loadLyrics,
              icon: const Icon(Icons.refresh_rounded, color: Colors.white60, size: 19),
            ),
          ],
        ),
        if (_lyricsLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_lyricsError != null)
          message(_lyricsError!)
        else if (lyrics == null)
          message('Текст для этой композиции не найден в LRCLIB.')
        else if (lyrics.instrumental)
          message('Эта композиция отмечена как инструментальная.')
        else if (timedLines.isNotEmpty)
          SizedBox(
            height: 270,
            child: ListView.builder(
              controller: _lyricsScrollController,
              itemExtent: 54,
              itemCount: timedLines.length,
              itemBuilder: (context, index) {
                final isActive = index == activeIndex;
                final runes = timedLines[index].text.runes.toList();
                final baseColor = index < activeIndex
                    ? Colors.white38
                    : Colors.white24;
                return Center(
                  child: Text.rich(
                    TextSpan(
                      style: TextStyle(
                        color: isActive ? Colors.white54 : baseColor,
                        fontSize: isActive ? 17 : 14,
                        fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
                        height: 1.25,
                      ),
                      children: List.generate(runes.length, (characterIndex) {
                        final hasBeenSung = isActive &&
                            characterIndex <= activeCharacterIndex;
                        return TextSpan(
                          text: String.fromCharCode(runes[characterIndex]),
                          style: TextStyle(
                            color: hasBeenSung
                                ? widget.accent
                                : isActive
                                    ? Colors.white54
                                    : baseColor,
                          ),
                        );
                      }),
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              },
            ),
          )
        else if (lyrics.plainLyrics.trim().isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 270),
            child: SingleChildScrollView(
              child: SelectableText(
                lyrics.plainLyrics,
                style: const TextStyle(color: Colors.white70, fontSize: 14, height: 1.8),
              ),
            ),
          )
        else
          message('Для этой композиции пока нет доступного текста.'),
        const SizedBox(height: 6),
        const Text('Источник текстов: LRCLIB',
          style: TextStyle(color: Colors.white30, fontSize: 10)),
      ],
    );
  }

  String _time(Duration value) =>
      '${value.inMinutes}:${value.inSeconds.remainder(60).toString().padLeft(2, '0')}';

  Widget _setting(String title, bool value, ValueChanged<bool> onChanged) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title, style: const TextStyle(fontSize: 14)),
        value: value,
        activeThumbColor: widget.accent,
        onChanged: onChanged,
      );

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171A19),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            22, 20, 22, MediaQuery.of(context).viewInsets.bottom + 28,
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'НАСТРОЙКА ПЛЕЕРА',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.4),
            ),
            const SizedBox(height: 12),
            _setting('Обложка альбома', _showCover, (v) { setSheetState(() => _showCover = v); _saveDisplaySettings(); }),
            _setting('Текст песни', _showLyrics, (v) {
              setSheetState(() => _showLyrics = v);
              _saveDisplaySettings();
              if (v) _loadLyrics();
            }),
            _setting('Видеоклип', _showVideo, (v) { setSheetState(() => _showVideo = v); _saveDisplaySettings(); }),
            _setting('Информация об исполнителе', _showArtist, (v) { setSheetState(() => _showArtist = v); _saveDisplaySettings(); }),
            _setting('Очередь воспроизведения', _showQueue, (v) { setSheetState(() => _showQueue = v); _saveDisplaySettings(); }),
            const Divider(color: Colors.white12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bedtime_outlined, color: Colors.white70),
              title: const Text('Таймер сна', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                widget.sleepAfterCurrentTrack
                    ? 'Остановится после текущего трека'
                    : widget.sleepTimerEnd == null
                        ? 'Музыка будет остановлена по таймеру'
                        : 'Остановит музыку в ${widget.sleepTimerEnd!.hour.toString().padLeft(2, '0')}:${widget.sleepTimerEnd!.minute.toString().padLeft(2, '0')}',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              onTap: _openSleepTimer,
            ),
          ]),
        ),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _openCustomSleepTimer() async {
    final controller = TextEditingController();
    final minutes = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF20231F),
        title: const Text('Свой таймер сна'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Минуты',
            hintText: 'Например, 75',
            helperText: 'От 1 до 720 минут',
          ),
          onSubmitted: (value) {
            final parsed = parseSleepTimerMinutes(value);
            if (parsed != null) {
              Navigator.pop(dialogContext, parsed);
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = parseSleepTimerMinutes(controller.text);
              if (parsed != null) {
                Navigator.pop(dialogContext, parsed);
              }
            },
            child: const Text('Запустить'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (minutes != null) widget.onSleepTimerChanged(minutes);
  }

  void _openSleepTimer() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF20231F),
        title: const Text('Таймер сна'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.skip_next_rounded),
              title: const Text('После текущего трека'),
              onTap: () {
                Navigator.pop(dialogContext);
                widget.onSleepTimerChanged(-1);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Указать своё время'),
              onTap: () {
                Navigator.pop(dialogContext);
                _openCustomSleepTimer();
              },
            ),
            const Divider(color: Colors.white12),
            for (final minutes in [5, 10, 15, 20, 30, 45, 60, 90, 120, 180])
              ListTile(
                title: Text('$minutes минут'),
                onTap: () {
                  Navigator.pop(dialogContext);
                  widget.onSleepTimerChanged(minutes);
                },
              ),
            if (widget.sleepTimerEnd != null || widget.sleepAfterCurrentTrack)
              ListTile(
                leading: const Icon(Icons.timer_off_outlined),
                title: const Text('Отключить таймер'),
                onTap: () {
                  Navigator.pop(dialogContext);
                  widget.onSleepTimerChanged(0);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _cover({double size = 340}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: widget.accent.withValues(alpha: 0.13),
            blurRadius: 42,
            spreadRadius: 2,
          ),
          const BoxShadow(
            color: Colors.black45,
            blurRadius: 24,
            offset: Offset(0, 16),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: widget.getCurrentTrack().image.isNotEmpty
            ? Image.network(
                widget.getCurrentTrack().image,
                fit: BoxFit.cover,
                    cacheWidth: 768,
                    cacheHeight: 768,
                errorBuilder: (context, error, stackTrace) => _coverFallback(),
              )
              : _coverFallback(),
          ),
          Positioned(
            right: 12, top: 12,
            child: Material(
              color: Colors.black.withValues(alpha: .58),
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: widget.isFavorite(widget.getCurrentTrack()) ? 'Убрать из медиатеки' : 'Нравится — добавить в медиатеку',
                onPressed: () async {
                  await widget.onToggleFavorite(widget.getCurrentTrack());
                  if (mounted) setState(() {});
                },
                icon: Icon(widget.isFavorite(widget.getCurrentTrack()) ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: widget.isFavorite(widget.getCurrentTrack()) ? const Color(0xFFFF759D) : Colors.white, size: 25),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _coverFallback() => Container(
        color: const Color(0xFF252B28),
        child: Icon(Icons.music_note_rounded, color: widget.accent, size: 82),
      );

  Widget _transportButton(
    IconData icon, {
    required VoidCallback onPressed,
    double size = 25,
    Color? color,
    String? tooltip,
  }) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: size,
      color: color ?? Colors.white70,
      splashRadius: 25,
      icon: Icon(icon),
    );
  }

  Widget _playerControls() {
    final isRadio = widget.getCurrentTrack().id.startsWith('radio:');
    final max = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final value = _position.inMilliseconds.clamp(0, max).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(
          widget.getCurrentTrack().title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 29, height: 1.18, fontWeight: FontWeight.w900),
        )),
            IconButton(
              tooltip: 'Действия с треком',
              onPressed: () async {
                await widget.onMoreActions(widget.getCurrentTrack());
                if (mounted) setState(() {});
              },
              icon: const Icon(Icons.more_horiz_rounded, size: 27),
              color: Colors.white70,
            ),
          ],
        ),
        if (_showArtist) ...[
          const SizedBox(height: 9),
          InkWell(
            onTap: () => widget.onOpenArtist(widget.getCurrentTrack()),
            child: Text(
              widget.getCurrentTrack().artist,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: widget.accent, fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          if (widget.getCurrentTrack().album.trim().isNotEmpty) ...[
            const SizedBox(height: 5),
            InkWell(
              onTap: () => widget.onOpenAlbum(widget.getCurrentTrack()),
              child: Text(widget.getCurrentTrack().album,
                textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ),
          ],
        ],
        const SizedBox(height: 22),
        if (isRadio) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              minHeight: 5,
              backgroundColor: Colors.white12,
              color: widget.accent,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 9, left: 5, right: 5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('ПРЯМОЙ ЭФИР', style: TextStyle(color: widget.accent, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
                Text(_time(widget.getPosition()), style: const TextStyle(color: Colors.white60, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ] else ...[
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: widget.accent,
              thumbColor: widget.accent,
              inactiveTrackColor: Colors.white12,
              trackHeight: 7,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
              overlayColor: widget.accent.withValues(alpha: 0.16),
            ),
            child: Slider(
              padding: EdgeInsets.zero,
              min: 0,
              max: max.toDouble(),
              value: value,
              onChanged: _duration.inMilliseconds > 0
                  ? (v) => widget.onSeek(Duration(milliseconds: v.round()))
                  : null,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_time(_position), style: const TextStyle(color: Colors.white60, fontSize: 12, fontWeight: FontWeight.w600)),
                Text(_time(_duration), style: const TextStyle(color: Colors.white60, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _transportButton(
              Icons.shuffle_rounded,
              onPressed: () {
                setState(() => _shuffle = !_shuffle);
                widget.onShuffleChanged(_shuffle);
              },
              color: _shuffle ? widget.accent : Colors.white54,
              tooltip: 'Перемешивание',
            ),
            const SizedBox(width: 8),
            _transportButton(Icons.skip_previous_rounded, onPressed: widget.onPrevious, size: 36, tooltip: 'Предыдущий трек'),
            const SizedBox(width: 10),
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: widget.accent.withValues(alpha: 0.22), blurRadius: 26, spreadRadius: 2),
                ],
              ),
              child: IconButton(
                onPressed: widget.onPlayPause,
                iconSize: 70,
                color: widget.accent,
                splashRadius: 42,
                tooltip: _playing ? 'Пауза' : 'Воспроизвести',
                icon: Icon(_playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded),
              ),
            ),
            const SizedBox(width: 10),
            _transportButton(Icons.skip_next_rounded, onPressed: widget.onNext, size: 36, tooltip: 'Следующий трек'),
            const SizedBox(width: 8),
            _transportButton(
              Icons.repeat_one_rounded,
              onPressed: () {
                setState(() {
                  _repeat = !_repeat;
                  if (_repeat) _repeatAll = false;
                });
                widget.onRepeatChanged(_repeat);
              },
              color: _repeat ? widget.accent : Colors.white54,
              tooltip: 'Повтор трека',
            ),
            _transportButton(
              Icons.repeat_rounded,
              onPressed: () {
                setState(() {
                  _repeatAll = !_repeatAll;
                  if (_repeatAll) _repeat = false;
                });
                widget.onRepeatAllChanged(_repeatAll);
              },
              color: _repeatAll ? widget.accent : Colors.white54,
              tooltip: 'Повтор всей очереди',
            ),
          ],
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Icon(Icons.volume_down_rounded, color: Colors.white54, size: 19),
            const SizedBox(width: 10),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: widget.accent,
                  thumbColor: widget.accent,
                  inactiveTrackColor: Colors.white12,
                  trackHeight: 3,
                ),
                child: Slider(
                  min: 0,
                  max: 100,
                  divisions: 100,
                  value: _volume.clamp(0, 100).toDouble(),
                  onChanged: (v) {
                    final exact = v.round();
                    setState(() => _volume = exact);
                    widget.onVolumeChanged(exact);
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 42,
              child: Text('$_volume%', textAlign: TextAlign.end, style: const TextStyle(color: Colors.white54, fontSize: 11)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _queuePanel() {
    if (widget.queue.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(18),
        child: Text('Очередь пока пуста', style: TextStyle(color: Colors.white54)),
      );
    }
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: widget.queue.length,
      onReorderItem: (oldIndex, newIndex) {
        widget.onReorderQueue(oldIndex, newIndex);
        setState(() {});
      },
      itemBuilder: (context, index) {
        final item = widget.queue[index];
        final active = item.id == widget.getCurrentTrack().id;
        return Material(
          key: ValueKey(item.id),
          color: active ? widget.accent.withValues(alpha: 0.09) : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          child: ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            leading: ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 5),
                child: Icon(Icons.drag_indicator_rounded, color: Colors.white38),
              ),
            ),
            title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: active ? FontWeight.w800 : FontWeight.w500)),
            subtitle: Text(item.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white54)),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (active) Icon(Icons.equalizer_rounded, color: widget.accent)
                else IconButton(
                  tooltip: 'Убрать из очереди',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    widget.onRemoveQueueTrack(item);
                    setState(() {});
                  },
                  icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 19),
                ),
              ],
            ),
            onTap: () => widget.onSelectQueueTrack(item),
          ),
        );
      },
    );
  }

  Widget _panel({required Widget child, EdgeInsets padding = const EdgeInsets.all(18)}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xFF151E29).withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.055)),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: widget.background,
      body: Stack(
        children: [
          Positioned(
            top: -180,
            right: -130,
            child: IgnorePointer(
              child: Container(
                width: 430,
                height: 430,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.accent.withValues(alpha: 0.075),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -220,
            left: -160,
            child: IgnorePointer(
              child: Container(
                width: 480,
                height: 480,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.accent.withValues(alpha: 0.045),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        iconSize: 30,
                        tooltip: 'Свернуть плеер',
                      ),
                      const Spacer(),
                      Column(
                        children: [
                          const Text('СЕЙЧАС ИГРАЕТ', style: TextStyle(fontSize: 10, color: Colors.white54, letterSpacing: 2, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 3),
                          Text('MUSIC ONE', style: TextStyle(fontSize: 11, color: widget.accent, letterSpacing: 2, fontWeight: FontWeight.w900)),
                        ],
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: _openSettings,
                        icon: const Icon(Icons.tune_rounded),
                        tooltip: 'Настройки плеера',
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 850;
                      final artwork = _showCover ? _cover(size: wide ? 390 : 320) : const SizedBox.shrink();
                      final controls = _playerControls();
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1180),
                            child: Column(
                              children: [
                                if (wide)
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      if (_showCover) Expanded(child: Center(child: artwork)),
                                      Expanded(
                                        child: Padding(
                                          padding: EdgeInsets.only(left: _showCover ? 48 : 0),
                                          child: _panel(child: controls, padding: const EdgeInsets.fromLTRB(28, 32, 28, 24)),
                                        ),
                                      ),
                                    ],
                                  )
                                else ...[
                                  if (_showCover) Center(child: artwork),
                                  const SizedBox(height: 30),
                                  _panel(child: controls, padding: const EdgeInsets.fromLTRB(12, 26, 12, 18)),
                                ],
                                if (_showQueue) ...[
                                  const SizedBox(height: 24),
                                  _panel(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Expanded(
                                              child: Row(
                                                children: [
                                                  Icon(Icons.queue_music_rounded, color: Color(0xFFD7FF3F), size: 19),
                                                  SizedBox(width: 9),
                                                  Text('Далее в очереди', style: TextStyle(fontSize: 15, letterSpacing: .2, fontWeight: FontWeight.w800)),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            IconButton(
                                              tooltip: 'Очистить очередь',
                                              visualDensity: VisualDensity.compact,
                                              onPressed: widget.onClearQueue,
                                              icon: const Icon(Icons.clear_all_rounded, color: Colors.white54, size: 20),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                        _queuePanel(),
                                      ],
                                    ),
                                  ),
                                ],
                                if (_showLyrics || _showVideo) ...[
                                  const SizedBox(height: 18),
                                  _panel(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        if (_showLyrics) ...[
                                          _lyricsPanel(),
                                        ],
                                        if (_showVideo) ...[
                                          if (_showLyrics) const SizedBox(height: 18),
                                          const Text('ВИДЕО', style: TextStyle(fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w900)),
                                          const SizedBox(height: 8),
                                          const Text('Видеоклип для этой композиции пока не подключён.', style: TextStyle(color: Colors.white54, fontSize: 13)),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
