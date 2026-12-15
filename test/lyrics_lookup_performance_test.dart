import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/lyrics_service.dart';

void main() {
  test(
    'active synchronized lyrics lookup uses sorted timestamps correctly',
    () {
      final lines = List<LyricsLine>.generate(
        4096,
        (index) => LyricsLine(
          timestamp: Duration(milliseconds: index * 750),
          text: 'Line $index',
        ),
        growable: false,
      );

      expect(
        activeLyricsLineIndex(
          lines,
          Duration.zero - const Duration(milliseconds: 1),
        ),
        -1,
      );
      expect(
        activeLyricsLineIndex(lines, const Duration(milliseconds: 750 * 2048)),
        2048,
      );
      expect(
        activeLyricsLineIndex(
          lines,
          const Duration(milliseconds: 750 * 2048 + 300),
        ),
        2048,
      );
      expect(activeLyricsLineIndex(lines, const Duration(days: 10)), 4095);
    },
  );
}
