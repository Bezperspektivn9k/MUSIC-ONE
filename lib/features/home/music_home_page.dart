import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../account_panel.dart';
import '../../account_service.dart';
import '../../app/shell/music_one_shell.dart';
import '../../audio_player.dart';
import '../../audio_sections.dart';
import '../../catalogue_tools.dart';
import '../../core/audio/volume_preference_store.dart';
import '../../core/collections/music_collection_utils.dart';
import '../../data/catalogue/jamendo_service.dart';
import '../../data/catalogue/audius_service.dart';
import '../../data/catalogue/musicbrainz_service.dart';
import '../../music_catalogue.dart';
import '../../domain/entities/catalog_entities.dart';
import '../../features/player/song_screen.dart';
import '../../library_experience.dart';
import '../../listening_history.dart';
import '../../music_track.dart';
import '../../offline_downloads.dart';
import '../../recommendation_service.dart';

const Color defaultAccent = Color(0xFFFF6B35);

class MusicHomePage extends StatefulWidget {
  const MusicHomePage({super.key});

  @override
  State<MusicHomePage> createState() => _MusicHomePageState();
}

class _MusicHomePageState extends State<MusicHomePage> with WidgetsBindingObserver {
  final JamendoService _service = JamendoService();
  final MusicBrainzService _musicBrainz = MusicBrainzService();
  List<MusicBrainzArtist> _musicBrainzArtistMatches = [];
  List<MusicBrainzReleaseGroup> _musicBrainzDiscography = [];
  List<MusicBrainzReleaseGroup> _musicBrainzReleaseMatches = [];
  String _musicBrainzDiscographyFilter = 'all';
  int _musicBrainzDiscographyVisibleLimit = 20;
  bool _musicBrainzLoading = false;
  String? _musicBrainzError;
  late final MusicCatalogue _catalogue = MusicCatalogue(
    jamendo: _service,
    audius: AudiusService(),
    jamendoFeatures: _service,
  );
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
  final Set<String> _failedPlaybackTrackIds = <String>{};
  int _playbackRequestGeneration = 0;
  int _nativeQueueSyncGeneration = 0;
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
  List<MusicAlbum> _savedAlbums = [];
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
  final String _catalogSortMode = 'relevance';
  final bool _catalogPlayableOnly = false;
  final bool _catalogDownloadableOnly = false;
  int _searchRequestId = 0;
  int _catalogRequestId = 0;
  int _recommendationRequestId = 0;
  int _popularRequestId = 0;
  List<String> _searchHistory = [];
  bool _catalogLoading = false;
  Timer? _catalogSearchDebounce;
  String? _catalogError;
  int _playCount = 0;
  String _themePreset = 'Signal';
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
  String? _sleepAfterTrackId;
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
  Color _background = const Color(0xFF101014);

  bool _loading = false;
  bool _searching = false;
  bool _shuffle = false;
  bool _repeatOne = false;
  bool _repeatAll = false;
  String? _error;
  String? _searchError;

