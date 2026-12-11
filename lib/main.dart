import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:palette_generator/palette_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';

import 'lyrics_service.dart';
import 'recommendation_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MusicOneApp());
}

const String jamendoClientId = '426dc8d5';
const Color defaultAccent = Color(0xFFD7FF3F);

class MusicTrack {
  final String id;
  final String title;
  final String artist;
  final String album;
  final String image;
  final String audio;
  final String license;
  final String shareUrl;
  final int duration;

  const MusicTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.image,
    required this.audio,
    required this.license,
    required this.shareUrl,
    required this.duration,
  });

  factory MusicTrack.fromJson(Map<String, dynamic> json) => MusicTrack(
        id: json['id']?.toString() ?? '',
        title: json['name']?.toString() ?? 'Без названия',
        artist: json['artist_name']?.toString() ?? 'Неизвестный исполнитель',
        album: json['album_name']?.toString() ?? '',
        image: json['image']?.toString() ?? '',
        audio: json['audio']?.toString() ?? '',
        license: json['license_ccurl']?.toString() ?? '',
        shareUrl: json['shareurl']?.toString() ?? '',
        duration: int.tryParse(json['duration']?.toString() ?? '') ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': title,
        'artist_name': artist,
        'album_name': album,
        'image': image,
        'audio': audio,
        'license_ccurl': license,
        'shareurl': shareUrl,
        'duration': duration,
      };
}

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

  for (final sourceLine in raw.replaceFirst('\uFEFF', '').split(RegExp(r'\\r?\\n'))) {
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
      title = segment.isEmpty ? 'Без названия' : Uri.decodeComponent(segment);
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
  const MusicArtist({required this.id, required this.name, required this.image});
  factory MusicArtist.fromJson(Map<String, dynamic> json) => MusicArtist(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? 'Неизвестный исполнитель',
    image: json['image']?.toString() ?? '',
  );
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'image': image};
}

class MusicAlbum {
  final String id;
  final String name;
  final String artist;
  final String image;
  const MusicAlbum({required this.id, required this.name, required this.artist, required this.image});
  factory MusicAlbum.fromJson(Map<String, dynamic> json) => MusicAlbum(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? 'Без названия',
    artist: json['artist_name']?.toString() ?? 'Неизвестный исполнитель',
    image: json['image']?.toString() ?? '',
  );
}

class JamendoService {
  static final http.Client _client = http.Client();
  static const String _baseUrl = 'https://api.jamendo.com/v3.0/tracks/';
  static const String _apiRoot = 'https://api.jamendo.com/v3.0/';

  Future<List<MusicTrack>> getPopular() => _request({
        'order': 'popularity_week',
        'limit': '30',
      });

  Future<List<MusicTrack>> search(String query) => _request({
        'search': query,
        'limit': '40',
        'order': 'relevance',
      });

  Future<List<MusicTrack>> getGenreRecommendations(List<String> genres) async {
    final batches = await Future.wait(
      genres.take(4).map((genre) async {
        try {
          return await search(genre);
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
            return await getArtistTracks(artist.id);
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
    final rows = await _requestEndpoint('artists/', {'namesearch': query, 'limit': '30', 'hasimage': 'true'});
    return rows.map(MusicArtist.fromJson).where((item) => item.id.isNotEmpty).toList();
  }

  Future<List<MusicAlbum>> searchAlbums(String query) async {
    final rows = await _requestEndpoint('albums/', {'namesearch': query, 'limit': '30', 'order': 'popularity_week'});
    return rows.map(MusicAlbum.fromJson).where((item) => item.id.isNotEmpty).toList();
  }

  Future<List<MusicTrack>> getArtistTracks(String id) async {
    final rows = await _requestEndpoint('artists/tracks/', {'artist_id': id, 'limit': '40', 'order': 'popularity_week', 'audioformat': 'mp32'});
    return rows.map(MusicTrack.fromJson).where((item) => item.id.isNotEmpty && item.audio.isNotEmpty).toList();
  }

  Future<List<MusicTrack>> getAlbumTracks(String id) async {
    final rows = await _requestEndpoint('albums/tracks/', {'album_id': id, 'limit': '40', 'audioformat': 'mp32'});
    return rows.map(MusicTrack.fromJson).where((item) => item.id.isNotEmpty && item.audio.isNotEmpty).toList();
  }

  Future<List<Map<String, dynamic>>> _requestEndpoint(String endpoint, Map<String, String> parameters) async {
    final uri = Uri.parse('$_apiRoot$endpoint').replace(queryParameters: {
      'client_id': jamendoClientId, 'format': 'json', 'imagesize': '300', ...parameters,
    });
    final response = await _client.get(uri).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw Exception('Ошибка сервера: ${response.statusCode}');
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded['headers']?['status'] != 'success') {
      throw Exception(decoded['headers']?['error_message'] ?? 'Ошибка Jamendo API');
    }
    final rows = decoded['results'] as List<dynamic>? ?? [];
    return rows.map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }

  Future<List<MusicTrack>> _request(Map<String, String> parameters) async {
    final uri = Uri.parse(_baseUrl).replace(queryParameters: {
      'client_id': jamendoClientId,
      'format': 'json',
      'audioformat': 'mp32',
      'imagesize': '300',
      'type': 'single albumtrack',
      ...parameters,
    });

    final response = await _client.get(uri).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('Ошибка сервера: ${response.statusCode}');
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded['headers']?['status'] != 'success') {
      throw Exception(decoded['headers']?['error_message'] ?? 'Ошибка Jamendo API');
    }

    final results = decoded['results'] as List<dynamic>? ?? [];
    return results
        .map((item) => MusicTrack.fromJson(Map<String, dynamic>.from(item)))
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
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          scaffoldBackgroundColor: const Color(0xFF0D0C0A),
          colorScheme: ColorScheme.fromSeed(
            seedColor: defaultAccent,
            brightness: Brightness.dark,
            surface: const Color(0xFF171512),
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
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _librarySearchController = TextEditingController();
  final TextEditingController _playlistSearchController = TextEditingController();
  final Random _random = Random();

  List<MusicTrack> _popular = [];
  List<MusicTrack> _searchResults = [];
  List<MusicTrack> _favorites = [];
  List<MusicTrack> _recentTracks = [];
  String _librarySearchQuery = '';
  String _librarySortMode = 'custom';
  String _libraryDurationFilter = 'all';
  bool _libraryPlayableOnly = false;
  String _playlistSearchQuery = '';
  String _playlistSortMode = 'custom';
  Map<String, List<MusicTrack>> _playlists = {};
  String? _activePlaylistName;
  bool _playlistSelectionMode = false;
  final Set<String> _selectedPlaylistTrackIds = {};
  List<MusicTrack> _queue = [];
  List<MusicTrack> _personalRecommendations = [];
  List<String> _preferredGenres = [];
  List<MusicArtist> _preferredArtists = [];
  bool _recommendationsLoading = false;
  List<MusicArtist> _artistResults = [];
  List<MusicAlbum> _albumResults = [];
  int _catalogMode = 0;
  int _searchRequestId = 0;
  int _catalogRequestId = 0;
  int _recommendationRequestId = 0;
  int _popularRequestId = 0;
  List<String> _searchHistory = [];
  bool _catalogLoading = false;
  String? _catalogError;
  int _playCount = 0;
  String _themePreset = 'Graphite';
  bool _compactMode = false;
  bool _showPopularShelf = true;
  bool _showFavoritesShelf = true;
  double _sidebarWidth = 205;
  bool _sidebarCollapsed = false;
  String _displayName = 'Слушатель';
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
  DateTime _lastPositionUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);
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

  bool get _isPlaying => _playerState == PlayerState.playing;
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
      final now = DateTime.now();
      if (mounted &&
          now.difference(_lastPositionUiUpdate) >=
              const Duration(milliseconds: 500)) {
        _lastPositionUiUpdate = now;
        setState(() {});
      }
      _schedulePlaybackSessionSave();
    });
    _durationSubscription = _player.onDurationChanged.listen((value) {
      if (mounted) setState(() => _duration = value);
    });
    _completeSubscription = _player.onPlayerComplete.listen((_) async {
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
    _sessionSaveTimer?.cancel();
    _stateSubscription?.cancel();
    _positionSubscription?.cancel();
    _durationSubscription?.cancel();
    _completeSubscription?.cancel();
    _searchController.dispose();
    _librarySearchController.dispose();
    _playlistSearchController.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedAccent = prefs.getInt('music_one_accent');
      if (!mounted) return;
      setState(() {
        if (savedAccent != null) _accent = Color(savedAccent);
        _themePreset = prefs.getString('music_one_theme') ?? 'Graphite';
        _compactMode = prefs.getBool('music_one_compact') ?? false;
        _showPopularShelf = prefs.getBool('music_one_show_popular') ?? true;
        _showFavoritesShelf = prefs.getBool('music_one_show_favorites') ?? true;
        _sidebarWidth = prefs.getDouble('music_one_sidebar_width') ?? 205;
        _sidebarCollapsed = prefs.getBool('music_one_sidebar_collapsed') ?? false;
        _displayName = prefs.getString('music_one_display_name') ?? 'Слушатель';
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
      });
      await _loadPersonalRecommendations();
    } catch (_) {}
  }

  Future<void> _savePreferredGenres() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('music_one_preferred_genres', _preferredGenres);
    await _loadPersonalRecommendations();
  }

