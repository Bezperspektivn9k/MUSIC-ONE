import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LocalDataMigrationRequiredException implements Exception {
  const LocalDataMigrationRequiredException();
}

class AccountService {
  AccountService._();
  static const String _url = String.fromEnvironment('SUPABASE_URL');
  static const String _key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  static const String _localDataOwnerKey = 'music_one_local_data_owner_id';
  static bool _initialized = false;
  static String? initializationError;
  static Timer? _autoSyncTimer;
  static bool _syncInProgress = false;
  static bool get isConfigured => _url.startsWith('https://') && _key.isNotEmpty;
  static bool get isAvailable => _initialized;
  static SupabaseClient? get client => _initialized ? Supabase.instance.client : null;
  static User? get currentUser => client?.auth.currentUser;

  static Future<void> initialize() async {
    if (!isConfigured) return;
    try {
      await Supabase.initialize(url: _url, publishableKey: _key);
      _initialized = true;
      // Bind existing on-device data to the account whose persisted session
      // was restored. This protects upgrades for users who are still signed in.
      final user = Supabase.instance.client.auth.currentUser;
      if (user != null) {
        final prefs = await SharedPreferences.getInstance();
        final owner = prefs.getString(_localDataOwnerKey);
        if (owner == null) {
          await prefs.setString(_localDataOwnerKey, user.id);
        }
      }
      scheduleAutoSync(delay: Duration.zero);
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
          key != _localDataOwnerKey &&
          key != 'music_one_sync_dirty_user_id' &&
          key != 'music_one_sync_dirty_keys' &&
          key != 'music_one_profile_avatar' &&
          key != 'music_one_profile_banner' &&
          key != 'music_one_playback_session' &&
          key != 'music_one_favorites_dirty') ||
      key == 'jamendo_favorites';

  static bool _hasSyncableLocalData(SharedPreferences prefs) =>
      prefs.getKeys().any((key) => _isSyncableKey(key));

  static Future<void> claimLocalDataForCurrentUser() async {
    final user = currentUser;
    if (user == null) {
      throw StateError('Сначала войди в аккаунт MUSIC ONE.');
    }
    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString(_localDataOwnerKey);
    if (owner != null && owner != user.id) {
      throw StateError('Локальные данные принадлежат другому аккаунту.');
    }
    final keys = prefs.getKeys().where(_isSyncableKey).toList();
    await prefs.setString(_localDataOwnerKey, user.id);
    await prefs.setStringList('music_one_sync_dirty_keys', keys);
    await prefs.setString('music_one_sync_dirty_user_id', user.id);
  }

  static Future<void> _clearSyncableLocalData(SharedPreferences prefs) async {
    final keys = prefs.getKeys().where(_isSyncableKey).toList();
    for (final key in keys) {
      await prefs.remove(key);
    }
    await prefs.remove('music_one_sync_dirty_keys');
    await prefs.remove('music_one_sync_dirty_user_id');
  }

  static bool _isSyncableValue(Object? value) =>
      value is String ||
      value is bool ||
      value is int ||
      value is double ||
      (value is List && value.every((item) => item is String));

  static bool _sameValue(Object? first, Object? second) {
    if (first is List && second is List) {
      if (first.length != second.length) return false;
      for (var i = 0; i < first.length; i++) {
        if (!_sameValue(first[i], second[i])) return false;
      }
      return true;
    }
    return first == second;
  }

  /// Marks a locally changed preference and schedules a debounced cloud save.
  /// Changes made while signed out remain local and are never attributed to
  /// the next account that happens to sign in.
  static Future<void> markDirty(String key) async {
    if (!_isSyncableKey(key)) return;
    final user = currentUser;
    if (user == null) return;

    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString('music_one_sync_dirty_user_id');
    var dirty = prefs.getStringList('music_one_sync_dirty_keys') ?? <String>[];
    if (owner != null && owner != user.id) dirty = <String>[];
    if (!dirty.contains(key)) dirty.add(key);
    await prefs.setStringList('music_one_sync_dirty_keys', dirty);
    await prefs.setString('music_one_sync_dirty_user_id', user.id);
    scheduleAutoSync();
  }

  /// Waits briefly for a burst of local edits to finish before one cloud write.
  static void scheduleAutoSync({Duration delay = const Duration(seconds: 2)}) {
    if (!isAvailable || currentUser == null) return;
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer(delay, () async {
      try {
        await syncLocalData();
      } catch (error) {
        // An unowned legacy library requires an explicit user decision.
        if (error is LocalDataMigrationRequiredException) return;
        // Keep dirty keys locally and retry later; playback/UI must not fail.
        if (currentUser != null) {
          scheduleAutoSync(delay: const Duration(seconds: 30));
        }
      }
    });
  }

  static Future<bool> syncLocalData() async {
    if (_syncInProgress) return false;
    final supabase = client;
    final user = supabase?.auth.currentUser;
    if (supabase == null || user == null) {
      throw StateError('Сначала войди в аккаунт MUSIC ONE.');
    }

    _syncInProgress = true;
    try {
      final prefs = await SharedPreferences.getInstance();

      // Never let preferences from one signed-in account enter another
      // account's cloud row on a shared device.
      final localOwner = prefs.getString(_localDataOwnerKey);
      if (localOwner == null && _hasSyncableLocalData(prefs)) {
        throw const LocalDataMigrationRequiredException();
      }
      if (localOwner != null && localOwner != user.id) {
        await _clearSyncableLocalData(prefs);
      }
      await prefs.setString(_localDataOwnerKey, user.id);

      final localPayload = <String, dynamic>{};
      for (final key in prefs.getKeys()) {
        if (!_isSyncableKey(key)) continue;
        final value = prefs.get(key);
        if (_isSyncableValue(value)) localPayload[key] = value;
      }

      final dirtyOwner = prefs.getString('music_one_sync_dirty_user_id');
      var dirtyKeys = prefs.getStringList('music_one_sync_dirty_keys') ?? <String>[];
      if (dirtyOwner != null && dirtyOwner != user.id) {
        // Never upload one account's pending edits into another account.
        dirtyKeys = <String>[];
        await prefs.setStringList('music_one_sync_dirty_keys', dirtyKeys);
      }

      final row = await supabase
          .from('user_data')
          .select('payload')
          .eq('user_id', user.id)
          .maybeSingle();

      final mergedPayload = <String, dynamic>{};
      var needsUpload = false;
      if (row == null) {
        mergedPayload.addAll(localPayload);
        needsUpload = true;
      } else {
        final raw = row['payload'];
        if (raw is! Map) {
          throw const FormatException('Облачная копия имеет неверный формат.');
        }
        mergedPayload.addAll(Map<String, dynamic>.from(raw));

        // Cloud is the restore source by default. Only locally changed keys
        // overwrite an existing cloud value; absent keys are migrated once.
        for (final entry in localPayload.entries) {
          if (dirtyKeys.contains(entry.key) ||
              !mergedPayload.containsKey(entry.key)) {
            if (!_sameValue(mergedPayload[entry.key], entry.value)) {
              mergedPayload[entry.key] = entry.value;
              needsUpload = true;
            }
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

      // Restore cloud values, but do not overwrite a key that changed again
      // while the network request was in flight.
      final stillDirty = <String>[];
      for (final entry in mergedPayload.entries) {
        if (!_isSyncableKey(entry.key)) continue;
        final currentValue = prefs.get(entry.key);
        final snapshotValue = localPayload[entry.key];
        final changedDuringSync = dirtyKeys.contains(entry.key) &&
            !_sameValue(currentValue, snapshotValue);
        if (changedDuringSync) {
          stillDirty.add(entry.key);
          continue;
        }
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

      // Preserve any edits queued during this sync.
      final latestDirty = prefs.getStringList('music_one_sync_dirty_keys') ?? <String>[];
      for (final key in latestDirty) {
        if (!dirtyKeys.contains(key) || stillDirty.contains(key)) {
          if (!stillDirty.contains(key)) stillDirty.add(key);
        }
      }
      await prefs.setStringList('music_one_sync_dirty_keys', stillDirty);
      if (stillDirty.isEmpty) {
        await prefs.remove('music_one_sync_dirty_user_id');
      } else {
        await prefs.setString('music_one_sync_dirty_user_id', user.id);
        scheduleAutoSync(delay: const Duration(seconds: 2));
      }
      await prefs.setBool('music_one_favorites_dirty', false);
      return row == null ? false : true;
    } finally {
      _syncInProgress = false;
    }
  }

  static Future<void> signOut() async {
    _autoSyncTimer?.cancel();
    final supabase = client;
    final user = supabase?.auth.currentUser;
    if (supabase != null && user != null) {
      // Preserve ownership while signed out so the next account cannot
      // inherit this account's local library on the same device.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_localDataOwnerKey, user.id);
      await supabase.auth.signOut();
    }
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
