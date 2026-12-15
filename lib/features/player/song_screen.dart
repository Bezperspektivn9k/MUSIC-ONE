import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';

import '../../audio_player.dart';
import '../../account_service.dart';
import '../../core/utils/sleep_timer.dart';
import '../../data/catalogue/youtube_video_service.dart';
import '../../lyrics_service.dart';
import '../../music_track.dart';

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
  final YouTubeVideoService _videoService = YouTubeVideoService();
  final TextEditingController _videoApiKeyController = TextEditingController();
  final TextEditingController _videoSearchController = TextEditingController();
  WebViewController? _youtubeController;
  List<YouTubeVideoMatch> _videoResults = const <YouTubeVideoMatch>[];
  String _youtubeApiKey = '';
  bool _videoLoading = false;
  String? _videoError;
  bool _audioWasPlayingBeforeVideo = false;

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
    if (trackChanged && _showVideo) {
      _youtubeController = null;
      _audioWasPlayingBeforeVideo = false;
      _loadVideoForCurrentTrack();
    }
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
    _videoApiKeyController.dispose();
    _videoSearchController.dispose();
    _youtubeController = null;
    if (_audioWasPlayingBeforeVideo && !widget.isPlaying()) {
      unawaited(widget.onPlayPause());
    }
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
        _youtubeApiKey = prefs.getString('music_one_youtube_api_key') ?? '';
        _videoApiKeyController.text = _youtubeApiKey;
      });
      if (_showLyrics) _loadLyrics();
      if (_showVideo) _loadVideoForCurrentTrack();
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

  String _videoPreferenceKey(MusicTrack track) =>
      'music_one_youtube_video_${track.id}';

  Future<WebViewController> _createYoutubeController(
    String videoId, {
    bool autoplay = false,
  }) async {
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setBackgroundColor(Colors.black);
    final autoplayQuery = autoplay ? '&autoplay=1' : '';
    await controller.loadRequest(Uri.parse(
      'https://www.youtube.com/embed/$videoId?playsinline=1&controls=1&rel=0$autoplayQuery',
    ));
    return controller;
  }

  Future<void> _loadVideoForCurrentTrack() async {
    final track = widget.getCurrentTrack();
    final prefs = await SharedPreferences.getInstance();
    final apiKey = prefs.getString('music_one_youtube_api_key') ?? '';
    final savedVideoId = prefs.getString(_videoPreferenceKey(track)) ?? '';
    if (!mounted || widget.getCurrentTrack().id != track.id) return;
    _youtubeController = null;
    if (savedVideoId.isNotEmpty && widget.isPlaying()) {
      _audioWasPlayingBeforeVideo = true;
      await widget.onPlayPause();
    }
    WebViewController? controller;
    try {
      if (savedVideoId.isNotEmpty) {
        controller = await _createYoutubeController(savedVideoId);
      }
    } catch (error) {
      if (!mounted || widget.getCurrentTrack().id != track.id) return;
      setState(() {
        _videoLoading = false;
        _videoError = 'Не удалось открыть видео: ${error.toString().replaceFirst('Exception: ', '')}';
      });
      return;
    }
    if (!mounted || widget.getCurrentTrack().id != track.id) return;
    setState(() {
      _youtubeApiKey = apiKey;
      _videoApiKeyController.text = apiKey;
      _youtubeController = controller;
      _videoResults = const <YouTubeVideoMatch>[];
      _videoLoading = false;
      _videoError = null;
      _videoSearchController.text = '${track.title} ${track.artist} official music video';
    });
    if (savedVideoId.isEmpty && apiKey.trim().isNotEmpty) {
      await _searchVideos();
    }
  }

  Future<void> _saveVideoApiKey() async {
    final key = _videoApiKeyController.text.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_one_youtube_api_key', key);
    if (!mounted) return;
    setState(() {
      _youtubeApiKey = key;
      _videoError = null;
    });
    if (key.isNotEmpty) await _searchVideos();
  }

  Future<void> _searchVideos() async {
    final track = widget.getCurrentTrack();
    if (_youtubeApiKey.trim().isEmpty) {
      setState(() => _videoError = 'Сначала добавь YouTube API key.');
      return;
    }
    setState(() {
      _videoLoading = true;
      _videoError = null;
      _videoResults = const <YouTubeVideoMatch>[];
    });
    try {
      final query = _videoSearchController.text.trim().isEmpty
          ? '${track.title} ${track.artist} official music video'
          : _videoSearchController.text.trim();
      final results = await _videoService.search(query: query, apiKey: _youtubeApiKey);
      if (!mounted || widget.getCurrentTrack().id != track.id) return;
      setState(() {
        _videoResults = results;
        _videoLoading = false;
        if (results.isEmpty) _videoError = 'Подходящие видео не найдены. Попробуй уточнить запрос.';
      });
    } catch (error) {
      if (!mounted || widget.getCurrentTrack().id != track.id) return;
      setState(() {
        _videoLoading = false;
        _videoError = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _selectVideo(YouTubeVideoMatch match) async {
    final track = widget.getCurrentTrack();
    _youtubeController = null;
    _audioWasPlayingBeforeVideo = widget.isPlaying();
    if (_audioWasPlayingBeforeVideo) await widget.onPlayPause();
    WebViewController controller;
    try {
      controller = await _createYoutubeController(match.videoId, autoplay: true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _videoError = 'Не удалось открыть видео: ${error.toString().replaceFirst('Exception: ', '')}';
        });
      }
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_videoPreferenceKey(track), match.videoId);
    if (!mounted || widget.getCurrentTrack().id != track.id) {
      return;
    }
    setState(() {
      _youtubeController = controller;
      _videoResults = const <YouTubeVideoMatch>[];
      _videoError = null;
    });
  }

  Future<void> _setVideoVisible(bool visible, StateSetter setSheetState) async {
    setSheetState(() => _showVideo = visible);
    await _saveDisplaySettings();
    if (visible) {
      await _loadVideoForCurrentTrack();
    } else {
      _youtubeController = null;
      if (mounted) {
        setState(() {
          _youtubeController = null;
        });
      }
      if (_audioWasPlayingBeforeVideo && !widget.isPlaying()) {
        _audioWasPlayingBeforeVideo = false;
        await widget.onPlayPause();
      }
    }
  }

  Widget _videoPanel() {
    final controller = _youtubeController;
    if (controller != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: WebViewWidget(controller: controller),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Клип воспроизводится через официальный плеер YouTube.',
            style: TextStyle(color: Color(0xFF858B95), fontSize: 11),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove(_videoPreferenceKey(widget.getCurrentTrack()));
                _youtubeController = null;
                if (mounted) {
                  setState(() {
                    _youtubeController = null;
                    _videoResults = const <YouTubeVideoMatch>[];
                  });
                }
              },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Выбрать другой клип'),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('МУЗЫКАЛЬНОЕ ВИДЕО', style: TextStyle(fontSize: 11, letterSpacing: 1.4, fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        if (_youtubeApiKey.isEmpty) ...[
          const Text(
            'Для поиска клипов нужен бесплатный ключ YouTube Data API v3. Он позволит искать ролики по названию трека и исполнителю; перед запуском можно выбрать точное совпадение.',
            style: TextStyle(color: Color(0xFF858B95), fontSize: 12, height: 1.45),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _videoApiKeyController,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'YouTube API key',
              hintText: 'Вставь ключ Google Cloud',
              prefixIcon: Icon(Icons.key_rounded),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _saveVideoApiKey,
                  icon: const Icon(Icons.save_rounded, size: 17),
                  label: const Text('Сохранить ключ'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Открыть Google Cloud Console',
                onPressed: () => launchUrl(
                  Uri.parse('https://console.cloud.google.com/apis/library/youtube.googleapis.com'),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.open_in_new_rounded),
              ),
            ],
          ),
        ] else ...[
          TextField(
            controller: _videoSearchController,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _searchVideos(),
            decoration: InputDecoration(
              labelText: 'Поиск клипа',
              suffixIcon: IconButton(
                onPressed: _videoLoading ? null : _searchVideos,
                icon: const Icon(Icons.search_rounded),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (_videoLoading) const Center(child: Padding(
            padding: EdgeInsets.all(18),
            child: CircularProgressIndicator(),
          )),
          if (_videoError != null) Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_videoError!, style: const TextStyle(color: Color(0xFFFFB36B), fontSize: 12)),
          ),
          ..._videoResults.map((match) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: match.thumbnailUrl.isEmpty
                ? const Icon(Icons.ondemand_video_rounded)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.network(match.thumbnailUrl, width: 88, height: 50, fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox(width: 88, height: 50, child: Icon(Icons.ondemand_video_rounded))),
                  ),
            title: Text(match.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            subtitle: Text(match.channel, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Color(0xFF858B95))),
            trailing: const Icon(Icons.play_circle_fill_rounded, color: Color(0xFFFFD34E)),
            onTap: () => _selectVideo(match),
          )),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove('music_one_youtube_api_key');
                if (mounted) setState(() => _youtubeApiKey = '');
              },
              child: const Text('Изменить API key'),
            ),
          ),
        ],
      ],
    );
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
                        color: isActive ? Color(0xFF858B95) : baseColor,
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
                                    ? Color(0xFF858B95)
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
            _setting('Видеоклип', _showVideo, (v) => _setVideoVisible(v, setSheetState)),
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
                style: const TextStyle(color: Color(0xFF858B95), fontSize: 12),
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
        backgroundColor: const Color(0xFF1B1B21),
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
        backgroundColor: const Color(0xFF1B1B21),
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
        borderRadius: BorderRadius.circular(8),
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
            borderRadius: BorderRadius.circular(8),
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
                  color: widget.isFavorite(widget.getCurrentTrack()) ? const Color(0xFFFFD34E) : Colors.white, size: 25),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _coverFallback() => Container(
        color: const Color(0xFF29202F),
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
          style: const TextStyle(fontSize: 30, height: 1.05, letterSpacing: -1.0, fontWeight: FontWeight.w900),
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
              style: TextStyle(color: widget.accent, fontSize: 13, letterSpacing: .3, fontWeight: FontWeight.w900),
            ),
          ),
          if (widget.getCurrentTrack().album.trim().isNotEmpty) ...[
            const SizedBox(height: 5),
            InkWell(
              onTap: () => widget.onOpenAlbum(widget.getCurrentTrack()),
              child: Text(widget.getCurrentTrack().album,
                textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF858B95), fontSize: 12)),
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
              color: _shuffle ? widget.accent : Color(0xFF858B95),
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
              color: _repeat ? widget.accent : Color(0xFF858B95),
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
              color: _repeatAll ? widget.accent : Color(0xFF858B95),
              tooltip: 'Повтор всей очереди',
            ),
          ],
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Icon(Icons.volume_down_rounded, color: Color(0xFF858B95), size: 19),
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
              child: Text('$_volume%', textAlign: TextAlign.end, style: const TextStyle(color: Color(0xFF858B95), fontSize: 11)),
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
        child: Text('Очередь пока пуста', style: TextStyle(color: Color(0xFF858B95))),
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
          borderRadius: BorderRadius.circular(7),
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
            subtitle: Text(item.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFF858B95))),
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
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF858B95), size: 19),
                ),
              ],
            ),
            onTap: () => widget.onSelectQueueTrack(item),
          ),
        );
      },
    );
  }

  Widget _queueSection() {
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Row(
                  children: [
                    Icon(Icons.queue_music_rounded, color: Color(0xFFFFD34E), size: 19),
                    SizedBox(width: 9),
                    Text('Далее в очереди', style: TextStyle(fontSize: 15, letterSpacing: .2, fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Очистить очередь',
                visualDensity: VisualDensity.compact,
                onPressed: widget.onClearQueue,
                icon: const Icon(Icons.clear_all_rounded, color: Color(0xFF858B95), size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _queuePanel(),
        ],
      ),
    );
  }

  Widget _panel({required Widget child, EdgeInsets padding = const EdgeInsets.all(18)}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B21),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.055)),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101014),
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
                          const Text('NOW PLAYING / 001', style: TextStyle(fontSize: 10, color: Color(0xFF858B95), letterSpacing: 2, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 3),
                          Text('MUSIC ONE PLAYER', style: TextStyle(fontSize: 10, color: widget.accent, letterSpacing: 2.4, fontWeight: FontWeight.w900)),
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
                        padding: const EdgeInsets.fromLTRB(18, 18, 18, 36),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1180),
                            child: Column(
                              children: [
                                if (wide)
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (_showVideo)
                                        Expanded(flex: 3, child: _videoPanel())
                                      else if (_showCover)
                                        Expanded(child: Center(child: artwork)),
                                      const SizedBox(width: 22),
                                      Expanded(
                                        flex: 2,
                                        child: Column(
                                          children: [
                                            _panel(child: controls, padding: const EdgeInsets.fromLTRB(28, 32, 28, 24)),
                                            if (_showLyrics) ...[
                                              const SizedBox(height: 14),
                                              _panel(child: _lyricsPanel()),
                                            ],
                                            if (_showQueue) ...[
                                              const SizedBox(height: 14),
                                              _queueSection(),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  )
                                else ...[
                                  if (_showVideo) _videoPanel(),
                                  if (_showCover && !_showVideo) Center(child: artwork),
                                  const SizedBox(height: 24),
                                  _panel(child: controls, padding: const EdgeInsets.fromLTRB(12, 26, 12, 18)),
                                  if (_showLyrics) ...[
                                    const SizedBox(height: 18),
                                    _panel(child: _lyricsPanel()),
                                  ],
                                  if (_showQueue) ...[
                                    const SizedBox(height: 18),
                                    _queueSection(),
                                  ],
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
