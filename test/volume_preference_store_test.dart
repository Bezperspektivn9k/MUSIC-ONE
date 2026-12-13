import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:music_one/core/audio/volume_preference_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VolumePreferenceStore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('uses the existing preference key and 70 percent default', () async {
      expect(VolumePreferenceStore.preferenceKey, 'music_one_volume');
      expect(VolumePreferenceStore.defaultPercent, 70);
      expect(await VolumePreferenceStore.load(), isNull);
    });

    test('persists exact percentage values', () async {
      await VolumePreferenceStore.save(37);
      expect(await VolumePreferenceStore.load(), 37);
    });

    test('clamps persisted values to the 0–100 range', () async {
      await VolumePreferenceStore.save(140);
      expect(await VolumePreferenceStore.load(), 100);
      await VolumePreferenceStore.save(-12);
      expect(await VolumePreferenceStore.load(), 0);
    });

    test('normalizes legacy out-of-range stored values', () async {
      SharedPreferences.setMockInitialValues({'music_one_volume': 145});
      expect(await VolumePreferenceStore.load(), 100);
    });
  });
}
