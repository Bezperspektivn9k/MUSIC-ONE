import 'package:shared_preferences/shared_preferences.dart';

/// Persists the user's exact output volume as an integer percentage (0–100).
///
/// The preference key is intentionally stable for compatibility with existing
/// installations and cloud/session migration code.
abstract final class VolumePreferenceStore {
  static const String preferenceKey = 'music_one_volume';
  static const int defaultPercent = 70;

  static int normalize(int value) => value.clamp(0, 100).toInt();

  static Future<int?> load() async {
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.getInt(preferenceKey);
    return stored == null ? null : normalize(stored);
  }

  static Future<void> save(int percent) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(preferenceKey, normalize(percent));
  }
}
