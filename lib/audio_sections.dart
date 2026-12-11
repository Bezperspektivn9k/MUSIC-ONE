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

  final _search = TextEditingController();
  List<Map<String, dynamic>> _stations = [];
  List<Map<String, dynamic>> _countries = [];
  Map<String, Map<String, dynamic>> _favorites = {};
  String _countryCode = '';
  String _section = 'popular';
  int _request = 0;
  bool _loading = false;
  bool _loadingCountries = false;
  bool _playing = false;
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


  static const Map<String, String> _countryNamesRu = {
    'GB': 'Великобритания', 'US': 'США', 'RU': 'Россия', 'UA': 'Украина',
    'BY': 'Беларусь', 'KZ': 'Казахстан', 'DE': 'Германия', 'FR': 'Франция',
    'IT': 'Италия', 'ES': 'Испания', 'PT': 'Португалия', 'PL': 'Польша',
    'NL': 'Нидерланды', 'BE': 'Бельгия', 'CH': 'Швейцария', 'AT': 'Австрия',
    'SE': 'Швеция', 'NO': 'Норвегия', 'DK': 'Дания', 'FI': 'Финляндия',
    'IE': 'Ирландия', 'GR': 'Греция', 'TR': 'Турция', 'CN': 'Китай',
    'JP': 'Япония', 'KR': 'Южная Корея', 'IN': 'Индия', 'BR': 'Бразилия',
    'MX': 'Мексика', 'CA': 'Канада', 'AU': 'Австралия', 'NZ': 'Новая Зеландия',
    'AR': 'Аргентина', 'CL': 'Чили', 'CO': 'Колумбия', 'ZA': 'ЮАР',
    'AE': 'ОАЭ', 'IL': 'Израиль', 'EG': 'Египет', 'GE': 'Грузия',
    'AM': 'Армения', 'AZ': 'Азербайджан', 'UZ': 'Узбекистан',
    'KG': 'Кыргызстан', 'MD': 'Молдова', 'CZ': 'Чехия', 'SK': 'Словакия',
    'RO': 'Румыния', 'BG': 'Болгария', 'HR': 'Хорватия', 'RS': 'Сербия',
    'IS': 'Исландия', 'TH': 'Таиланд', 'ID': 'Индонезия',
    'MY': 'Малайзия', 'PH': 'Филиппины', 'SG': 'Сингапур',
  };

  String _countryLabel(Map<String, dynamic> item) {
    final code = _value(item, ['iso_3166_1']).toUpperCase();
    return _countryNamesRu[code] ?? _value(item, ['name']);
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
        _favorites = favorites;
      });
    } catch (_) {}
    await _loadCountries();
    await _load();
  }

  Future<void> _loadCountries() async {
    if (!mounted) return;
    setState(() => _loadingCountries = true);
    const hosts = ['de1.api.radio-browser.info', 'at1.api.radio-browser.info', 'nl1.api.radio-browser.info'];
    try {
      for (final host in hosts) {
        try {
          final response = await http.get(
            Uri.https(host, '/json/countries', {
              'order': 'stationcount', 'reverse': 'true', 'hidebroken': 'true',
            }),
            headers: const {'User-Agent': 'MUSIC-ONE/1.0', 'Accept': 'application/json'},
          ).timeout(const Duration(seconds: 8));
          if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
          final countries = (jsonDecode(response.body) as List)
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .where((item) => _value(item, ['iso_3166_1']).length == 2 && _value(item, ['name']).isNotEmpty)
              .toList()
            ..sort((a, b) => _value(a, ['name']).toLowerCase().compareTo(_value(b, ['name']).toLowerCase()));
          if (!mounted) return;
          setState(() => _countries = countries);
          return;
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _loadingCountries = false);
    }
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
        final response = await http.get(
          Uri.https(host, '/json/stations/search', {
            'limit': '80',
            'order': section == 'world' ? 'name' : 'clickcount',
            'reverse': section == 'world' ? 'false' : 'true',
            'hidebroken': 'true',
            'lastcheckok': '1',
            'hls': 'false',
            if (query.isNotEmpty) 'name': query,
            if (section == 'country' && countryCode.isNotEmpty) 'countrycode': countryCode,
          }),
          headers: const {'User-Agent': 'MUSIC-ONE/1.0', 'Accept': 'application/json'},
        ).timeout(const Duration(seconds: 9));
        if (response.statusCode != 200) throw HttpException('Radio Browser вернул код ${response.statusCode}.');
        final stations = (jsonDecode(response.body) as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) =>
                _value(item, ['name']).isNotEmpty &&
                _value(item, ['url_resolved', 'url']).startsWith('http') &&
                _value(item, ['lastcheckok'], '1') == '1' &&
                _value(item, ['hls'], '0') != '1' &&
                const {'MP3', 'AAC', 'AAC+'}.contains(_value(item, ['codec']).toUpperCase()))
            .toList();
        return _removeDuplicates(stations);
      } catch (error) {
        lastError = error;
      }
    }
    throw Exception('Не удалось связаться с каталогом радио: ${lastError}');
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
    final stream = _value(station, ['url_resolved', 'url']);
    if (stream.isEmpty || widget.onPlay == null || _playing) return;
    setState(() => _playing = true);
    try {
      await widget.onPlay!(MusicTrack(
        id: 'radio:${_id(station)}',
        title: _value(station, ['name'], 'Радиостанция'),
        artist: _value(station, ['country'], 'Интернет-радио'),
        album: 'Радио',
        image: _value(station, ['favicon']),
        audio: stream,
        license: '',
        shareUrl: _value(station, ['homepage']),
        duration: 0,
      ));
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
    color: const Color(0xFF252B25),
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
    return ListView(
      padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 26, wide ? 34 : 18, 38),
      children: [
        Container(
          padding: EdgeInsets.all(wide ? 26 : 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [widget.accent.withValues(alpha: .19), const Color(0xFF171B17), const Color(0xFF111411)],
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
          style: TextStyle(color: Color(0xFFAAA99F), fontSize: 12, height: 1.5)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          decoration: BoxDecoration(color: const Color(0xFF171A17), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white.withValues(alpha: .07))),
          child: Row(children: [
            Icon(Icons.public_rounded, color: widget.accent, size: 19),
            const SizedBox(width: 10),
            Expanded(child: DropdownButtonHideUnderline(child: DropdownButton<String>(
              value: _countries.any((item) => _value(item, ['iso_3166_1']) == _countryCode) ? _countryCode : null,
              isExpanded: true,
              dropdownColor: const Color(0xFF20231F),
              hint: const Text('Выбери свою страну'),
              items: _countries.map((item) {
                final code = _value(item, ['iso_3166_1']);
                return DropdownMenuItem<String>(value: code, child: Text(_countryLabel(item), maxLines: 1, overflow: TextOverflow.ellipsis));
              }).toList(),
              onChanged: _loadingCountries ? null : _selectCountry,
            ))),
            if (_loadingCountries) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: widget.accent)),
          ]),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: _sections.entries.map((entry) {
          final selected = _section == entry.key;
          return ChoiceChip(
            label: Text(entry.value), selected: selected,
            onSelected: (_) => _selectSection(entry.key),
            selectedColor: widget.accent.withValues(alpha: .18),
            backgroundColor: const Color(0xFF171A17),
            side: BorderSide(color: selected ? widget.accent.withValues(alpha: .55) : Colors.white.withValues(alpha: .07)),
            labelStyle: TextStyle(color: selected ? widget.accent : Colors.white70, fontSize: 11, fontWeight: FontWeight.w700),
            showCheckmark: false,
          );
        }).toList()),
        if (_section == 'country' && _countryCode.isEmpty)
          Container(
            margin: const EdgeInsets.only(top: 14), padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: const Color(0xFF171A17), borderRadius: BorderRadius.circular(14)),
            child: const Text('Выбери страну выше. MUSIC ONE покажет станции, которые указали эту страну в каталоге.',
              style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.5)),
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Material(
                color: const Color(0xFF171A17),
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
            style: const TextStyle(color: Color(0xFF89847A), fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.2),
          )),
          if (_loading) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: widget.accent)),
          IconButton(tooltip: 'Обновить каталог', onPressed: _loading ? null : () => _load(refresh: true), icon: const Icon(Icons.refresh_rounded, size: 18)),
        ]),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
        if (!_loading && _error == null && _stations.isEmpty && !(_section == 'country' && _countryCode.isEmpty))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(_section == 'favorites'
              ? 'Здесь пока пусто. Добавляй станции в избранное с помощью звезды.'
              : 'Пока ничего не найдено. Попробуй другой запрос.',
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        ..._stations.map((station) {
          final name = _value(station, ['name'], 'Радиостанция');
          final countryCode = _value(station, ['countrycode']).toUpperCase();
          final countryName = _countryNamesRu[countryCode] ?? _value(station, ['country'], 'Страна не указана');
          final subtitle = '$countryName · ${_value(station, ['codec'], 'Аудио')}';
          final image = _value(station, ['favicon']);
          final favorite = _favorites.containsKey(_id(station));
          return Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Material(
              color: const Color(0xFF171A17), borderRadius: BorderRadius.circular(15),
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
                subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Colors.white54))),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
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
), '');
      final name = _value(station, ['name']).toLowerCase().replaceAll(RegExp(r'[^a-z0-9а-яё]+'), '');
      final country = _value(station, ['countrycode', 'country']).toLowerCase();
      final key = uuid.isNotEmpty
          ? 'id:$uuid'
          : stream.isNotEmpty
              ? 'url:$stream'
              : 'name:$name:$country';
      if (seen.add(key)) result.add(station);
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
        _favorites = favorites;
      });
    } catch (_) {}
    await _loadCountries();
    await _load();
  }

  Future<void> _loadCountries() async {
    if (!mounted) return;
    setState(() => _loadingCountries = true);
    const hosts = ['de1.api.radio-browser.info', 'at1.api.radio-browser.info', 'nl1.api.radio-browser.info'];
    try {
      for (final host in hosts) {
        try {
          final response = await http.get(
            Uri.https(host, '/json/countries', {
              'order': 'stationcount', 'reverse': 'true', 'hidebroken': 'true',
            }),
            headers: const {'User-Agent': 'MUSIC-ONE/1.0', 'Accept': 'application/json'},
          ).timeout(const Duration(seconds: 8));
          if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
          final countries = (jsonDecode(response.body) as List)
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .where((item) => _value(item, ['iso_3166_1']).length == 2 && _value(item, ['name']).isNotEmpty)
              .toList()
            ..sort((a, b) => _value(a, ['name']).toLowerCase().compareTo(_value(b, ['name']).toLowerCase()));
          if (!mounted) return;
          setState(() => _countries = countries);
          return;
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _loadingCountries = false);
    }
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
        final response = await http.get(
          Uri.https(host, '/json/stations/search', {
            'limit': '80',
            'order': section == 'world' ? 'name' : 'clickcount',
            'reverse': section == 'world' ? 'false' : 'true',
            'hidebroken': 'true',
            'lastcheckok': '1',
            'hls': 'false',
            if (query.isNotEmpty) 'name': query,
            if (section == 'country' && countryCode.isNotEmpty) 'countrycode': countryCode,
          }),
          headers: const {'User-Agent': 'MUSIC-ONE/1.0', 'Accept': 'application/json'},
        ).timeout(const Duration(seconds: 9));
        if (response.statusCode != 200) throw HttpException('Radio Browser вернул код ${response.statusCode}.');
        return (jsonDecode(response.body) as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) =>
                _value(item, ['name']).isNotEmpty &&
                _value(item, ['url_resolved', 'url']).startsWith('http') &&
                _value(item, ['lastcheckok'], '1') == '1' &&
                _value(item, ['hls'], '0') != '1' &&
                const {'MP3', 'AAC', 'AAC+'}.contains(_value(item, ['codec']).toUpperCase()))
            .toList();
      } catch (error) {
        lastError = error;
      }
    }
    throw Exception('Не удалось связаться с каталогом радио: ${lastError}');
  }

  Future<void> _load({bool refresh = false}) async {
    if (!mounted) return;
    final request = ++_request;
    final section = _section;
    final country = _countryCode;
    final query = _search.text.trim();
    if (section == 'favorites') {
      setState(() {
        _stations = _favorites.values.toList();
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
    final stream = _value(station, ['url_resolved', 'url']);
    if (stream.isEmpty || widget.onPlay == null || _playing) return;
    setState(() => _playing = true);
    try {
      await widget.onPlay!(MusicTrack(
        id: 'radio:${_id(station)}',
        title: _value(station, ['name'], 'Радиостанция'),
        artist: _value(station, ['country'], 'Интернет-радио'),
        album: 'Радио',
        image: _value(station, ['favicon']),
        audio: stream,
        license: '',
        shareUrl: _value(station, ['homepage']),
        duration: 0,
      ));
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
    color: const Color(0xFF252B25),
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
    final countryName = _value(country, ['name']);
    return ListView(
      padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 26, wide ? 34 : 18, 38),
      children: [
        Container(
          padding: EdgeInsets.all(wide ? 26 : 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [widget.accent.withValues(alpha: .19), const Color(0xFF171B17), const Color(0xFF111411)],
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
          style: TextStyle(color: Color(0xFFAAA99F), fontSize: 12, height: 1.5)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          decoration: BoxDecoration(color: const Color(0xFF171A17), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white.withValues(alpha: .07))),
          child: Row(children: [
            Icon(Icons.public_rounded, color: widget.accent, size: 19),
            const SizedBox(width: 10),
            Expanded(child: DropdownButtonHideUnderline(child: DropdownButton<String>(
              value: _countries.any((item) => _value(item, ['iso_3166_1']) == _countryCode) ? _countryCode : null,
              isExpanded: true,
              dropdownColor: const Color(0xFF20231F),
              hint: const Text('Выбери свою страну'),
              items: _countries.map((item) {
                final code = _value(item, ['iso_3166_1']);
                return DropdownMenuItem<String>(value: code, child: Text(_value(item, ['name']), maxLines: 1, overflow: TextOverflow.ellipsis));
              }).toList(),
              onChanged: _loadingCountries ? null : _selectCountry,
            ))),
            if (_loadingCountries) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: widget.accent)),
          ]),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: _sections.entries.map((entry) {
          final selected = _section == entry.key;
          return ChoiceChip(
            label: Text(entry.value), selected: selected,
            onSelected: (_) => _selectSection(entry.key),
            selectedColor: widget.accent.withValues(alpha: .18),
            backgroundColor: const Color(0xFF171A17),
            side: BorderSide(color: selected ? widget.accent.withValues(alpha: .55) : Colors.white.withValues(alpha: .07)),
            labelStyle: TextStyle(color: selected ? widget.accent : Colors.white70, fontSize: 11, fontWeight: FontWeight.w700),
            showCheckmark: false,
          );
        }).toList()),
        if (_section == 'country' && _countryCode.isEmpty)
          Container(
            margin: const EdgeInsets.only(top: 14), padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: const Color(0xFF171A17), borderRadius: BorderRadius.circular(14)),
            child: const Text('Выбери страну выше. MUSIC ONE покажет станции, которые указали эту страну в каталоге.',
              style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.5)),
          ),
        const SizedBox(height: 14),
        Material(
          color: const Color(0xFF171A17), borderRadius: BorderRadius.circular(14),
          child: TextField(
            controller: _search, textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(refresh: true),
            decoration: InputDecoration(
              hintText: 'Найти радиостанцию…',
              prefixIcon: Icon(Icons.search_rounded, color: widget.accent),
              suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: () => _load(refresh: true)),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: Text(
            _section == 'favorites' ? 'ИЗБРАННЫЕ СТАНЦИИ'
              : _section == 'country' ? (countryName.isEmpty ? 'РАДИО ПО СТРАНЕ' : 'РАДИО · ${countryName.toUpperCase()}')
              : _section == 'world' ? 'РАДИО СО ВСЕГО МИРА'
              : _search.text.trim().isEmpty ? 'ПОПУЛЯРНЫЕ СТАНЦИИ' : 'РЕЗУЛЬТАТЫ ПОИСКА',
            style: const TextStyle(color: Color(0xFF89847A), fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.2),
          )),
          if (_loading) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: widget.accent)),
          IconButton(tooltip: 'Обновить каталог', onPressed: _loading ? null : () => _load(refresh: true), icon: const Icon(Icons.refresh_rounded, size: 18)),
        ]),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
        if (!_loading && _error == null && _stations.isEmpty && !(_section == 'country' && _countryCode.isEmpty))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(_section == 'favorites'
              ? 'Здесь пока пусто. Добавляй станции в избранное с помощью звезды.'
              : 'Пока ничего не найдено. Попробуй другой запрос.',
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        ..._stations.map((station) {
          final name = _value(station, ['name'], 'Радиостанция');
          final subtitle = '${_value(station, ['country'], 'Страна не указана')} · ${_value(station, ['codec'], 'Аудио')}';
          final image = _value(station, ['favicon']);
          final favorite = _favorites.containsKey(_id(station));
          return Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Material(
              color: const Color(0xFF171A17), borderRadius: BorderRadius.circular(15),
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
                subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Colors.white54))),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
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
