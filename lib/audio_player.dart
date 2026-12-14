import 'dart:async';
import 'dart:developer' as developer;

import 'package:media_kit/media_kit.dart' as media_kit;

/// Initializes the native backend once, before the first player is created.
bool _audioEngineInitialized = false;
void initializeAudioEngine() {
  if (_audioEngineInitialized) return;
  media_kit.MediaKit.ensureInitialized();
  _audioEngineInitialized = true;
}

enum PlayerState { stopped, playing, paused, completed }

class AudioPlayerError {
  final String? sourceId;
  final String message;
  const AudioPlayerError(this.sourceId, this.message);
}

sealed class AudioSource {
  const AudioSource();
  String get uri;
  String? get id;
}

class DeviceFileSource extends AudioSource {
  final String path;
  @override
  final String? id;
  const DeviceFileSource(this.path, {this.id});
  @override
  String get uri => path;
}

class UrlSource extends AudioSource {
  final String url;
  final bool isLive;
  @override
  final String? id;
  const UrlSource(this.url, {this.isLive = false, this.id});
  @override
  String get uri => url;
}

/// Keeps MUSIC ONE's playback API independent from the native backend.
/// The native player is created only when playback is requested, so widget
/// tests and UI-only launches do not require loading libmpv.
class AudioPlayer {
  media_kit.Player? _engine;
  final StreamController<PlayerState> _stateController =
      StreamController<PlayerState>.broadcast();
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durationController =
      StreamController<Duration>.broadcast();
  final StreamController<void> _completeController =
      StreamController<void>.broadcast();
  final StreamController<String?> _trackCompleteController =
      StreamController<String?>.broadcast();
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();
  final StreamController<String?> _playlistTrackController =
      StreamController<String?>.broadcast();
  final StreamController<AudioPlayerError> _sourceErrorController =
      StreamController<AudioPlayerError>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  bool _hasSource = false;
  bool _isPlaying = false;
  bool _isCompleted = false;
  bool _isLiveStream = false;
  bool _liveReconnectPending = false;
  int _liveGeneration = 0;
  String? _liveUrl;
  String? _activeNetworkUrl;
  bool _disposed = false;
  bool _openingMedia = false;
  bool _syncingQueue = false;
  bool _networkRecoveryPending = false;
  Timer? _bufferingWatchdog;
  Duration _bufferingWatchdogPosition = Duration.zero;
  int _bufferingRecoveryAttempts = 0;
  Duration _lastProgressPosition = Duration.zero;
  int _playRequestGeneration = 0;
  int _userPlaybackControlGeneration = 0;
  bool _userPaused = false;
  int _queueSyncGeneration = 0;
  List<AudioSource> _activeQueueSources = <AudioSource>[];
  int _activeQueueIndex = 0;
  bool _repeatOneEnabled = false;
  bool _gaplessAudioConfigured = false;
  bool _playlistPrefetchConfigured = false;
  bool _userAgentConfigured = false;
  bool _httpHeaderFieldsConfigured = false;
  bool _repeatAllEnabled = false;
  Future<void> _openQueue = Future<void>.value();
  double _volume = 100;
  double _rate = 1;

