import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AccountService {
  AccountService._();
  static const String _url = String.fromEnvironment('SUPABASE_URL');
  static const String _key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  static bool _initialized = false;
  static String? initializationError;
  static bool get isConfigured => _url.startsWith('https://') && _key.isNotEmpty;
  static bool get isAvailable => _initialized;
  static SupabaseClient? get client => _initialized ? Supabase.instance.client : null;
  static User? get currentUser => client?.auth.currentUser;

  static Future<void> initialize() async {
    if (!isConfigured) return;
    try {
      await Supabase.initialize(url: _url, publishableKey: _key);
      _initialized = true;
    } catch (error) {
      initializationError = error.toString();
    }
  }

  static Future<void> sendPasswordReset(String email) async {
    final supabase = client;
    if (supabase == null) throw StateError('Облачные аккаунты не настроены.');
    await supabase.auth.resetPasswordForEmail(email.trim());
  }

  static Future<void> updatePublicProfile({required String displayName, required String bio}) async {
    final supabase = client;
    if (supabase == null || supabase.auth.currentUser == null) return;
    await supabase.auth.updateUser(UserAttributes(data: {
      'display_name': displayName.trim(),
      'bio': bio.trim(),
    }));
  }

  static bool _isSyncableKey(String key) =>
      (key.startsWith('music_one_') &&
          key != 'music_one_profile_avatar' &&
          key != 'music_one_profile_banner' &&
          key != 'music_one_playback_session' &&
          key != 'music_one_favorites_dirty') ||
      key == 'jamendo_favorites';

  static bool _isSyncableValue(Object? value) =>
      value is String ||
      value is bool ||
      value is int ||
      value is double ||
      (value is List && value.every((item) => item is String));

  static bool _sameStringList(Object? first, Object? second) {
    if (first is! List || second is! List ||
        !first.every((item) => item is String) ||
        !second.every((item) => item is String) ||
        first.length != second.length) {
      return false;
    }
    for (var i = 0; i < first.length; i++) {
      if (first[i] != second[i]) return false;
    }
    return true;
  }

  static Future<bool> syncLocalData() async {
    final supabase = client;
    final user = supabase?.auth.currentUser;
    if (supabase == null || user == null) {
      throw StateError('Сначала войди в аккаунт MUSIC ONE.');
    }

    final prefs = await SharedPreferences.getInstance();
    final localPayload = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      if (!_isSyncableKey(key)) continue;
      final value = prefs.get(key);
      if (_isSyncableValue(value)) localPayload[key] = value;
    }

    final row = await supabase
        .from('user_data')
        .select('payload')
        .eq('user_id', user.id)
        .maybeSingle();

    if (row == null) {
      await supabase.from('user_data').upsert({
        'user_id': user.id,
        'payload': localPayload,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      await prefs.setBool('music_one_favorites_dirty', false);
      return false;
    }

    final raw = row['payload'];
    if (raw is! Map) {
      throw const FormatException('Облачная копия имеет неверный формат.');
    }

    // Cloud values remain authoritative for settings. Favorites are
    // uploaded only when changed locally. If an older cloud snapshot has no
    // favorites key, migrate the local list once; a fresh device without a
    // local favorites key restores the cloud list instead.
    final mergedPayload = Map<String, dynamic>.from(raw);
    var needsUpload = false;

    for (final entry in localPayload.entries) {
      if (entry.key == 'jamendo_favorites') continue;
      if (!mergedPayload.containsKey(entry.key)) {
        mergedPayload[entry.key] = entry.value;
        needsUpload = true;
      }
    }

    final localFavorites = localPayload['jamendo_favorites'];
    final favoritesDirty = prefs.getBool('music_one_favorites_dirty') ?? false;
    if (localFavorites is List && localFavorites.every((item) => item is String)) {
      if (!mergedPayload.containsKey('jamendo_favorites') || favoritesDirty) {
        if (!_sameStringList(localFavorites, mergedPayload['jamendo_favorites'])) {
          mergedPayload['jamendo_favorites'] = List<String>.from(localFavorites);
          needsUpload = true;
        }
      }
    }

    if (needsUpload) {
      await supabase.from('user_data').upsert({
        'user_id': user.id,
        'payload': mergedPayload,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
    }

    for (final entry in mergedPayload.entries) {
      if (!_isSyncableKey(entry.key)) continue;
      final value = entry.value;
      if (value is String) {
        await prefs.setString(entry.key, value);
      } else if (value is bool) {
        await prefs.setBool(entry.key, value);
      } else if (value is int) {
        await prefs.setInt(entry.key, value);
      } else if (value is double) {
        await prefs.setDouble(entry.key, value);
      } else if (value is List && value.every((item) => item is String)) {
        await prefs.setStringList(entry.key, List<String>.from(value));
      }
    }
    await prefs.setBool('music_one_favorites_dirty', false);
    return true;
  }

  static Future<void> signOut() async {
    final supabase = client;
    if (supabase != null) await supabase.auth.signOut();
  }

  static String friendlyError(Object error) {
    if (error is AuthException) {
      final message = error.message.toLowerCase();
      if (message.contains('invalid login credentials')) return 'Неверная почта или пароль.';
      if (message.contains('email not confirmed')) return 'Сначала подтверди адрес электронной почты.';
      if (message.contains('already registered') || message.contains('user already registered')) {
        return 'Аккаунт с такой почтой уже существует.';
      }
      if (message.contains('password should be')) return 'Пароль должен содержать не менее 8 символов.';
      return error.message;
    }
    if (error is PostgrestException) {
      if (error.code == '42P01' || error.code == 'PGRST205') {
        return 'Таблица синхронизации не создана. Выполни SQL из docs/ACCOUNT_SETUP.md.';
      }
      if (error.code == '42501') return 'Нет доступа к данным. Проверь политики безопасности Supabase.';
      return error.message;
    }
    return 'Не удалось выполнить операцию. Проверь подключение и настройки аккаунта.';
  }
}
