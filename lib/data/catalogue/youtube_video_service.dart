import 'dart:convert';

import 'package:http/http.dart' as http;

class YouTubeVideoMatch {
  final String videoId;
  final String title;
  final String channel;
  final String thumbnailUrl;

  const YouTubeVideoMatch({
    required this.videoId,
    required this.title,
    required this.channel,
    required this.thumbnailUrl,
  });
}

/// Uses the official YouTube Data API search endpoint. The selected result is
/// still played through YouTube's official IFrame player in the app.
class YouTubeVideoService {
  static final http.Client _client = http.Client();

  Future<List<YouTubeVideoMatch>> search({
    required String query,
    required String apiKey,
  }) async {
    final cleanKey = apiKey.trim();
    final cleanQuery = query.trim();
    if (cleanKey.isEmpty) throw Exception('Добавь YouTube API key в настройках видеоклипа.');
    if (cleanQuery.isEmpty) return const <YouTubeVideoMatch>[];

    final uri = Uri.https('www.googleapis.com', '/youtube/v3/search', {
      'part': 'snippet',
      'type': 'video',
      'videoEmbeddable': 'true',
      'videoSyndicated': 'true',
      'maxResults': '8',
      'q': cleanQuery,
      'key': cleanKey,
    });
    final response = await _client.get(uri).timeout(const Duration(seconds: 18));
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode != 200) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = error is Map ? error['message']?.toString() : null;
      throw Exception(message ?? 'YouTube API: HTTP ${response.statusCode}');
    }
    if (decoded is! Map || decoded['items'] is! List) {
      throw const FormatException('Неожиданный ответ YouTube API');
    }

    return (decoded['items'] as List).whereType<Map>().map((item) {
      final id = item['id'] is Map ? item['id']['videoId']?.toString() ?? '' : '';
      final snippet = item['snippet'] is Map
          ? Map<String, dynamic>.from(item['snippet'] as Map)
          : <String, dynamic>{};
      final thumbnails = snippet['thumbnails'] is Map
          ? Map<String, dynamic>.from(snippet['thumbnails'] as Map)
          : <String, dynamic>{};
      final medium = thumbnails['medium'] is Map
          ? Map<String, dynamic>.from(thumbnails['medium'] as Map)
          : <String, dynamic>{};
      final high = thumbnails['high'] is Map
          ? Map<String, dynamic>.from(thumbnails['high'] as Map)
          : <String, dynamic>{};
      return YouTubeVideoMatch(
        videoId: id,
        title: snippet['title']?.toString() ?? '',
        channel: snippet['channelTitle']?.toString() ?? '',
        thumbnailUrl: (high['url'] ?? medium['url'] ?? '').toString(),
      );
    }).where((match) => match.videoId.isNotEmpty).toList(growable: false);
  }
}
