import 'dart:async';

import 'package:media_kit/media_kit.dart' as media_kit;

/// Initializes the native backend once, before the first player is created.
bool _audioEngineInitialized = false;
void initializeAudioEngine() {
  if (_audioEngineInitialized) return;
  media_kit.MediaKit.ensureInitialized();
  _audioEngineInitialized = true;
}

enum PlayerState { stopped, playing, paused, completed }

sealed class AudioSource {
  const AudioSource();
  String get uri;
}

class DeviceFileSource extends AudioSource {
  final String path;
  const DeviceFileSource(this.path);
  @override
  String get uri => path;
}

class UrlSource extends AudioSource {
  final String url;
  final bool isLive;
  const UrlSource(this.url, {this.isLive = false});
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
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();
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
  bool _networkRecoveryPending = false;
  Timer? _bufferingWatchdog;
  int _bufferingRecoveryAttempts = 0;
  Duration _lastProgressPosition = Duration.zero;
  int _playRequestGeneration = 0;
  Future<void> _openQueue = Future<void>.value();
  double _volume = 100;
  double _rate = 1;

  media_kit.Player _ensureEngine() {
    if (_disposed) throw StateError('AudioPlayer has been disposed.');
    final existing = _engine;
    if (existing != null) return existing;

    initializeAudioEngine();
    final engine = media_kit.Player();
    _engine = engine;
    _subscriptions
      ..add(engine.stream.playing.listen((playing) {
        _isPlaying = playing;
        _emitState();
      }))
      ..add(engine.stream.completed.listen((completed) {
        if (_isLiveStream) {
          // A live stream has no meaningful end-of-track event. Some servers
          // expose an estimated finite duration; reconnect instead of advancing
          // the music queue when that estimate reaches its end.
          if (completed && _liveUrl != null) {
            unawaited(_recoverLiveStream(engine, _liveUrl!, _liveGeneration));
          }
          return;
        }
        _isCompleted = completed;
        if (completed) {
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
        if (_openingMedia) return;
        if (_activeNetworkUrl != null && _hasSource) {
          unawaited(_recoverNetworkSource(message));
          return;
        }
        _hasSource = false;
        _isPlaying = false;
        _isCompleted = false;
        _emitState();
        if (!_errorController.isClosed) _errorController.add(message);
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
        if (!engine.state.buffering && value > _lastProgressPosition) {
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
  Stream<String> get onPlayerError => _errorController.stream;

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

  media_kit.Media _mediaForUrl(String url) => media_kit.Media(
        url,
        httpHeaders: const {
          'User-Agent': 'Mozilla/5.0 (compatible; MUSIC-ONE/1.0)',
          'Accept': '*/*',
        },
      );

  void _scheduleBufferingWatchdog(media_kit.Player engine) {
    if (_bufferingRecoveryAttempts >= 2 || _disposed) return;
    _bufferingWatchdog?.cancel();
    final generation = _playRequestGeneration;
    final url = _activeNetworkUrl;
    final position = engine.state.position;
    _bufferingWatchdog = Timer(const Duration(seconds: 15), () {
      if (_disposed || generation != _playRequestGeneration ||
          url == null || url != _activeNetworkUrl ||
          !engine.state.buffering) {
        return;
      }
      if (engine.state.position != position) {
        _scheduleBufferingWatchdog(engine);
        return;
      }
      _bufferingRecoveryAttempts++;
      unawaited(_recoverNetworkSource(
        'Network stream stopped advancing while buffering',
      ));
    });
  }

  void _cancelBufferingWatchdog() {
    _bufferingWatchdog?.cancel();
    _bufferingWatchdog = null;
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
    final engine = _engine;
    if (url == null || engine == null || _disposed) {
      if (!_errorController.isClosed) _errorController.add(originalError);
      return;
    }

    _networkRecoveryPending = true;
    final resumeAt = _isLiveStream ? Duration.zero : engine.state.position;
    final pendingRecovery = _openQueue.then((_) async {
      if (_disposed || generation != _playRequestGeneration ||
          url != _activeNetworkUrl) {
        return;
      }
      Object? lastError = originalError;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(
            Duration(milliseconds: 600 * (1 << (attempt - 1))),
          );
        }
        if (_disposed || generation != _playRequestGeneration ||
            url != _activeNetworkUrl) {
          return;
        }
        try {
          _openingMedia = true;
          await engine.open(_mediaForUrl(url), play: true);
          if (_disposed || generation != _playRequestGeneration ||
              url != _activeNetworkUrl) {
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
        _errorController.add('Network playback recovery failed: $lastError');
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
    if (_liveReconnectPending || _disposed) return;
    _liveReconnectPending = true;
    final pendingReconnect = _openQueue.then((_) async {
      // Give transient end-of-stream notifications a moment to settle.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (_disposed || generation != _liveGeneration || !_isLiveStream) return;
      Object? lastError;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(
            Duration(milliseconds: 600 * (1 << (attempt - 1))),
          );
        }
        if (_disposed || generation != _liveGeneration || !_isLiveStream) {
          return;
        }
        _openingMedia = true;
        try {
          _isCompleted = false;
          await engine.open(_mediaForUrl(url), play: true);
          return;
        } catch (error) {
          lastError = error;
          if (!_isRetryableNetworkError(error)) break;
        } finally {
          _openingMedia = false;
        }
      }
      if (!_disposed && generation == _liveGeneration &&
          !_errorController.isClosed) {
        _errorController.add('Live radio reconnect failed: $lastError');
      }
    });
    _openQueue = pendingReconnect.catchError((Object _) {});
    try {
      await pendingReconnect;
    } finally {
      _liveReconnectPending = false;
    }
  }

  Future<void> play(AudioSource source) async {
    final requestGeneration = ++_playRequestGeneration;
    final pendingOpen = _openQueue.then((_) async {
      if (_disposed || requestGeneration != _playRequestGeneration) return;
      final engine = _ensureEngine();
      _cancelBufferingWatchdog();
      _lastProgressPosition = Duration.zero;
      _liveGeneration++;
      _liveReconnectPending = false;
      _isLiveStream = source is UrlSource && source.isLive;
      _liveUrl = _isLiveStream ? source.uri : null;
      _activeNetworkUrl = source is UrlSource ? source.uri : null;
      _hasSource = true;
      _isCompleted = false;
      _isPlaying = false;
      _emitState();
      final media = source is UrlSource
          ? _mediaForUrl(source.uri)
          : media_kit.Media(source.uri);
      Object? lastError;
      final maxAttempts = source is UrlSource ? 3 : 1;
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        if (_disposed || requestGeneration != _playRequestGeneration) return;
        if (attempt > 0) {
          await Future<void>.delayed(
            Duration(milliseconds: 500 * (1 << (attempt - 1))),
          );
        }
        _openingMedia = true;
        try {
          await engine.open(media, play: true);
          lastError = null;
          break;
        } catch (error) {
          lastError = error;
          if (source is! UrlSource || !_isRetryableNetworkError(error)) {
            rethrow;
          }
        } finally {
          _openingMedia = false;
        }
      }
      if (lastError != null) throw lastError;
      if (_disposed || requestGeneration != _playRequestGeneration) return;
      if (_isLiveStream && !_durationController.isClosed) {
        _durationController.add(Duration.zero);
      }
    });
    _openQueue = pendingOpen.catchError((Object _) {});
    await pendingOpen;
  }

  Future<void> pause() async {
    final engine = _engine;
    if (engine != null) await engine.pause();
  }

  Future<void> resume() async {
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
    _cancelBufferingWatchdog();
    _liveGeneration++;
    _isLiveStream = false;
    _liveUrl = null;
    _activeNetworkUrl = null;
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
    await _errorController.close();
  }
}
