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

  static Future<bool> syncLocalData() async {
    final supabase = client;
    final user = supabase?.auth.currentUser;
    if (supabase == null || user == null) throw StateError('Сначала войди в аккаунт MUSIC ONE.');
    final prefs = await SharedPreferences.getInstance();
    final row = await supabase.from('user_data').select('payload')
        .eq('user_id', user.id).maybeSingle();
    if (row == null) {
      final payload = <String, dynamic>{};
      for (final key in prefs.getKeys()) {
        if (!key.startsWith('music_one_') ||
            key == 'music_one_profile_avatar' || key == 'music_one_profile_banner') {
          continue;
        }
        final value = prefs.get(key);
        if (value is String || value is bool || value is int || value is double || value is List<String>) {
          payload[key] = value;
        }
      }
      await supabase.from('user_data').upsert({
        'user_id': user.id, 'payload': payload,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      return false;
    }
    final raw = row['payload'];
    if (raw is! Map) throw const FormatException('Облачная копия имеет неверный формат.');
    for (final entry in Map<String, dynamic>.from(raw).entries) {
      final key = entry.key, value = entry.value;
      if (!key.startsWith('music_one_') ||
          key == 'music_one_profile_avatar' || key == 'music_one_profile_banner') {
        continue;
      }
      if (value is String) { await prefs.setString(key, value); }
      else if (value is bool) { await prefs.setBool(key, value); }
      else if (value is int) { await prefs.setInt(key, value); }
      else if (value is double) { await prefs.setDouble(key, value); }
      else if (value is List) { await prefs.setStringList(key, value.whereType<String>().toList()); }
    }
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
