import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'music_track.dart';

class AudioSectionPage extends StatefulWidget {
  final Color accent;
  final Future<void> Function(MusicTrack track)? onPlay;
  const AudioSectionPage({super.key, required this.accent, this.onPlay});

  @override
  State<AudioSectionPage> createState() => _AudioSectionPageState();
}

class _AudioSectionPageState extends State<AudioSectionPage> {
  static final Map<String, List<Map<String, dynamic>>> _cache = {};
  static const _countryKey = 'music_one_radio_country_code';
  static const _favoritesKey = 'music_one_radio_favorites';
  static const _languageKey = 'music_one_language';

  final _search = TextEditingController();
  List<Map<String, dynamic>> _stations = [];
  List<Map<String, dynamic>> _countries = [];
  Map<String, Map<String, dynamic>> _favorites = {};
  String _countryCode = '';
  String _language = 'system';
  String _section = 'popular';
  int _request = 0;
  bool _loading = false;
  bool _loadingCountries = false;
  bool _playing = false;
  bool _checkingStations = false;
  bool _cancelScanRequested = false;
  int _checkedStations = 0;
  int _reachableStations = 0;
  int _unreachableStations = 0;
  final Map<String, bool> _stationHealth = {};
  final Map<String, DateTime> _stationCheckedAt = {};
  String? _error;