  media_kit.Player _ensureEngine() {
    if (_disposed) throw StateError('AudioPlayer has been disposed.');
    final existing = _engine;
    if (existing != null) return existing;

    initializeAudioEngine();
    // Use the backend defaults during crash isolation. Custom MPV properties
    // applied before initialization are temporarily disabled until native
    // playback is stable on Windows.
    final engine = media_kit.Player(
      configuration: const media_kit.PlayerConfiguration(
        logLevel: media_kit.MPVLogLevel.debug,
      ),
    );
    _engine = engine;
    _subscriptions
      ..add(engine.stream.log.listen((entry) {
        // Preserve native MPV diagnostics in the flutter run console. These
        // lines are needed because access violations bypass Dart error hooks.
        developer.log(
          entry.text,
          name: 'MUSIC ONE MPV ${entry.level} ${entry.prefix}',
        );
      }))
      ..add(engine.stream.playlist.listen((playlist) {
        if (_syncingQueue || _openingMedia) return;
        final index = playlist.index;
        String? trackId;
        if (index >= 0 && index < playlist.medias.length) {
          trackId = _sourceIdForMedia(playlist.medias[index]);
        }
        if (trackId != null) {
          final sourceIndex = _activeQueueSources.indexWhere(
            (item) => item.id == trackId,
          );
          if (sourceIndex >= 0) {
            _activeQueueIndex = sourceIndex;
            final source = _activeQueueSources[sourceIndex];
            _activeNetworkUrl = source is UrlSource ? source.uri : null;
            _isLiveStream = source is UrlSource && source.isLive;
            _liveUrl = _isLiveStream ? source.uri : null;
            if (_isLiveStream && !_durationController.isClosed) {
              _durationController.add(Duration.zero);
            }
          }
        }
        if (!_playlistTrackController.isClosed) {
          _playlistTrackController.add(trackId);
        }
      }))
      ..add(engine.stream.playing.listen((playing) {
        _isPlaying = playing;
        _emitState();
      }))
      ..add(engine.stream.completed.listen((completed) {
        // A completion event from the previous media can arrive while a new
        // playlist is being opened. Its identity is ambiguous in that window.
        if (completed && _openingMedia) return;
        if (_isLiveStream) {
          // A live stream has no meaningful end-of-track event. Some servers
          // expose an estimated finite duration; reconnect instead of advancing
          // the music queue when that estimate reaches its end.
          if (completed && _liveUrl != null && _hasSource) {
            unawaited(_recoverLiveStream(engine, _liveUrl!, _liveGeneration));
          }
          return;
        }
        _isCompleted = completed;
        if (completed) {
          final sourceId = _activeQueueIndex >= 0 &&
                  _activeQueueIndex < _activeQueueSources.length
              ? _activeQueueSources[_activeQueueIndex].id
              : null;
          if (!_trackCompleteController.isClosed) {
            _trackCompleteController.add(sourceId);
          }
          _isPlaying = false;
          _emitState();
          if (!_completeController.isClosed) _completeController.add(null);
        } else {
          _emitState();
        }
      }))
      ..add(engine.stream.error.listen((message) {
        // Errors emitted while a newer media item is opening cannot be
        // attributed reliably to either item by media_kit's error stream.
        // The active open() future reports its own failure with the correct
        // request context; suppress ambiguous transition-time events.
        if (_openingMedia || _disposed || _userPaused || !_hasSource) return;
        if (_isLiveStream && _liveUrl != null) {
          final url = _liveUrl!;
          final generation = _liveGeneration;
          final controlGeneration = _userPlaybackControlGeneration;
          unawaited(Future<void>.delayed(const Duration(milliseconds: 250), () {
            if (_disposed ||
                _userPaused ||
                generation != _liveGeneration ||
                controlGeneration != _userPlaybackControlGeneration ||
                url != _liveUrl ||
                (engine.state.playing && !engine.state.buffering)) {
              return;
            }
            unawaited(_recoverLiveStream(engine, url, generation));
          }));
          return;
        }
        if (_activeNetworkUrl != null) {
          final requestGeneration = _playRequestGeneration;
          final controlGeneration = _userPlaybackControlGeneration;
          final failedUrl = _activeNetworkUrl;
          unawaited(Future<void>.delayed(const Duration(milliseconds: 250), () {
            if (_disposed ||
                _userPaused ||
                requestGeneration != _playRequestGeneration ||
                controlGeneration != _userPlaybackControlGeneration ||
                failedUrl != _activeNetworkUrl) {
              return;
            }
            // mpv may report a failed prefetched item while the current song
            // is still playing. Let playlist index changes settle first.
            if (engine.state.completed) return;
            if (_activeQueueSources.length > 1 &&
                engine.state.playing &&
                !engine.state.buffering) {
              final position = engine.state.position;
              unawaited(Future<void>.delayed(const Duration(seconds: 5), () {
                if (_disposed ||
                    _userPaused ||
                    requestGeneration != _playRequestGeneration ||
                    controlGeneration != _userPlaybackControlGeneration ||
                    failedUrl != _activeNetworkUrl) {
                  return;
                }
                if (engine.state.playing &&
                    !engine.state.completed &&
                    engine.state.position == position) {
                  unawaited(_recoverNetworkSource(message));
                }
              }));
              return;
            }
            unawaited(_recoverNetworkSource(message));
          }));
          return;
        }
        if (_activeQueueSources.length > 1 && engine.state.playing) {
          final requestGeneration = _playRequestGeneration;
          final controlGeneration = _userPlaybackControlGeneration;
          final sourceId = _activeQueueIndex >= 0 &&
                  _activeQueueIndex < _activeQueueSources.length
              ? _activeQueueSources[_activeQueueIndex].id
              : null;
          final position = engine.state.position;
          unawaited(Future<void>.delayed(const Duration(seconds: 5), () {
            final currentSourceId = _activeQueueIndex >= 0 &&
                    _activeQueueIndex < _activeQueueSources.length
                ? _activeQueueSources[_activeQueueIndex].id
                : null;
            if (_disposed ||
                _userPaused ||
                requestGeneration != _playRequestGeneration ||
                controlGeneration != _userPlaybackControlGeneration ||
                sourceId != currentSourceId ||
                engine.state.completed ||
                engine.state.position != position) {
              return;
            }
            _hasSource = false;
            _isPlaying = false;
            _isCompleted = false;
            _emitState();
            _emitError(message);
          }));
          return;
        }
        _hasSource = false;
        _isPlaying = false;
        _isCompleted = false;
        _emitState();
        _emitError(message);
      }))
      ..add(engine.stream.buffering.listen((buffering) {
        if (!buffering) {
          _bufferingWatchdog?.cancel();
          _bufferingWatchdog = null;
        } else if (_activeNetworkUrl != null && _hasSource) {
          _scheduleBufferingWatchdog(engine);
        }
      }))
      ..add(engine.stream.position.listen((value) {
        if (!_positionController.isClosed) _positionController.add(value);
        if (value > _lastProgressPosition) {
          _lastProgressPosition = value;
          _bufferingRecoveryAttempts = 0;
        }
        if (engine.state.buffering && _activeNetworkUrl != null) {
          _scheduleBufferingWatchdog(engine);
        }
      }))
      ..add(engine.stream.duration.listen((value) {
        if (!_durationController.isClosed) {
          _durationController.add(_isLiveStream ? Duration.zero : value);
        }
      }));
    unawaited(engine.setVolume(_volume));
    unawaited(engine.setRate(_rate));
    return engine;
  }

