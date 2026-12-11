import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'music_track.dart';

enum AudioSectionKind { podcasts, audiobooks, radio }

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
  final _searchController = TextEditingController();
  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _items = [];

  String get _title => switch (widget.kind) {
        AudioSectionKind.podcasts => 'Подкасты',
        AudioSectionKind.audiobooks => 'Аудиокниги',
        AudioSectionKind.radio => 'Радио',
      };

  String get _subtitle => switch (widget.kind) {
        AudioSectionKind.podcasts => 'ШОУ, ИСТОРИИ И НОВЫЕ ВЫПУСКИ',
        AudioSectionKind.audiobooks => 'КНИГИ, КОТОРЫЕ МОЖНО СЛУШАТЬ',
        AudioSectionKind.radio => 'РАДИОСТАНЦИИ СО ВСЕГО МИРА',
      };

  String get _description => switch (widget.kind) {
        AudioSectionKind.podcasts => 'Находи интересные шоу и открывай страницы подкастов. Каталог использует открытый поиск Apple Podcasts.',
        AudioSectionKind.audiobooks => 'Открывай аудиокниги из каталога LibriVox — записи произведений, доступных в общественном достоянии.',
        AudioSectionKind.radio => 'Слушай интернет-радиостанции напрямую из их публичных потоков. Доступность зависит от вещателя.',
      };

  IconData get _icon => switch (widget.kind) {
        AudioSectionKind.podcasts => Icons.mic_rounded,
        AudioSectionKind.audiobooks => Icons.menu_book_rounded,
        AudioSectionKind.radio => Icons.radio_rounded,
      };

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

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final query = _searchController.text.trim();
      late final List<Map<String, dynamic>> items;
      switch (widget.kind) {
        case AudioSectionKind.podcasts:
          final term = query.isEmpty ? 'popular podcasts' : query;
          final uri = Uri.https('itunes.apple.com', '/search', {
            'term': term,
            'media': 'podcast',
            'entity': 'podcast',
            'limit': '30',
          });
          final response = await http.get(uri).timeout(const Duration(seconds: 18));
          if (response.statusCode != 200) throw Exception('Каталог подкастов временно недоступен.');
          final decoded = jsonDecode(response.body) as Map<String, dynamic>;
          items = (decoded['results'] as List? ?? [])
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList();
          break;
        case AudioSectionKind.audiobooks:
          final uri = Uri.https('librivox.org', '/api/feed/audiobooks', {
            'format': 'json',
            'limit': '30',
            if (query.isNotEmpty) 'title': query,
          });
          final response = await http.get(uri).timeout(const Duration(seconds: 18));
          if (response.statusCode != 200) throw Exception('Каталог аудиокниг временно недоступен.');
          final decoded = jsonDecode(response.body);
          final raw = decoded is Map ? (decoded['books'] ?? decoded['books_list']) : decoded;
          items = (raw as List? ?? [])
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList();
          break;
        case AudioSectionKind.radio:
          final uri = Uri.https('de1.api.radio-browser.info', '/json/stations/search', {
            'limit': '40',
            'order': 'clickcount',
            'reverse': 'true',
            'hidebroken': 'true',
            if (query.isNotEmpty) 'name': query,
          });
          final response = await http.get(uri, headers: {
            'User-Agent': 'MUSIC-ONE/1.0 (desktop audio player)',
          }).timeout(const Duration(seconds: 18));
          if (response.statusCode != 200) throw Exception('Каталог радиостанций временно недоступен.');
          items = (jsonDecode(response.body) as List)
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList();
          break;
      }
      if (mounted) setState(() => _items = items);
    } catch (error) {
      if (mounted) {
        setState(() {
          _items = [];
          _error = error.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _value(Map<String, dynamic> item, List<String> keys, [String fallback = '']) {
    for (final key in keys) {
      final value = item[key]?.toString().trim() ?? '';
      if (value.isNotEmpty && value != 'null') return value;
    }
    return fallback;
  }

  Future<void> _open(String value) async {
    final uri = Uri.tryParse(value);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _activate(Map<String, dynamic> item) async {
    if (widget.kind == AudioSectionKind.radio) {
      final stream = _value(item, ['url_resolved', 'url']);
      if (stream.isEmpty || widget.onPlay == null) return;
      final name = _value(item, ['name'], 'Радиостанция');
      await widget.onPlay!(MusicTrack(
        id: 'radio:${_value(item, ['stationuuid'], stream)}',
        title: name,
        artist: _value(item, ['country'], 'Интернет-радио'),
        album: 'Радио',
        image: _value(item, ['favicon']),
        audio: stream,
        license: '',
        shareUrl: _value(item, ['homepage']),
        duration: 0,
      ));
      return;
    }
    final url = widget.kind == AudioSectionKind.podcasts
        ? _value(item, ['collectionViewUrl', 'feedUrl'])
        : _value(item, ['url_librivox', 'url_iarchive']);
    await _open(url);
  }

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
              colors: [widget.accent.withValues(alpha: .19), const Color(0xFF171B17), const Color(0xFF111411)],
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
              child: Icon(_icon, color: widget.accent, size: wide ? 31 : 26),
            ),
            const SizedBox(width: 17),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_title, style: TextStyle(fontSize: wide ? 29 : 24, fontWeight: FontWeight.w900, letterSpacing: -.7)),
              const SizedBox(height: 5),
              Text(_subtitle, style: TextStyle(color: widget.accent, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.35)),
            ])),
          ]),
        ),
        const SizedBox(height: 18),
        Text(_description, style: const TextStyle(color: Color(0xFFAAA99F), fontSize: 12, height: 1.5)),
        const SizedBox(height: 22),
        Material(
          color: const Color(0xFF171A17),
          borderRadius: BorderRadius.circular(14),
          child: TextField(
          controller: _searchController,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _load(),
          decoration: InputDecoration(
            hintText: switch (widget.kind) {
              AudioSectionKind.podcasts => 'Найти подкаст или тему…',
              AudioSectionKind.audiobooks => 'Найти аудиокнигу…',
              AudioSectionKind.radio => 'Найти радиостанцию…',
            },
            prefixIcon: Icon(Icons.search_rounded, color: widget.accent),
            suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: _load),
          ),
          ),
        ),
        const SizedBox(height: 22),
        Row(children: [
          Expanded(child: Text(
            _searchController.text.trim().isEmpty ? 'ПОПУЛЯРНОЕ И НОВОЕ' : 'РЕЗУЛЬТАТЫ ПОИСКА',
            style: const TextStyle(color: Color(0xFF89847A), fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.5),
          )),
          if (_loading) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: widget.accent)),
          IconButton(tooltip: 'Обновить каталог', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh_rounded, size: 18)),
        ]),
        if (_error != null)
          Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
        if (!_loading && _error == null && _items.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 28), child: Text('Пока ничего не найдено. Попробуй другой запрос.', style: TextStyle(color: Colors.white54))),
        ..._items.map((item) {
          final title = widget.kind == AudioSectionKind.podcasts
              ? _value(item, ['collectionName'], 'Без названия')
              : widget.kind == AudioSectionKind.audiobooks
                  ? _value(item, ['title'], 'Без названия')
                  : _value(item, ['name'], 'Радиостанция');
          final subtitle = widget.kind == AudioSectionKind.podcasts
              ? _value(item, ['artistName'], 'Подкаст')
              : widget.kind == AudioSectionKind.audiobooks
                  ? _value(item, ['authors', 'description'], 'LibriVox')
                  : '${_value(item, ['country'], 'Интернет')} · ${_value(item, ['codec'], 'Аудио')}';
          final image = widget.kind == AudioSectionKind.podcasts
              ? _value(item, ['artworkUrl600', 'artworkUrl100'])
              : widget.kind == AudioSectionKind.audiobooks
                  ? _value(item, ['coverart'])
                  : _value(item, ['favicon']);
          return Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Material(
              color: const Color(0xFF171A17),
              borderRadius: BorderRadius.circular(15),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox(width: 54, height: 54,
                    child: image.isNotEmpty
                        ? Image.network(image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _fallbackCover())
                        : _fallbackCover()),
                ),
                title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Colors.white54))),
                trailing: Icon(widget.kind == AudioSectionKind.radio ? Icons.play_circle_fill_rounded : Icons.open_in_new_rounded, color: widget.accent, size: 23),
                onTap: () => _activate(item),
              ),
            ),
          );
        }),
        if (widget.kind == AudioSectionKind.radio)
          const Padding(padding: EdgeInsets.only(top: 12), child: Text('Радиопотоки предоставляются самими станциями. Некоторые станции могут быть недоступны или менять адрес потока.', style: TextStyle(color: Colors.white38, fontSize: 10, height: 1.4))),
      ],
    );
  }

  Widget _fallbackCover() => Container(
    color: const Color(0xFF252B25),
    child: Icon(_icon, color: widget.accent, size: 24),
  );
}