  static const _sections = {
    'popular': 'Популярные',
    'country': 'Для моей страны',
    'world': 'Весь мир',
    'favorites': 'Избранное',
  };

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  @override
  void dispose() {
    _search.dispose();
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

  String _id(Map<String, dynamic> item) =>
      _value(item, ['stationuuid', 'url_resolved', 'url']);


  String _languageCode() {
    if (_language != 'system') return _language;
    final device = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return const {'ru','en','uk','de','fr','es','tr','zh','ja'}.contains(device) ? device : 'en';
  }

  String _countryLabel(Map<String, dynamic> item) {
    final code = _value(item, ['iso_3166_1']).toUpperCase();
    final translations = item['translations'];
    final lang = _languageCode();
    const apiKeys = {'de':'deu','fr':'fra','it':'ita','es':'spa','pt':'por','ru':'rus','uk':'ukr','tr':'tur','zh':'zho','ja':'jpn'};
    if (translations is Map && apiKeys.containsKey(lang)) {
      final localized = translations[apiKeys[lang]];
      if (localized is Map) {
        final name = localized['common']?.toString().trim() ?? '';
        if (name.isNotEmpty) return name;
      }
    }
    if (lang == 'ru') {
      const names = {'GB':'Великобритания','US':'США','RU':'Россия','UA':'Украина','BY':'Беларусь','KZ':'Казахстан','DE':'Германия','FR':'Франция','IT':'Италия','ES':'Испания','PT':'Португалия','PL':'Польша','NL':'Нидерланды','BE':'Бельгия','CH':'Швейцария','AT':'Австрия','SE':'Швеция','NO':'Норвегия','DK':'Дания','FI':'Финляндия','IE':'Ирландия','GR':'Греция','TR':'Турция','CN':'Китай','JP':'Япония','KR':'Южная Корея','IN':'Индия','BR':'Бразилия','MX':'Мексика','CA':'Канада','AU':'Австралия','NZ':'Новая Зеландия','AR':'Аргентина','CL':'Чили','CO':'Колумбия','ZA':'ЮАР','AE':'ОАЭ','IL':'Израиль','EG':'Египет','GE':'Грузия','AM':'Армения','AZ':'Азербайджан','UZ':'Узбекистан','KG':'Кыргызстан','MD':'Молдова','CZ':'Чехия','SK':'Словакия','RO':'Румыния','BG':'Болгария','HR':'Хорватия','RS':'Сербия','IS':'Исландия','TH':'Таиланд','ID':'Индонезия','MY':'Малайзия','PH':'Филиппины','SG':'Сингапур'};
      if (names.containsKey(code)) return names[code]!;
    }
    final name = item['name']?.toString().trim() ?? '';
    return name.isNotEmpty ? name : code;
  }

  List<Map<String, dynamic>> _removeDuplicates(
      List<Map<String, dynamic>> stations) {
    final seenIds = <String>{};
    final seenStreams = <String>{};
    final seenNames = <String>{};
    final result = <Map<String, dynamic>>[];
    for (final station in stations) {
      final uuid = _value(station, ['stationuuid']).toLowerCase();
      final stream = _value(station, ['url_resolved', 'url']).toLowerCase();
      final name = _value(station, ['name']).toLowerCase().replaceAll(' ', '').replaceAll('-', '');
      final country = _value(station, ['countrycode', 'country']).toLowerCase();
      final nameKey = '$name:$country';
      final duplicate = (uuid.isNotEmpty && seenIds.contains(uuid)) ||
          (stream.isNotEmpty && seenStreams.contains(stream)) ||
          (name.isNotEmpty && seenNames.contains(nameKey));
      if (duplicate) continue;
      if (uuid.isNotEmpty) seenIds.add(uuid);
      if (stream.isNotEmpty) seenStreams.add(stream);
      if (name.isNotEmpty) seenNames.add(nameKey);
      result.add(station);
    }
    return result;
  }
  Future<void> _initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_favoritesKey);
      final values = raw == null ? <dynamic>[] : jsonDecode(raw) as List;
      final favorites = <String, Map<String, dynamic>>{};
      for (final value in values) {
        if (value is Map) {
          final station = Map<String, dynamic>.from(value);
          final id = _id(station);
          if (id.isNotEmpty) favorites[id] = station;
        }
      }
      if (!mounted) return;
      setState(() {
        _countryCode = prefs.getString(_countryKey) ?? '';
        _language = prefs.getString(_languageKey) ?? 'system';
        _favorites = favorites;
      });
    } catch (_) {}
    await _loadHealthCache();
    // The station list does not depend on the country-name catalogue.
    // Load both in parallel so a slow translation/API request cannot delay radio.
    await Future.wait<void>([
      _loadCountries(),
      _load(),
    ]);

    // A request made from app Settings is executed when the Radio page opens.
    try {
      final prefs = await SharedPreferences.getInstance();
      final forceScanRequested =
          prefs.getBool('music_one_radio_force_scan_on_open') ?? false;
      if (forceScanRequested) {
        await prefs.setBool('music_one_radio_force_scan_on_open', false);
        if (mounted && _stations.isNotEmpty) {
          await _checkAllStations(force: true);
        }
      }
    } catch (_) {}
  }

  Future<void> _loadCountries() async {
    if (!mounted) return;
    setState(() => _loadingCountries = true);
    try {
      final response = await http.get(
        Uri.https('restcountries.com', '/v3.1/all', {'fields':'cca2,name,translations'}),
        headers: const {'User-Agent':'MUSIC-ONE/1.0','Accept':'application/json'},
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      final byCode = <String, Map<String, dynamic>>{};
      for (final raw in jsonDecode(response.body) as List) {
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final code = _value(item, ['cca2']).toUpperCase();
        final name = item['name'] is Map ? (item['name'] as Map)['common']?.toString() ?? '' : '';
        if (code.length == 2 && name.trim().isNotEmpty) {
          byCode.putIfAbsent(code, () => {'iso_3166_1':code,'name':name.trim(),'translations':item['translations'] is Map ? item['translations'] : <String,dynamic>{}});
        }
      }
      final countries = byCode.values.toList()..sort((a,b) => _countryLabel(a).toLowerCase().compareTo(_countryLabel(b).toLowerCase()));
      if (mounted) setState(() => _countries = countries);
    } catch (_) {
      const hosts = ['de1.api.radio-browser.info','at1.api.radio-browser.info','nl1.api.radio-browser.info'];
      for (final host in hosts) {
        try {
          final response = await http.get(Uri.https(host, '/json/countries', {'order':'name','reverse':'false','hidebroken':'true'}), headers: const {'User-Agent':'MUSIC-ONE/1.0','Accept':'application/json'}).timeout(const Duration(seconds: 8));
          if (response.statusCode != 200) continue;
          final byCode = <String, Map<String,dynamic>>{};
          for (final raw in jsonDecode(response.body) as List) {
            if (raw is! Map) continue;
            final item = Map<String,dynamic>.from(raw);
            final code = _value(item, ['iso_3166_1']).toUpperCase();
            if (code.length == 2 && _value(item, ['name']).isNotEmpty) byCode.putIfAbsent(code, () => item);
          }
          final countries = byCode.values.toList()..sort((a,b) => _countryLabel(a).toLowerCase().compareTo(_countryLabel(b).toLowerCase()));
          if (mounted) setState(() => _countries = countries);
          break;
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _loadingCountries = false);
    }
  }

  static const _healthKey = 'music_one_radio_health_v1';
  static const _healthMaxAge = Duration(days: 30);

  Future<void> _loadHealthCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_healthKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final now = DateTime.now();
      final restored = <String, bool>{};
      for (final entry in decoded.entries) {
        if (entry.value is! Map) continue;
        final record = Map<String, dynamic>.from(entry.value as Map);
        final checkedAt = DateTime.tryParse(record['checkedAt']?.toString() ?? '');
        final reachable = record['reachable'];
        if (checkedAt == null || reachable is! bool ||
            now.difference(checkedAt) > _healthMaxAge) {
          continue;
        }
        final id = entry.key.toString();
        restored[id] = reachable;
        _stationCheckedAt[id] = checkedAt;
      }
      if (mounted) setState(() => _stationHealth.addAll(restored));
    } catch (_) {
      // A damaged health cache must never prevent the radio catalogue from loading.
    }
  }

  Future<void> _saveHealthCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = <String, dynamic>{
        for (final entry in _stationHealth.entries)
          entry.key: {
            'reachable': entry.value,
            'checkedAt': (_stationCheckedAt[entry.key] ?? DateTime.now()).toIso8601String(),
          },
      };
      await prefs.setString(_healthKey, jsonEncode(data));
    } catch (_) {}
  }

  Future<bool> _probeStream(String url) async {
    HttpClient? client;
    try {
      // Stage 1: establish the connection and receive headers quickly.
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 3)
        ..userAgent = 'Mozilla/5.0 (compatible; MUSIC-ONE/1.0)';
      final request = await client.getUrl(Uri.parse(url)).timeout(
        const Duration(seconds: 3),
      );
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(HttpHeaders.acceptHeader, '*/*');
      final response = await request.close()
          .timeout(const Duration(seconds: 3));
      if (response.statusCode < 200 || response.statusCode >= 400 ||
          response.contentLength == 0) {
        return false;
      }
      if (response.headers.contentType?.mimeType.toLowerCase() == 'text/html') {
        return false;
      }
      // Read only the first bytes. Radio streams are endless. Reject HTML
      // error pages that some providers incorrectly return with HTTP 200.
      // Stage 2: verify that the endpoint actually sends stream data.
      final firstBytes = await response.first.timeout(const Duration(seconds: 6));
      final prefix = utf8.decode(firstBytes.take(256).toList(), allowMalformed: true)
          .trimLeft().toLowerCase();
      if (prefix.startsWith('<!doctype html') || prefix.startsWith('<html')) {
        return false;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      client?.close(force: true);
    }
  }

  Future<bool> _checkStation(Map<String, dynamic> station) async {
    final streams = <String>{
      _value(station, ['url_resolved']),
      _value(station, ['url']),
    }.where((url) => url.startsWith('http')).toList();
    for (final stream in streams) {
      if (await _probeStream(stream)) return true;
    }
    return false;
  }

  Future<void> _checkAllStations({bool force = false}) async {
    if (_checkingStations || _stations.isEmpty) return;
    final stations = List<Map<String, dynamic>>.from(_stations);
    final now = DateTime.now();
    final pending = <Map<String, dynamic>>[];
    var cachedReachable = 0;
    var cachedUnreachable = 0;
    for (final station in stations) {
      final id = _id(station);
      final checkedAt = _stationCheckedAt[id];
      final isFresh = !force &&
          checkedAt != null &&
          now.difference(checkedAt) <= _healthMaxAge &&
          _stationHealth.containsKey(id);
      if (!isFresh) {
        pending.add(station);
      } else if (_stationHealth[id] == true) {
        cachedReachable++;
      } else {
        cachedUnreachable++;
      }
    }
    setState(() {
      _checkingStations = true;
      _cancelScanRequested = false;
      _checkedStations = stations.length - pending.length;
      _reachableStations = cachedReachable;
      _unreachableStations = cachedUnreachable;
    });
    var nextIndex = 0;
    Future<void> worker() async {
      while (!_cancelScanRequested) {
        final index = nextIndex++;
        if (index >= pending.length) return;
        final station = pending[index];
        final id = _id(station);
        if (id.isEmpty) {
          if (mounted) setState(() => _checkedStations++);
          continue;
        }
        final reachable = await _checkStation(station);
        if (!mounted) return;
        setState(() {
          _stationHealth[id] = reachable;
          _stationCheckedAt[id] = DateTime.now();
          _checkedStations++;
          if (reachable) {
            _reachableStations++;
          } else {
            _unreachableStations++;
          }
        });
      }
    }

    try {
      // 32 bounded workers keep the scan fast without spawning one task per station.
      await Future.wait(List.generate(32, (_) => worker()));
      await _saveHealthCache();
      if (mounted) {
        final cancelled = _cancelScanRequested;
        final message = cancelled
            ? 'Сканирование остановлено. Найденные результаты сохранены.'
            : pending.isEmpty
                ? 'Все результаты проверки ещё актуальны. Повторное сканирование не требуется.'
                : 'Проверено новых станций: ${pending.length}. Доступно $_reachableStations, '
                    'недоступно $_unreachableStations.';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) {
        setState(() {
          _checkingStations = false;
          _cancelScanRequested = false;
        });
      }
    }
  }

  Future<void> _chooseCountry() async {
    final controller = TextEditingController();
    String query = '';
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final filtered = _countries.where((item) => _countryLabel(item).toLowerCase().contains(query.toLowerCase()) || _value(item, ['iso_3166_1']).toLowerCase().contains(query.toLowerCase())).toList();
          return AlertDialog(
            backgroundColor: const Color(0xFF102A34),
            title: const Text('Выбрать страну'),
            content: SizedBox(width: 420,height: 520,child: Column(children: [
              TextField(controller: controller, autofocus: true, decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded),hintText: 'Поиск страны или кода…'),onChanged: (value) => setDialogState(() => query = value.trim())),
              const SizedBox(height: 10),
              Expanded(child: filtered.isEmpty ? const Center(child: Text('Страны не найдены')) : ListView.builder(itemCount: filtered.length,itemBuilder: (context,index) {
                final item = filtered[index]; final code = _value(item, ['iso_3166_1']);
                return ListTile(dense: true,title: Text(_countryLabel(item)),trailing: Text(code,style: const TextStyle(color: Colors.white38)),onTap: () => Navigator.pop(dialogContext,code));
              })),
            ])),
          );
        },
      ),
    );
    controller.dispose();
    if (selected != null) await _selectCountry(selected);
  }

  Future<List<Map<String, dynamic>>> _fetchStations({
    required String query,
    required String section,
    required String countryCode,
  }) async {
    const hosts = ['de1.api.radio-browser.info', 'at1.api.radio-browser.info', 'nl1.api.radio-browser.info'];
    Object? lastError;
    for (final host in hosts) {
      try {
        // Request the catalogue in 1000-record pages and continue until the
        // selected country's results are exhausted instead of stopping at 80.
        final pageSize = section == 'country' ? 1000 : 100;
        final collected = <Map<String, dynamic>>[];
        var offset = 0;
        while (true) {
          final response = await http.get(
            Uri.https(host, '/json/stations/search', {
              'limit': '$pageSize',
              'offset': '$offset',
              'order': 'clickcount',
              'reverse': 'true',
              'hidebroken': 'true',
              'lastcheckok': '1',
              if (query.isNotEmpty) 'name': query,
              if (section == 'country' && countryCode.isNotEmpty) 'countrycode': countryCode,
            }),
            headers: const {'User-Agent': 'MUSIC-ONE/1.0', 'Accept': 'application/json'},
          ).timeout(const Duration(seconds: 12));
          if (response.statusCode != 200) {
            throw HttpException('Radio Browser вернул код ${response.statusCode}.');
          }
          final rawPage = jsonDecode(response.body) as List;
          final page = rawPage
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .where((item) =>
                  _value(item, ['name']).isNotEmpty &&
                  _value(item, ['url_resolved', 'url']).startsWith('http') &&
                  _value(item, ['lastcheckok'], '1') == '1')
              .toList();
          collected.addAll(page);
          if (section != 'country' || rawPage.length < pageSize) break;
          offset += rawPage.length;
        }
        return _removeDuplicates(collected);
      } catch (error) {
        lastError = error;
      }
    }
    throw Exception('Не удалось связаться с каталогом радио: $lastError');
  }

  Future<void> _load({bool refresh = false}) async {
    if (!mounted) return;
    final request = ++_request;
    final section = _section;
    final country = _countryCode;
    final query = _search.text.trim();
    if (section == 'favorites') {
      final favoriteItems = _favorites.values.where((station) {
        final searchable = '${_value(station, ['name'])} ${_value(station, ['country'])} ${_value(station, ['countrycode'])}'.toLowerCase();
        return searchable.contains(query.toLowerCase());
      }).toList();
      setState(() {
        _stations = favoriteItems;
        _loading = false;
        _error = null;
      });
      return;
    }
    if (section == 'country' && country.isEmpty) {
      setState(() {
        _stations = [];
        _loading = false;
        _error = null;
      });
      return;
    }
    final key = 'radio:$section:$country:${query.toLowerCase()}';
    final cached = _cache[key];
    setState(() {
      _loading = cached == null || refresh;
      _error = null;
      if (cached != null) _stations = cached;
    });
    try {
      final stations = await _fetchStations(query: query, section: section, countryCode: country);
      if (!mounted || request != _request) return;
      _cache[key] = stations;
      setState(() {
        _stations = stations;
        _error = null;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = cached == null
            ? error.toString().replaceFirst('Exception: ', '')
            : 'Не удалось обновить каталог. Показаны ранее загруженные станции.';
        if (cached == null) _stations = [];
      });
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _selectSection(String section) async {
    if (_section == section) return;
    setState(() => _section = section);
    await _load();
  }

  Future<void> _selectCountry(String? code) async {
    if (code == null || code == _countryCode) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_countryKey, code);
    if (!mounted) return;
    setState(() {
      _countryCode = code;
      _section = 'country';
    });
    await _load(refresh: true);
  }

  Future<void> _toggleFavorite(Map<String, dynamic> station) async {
    final id = _id(station);
    if (id.isEmpty) return;
    final updated = Map<String, Map<String, dynamic>>.from(_favorites);
    final added = !updated.containsKey(id);
    if (added) {
      updated[id] = station;
    } else {
      updated.remove(id);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_favoritesKey, jsonEncode(updated.values.toList()));
    if (!mounted) return;
    setState(() {
      _favorites = updated;
      if (_section == 'favorites') _stations = updated.values.toList();
    });
  }

  Future<void> _playStation(Map<String, dynamic> station) async {
    final streams = <String>{
      _value(station, ['url_resolved']),
      _value(station, ['url']),
    }.where((url) => url.startsWith('http')).toList();
    if (streams.isEmpty || widget.onPlay == null || _playing) return;
    setState(() => _playing = true);
    Object? lastError;
    final stationId = _id(station);
    try {
      for (final stream in streams) {
        if (!await _probeStream(stream)) continue;
        try {
          await widget.onPlay!(MusicTrack(
            id: 'radio:$stationId',
            title: _value(station, ['name'], 'Радиостанция'),
            artist: _value(station, ['country'], 'Интернет-радио'),
            album: 'Радио',
            image: _value(station, ['favicon']),
            audio: stream,
            license: '',
            shareUrl: _value(station, ['homepage']),
            duration: 0,
          ));
          _stationHealth[stationId] = true;
          await _saveHealthCache();
          return;
        } catch (error) {
          lastError = error;
        }
      }
      _stationHealth[stationId] = false;
      await _saveHealthCache();
      throw lastError ?? Exception('Поток не отвечает или недоступен из этой сети.');
    } catch (error) {
      if (mounted) {
        final message = error.toString();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(message.contains('80072EE2') || message.contains('Failed to set source')
              ? 'Поток не отвечает или недоступен из твоей сети. Попробуй другую станцию.'
              : 'Не удалось начать воспроизведение. Попробуй ещё раз.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  Widget _fallbackCover() => Container(
    color: const Color(0xFF20242C),
    alignment: Alignment.center,
    child: Icon(Icons.radio_rounded, color: widget.accent, size: 24),
  );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final country = _countries.firstWhere((item) => _value(item, ['iso_3166_1']) == _countryCode, orElse: () => <String, dynamic>{});
    final countryName = _countryLabel(country);
    final sortedStations = List<Map<String, dynamic>>.from(_stations)
      ..sort((a, b) {
        int rank(Map<String, dynamic> station) {
          final health = _stationHealth[_id(station)];
          if (health == true) return 0;
          if (health == null) return 1;
          return 2;
        }
        final popularityA = int.tryParse(a['clickcount']?.toString() ?? '') ?? 0;
        final popularityB = int.tryParse(b['clickcount']?.toString() ?? '') ?? 0;
        final byPopularity = popularityB.compareTo(popularityA);
        return byPopularity != 0 ? byPopularity : rank(a).compareTo(rank(b));
      });

    Widget stationTile(Map<String, dynamic> station) {
      final id = _id(station);
      final name = _value(station, ['name'], 'Радиостанция');
      final countryCode = _value(station, ['countrycode']).toUpperCase();
      final countryEntry = _countries.where((item) => _value(item, ['iso_3166_1']).toUpperCase() == countryCode).firstOrNull;
      final stationCountry = countryEntry == null ? _value(station, ['country'], 'Страна не указана') : _countryLabel(countryEntry);
      final image = _value(station, ['favicon']);
      final favorite = _favorites.containsKey(id);
      final health = _stationHealth[id];
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(color: const Color(0xFF171A20), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF292D35))),
        child: InkWell(
          onTap: _loading || _playing ? null : () => _playStation(station),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(width: 48, height: 48,
                child: image.isEmpty ? _fallbackCover() : Image.network(image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _fallbackCover()))),
              const SizedBox(width: 13),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                Text('$stationCountry  /  \${_value(station, ['codec'], 'LIVE AUDIO')}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, color: Color(0xFF858B95))),
                const SizedBox(height: 5),
                Text(health == true ? 'В ЭФИРЕ' : health == false ? 'НЕТ ОТВЕТА' : 'СТАТУС НЕ ПРОВЕРЕН',
                  style: TextStyle(fontSize: 7, letterSpacing: 1.1, fontWeight: FontWeight.w900,
                    color: health == true ? const Color(0xFFD7FF45) : health == false ? Colors.orangeAccent : const Color(0xFF686F7A))),
              ])),
              IconButton(tooltip: favorite ? 'Убрать из избранного' : 'В избранное', onPressed: () => _toggleFavorite(station),
                icon: Icon(favorite ? Icons.star_rounded : Icons.star_border_rounded, color: favorite ? const Color(0xFFD7FF45) : const Color(0xFF858B95))),
              IconButton(tooltip: 'Слушать эфир', onPressed: _loading || _playing ? null : () => _playStation(station),
                icon: const Icon(Icons.play_circle_fill_rounded, color: Color(0xFFD7FF45), size: 27)),
            ]),
          ),
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(wide ? 36 : 18, 25, wide ? 36 : 18, 40),
      children: [
        const Text('LIVE / WORLDWIDE', style: TextStyle(color: Color(0xFFD7FF45), fontSize: 8, letterSpacing: 2, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        const Text('Радио без\nгеографии.', style: TextStyle(fontSize: 36, height: 1, letterSpacing: -1.5, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        const Text('Тысячи эфиров. Один выбор — нажать play.', style: TextStyle(color: Color(0xFF858B95), fontSize: 11)),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(color: const Color(0xFF171A20), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF343943))),
          child: Row(children: [
            const Icon(Icons.public_rounded, color: Color(0xFFD7FF45), size: 20),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('ЛОКАЦИЯ ЭФИРА', style: TextStyle(color: Color(0xFF858B95), fontSize: 7, letterSpacing: 1.5, fontWeight: FontWeight.w900)),
              const SizedBox(height: 3),
              Text(countryName.isEmpty ? 'Весь мир' : countryName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
            ])),
            TextButton(onPressed: _loadingCountries ? null : _chooseCountry, child: const Text('ИЗМЕНИТЬ')),
          ]),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 7, runSpacing: 7, children: _sections.entries.map((entry) {
          final selected = _section == entry.key;
          return InkWell(onTap: () => _selectSection(entry.key), borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              decoration: BoxDecoration(color: selected ? const Color(0xFFD7FF45) : const Color(0xFF171A20),
                borderRadius: BorderRadius.circular(6), border: Border.all(color: selected ? const Color(0xFFD7FF45) : const Color(0xFF343943))),
              child: Text(entry.value, style: TextStyle(color: selected ? const Color(0xFF11130B) : const Color(0xFFB9BDC5), fontSize: 10, fontWeight: FontWeight.w900)),
            ),
          );
        }).toList()),
        const SizedBox(height: 14),
        TextField(controller: _search, textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _load(refresh: true),
          decoration: InputDecoration(
            hintText: 'Название станции или город',
            prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFFD7FF45)),
            suffixIcon: _search.text.isEmpty ? null : IconButton(onPressed: () { _search.clear(); _load(refresh: true); }, icon: const Icon(Icons.close_rounded)),
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text(
            _section == 'favorites' ? 'ИЗБРАННЫЕ ЭФИРЫ'
              : _section == 'country' ? 'СТАНЦИИ / \${countryName.toUpperCase()}'
              : _section == 'world' ? 'ПО ВСЕМУ МИРУ'
              : _search.text.trim().isEmpty ? 'ПОПУЛЯРНЫЕ СЕЙЧАС' : 'РЕЗУЛЬТАТЫ ПОИСКА',
            style: const TextStyle(color: Color(0xFF858B95), fontSize: 8, letterSpacing: 1.5, fontWeight: FontWeight.w900),
          )),
          if (_loading) const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)),
          IconButton(tooltip: 'Обновить', onPressed: _loading || _checkingStations ? null : () => _load(refresh: true), icon: const Icon(Icons.refresh_rounded, size: 18)),
          TextButton(
            onPressed: _loading || _stations.isEmpty ? null : _checkingStations ? () => setState(() => _cancelScanRequested = true) : _checkAllStations,
            child: Text(_checkingStations ? 'СТОП' : 'ПРОВЕРИТЬ', style: const TextStyle(fontSize: 8, letterSpacing: 1)),
          ),
        ]),
        if (_checkingStations) ...[
          const SizedBox(height: 5),
          LinearProgressIndicator(value: _stations.isEmpty ? null : _checkedStations / _stations.length, color: const Color(0xFFD7FF45), backgroundColor: const Color(0xFF343943)),
          const SizedBox(height: 6),
          Text('Проверено $_checkedStations / \${_stations.length}   ·   доступно $_reachableStations   ·   нет ответа $_unreachableStations',
            style: const TextStyle(color: Color(0xFF858B95), fontSize: 9)),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
        if (!_loading && _error == null && sortedStations.isEmpty && !(_section == 'country' && _countryCode.isEmpty))
          const Padding(padding: EdgeInsets.symmetric(vertical: 28), child: Text('Ничего не найдено. Попробуй другой запрос.', style: TextStyle(color: Color(0xFF858B95), fontSize: 11))),
        ...sortedStations.map(stationTile),
        const SizedBox(height: 12),
        const Text('Доступность эфира зависит от вещателя, региона и сети.', style: TextStyle(color: Color(0xFF686F7A), fontSize: 9)),
      ],
    );
  }
}
