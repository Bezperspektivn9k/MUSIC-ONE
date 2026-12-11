import 'dart:async';

import 'package:media_kit/media_kit.dart' as media_kit;

/// Initializes the shared native audio backend before the Flutter app starts.
void initializeAudioEngine() {
  media_kit.MediaKit.ensureInitialized();
}

enum PlayerState {
  stopped,
  playing,
  paused,
  completed,
}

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

  const UrlSource(this.url);

  @override
  String get uri => url;
}

/// Keeps MUSIC ONE's existing playback API while using media_kit underneath.
/// This lets the UI and queue logic remain independent from the native engine.
class AudioPlayer {
  late final media_kit.Player _engine;
  final StreamController<PlayerState> _stateController =
      StreamController<PlayerState>.broadcast();
  final StreamController<void> _completeController =
      StreamController<void>.broadcast();
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();

  late final StreamSubscription<bool> _playingSubscription;
  late final StreamSubscription<bool> _completedSubscription;
  late final StreamSubscription<String> _errorSubscription;

  bool _hasSource = false;
  bool _isPlaying = false;
  bool _isCompleted = false;
  bool _disposed = false;

  AudioPlayer() {
    // Also initialize when the player is created by widget tests or another
    // entry point that does not call main(). This must happen before Player().
    initializeAudioEngine();
    _engine = media_kit.Player();
    _playingSubscription = _engine.stream.playing.listen((playing) {
      _isPlaying = playing;
      _emitState();
    });
    _completedSubscription = _engine.stream.completed.listen((completed) {
      _isCompleted = completed;
      if (completed) {
        _isPlaying = false;
        _emitState();
        if (!_completeController.isClosed) {
          _completeController.add(null);
        }
      } else {
        _emitState();
      }
    });
    _errorSubscription = _engine.stream.error.listen((message) {
      _hasSource = false;
      _isPlaying = false;
      _isCompleted = false;
      _emitState();
      if (!_errorController.isClosed) _errorController.add(message);
    });
  }

  Stream<PlayerState> get onPlayerStateChanged => _stateController.stream;

  Stream<Duration> get onPositionChanged => _engine.stream.position;

  Stream<Duration> get onDurationChanged => _engine.stream.duration;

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

  Future<void> setVolume(double volume) {
    final normalized = volume.clamp(0.0, 1.0).toDouble();
    return _engine.setVolume(normalized * 100);
  }

  Future<void> setPlaybackRate(double rate) => _engine.setRate(rate);

  Future<void> play(AudioSource source) async {
    _hasSource = true;
    _isCompleted = false;
    _isPlaying = false;
    _emitState();
    final media = source is UrlSource
        ? media_kit.Media(
            source.uri,
            httpHeaders: const {
              'User-Agent': 'Mozilla/5.0 (compatible; MUSIC-ONE/1.0)',
              'Accept': '*/*',
            },
          )
        : media_kit.Media(source.uri);
    await _engine.open(media, play: true);
  }

  Future<void> pause() => _engine.pause();

  Future<void> resume() => _engine.play();

  Future<void> seek(Duration position) => _engine.seek(position);

  Future<void> stop() async {
    _hasSource = false;
    _isCompleted = false;
    _isPlaying = false;
    await _engine.stop();
    _emitState();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _playingSubscription.cancel();
    await _completedSubscription.cancel();
    await _errorSubscription.cancel();
    await _engine.dispose();
    await _stateController.close();
    await _completeController.close();
    await _errorController.close();
  }
}
