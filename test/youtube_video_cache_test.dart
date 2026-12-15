import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_one/data/catalogue/youtube_video_service.dart';

void main() {
  test(
    'YouTube search results are cached and concurrent requests are shared',
    () async {
      var requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return http.Response(
          '{"items":[{"id":{"videoId":"video-1"},"snippet":{"title":"Track","channelTitle":"Artist","thumbnails":{"high":{"url":"https://example.com/thumb.jpg"}}}}]}',
          200,
        );
      });
      final service = YouTubeVideoService(client: client);

      try {
        final results = await Future.wait([
          service.search(query: 'song title', apiKey: 'test-key'),
          service.search(query: 'song title', apiKey: 'test-key'),
        ]);
        expect(requestCount, 1);
        expect(results.first.single.videoId, 'video-1');

        await service.search(query: 'song title', apiKey: 'test-key');
        expect(requestCount, 1);

        await service.search(query: 'song title', apiKey: 'another-key');
        expect(requestCount, 2);
      } finally {
        service.dispose();
      }
    },
  );

  test('YouTube does not cache failed or malformed searches', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      return http.Response(
        requestCount == 1 ? '{"unexpected":[]}' : '{"items":[]}',
        200,
      );
    });
    final service = YouTubeVideoService(client: client);

    try {
      await expectLater(
        service.search(query: 'song title', apiKey: 'test-key'),
        throwsFormatException,
      );
      expect(
        await service.search(query: 'song title', apiKey: 'test-key'),
        isEmpty,
      );
      expect(requestCount, 2);
    } finally {
      service.dispose();
    }
  });
}