  Stream<PlayerState> get onPlayerStateChanged => _stateController.stream;
  Stream<Duration> get onPositionChanged => _positionController.stream;
  Stream<Duration> get onDurationChanged => _durationController.stream;
  Stream<void> get onPlayerComplete => _completeController.stream;
  Stream<String?> get onPlayerTrackComplete =>
      _trackCompleteController.stream;
  Stream<String> get onPlayerError => _errorController.stream;
  Stream<String?> get onPlaylistTrackChanged => _playlistTrackController.stream;
  Stream<AudioPlayerError> get onPlayerSourceError =>
      _sourceErrorController.stream;

  void _emitError(String message) {
    if (!_errorController.isClosed) _errorController.add(message);
    if (!_sourceErrorController.isClosed) {
      final sourceId = _activeQueueIndex >= 0 &&
              _activeQueueIndex < _activeQueueSources.length
          ? _activeQueueSources[_activeQueueIndex].id
          : null;
      _sourceErrorController.add(AudioPlayerError(sourceId, message));
    }
  }

  PlayerState get state {
    if (!_hasSource) return PlayerState.stopped;
    if (_isCompleted) return PlayerState.completed;
    return _isPlaying ? PlayerState.playing : PlayerState.paused;
  }

  void _emitState() {
    if (!_disposed && !_stateController.isClosed) {
      _stateController.add(state);
    }
  }

  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0).toDouble() * 100;
    final engine = _engine;
    if (engine != null) await engine.setVolume(_volume);
  }

  Future<void> setPlaybackRate(double rate) async {
    _rate = rate.clamp(0.5, 3.0).toDouble();
    final engine = _engine;
    if (engine != null) await engine.setRate(_rate);
  }

  media_kit.Media _mediaForSource(AudioSource source) {
    final extras = source.id == null
        ? <String, dynamic>{}
        : <String, dynamic>{'musicOneTrackId': source.id};
    if (source is UrlSource) {
      return media_kit.Media(
        source.uri,
        httpHeaders: const {
          'User-Agent': 'Mozilla/5.0 (compatible; MUSIC-ONE/1.0)',
          'Accept': '*/*',
        },
        extras: extras,
      );
    }
    return media_kit.Media(source.uri, extras: extras);
  }

  media_kit.Media _mediaForUrl(String url) => _mediaForSource(UrlSource(url));

  media_kit.Playlist _playlistForSources(
    List<AudioSource> sources, {
    required int index,
  }) {
    return media_kit.Playlist(
      sources.map(_mediaForSource).toList(growable: false),
      index: index,
    );
  }

  String? _sourceIdForMedia(media_kit.Media media) {
    final storedId = media.extras?['musicOneTrackId'] as String?;
    if (storedId != null) return storedId;
    for (final source in _activeQueueSources) {
      if (source.uri == media.uri) return source.id;
    }
    return null;
  }

  Future<void> _refreshNativePlaylistIndex(media_kit.Player engine) async {
    final platform = engine.platform;
    if (platform is! media_kit.NativePlayer) return;
    try {
      final nativeIndex =
          int.tryParse(await platform.getProperty('playlist-pos'));
      final state = platform.state;
      if (nativeIndex == null ||
          nativeIndex < 0 ||
          nativeIndex >= state.playlist.medias.length) {
        return;
      }
      platform.state = state.copyWith(
        playlist: state.playlist.copyWith(index: nativeIndex),
      );
    } catch (_) {
      // Keep the backend's state snapshot if the property is unavailable.
    }
  }

  Future<void> _applyRepeatMode(
    media_kit.Player engine, {
    required bool repeatOne,
    required bool repeatAll,
  }) {
    _repeatOneEnabled = repeatOne;
    _repeatAllEnabled = repeatAll;
    final mode = repeatOne
        ? media_kit.PlaylistMode.single
        : repeatAll
            ? media_kit.PlaylistMode.loop
            : media_kit.PlaylistMode.none;
    return engine.setPlaylistMode(mode);
  }

  void _scheduleBufferingWatchdog(media_kit.Player engine) {
    if (_bufferingRecoveryAttempts >= 2 || _disposed || _userPaused) return;
    final position = engine.state.position;
    if (_bufferingWatchdog?.isActive == true &&
        position == _bufferingWatchdogPosition) {
      return;
    }
    _bufferingWatchdog?.cancel();
    _bufferingWatchdogPosition = position;
    final generation = _playRequestGeneration;
    final url = _activeNetworkUrl;
    _bufferingWatchdog = Timer(const Duration(seconds: 15), () {
      if (_disposed || _userPaused ||
          generation != _playRequestGeneration ||
          url == null || url != _activeNetworkUrl ||
          !engine.state.buffering) {
        return;
      }
      if (engine.state.position != position) {
        _scheduleBufferingWatchdog(engine);
        return;
      }
      _bufferingRecoveryAttempts++;
      if (_isLiveStream && _liveUrl != null) {
        unawaited(_recoverLiveStream(engine, _liveUrl!, _liveGeneration));
      } else {
        unawaited(_recoverNetworkSource(
          'Network stream stopped advancing while buffering',
        ));
      }
    });
  }

  void _cancelBufferingWatchdog() {
    _bufferingWatchdog?.cancel();
    _bufferingWatchdog = null;
    _bufferingWatchdogPosition = Duration.zero;
    _bufferingRecoveryAttempts = 0;
  }

  bool _isRetryableNetworkError(Object error) {
    final message = error.toString().toLowerCase();
    // Authentication, authorization, missing resources and unsupported
    // formats will not become healthy by repeating the same request.
    if (RegExp(r'\b(400|401|403|404|410)\b').hasMatch(message) ||
        message.contains('unsupported') ||
        message.contains('invalid data') ||
        message.contains('unknown format')) {
      return false;
    }
    return true;
  }

  Future<void> _recoverNetworkSource(String originalError) async {
    if (_networkRecoveryPending) return;
    final url = _activeNetworkUrl;
    final generation = _playRequestGeneration;
    final controlGeneration = _userPlaybackControlGeneration;
    final engine = _engine;
    if (_disposed || _userPaused) return;
    if (url == null || engine == null) {
      _emitError(originalError);
      return;
    }

    _networkRecoveryPending = true;
    final pendingRecovery = _openQueue.then((_) async {
      if (_disposed || _userPaused ||
          generation != _playRequestGeneration ||
          controlGeneration != _userPlaybackControlGeneration ||
          url != _activeNetworkUrl) {
        return;
      }
      final resumeAt = _isLiveStream ? Duration.zero : engine.state.position;
      final queueSnapshot = List<AudioSource>.unmodifiable(_activeQueueSources);
      final queueIndex = _activeQueueIndex;
      Object? lastError = originalError;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(
            Duration(milliseconds: 600 * (1 << (attempt - 1))),
          );
        }
        if (_disposed || _userPaused ||
            generation != _playRequestGeneration ||
            controlGeneration != _userPlaybackControlGeneration ||
            url != _activeNetworkUrl) {
          return;
        }
        try {
          _openingMedia = true;
          await engine.open(
            queueSnapshot.isEmpty
                ? _mediaForUrl(url)
                : _playlistForSources(queueSnapshot, index: queueIndex),
            play: true,
          );
          if (queueSnapshot.isNotEmpty) {
            await _applyRepeatMode(
              engine,
              repeatOne: _repeatOneEnabled,
              repeatAll: _repeatAllEnabled,
            );
          }
          if (_disposed || generation != _playRequestGeneration ||
              url != _activeNetworkUrl) {
            return;
          }
          if (controlGeneration != _userPlaybackControlGeneration ||
              _userPaused) {
            if (_userPaused) await engine.pause();
            return;
          }
          if (!_isLiveStream && resumeAt > Duration.zero) {
            await engine.seek(resumeAt);
          }
          _isPlaying = true;
          _isCompleted = false;
          _emitState();
          return;
        } catch (error) {
          lastError = error;
          if (!_isRetryableNetworkError(error)) break;
        } finally {
          _openingMedia = false;
        }
      }
      if (!_disposed && generation == _playRequestGeneration &&
          !_errorController.isClosed) {
        _hasSource = false;
        _isPlaying = false;
        _emitState();
        _emitError('Network playback recovery failed: $lastError');
      }
    });
    _openQueue = pendingRecovery.catchError((Object _) {});
    try {
      await pendingRecovery;
    } finally {
      _networkRecoveryPending = false;
    }
  }

  Future<void> _recoverLiveStream(
    media_kit.Player engine,
    String url,
    int generation,
  ) async {
    if (_liveReconnectPending || _disposed || _userPaused || !_hasSource) {
      return;
    }
    final controlGeneration = _userPlaybackControlGeneration;
    _liveReconnectPending = true;
    final pendingReconnect = _openQueue.then((_) async {
      // Give transient end-of-stream notifications a moment to settle.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (_disposed ||
          _userPaused ||
          generation != _liveGeneration ||
          controlGeneration != _userPlaybackControlGeneration ||
          !_isLiveStream) {
        return;
      }
      Object? lastError;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(
            Duration(milliseconds: 600 * (1 << (attempt - 1))),
          );
        }
        if (_disposed ||
            _userPaused ||
            generation != _liveGeneration ||
            controlGeneration != _userPlaybackControlGeneration ||
            !_isLiveStream) {
          return;
        }
        _openingMedia = true;
        try {
          _isCompleted = false;
          await engine.open(
            _playlistForSources(
              _activeQueueSources,
              index: _activeQueueIndex,
            ),
            play: true,
          );
          if (controlGeneration != _userPlaybackControlGeneration ||
              _userPaused) {
            if (_userPaused) await engine.pause();
            return;
          }
          await _applyRepeatMode(
            engine,
            repeatOne: _repeatOneEnabled,
            repeatAll: _repeatAllEnabled,
          );
          return;
        } catch (error) {
          lastError = error;
          if (!_isRetryableNetworkError(error)) break;
        } finally {
          _openingMedia = false;
        }
      }
      if (!_disposed && generation == _liveGeneration) {
        _hasSource = false;
        _isPlaying = false;
        _emitState();
        _emitError('Live radio reconnect failed: $lastError');
      }
    });
    _openQueue = pendingReconnect.catchError((Object _) {});
    try {
      await pendingReconnect;
    } finally {
      _liveReconnectPending = false;
    }
  }

  Future<void> play(AudioSource source) => playQueue([source]);

  Future<void> playQueue(
    List<AudioSource> sources, {
    int initialIndex = 0,
    bool repeatOne = false,
    bool repeatAll = false,
  }) async {
    if (sources.isEmpty) throw ArgumentError.value(sources, 'sources');
    final safeIndex = initialIndex.clamp(0, sources.length - 1).toInt();
    final requestGeneration = ++_playRequestGeneration;
    _queueSyncGeneration++;
    final pendingOpen = _openQueue.then((_) async {
      if (_disposed || requestGeneration != _playRequestGeneration) return;
      final engine = _ensureEngine();
      if (!_gaplessAudioConfigured && engine.platform is media_kit.NativePlayer) {
        await (engine.platform as media_kit.NativePlayer).setProperty(
          'gapless-audio',
          'weak',
        );
        _gaplessAudioConfigured = true;
      }
      if (!_playlistPrefetchConfigured && engine.platform is media_kit.NativePlayer) {
        await (engine.platform as media_kit.NativePlayer).setProperty(
          'prefetch-playlist',
          'yes',
        );
        _playlistPrefetchConfigured = true;
      }
      if (!_userAgentConfigured && engine.platform is media_kit.NativePlayer) {
        await (engine.platform as media_kit.NativePlayer).setProperty(
          'user-agent',
          'Mozilla/5.0 (compatible; MUSIC-ONE/1.0)',
        );
        _userAgentConfigured = true;
      }
      if (!_httpHeaderFieldsConfigured && engine.platform is media_kit.NativePlayer) {
        await (engine.platform as media_kit.NativePlayer).setProperty(
          'http-header-fields',
          'Accept: */*',
        );
        _httpHeaderFieldsConfigured = true;
      }
      _userPaused = false;
      final controlGeneration = _userPlaybackControlGeneration;
      if (_disposed || requestGeneration != _playRequestGeneration) return;
      _cancelBufferingWatchdog();
      _lastProgressPosition = Duration.zero;
      _liveGeneration++;
      _liveReconnectPending = false;
      final source = sources[safeIndex];
      Object? lastError;
      final maxAttempts = source is UrlSource ? 3 : 1;
      _openingMedia = true;
      try {
        // Keep the old source identity until the new open begins. This avoids
        // attributing a late EOF/error from the old track to the new one.
        _activeQueueSources = List<AudioSource>.unmodifiable(sources);
        _activeQueueIndex = safeIndex;
        _isLiveStream = source is UrlSource && source.isLive;
        _liveUrl = _isLiveStream ? source.uri : null;
        _activeNetworkUrl = source is UrlSource ? source.uri : null;
        _hasSource = true;
        _isCompleted = false;
        _isPlaying = false;
        _emitState();

        for (var attempt = 0; attempt < maxAttempts; attempt++) {
          if (_disposed || _userPaused ||
              requestGeneration != _playRequestGeneration) {
            return;
          }
          if (attempt > 0) {
            await Future<void>.delayed(
              Duration(milliseconds: 500 * (1 << (attempt - 1))),
            );
          }
          try {
            await engine.open(
              _playlistForSources(_activeQueueSources, index: safeIndex),
              play: true,
            );
            await _applyRepeatMode(
              engine,
              repeatOne: repeatOne,
              repeatAll: repeatAll,
            );
            if (controlGeneration != _userPlaybackControlGeneration &&
                _userPaused) {
              await engine.pause();
            }
            lastError = null;
            break;
          } catch (error) {
            lastError = error;
            if (source is! UrlSource || !_isRetryableNetworkError(error)) {
              _hasSource = false;
              _isPlaying = false;
              _emitState();
              rethrow;
            }
          }
        }
      } finally {
        _openingMedia = false;
      }
      if (lastError != null) {
        _hasSource = false;
        _isPlaying = false;
        _emitState();
        throw lastError;
      }
      if (_disposed || requestGeneration != _playRequestGeneration) return;
      if (_isLiveStream && !_durationController.isClosed) {
        _durationController.add(Duration.zero);
      }
    });
    _openQueue = pendingOpen.catchError((Object _) {});
    await pendingOpen;
  }

  Future<void> syncQueue(
    List<AudioSource> sources, {
    required int currentIndex,
    required bool repeatOne,
    required bool repeatAll,
  }) async {
    if (sources.isEmpty || _disposed || _engine == null ||
        currentIndex < 0 || currentIndex >= sources.length) {
      return;
    }
    final syncGeneration = ++_queueSyncGeneration;
    final requestGeneration = _playRequestGeneration;
    final pendingSync = _openQueue.then((_) async {
      if (_disposed || syncGeneration != _queueSyncGeneration ||
          requestGeneration != _playRequestGeneration) {
        return;
      }
      final engine = _engine;
      if (engine == null || engine.state.playlist.medias.isEmpty) return;

      final desired = List<AudioSource>.unmodifiable(sources);
      final desiredIds = desired.map((source) => source.id).toList();
      if (desiredIds.any((id) => id == null) ||
          desiredIds.toSet().length != desiredIds.length) {
        return;
      }

      _syncingQueue = true;
      try {
        for (var target = 0; target < desired.length; target++) {
          if (_disposed || syncGeneration != _queueSyncGeneration ||
              requestGeneration != _playRequestGeneration) {
            return;
          }
          final medias = engine.state.playlist.medias;
          final targetId = desiredIds[target];
          if (target < medias.length &&
              _sourceIdForMedia(medias[target]) == targetId) {
            continue;
          }
          var found = -1;
          for (var index = target + 1; index < medias.length; index++) {
            if (_sourceIdForMedia(medias[index]) == targetId) {
              found = index;
              break;
            }
          }
          if (found >= 0) {
            await engine.move(found, target);
          } else {
            await engine.add(_mediaForSource(desired[target]));
            final last = engine.state.playlist.medias.length - 1;
            if (last != target) await engine.move(last, target);
          }
        }

        // Player.move updates the media list immediately; refresh the
        // selected index from mpv before removing tail entries so the backend
        // never mistakes the moved current item for an item being deleted.
        await _refreshNativePlaylistIndex(engine);
        while (engine.state.playlist.medias.length > desired.length) {
          await engine.remove(engine.state.playlist.medias.length - 1);
        }
      } finally {
        _syncingQueue = false;
      }
      if (_disposed || syncGeneration != _queueSyncGeneration ||
          requestGeneration != _playRequestGeneration) {
        return;
      }
      _activeQueueSources = desired;
      final playlist = engine.state.playlist;
      if (playlist.medias.isEmpty) return;
      var playlistIndex = playlist.index.clamp(
        0,
        playlist.medias.length - 1,
      ).toInt();
      final platform = engine.platform;
      if (platform is media_kit.NativePlayer) {
        try {
          final nativeIndex =
              int.tryParse(await platform.getProperty('playlist-pos'));
          if (nativeIndex != null &&
              nativeIndex >= 0 &&
              nativeIndex < playlist.medias.length) {
            playlistIndex = nativeIndex;
          }
        } catch (_) {
          // The state snapshot remains a safe fallback on unsupported builds.
        }
      }
      final currentId = _sourceIdForMedia(playlist.medias[playlistIndex]);
      final actualIndex = desiredIds.indexOf(currentId);
      final resolvedIndex = actualIndex >= 0 ? actualIndex : currentIndex;
      _activeQueueIndex = resolvedIndex;
      final currentSource = desired[resolvedIndex];
      _activeNetworkUrl =
          currentSource is UrlSource ? currentSource.uri : null;
      _isLiveStream =
          currentSource is UrlSource && currentSource.isLive;
      _liveUrl = _isLiveStream ? currentSource.uri : null;
      if (!_playlistTrackController.isClosed) {
        _playlistTrackController.add(currentId);
      }
      await _applyRepeatMode(
        engine,
        repeatOne: repeatOne,
        repeatAll: repeatAll,
      );
    });
    _openQueue = pendingSync.catchError((Object _) {});
    await pendingSync;
  }

  Future<void> setRepeatMode({
    required bool repeatOne,
    required bool repeatAll,
  }) async {
    final requestGeneration = _playRequestGeneration;
    final pendingMode = _openQueue.then((_) async {
      if (_disposed || requestGeneration != _playRequestGeneration) return;
      final engine = _engine;
      if (engine == null || engine.state.playlist.medias.isEmpty) return;
      await _applyRepeatMode(
        engine,
        repeatOne: repeatOne,
        repeatAll: repeatAll,
      );
    });
    _openQueue = pendingMode.catchError((Object _) {});
    await pendingMode;
  }

  Future<void> pause() async {
    _userPlaybackControlGeneration++;
    _userPaused = true;
    final engine = _engine;
    if (engine != null) await engine.pause();
  }

  Future<void> resume() async {
    _userPlaybackControlGeneration++;
    _userPaused = false;
    final engine = _engine;
    if (engine != null) await engine.play();
  }

  Future<void> seek(Duration position) async {
    final engine = _engine;
    if (engine == null) return;
    try {
      await engine.seek(position);
    } catch (error) {
      // Live radio streams are commonly non-seekable. Ignore that specific
      // limitation instead of surfacing it as a playback failure.
      if (!error.toString().toLowerCase().contains('cannot seek')) rethrow;
    }
  }

  Future<void> stop() async {
    _playRequestGeneration++;
    _userPaused = false;
    _cancelBufferingWatchdog();
    _liveGeneration++;
    _isLiveStream = false;
    _liveUrl = null;
    _activeNetworkUrl = null;
    _activeQueueSources = <AudioSource>[];
    _activeQueueIndex = 0;
    _liveReconnectPending = false;
    _hasSource = false;
    _isCompleted = false;
    _isPlaying = false;
    final pendingStop = _openQueue.then((_) async {
      final engine = _engine;
      if (engine != null) await engine.stop();
      _emitState();
    });
    _openQueue = pendingStop.catchError((Object _) {});
    await pendingStop;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _playRequestGeneration++;
    _cancelBufferingWatchdog();
    _liveGeneration++;
    _isLiveStream = false;
    _liveUrl = null;
    _activeNetworkUrl = null;
    _activeQueueSources = <AudioSource>[];
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    // Let any already-running native open finish before disposing its engine.
    await _openQueue;
    final engine = _engine;
    if (engine != null) await engine.dispose();
    await _stateController.close();
    await _positionController.close();
    await _durationController.close();
    await _completeController.close();
    await _trackCompleteController.close();
    await _errorController.close();
    await _playlistTrackController.close();
    await _sourceErrorController.close();
  }
}
