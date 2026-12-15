import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_one/data/catalogue/audius_service.dart';

void main() {
  test('Audius reuses cached responses and deduplicates concurrent requests', () async {
    var requestCount = 0;
    var now = DateTime.utc(2026, 12, 15);
    final client = MockClient((request) async {
      requestCount++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return http.Response('{"data":[]}', 200);
    });
    final service = AudiusService(client: client, now: () => now);

    try {
      await Future.wait([
        service.getTrending(),
        service.getTrending(),
      ]);
      expect(requestCount, 1);

      await service.getTrending();
      expect(requestCount, 1);

      now = now.add(const Duration(minutes: 6));
      await service.getTrending();
      expect(requestCount, 2);
    } finally {
      service.dispose();
    }
  });

  test('Audius search cache is isolated by query and short queries do not request', () async {
    final requestedUris = <Uri>[];
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      return http.Response('{"data":[]}', 200);
    });
    final service = AudiusService(client: client);

    try {
      expect(await service.search(' '), isEmpty);
      expect(requestedUris, isEmpty);

      await service.search('ambient');
      await service.search('ambient');
      await service.search('ambient music');

      expect(requestedUris, hasLength(2));
      expect(requestedUris.map((uri) => uri.queryParameters['query']),
          ['ambient', 'ambient music']);
    } finally {
      service.dispose();
    }
  });

  test('Audius does not cache unsuccessful or malformed responses', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      return http.Response(
        requestCount == 1 ? '{"unexpected":[]}' : '{"data":[]}',
        200,
      );
    });
    final service = AudiusService(client: client);

    try {
      await expectLater(service.getLatest(), throwsFormatException);
      expect(await service.getLatest(), isEmpty);
      expect(requestCount, 2);
    } finally {
      service.dispose();
    }
  });
  test('Audius catalogue defaults request up to 100 tracks per batch', () async {
    final requestedUris = <Uri>[];
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      return http.Response('{"data":[]}', 200);
    });
    final service = AudiusService(client: client);

    try {
      await service.getTrending();
      await service.getLatest();
      await service.search('ambient');

      expect(
        requestedUris.map((uri) => uri.queryParameters['limit']),
        everyElement('100'),
      );
    } finally {
      service.dispose();
    }
  });

}
