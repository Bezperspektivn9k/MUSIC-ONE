import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_one/data/catalogue/musicbrainz_service.dart';

void main() {
  test(
    'MusicBrainz cache expires entries and stays within its size limit',
    () async {
      var requestCount = 0;
      var now = DateTime.utc(2026, 12, 15);
      final client = MockClient((request) async {
        requestCount++;
        return http.Response('{"artists":[]}', 200);
      });
      final service = MusicBrainzService(
        client: client,
        minimumRequestInterval: Duration.zero,
        now: () => now,
      );

      try {
        await service.searchArtists('artist-0');
        await service.searchArtists('artist-0');
        expect(requestCount, 1);

        for (var index = 1; index < 65; index++) {
          await service.searchArtists('artist-$index');
        }
        expect(requestCount, 65);

        // The newest entry remains cached, while the oldest is evicted at 64.
        await service.searchArtists('artist-64');
        expect(requestCount, 65);
        await service.searchArtists('artist-0');
        expect(requestCount, 66);

        now = now.add(const Duration(hours: 7));
        await service.searchArtists('artist-64');
        expect(requestCount, 67);
      } finally {
        service.dispose();
      }
    },
  );
}
