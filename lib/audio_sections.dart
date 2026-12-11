import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import 'music_track.dart';

enum AudioSectionKind { radio }

class AudioSectionPage extends StatefulWidget {
  final AudioSectionKind kind;
  final Color accent;
  final Future<void> Function(MusicTrack track)? onPlay;

  const AudioSectionPage({
    super.key,
    required this.kind,
    required this.accent,
    this.onPlay,
  });

  @override
  State<AudioSectionPage> createState() => _AudioSectionPageState();
}

class _AudioSectionPageState extends State<AudioSectionPage> {
  static final Map<String, List<Map<String, dynamic>>> _memoryCache = {};
  final _searchController = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  int _loadRequest = 0;
  bool _loading = false;
  bool _playingRequest = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _value(Map<String, dynamic> item, List<String> keys,
      [String fallback = '']) {
    for (final key in keys) {
      final value = item[key]?.toString().trim() ?? '';
      if (value.isNotEmpty && value != 'null') return value;
    }
    return fallback;
  }

  Future<List<Map<String, dynamic>>> _fetchRadioStations(String query) async {
    const hosts = [
      'de1.api.radio-browser.info',
      'at1.api.radio-browser.info',
      'nl1.api.radio-browser.info',
    ];
    Object? lastError;
    for (final host in hosts) {
      try {
        final uri = Uri.https(host, '/json/stations/search', {
          'limit': '60',
          'order': 'clickcount',
          'reverse': 'true',
          'hidebroken': 'true',
          'lastcheckok': '1',
          'hls': 'false',
          if (query.isNotEmpty) 'name': query,
        });
        final response = await http.get(uri, headers: {
          'User-Agent': 'MUSIC-ONE/1.0 (desktop audio player)',
          'Accept': 'application/json',
        }).timeout(const Duration(seconds: 9));
        if (response.statusCode != 200) {
          throw HttpException(
              'Radio Browser вернул код \${response.statusCode}.');
        }
        return (jsonDecode(response.body) as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) =>
                _value(item, ['name']).isNotEmpty &&
                _value(item, ['url_resolved', 'url']).startsWith('http') &&
                _value(item, ['lastcheckok'], '1') == '1' &&
                _value(item, ['hls'], '0') != '1' &&
                const {'MP3', 'AAC', 'AAC+'}
                    .contains(_value(item, ['codec']).toUpperCase()))
            .toList();
      } catch (error) {
        lastError = error;
      }
    }
    throw Exception('Не удалось связаться с каталогом радио: \${lastError}');
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (!mounted) return;
    final requestId = ++_loadRequest;
    final query = _searchController.text.trim();
    final cacheKey = 'radio:\${query.toLowerCase()}';
    final cached = _memoryCache[cacheKey];
    setState(() {
      _loading = cached == null || forceRefresh;
      _error = null;
      if (cached != null) _items = cached;
    });
    try {
      final items = await _fetchRadioStations(query);
      if (!mounted || requestId != _loadRequest) return;
      _memoryCache[cacheKey] = items;
      setState(() {
        _items = items;
        _error = null;
      });
    } catch (error) {
      if (!mounted || requestId != _loadRequest) return;
      setState(() {
        _error = cached != null
            ? 'Не удалось обновить каталог. Показаны ранее загруженные станции.'
            : error.toString().replaceFirst('Exception: ', '');
        if (cached == null) _items = [];
      });
    } finally {
      if (mounted && requestId == _loadRequest) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _playStation(Map<String, dynamic> item) async {
    final stream = _value(item, ['url_resolved', 'url']);
    if (stream.isEmpty || widget.onPlay == null || _playingRequest) return;
    setState(() => _playingRequest = true);
    try {
      await widget.onPlay!(MusicTrack(
        id: 'radio:\${_value(item, ['stationuuid'], stream)}',
        title: _value(item, ['name'], 'Радиостанция'),
        artist: _value(item, ['country'], 'Интернет-радио'),
        album: 'Радио',
        image: _value(item, ['favicon']),
        audio: stream,
        license: '',
        shareUrl: _value(item, ['homepage']),
        duration: 0,
      ));
    } catch (error) {
      if (mounted) {
        final message = error.toString();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            message.contains('80072EE2') ||
                    message.contains('Failed to set source')
                ? 'Не удалось открыть аудиопоток. Возможно, сервер временно не отвечает. Попробуй другую станцию.'
                : 'Не удалось начать воспроизведение. Попробуй ещё раз.',
          ),
        ));
      }
    } finally {
      if (mounted) setState(() => _playingRequest = false);
    }
  }

  Widget _fallbackCover() => Container(
        color: const Color(0xFF252B25),
        alignment: Alignment.center,
        child: Icon(Icons.radio_rounded, color: widget.accent, size: 24),
      );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return ListView(
      padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 26, wide ? 34 : 18, 38),
      children: [
        Container(
          padding: EdgeInsets.all(wide ? 26 : 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                widget.accent.withValues(alpha: .19),
                const Color(0xFF171B17),
                const Color(0xFF111411),
              ],
            ),
            border: Border.all(color: widget.accent.withValues(alpha: .17)),
          ),
          child: Row(children: [
            Container(
              width: wide ? 66 : 54,
              height: wide ? 66 : 54,
              decoration: BoxDecoration(
                color: widget.accent.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(Icons.radio_rounded,
                  color: widget.accent, size: wide ? 31 : 26),
            ),
            const SizedBox(width: 17),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Радио',
                      style: TextStyle(
                          fontSize: wide ? 29 : 24,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.7)),
                  const SizedBox(height: 5),
                  Text('РАДИОСТАНЦИИ СО ВСЕГО МИРА',
                      style: TextStyle(
                          color: widget.accent,
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.35)),
                ],
              ),
            ),
          ]),
        ),
        const SizedBox(height: 18),
        const Text(
          'Слушай интернет-радиостанции напрямую из их публичных потоков. Доступность зависит от вещателя.',
          style: TextStyle(
              color: Color(0xFFAAA99F), fontSize: 12, height: 1.5),
        ),
        const SizedBox(height: 22),
        Material(
          color: const Color(0xFF171A17),
          borderRadius: BorderRadius.circular(14),
          child: TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(forceRefresh: true),
            decoration: InputDecoration(
              hintText: 'Найти радиостанцию…',
              prefixIcon: Icon(Icons.search_rounded, color: widget.accent),
              suffixIcon: IconButton(
                icon: const Icon(Icons.arrow_forward_rounded),
                onPressed: () => _load(forceRefresh: true),
              ),
            ),
          ),
        ),
        const SizedBox(height: 22),
        Row(children: [
          Expanded(
            child: Text(
              _searchController.text.trim().isEmpty
                  ? 'ПОПУЛЯРНЫЕ СТАНЦИИ'
                  : 'РЕЗУЛЬТАТЫ ПОИСКА',
              style: const TextStyle(
                  color: Color(0xFF89847A),
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.5),
            ),
          ),
          if (_loading)
            SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: widget.accent)),
          IconButton(
            tooltip: 'Обновить каталог',
            onPressed: _loading ? null : () => _load(forceRefresh: true),
            icon: const Icon(Icons.refresh_rounded, size: 18),
          ),
        ]),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(_error!,
                style: const TextStyle(color: Colors.orangeAccent)),
          ),
        if (!_loading && _error == null && _items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Text('Пока ничего не найдено. Попробуй другой запрос.',
                style: TextStyle(color: Colors.white54)),
          ),
        ..._items.map((item) {
          final name = _value(item, ['name'], 'Радиостанция');
          final subtitle =
              '\${_value(item, ['country'], 'Страна не указана')} · '
              '\${_value(item, ['codec'], 'Аудио')}';
          final image = _value(item, ['favicon']);
          return Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Material(
              color: const Color(0xFF171A17),
              borderRadius: BorderRadius.circular(15),
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox(
                    width: 54,
                    height: 54,
                    child: image.isNotEmpty
                        ? Image.network(
                            image,
                            fit: BoxFit.cover,
                            cacheWidth: 162,
                            cacheHeight: 162,
                            errorBuilder: (_, _, _) => _fallbackCover(),
                          )
                        : _fallbackCover(),
                  ),
                ),
                title: Text(name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w800)),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10, color: Colors.white54)),
                ),
                trailing: IconButton(
                  tooltip: 'Воспроизвести',
                  onPressed: _loading || _playingRequest
                      ? null
                      : () => _playStation(item),
                  icon: Icon(Icons.play_circle_fill_rounded,
                      color: widget.accent, size: 25),
                ),
                onTap: _loading || _playingRequest
                    ? null
                    : () => _playStation(item),
              ),
            ),
          );
        }),
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text(
            'Радиопотоки предоставляются самими станциями. Некоторые станции могут быть недоступны или менять адрес потока.',
            style: TextStyle(
                color: Colors.white38, fontSize: 10, height: 1.4),
          ),
        ),
      ],
    );
  }
}
