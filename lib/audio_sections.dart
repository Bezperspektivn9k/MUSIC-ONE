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
    final country = _countries.firstWhere(
      (item) => _value(item, ['iso_3166_1']) == _countryCode,
      orElse: () => <String, dynamic>{},
    );
    final countryName = _countryLabel(country);
    final sortedStations = List<Map<String, dynamic>>.from(_stations)
      ..sort((a, b) {
        int rank(Map<String, dynamic> station) {
          final health = _stationHealth[_id(station)];
          if (health == true) return 0; // доступные — наверху
          if (health == null) return 1; // ещё не проверенные — следом
          return 2; // недоступные — внизу
        }

        int popularity(Map<String, dynamic> station) {
          final value = station['clickcount'];
          if (value is num) return value.toInt();
          return int.tryParse(value?.toString() ?? '') ?? 0;
        }

        // Popularity is the primary order; health only breaks popularity ties.
        final popularityOrder = popularity(b).compareTo(popularity(a));
        if (popularityOrder != 0) return popularityOrder;
        return rank(a).compareTo(rank(b));
      });
    return ListView(
      padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 26, wide ? 34 : 18, 38),
      children: [
        Container(
          padding: EdgeInsets.all(wide ? 26 : 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [widget.accent.withValues(alpha: .19), const Color(0xFF14161B), const Color(0xFF090A0D)],
            ),
            border: Border.all(color: widget.accent.withValues(alpha: .17)),
          ),
          child: Row(children: [
            Container(
              width: wide ? 66 : 54, height: wide ? 66 : 54,
              decoration: BoxDecoration(color: widget.accent.withValues(alpha: .14), borderRadius: BorderRadius.circular(18)),
              child: Icon(Icons.radio_rounded, color: widget.accent, size: wide ? 31 : 26),
            ),
            const SizedBox(width: 17),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Радио', style: TextStyle(fontSize: wide ? 29 : 24, fontWeight: FontWeight.w900, letterSpacing: -.7)),
              const SizedBox(height: 5),
              Text('РАДИОСТАНЦИИ СО ВСЕГО МИРА', style: TextStyle(color: widget.accent, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.35)),
            ])),
          ]),
        ),
        const SizedBox(height: 18),
        const Text('Подбирай станции по стране, открывай мировой каталог и сохраняй любимые эфиры.',
          style: TextStyle(color: Color(0xFF9AB7BE), fontSize: 12, height: 1.5)),
        const SizedBox(height: 16),
        InkWell(
          onTap: _loadingCountries ? null : _chooseCountry,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            decoration: BoxDecoration(color: const Color(0xFF171A20),borderRadius: BorderRadius.circular(14),border: Border.all(color: Colors.white.withValues(alpha: .07))),
            child: Row(children: [
              Icon(Icons.public_rounded,color: widget.accent,size: 19),
              const SizedBox(width: 10),
              Expanded(child: Text(countryName.isEmpty ? 'Выбрать страну' : countryName,style: const TextStyle(fontWeight: FontWeight.w700))),
              if (_loadingCountries) SizedBox(width: 16,height: 16,child: CircularProgressIndicator(strokeWidth: 2,color: widget.accent)) else const Icon(Icons.search_rounded,color: Colors.white54),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: _sections.entries.map((entry) {
          final selected = _section == entry.key;
          return ChoiceChip(
            label: Text(entry.value), selected: selected,
            onSelected: (_) => _selectSection(entry.key),
            selectedColor: widget.accent.withValues(alpha: .18),
            backgroundColor: const Color(0xFF171A20),
            side: BorderSide(color: selected ? widget.accent.withValues(alpha: .55) : Colors.white.withValues(alpha: .07)),
            labelStyle: TextStyle(color: selected ? widget.accent : Colors.white70, fontSize: 11, fontWeight: FontWeight.w700),
            showCheckmark: false,
          );
        }).toList()),
        if (_section == 'country' && _countryCode.isEmpty)
          Container(
            margin: const EdgeInsets.only(top: 14), padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: const Color(0xFF171A20), borderRadius: BorderRadius.circular(14)),
            child: const Text('Выбери страну выше. MUSIC ONE покажет станции, которые указали эту страну в каталоге.',
              style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.5)),
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Material(
                color: const Color(0xFF171A20),
                borderRadius: BorderRadius.circular(14),
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _load(refresh: true),
                  decoration: InputDecoration(
                    hintText: 'Поиск по названию радиостанции…',
                    prefixIcon: Icon(Icons.search_rounded, color: widget.accent),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Очистить поиск',
                            onPressed: () {
                              _search.clear();
                              _load(refresh: true);
                            },
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 9),
            FilledButton.icon(
              onPressed: _loading ? null : () => _load(refresh: true),
              icon: const Icon(Icons.search_rounded, size: 17),
              label: const Text('Найти'),
              style: FilledButton.styleFrom(
                backgroundColor: widget.accent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 17),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: Text(
            _section == 'favorites' ? 'ИЗБРАННЫЕ СТАНЦИИ'
              : _section == 'country' ? (countryName.isEmpty ? 'РАДИО ПО СТРАНЕ' : 'РАДИО · ${countryName.toUpperCase()}')
              : _section == 'world' ? 'РАДИО СО ВСЕГО МИРА'
              : _search.text.trim().isEmpty ? 'ПОПУЛЯРНЫЕ СТАНЦИИ' : 'РЕЗУЛЬТАТЫ ПОИСКА',
            style: const TextStyle(color: Color(0xFF8BA6AD), fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.2),
          )),
          if (_loading) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: widget.accent)),
          OutlinedButton.icon(
            onPressed: _loading || _stations.isEmpty
                ? null
                : _checkingStations
                    ? () => setState(() => _cancelScanRequested = true)
                    : _checkAllStations,
            icon: _checkingStations
                ? const Icon(Icons.stop_circle_outlined, size: 16)
                : const Icon(Icons.wifi_tethering_rounded, size: 16),
            label: Text(_checkingStations ? 'Отменить' : 'Проверить'),
          ),

          IconButton(tooltip: 'Обновить каталог', onPressed: _loading || _checkingStations ? null : () => _load(refresh: true), icon: const Icon(Icons.refresh_rounded, size: 18)),
        ]),
        if (_checkingStations) ...[
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: _stations.isEmpty ? null : _checkedStations / _stations.length,
            color: widget.accent,
            backgroundColor: Colors.white12,
          ),
          const SizedBox(height: 6),
          Text(
            'Проверено $_checkedStations из ${_stations.length} · '
            'доступно $_reachableStations · недоступно $_unreachableStations',
            style: const TextStyle(color: Colors.white54, fontSize: 10),
          ),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
        if (!_loading && _error == null && _stations.isEmpty && !(_section == 'country' && _countryCode.isEmpty))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(_section == 'favorites'
              ? 'Здесь пока пусто. Добавляй станции в избранное с помощью звезды.'
              : 'Пока ничего не найдено. Попробуй другой запрос.',
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        ...sortedStations.map((station) {
          final name = _value(station, ['name'], 'Радиостанция');
          final countryCode = _value(station, ['countrycode']).toUpperCase();
          final countryEntry = _countries.where((item) => _value(item, ['iso_3166_1']).toUpperCase() == countryCode).firstOrNull;
          final countryName = countryEntry == null ? _value(station, ['country'], 'Страна не указана') : _countryLabel(countryEntry);
          final subtitle = '$countryName · ${_value(station, ['codec'], 'Аудио')}';
          final image = _value(station, ['favicon']);
          final favorite = _favorites.containsKey(_id(station));
          final health = _stationHealth[_id(station)];
          final healthLabel = health == null
              ? 'Ещё не проверено'
              : health ? 'Работает из этой сети' : 'Не удалось подключиться';
          final statusText = health == null
              ? 'ЕЩЁ НЕ ПРОВЕРЕНА'
              : health ? 'РАБОТАЕТ' : 'НЕ ОТВЕЧАЕТ';
          return Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Material(
              color: const Color(0xFF171A20), borderRadius: BorderRadius.circular(15),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox(width: 54, height: 54,
                    child: image.isNotEmpty
                      ? Image.network(image, fit: BoxFit.cover, cacheWidth: 162, cacheHeight: 162, errorBuilder: (_, _, _) => _fallbackCover())
                      : _fallbackCover()),
                ),
                title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('$subtitle · $statusText', maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: health == true
                        ? const Color(0xFFD7FF45)
                        : health == false ? Colors.orangeAccent : Colors.white54)),
                ),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Tooltip(
                    message: healthLabel,
                    child: Icon(
                      health == null ? Icons.help_outline_rounded
                          : health ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                      color: health == null ? Colors.white30
                          : health ? const Color(0xFFD7FF45) : Colors.orangeAccent,
                      size: 17,
                    ),
                  ),
                  IconButton(
                    tooltip: favorite ? 'Убрать из избранного' : 'В избранное',
                    onPressed: () => _toggleFavorite(station),
                    icon: Icon(favorite ? Icons.star_rounded : Icons.star_border_rounded, color: favorite ? widget.accent : Colors.white54, size: 21),
                  ),
                  IconButton(
                    tooltip: 'Воспроизвести',
                    onPressed: _loading || _playing ? null : () => _playStation(station),
                    icon: Icon(Icons.play_circle_fill_rounded, color: widget.accent, size: 25),
                  ),
                ]),
                onTap: _loading || _playing ? null : () => _playStation(station),
              ),
            ),
          );
        }),
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text('Страна станции указана вещателем в каталоге. Реальная доступность также зависит от региона, сети и самого радиосервера.',
            style: TextStyle(color: Colors.white38, fontSize: 10, height: 1.4)),
        ),
      ],
    );
  }
}