  Future<void> _loadPersonalRecommendations() async {
    final requestId = ++_recommendationRequestId;
    final genres = List<String>.from(_preferredGenres);
    final artists = List<MusicArtist>.from(_preferredArtists);
    if (genres.isEmpty && artists.isEmpty) {
      if (mounted && requestId == _recommendationRequestId) {
        setState(() {
          _personalRecommendations = [];
          _recommendationsLoading = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _recommendationsLoading = true);
    try {
      final batches = await Future.wait([
        if (genres.isNotEmpty) _service.getGenreRecommendations(genres),
        if (artists.isNotEmpty) _service.getArtistRecommendations(artists),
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
        preferredArtistNames: artists.map((artist) => artist.name),
        excludedTrackIds: excludedTrackIds,
        limit: 24,
      );
      setState(() {
        _personalRecommendations = rankedTracks;
        _recommendationsLoading = false;
      });
    } catch (_) {
      if (!mounted || requestId != _recommendationRequestId) return;
      setState(() => _recommendationsLoading = false);
    }
  }

  void _togglePreferredGenre(String genre) {
    setState(() {
      if (_preferredGenres.contains(genre)) {
        _preferredGenres.remove(genre);
      } else {
        if (_preferredGenres.length >= 4) {
          _showMessage('Выбери не больше четырёх любимых жанров.');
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
            if (restoredTrack.id.isEmpty || restoredTrack.audio.isEmpty) {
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
    } catch (_) {
      // Local history is optional; storage issues must not interrupt playback.
    }
  }

  Future<void> _confirmClearRecent() async {
    if (_recentTracks.isEmpty && _playCount == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1B1A16),
        title: const Text('Очистить историю?'),
        content: const Text('Будут удалены недавно прослушанные треки и счётчик запусков. Избранное и плейлисты останутся без изменений.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB94B4B)),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Очистить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _recentTracks.clear();
      _playCount = 0;
    });
    await _saveRecent();
    if (mounted) _showMessage('История прослушивания очищена.');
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

  Future<void> _movePlaylistTrack(String name, String trackId, int offset) async {
    final tracks = _playlists[name];
    if (tracks == null) return;
    final oldIndex = tracks.indexWhere((item) => item.id == trackId);
    final newIndex = oldIndex + offset;
    if (oldIndex < 0 || newIndex < 0 || newIndex >= tracks.length) return;
    final queueMirrorsPlaylist = _queue.length == tracks.length &&
        tracks.every((item) => _queue.any((queued) => queued.id == item.id));
    setState(() {
      final track = tracks.removeAt(oldIndex);
      tracks.insert(newIndex, track);
    });
    if (queueMirrorsPlaylist) _reorderQueue(oldIndex, newIndex);
    await _savePlaylists();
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
        setState(() { _artistResults = rows; _catalogLoading = false; });
        await _rememberSearch(clean);
      } else {
        final rows = await _service.searchAlbums(clean);
        if (!mounted || requestId != _catalogRequestId) return;
        setState(() { _albumResults = rows; _catalogLoading = false; });
        await _rememberSearch(clean);
      }
    } catch (error) {
      if (!mounted || requestId != _catalogRequestId) return;
      setState(() { _catalogLoading = false; _catalogError = error.toString(); });
    }
  }

  Future<void> _openCatalogTracks(Future<List<MusicTrack>> Function() load, String label) async {
    final requestId = ++_catalogRequestId;
    _searchRequestId++;
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
      _searching = false;
    });
    try {
      final rows = await load();
      if (!mounted || requestId != _catalogRequestId) return;
      setState(() {
        _searchResults = rows;
        _searchError = null;
        _catalogError = null;
        _catalogMode = 0;
        _catalogLoading = false;
        _selectedTab = 1;
        _searchController.text = label;
      });
      if (rows.isEmpty) _showMessage('Для этого раздела пока нет доступных треков.');
    } catch (error) {
      if (!mounted || requestId != _catalogRequestId) return;
      setState(() { _catalogLoading = false; _catalogError = error.toString(); });
      _showMessage('Не удалось загрузить треки: $error');
    }
  }

  Future<void> _search(String query) async {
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
        NetworkImage(track.image),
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
      if (track.id.isNotEmpty && track.audio.isNotEmpty) unique[track.id] = track;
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
    if (recordPlay) {
      _recentTracks.removeWhere((item) => item.id == track.id);
      _recentTracks.insert(0, track);
      _playCount++;
      _saveRecent();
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
      _duration = Duration.zero;
    });
    _updateArtworkTheme(track);
    _schedulePlaybackSessionSave();
    try {
      await _player.stop();
      await _player.setVolume(_volumePercent / 100);
      await _player.play(UrlSource(track.audio));
      await _player.setPlaybackRate(_playbackRate);
      if (resumeAt > Duration.zero) {
        await _player.seek(resumeAt);
        if (mounted) setState(() => _position = resumeAt);
      }
      // Keep the restored position until playback and seek have both
      // succeeded, so an early autosave cannot replace it with zero.
      _pendingResumePosition = Duration.zero;
      _schedulePlaybackSessionSave();
    } catch (error) {
      _showMessage('Ошибка воспроизведения: $error');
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
    if (next >= _queue.length) {
      if (!_repeatAll) return;
      next = 0;
    }
    _queueIndex = next;
    await _playTrack(_queue[next], resetQueue: false);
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
    if (_queueIndex <= 0) {
      if (_repeatAll && _queue.length > 1) {
        _queueIndex = _queue.length - 1;
      } else {
        await _player.seek(Duration.zero);
        return;
      }
    } else {
      _queueIndex--;
    }
    await _playTrack(_queue[_queueIndex], resetQueue: false);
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
                      const SizedBox(width: 8),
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
      ),
    ));
  }

  Widget _header() => const SizedBox(height: 8);

  Widget _homePage() => LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1050;
        final featured = _currentTrack ?? (_popular.isNotEmpty ? _popular.first : null);
        final featuredProgress = _duration.inMilliseconds > 0
            ? (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0)
            : 0.0;
        final tracks = _popular.take(wide ? 10 : 6).toList();
        final mixSource = <MusicTrack>[
          ..._recentTracks,
          ..._favorites,
          ..._popular,
        ];
        final seenMixIds = <String>{};
        final personalMix = mixSource
            .where((track) => seenMixIds.add(track.id))
            .take(12)
            .toList();
        final greeting = DateTime.now().hour < 12
            ? 'Доброе утро'
            : DateTime.now().hour < 18
                ? 'Добрый день'
                : 'Добрый вечер';

        Widget trackCard(MusicTrack track, {double width = 150}) => SizedBox(
              width: width,
              child: InkWell(
                onTap: () => _playOrToggleTrack(track),
                borderRadius: BorderRadius.circular(7),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    AspectRatio(
                      aspectRatio: 1,
                      child: Stack(fit: StackFit.expand, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: track.image.isNotEmpty
                              ? Image.network(track.image, fit: BoxFit.cover,
                                  errorBuilder: (context, error, stack) => _coverPlaceholder())
                              : _coverPlaceholder(),
                        ),
                        Positioned(
                          right: 8, bottom: 8,
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 160),
                            opacity: _currentTrack?.id == track.id && _isPlaying ? 1 : 0,
                            child: CircleAvatar(
                              radius: 16, backgroundColor: _accent,
                              child: const Icon(Icons.equalizer_rounded, color: Colors.black, size: 19),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 5,
                          right: 5,
                          child: Material(
                            color: Colors.black.withValues(alpha: .62),
                            shape: const CircleBorder(),
                            child: PopupMenuButton<String>(
                              tooltip: 'Действия с треком',
                              padding: EdgeInsets.zero,
                              iconSize: 18,
                              icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
                              onSelected: (action) {
                                if (action == 'next') _addNextInQueue(track);
                                if (action == 'end') _addToQueue(track);
                                if (action == 'favorite') _toggleFavorite(track);
                                if (action == 'info') _showTrackInfo(track);
                              },
                              itemBuilder: (context) => const [
                                PopupMenuItem(value: 'next', child: Text('Воспроизвести следующим')),
                                PopupMenuItem(value: 'end', child: Text('Добавить в очередь')),
                                PopupMenuItem(value: 'favorite', child: Text('В избранное')),
                                PopupMenuItem(value: 'info', child: Text('Информация о треке')),
                              ],
                            ),
                          ),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Color(0xFF9A958B))),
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
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.3),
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
                if (onShuffle != null)
                  IconButton(
                    tooltip: 'Перемешать и слушать',
                    visualDensity: VisualDensity.compact,
                    onPressed: onShuffle,
                    icon: const Icon(Icons.shuffle_rounded, size: 17),
                  ),
                if (onPlayAll != null)
                  IconButton(
                    tooltip: 'Слушать всё',
                    visualDensity: VisualDensity.compact,
                    onPressed: onPlayAll,
                    icon: Icon(Icons.play_circle_fill_rounded, color: _accent, size: 22),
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

        Widget quickTile(MusicTrack track, int index) => Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: index == 0 ? 6 : 0, left: index == 1 ? 6 : 0),
                child: Material(
                  color: const Color(0xFF211F1B),
                  borderRadius: BorderRadius.circular(5),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _playOrToggleTrack(track),
                    child: SizedBox(height: 58, child: Row(children: [
                      SizedBox(width: 58, height: 58,
                        child: track.image.isNotEmpty
                            ? Image.network(track.image, fit: BoxFit.cover,
                                errorBuilder: (context, error, stack) => _coverPlaceholder())
                            : _coverPlaceholder()),
                      const SizedBox(width: 12),
                      Expanded(child: Text(track.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
                      const SizedBox(width: 8),
                    ])),
                  ),
                ),
              ),
            );

        return ListView(
          padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 22, wide ? 34 : 18, 34),
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(child: Text('$greeting, $_displayName. Что послушаем?',
                style: TextStyle(fontSize: wide ? 34 : 27, height: 1.08,
                  fontWeight: FontWeight.w800, letterSpacing: -1.2))),
              if (_loading)
                SizedBox(width: 18, height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: _accent))
              else
                IconButton(tooltip: 'Обновить каталог', onPressed: _loadPopular,
                  icon: const Icon(Icons.refresh_rounded, color: Color(0xFFAAA49A), size: 19)),
            ]),
            const SizedBox(height: 17),
            Material(
              color: const Color(0xFF171512),
              borderRadius: BorderRadius.circular(6),
              child: InkWell(
                onTap: () => setState(() => _selectedTab = 1),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Row(children: [
                    Icon(Icons.search_rounded, color: _accent, size: 20),
                    const SizedBox(width: 11),
                    const Expanded(child: Text('Что хочешь послушать?', style: TextStyle(
                      color: Color(0xFFAAA49A), fontSize: 13))),
                    const Icon(Icons.arrow_forward_rounded, color: Colors.white38, size: 17),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 22),
            Row(children: [
              const Expanded(child: Text('СЛУШАЙ ПО НАСТРОЕНИЮ',
                style: TextStyle(color: Color(0xFF89847A), fontSize: 10,
                  fontWeight: FontWeight.w800, letterSpacing: 1.6))),
              Text('ВЫБЕРИ СВОЁ', style: TextStyle(color: _accent.withValues(alpha: .8),
                fontSize: 9, fontWeight: FontWeight.w700, letterSpacing: 1.1)),
            ]),
            const SizedBox(height: 11),
            SizedBox(
              height: 82,
              child: ListView(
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
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 9),
                      child: Material(
                        color: genre.color.withValues(alpha: .18),
                        borderRadius: BorderRadius.circular(5),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _openGenre(genre.query),
                          child: SizedBox(
                            width: 116,
                            child: Stack(children: [
                              Positioned(right: -7, bottom: -13,
                                child: Icon(genre.icon, size: 58,
                                  color: genre.color.withValues(alpha: .35))),
                              Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Icon(genre.icon, size: 19, color: _accent),
                                    Text(genre.label, maxLines: 1,
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                  ],
                                ),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 21),
            if (featured != null)
              Material(
                color: const Color(0xFF171512),
                borderRadius: BorderRadius.circular(3),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _playOrToggleTrack(featured),
                  child: Container(
                    height: wide ? 164 : 132,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white.withValues(alpha: .07)),
                      gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight,
                        colors: [Color.lerp(_accent, const Color(0xFF241B1E), .82)!, const Color(0xFF171512), const Color(0xFF11100E)]),
                    ),
                    child: Row(children: [
                      Padding(padding: const EdgeInsets.all(15), child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: SizedBox(width: wide ? 132 : 100, height: wide ? 132 : 100,
                          child: featured.image.isNotEmpty
                            ? Image.network(featured.image, fit: BoxFit.cover,
                                errorBuilder: (context, error, stack) => _coverPlaceholder())
                            : _coverPlaceholder()),
                      )),
                      Expanded(child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center, children: [
                          Text(_currentTrack == null ? 'ПОПУЛЯРНОЕ СЕЙЧАС' : 'ПРОДОЛЖИТЬ С ТОГО ЖЕ МЕСТА',
                            style: TextStyle(color: _accent, fontSize: 9, letterSpacing: 1.8, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 8),
                          Text(featured.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800, letterSpacing: -.5)),
                          const SizedBox(height: 5),
                          Text(featured.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFFAAA49A), fontSize: 12)),
                           if (_currentTrack?.id == featured.id && _duration.inMilliseconds > 0) ...[
                             const SizedBox(height: 10),
                             Padding(
                               padding: const EdgeInsets.only(right: 12),
                               child: ClipRRect(
                                 borderRadius: BorderRadius.circular(4),
                                 child: LinearProgressIndicator(
                                   value: featuredProgress,
                                   minHeight: 3,
                                   backgroundColor: Colors.white12,
                                   valueColor: AlwaysStoppedAnimation<Color>(_accent),
                                 ),
                               ),
                             ),
                           ],
                        ]),
                      )),
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 22),
                        child: CircleAvatar(radius: 23, backgroundColor: _accent,
                          child: Icon(_currentTrack?.id == featured.id && _isPlaying
                            ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Colors.black, size: 27))),
                    ]),
                  ),
                ),
              )
            else if (_error != null)
              _messageState('Не удалось загрузить каталог', 'Проверь подключение и попробуй обновить список.')
            else
              _messageState('Ищем музыку', 'Загружаем популярные композиции из Jamendo.'),
            if (_preferredGenres.isEmpty && _preferredArtists.isEmpty) ...[
              const SizedBox(height: 24),
              Material(
                color: const Color(0xFF171512),
                borderRadius: BorderRadius.circular(5),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(children: [
                    Container(
                      width: 42,
                      height: 42,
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
            if (_preferredGenres.isNotEmpty || _preferredArtists.isNotEmpty) ...[
              const SizedBox(height: 24),
              shelfTitle(
                'Похоже на то, что ты слушаешь',
                onPlayAll: _personalRecommendations.isEmpty
                    ? null
                    : () => _playCollection(_personalRecommendations),
                onShuffle: _personalRecommendations.isEmpty
                    ? null
                    : () => _playCollection(_personalRecommendations, shuffle: true),
                onRefresh: _recommendationsLoading ? null : _loadPersonalRecommendations,
                trailing: [
                  ..._preferredGenres.map(_genreLabel),
                  ..._preferredArtists.map((artist) => artist.name),
                ].join(' · '),
              ),
              if (_recommendationsLoading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(child: CircularProgressIndicator(color: _accent)),
                )
              else if (_personalRecommendations.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Пока не удалось подобрать треки. Попробуй обновить каталог или выбрать другие жанры в настройках.',
                    style: TextStyle(color: Color(0xFF9A958B), fontSize: 12),
                  ),
                )
              else
                SizedBox(
                  height: 218,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _personalRecommendations.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 13),
                    itemBuilder: (context, index) => trackCard(
                      _personalRecommendations[index],
                      width: wide ? 148 : 132,
                    ),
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
              SizedBox(height: 218, child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _recentTracks.take(12).length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(_recentTracks[index], width: wide ? 148 : 132),
              )),
            ],
            if (personalMix.isNotEmpty) ...[
              const SizedBox(height: 22),
              shelfTitle(
                'Твой микс',
                onPlayAll: () => _playCollection(personalMix),
                onShuffle: () => _playCollection(personalMix, shuffle: true),
                trailing: _recentTracks.isNotEmpty || _favorites.isNotEmpty
                    ? 'ИСТОРИЯ И ИЗБРАННОЕ'
                    : 'ПОДБОРКА ДЛЯ ТЕБЯ',
              ),
              SizedBox(
                height: 218,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: personalMix.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 13),
                  itemBuilder: (context, index) => trackCard(
                    personalMix[index],
                    width: wide ? 148 : 132,
                  ),
                ),
              ),
            ],
            if (_showPopularShelf && _popular.isNotEmpty) ...[
              const SizedBox(height: 16),
              if (tracks.length >= 4)
                Column(children: [
                  Row(children: [quickTile(tracks[0], 0), quickTile(tracks[1], 1)]),
                  const SizedBox(height: 7),
                  Row(children: [quickTile(tracks[2], 0), quickTile(tracks[3], 1)]),
                ]),
              const SizedBox(height: 27),
              shelfTitle(
                'Популярное сейчас',
                trailing: 'JAMENDO',
                onTap: () => setState(() => _selectedTab = 1),
                onPlayAll: () => _playCollection(tracks),
                onShuffle: () => _playCollection(tracks, shuffle: true),
              ),
              SizedBox(height: 218, child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: tracks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(tracks[index], width: wide ? 148 : 132),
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
              SizedBox(height: 218, child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _favorites.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (context, index) => trackCard(_favorites[index], width: wide ? 148 : 132),
              )),
            ],
          ],
        );
      });

  Widget _searchPage() => ListView(
        padding: const EdgeInsets.fromLTRB(20, 5, 20, 25),
        children: [
          const Text('Поиск и каталог', style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800)),
          const SizedBox(height: 7),
          const Text('Ищи музыку, открывай исполнителей и альбомы.', style: TextStyle(color: Colors.white54)),
          const SizedBox(height: 18),
          TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onSubmitted: _runCatalogSearch,
            decoration: InputDecoration(
              hintText: 'Название, исполнитель или альбом',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(onPressed: () => _runCatalogSearch(_searchController.text), icon: const Icon(Icons.arrow_forward_rounded)),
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
          Wrap(spacing: 8, children: [
            ChoiceChip(
              label: const Text('Треки'),
              selected: _catalogMode == 0,
              onSelected: (_) {
                setState(() => _catalogMode = 0);
                if (_searchController.text.trim().isNotEmpty) {
                  _runCatalogSearch(_searchController.text);
                } else {
                  setState(() {
                    _catalogLoading = false;
                    _searching = false;
                  });
                }
              },
            ),
            ChoiceChip(
              label: const Text('Исполнители'),
              selected: _catalogMode == 1,
              onSelected: (_) {
                setState(() => _catalogMode = 1);
                if (_searchController.text.trim().isNotEmpty) {
                  _runCatalogSearch(_searchController.text);
                }
              },
            ),
            ChoiceChip(
              label: const Text('Альбомы'),
              selected: _catalogMode == 2,
              onSelected: (_) {
                setState(() => _catalogMode = 2);
                if (_searchController.text.trim().isNotEmpty) {
                  _runCatalogSearch(_searchController.text);
                }
              },
            ),
          ]),
          const SizedBox(height: 12),
          if (_searching || _catalogLoading)
            const Center(child: Padding(padding: EdgeInsets.all(25), child: CircularProgressIndicator()))
          else if (_searchError != null || _catalogError != null)
            _messageState('Не удалось выполнить поиск', _searchError ?? _catalogError!)
          else if (_searchController.text.isEmpty)
            _messageState('Найди свою музыку', 'Введи запрос и выбери: треки, исполнители или альбомы.')
          else if (_catalogMode == 0 && _searchResults.isEmpty)
            _messageState('Ничего не найдено', 'Попробуй другой запрос.')
          else if (_catalogMode == 0)
            _trackContent(_searchResults)
          else if (_catalogMode == 1 && _artistResults.isEmpty)
            _messageState('Исполнители не найдены', 'Попробуй изменить запрос.')
          else if (_catalogMode == 1)
            ..._artistResults.map((artist) => Card(
              color: const Color(0xFF171512),
              child: ListTile(
                leading: CircleAvatar(backgroundColor: const Color(0xFF292722),
                  backgroundImage: artist.image.isNotEmpty ? NetworkImage(artist.image) : null,
                  child: artist.image.isEmpty ? Icon(Icons.person_rounded, color: _accent) : null),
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
                onTap: () => _openCatalogTracks(() => _service.getArtistTracks(artist.id), artist.name),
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
                    ? Image.network(album.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _coverPlaceholder())
                    : _coverPlaceholder())),
                title: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(album.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Icon(Icons.chevron_right_rounded, color: _accent),
                onTap: () => _openCatalogTracks(() => _service.getAlbumTracks(album.id), album.name),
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
      final safeName = name.replaceAll(RegExp(r'[\\\\/:*?"<>|]'), '_');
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

      var baseName = file.name.replaceFirst(RegExp(r'\\.m3u8?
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
              for (final option in <(String, String)>[
                ('all', 'Любая длина'),
                ('short', 'До 3 мин'),
                ('medium', '3–5 мин'),
                ('long', 'От 5 мин'),
                ('unknown', 'Без данных'),
              ])
                ChoiceChip(
                  label: Text(option.$2),
                  selected: _libraryDurationFilter == option.$1,
                  onSelected: (_) => setState(() => _libraryDurationFilter = option.$1),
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
    final activeTracks = activeName == '__favorites__'
        ? _favorites
        : activeName == '__recent__'
            ? _recentTracks
            : (activeName == null ? null : _playlists[activeName]);
    final visibleActiveTracks = activeTracks == null
        ? <MusicTrack>[]
        : filterAndSortLibraryTracks(
            tracks: activeTracks,
            query: _librarySearchQuery,
            sortMode: _librarySortMode,
            durationFilter: _libraryDurationFilter,
            playableOnly: _libraryPlayableOnly,
          );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 5, 20, 25),
      children: [
        Row(children: [
          Expanded(child: Text(
            activeName == '__favorites__' ? 'Избранное' :
            activeName == '__recent__' ? 'Недавно прослушано' :
            (activeName ?? 'Моя медиатека'),
            style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w800))),
          if (activeName == null) ...[
            IconButton(tooltip: 'Импортировать плейлист', onPressed: _importPlaylist, icon: const Icon(Icons.file_download_outlined, color: Colors.white70)),
            IconButton(tooltip: 'Импортировать M3U / M3U8', onPressed: _importM3uPlaylist, icon: const Icon(Icons.playlist_add_check_rounded, color: Colors.white70)),
            IconButton(tooltip: 'Создать плейлист', onPressed: _createPlaylist, icon: Icon(Icons.add_rounded, color: _accent, size: 26)),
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
        const SizedBox(height: 7),
        Text(
          activeName == null
              ? 'Твоя музыка и собственные подборки.'
              : activeName == '__favorites__' || activeName == '__recent__'
                  ? '${activeTracks?.length ?? 0} треков'
                  : summarizePlaylist(activeTracks ?? const <MusicTrack>[]),
          style: const TextStyle(color: Colors.white54),
        ),
        const SizedBox(height: 18),
        if (activeName == '__favorites__' || activeName == '__recent__') ...[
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
            if (activeName == '__recent__')
              IconButton(
                tooltip: 'Очистить историю',
                onPressed: _recentTracks.isEmpty ? null : _confirmClearRecent,
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.white54),
              ),
          ]),
          const SizedBox(height: 12),
          if (activeTracks == null || activeTracks.isEmpty)
            _messageState(
              activeName == '__recent__' ? 'История пока пуста' : 'Пока здесь пусто',
              activeName == '__recent__' ? 'Запускай композиции — они появятся здесь.' : 'Добавляй треки в избранное сердечком.',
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
          Material(color: const Color(0xFF171512), borderRadius: BorderRadius.circular(15), child: ListTile(
            leading: Icon(Icons.history_rounded, color: _accent, size: 27), title: const Text('Недавно прослушано', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${_recentTracks.length} композиций'), trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => setState(() => _activePlaylistName = '__recent__'))),
          const SizedBox(height: 10),
          Material(color: const Color(0xFF171512), borderRadius: BorderRadius.circular(15), child: ListTile(
            leading: Icon(Icons.favorite_rounded, color: _accent, size: 27), title: const Text('Любимые треки', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${_favorites.length} композиций'), trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => setState(() => _activePlaylistName = '__favorites__'))),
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
          _settingsGroup('THEME STUDIO · ТЕМА', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.palette_outlined, color: _accent),
              title: const Text('Цветовая схема'), subtitle: Text(_themePreset)),
            Wrap(spacing: 9, runSpacing: 9, children: [
              for (final entry in <String, Color>{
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
                for (final genre in <String>[
                  'pop', 'rock', 'electronic', 'hip hop', 'jazz', 'chill',
                  'ambient', 'classical', 'metal', 'indie', 'folk', 'reggae',
                ])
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
                  avatar: artist.image.isNotEmpty
                      ? CircleAvatar(backgroundImage: NetworkImage(artist.image))
                      : Icon(Icons.person_rounded, color: _accent, size: 17),
                  label: Text(artist.name),
                  onPressed: () => _openCatalogTracks(
                    () => _service.getArtistTracks(artist.id),
                    artist.name,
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
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.favorite_rounded, color: _accent), title: const Text('Избранные треки'), trailing: Text('${_favorites.length}')),
            TextButton.icon(onPressed: _confirmClearRecent, icon: const Icon(Icons.delete_outline_rounded), label: const Text('Очистить историю прослушивания')),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('О ПРИЛОЖЕНИИ', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.music_note_rounded, color: _accent), title: const Text('MUSIC ONE 2.19'), subtitle: const Text('Твоя музыкальная платформа')),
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

  Widget _profileStat(String value, String label, IconData icon) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF171512),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Column(children: [
        Icon(icon, color: _accent, size: 19),
        const SizedBox(height: 8),
        Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text(label, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white54, fontSize: 10)),
      ]),
    ),
  );

  Widget _profilePage() => ListView(
        padding: const EdgeInsets.all(22),
        children: [
          const Text('Профиль', style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800)),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(23),
            decoration: BoxDecoration(
              color: const Color(0xFF171512),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF302D27)),
            ),
            child: Column(children: [
              CircleAvatar(
                radius: 37,
                backgroundColor: _accent.withValues(alpha: .13),
                child: Icon(Icons.person_rounded, color: _accent, size: 40),
              ),
              const SizedBox(height: 15),
              Text(_displayName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 5),
              const Text('Твоя музыкальная коллекция', style: TextStyle(color: Colors.white54)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _editDisplayName,
                icon: const Icon(Icons.edit_rounded, size: 15),
                label: const Text('Изменить имя'),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: _profileStat('${_favorites.length}', 'Избранное', Icons.favorite_rounded),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _profileStat('${_playlists.length}', 'Плейлистов', Icons.queue_music_rounded),
            ),
          ]),
          const SizedBox(height: 18),
          const Text('ТВОЯ МУЗЫКА', style: TextStyle(
            color: Colors.white54, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Card(
            color: const Color(0xFF171512),
            child: ListTile(
              leading: Icon(Icons.history_rounded, color: _accent),
              title: const Text('Недавно прослушано'),
              subtitle: Text('${_recentTracks.length} композиций'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                _activePlaylistName = '__recent__';
                _selectedTab = 2;
              }),
            ),
          ),
          Card(
            color: const Color(0xFF171512),
            child: ListTile(
              leading: Icon(Icons.favorite_rounded, color: _accent),
              title: const Text('Избранное'),
              subtitle: Text('${_favorites.length} композиций'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                _activePlaylistName = '__favorites__';
                _selectedTab = 2;
              }),
            ),
          ),
          Card(
            color: const Color(0xFF171512),
            child: ListTile(
              leading: Icon(Icons.queue_music_rounded, color: _accent),
              title: const Text('Мои плейлисты'),
              subtitle: Text('${_playlists.length} подборок'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                _activePlaylistName = null;
                _selectedTab = 2;
              }),
            ),
          ),
          const SizedBox(height: 14),
          const Text('ИСТОЧНИК МУЗЫКИ', style: TextStyle(
            color: Colors.white54, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          _profileTile(Icons.library_music_rounded, 'Музыкальный каталог', 'Jamendo'),
          _profileTile(Icons.info_outline_rounded, 'Каталог', 'Треки · исполнители · альбомы'),
        ],
      );

  Widget _profileTile(IconData icon, String title, String value) => Card(
        color: const Color(0xFF171512),
        child: ListTile(
          leading: Icon(icon, color: _accent),
          title: Text(title),
          trailing: Text(value, style: const TextStyle(color: Colors.white54)),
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

  Widget _trackContent(
    List<MusicTrack> tracks, {
    String? reorderPlaylistName,
  }) {
    if (_loading && _selectedTab == 0 && tracks.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()));
    }
    if (_error != null && _selectedTab == 0 && tracks.isEmpty) {
      return _messageState('Ошибка загрузки каталога', _error!);
    }
    if (tracks.isEmpty) return _messageState('Композиции не найдены', 'Попробуй позже.');

    final rows = tracks.map((track) {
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
                      _activePlaylistName != '__recent__'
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
                      ? Image.network(track.image, fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => _coverPlaceholder())
                      : _coverPlaceholder(),
                ),
              ),
              title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 12)),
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
                if (_activePlaylistName != null &&
                    _activePlaylistName != '__favorites__' &&
                    _activePlaylistName != '__recent__' &&
                    !_playlistSelectionMode)
                  IconButton(
                    tooltip: 'Убрать из плейлиста',
                    onPressed: () async {
                      final name = _activePlaylistName!;
                      setState(() => _playlists[name]?.removeWhere((item) => item.id == track.id));
                      await _savePlaylists();
                    },
                    icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.white38),
                  ),
                IconButton(
                  tooltip: favorite ? 'Убрать из избранного' : 'В избранное',
                  onPressed: () => _toggleFavorite(track),
                  icon: Icon(favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: favorite ? const Color(0xFFEE83A5) : Colors.white38),
                ),
                if (!_playlistSelectionMode)
                  PopupMenuButton<String>(
                  tooltip: 'Действия с очередью',
                  onSelected: (action) {
                    if (action == 'next') _addNextInQueue(track);
                    if (action == 'end') _addToQueue(track);
                    if (action == 'info') _showTrackInfo(track);
                    final playlistName = _activePlaylistName;
                    if (action == 'up' && playlistName != null) _movePlaylistTrack(playlistName, track.id, -1);
                    if (action == 'down' && playlistName != null) _movePlaylistTrack(playlistName, track.id, 1);
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 'info', child: ListTile(
                      dense: true, leading: Icon(Icons.info_outline_rounded), title: Text('Информация о треке'))),
                    if (_activePlaylistName != null && _activePlaylistName != '__favorites__' && _activePlaylistName != '__recent__') ...[
                      const PopupMenuItem(value: 'up', child: ListTile(
                        dense: true, leading: Icon(Icons.arrow_upward_rounded), title: Text('Переместить выше'))),
                      const PopupMenuItem(value: 'down', child: ListTile(
                        dense: true, leading: Icon(Icons.arrow_downward_rounded), title: Text('Переместить ниже'))),
                    ],
                    const PopupMenuItem(value: 'next', child: ListTile(
                      dense: true, leading: Icon(Icons.playlist_play_rounded), title: Text('Воспроизвести следующим'))),
                    const PopupMenuItem(value: 'end', child: ListTile(
                      dense: true, leading: Icon(Icons.queue_music_rounded), title: Text('Добавить в конец очереди'))),
                  ],
                  icon: const Icon(Icons.queue_music_rounded, color: Colors.white54),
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
      return Column(children: rows);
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
    final max = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final progress = (_position.inMilliseconds / max).clamp(0.0, 1.0);
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth < 760;
      final trackInfo = InkWell(
        onTap: _openSongScreen,
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              width: 42,
              height: 42,
              child: track.image.isNotEmpty
                  ? Image.network(track.image, fit: BoxFit.cover,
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
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
              Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10, color: Color(0xFF938E85))),
            ],
          )),
        ]),
      );

      return Container(
        decoration: const BoxDecoration(
          color: Color(0xFF0B0A09),
          border: Border(top: BorderSide(color: Color(0xFF292621), width: .8)),
        ),
        padding: EdgeInsets.fromLTRB(compact ? 9 : 16, 8, compact ? 9 : 16, 5),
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
              const Spacer(),
              IconButton(
                tooltip: 'Перемешать',
                onPressed: () => _setShuffle(!_shuffle),
                icon: Icon(Icons.shuffle_rounded, size: 17,
                  color: _shuffle ? _accent : const Color(0xFF938E85)),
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
            IconButton(
              tooltip: 'Очередь воспроизведения (${_queue.length})',
              visualDensity: VisualDensity.compact,
              onPressed: _openQueueSheet,
              icon: const Icon(Icons.queue_music_rounded, size: 19),
            ),
            if (!compact) ...[
              IconButton(
                tooltip: 'Повтор очереди',
                onPressed: () {
                  setState(() { _repeatAll = !_repeatAll; if (_repeatAll) _repeatOne = false; });
                  _schedulePlaybackSessionSave();
                },
                icon: Icon(Icons.repeat_rounded, size: 17,
                  color: _repeatAll ? _accent : const Color(0xFF938E85)),
              ),
              IconButton(
                tooltip: 'Повтор текущего трека',
                onPressed: () {
                  setState(() { _repeatOne = !_repeatOne; if (_repeatOne) _repeatAll = false; });
                  _schedulePlaybackSessionSave();
                },
                icon: Icon(Icons.repeat_one_rounded, size: 17,
                  color: _repeatOne ? _accent : const Color(0xFF938E85)),
              ),
              const Spacer(),
              const Icon(Icons.volume_down_rounded, size: 17, color: Color(0xFF938E85)),
              SizedBox(
                width: 105,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 8),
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
          Row(children: [
            SizedBox(width: compact ? 4 : 52),
            Text(_formatDuration(_position),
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
          ]),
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
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            dense: true,
            minLeadingWidth: 22,
            contentPadding: EdgeInsets.symmetric(horizontal: _sidebarCollapsed ? 14 : 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            selected: selected,
            selectedTileColor: const Color(0xFF211F1B),
            leading: Icon(icon, size: 18, color: selected ? _accent : const Color(0xFF969188)),
            title: _sidebarCollapsed ? null : Text(label, style: TextStyle(
              fontSize: 11,
              color: selected ? Colors.white : const Color(0xFFAAA49A),
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            )),
            onTap: () => setState(() => _selectedTab = index),
          ),
        ),
      ),
    );
  }

  Widget _desktopSidebar() => Container(
        width: _sidebarCollapsed ? 66 : _sidebarWidth,
        decoration: const BoxDecoration(
          color: Color(0xFF0B0A09),
          border: Border(right: BorderSide(color: Color(0xFF24211D), width: .7)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 16),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: _sidebarCollapsed ? 8 : 14),
            child: Row(
              mainAxisAlignment: _sidebarCollapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                if (!_sidebarCollapsed) ...[
                  Icon(Icons.graphic_eq_rounded, color: _accent, size: 21),
                  const SizedBox(width: 9),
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
          const SizedBox(height: 22),
          _navigationItem(0, Icons.home_rounded, 'Главная'),
          _navigationItem(1, Icons.search_rounded, 'Поиск'),
          _navigationItem(2, Icons.library_music_outlined, 'Моя медиатека'),
          if (!_sidebarCollapsed)
            const Padding(padding: EdgeInsets.fromLTRB(20, 20, 20, 7),
              child: Text('ТВОЯ МУЗЫКА', style: TextStyle(
                color: Color(0xFF77736C), fontSize: 9, letterSpacing: 1.5, fontWeight: FontWeight.w800))),
          _navigationItem(3, Icons.person_outline_rounded, 'Профиль'),
          const Spacer(),
          _navigationItem(4, Icons.settings_outlined, 'Настройки'),
          const SizedBox(height: 15),
        ]),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 760;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(_uiScale)),
          child: Scaffold(
          backgroundColor: const Color(0xFF0D0C0A),
          body: SafeArea(child: Column(children: [
            Expanded(child: Row(children: [
              if (desktop) _desktopSidebar(),
              Expanded(child: Column(children: [
                _header(),
                Expanded(child: _currentPage()),
              ])),
            ])),
            if (desktop) _miniPlayer(),
          ])),
          bottomNavigationBar: desktop ? null : Column(mainAxisSize: MainAxisSize.min, children: [
            _miniPlayer(),
            NavigationBar(
              backgroundColor: const Color(0xFF11100E),
              indicatorColor: _accent.withValues(alpha: .14),
              selectedIndex: _selectedTab,
              onDestinationSelected: (index) => setState(() => _selectedTab = index),
              destinations: const [
                NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Главная'),
                NavigationDestination(icon: Icon(Icons.search_rounded), label: 'Поиск'),
                NavigationDestination(icon: Icon(Icons.library_music_outlined), selectedIcon: Icon(Icons.library_music_rounded), label: 'Медиатека'),
                NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Профиль'),
                NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Настройки'),
              ],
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
    final lines = _lyrics?.timedLines ?? const <LyricsLine>[];
    final activeIndex = activeLyricsLineIndex(lines, position);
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
    } catch (_) {}
  }

  Future<void> _loadLyrics() async {
    final requestId = ++_lyricsRequestId;
    final track = widget.getCurrentTrack();
    setState(() {
      _lyricsLoading = true;
      _lyricsError = null;
      _lyrics = null;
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
      setState(() {
        _lyrics = result;
        _lyricsLoading = false;
      });
      final lines = result?.timedLines ?? const <LyricsLine>[];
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
    final timedLines = lyrics?.timedLines ?? const <LyricsLine>[];
    final activeIndex = activeLyricsLineIndex(timedLines, _position);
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
                return Center(
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 180),
                    style: TextStyle(
                      color: isActive ? widget.accent : Colors.white54,
                      fontSize: isActive ? 17 : 14,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
                      height: 1.25,
                    ),
                    child: Text(
                      timedLines[index].text,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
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
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: widget.getCurrentTrack().image.isNotEmpty
            ? Image.network(
                widget.getCurrentTrack().image,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => _coverFallback(),
              )
            : _coverFallback(),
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
    final max = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final value = _position.inMilliseconds.clamp(0, max).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.getCurrentTrack().title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 25, height: 1.15, fontWeight: FontWeight.w900),
        ),
        if (_showArtist) ...[
          const SizedBox(height: 9),
          Text(
            widget.getCurrentTrack().artist,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: widget.accent, fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ],
        const SizedBox(height: 28),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: widget.accent,
            thumbColor: widget.accent,
            inactiveTrackColor: Colors.white12,
            trackHeight: 4,
            overlayColor: widget.accent.withValues(alpha: 0.12),
          ),
          child: Slider(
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
              Text(_time(_position), style: const TextStyle(color: Colors.white54, fontSize: 11)),
              Text(_time(_duration), style: const TextStyle(color: Colors.white54, fontSize: 11)),
            ],
          ),
        ),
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
        color: const Color(0xFF171C19).withValues(alpha: 0.82),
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
                      final artwork = _showCover ? _cover(size: wide ? 350 : 290) : const SizedBox.shrink();
                      final controls = _playerControls();
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1050),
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
                                          child: _panel(child: controls, padding: const EdgeInsets.fromLTRB(22, 26, 22, 18)),
                                        ),
                                      ),
                                    ],
                                  )
                                else ...[
                                  if (_showCover) Center(child: artwork),
                                  const SizedBox(height: 30),
                                  _panel(child: controls, padding: const EdgeInsets.fromLTRB(16, 22, 16, 12)),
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
                                              child: Text('ДАЛЕЕ В ОЧЕРЕДИ', style: TextStyle(fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w900)),
                                            ),
                                            Text('${widget.queue.length} треков', style: const TextStyle(color: Colors.white38, fontSize: 11)),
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
, caseSensitive: false), '').trim();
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
              for (final option in <(String, String)>[
                ('all', 'Любая длина'),
                ('short', 'До 3 мин'),
                ('medium', '3–5 мин'),
                ('long', 'От 5 мин'),
                ('unknown', 'Без данных'),
              ])
                ChoiceChip(
                  label: Text(option.$2),
                  selected: _libraryDurationFilter == option.$1,
                  onSelected: (_) => setState(() => _libraryDurationFilter = option.$1),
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
    final activeTracks = activeName == '__favorites__'
        ? _favorites
        : activeName == '__recent__'
            ? _recentTracks
            : (activeName == null ? null : _playlists[activeName]);
    final visibleActiveTracks = activeTracks == null
        ? <MusicTrack>[]
        : filterAndSortLibraryTracks(
            tracks: activeTracks,
            query: _librarySearchQuery,
            sortMode: _librarySortMode,
            durationFilter: _libraryDurationFilter,
            playableOnly: _libraryPlayableOnly,
          );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 5, 20, 25),
      children: [
        Row(children: [
          Expanded(child: Text(
            activeName == '__favorites__' ? 'Избранное' :
            activeName == '__recent__' ? 'Недавно прослушано' :
            (activeName ?? 'Моя медиатека'),
            style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w800))),
          if (activeName == null) ...[
            IconButton(tooltip: 'Импортировать плейлист', onPressed: _importPlaylist, icon: const Icon(Icons.file_download_outlined, color: Colors.white70)),
            IconButton(tooltip: 'Создать плейлист', onPressed: _createPlaylist, icon: Icon(Icons.add_rounded, color: _accent, size: 26)),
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
        const SizedBox(height: 7),
        Text(
          activeName == null
              ? 'Твоя музыка и собственные подборки.'
              : activeName == '__favorites__' || activeName == '__recent__'
                  ? '${activeTracks?.length ?? 0} треков'
                  : summarizePlaylist(activeTracks ?? const <MusicTrack>[]),
          style: const TextStyle(color: Colors.white54),
        ),
        const SizedBox(height: 18),
        if (activeName == '__favorites__' || activeName == '__recent__') ...[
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
            if (activeName == '__recent__')
              IconButton(
                tooltip: 'Очистить историю',
                onPressed: _recentTracks.isEmpty ? null : _confirmClearRecent,
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.white54),
              ),
          ]),
          const SizedBox(height: 12),
          if (activeTracks == null || activeTracks.isEmpty)
            _messageState(
              activeName == '__recent__' ? 'История пока пуста' : 'Пока здесь пусто',
              activeName == '__recent__' ? 'Запускай композиции — они появятся здесь.' : 'Добавляй треки в избранное сердечком.',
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
                  if (action == 'dedupe') _removeDuplicatePlaylistTracks(activeName);
                  if (action == 'unplayable') _removeUnavailablePlaylistTracks(activeName);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'json', child: ListTile(
                    dense: true, leading: Icon(Icons.data_object_rounded), title: Text('Копировать MUSIC ONE JSON'))),
                  PopupMenuItem(value: 'm3u', child: ListTile(
                    dense: true, leading: Icon(Icons.playlist_play_rounded), title: Text('Копировать M3U'))),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'dedupe', child: ListTile(
                    dense: true, leading: Icon(Icons.auto_fix_high_rounded), title: Text('Удалить повторы'))),
                  PopupMenuItem(value: 'unplayable', child: ListTile(
                    dense: true, leading: Icon(Icons.link_off_rounded), title: Text('Удалить недоступные треки'))),
                ],
                icon: const Icon(Icons.more_horiz_rounded, color: Colors.white54),
              ),
              IconButton(tooltip: 'Переименовать плейлист', onPressed: () => _renamePlaylist(activeName), icon: const Icon(Icons.edit_rounded, color: Colors.white54)),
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
          Material(color: const Color(0xFF171512), borderRadius: BorderRadius.circular(15), child: ListTile(
            leading: Icon(Icons.history_rounded, color: _accent, size: 27), title: const Text('Недавно прослушано', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${_recentTracks.length} композиций'), trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => setState(() => _activePlaylistName = '__recent__'))),
          const SizedBox(height: 10),
          Material(color: const Color(0xFF171512), borderRadius: BorderRadius.circular(15), child: ListTile(
            leading: Icon(Icons.favorite_rounded, color: _accent, size: 27), title: const Text('Любимые треки', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${_favorites.length} композиций'), trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => setState(() => _activePlaylistName = '__favorites__'))),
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
          _settingsGroup('THEME STUDIO · ТЕМА', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.palette_outlined, color: _accent),
              title: const Text('Цветовая схема'), subtitle: Text(_themePreset)),
            Wrap(spacing: 9, runSpacing: 9, children: [
              for (final entry in <String, Color>{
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
                for (final genre in <String>[
                  'pop', 'rock', 'electronic', 'hip hop', 'jazz', 'chill',
                  'ambient', 'classical', 'metal', 'indie', 'folk', 'reggae',
                ])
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
                  avatar: artist.image.isNotEmpty
                      ? CircleAvatar(backgroundImage: NetworkImage(artist.image))
                      : Icon(Icons.person_rounded, color: _accent, size: 17),
                  label: Text(artist.name),
                  onPressed: () => _openCatalogTracks(
                    () => _service.getArtistTracks(artist.id),
                    artist.name,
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
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.favorite_rounded, color: _accent), title: const Text('Избранные треки'), trailing: Text('${_favorites.length}')),
            TextButton.icon(onPressed: _confirmClearRecent, icon: const Icon(Icons.delete_outline_rounded), label: const Text('Очистить историю прослушивания')),
          ]),
          const SizedBox(height: 15),
          _settingsGroup('О ПРИЛОЖЕНИИ', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.music_note_rounded, color: _accent), title: const Text('MUSIC ONE 2.12'), subtitle: const Text('Твоя музыкальная платформа')),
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

  Widget _profileStat(String value, String label, IconData icon) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF171512),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Column(children: [
        Icon(icon, color: _accent, size: 19),
        const SizedBox(height: 8),
        Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text(label, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white54, fontSize: 10)),
      ]),
    ),
  );

  Widget _profilePage() => ListView(
        padding: const EdgeInsets.all(22),
        children: [
          const Text('Профиль', style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800)),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(23),
            decoration: BoxDecoration(
              color: const Color(0xFF171512),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF302D27)),
            ),
            child: Column(children: [
              CircleAvatar(
                radius: 37,
                backgroundColor: _accent.withValues(alpha: .13),
                child: Icon(Icons.person_rounded, color: _accent, size: 40),
              ),
              const SizedBox(height: 15),
              Text(_displayName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 5),
              const Text('Твоя музыкальная коллекция', style: TextStyle(color: Colors.white54)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _editDisplayName,
                icon: const Icon(Icons.edit_rounded, size: 15),
                label: const Text('Изменить имя'),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: _profileStat('${_favorites.length}', 'Избранное', Icons.favorite_rounded),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _profileStat('${_playlists.length}', 'Плейлистов', Icons.queue_music_rounded),
            ),
          ]),
          const SizedBox(height: 18),
          const Text('ТВОЯ МУЗЫКА', style: TextStyle(
            color: Colors.white54, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Card(
            color: const Color(0xFF171512),
            child: ListTile(
              leading: Icon(Icons.history_rounded, color: _accent),
              title: const Text('Недавно прослушано'),
              subtitle: Text('${_recentTracks.length} композиций'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                _activePlaylistName = '__recent__';
                _selectedTab = 2;
              }),
            ),
          ),
          Card(
            color: const Color(0xFF171512),
            child: ListTile(
              leading: Icon(Icons.favorite_rounded, color: _accent),
              title: const Text('Избранное'),
              subtitle: Text('${_favorites.length} композиций'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                _activePlaylistName = '__favorites__';
                _selectedTab = 2;
              }),
            ),
          ),
          Card(
            color: const Color(0xFF171512),
            child: ListTile(
              leading: Icon(Icons.queue_music_rounded, color: _accent),
              title: const Text('Мои плейлисты'),
              subtitle: Text('${_playlists.length} подборок'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                _activePlaylistName = null;
                _selectedTab = 2;
              }),
            ),
          ),
          const SizedBox(height: 14),
          const Text('ИСТОЧНИК МУЗЫКИ', style: TextStyle(
            color: Colors.white54, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          _profileTile(Icons.library_music_rounded, 'Музыкальный каталог', 'Jamendo'),
          _profileTile(Icons.info_outline_rounded, 'Каталог', 'Треки · исполнители · альбомы'),
        ],
      );

  Widget _profileTile(IconData icon, String title, String value) => Card(
        color: const Color(0xFF171512),
        child: ListTile(
          leading: Icon(icon, color: _accent),
          title: Text(title),
          trailing: Text(value, style: const TextStyle(color: Colors.white54)),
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

  Widget _trackContent(
    List<MusicTrack> tracks, {
    String? reorderPlaylistName,
  }) {
    if (_loading && _selectedTab == 0 && tracks.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()));
    }
    if (_error != null && _selectedTab == 0 && tracks.isEmpty) {
      return _messageState('Ошибка загрузки каталога', _error!);
    }
    if (tracks.isEmpty) return _messageState('Композиции не найдены', 'Попробуй позже.');

    final rows = tracks.map((track) {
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
                      _activePlaylistName != '__recent__'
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
                      ? Image.network(track.image, fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => _coverPlaceholder())
                      : _coverPlaceholder(),
                ),
              ),
              title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 12)),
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
                if (_activePlaylistName != null &&
                    _activePlaylistName != '__favorites__' &&
                    _activePlaylistName != '__recent__' &&
                    !_playlistSelectionMode)
                  IconButton(
                    tooltip: 'Убрать из плейлиста',
                    onPressed: () async {
                      final name = _activePlaylistName!;
                      setState(() => _playlists[name]?.removeWhere((item) => item.id == track.id));
                      await _savePlaylists();
                    },
                    icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.white38),
                  ),
                IconButton(
                  tooltip: favorite ? 'Убрать из избранного' : 'В избранное',
                  onPressed: () => _toggleFavorite(track),
                  icon: Icon(favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: favorite ? const Color(0xFFEE83A5) : Colors.white38),
                ),
                if (!_playlistSelectionMode)
                  PopupMenuButton<String>(
                  tooltip: 'Действия с очередью',
                  onSelected: (action) {
                    if (action == 'next') _addNextInQueue(track);
                    if (action == 'end') _addToQueue(track);
                    if (action == 'info') _showTrackInfo(track);
                    final playlistName = _activePlaylistName;
                    if (action == 'up' && playlistName != null) _movePlaylistTrack(playlistName, track.id, -1);
                    if (action == 'down' && playlistName != null) _movePlaylistTrack(playlistName, track.id, 1);
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 'info', child: ListTile(
                      dense: true, leading: Icon(Icons.info_outline_rounded), title: Text('Информация о треке'))),
                    if (_activePlaylistName != null && _activePlaylistName != '__favorites__' && _activePlaylistName != '__recent__') ...[
                      const PopupMenuItem(value: 'up', child: ListTile(
                        dense: true, leading: Icon(Icons.arrow_upward_rounded), title: Text('Переместить выше'))),
                      const PopupMenuItem(value: 'down', child: ListTile(
                        dense: true, leading: Icon(Icons.arrow_downward_rounded), title: Text('Переместить ниже'))),
                    ],
                    const PopupMenuItem(value: 'next', child: ListTile(
                      dense: true, leading: Icon(Icons.playlist_play_rounded), title: Text('Воспроизвести следующим'))),
                    const PopupMenuItem(value: 'end', child: ListTile(
                      dense: true, leading: Icon(Icons.queue_music_rounded), title: Text('Добавить в конец очереди'))),
                  ],
                  icon: const Icon(Icons.queue_music_rounded, color: Colors.white54),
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
      return Column(children: rows);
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
    final max = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final progress = (_position.inMilliseconds / max).clamp(0.0, 1.0);
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth < 760;
      final trackInfo = InkWell(
        onTap: _openSongScreen,
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              width: 42,
              height: 42,
              child: track.image.isNotEmpty
                  ? Image.network(track.image, fit: BoxFit.cover,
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
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
              Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10, color: Color(0xFF938E85))),
            ],
          )),
        ]),
      );

      return Container(
        decoration: const BoxDecoration(
          color: Color(0xFF0B0A09),
          border: Border(top: BorderSide(color: Color(0xFF292621), width: .8)),
        ),
        padding: EdgeInsets.fromLTRB(compact ? 9 : 16, 8, compact ? 9 : 16, 5),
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
              const Spacer(),
              IconButton(
                tooltip: 'Перемешать',
                onPressed: () => _setShuffle(!_shuffle),
                icon: Icon(Icons.shuffle_rounded, size: 17,
                  color: _shuffle ? _accent : const Color(0xFF938E85)),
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
            IconButton(
              tooltip: 'Очередь воспроизведения (${_queue.length})',
              visualDensity: VisualDensity.compact,
              onPressed: _openQueueSheet,
              icon: const Icon(Icons.queue_music_rounded, size: 19),
            ),
            if (!compact) ...[
              IconButton(
                tooltip: 'Повтор очереди',
                onPressed: () {
                  setState(() { _repeatAll = !_repeatAll; if (_repeatAll) _repeatOne = false; });
                  _schedulePlaybackSessionSave();
                },
                icon: Icon(Icons.repeat_rounded, size: 17,
                  color: _repeatAll ? _accent : const Color(0xFF938E85)),
              ),
              IconButton(
                tooltip: 'Повтор текущего трека',
                onPressed: () {
                  setState(() { _repeatOne = !_repeatOne; if (_repeatOne) _repeatAll = false; });
                  _schedulePlaybackSessionSave();
                },
                icon: Icon(Icons.repeat_one_rounded, size: 17,
                  color: _repeatOne ? _accent : const Color(0xFF938E85)),
              ),
              const Spacer(),
              const Icon(Icons.volume_down_rounded, size: 17, color: Color(0xFF938E85)),
              SizedBox(
                width: 105,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 8),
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
          Row(children: [
            SizedBox(width: compact ? 4 : 52),
            Text(_formatDuration(_position),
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
          ]),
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
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            dense: true,
            minLeadingWidth: 22,
            contentPadding: EdgeInsets.symmetric(horizontal: _sidebarCollapsed ? 14 : 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            selected: selected,
            selectedTileColor: const Color(0xFF211F1B),
            leading: Icon(icon, size: 18, color: selected ? _accent : const Color(0xFF969188)),
            title: _sidebarCollapsed ? null : Text(label, style: TextStyle(
              fontSize: 11,
              color: selected ? Colors.white : const Color(0xFFAAA49A),
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            )),
            onTap: () => setState(() => _selectedTab = index),
          ),
        ),
      ),
    );
  }

  Widget _desktopSidebar() => Container(
        width: _sidebarCollapsed ? 66 : _sidebarWidth,
        decoration: const BoxDecoration(
          color: Color(0xFF0B0A09),
          border: Border(right: BorderSide(color: Color(0xFF24211D), width: .7)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 16),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: _sidebarCollapsed ? 8 : 14),
            child: Row(
              mainAxisAlignment: _sidebarCollapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                if (!_sidebarCollapsed) ...[
                  Icon(Icons.graphic_eq_rounded, color: _accent, size: 21),
                  const SizedBox(width: 9),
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
          const SizedBox(height: 22),
          _navigationItem(0, Icons.home_rounded, 'Главная'),
          _navigationItem(1, Icons.search_rounded, 'Поиск'),
          _navigationItem(2, Icons.library_music_outlined, 'Моя медиатека'),
          if (!_sidebarCollapsed)
            const Padding(padding: EdgeInsets.fromLTRB(20, 20, 20, 7),
              child: Text('ТВОЯ МУЗЫКА', style: TextStyle(
                color: Color(0xFF77736C), fontSize: 9, letterSpacing: 1.5, fontWeight: FontWeight.w800))),
          _navigationItem(3, Icons.person_outline_rounded, 'Профиль'),
          const Spacer(),
          _navigationItem(4, Icons.settings_outlined, 'Настройки'),
          const SizedBox(height: 15),
        ]),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 760;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(_uiScale)),
          child: Scaffold(
          backgroundColor: const Color(0xFF0D0C0A),
          body: SafeArea(child: Column(children: [
            Expanded(child: Row(children: [
              if (desktop) _desktopSidebar(),
              Expanded(child: Column(children: [
                _header(),
                Expanded(child: _currentPage()),
              ])),
            ])),
            if (desktop) _miniPlayer(),
          ])),
          bottomNavigationBar: desktop ? null : Column(mainAxisSize: MainAxisSize.min, children: [
            _miniPlayer(),
            NavigationBar(
              backgroundColor: const Color(0xFF11100E),
              indicatorColor: _accent.withValues(alpha: .14),
              selectedIndex: _selectedTab,
              onDestinationSelected: (index) => setState(() => _selectedTab = index),
              destinations: const [
                NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Главная'),
                NavigationDestination(icon: Icon(Icons.search_rounded), label: 'Поиск'),
                NavigationDestination(icon: Icon(Icons.library_music_outlined), selectedIcon: Icon(Icons.library_music_rounded), label: 'Медиатека'),
                NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Профиль'),
                NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Настройки'),
              ],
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
    final lines = _lyrics?.timedLines ?? const <LyricsLine>[];
    final activeIndex = activeLyricsLineIndex(lines, position);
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
    } catch (_) {}
  }

  Future<void> _loadLyrics() async {
    final requestId = ++_lyricsRequestId;
    final track = widget.getCurrentTrack();
    setState(() {
      _lyricsLoading = true;
      _lyricsError = null;
      _lyrics = null;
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
      setState(() {
        _lyrics = result;
        _lyricsLoading = false;
      });
      final lines = result?.timedLines ?? const <LyricsLine>[];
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
    final timedLines = lyrics?.timedLines ?? const <LyricsLine>[];
    final activeIndex = activeLyricsLineIndex(timedLines, _position);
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
                return Center(
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 180),
                    style: TextStyle(
                      color: isActive ? widget.accent : Colors.white54,
                      fontSize: isActive ? 17 : 14,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
                      height: 1.25,
                    ),
                    child: Text(
                      timedLines[index].text,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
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
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: widget.getCurrentTrack().image.isNotEmpty
            ? Image.network(
                widget.getCurrentTrack().image,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => _coverFallback(),
              )
            : _coverFallback(),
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
    final max = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final value = _position.inMilliseconds.clamp(0, max).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.getCurrentTrack().title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 25, height: 1.15, fontWeight: FontWeight.w900),
        ),
        if (_showArtist) ...[
          const SizedBox(height: 9),
          Text(
            widget.getCurrentTrack().artist,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: widget.accent, fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ],
        const SizedBox(height: 28),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: widget.accent,
            thumbColor: widget.accent,
            inactiveTrackColor: Colors.white12,
            trackHeight: 4,
            overlayColor: widget.accent.withValues(alpha: 0.12),
          ),
          child: Slider(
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
              Text(_time(_position), style: const TextStyle(color: Colors.white54, fontSize: 11)),
              Text(_time(_duration), style: const TextStyle(color: Colors.white54, fontSize: 11)),
            ],
          ),
        ),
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
        color: const Color(0xFF171C19).withValues(alpha: 0.82),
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
                      final artwork = _showCover ? _cover(size: wide ? 350 : 290) : const SizedBox.shrink();
                      final controls = _playerControls();
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1050),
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
                                          child: _panel(child: controls, padding: const EdgeInsets.fromLTRB(22, 26, 22, 18)),
                                        ),
                                      ),
                                    ],
                                  )
                                else ...[
                                  if (_showCover) Center(child: artwork),
                                  const SizedBox(height: 30),
                                  _panel(child: controls, padding: const EdgeInsets.fromLTRB(16, 22, 16, 12)),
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
                                              child: Text('ДАЛЕЕ В ОЧЕРЕДИ', style: TextStyle(fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w900)),
                                            ),
                                            Text('${widget.queue.length} треков', style: const TextStyle(color: Colors.white38, fontSize: 11)),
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