  StreamSubscription<PlayerState>? _stateSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<Duration>? _durationSubscription;
  StreamSubscription<String?>? _completeSubscription;
  StreamSubscription<String?>? _playlistTrackSubscription;
  StreamSubscription<AudioPlayerError>? _sourceErrorSubscription;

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
    _loadSavedAlbums();
    _loadBlacklist();
    _loadOfflineTracks();
    _loadSettings();
    _loadPlaybackSession();
    _loadPopular();
    VolumePreferenceStore.load().then((savedVolume) {
      if (!mounted) return;
      if (savedVolume != null) {
        setState(() => _volumePercent = savedVolume);
      }
      _player.setVolume(_volumePercent / 100.0);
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
    _sourceErrorSubscription = _player.onPlayerSourceError.listen((event) {
      MusicTrack? failedTrack;
      for (final item in _queue) {
        if (item.id == event.sourceId) {
          failedTrack = item;
          break;
        }
      }
      failedTrack ??= _currentTrack;
      if (failedTrack == null) return;
      if (failedTrack.id.startsWith('radio:')) {
        if (mounted) {
          _showMessage('Не удалось восстановить радиопоток. Проверьте подключение или выберите другую станцию.');
        }
        return;
      }
      unawaited(_handlePlaybackFailure(failedTrack, event.message));
    });
    _playlistTrackSubscription =
        _player.onPlaylistTrackChanged.listen(_handleNativePlaylistTrackChanged);
    _completeSubscription = _player.onPlayerTrackComplete.listen((trackId) {
      if (_sleepAfterCurrentTrack && trackId == _sleepAfterTrackId) {
        unawaited(_stopAfterCurrentTrack());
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
    _playlistTrackSubscription?.cancel();
    _sourceErrorSubscription?.cancel();
    _searchController.dispose();
    _librarySearchController.dispose();
    _playlistSearchController.dispose();
    _offlineService.dispose();
    _musicBrainz.dispose();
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
      final savedTheme = prefs.getString('music_one_theme') ?? 'Wave';
      final savedThemeSupported = const <String>['Wave', 'Violet', 'Ice', 'Amber', 'Rose', 'Emerald', 'Silver'].contains(savedTheme);
      if (!mounted) return;
      setState(() {
        // Migrate the previous default Nordic look to the new MUSIC ONE brand.
        final wasPreviousDefault = (savedTheme == 'Nordic' && savedAccent == const Color(0xFF91B8C8).toARGB32()) || (savedTheme == 'After Hours' && savedAccent == const Color(0xFFE54868).toARGB32()) || (savedTheme == 'Signal' && savedAccent == const Color(0xFFD7FF45).toARGB32()) || (savedTheme == 'After Hours' && savedAccent == const Color(0xFFFF315B).toARGB32());
        _accent = wasPreviousDefault ? defaultAccent : (savedAccent != null ? Color(savedAccent) : defaultAccent);
        _themePreset = wasPreviousDefault || !savedThemeSupported ? 'Wave' : savedTheme;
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
      final catalog = await _catalogue.getNewReleases();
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
        _sleepAfterTrackId = _currentTrack?.id;
        _sleepTimerEnd = null;
      });
      unawaited(_player.setRepeatMode(
        repeatOne: false,
        repeatAll: false,
      ));
      _showMessage('Музыка остановится после текущего трека.');
      return;
    }
    if (minutes <= 0) {
      setState(() {
        _sleepAfterCurrentTrack = false;
        _sleepAfterTrackId = null;
        _sleepTimerEnd = null;
      });
      unawaited(_player.setRepeatMode(
        repeatOne: _repeatOne,
        repeatAll: _repeatAll,
      ));
      _showMessage('Таймер сна отключён.');
      return;
    }
    setState(() {
      _sleepAfterCurrentTrack = false;
      _sleepAfterTrackId = null;
      _sleepTimerEnd = DateTime.now().add(Duration(minutes: minutes));
    });
    unawaited(_player.setRepeatMode(
      repeatOne: _repeatOne,
      repeatAll: _repeatAll,
    ));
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
    unawaited(_syncNativeQueue());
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
    unawaited(_syncNativeQueue());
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
    unawaited(_syncNativeQueue());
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
    unawaited(_syncNativeQueue());
  }

  void _setRepeatOne(bool value) {
    setState(() {
      _repeatOne = value;
      if (value) _repeatAll = false;
    });
    _schedulePlaybackSessionSave();
    unawaited(_player.setRepeatMode(
      repeatOne: _sleepAfterCurrentTrack ? false : _repeatOne,
      repeatAll: _sleepAfterCurrentTrack ? false : _repeatAll,
    ));
  }

  void _setRepeatAll(bool value) {
    setState(() {
      _repeatAll = value;
      if (value) _repeatOne = false;
    });
    _schedulePlaybackSessionSave();
    unawaited(_player.setRepeatMode(
      repeatOne: _sleepAfterCurrentTrack ? false : _repeatOne,
      repeatAll: _sleepAfterCurrentTrack ? false : _repeatAll,
    ));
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
        backgroundColor: const Color(0xFF202027),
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
        backgroundColor: const Color(0xFF202027),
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
        backgroundColor: const Color(0xFF202027),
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
        backgroundColor: const Color(0xFF202027),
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
      context: context, backgroundColor: const Color(0xFF202027),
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
    unawaited(_syncNativeQueue());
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
      backgroundColor: const Color(0xFF202027),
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
      backgroundColor: const Color(0xFF202027),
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
        backgroundColor: const Color(0xFF202027),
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
    if (queueMirrorsPlaylist) {
      _schedulePlaybackSessionSave();
      unawaited(_syncNativeQueue());
    }
  }

  Future<void> _deletePlaylist(String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF202027),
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

  Future<void> _loadSavedAlbums() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('music_one_saved_albums');
      if (raw == null) return;
      final albums = (jsonDecode(raw) as List<dynamic>)
          .whereType<Map>()
          .map((item) => MusicAlbum.fromJson(Map<String, dynamic>.from(item)))
          .where((album) => album.id.isNotEmpty)
          .toList();
      if (mounted) setState(() => _savedAlbums = albums);
    } catch (_) {
      // A malformed optional album collection must not affect other library data.
    }
  }

  Future<void> _saveSavedAlbums() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('music_one_saved_albums', jsonEncode(_savedAlbums.map((album) => album.toJson()).toList()));
      await AccountService.markDirty('music_one_saved_albums');
    } catch (_) {
      if (mounted) _showMessage('Не удалось сохранить альбомы на этом устройстве.');
    }
  }

  Future<void> _toggleSavedAlbum(MusicAlbum album) async {
    if (album.id.trim().isEmpty) {
      _showMessage('У этого релиза нет ID для сохранения.');
      return;
    }
    final exists = _savedAlbums.any((item) => item.id == album.id);
    setState(() {
      if (exists) {
        _savedAlbums.removeWhere((item) => item.id == album.id);
      } else {
        _savedAlbums.insert(0, album);
      }
    });
    await _saveSavedAlbums();
    if (mounted) _showMessage(exists ? 'Альбом удалён из коллекции.' : 'Альбом сохранён в коллекцию.');
  }

  Future<void> _openSavedAlbum(MusicAlbum album) async {
    await _openCatalogTracks(
      () => _service.getAlbumTracks(album.id),
      album.name,
      album: album,
    );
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
      });
    } catch (_) {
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
      final tracks = await _catalogue.getPopular();
      if (!mounted || requestId != _popularRequestId) return;
      if (tracks.isEmpty) throw Exception('Не удалось загрузить музыку из доступных каталогов.');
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
          backgroundColor: const Color(0xFF202027),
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
    final isAudius = track.source == 'audius';
    final linkStyle = TextStyle(color: _accent, fontSize: 12, decoration: TextDecoration.underline, decorationColor: _accent.withValues(alpha: 0.55));
    final sourceStyle = const TextStyle(color: Colors.white38, fontSize: 10);
    return Wrap(
      spacing: 7,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        InkWell(
          onTap: track.artist.trim().isEmpty || isAudius ? null : () => _openArtistFromTrack(track),
          child: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: isAudius ? const TextStyle(color: Colors.white70, fontSize: 12) : linkStyle),
        ),
        const Text('·', style: TextStyle(color: Colors.white38, fontSize: 12)),
        InkWell(
          onTap: track.shareUrl.trim().isEmpty ? null : () => launchUrl(Uri.parse(track.shareUrl), mode: LaunchMode.externalApplication),
          child: Text(isAudius ? 'Audius' : 'Jamendo', style: sourceStyle),
        ),
        if (track.genres.isNotEmpty) ...[
          const Text('·', style: TextStyle(color: Colors.white38, fontSize: 12)),
          Text(track.genres.take(2).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 11)),
        ],
        if (!isAudius) ...[
          const Text('·', style: TextStyle(color: Colors.white38, fontSize: 12)),
          InkWell(
            onTap: () => _openAlbumFromTrack(track),
            child: Text(track.album.trim().isNotEmpty ? track.album : 'Релиз',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: linkStyle),
          ),
        ],
      ],
    );
  }

  Future<void> _loadMusicBrainzProfile(MusicArtist artist) async {
    final artistId = artist.id;
    if (artist.musicBrainzId.trim().isNotEmpty) {
      await _loadMusicBrainzDiscography(artist.musicBrainzId);
      return;
    }
    setState(() {
      _musicBrainzLoading = true;
      _musicBrainzError = null;
      _musicBrainzArtistMatches = [];
      _musicBrainzDiscography = [];
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('music_one_artist_mbid:$artistId') ?? '';
      if (saved.isNotEmpty) {
        if (!mounted || _catalogDetailArtist?.id != artistId) return;
        setState(() {
          _catalogDetailArtist = MusicArtist(
            id: artist.id, name: artist.name, image: artist.image,
            website: artist.website, shareUrl: artist.shareUrl,
            shortUrl: artist.shortUrl, musicBrainzId: saved,
          );
        });
        await _loadMusicBrainzDiscography(saved);
        return;
      }
      final matches = await _musicBrainz.searchArtists(artist.name);
      if (!mounted || _catalogDetailArtist?.id != artistId) return;
      final normalized = artist.name.trim().toLowerCase();
      setState(() {
        // Candidates require human verification; names and scores never auto-link.
        _musicBrainzArtistMatches = matches
            .where((item) => item.name.trim().toLowerCase() == normalized)
            .take(8)
            .toList(growable: false);
        _musicBrainzLoading = false;
      });
    } catch (error) {
      if (!mounted || _catalogDetailArtist?.id != artistId) return;
      setState(() {
        _musicBrainzError = error.toString();
        _musicBrainzLoading = false;
      });
    }
  }

  Future<void> _confirmMusicBrainzArtistMatch(
    MusicArtist artist,
    MusicBrainzArtist candidate,
  ) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF202027),
        title: const Text('Связать профили?'),
        content: Text(
          """Подтверди, что "${artist.name}" и запись MusicBrainz "${candidate.name}" — один и тот же исполнитель. ${candidate.disambiguation.isEmpty ? '' : 'Уточнение: ${candidate.disambiguation}. '}${candidate.country.isEmpty ? '' : 'Страна: ${candidate.country}. '}После подтверждения MUSIC ONE будет использовать этот ID для дискографии.""",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Подтвердить')),
        ],
      ),
    );
    if (accepted != true || !mounted || _catalogDetailArtist?.id != artist.id) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_one_artist_mbid:${artist.id}', candidate.id);
    if (!mounted) return;
    final linked = MusicArtist(
      id: artist.id, name: artist.name, image: artist.image,
      website: artist.website, shareUrl: artist.shareUrl,
      shortUrl: artist.shortUrl, musicBrainzId: candidate.id,
    );
    setState(() => _catalogDetailArtist = linked);
    await _loadMusicBrainzDiscography(candidate.id);
  }

  Future<void> _loadMusicBrainzDiscography(String artistMbid) async {
    setState(() {
      _musicBrainzLoading = true;
      _musicBrainzError = null;
      _musicBrainzArtistMatches = [];
      _musicBrainzDiscographyFilter = 'all';
      _musicBrainzDiscographyVisibleLimit = 20;
    });
    try {
      final releases = await _musicBrainz.getArtistReleaseGroups(artistMbid);
      if (!mounted || _catalogDetailArtist?.musicBrainzId != artistMbid) return;
      setState(() {
        _musicBrainzDiscography = releases;
        _musicBrainzLoading = false;
      });
    } catch (error) {
      if (!mounted || _catalogDetailArtist?.musicBrainzId != artistMbid) return;
      setState(() {
        _musicBrainzError = error.toString();
        _musicBrainzLoading = false;
      });
    }
  }

  Widget _musicBrainzDiscographySection(MusicArtist artist) {
    final linked = artist.musicBrainzId.trim().isNotEmpty;
    final sortedReleases = sortMusicBrainzDiscography(_musicBrainzDiscography);
    final filteredReleases = _musicBrainzDiscographyFilter == 'all'
        ? sortedReleases
        : sortedReleases.where((release) =>
            musicBrainzReleaseCategory(release) ==
            _musicBrainzDiscographyFilter).toList(growable: false);
    final visibleReleases = filteredReleases
        .take(_musicBrainzDiscographyVisibleLimit).toList(growable: false);

    return Container(
      margin: const EdgeInsets.only(top: 22),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B21),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.library_music_outlined,
              color: Color(0xFFFFD34E), size: 19),
          const SizedBox(width: 9),
          const Expanded(child: Text('ДИСКОГРАФИЯ MUSICBRAINZ',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900,
                  letterSpacing: 1.1))),
          if (linked) const Chip(label: Text('Профиль связан',
              style: TextStyle(fontSize: 9))),
        ]),
        const SizedBox(height: 7),
        Text(
          linked
              ? 'Релизы и обложки из внешних баз метаданных. Наличие записи не означает, что аудио доступно в каталоге.'
              : 'Выбери подтверждённую запись исполнителя. Автоматическое объединение по имени отключено.',
          style: const TextStyle(color: Colors.white54, fontSize: 11, height: 1.4),
        ),
        if (linked && _musicBrainzDiscography.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('${_musicBrainzDiscography.length} релизов · новые сначала',
              style: const TextStyle(color: Colors.white54, fontSize: 10)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ['all', 'Все'], ['albums', 'Альбомы'], ['eps', 'EP'],
            ['singles', 'Синглы'], ['other', 'Другое'],
          ].map((option) => ChoiceChip(
            label: Text(option[1]),
            selected: _musicBrainzDiscographyFilter == option[0],
            onSelected: (_) => setState(() {
              _musicBrainzDiscographyFilter = option[0];
              _musicBrainzDiscographyVisibleLimit = 20;
            }),
            visualDensity: VisualDensity.compact,
            labelStyle: const TextStyle(fontSize: 10),
          )).toList()),
        ],
        if (_musicBrainzLoading)
          const Padding(padding: EdgeInsets.all(14),
              child: Center(child: CircularProgressIndicator()))
        else if (_musicBrainzError != null)
          Padding(padding: const EdgeInsets.only(top: 10),
              child: Text('MusicBrainz временно недоступен: $_musicBrainzError',
                  style: const TextStyle(color: Colors.orangeAccent, fontSize: 11)))
        else if (!linked && _musicBrainzArtistMatches.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 10),
              child: Text('Точные совпадения не найдены. Можно продолжать пользоваться каталогом без привязки.',
                  style: TextStyle(color: Colors.white38, fontSize: 11)))
        else if (!linked)
          ..._musicBrainzArtistMatches.map((candidate) => ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(candidate.name, style: const TextStyle(
                fontSize: 12, fontWeight: FontWeight.w700)),
            subtitle: Text([
              if (candidate.disambiguation.isNotEmpty) candidate.disambiguation,
              if (candidate.country.isNotEmpty) candidate.country,
              if (candidate.type.isNotEmpty) candidate.type,
              if (candidate.score != null) 'Совпадение ${candidate.score}%',
            ].join(' · '), style: const TextStyle(color: Colors.white54, fontSize: 10)),
            trailing: TextButton(
              onPressed: () => _confirmMusicBrainzArtistMatch(artist, candidate),
              child: const Text('Это он'),
            ),
          ))
        else if (_musicBrainzDiscography.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 10),
              child: Text('В MusicBrainz пока нет групп релизов для этого исполнителя.',
                  style: TextStyle(color: Colors.white38, fontSize: 11)))
        else if (filteredReleases.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 10),
              child: Text('В этой категории релизов нет.',
                  style: TextStyle(color: Colors.white38, fontSize: 11)))
        else ...[
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, constraints) {
            const cardWidth = 148.0;
            final columns =
                (constraints.maxWidth / cardWidth).floor().clamp(1, 8).toInt();
            final width =
                ((constraints.maxWidth - (columns - 1) * 12) / columns)
                    .toDouble();
            return Wrap(
              spacing: 12,
              runSpacing: 16,
              children: visibleReleases.map((release) {
                final category = musicBrainzReleaseCategory(release);
                final categoryLabel = switch (category) {
                  'albums' => 'АЛЬБОМ',
                  'eps' => 'EP',
                  'singles' => 'СИНГЛ',
                  _ => release.primaryType.isEmpty
                      ? 'РЕЛИЗ' : release.primaryType.toUpperCase(),
                };
                final artworkUrl =
                    'https://coverartarchive.org/release-group/${release.id}/front-250';
                final releaseUrl =
                    'https://musicbrainz.org/release-group/${release.id}';
                return SizedBox(
                  width: width,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _artistExternalLink('MusicBrainz', releaseUrl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AspectRatio(
                          aspectRatio: 1,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Stack(fit: StackFit.expand, children: [
                              Container(
                                color: const Color(0xFF292932),
                                child: const Center(child: Icon(Icons.album_rounded,
                                    color: Colors.white24, size: 48)),
                              ),
                              Image.network(
                                artworkUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stack) =>
                                    const SizedBox.shrink(),
                                loadingBuilder: (context, child, progress) {
                                  if (progress == null) return child;
                                  return Container(
                                    color: const Color(0xFF292932),
                                    alignment: Alignment.center,
                                    child: const SizedBox(width: 22, height: 22,
                                        child: CircularProgressIndicator(strokeWidth: 2)),
                                  );
                                },
                              ),
                              Positioned(left: 7, top: 7, child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 4),
                                  child: Text(categoryLabel,
                                      style: const TextStyle(color: Colors.white,
                                          fontSize: 8, fontWeight: FontWeight.w900,
                                          letterSpacing: 0.5)),
                                ),
                              )),
                              Positioned(right: 7, bottom: 7, child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.68),
                                  shape: BoxShape.circle,
                                ),
                                child: const Padding(
                                  padding: EdgeInsets.all(5),
                                  child: Icon(Icons.open_in_new_rounded,
                                      color: Colors.white, size: 13),
                                ),
                              )),
                            ]),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(release.title, maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white,
                                fontSize: 11, height: 1.25,
                                fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text([
                          if (release.firstReleaseDate.isNotEmpty)
                            release.firstReleaseDate else 'Дата неизвестна',
                          if (release.secondaryTypes.isNotEmpty)
                            release.secondaryTypes.join(', '),
                        ].join(' · '), maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white54,
                                fontSize: 9, height: 1.3)),
                      ],
                    ),
                  ),
                );
              }).toList(growable: false),
            );
          }),
          if (filteredReleases.length > visibleReleases.length)
            Center(child: TextButton.icon(
              onPressed: () => setState(() {
                _musicBrainzDiscographyVisibleLimit =
                    (_musicBrainzDiscographyVisibleLimit + 20)
                        .clamp(0, filteredReleases.length).toInt();
              }),
              icon: const Icon(Icons.expand_more_rounded),
              label: Text('Показать ещё (${filteredReleases.length - visibleReleases.length})'),
            )),
        ],
      ]),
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

    final selectedAlbum = album;
    if (selectedAlbum != null && selectedAlbum.id.trim().isNotEmpty) {
      tasks.add(_loadMusicBrainzAlbum(selectedAlbum));
    }

    final selectedArtist = artist;
    if (selectedArtist != null && selectedArtist.id.trim().isNotEmpty) {
      tasks.add(_loadMusicBrainzProfile(selectedArtist));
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
              musicBrainzId: _catalogDetailArtist?.musicBrainzId.isNotEmpty == true
                  ? _catalogDetailArtist!.musicBrainzId
                  : selectedArtist.musicBrainzId,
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
      final tracks = await _catalogue.search(query.trim());
      if (!mounted || requestId != _searchRequestId) return;
      if (tracks.isEmpty) throw Exception('По этому запросу ничего не найдено в подключённых каталогах.');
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
          _background = const Color(0xFF101014);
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
          const Color(0xFF101014);
      setState(() {
        _accent = picked;
        _background = dark;
      });
    } catch (_) {
      if (mounted && _currentTrack?.id == track.id) {
        setState(() {
          _accent = defaultAccent;
          _background = const Color(0xFF101014);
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

  Future<List<AudioSource>> _buildNativeQueueSources(
    MusicTrack selectedTrack,
  ) async {
    if (selectedTrack.id.startsWith('radio:')) {
      return [
        UrlSource(
          selectedTrack.audio,
          isLive: true,
          id: selectedTrack.id,
        ),
      ];
    }

    final tracks = _queue
        .where((item) =>
            !_blacklistedTrackIds.contains(item.id) &&
            !_failedPlaybackTrackIds.contains(item.id))
        .toList();
    if (!tracks.any((item) => item.id == selectedTrack.id)) {
      final insertAt = _queueIndex.clamp(0, tracks.length).toInt();
      tracks.insert(insertAt, selectedTrack);
    }

    return Future.wait<AudioSource>(
      tracks.map((item) async {
        final offlineMatches =
            _offlineTracks.where((download) => download.track.id == item.id);
        String? offlinePath;
        if (offlineMatches.isNotEmpty) {
          final candidate = offlineMatches.first.path;
          if (await File(candidate).exists()) offlinePath = candidate;
        }
        return offlinePath == null
            ? UrlSource(item.audio, id: item.id)
            : DeviceFileSource(offlinePath, id: item.id);
      }),
    );
  }

  Future<void> _syncNativeQueue() async {
    final current = _currentTrack;
    if (current == null || current.id.startsWith('radio:')) return;
    final syncGeneration = ++_nativeQueueSyncGeneration;
    final sources = await _buildNativeQueueSources(current);
    if (!mounted || syncGeneration != _nativeQueueSyncGeneration ||
        sources.isEmpty) {
      return;
    }
    final currentIndex = sources.indexWhere((source) => source.id == current.id);
    if (currentIndex < 0) return;
    try {
      await _player.syncQueue(
        sources,
        currentIndex: currentIndex,
        repeatOne: _sleepAfterCurrentTrack ? false : _repeatOne,
        repeatAll: _sleepAfterCurrentTrack ? false : _repeatAll,
      );
    } catch (error) {
      debugPrint('MUSIC ONE native queue synchronization failed: $error');
    }
  }

  Future<void> _stopAfterCurrentTrack() async {
    if (!_sleepAfterCurrentTrack ||
        _currentTrack?.id != _sleepAfterTrackId ||
        (_currentTrack?.id.startsWith('radio:') ?? false)) {
      return;
    }
    _sleepAfterCurrentTrack = false;
    _sleepAfterTrackId = null;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (mounted) setState(() => _sleepTimerEnd = null);
    await _player.stop();
    _showMessage('Таймер сна: воспроизведение остановлено после трека.');
    await _savePlaybackSession();
  }

  void _handleNativePlaylistTrackChanged(String? trackId) {
    if (!mounted || trackId == null) return;
    if (_sleepAfterCurrentTrack &&
        _currentTrack != null &&
        _currentTrack!.id == _sleepAfterTrackId &&
        _currentTrack!.id != trackId) {
      // A native playlist transition is the per-track EOF signal. Stop at
      // this boundary instead of waiting for the entire queue to finish.
      unawaited(_stopAfterCurrentTrack());
      return;
    }
    final queueIndex = _queue.indexWhere((item) => item.id == trackId);
    if (queueIndex < 0) return;
    final track = _queue[queueIndex];
    if (_blacklistedTrackIds.contains(track.id) ||
        _failedPlaybackTrackIds.contains(track.id)) {
      return;
    }
    if (_currentTrack?.id == track.id) {
      if (_queueIndex != queueIndex) {
        setState(() => _queueIndex = queueIndex);
        _schedulePlaybackSessionSave();
      }
      return;
    }
    setState(() {
      _currentTrack = track;
      _queueIndex = queueIndex;
      _position = Duration.zero;
      _positionNotifier.value = Duration.zero;
      _duration = Duration.zero;
    });
    _updateArtworkTheme(track);
    _recentTracks.removeWhere((item) => item.id == track.id);
    _recentTracks.insert(0, track);
    _playCount++;
    _listeningHistory.insert(
      0,
      ListeningEvent(track: track, playedAt: DateTime.now()),
    );
    _refreshHomeMixes();
    if (_listeningHistory.length > 500) {
      _listeningHistory = _listeningHistory.take(500).toList();
    }
    unawaited(_saveRecent());
    unawaited(_saveListeningHistory());
    _schedulePlaybackSessionSave();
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
    final requestGeneration = ++_playbackRequestGeneration;
    if (_sleepAfterCurrentTrack) _sleepAfterTrackId = track.id;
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
      _failedPlaybackTrackIds.clear();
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
      if (!mounted || requestGeneration != _playbackRequestGeneration) return;
      final sources = await _buildNativeQueueSources(track);
      if (!mounted || requestGeneration != _playbackRequestGeneration) return;
      final initialIndex = sources.indexWhere((source) => source.id == track.id);
      if (initialIndex < 0) {
        throw StateError('Selected track is missing from the native playback queue.');
      }
      await _player.playQueue(
        sources,
        initialIndex: initialIndex,
        repeatOne: track.id.startsWith('radio:') || _sleepAfterCurrentTrack
            ? false
            : _repeatOne,
        repeatAll: track.id.startsWith('radio:') || _sleepAfterCurrentTrack
            ? false
            : _repeatAll,
      );
      if (!mounted || requestGeneration != _playbackRequestGeneration) return;
      await _player.setPlaybackRate(_playbackRate);
      if (!mounted || requestGeneration != _playbackRequestGeneration) return;
      if (resumeAt > Duration.zero) {
        await _player.seek(resumeAt);
        if (!mounted || requestGeneration != _playbackRequestGeneration) return;
        _position = resumeAt;
      _positionNotifier.value = resumeAt;
      }
      // Keep the restored position until playback and seek have both
      // succeeded, so an early autosave cannot replace it with zero.
      _pendingResumePosition = Duration.zero;
      _schedulePlaybackSessionSave();
    } catch (error) {
      if (!mounted || requestGeneration != _playbackRequestGeneration) return;
      if (track.id.startsWith('radio:')) {
        if (mounted) {
          setState(() {
            _playerState = PlayerState.stopped;
            _position = Duration.zero;
            _positionNotifier.value = Duration.zero;
            _duration = Duration.zero;
          });
        }
        rethrow;
      }
      await _handlePlaybackFailure(track, error.toString());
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
      _failedPlaybackTrackIds.remove(_currentTrack!.id);
      await _playTrack(_currentTrack!, resetQueue: false);
    }
  }

  Future<void> _playQueueTrack(MusicTrack track) async {
    _failedPlaybackTrackIds.remove(track.id);
    final index = _queue.indexWhere((item) => item.id == track.id);
    if (index >= 0) _queueIndex = index;
    await _playTrack(track, resetQueue: false);
  }

  Future<void> _handlePlaybackFailure(MusicTrack track, String details) async {
    if (!mounted || track.id.startsWith('radio:') ||
        !_failedPlaybackTrackIds.add(track.id)) {
      return;
    }

    final failedIndex = _queue.indexWhere((item) => item.id == track.id);
    final activeTrack = _currentTrack;
    final activeIndex = activeTrack == null
        ? -1
        : _queue.indexWhere((item) => item.id == activeTrack.id);
    debugPrint('MUSIC ONE media engine error [${track.id}]: $details');
    if (activeTrack != null &&
        activeTrack.id != track.id &&
        activeIndex >= 0 &&
        _playerState != PlayerState.stopped &&
        _playerState != PlayerState.completed) {
      // The native playlist has already moved on (or this was a failed
      // prefetch). Remove the bad item without opening the next track twice.
      _queueIndex = activeIndex;
      unawaited(_syncNativeQueue());
      _schedulePlaybackSessionSave();
      return;
    }
    if (failedIndex >= 0) _queueIndex = failedIndex;
    if (_currentTrack?.id == track.id) {
      setState(() {
        _playerState = PlayerState.stopped;
        _position = Duration.zero;
        _positionNotifier.value = Duration.zero;
        _duration = Duration.zero;
      });
    }
    _showMessage('Трек «${track.title}» недоступен. Пропускаем его и продолжаем очередь.');
    await _playNext(excludedTrackIds: _failedPlaybackTrackIds);
    _schedulePlaybackSessionSave();
  }

  Future<void> _playNext({Set<String> excludedTrackIds = const <String>{}}) async {
    if (_queue.isEmpty) return;
    // A track that failed during this queue run must not be retried by
    // repeat-all or by a later manual skip. A new user-selected queue clears
    // this set in _playTrack(resetQueue: true).
    final unavailableTrackIds = <String>{
      ..._failedPlaybackTrackIds,
      ...excludedTrackIds,
    };
    var next = _queueIndex + 1;
    var checked = 0;
    while (checked < _queue.length) {
      if (next >= _queue.length) {
        if (!_repeatAll) return;
        next = 0;
      }
      final candidate = _queue[next];
      if (!_blacklistedTrackIds.contains(candidate.id) &&
          !unavailableTrackIds.contains(candidate.id)) {
        _queueIndex = next;
        await _playTrack(candidate, resetQueue: false);
        return;
      }
      next++;
      checked++;
    }
    _showMessage('В очереди больше нет доступных треков для воспроизведения.');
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
      if (!_blacklistedTrackIds.contains(candidate.id) &&
          !_failedPlaybackTrackIds.contains(candidate.id)) {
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
    unawaited(_syncNativeQueue());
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
    unawaited(_syncNativeQueue());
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
          if ((key.startsWith('music_one_') && key != 'music_one_youtube_api_key') || key == 'jamendo_favorites') key: prefs.get(key),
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
          backgroundColor: const Color(0xFF202027),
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
    await VolumePreferenceStore.save(exact);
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
    if (_currentTrack?.id != track.id) {
      unawaited(_syncNativeQueue());
    }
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
      backgroundColor: const Color(0xFF202027),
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
            backgroundColor: const Color(0xFF202027),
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
        backgroundColor: const Color(0xFF202027),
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
        backgroundColor: const Color(0xFF202027),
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
      backgroundColor: const Color(0xFF1B1B21),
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
                                borderRadius: BorderRadius.circular(6),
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

  Widget _homePage() {
    final recent = _recentTracks.take(8).toList();
    final picks = (_personalRecommendations.isNotEmpty ? _personalRecommendations : (_newReleases.isNotEmpty ? _newReleases : _popular)).take(10).toList();
    final popular = _popular.take(10).toList();
    Widget cover(MusicTrack t, double size) => ClipRRect(borderRadius: BorderRadius.circular(9),
      child: SizedBox(width: size, height: size, child: t.image.isEmpty
        ? const ColoredBox(color: Color(0xFF29202F), child: Icon(Icons.music_note, color: Color(0xFFFFD34E)))
        : Image.network(t.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF29202F), child: Icon(Icons.music_note, color: Color(0xFFFFD34E))))));
    Widget title(String value, {String? action, VoidCallback? onTap}) => Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 12),
      child: Row(children: [Expanded(child: Text(value, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
        if (action != null) TextButton(onPressed: onTap, child: Text(action, style: const TextStyle(color: Color(0xFFFFD34E))))]));
    Widget rowTrack(MusicTrack t) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1), leading: cover(t, 50),
      title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      subtitle: Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFF9999A2))),
      trailing: IconButton(onPressed: () => _showTrackActions(t), icon: const Icon(Icons.more_vert, color: Color(0xFF9999A2))),
      onTap: () => _playOrToggleTrack(t));
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth > 1000;
      return ListView(padding: EdgeInsets.fromLTRB(wide ? 32 : 18, 22, wide ? 32 : 18, 40), children: [
        Row(children: [const Expanded(child: Text('Главное', style: TextStyle(fontSize: 29, fontWeight: FontWeight.w900))),
          IconButton(onPressed: () => _reinventionSelectTab(1), icon: const Icon(Icons.search, size: 25)),
          IconButton(onPressed: _showMoodGenrePicker, icon: const Icon(Icons.tune, color: Color(0xFFAAAAAF)))]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [_homePill('Для вас', true, () {}), _homePill('Тренды', false, () => _reinventionSelectTab(1))]),
        const SizedBox(height: 18),
        Container(height: wide ? 285 : 245, clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [Color(0xFF35185E), Color(0xFF9C245F), Color(0xFFE77A36), Color(0xFFFFCC45)])),
          child: Stack(children: [
            Positioned(right: -45, top: -95, child: Container(width: 320, height: 320,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white24, width: 36)))),
            Positioned(right: 80, bottom: -155, child: Container(width: 350, height: 350,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white24, width: 42)))),
            const Positioned(left: 22, top: 20, child: Text('ПЕРСОНАЛЬНАЯ МУЗЫКА', style: TextStyle(color: Colors.white70, fontSize: 9, letterSpacing: 2, fontWeight: FontWeight.w900))),
            Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.graphic_eq, size: 36, color: Colors.white),
              const SizedBox(height: 8), const Text('Моя волна', style: TextStyle(fontSize: 35, fontWeight: FontWeight.w900, color: Colors.white)),
              const SizedBox(height: 6), const Text('Музыка, которая подстраивается под тебя', style: TextStyle(color: Colors.white70, fontSize: 11)),
              const SizedBox(height: 18),
              FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF32143D)),
                onPressed: () {
                  final source = picks.isNotEmpty ? picks : _popular;
                  if (source.isNotEmpty) {
                    _playOrToggleTrack(source.first);
                  } else {
                    _loadPopular();
                  }
                },
                icon: const Icon(Icons.play_arrow), label: const Text('Слушать')),
            ])),
            Positioned(right: 12, bottom: 8, child: TextButton.icon(onPressed: _showMoodGenrePicker,
              style: TextButton.styleFrom(foregroundColor: Colors.white), icon: const Icon(Icons.tune, size: 16), label: const Text('Настроить'))),
          ])),
        if (recent.isNotEmpty) ...[
          title('Недавно слушали', action: 'История', onTap: () => _reinventionSelectTab(2)),
          SizedBox(height: 78, child: ListView.separated(scrollDirection: Axis.horizontal, itemCount: recent.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) => SizedBox(width: 220, child: InkWell(onTap: () => _playOrToggleTrack(recent[i]),
              child: Row(children: [cover(recent[i], 54), const SizedBox(width: 10), Expanded(child: Text(recent[i].title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)))]))))),
        ],
        if (_dailyMix.isNotEmpty) ...[
          title('Микс дня', action: 'Слушать', onTap: () => _playCollection(_dailyMix)),
          ..._dailyMix.take(4).map(rowTrack),
        ],
        if (_monthlyMix.isNotEmpty) ...[
          title('Твой микс месяца', action: 'Слушать', onTap: () => _playCollection(_monthlyMix)),
          ..._monthlyMix.take(4).map(rowTrack),
        ],
        if (_genreDiscoveries.values.any((tracks) => tracks.isNotEmpty)) ...[
          title('По твоим жанрам'),
          ..._genreDiscoveries.entries.where((entry) => entry.value.isNotEmpty).take(3).map((entry) {
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Text(entry.key, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800))),
              ...entry.value.take(3).map(rowTrack),
            ]);
          }),
        ],
        title('Подборки музыки'),
        GridView.count(crossAxisCount: wide ? 3 : 1, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: wide ? 3.7 : 5.2,
          children: [
            _homeQuickCard('Премьера', 'Новые релизы и открытия', Icons.auto_awesome, const Color(0xFFFF7E9D), () => _reinventionSelectTab(1)),
            _homeQuickCard('Плейлист дня', 'Подборка для тебя', Icons.today, const Color(0xFFB78BFF), () {
              if (picks.isNotEmpty) {
                _playOrToggleTrack(picks.first);
              }
            }),
            _homeQuickCard('Мне нравится', '${_favorites.length} треков', Icons.favorite, const Color(0xFFFF6A87), () => _reinventionSelectTab(2)),
          ]),
        title('Новые релизы', action: 'Все', onTap: () => _reinventionSelectTab(1)),
        if (picks.isEmpty && _loading) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else if (picks.isEmpty) _messageState('Пока нет рекомендаций', _error ?? 'Открой поиск или обнови каталог.')
        else SizedBox(height: 205, child: ListView.separated(scrollDirection: Axis.horizontal, itemCount: picks.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (context, i) => SizedBox(width: 148, child: InkWell(onTap: () => _playOrToggleTrack(picks[i]),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [cover(picks[i], 148), const SizedBox(height: 8),
              Text(picks[i].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              Text(picks[i].artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Color(0xFF9999A2)))]))))),
        title('Популярное', action: 'Весь каталог', onTap: () => _reinventionSelectTab(1)),
        if (popular.isEmpty && _loading) const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
        else if (popular.isEmpty) _messageState('Каталог пока не загрузился', _error ?? 'Проверь подключение и попробуй ещё раз.')
        else ...popular.map(rowTrack),
        if (_favorites.isNotEmpty) ...[title('Мне нравится', action: 'Открыть', onTap: () => _reinventionSelectTab(2)), ..._favorites.take(4).map(rowTrack)],
      ]);
    });
  }

  Widget _homePill(String label, bool active, VoidCallback tap) => InkWell(onTap: tap, borderRadius: BorderRadius.circular(20),
    child: Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(color: active ? const Color(0xFFFFD34E) : const Color(0xFF24242B), borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: TextStyle(color: active ? const Color(0xFF191919) : Colors.white, fontWeight: FontWeight.w800, fontSize: 11))));

  Widget _homeQuickCard(String name, String subtitle, IconData icon, Color color, VoidCallback tap) => InkWell(
    onTap: tap, borderRadius: BorderRadius.circular(10),
    child: Container(padding: const EdgeInsets.all(13), decoration: BoxDecoration(color: const Color(0xFF1B1B21), borderRadius: BorderRadius.circular(10)),
      child: Row(children: [Container(width: 42, height: 42, decoration: BoxDecoration(color: color.withValues(alpha: .18), borderRadius: BorderRadius.circular(8)), child: Icon(icon, color: color)),
        const SizedBox(width: 11), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
          const SizedBox(height: 3), Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF9999A2), fontSize: 10))]))])));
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
        ...visibleAlbums.map((album) => Card(color: const Color(0xFF10242D), child: ListTile(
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
      _messageState('Официальные клипы', 'Открой плеер композиции и включи раздел «Видеоклип», чтобы найти точное совпадение на YouTube.'),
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
              colors: [_accent.withValues(alpha: .34), const Color(0xFF10242D), const Color(0xFF10242D)]),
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
            const Text('Открытый каталог · Jamendo + Audius', style: TextStyle(color: Colors.white54, fontSize: 12)),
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
        _musicBrainzDiscographySection(artist),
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

  Future<void> _loadMusicBrainzAlbum(MusicAlbum album) async {
    final albumId = album.id;
    setState(() {
      _musicBrainzLoading = true;
      _musicBrainzError = null;
      _musicBrainzReleaseMatches = [];
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('music_one_album_mbid:$albumId') ?? '';
      if (saved.isNotEmpty) {
        final rows = await _musicBrainz.searchReleaseGroups(album.name, artist: album.artist);
        if (!mounted || _catalogDetailAlbum?.id != albumId) return;
        setState(() {
          _musicBrainzReleaseMatches = rows.where((row) => row.id == saved).toList();
          _catalogDetailAlbum = MusicAlbum(
            id: album.id, name: album.name, artist: album.artist,
            image: album.image, artistId: album.artistId,
            releaseDate: album.releaseDate, shareUrl: album.shareUrl,
            musicBrainzId: saved,
          );
          _musicBrainzLoading = false;
        });
        return;
      }
      final rows = await _musicBrainz.searchReleaseGroups(album.name, artist: album.artist);
      if (!mounted || _catalogDetailAlbum?.id != albumId) return;
      final normalized = album.name.trim().toLowerCase();
      setState(() {
        _musicBrainzReleaseMatches = rows
            .where((row) => row.title.trim().toLowerCase() == normalized)
            .take(8)
            .toList(growable: false);
        _musicBrainzLoading = false;
      });
    } catch (error) {
      if (!mounted || _catalogDetailAlbum?.id != albumId) return;
      setState(() {
        _musicBrainzError = error.toString();
        _musicBrainzLoading = false;
      });
    }
  }

  Future<void> _confirmMusicBrainzAlbumMatch(
    MusicAlbum album,
    MusicBrainzReleaseGroup candidate,
  ) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF202027),
        title: const Text('Связать релизы?'),
        content: Text(
          """Подтверди, что "${album.name}" исполнителя "${album.artist}" соответствует релизу "${candidate.title}". ${candidate.firstReleaseDate.isEmpty ? '' : 'Дата: ${candidate.firstReleaseDate}. '}Это свяжет метаданные, но не добавит аудиофайлы.""",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Подтвердить')),
        ],
      ),
    );
    if (accepted != true || !mounted || _catalogDetailAlbum?.id != album.id) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_one_album_mbid:${album.id}', candidate.id);
    if (!mounted) return;
    setState(() {
      _catalogDetailAlbum = MusicAlbum(
        id: album.id, name: album.name, artist: album.artist,
        image: album.image, artistId: album.artistId,
        releaseDate: album.releaseDate, shareUrl: album.shareUrl,
        musicBrainzId: candidate.id,
      );
      _musicBrainzReleaseMatches = [candidate];
    });
  }

  Widget _musicBrainzAlbumSection(MusicAlbum album) {
    final linked = album.musicBrainzId.trim().isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(top: 22),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B21),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('МЕТАДАННЫЕ РЕЛИЗА · MUSICBRAINZ',
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
        const SizedBox(height: 7),
        const Text('Связь выполняется только после подтверждения. MusicBrainz не предоставляет аудио или права на обложку.',
          style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.4)),
        if (_musicBrainzLoading)
          const Padding(padding: EdgeInsets.all(14), child: Center(child: CircularProgressIndicator()))
        else if (_musicBrainzError != null)
          Padding(padding: const EdgeInsets.only(top: 10), child: Text(
            'MusicBrainz временно недоступен: $_musicBrainzError',
            style: const TextStyle(color: Colors.orangeAccent, fontSize: 11),
          ))
        else if (_musicBrainzReleaseMatches.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 10), child: Text(
            'Подходящие записи не найдены.',
            style: TextStyle(color: Colors.white38, fontSize: 11),
          ))
        else
          ..._musicBrainzReleaseMatches.map((release) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.album_outlined, color: Color(0xFFFFD34E)),
            title: Text(release.title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            subtitle: Text([
              if (release.primaryType.isNotEmpty) release.primaryType,
              if (release.firstReleaseDate.isNotEmpty) release.firstReleaseDate,
              if (release.artists.isNotEmpty) release.artists.map((item) => item.name).join(', '),
            ].join(' · '), style: const TextStyle(color: Colors.white54, fontSize: 10)),
            trailing: linked
                ? const Icon(Icons.verified_rounded, color: Color(0xFF65D9B5))
                : TextButton(
                    onPressed: () => _confirmMusicBrainzAlbumMatch(album, release),
                    child: const Text('Это релиз'),
                  ),
          )),
      ]),
    );
  }

  Widget _albumPage(MusicAlbum album) {
    final tracks = _searchResults;
    final date = album.releaseDate.trim();
    final artist = album.artist.trim();
    final matchedRelease = _musicBrainzReleaseMatches.isNotEmpty
        ? _musicBrainzReleaseMatches.first
        : null;
    final releaseDate = matchedRelease?.firstReleaseDate.trim().isNotEmpty == true
        ? matchedRelease!.firstReleaseDate.trim()
        : date;
    final releaseYear = releaseDate.length >= 4
        ? releaseDate.substring(0, 4)
        : '';
    final releaseType = matchedRelease?.primaryType.trim().isNotEmpty == true
        ? matchedRelease!.primaryType.trim()
        : 'Релиз';
    final secondaryTypes = matchedRelease?.secondaryTypes ?? const <String>[];
    final albumGenres = tracks.expand((track) => track.genres).map((genre) => genre.trim()).where((genre) => genre.isNotEmpty).toSet().toList()..sort();
    final knownDurations = tracks.where((track) => track.duration > 0).fold<int>(0, (sum, track) => sum + track.duration);
    final allDurationsKnown = tracks.isNotEmpty && tracks.every((track) => track.duration > 0);
    final saved = _savedAlbums.any((item) => item.id == album.id);
    String formatAlbumDuration(int seconds) {
      final hours = seconds ~/ 3600;
      final minutes = (seconds % 3600) ~/ 60;
      return hours > 0 ? '$hours ч $minutes мин' : '$minutes мин';
    }

    Widget albumArtwork(double size) => GestureDetector(
      onTap: album.image.isEmpty ? null : () => _showProfileImage(album.image),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          width: size,
          height: size,
          child: album.image.isNotEmpty
              ? Image.network(
                  album.image,
                  fit: BoxFit.cover,
                  cacheWidth: 640,
                  cacheHeight: 640,
                  errorBuilder: (_, _, _) => _coverPlaceholder(),
                )
              : _coverPlaceholder(),
        ),
      ),
    );

    Widget albumDetails({required bool centered}) => Column(
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(
          album.id.isEmpty ? 'ОТДЕЛЬНЫЙ РЕЛИЗ' : releaseType.toUpperCase(),
          textAlign: centered ? TextAlign.center : TextAlign.start,
          style: TextStyle(
            color: _accent,
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.6,
          ),
        ),
        const SizedBox(height: 9),
        Text(
          album.name,
          textAlign: centered ? TextAlign.center : TextAlign.start,
          style: const TextStyle(
            fontSize: 27,
            height: 1.08,
            fontWeight: FontWeight.w900,
            letterSpacing: -.6,
          ),
        ),
        if (artist.isNotEmpty) ...[
          const SizedBox(height: 9),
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
                  () => _service.getArtistTracks(
                    album.artistId,
                    artistName: artist,
                  ),
                  artist,
                  artist: artistInfo,
                ));
              }
            },
            child: Text(
              artist,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              style: TextStyle(
                color: _accent,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ],
        const SizedBox(height: 11),
        Wrap(
          alignment: centered ? WrapAlignment.center : WrapAlignment.start,
          spacing: 7,
          runSpacing: 7,
          children: [
            if (releaseYear.isNotEmpty)
              _catalogMetadataChip(Icons.calendar_today_rounded, releaseYear),
            _catalogMetadataChip(
              Icons.music_note_rounded,
              _catalogLoading && tracks.isEmpty
                  ? 'Загрузка треков'
                  : '${tracks.length} треков',
            ),
            if (knownDurations > 0)
              _catalogMetadataChip(Icons.schedule_rounded,
                '${allDurationsKnown ? '' : '≈ '}${formatAlbumDuration(knownDurations)}'),
            ...secondaryTypes.take(2).map(
              (type) => _catalogMetadataChip(Icons.label_outline_rounded, type),
            ),
          ],
        ),
        if (albumGenres.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('ЖАНРЫ ТРЕКОВ', textAlign: centered ? TextAlign.center : TextAlign.start,
            style: const TextStyle(color: Colors.white38, fontSize: 8, letterSpacing: 1.2, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, alignment: centered ? WrapAlignment.center : WrapAlignment.start,
            children: albumGenres.take(5).map((genre) => _catalogMetadataChip(Icons.sell_outlined, genre)).toList()),
        ],
        const SizedBox(height: 17),
        Wrap(
          alignment: centered ? WrapAlignment.center : WrapAlignment.start,
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: tracks.isEmpty ? null : () => _playCollection(tracks),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Слушать'),
            ),
            OutlinedButton.icon(
              onPressed: tracks.isEmpty
                  ? null
                  : () => _playCollection(tracks, shuffle: true),
              icon: const Icon(Icons.shuffle_rounded),
              label: const Text('Перемешать'),
            ),
            OutlinedButton.icon(
              onPressed: album.id.isEmpty ? null : () => _toggleSavedAlbum(album),
              icon: Icon(saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded),
              label: Text(saved ? 'В коллекции' : 'Сохранить'),
            ),
          ],
        ),
      ],
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _closeArtistPage,
            icon: const Icon(Icons.arrow_back_rounded),
            label: const Text('Назад к каталогу'),
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(builder: (context, constraints) {
          final wide = constraints.maxWidth >= 620;
          return Container(
            padding: EdgeInsets.all(wide ? 24 : 18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  _accent.withValues(alpha: .28),
                  const Color(0xFF10242D),
                  const Color(0xFF171B24),
                ],
              ),
              border: Border.all(color: _accent.withValues(alpha: .24)),
            ),
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      albumArtwork(220),
                      const SizedBox(width: 26),
                      Expanded(child: albumDetails(centered: false)),
                    ],
                  )
                : Column(
                    children: [
                      albumArtwork(190),
                      const SizedBox(height: 20),
                      albumDetails(centered: true),
                    ],
                  ),
          );
        }),
        _musicBrainzAlbumSection(album),
        const SizedBox(height: 22),
        Text(
          'ТРЕКИ РЕЛИЗА · ${tracks.length}',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 10),
        if (_catalogLoading && tracks.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(25),
              child: CircularProgressIndicator(),
            ),
          )
        else if (_catalogError != null && tracks.isEmpty)
          _messageState('Не удалось загрузить релиз', _catalogError!)
        else if (tracks.isEmpty)
          _messageState(
            'Треков пока нет',
            'Каталог не вернул композиции этого релиза. Метаданные альбома не означают, что аудио доступно для прослушивания.',
          )
        else
          _trackContent(tracks, showCatalogHeader: false),
        if (album.shareUrl.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          _artistExternalLink('Открыть страницу релиза', album.shareUrl),
        ],
      ],
    );
  }

  Widget _catalogMetadataChip(IconData icon, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Colors.white.withValues(alpha: .09)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: Colors.white60),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _searchPage() {
    if (_catalogDetailArtist != null) return _artistPage(_catalogDetailArtist!);
    if (_catalogDetailAlbum != null) return _albumPage(_catalogDetailAlbum!);
    final query = _searchController.text.trim();
    final options = const [(0, 'Треки'), (1, 'Артисты'), (2, 'Альбомы')];
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 42),
      children: [
        const Text('ПОИСК МУЗЫКИ', style: TextStyle(color: Color(0xFFFFD34E), fontSize: 8, letterSpacing: 2, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        const Text('Найди музыку\\nпод своё настроение', style: TextStyle(fontSize: 34, height: 1.0, letterSpacing: -1.5, fontWeight: FontWeight.w900)),
        const SizedBox(height: 22),
        TextField(
          controller: _searchController,
          autofocus: false,
          textInputAction: TextInputAction.search,
          onChanged: (value) {
            _catalogSearchDebounce?.cancel();
            final requestId = ++_catalogRequestId;
            _searchRequestId++;
            final enough = value.trim().length >= 2;
            setState(() {
              _searching = _catalogMode == 0 && enough;
              _catalogLoading = _catalogMode != 0 && enough;
              _searchError = null;
              _catalogError = null;
              _searchResults = [];
              _artistResults = [];
              _albumResults = [];
            });
            if (!enough) return;
            _catalogSearchDebounce = Timer(const Duration(milliseconds: 420), () {
              if (mounted && requestId == _catalogRequestId) _runCatalogSearch(value);
            });
          },
          onSubmitted: (value) {
            _catalogSearchDebounce?.cancel();
            _runCatalogSearch(value);
          },
          decoration: InputDecoration(
            hintText: 'Трек, артист, альбом или настроение',
            prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFFFFD34E)),
            suffixIcon: query.isEmpty ? null : IconButton(
              tooltip: 'Очистить',
              onPressed: () {
                _searchController.clear();
                setState(() {
                  _searchResults = [];
                  _artistResults = [];
                  _albumResults = [];
                  _searchError = null;
                  _catalogError = null;
                });
              },
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ),
        const SizedBox(height: 15),
        Row(children: [
          for (final option in options)
            Expanded(child: Padding(
              padding: EdgeInsets.only(right: option.$1 == 2 ? 0 : 7),
              child: InkWell(
                onTap: () {
                  setState(() {
                    _catalogMode = option.$1;
                    _catalogLoading = false;
                    _searching = false;
                    _searchResults = [];
                    _artistResults = [];
                    _albumResults = [];
                  });
                  if (_searchController.text.trim().length >= 2) _runCatalogSearch(_searchController.text);
                },
                borderRadius: BorderRadius.circular(7),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: _catalogMode == option.$1 ? const Color(0xFFFFD34E) : const Color(0xFF202027),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: _catalogMode == option.$1 ? const Color(0xFFFFD34E) : const Color(0xFF34343D)),
                  ),
                  child: Center(child: Text(option.$2, style: TextStyle(
                    color: _catalogMode == option.$1 ? const Color(0xFF171717) : const Color(0xFFB9BDC5),
                    fontSize: 11, fontWeight: FontWeight.w900,
                  ))),
                ),
              ),
            )),
        ]),
        if (_searchHistory.isNotEmpty && query.isEmpty) ...[
          const SizedBox(height: 26),
          Row(children: [
            const Expanded(child: Text('ПОСЛЕДНИЕ ЗАПРОСЫ', style: TextStyle(color: Color(0xFF858B95), fontSize: 8, letterSpacing: 1.5, fontWeight: FontWeight.w900))),
            TextButton(onPressed: _clearSearchHistory, child: const Text('Очистить')),
          ]),
          Wrap(spacing: 7, runSpacing: 7, children: _searchHistory.map((item) => ActionChip(
            avatar: const Icon(Icons.history_rounded, size: 14),
            label: Text(item),
            onPressed: () {
              _searchController.text = item;
              _runCatalogSearch(item);
            },
          )).toList()),
        ],
        const SizedBox(height: 25),
        if (_catalogLoading || _searching)
          const Center(child: Padding(padding: EdgeInsets.all(28), child: CircularProgressIndicator()))
        else if (_catalogError != null || _searchError != null)
          Padding(padding: const EdgeInsets.all(16), child: Text(_catalogError ?? _searchError!, style: const TextStyle(color: Colors.orangeAccent)))
        else if (query.length < 2)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Column(children: [
              Icon(Icons.radar_rounded, size: 42, color: Color(0xFF555C66)),
              SizedBox(height: 12),
              Text('Начни с названия или имени', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
              SizedBox(height: 5),
              Text('Мы найдём треки, артистов и релизы в каталоге.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF858B95), fontSize: 11)),
            ]),
          )
        else if (_catalogMode == 0)
          _visibleCatalogResults.isEmpty
            ? const Padding(padding: EdgeInsets.all(18), child: Text('Ничего не найдено. Попробуй другой запрос.', style: TextStyle(color: Color(0xFF858B95))))
            : _trackContent(_visibleCatalogResults)
        else if (_catalogMode == 1) ...[
          if (_artistResults.isEmpty)
            const Padding(padding: EdgeInsets.all(18), child: Text('Артисты не найдены.', style: TextStyle(color: Color(0xFF858B95))))
          else
            ..._artistResults.map((artist) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(color: const Color(0xFF202027), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF292D35))),
                child: ListTile(
                  leading: _artistAvatar(artist.image, size: 48),
                  title: Text(artist.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                  subtitle: const Text('ИСПОЛНИТЕЛЬ', style: TextStyle(fontSize: 8, letterSpacing: 1.1)),
                  trailing: IconButton(
                    onPressed: () => _togglePreferredArtist(artist),
                    icon: Icon(_preferredArtists.any((saved) => saved.id == artist.id) ? Icons.star_rounded : Icons.star_border_rounded,
                      color: _preferredArtists.any((saved) => saved.id == artist.id) ? const Color(0xFFFFD34E) : const Color(0xFF858B95)),
                  ),
                  onTap: () => _openCatalogTracks(() => _service.getArtistTracks(artist.id, artistName: artist.name), artist.name, artist: artist),
                ),
              )),
        ] else ...[
          if (_albumResults.isEmpty)
            const Padding(padding: EdgeInsets.all(18), child: Text('Альбомы не найдены.', style: TextStyle(color: Color(0xFF858B95))))
          else
            ..._albumResults.map((album) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(color: const Color(0xFF202027), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF292D35))),
                child: ListTile(
                  leading: ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(width: 48, height: 48,
                    child: album.image.isEmpty ? _coverPlaceholder() : Image.network(album.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _coverPlaceholder()))),
                  title: Text(album.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                  subtitle: Text(album.artist, style: const TextStyle(fontSize: 10, color: Color(0xFF858B95))),
                  trailing: IconButton(onPressed: () => _playAlbum(album), icon: const Icon(Icons.play_circle_fill_rounded, color: Color(0xFFFFD34E), size: 26)),
                  onTap: () => _openCatalogTracks(() => _service.getAlbumTracks(album.id), album.name, album: album),
                ),
              )),
        ],
      ],
    );
  }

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
        backgroundColor: const Color(0xFF12303A),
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
    if (queueMirrorsPlaylist) {
      _schedulePlaybackSessionSave();
      unawaited(_syncNativeQueue());
    }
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
        backgroundColor: const Color(0xFF12303A),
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
    if (queueMirrorsPlaylist) {
      _schedulePlaybackSessionSave();
      unawaited(_syncNativeQueue());
    }
    if (mounted) _showMessage('Удалено повторов: $removedCount.');
  }

  Widget _libraryPage() {
    final visiblePlaylists = filterAndSortPlaylists(playlists: _playlists, query: _playlistSearchQuery, sortMode: _playlistSortMode);
    final activeName = _activePlaylistName;
    final smartMixes = buildSmartMixes(favorites: _favorites, recent: _recentTracks,
      playlists: _playlists.values.expand((tracks) => tracks), recommendations: _personalRecommendations);
    final activeSmartMix = activeName != null && activeName.startsWith('__smart_')
      ? smartMixes.where((mix) => activeName == '__smart_${mix.id}__').firstOrNull : null;
    final activeTracks = activeSmartMix?.tracks ??
      (activeName == '__downloads__' ? _offlineTracks.map((item) => item.track).toList()
      : activeName == '__favorites__' ? _favorites : activeName == '__recent__' ? _recentTracks
      : activeName == '__blacklist__' ? _blacklistedTracks : activeName == null ? null : _playlists[activeName]);
    final visibleTracks = activeTracks == null ? <MusicTrack>[] : filterAndSortLibraryTracks(
      tracks: activeTracks, query: _librarySearchQuery, sortMode: _librarySortMode,
      durationFilter: _libraryDurationFilter, playableOnly: _libraryPlayableOnly, genreFilter: _libraryGenreFilter);
    final special = activeName == '__downloads__' || activeName == '__favorites__' ||
      activeName == '__recent__' || activeName == '__blacklist__' || activeName?.startsWith('__smart_') == true;

    Widget heading(String eyebrow, String title) => Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(eyebrow, style: const TextStyle(color: Color(0xFFFFD34E), fontSize: 8, letterSpacing: 1.8, fontWeight: FontWeight.w900)),
        const SizedBox(height: 5), Text(title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -.7)),
      ]),
    );

    Widget collectionCard(String id, String title, String subtitle, IconData icon, int count, Color tint) {
      final selected = activeName == id;
      return InkWell(onTap: () => setState(() {
        _activePlaylistName = id; _playlistSelectionMode = false; _selectedPlaylistTrackIds.clear();
      }), borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(duration: const Duration(milliseconds: 160), padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(color: selected ? const Color(0xFF29202F) : const Color(0xFF1B1B21),
            borderRadius: BorderRadius.circular(8), border: Border.all(color: selected ? const Color(0xFFFFD34E) : const Color(0xFF292D35))),
          child: Row(children: [
            Container(width: 42, height: 42, decoration: BoxDecoration(color: tint.withValues(alpha: .12), borderRadius: BorderRadius.circular(7)),
              child: Icon(icon, color: tint, size: 20)),
            const SizedBox(width: 11),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4), Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, color: Color(0xFF858B95))),
            ])),
            Text('$count', style: const TextStyle(fontSize: 11, color: Color(0xFF858B95), fontWeight: FontWeight.w800)),
            const SizedBox(width: 5), const Icon(Icons.arrow_outward_rounded, color: Color(0xFF686F7A), size: 15),
          ]),
        ),
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 900;
      final pad = wide ? 34.0 : 17.0;
      return ListView(padding: EdgeInsets.fromLTRB(pad, 25, pad, 42), children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('ТВОЯ КОЛЛЕКЦИЯ', style: TextStyle(color: Color(0xFFFFD34E), fontSize: 8, letterSpacing: 2, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(activeName == null ? 'Коллекция.' : activeName == '__favorites__' ? 'Избранное.' :
              activeName == '__recent__' ? 'История.' : activeName == '__downloads__' ? 'Офлайн.' :
              activeName == '__blacklist__' ? 'Исключения.' : activeSmartMix?.title ?? '$activeName.',
              style: const TextStyle(fontSize: 35, height: 1, letterSpacing: -1.6, fontWeight: FontWeight.w900)),
          ])),
          if (activeName == null) PopupMenuButton<String>(tooltip: 'Добавить в коллекцию',
            onSelected: (value) { if (value == 'new') _createPlaylist(); if (value == 'import') _importPlaylist(); if (value == 'm3u') _importM3uPlaylist(); },
            itemBuilder: (_) => const [PopupMenuItem(value: 'new', child: Text('Новый плейлист')),
              PopupMenuItem(value: 'import', child: Text('Импорт плейлиста')), PopupMenuItem(value: 'm3u', child: Text('Импорт M3U / M3U8'))],
            child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFFFD34E), borderRadius: BorderRadius.circular(7)),
              child: const Icon(Icons.add_rounded, color: Color(0xFF171717))))
          else IconButton(tooltip: 'Назад к коллекции', onPressed: () => setState(() {
            _activePlaylistName = null; _playlistSelectionMode = false; _selectedPlaylistTrackIds.clear();
          }), icon: const Icon(Icons.arrow_back_rounded)),
        ]),
        const SizedBox(height: 8),
        Text(activeName == null ? 'Всё, что ты сохранил, слушал и собрал.' :
          activeSmartMix?.description ?? '${activeTracks?.length ?? 0} композиций в этой подборке.',
          style: const TextStyle(color: Color(0xFF858B95), fontSize: 11)),
        if (activeName == null) ...[
          heading('QUICK ACCESS', 'Твоя музыка'),
          GridView.count(crossAxisCount: wide ? 2 : 1, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: wide ? 4.8 : 4.1,
            children: [
              collectionCard('__favorites__', 'Избранное', 'Композиции с сердечком', Icons.favorite_rounded, _favorites.length, const Color(0xFFFFD34E)),
              collectionCard('__recent__', 'История', 'Недавно прослушанное', Icons.history_rounded, _recentTracks.length, const Color(0xFF8FA8FF)),
              collectionCard('__downloads__', 'Офлайн', 'Доступно без сети', Icons.download_rounded, _offlineTracks.length, const Color(0xFF65D9B5)),
              collectionCard('__blacklist__', 'Исключения', 'Не включать эти треки', Icons.block_rounded, _blacklistedTracks.length, const Color(0xFFE58A8A)),
            ]),
          if (smartMixes.isNotEmpty) ...[
            heading('AUTOMATIC SELECTION', 'Миксы для тебя'),
            ...smartMixes.map((mix) => Padding(padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(onTap: () => setState(() => _activePlaylistName = '__smart_${mix.id}__'), borderRadius: BorderRadius.circular(8),
                child: Container(padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(color: const Color(0xFF1B1B21), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF292D35))),
                  child: Row(children: [
                    const Icon(Icons.auto_awesome_rounded, color: Color(0xFFFFD34E), size: 20), const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(mix.title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 3), Text(mix.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, color: Color(0xFF858B95))),
                    ])),
                    Text('${mix.tracks.length}', style: const TextStyle(fontSize: 10, color: Color(0xFF858B95))),
                    const SizedBox(width: 8), const Icon(Icons.arrow_forward_rounded, size: 16, color: Color(0xFF858B95)),
                  ]),
                ),
              ),
            )),
          ],
          heading('SAVED ALBUMS', 'Альбомы в коллекции'),
          if (_savedAlbums.isEmpty)
            _messageState('Здесь пока пусто', 'Сохраняй альбомы на их страницах — они появятся в этой коллекции.')
          else
            ..._savedAlbums.map((album) => Padding(padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(onTap: () => _openSavedAlbum(album), borderRadius: BorderRadius.circular(8),
                child: Container(padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: const Color(0xFF1B1B21), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF292D35))),
                  child: Row(children: [
                    ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(width: 48, height: 48,
                      child: album.image.isNotEmpty ? Image.network(album.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _coverPlaceholder()) : _coverPlaceholder())),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 4), Text(album.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, color: Color(0xFF858B95))),
                    ])),
                    IconButton(tooltip: 'Убрать из коллекции', onPressed: () => _toggleSavedAlbum(album), icon: const Icon(Icons.bookmark_remove_outlined, color: Colors.white54)),
                    const Icon(Icons.chevron_right_rounded, color: Color(0xFF686F7A)),
                  ]),
                ),
              ),
            )),
          heading('MADE BY YOU', 'Плейлисты'),
          Row(children: [
            Expanded(child: Text('${visiblePlaylists.length} / ${_playlists.length} подборок', style: const TextStyle(color: Color(0xFF858B95), fontSize: 10))),
            TextButton.icon(onPressed: _createPlaylist, icon: const Icon(Icons.add_rounded, size: 16), label: const Text('Создать')),
          ]),
          if (_playlists.isNotEmpty) ...[
            TextField(controller: _playlistSearchController, onChanged: (value) => setState(() => _playlistSearchQuery = value),
              decoration: InputDecoration(hintText: 'Найти плейлист', prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _playlistSearchQuery.isEmpty ? null : IconButton(onPressed: () {
                  _playlistSearchController.clear(); setState(() => _playlistSearchQuery = '');
                }, icon: const Icon(Icons.close_rounded)))),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(initialValue: _playlistSortMode, decoration: const InputDecoration(labelText: 'Порядок сортировки'),
              items: const [
                DropdownMenuItem(value: 'custom', child: Text('Мой порядок')), DropdownMenuItem(value: 'nameAsc', child: Text('А–Я')),
                DropdownMenuItem(value: 'nameDesc', child: Text('Я–А')), DropdownMenuItem(value: 'tracksDesc', child: Text('Больше треков')),
                DropdownMenuItem(value: 'tracksAsc', child: Text('Меньше треков')), DropdownMenuItem(value: 'durationDesc', child: Text('Дольше слушать')),
              ], onChanged: (value) { if (value != null) setState(() => _playlistSortMode = value); }),
            const SizedBox(height: 10),
            if (visiblePlaylists.isEmpty) _messageState('Ничего не найдено', 'Попробуй изменить поисковый запрос.')
            else ...visiblePlaylists.map((entry) => Padding(padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(onTap: () => setState(() {
                _activePlaylistName = entry.key; _playlistSelectionMode = false; _selectedPlaylistTrackIds.clear();
              }), borderRadius: BorderRadius.circular(8),
                child: Container(padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: const Color(0xFF1B1B21), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF292D35))),
                  child: Row(children: [
                    ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(width: 48, height: 48,
                      child: entry.value.isNotEmpty && entry.value.first.image.isNotEmpty
                        ? Image.network(entry.value.first.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _coverPlaceholder()) : _coverPlaceholder())),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(entry.key, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 4), Text('${entry.value.length} треков', style: const TextStyle(fontSize: 9, color: Color(0xFF858B95))),
                    ])),
                    PopupMenuButton<String>(onSelected: (action) {
                      if (action == 'export') {
                        _exportPlaylist(entry.key);
                      }
                      if (action == 'duplicate') {
                        _duplicatePlaylist(entry.key);
                      }
                      if (action == 'rename') {
                        _renamePlaylist(entry.key);
                      }
                      if (action == 'delete') {
                        _deletePlaylist(entry.key);
                      }
                    }, itemBuilder: (_) => const [
                      PopupMenuItem(value: 'export', child: Text('Экспортировать')), PopupMenuItem(value: 'duplicate', child: Text('Создать копию')),
                      PopupMenuItem(value: 'rename', child: Text('Переименовать')), PopupMenuItem(value: 'delete', child: Text('Удалить')),
                    ]),
                    const Icon(Icons.chevron_right_rounded, color: Color(0xFF686F7A)),
                  ]),
                ),
              ),
            )),
          ] else _messageState('Создай первый плейлист', 'Собирай любимые композиции в собственные подборки.'),
        ] else ...[
          const SizedBox(height: 18),
          Row(children: [
            Expanded(child: FilledButton.icon(onPressed: visibleTracks.isEmpty ? null : () => _playCollection(visibleTracks),
              icon: const Icon(Icons.play_arrow_rounded), label: const Text('Слушать всё'))),
            const SizedBox(width: 8),
            IconButton(tooltip: 'Перемешать', onPressed: visibleTracks.isEmpty ? null : () => _playCollection(visibleTracks, shuffle: true), icon: const Icon(Icons.shuffle_rounded)),
            if (special) IconButton(tooltip: 'Очистить список',
              onPressed: visibleTracks.isEmpty ? null : () => _confirmClearCurrentLibraryList(activeName), icon: const Icon(Icons.delete_outline_rounded, color: Colors.orangeAccent)),
            if (!special && !_playlistSelectionMode) IconButton(
              tooltip: 'Выбрать несколько треков', onPressed: () => setState(() => _playlistSelectionMode = true),
              icon: const Icon(Icons.checklist_rounded)),
            if (!special && _playlistSelectionMode) ...[
              Text('${_selectedPlaylistTrackIds.length}', style: const TextStyle(color: Color(0xFFFFD34E), fontSize: 10, fontWeight: FontWeight.w900)),
              PopupMenuButton<String>(
                tooltip: 'Действия с выбранными треками',
                onSelected: (action) {
                  if (action == 'play') {
                _playSelectedPlaylistTracks(activeName);
              }
                  if (action == 'queue') {
                _addSelectedTracksToQueue(activeName);
              }
                  if (action == 'copy') {
                _copySelectedPlaylistTracks(activeName);
              }
                  if (action == 'move') {
                _moveSelectedPlaylistTracks(activeName);
              }
                  if (action == 'favorites') {
                _addSelectedTracksToFavorites(activeName);
              }
                  if (action == 'invert') {
                _invertVisiblePlaylistSelection(visibleTracks);
              }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'play', child: Text('Слушать выбранные')),
                  PopupMenuItem(value: 'queue', child: Text('Добавить в очередь')),
                  PopupMenuItem(value: 'copy', child: Text('Копировать в другой плейлист')),
                  PopupMenuItem(value: 'move', child: Text('Переместить в другой плейлист')),
                  PopupMenuItem(value: 'favorites', child: Text('Добавить в избранное')),
                  PopupMenuItem(value: 'invert', child: Text('Инвертировать выбор')),
                ],
              ),
              IconButton(tooltip: 'Удалить выбранные', onPressed: _selectedPlaylistTrackIds.isEmpty
                ? null : () => _deleteSelectedPlaylistTracks(activeName), icon: const Icon(Icons.delete_outline_rounded, color: Colors.orangeAccent)),
              IconButton(tooltip: 'Отменить выбор', onPressed: () => setState(() {
                _playlistSelectionMode = false; _selectedPlaylistTrackIds.clear();
              }), icon: const Icon(Icons.close_rounded)),
            ],
            if (!special && !_playlistSelectionMode) PopupMenuButton<String>(itemBuilder: (_) => const [
              PopupMenuItem(value: 'export', child: Text('Экспортировать')),
              PopupMenuItem(value: 'm3u', child: Text('Экспортировать M3U')),
              PopupMenuItem(value: 'm3uFile', child: Text('Сохранить M3U-файл')),
              PopupMenuItem(value: 'dedupe', child: Text('Удалить повторы')),
              PopupMenuItem(value: 'unplayable', child: Text('Удалить недоступные треки')),
              PopupMenuItem(value: 'duplicate', child: Text('Создать копию')),
              PopupMenuItem(value: 'rename', child: Text('Переименовать')),
              PopupMenuItem(value: 'delete', child: Text('Удалить')),
            ], onSelected: (action) {
              if (action == 'rename') {
                _renamePlaylist(activeName);
              }
              if (action == 'delete') {
                _deletePlaylist(activeName);
              }
              if (action == 'export') {
                _exportPlaylist(activeName);
              }
              if (action == 'm3u') {
                _exportPlaylistM3u(activeName);
              }
              if (action == 'm3uFile') {
                _exportPlaylistM3uFile(activeName);
              }
              if (action == 'dedupe') {
                _removeDuplicatePlaylistTracks(activeName);
              }
              if (action == 'unplayable') {
                _removeUnavailablePlaylistTracks(activeName);
              }
              if (action == 'duplicate') {
                _duplicatePlaylist(activeName);
              }
            }),
          ]),
          if (activeTracks == null || activeTracks.isEmpty)
            _messageState('Здесь пока пусто', activeName == '__downloads__' ? 'Сохраняй доступные композиции для прослушивания без интернета.'
              : activeName == '__recent__' ? 'Запускай музыку — история появится здесь.' : 'Добавляй композиции в эту подборку из каталога.')
          else ...[
            const SizedBox(height: 12),
            TextField(controller: _librarySearchController, onChanged: (value) => setState(() => _librarySearchQuery = value),
              decoration: InputDecoration(hintText: 'Фильтр по трекам и артистам', prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _librarySearchQuery.isEmpty ? null : IconButton(onPressed: () {
                  _librarySearchController.clear(); setState(() => _librarySearchQuery = '');
                }, icon: const Icon(Icons.close_rounded)))),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: Text('${visibleTracks.length} из ${activeTracks.length} треков', style: const TextStyle(color: Color(0xFF858B95), fontSize: 10))),
              DropdownButton<String>(value: _librarySortMode, underline: const SizedBox.shrink(), items: const [
                DropdownMenuItem(value: 'custom', child: Text('Мой порядок')), DropdownMenuItem(value: 'title', child: Text('Название')),
                DropdownMenuItem(value: 'artist', child: Text('Исполнитель')), DropdownMenuItem(value: 'durationAsc', child: Text('Длительность')),
                DropdownMenuItem(value: 'genre', child: Text('Жанр')),
              ], onChanged: (value) { if (value != null) setState(() => _librarySortMode = value); }),
            ]),
            const SizedBox(height: 7),
            Wrap(spacing: 7, runSpacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
              DropdownButton<String>(
                value: _libraryGenreFilter,
                underline: const SizedBox.shrink(),
                isDense: true,
                items: [
                  const DropdownMenuItem(value: 'all', child: Text('Все жанры')),
                  ..._allMoodGenres.map((genre) => DropdownMenuItem(value: genre, child: Text(_genreLabel(genre)))),
                ],
                onChanged: (value) { if (value != null) setState(() => _libraryGenreFilter = value); },
              ),
              FilterChip(
                label: const Text('Только доступные'),
                selected: _libraryPlayableOnly,
                onSelected: (value) => setState(() => _libraryPlayableOnly = value),
                selectedColor: const Color(0xFFFFD34E).withValues(alpha: .16),
                checkmarkColor: const Color(0xFFFFD34E),
              ),
            ]),
            if (visibleTracks.isEmpty) _messageState('Ничего не найдено', 'Попробуй изменить фильтр.')
            else _trackContent(visibleTracks, reorderPlaylistName: !special && _librarySortMode == 'custom' && _librarySearchQuery.isEmpty && !_playlistSelectionMode ? activeName : null),
          ],
        ],
      ]);
    });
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
        padding: const EdgeInsets.fromLTRB(28, 25, 28, 42),
        children: [
          const Text('НАСТРОЙКИ ПРИЛОЖЕНИЯ', style: TextStyle(color: Color(0xFFFFD34E), fontSize: 8, letterSpacing: 2, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          const Text('Настройки', style: TextStyle(fontSize: 35, height: 1, letterSpacing: -1.5, fontWeight: FontWeight.w900)),
          const SizedBox(height: 7),
          const Text('Звук, внешний вид и поведение приложения — под твоим контролем.', style: TextStyle(color: Colors.white54)),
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
          _settingsGroup('ОФОРМЛЕНИЕ', [
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.palette_outlined, color: _accent),
              title: const Text('Цветовая схема'), subtitle: Text(_themePreset)),
            Wrap(spacing: 9, runSpacing: 9, children: [
              for (final entry in <String, Color>{
                'Wave': const Color(0xFFFFD34E),
                'Violet': const Color(0xFFB56CFF),
                'Ice': const Color(0xFF91B8C8),
                'Amber': const Color(0xFFE5C07B),
                'Rose': const Color(0xFFD98C9B),
                'Emerald': const Color(0xFF75D6A1),
                'Silver': const Color(0xFFE5E5E5),
              }.entries)
                InkWell(onTap: () { setState(() { _themePreset = entry.key; _accent = entry.value; }); _setAccent(entry.value); _saveAppearance(); },
                  borderRadius: BorderRadius.circular(8),
                  child: Container(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(color: const Color(0xFF20242C), borderRadius: BorderRadius.circular(8),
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
            SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.shuffle_rounded, color: _accent), title: const Text('Случайное воспроизведение'), value: _shuffle, onChanged: _setShuffle),
            SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.repeat_rounded, color: _accent), title: const Text('Повторять всю очередь'), subtitle: const Text('После последнего трека очередь начнётся сначала'), value: _repeatAll, onChanged: _setRepeatAll),
            SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.repeat_one_rounded, color: _accent), title: const Text('Повторять текущий трек'), value: _repeatOne, onChanged: _setRepeatOne),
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
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.music_note_rounded, color: _accent), title: const Text('MUSIC ONE 2.30'), subtitle: const Text('Твоя музыкальная платформа')),
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.library_music_outlined, color: _accent), title: const Text('Каталог'), subtitle: const Text('Jamendo + Audius · треки, исполнители и альбомы')),
            const Padding(padding: EdgeInsets.only(top: 5), child: Text('В приложении доступны разные музыкальные каталоги. Доступность и условия использования каждой композиции определяются лицензией и правилами её источника. Экспорт плейлистов переносит список композиций, но не сами аудиофайлы.', style: TextStyle(color: Colors.white38, fontSize: 11))),
          ]),
        ],
      );

  Widget _settingsGroup(String title, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF1B1B21),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF292D35)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(17, 16, 17, 15),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 3, height: 15, decoration: BoxDecoration(color: const Color(0xFFFFD34E), borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 9),
              Expanded(child: Text(title, style: const TextStyle(color: Color(0xFFFFD34E), fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.6))),
            ]),
            const SizedBox(height: 12),
            ...children,
          ]),
        ),
      );

  Future<void> _editDisplayName() async {
    final controller = TextEditingController(text: _displayName);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF202027),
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
      backgroundColor: const Color(0xFF202027),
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
          borderRadius: BorderRadius.circular(7),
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
        backgroundColor: const Color(0xFF202027),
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
    final avatarExists = _profileAvatarPath.isNotEmpty && File(_profileAvatarPath).existsSync();
    final bannerExists = _profileBannerPath.isNotEmpty && File(_profileBannerPath).existsSync();
    final totalPlaylistTracks = _playlists.values.fold<int>(0, (sum, tracks) => sum + tracks.length);
    final stats = <(String, String, IconData)>[
      ('TRACKS SAVED', '${_favorites.length}', Icons.favorite_rounded),
      ('PLAYLISTS', '${_playlists.length}', Icons.queue_music_rounded),
      ('LISTENING LOG', '${_listeningHistory.length}', Icons.graphic_eq_rounded),
    ];
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 900;
      final horizontal = wide ? 36.0 : compact ? 15.0 : 22.0;
      return ListView(padding: EdgeInsets.fromLTRB(horizontal, 25, horizontal, 42), children: [
        const Text('IDENTITY / MUSIC ONE', style: TextStyle(color: Color(0xFFFFD34E), fontSize: 8, letterSpacing: 2, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        const Text('Твоё пространство.', style: TextStyle(fontSize: 34, height: 1, letterSpacing: -1.5, fontWeight: FontWeight.w900)),
        const SizedBox(height: 22),
        Container(
          decoration: BoxDecoration(color: const Color(0xFF1B1B21), borderRadius: BorderRadius.circular(9), border: Border.all(color: const Color(0xFF34343D))),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(height: wide ? 185 : 140, child: Stack(fit: StackFit.expand, children: [
              if (bannerExists) Image.file(File(_profileBannerPath), fit: BoxFit.cover)
              else const ColoredBox(color: Color(0xFF20242C)),
              DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                colors: [Colors.black.withValues(alpha: .05), const Color(0xFF1B1B21)]))),
              Positioned(right: 12, top: 12, child: TextButton.icon(
                onPressed: _manageProfileImages, icon: const Icon(Icons.photo_camera_back_rounded, size: 15),
                label: const Text('ОБЛОЖКА', style: TextStyle(fontSize: 8, letterSpacing: 1)),
                style: TextButton.styleFrom(backgroundColor: Colors.black.withValues(alpha: .55), foregroundColor: Colors.white),
              )),
            ])),
            Padding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 18), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Transform.translate(offset: const Offset(0, -25), child: Container(
                padding: const EdgeInsets.all(4), decoration: BoxDecoration(color: const Color(0xFF1B1B21), borderRadius: BorderRadius.circular(8)),
                child: ClipRRect(borderRadius: BorderRadius.circular(5), child: SizedBox(width: 76, height: 76,
                  child: avatarExists ? Image.file(File(_profileAvatarPath), fit: BoxFit.cover)
                    : const ColoredBox(color: Color(0xFF29202F), child: Icon(Icons.person_rounded, size: 42, color: Color(0xFFFFD34E))))),
              )),
              const SizedBox(width: 13),
              Expanded(child: Padding(padding: const EdgeInsets.only(bottom: 2), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                const SizedBox(height: 4),
                Text(_profileBio.isEmpty ? 'Твоя музыка. Твои правила.' : _profileBio, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFF858B95), fontSize: 10)),
              ]))),
              IconButton(tooltip: 'Изменить профиль', onPressed: _editDisplayName, icon: const Icon(Icons.edit_rounded, color: Color(0xFFFFD34E))),
            ])),
            Padding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 18), child: Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _editDisplayName, icon: const Icon(Icons.badge_outlined, size: 16), label: const Text('ИМЯ'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(onPressed: _editProfileBio, icon: const Icon(Icons.notes_rounded, size: 16), label: const Text('О СЕБЕ'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(onPressed: _manageProfileImages, icon: const Icon(Icons.image_outlined, size: 16), label: const Text('ФОТО'))),
            ])),
          ]),
        ),
        const SizedBox(height: 12),
        GridView.count(crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 8, childAspectRatio: wide ? 2.5 : 1.15,
          children: stats.map((item) => Container(padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFF1B1B21), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF292D35))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Icon(item.$3, color: const Color(0xFFFFD34E), size: 17),
              Text(item.$2, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
              Text(item.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF858B95), fontSize: 7, letterSpacing: .8, fontWeight: FontWeight.w800)),
            ]),
          )).toList()),
        const SizedBox(height: 24),
        const Text('ACCOUNT / CLOUD', style: TextStyle(color: Color(0xFFFFD34E), fontSize: 8, letterSpacing: 1.8, fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        AccountPanel(displayName: _displayName, bio: _profileBio),
        const SizedBox(height: 24),
        Row(children: [
          const Expanded(child: Text('Твоя библиотека', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: -.5))),
          Text('${_favorites.length + totalPlaylistTracks} объектов', style: const TextStyle(color: Color(0xFF858B95), fontSize: 9)),
        ]),
        const SizedBox(height: 10),
        GridView.count(crossAxisCount: wide ? 2 : 1, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 8, mainAxisSpacing: 8, childAspectRatio: wide ? 4.5 : 4.0,
          children: [
            _profileCollectionCard(icon: Icons.favorite_rounded, title: 'Избранное', subtitle: '${_favorites.length} треков',
              accent: const Color(0xFFFFD34E), onTap: () { setState(() { _selectedTab = 2; _activePlaylistName = '__favorites__'; }); }),
            _profileCollectionCard(icon: Icons.queue_music_rounded, title: 'Плейлисты', subtitle: '${_playlists.length} подборок',
              accent: const Color(0xFF8FA8FF), onTap: () { setState(() { _selectedTab = 2; _activePlaylistName = null; }); }),
          ]),
      ]);
    });
  }

  Widget _profileCollectionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color accent,
    required VoidCallback onTap,
  }) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minHeight: 82),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: const Color(0xFF1B1B21),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF292D35)),
          ),
          child: Row(children: [
            Container(width: 42, height: 42,
              decoration: BoxDecoration(color: accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(7)),
              child: Icon(icon, color: accent, size: 20)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(subtitle, style: const TextStyle(color: Color(0xFF858B95), fontSize: 9)),
            ])),
            const Icon(Icons.arrow_outward_rounded, color: Color(0xFF686F7A), size: 15),
          ]),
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
        color: const Color(0xFF202027),
        child: const Icon(Icons.music_note_rounded, color: defaultAccent),
      );

  Widget _artistAvatar(String image, {double size = 40}) {
    final icon = Icon(Icons.person_rounded, color: _accent, size: size * 0.58);
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: const Color(0xFF202027),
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
    unawaited(_syncNativeQueue());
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
        color: const Color(0xFF202027),
        borderRadius: BorderRadius.circular(7),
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
        borderRadius: BorderRadius.circular(8),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            _accent.withValues(alpha: 0.22),
            const Color(0xFF202027),
            const Color(0xFF202027),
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
            color: current ? const Color(0xFF202027) : const Color(0xFF202027),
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
              title: Text(track.trackNumber > 0 ? '${track.trackNumber}. ${track.title}' : track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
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
      final wide = constraints.maxWidth >= 1040;
      final radio = track.id.startsWith('radio:');
      final artwork = ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 46,
          height: 46,
          child: track.image.isNotEmpty
              ? Image.network(
                  track.image,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => _coverPlaceholder(),
                )
              : _coverPlaceholder(),
        ),
      );

      Widget progressControl() {
        return ValueListenableBuilder<Duration>(
          valueListenable: _positionNotifier,
          builder: (context, position, _) {
            if (radio) {
              return Row(
                children: [
                  const Icon(Icons.radio_rounded,
                      size: 12, color: Color(0xFFFFD34E)),
                  const SizedBox(width: 6),
                  const Text(
                    'LIVE',
                    style: TextStyle(
                      color: Color(0xFFFFD34E),
                      fontSize: 8,
                      letterSpacing: 1.3,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _formatDuration(position),
                    style: const TextStyle(
                        color: Color(0xFF858B95), fontSize: 9),
                  ),
                ],
              );
            }

            final durationMs = _duration.inMilliseconds;
            final progress = durationMs > 0
                ? (position.inMilliseconds / durationMs)
                    .clamp(0.0, 1.0)
                : 0.0;

            return Row(
              children: [
                Text(
                  _formatDuration(position),
                  style: const TextStyle(
                      color: Color(0xFF858B95), fontSize: 9),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 2.5,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 4),
                      overlayShape: SliderComponentShape.noOverlay,
                      activeTrackColor: const Color(0xFFFFD34E),
                      thumbColor: const Color(0xFFFFD34E),
                      inactiveTrackColor: const Color(0xFF34343D),
                    ),
                    child: Slider(
                      min: 0,
                      max: 1000,
                      value: progress * 1000,
                      onChanged: durationMs > 0
                          ? (value) => _player.seek(
                                Duration(
                                  milliseconds:
                                      (durationMs * value / 1000).round(),
                                ),
                              )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _formatDuration(_duration),
                  style: const TextStyle(
                      color: Color(0xFF858B95), fontSize: 9),
                ),
              ],
            );
          },
        );
      }

      final trackInfo = InkWell(
        onTap: _openSongScreen,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            artwork,
            const SizedBox(width: 10),
            SizedBox(
              width: wide ? 190 : 175,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9, color: Color(0xFF858B95)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

      final playbackControls = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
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
            iconSize: 30,
            color: const Color(0xFFFFD34E),
            icon: Icon(_isPlaying
                ? Icons.pause_circle_filled_rounded
                : Icons.play_circle_fill_rounded),
          ),
          IconButton(
            tooltip: 'Следующий трек',
            visualDensity: VisualDensity.compact,
            onPressed: _playNext,
            icon: const Icon(Icons.skip_next_rounded, size: 21),
          ),
        ],
      );

      final volumeControl = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.volume_down_rounded,
              size: 17, color: Color(0xFF858B95)),
          SizedBox(
            width: wide ? 148 : 112,
            child: Slider(
              min: 0,
              max: 100,
              value: _volumePercent.toDouble().clamp(0, 100).toDouble(),
              onChanged: (value) => _setVolume(value.round()),
            ),
          ),
        ],
      );

      return Container(
        margin: EdgeInsets.fromLTRB(wide ? 18 : 7, 6, wide ? 18 : 7, 6),
        decoration: BoxDecoration(
          color: const Color(0xFF1B1B21),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF34343D)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(wide ? 13 : 8, 8, wide ? 12 : 5, 8),
          child: wide
              ? Row(
                  children: [
                    trackInfo,
                    const SizedBox(width: 20),
                    Expanded(child: progressControl()),
                    const SizedBox(width: 14),
                    IconButton(
                      tooltip: 'В избранное',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _toggleFavorite(track),
                      icon: Icon(
                        _isFavorite(track)
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 17,
                        color: _isFavorite(track)
                            ? const Color(0xFFFFD34E)
                            : const Color(0xFF858B95),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Действия с треком',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _showTrackActions(track),
                      icon: const Icon(Icons.more_horiz_rounded, size: 19),
                    ),
                    if (!radio)
                      IconButton(
                        tooltip: 'Перемешать',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _setShuffle(!_shuffle),
                        icon: Icon(
                          Icons.shuffle_rounded,
                          size: 16,
                          color: _shuffle
                              ? const Color(0xFFFFD34E)
                              : const Color(0xFF858B95),
                        ),
                      ),
                    IconButton(
                      tooltip: 'Очередь',
                      visualDensity: VisualDensity.compact,
                      onPressed: _openQueueSheet,
                      icon: const Icon(Icons.queue_music_rounded, size: 19),
                    ),
                    playbackControls,
                    volumeControl,
                    IconButton(
                      tooltip: 'Повтор',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _setRepeatOne(!_repeatOne),
                      icon: Icon(
                        _repeatOne
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        size: 17,
                        color: _repeatOne || _repeatAll
                            ? const Color(0xFFFFD34E)
                            : const Color(0xFF858B95),
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        trackInfo,
                        const Spacer(),
                        if (!radio)
                          IconButton(
                            tooltip: 'Перемешать',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _setShuffle(!_shuffle),
                            icon: Icon(
                              Icons.shuffle_rounded,
                              size: 16,
                              color: _shuffle
                                  ? const Color(0xFFFFD34E)
                                  : const Color(0xFF858B95),
                            ),
                          ),
                        IconButton(
                          tooltip: 'Очередь',
                          visualDensity: VisualDensity.compact,
                          onPressed: _openQueueSheet,
                          icon: const Icon(Icons.queue_music_rounded,
                              size: 19),
                        ),
                        playbackControls,
                        IconButton(
                          tooltip: 'Действия с треком',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _showTrackActions(track),
                          icon: const Icon(Icons.more_horiz_rounded,
                              size: 19),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Row(
                        children: [
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 2.5,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 4,
                                ),
                                overlayShape:
                                    SliderComponentShape.noOverlay,
                                activeTrackColor: const Color(0xFFFFD34E),
                                thumbColor: const Color(0xFFFFD34E),
                                inactiveTrackColor:
                                    const Color(0xFF34343D),
                              ),
                              child: Slider(
                                min: 0,
                                max: 100,
                                value: _volumePercent
                                    .toDouble()
                                    .clamp(0, 100)
                                    .toDouble(),
                                onChanged: (value) =>
                                    _setVolume(value.round()),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Icon(
                            Icons.volume_up_rounded,
                            size: 17,
                            color: Color(0xFF858B95),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: progressControl(),
                    ),
                  ],
                ),
        ),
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

  void _reinventionSelectTab(int index) {
    if (index < 0 || index > 5) return;
    setState(() {
      _selectedTab = index;
      if (index != 1) {
        _searchController.clear();
      }
      if (index != 2) {
        _librarySearchController.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final pageTitle = _catalogDetailArtist?.name ??
        _catalogDetailAlbum?.name ??
        const ['Главное', 'Поиск', 'Коллекция', 'Профиль', 'Настройки', 'Радио']
            .elementAt(_selectedTab.clamp(0, 5).toInt());

    return MusicOneShell(
      selectedIndex: _selectedTab,
      pageTitle: pageTitle,
      displayName: _displayName,
      uiScale: _uiScale,
      onSelect: _reinventionSelectTab,
      miniPlayer: _miniPlayer(),
      child: _currentPage(),
    );
  }
}
