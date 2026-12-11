import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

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
  static final Map<String, List<Map<String, dynamic>>> _memoryCache = {};
  static final Map<String, Map<String, dynamic>> _bookDetailsCache = {};
  List<Map<String, dynamic>> _catalogItems = [];
  int _loadRequest = 0;
  final _searchController = TextEditingController();
  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  String? _collectionTitle;
  String _collectionArtist = '';
  String _collectionImage = '';
  bool _playingRequest = false;

  bool get _showingEpisodes => widget.kind == AudioSectionKind.podcasts && _collectionTitle != null;
  bool get _showingChapters => widget.kind == AudioSectionKind.audiobooks && _collectionTitle != null;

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
          throw HttpException('Radio Browser вернул код ${response.statusCode}.');
        }
        return (jsonDecode(response.body) as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => _value(item, ['name']).isNotEmpty &&
                _value(item, ['url_resolved', 'url']).startsWith('http') &&
                _value(item, ['lastcheckok'], '1') == '1' &&
                _value(item, ['hls'], '0') != '1' &&
                const {'MP3', 'AAC', 'AAC+'}.contains(_value(item, ['codec']).toUpperCase()))
            .toList();
      } catch (error) {
        lastError = error;
      }
    }
    throw Exception('Не удалось связаться с каталогом радио: $lastError');
  }

  Future<String> _lookupBookCover(String title, String author) async {
    try {
      final uri = Uri.https('openlibrary.org', '/search.json', {
        'title': title,
        if (author.isNotEmpty) 'author': author,
        'limit': '1',
        'fields': 'cover_i',
      });
      final response = await http.get(uri, headers: {
        'User-Agent': 'MUSIC-ONE/1.0 (book cover lookup)',
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return '';
      final decoded = jsonDecode(response.body);
      final docs = decoded is Map ? decoded['docs'] : null;
      if (docs is! List || docs.isEmpty || docs.first is! Map) return '';
      final coverId = docs.first['cover_i'];
      return coverId == null ? '' : 'https://covers.openlibrary.org/b/id/$coverId-M.jpg';
    } catch (_) {
      return '';
    }
  }

  Future<void> _hydrateAudiobookCovers(
    List<Map<String, dynamic>> items,
    int requestId,
  ) async {
    final missing = items.take(30).where((item) =>
        _value(item, ['coverart_jpg', 'coverart_thumbnail']).isEmpty &&
        _value(item, ['title']).isNotEmpty).toList();
    for (var start = 0; start < missing.length; start += 6) {
      if (!mounted || requestId != _loadRequest) return;
      final batch = missing.skip(start).take(6).toList();
      final covers = await Future.wait(batch.map((item) => _lookupBookCover(
            _value(item, ['title']),
            _authors(item['authors']),
          )));
      var changed = false;
      for (var index = 0; index < batch.length; index++) {
        if (covers[index].isEmpty) continue;
        batch[index]['coverart_jpg'] = covers[index];
        changed = true;
      }
      if (changed && mounted && requestId == _loadRequest) {
        _memoryCache['${AudioSectionKind.audiobooks.name}:${_searchController.text.trim().toLowerCase()}'] = items;
        setState(() {
          _items = List<Map<String, dynamic>>.from(_items);
          _catalogItems = List<Map<String, dynamic>>.from(items);
        });
      }
    }
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (!mounted || _collectionTitle != null) return;
    final requestId = ++_loadRequest;
    final query = _searchController.text.trim();
    final cacheKey = '${widget.kind.name}:${query.toLowerCase()}';
    final cached = _memoryCache[cacheKey];

    // Returning to a section should show its last successful catalog instantly.
    // Network refresh is reserved for an explicit refresh/search action.
    if (cached != null && !forceRefresh) {
      setState(() {
        _items = cached;
        _catalogItems = cached;
        _loading = false;
        _error = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      if (cached != null) {
        _items = cached;
        _catalogItems = cached;
      }
    });
    try {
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
          final response = await http.get(uri, headers: {'User-Agent': 'MUSIC-ONE/1.0', 'Accept': 'application/json'}).timeout(const Duration(seconds: 35));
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
            'coverart': '1',
            'sort_order': 'desc',
            if (query.isNotEmpty) 'title': query,
          });
          final response = await http.get(uri, headers: {'User-Agent': 'MUSIC-ONE/1.0', 'Accept': 'application/json'}).timeout(const Duration(seconds: 35));
          if (response.statusCode != 200) throw Exception('Каталог аудиокниг временно недоступен.');
          final decoded = jsonDecode(response.body);
          final raw = decoded is Map ? decoded['books'] : decoded;
          items = (raw as List? ?? [])
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .where((item) => _value(item, ['title']).isNotEmpty)
              .toList();
          break;
        case AudioSectionKind.radio:
          items = await _fetchRadioStations(query);
          break;
      }
      if (requestId != _loadRequest || !mounted) return;
      _memoryCache[cacheKey] = items;
      setState(() {
        _items = items;
        _catalogItems = items;
      });
      if (widget.kind == AudioSectionKind.audiobooks) {
        unawaited(_hydrateAudiobookCovers(items, requestId));
      }
    } catch (error) {
      if (requestId == _loadRequest && mounted) {
        setState(() {
          if (cached == null) _items = [];
          _error = cached != null
              ? 'Не удалось обновить каталог. Показаны ранее загруженные результаты.'
              : error.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (requestId == _loadRequest && mounted) setState(() => _loading = false);
    }
  }

  String _value(Map<String, dynamic> item, List<String> keys, [String fallback = '']) {
    for (final key in keys) {
      final value = item[key]?.toString().trim() ?? '';
      if (value.isNotEmpty && value != 'null') return value;
    }
    return fallback;
  }

  String _xmlText(String value) => value
      .replaceAll(RegExp(r'<!\[CDATA\['), '')
      .replaceAll(']]>', '')
      .replaceAll('&amp;', '&').replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>').replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'").replaceAll('&apos;', "'")
      .replaceAll(RegExp(r'<[^>]+>'), '').trim();

  String _rssTag(String source, String tag) {
    final match = RegExp(
      '<(?:[A-Za-z0-9_]+:)?$tag(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?$tag>',
      caseSensitive: false,
    ).firstMatch(source);
    return match == null ? '' : _xmlText(match.group(1) ?? '');
  }

  String _rssAttribute(String source, String tag, String attribute) {
    final tagMatch = RegExp(
      '<(?:[A-Za-z0-9_]+:)?$tag\\b([^>]*)>',
      caseSensitive: false,
    ).firstMatch(source);
    if (tagMatch == null) return '';
    final attr = RegExp(
      '$attribute\\s*=\\s*["\\x27]([^"\\x27]+)["\\x27]',
      caseSensitive: false,
    ).firstMatch(tagMatch.group(1) ?? '');
    return attr == null ? '' : _xmlText(attr.group(1) ?? '');
  }

  String _rssAudioUrl(String block) {
    for (final tag in ['enclosure', 'content']) {
      final url = _rssAttribute(block, tag, 'url');
      if (url.startsWith('http://') || url.startsWith('https://')) return url;
    }
    for (final match in RegExp(
      r'<(?:[A-Za-z0-9_]+:)?link\b([^>]*)>',
      caseSensitive: false,
    ).allMatches(block)) {
      final attrs = match.group(1) ?? '';
      final rel = RegExp('rel\\s*=\\s*["\\x27]([^"\\x27]+)',
          caseSensitive: false).firstMatch(attrs)?.group(1)?.toLowerCase();
      final href = RegExp('href\\s*=\\s*["\\x27]([^"\\x27]+)',
          caseSensitive: false).firstMatch(attrs)?.group(1);
      if ((rel == 'enclosure' || rel == 'audio') && href != null) {
        final url = _xmlText(href);
        if (url.startsWith('http://') || url.startsWith('https://')) return url;
      }
    }
    return '';
  }

  List<Map<String, dynamic>> _parsePodcastFeed(String xml) {
    final episodes = <Map<String, dynamic>>[];
    final pattern = RegExp(
      r'<(?:item|entry)\b[^>]*>([\s\S]*?)</(?:item|entry)>',
      caseSensitive: false,
    );
    for (final match in pattern.allMatches(xml)) {
      final block = match.group(1) ?? '';
      final title = _rssTag(block, 'title');
      final audio = _rssAudioUrl(block);
      if (title.isEmpty || audio.isEmpty) continue;
      episodes.add({
        'title': title,
        'audio': audio,
        'image': _rssAttribute(block, 'image', 'href').isEmpty
            ? _collectionImage
            : _rssAttribute(block, 'image', 'href'),
        'duration': _seconds(_rssTag(block, 'duration')).toString(),
      });
      if (episodes.length >= 100) break;
    }
    return episodes;
  }

  int _seconds(String value) {
    final parts = value.split(':').map((v) => int.tryParse(v) ?? 0).toList();
    if (parts.length == 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
    if (parts.length == 2) return parts[0] * 60 + parts[1];
    return int.tryParse(value) ?? 0;
  }

  String _authors(dynamic value) {
    if (value is! List) return '';
    return value.whereType<Map>().map((author) =>
      [author['first_name'], author['last_name']]
        .where((part) => part != null && part.toString().trim().isNotEmpty)
        .join(' ')).where((name) => name.trim().isNotEmpty).join(', ');
  }

  void _backToCatalog() {
    ++_loadRequest;
    setState(() {
      _collectionTitle = null;
      _collectionArtist = '';
      _collectionImage = '';
      _items = _catalogItems;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _activate(Map<String, dynamic> item) async {
    if (_showingEpisodes) {
      final audio = _value(item, ['audio']);
      if (audio.isEmpty || widget.onPlay == null) return;
      setState(() => _playingRequest = true);
      try {
        await widget.onPlay!(MusicTrack(
          id: 'podcast:${audio.hashCode}',
          title: _value(item, ['title'], 'Выпуск подкаста'),
          artist: _collectionArtist,
          album: _collectionTitle ?? 'Подкасты',
          image: _value(item, ['image'], _collectionImage),
          audio: audio, license: '', shareUrl: '',
          duration: int.tryParse(_value(item, ['duration'])) ?? 0,
        ));
      } catch (error) {
        if (mounted) {
          final message = error.toString();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(message.contains('80072EE2') || message.contains('Failed to set source')
                ? 'Не удалось открыть аудиопоток. Возможно, сервер временно не отвечает. Попробуй другой выпуск или станцию.'
                : 'Не удалось начать воспроизведение. Попробуй ещё раз.'),
          ));
        }
      } finally {
        if (mounted) setState(() => _playingRequest = false);
      }
      return;
    }
    if (_showingChapters) {
      final audio = _value(item, ['listen_url']);
      if (audio.isEmpty || widget.onPlay == null) return;
      setState(() => _playingRequest = true);
      try {
        await widget.onPlay!(MusicTrack(
          id: 'librivox:${_value(item, ['id'], audio)}',
          title: _value(item, ['title'], 'Глава аудиокниги'),
          artist: _collectionArtist.isEmpty ? 'LibriVox' : _collectionArtist,
          album: _collectionTitle ?? 'Аудиокниги',
          image: _collectionImage, audio: audio,
          license: 'Public Domain', shareUrl: '',
          duration: _seconds(_value(item, ['playtime'])),
        ));
      } catch (error) {
        if (mounted) {
          final message = error.toString();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(message.contains('80072EE2') || message.contains('Failed to set source')
                ? 'Не удалось открыть аудиопоток. Возможно, сервер временно не отвечает. Попробуй другой выпуск или станцию.'
                : 'Не удалось начать воспроизведение. Попробуй ещё раз.'),
          ));
        }
      } finally {
        if (mounted) setState(() => _playingRequest = false);
      }
      return;
    }
    if (widget.kind == AudioSectionKind.podcasts) {
      final feed = Uri.tryParse(_value(item, ['feedUrl']));
      if (feed == null || !feed.hasScheme) return;
      final cachedEpisodes = _memoryCache['episodes:$feed'];
      setState(() {
        _loading = cachedEpisodes == null;
        _collectionTitle = _value(item, ['collectionName'], 'Подкаст');
        if (cachedEpisodes != null) _items = cachedEpisodes;
        _collectionArtist = _value(item, ['artistName'], 'Подкаст');
        _collectionImage = _value(item, ['artworkUrl600', 'artworkUrl100']);
      });
      if (cachedEpisodes != null) return;
      try {
        final response = await http.get(feed, headers: {'User-Agent': 'MUSIC-ONE/1.0', 'Accept': 'application/rss+xml, application/xml, text/xml, */*'}).timeout(const Duration(seconds: 35));
        if (response.statusCode != 200) throw Exception('Не удалось загрузить выпуски.');
        if (response.bodyBytes.length > 12 * 1024 * 1024) {
          throw Exception('RSS-лента слишком большая. Попробуй другой подкаст.');
        }
        final xml = utf8.decode(response.bodyBytes, allowMalformed: true);
        final episodes = _parsePodcastFeed(xml);
        if (episodes.isEmpty) {
          throw Exception('В RSS-ленте нет доступных аудиовыпусков.');
        }
        if (mounted) {
          _memoryCache['episodes:$feed'] = episodes;
          setState(() => _items = episodes);
        }
      } catch (error) {
        if (mounted) setState(() => _error = cachedEpisodes != null
            ? 'Не удалось обновить выпуски. Показаны ранее загруженные.'
            : error.toString().replaceFirst('Exception: ', ''));
      } finally {
        if (mounted) setState(() => _loading = false);
      }
      return;
    }
    if (widget.kind == AudioSectionKind.audiobooks) {
      final bookId = _value(item, ['id']);
      final cachedDetail = _bookDetailsCache[bookId];
      setState(() {
        _collectionTitle = _value(item, ['title'], 'Аудиокнига');
        _collectionArtist = _authors(item['authors']);
        _collectionImage = _value(item, ['coverart_jpg', 'coverart_thumbnail']);
        _items = cachedDetail?['chapters'] as List<Map<String, dynamic>>? ?? [];
        _loading = cachedDetail == null;
        _error = null;
      });
      if (cachedDetail != null) return;
      try {
        var detail = cachedDetail == null ? null : Map<String, dynamic>.from(cachedDetail);
        if (detail == null && bookId.isNotEmpty) {
          final detailUri = Uri.https('librivox.org', '/api/feed/audiobooks', {
            'id': bookId,
            'format': 'json',
            'extended': '1',
            'coverart': '1',
          });
          try {
            final response = await http.get(detailUri, headers: {
              'User-Agent': 'MUSIC-ONE/1.0',
              'Accept': 'application/json',
            }).timeout(const Duration(seconds: 20));
            if (response.statusCode == 200) {
              final decoded = jsonDecode(response.body);
              final books = decoded is Map ? decoded['books'] : null;
              if (books is List && books.isNotEmpty && books.first is Map) {
                detail = Map<String, dynamic>.from(books.first as Map);
              }
            }
          } catch (_) {
            // Continue with the lighter audiotracks and RSS fallbacks below.
          }
        }
        var chapters = cachedDetail?['chapters'] is List
            ? (cachedDetail!['chapters'] as List)
                .whereType<Map>()
                .map((v) => Map<String, dynamic>.from(v))
                .toList()
            : <Map<String, dynamic>>[];
        if (chapters.isEmpty && detail != null && detail['sections'] is List) {
          chapters = (detail['sections'] as List)
              .whereType<Map>()
              .map((v) => Map<String, dynamic>.from(v))
              .toList();
        }
        var cover = detail?['cover']?.toString() ??
            (detail == null
                ? _collectionImage
                : _value(detail, ['coverart_jpg', 'coverart_thumbnail'], _collectionImage));
        var authors = detail?['authors_text']?.toString() ??
            (detail == null ? _collectionArtist : _authors(detail['authors']));
        if (chapters.isEmpty && bookId.isNotEmpty) {
          try {
            final tracksUri = Uri.https('librivox.org', '/api/feed/audiotracks', {
              'project_id': bookId,
              'format': 'json',
            });
            final response = await http.get(tracksUri, headers: {
              'User-Agent': 'MUSIC-ONE/1.0',
              'Accept': 'application/json',
            }).timeout(const Duration(seconds: 18));
            if (response.statusCode == 200) {
              final decoded = jsonDecode(response.body);
              final raw = decoded is Map ? decoded['sections'] : null;
              chapters = raw is List
                  ? raw.whereType<Map>().map((v) => Map<String, dynamic>.from(v)).toList()
                  : <Map<String, dynamic>>[];
            }
          } catch (_) {}
        }
        if (chapters.isEmpty) {
          final rss = Uri.tryParse(_value(detail ?? item, ['url_rss']));
          if (rss != null && rss.hasScheme) {
            try {
              final response = await http.get(rss, headers: {
                'User-Agent': 'MUSIC-ONE/1.0',
                'Accept': 'application/rss+xml, application/xml, text/xml, */*',
              }).timeout(const Duration(seconds: 18));
              if (response.statusCode == 200) {
                final xml = utf8.decode(response.bodyBytes, allowMalformed: true);
                chapters = _parsePodcastFeed(xml).map((episode) => {
                  'title': episode['title'],
                  'listen_url': episode['audio'],
                  'playtime': episode['duration'] ?? '0',
                }).toList();
              }
            } catch (_) {}
          }
        }
        if (cover.isEmpty) {
          cover = await _lookupBookCover(
            _value(item, ['title'], 'Аудиокнига'),
            authors,
          );
        }
        chapters = chapters.where((chapter) =>
            _value(chapter, ['listen_url', 'audio']).startsWith('http')).toList();
        if (chapters.isEmpty) {
          throw Exception('У этой книги пока не удалось получить главы. Попробуй другую книгу.');
        }
        if (cover.isNotEmpty) item['coverart_jpg'] = cover;
        final savedDetail = <String, dynamic>{
          'chapters': chapters,
          'cover': cover,
          'authors_text': authors,
        };
        if (bookId.isNotEmpty) _bookDetailsCache[bookId] = savedDetail;
        if (mounted) {
          setState(() {
            _collectionImage = cover;
            _collectionArtist = authors;
            _items = chapters;
          });
        }
      } catch (error) {
        if (mounted) {
          setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
        }
      } finally {
        if (mounted) setState(() => _loading = false);
      }
      return;
    }
    final stream = _value(item, ['url_resolved', 'url']);
    if (stream.isEmpty || widget.onPlay == null) return;
    setState(() => _playingRequest = true);
    try {
      await widget.onPlay!(MusicTrack(
        id: 'radio:${_value(item, ['stationuuid'], stream)}',
        title: _value(item, ['name'], 'Радиостанция'),
        artist: _value(item, ['country'], 'Интернет-радио'),
        album: 'Радио', image: _value(item, ['favicon']),
        audio: stream, license: '', shareUrl: _value(item, ['homepage']),
        duration: 0,
      ));
    } catch (error) {
      if (mounted) {
        final message = error.toString();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(message.contains('80072EE2') || message.contains('Failed to set source')
              ? 'Не удалось открыть аудиопоток. Возможно, сервер временно не отвечает. Попробуй другой выпуск или станцию.'
              : 'Не удалось начать воспроизведение. Попробуй ещё раз.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _playingRequest = false);
    }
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
        if (_collectionTitle != null)
          Row(children: [
            IconButton(onPressed: _backToCatalog, icon: const Icon(Icons.arrow_back_rounded), tooltip: 'Назад к каталогу'),
            if (_collectionImage.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Image.network(
                  _collectionImage,
                  width: 42,
                  height: 42,
                  cacheWidth: 126,
                  cacheHeight: 126,
                  fit: BoxFit.cover,
                  loadingBuilder: (context, child, progress) => progress == null
                      ? child
                      : Container(
                          width: 42,
                          height: 42,
                          color: const Color(0xFF252B25),
                          alignment: Alignment.center,
                          child: SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: widget.accent,
                              value: progress.expectedTotalBytes == null
                                  ? null
                                  : progress.cumulativeBytesLoaded /
                                      progress.expectedTotalBytes!,
                            ),
                          ),
                        ),
                  errorBuilder: (_, _, _) => _fallbackCover(),
                ),
              ),
            const SizedBox(width: 10),
            Expanded(child: Text(_collectionTitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))),
          ]),
        if (_collectionTitle == null) Material(
          color: const Color(0xFF171A17),
          borderRadius: BorderRadius.circular(14),
          child: TextField(
          controller: _searchController,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _load(forceRefresh: true),
          decoration: InputDecoration(
            hintText: switch (widget.kind) {
              AudioSectionKind.podcasts => 'Найти подкаст или тему…',
              AudioSectionKind.audiobooks => 'Найти аудиокнигу…',
              AudioSectionKind.radio => 'Найти радиостанцию…',
            },
            prefixIcon: Icon(Icons.search_rounded, color: widget.accent),
            suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: () => _load(forceRefresh: true)),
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
          IconButton(tooltip: 'Обновить каталог', onPressed: _loading ? null : () => _load(forceRefresh: true), icon: const Icon(Icons.refresh_rounded, size: 18)),
        ]),
        if (_error != null)
          Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
        if (!_loading && _error == null && _items.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 28), child: Text('Пока ничего не найдено. Попробуй другой запрос.', style: TextStyle(color: Colors.white54))),
        ..._items.map((item) {
          final title = _showingEpisodes || _showingChapters
              ? _value(item, ['title'], 'Без названия')
              : widget.kind == AudioSectionKind.podcasts
                  ? _value(item, ['collectionName'], 'Без названия')
                  : widget.kind == AudioSectionKind.audiobooks
                      ? _value(item, ['title'], 'Без названия')
                      : _value(item, ['name'], 'Радиостанция');
          final subtitle = _showingEpisodes
              ? 'Выпуск подкаста'
              : _showingChapters
                  ? 'Глава аудиокниги'
                  : widget.kind == AudioSectionKind.podcasts
                      ? _value(item, ['artistName'], 'Подкаст')
                      : widget.kind == AudioSectionKind.audiobooks
                          ? _authors(item['authors'])
                          : '${_value(item, ['country'], 'Страна не указана')} · ${_value(item, ['codec'], 'Аудио')}';
          final image = _showingEpisodes
              ? _value(item, ['image'], _collectionImage)
              : _showingChapters
                  ? _collectionImage
                  : widget.kind == AudioSectionKind.podcasts
                      ? _value(item, ['artworkUrl600', 'artworkUrl100'])
                      : widget.kind == AudioSectionKind.audiobooks
                          ? _value(item, ['coverart_jpg', 'coverart_thumbnail'])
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
                        ? Image.network(
                            image,
                            fit: BoxFit.cover,
                            cacheWidth: 162,
                            cacheHeight: 162,
                            loadingBuilder: (context, child, progress) =>
                                progress == null
                                    ? child
                                    : Container(
                                        color: const Color(0xFF252B25),
                                        alignment: Alignment.center,
                                        child: SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 1.5,
                                            color: widget.accent,
                                          ),
                                        ),
                                      ),
                            errorBuilder: (_, _, _) => _fallbackCover(),
                          )
                        : _fallbackCover()),
                ),
                title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Colors.white54))),
                trailing: IconButton(
                  tooltip: _showingEpisodes || _showingChapters || widget.kind == AudioSectionKind.radio ? 'Воспроизвести' : 'Открыть',
                  onPressed: _loading || _playingRequest ? null : () => _activate(item),
                  icon: Icon(_showingEpisodes || _showingChapters || widget.kind == AudioSectionKind.radio ? Icons.play_circle_fill_rounded : Icons.chevron_right_rounded, color: widget.accent, size: 25),
                ),
                onTap: _loading || _playingRequest ? null : () => _activate(item),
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
