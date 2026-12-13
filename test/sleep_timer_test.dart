import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/core/utils/sleep_timer.dart';

void main() {
  group('parseSleepTimerMinutes', () {
    test('accepts a valid minute value', () {
      expect(parseSleepTimerMinutes('45'), 45);
    });

    test('trims whitespace around the value', () {
      expect(parseSleepTimerMinutes('  12  '), 12);
    });

    test('rejects values outside the supported range', () {
      expect(parseSleepTimerMinutes('0'), isNull);
      expect(parseSleepTimerMinutes('721'), isNull);
      expect(parseSleepTimerMinutes('-5'), isNull);
    });

    test('rejects empty and non-numeric values', () {
      expect(parseSleepTimerMinutes(''), isNull);
      expect(parseSleepTimerMinutes('later'), isNull);
    });
  });
}
