import 'package:flutter_test/flutter_test.dart';

import 'package:music_one/domain/entities/music_track.dart';

void main() {
  test('Audius tracks retain source identity and stream metadata after restore', () {
    final track = MusicTrack.fromAudiusJson({
      'id': 'track-123',
      'title': 'Open Sound',
      'user': {'id': 'artist-7', 'name': 'Independent Artist'},
      'artwork': {'_480x480': 'https://cdn.example/cover.jpg'},
      'duration': 245,
      'permalink': '/independent-artist/open-sound',
      'genre': 'Electronic',
      'mood': 'Chill',
      'tags': ['Ambient'],
      'isStreamable': true,
      'downloadable': false,
    });

    expect(track.id, 'audius:track-123');
    expect(track.source, 'audius');
    expect(track.artist, 'Independent Artist');
    expect(track.artistId, 'artist-7');
    expect(track.audio, 'https://api.audius.co/v1/tracks/track-123/stream');
    expect(track.shareUrl, 'https://audius.co/independent-artist/open-sound');
    expect(track.genres, containsAll(['Electronic', 'Chill', 'Ambient']));

    final restored = MusicTrack.fromJson(track.toJson());
    expect(restored.id, track.id);
    expect(restored.source, 'audius');
    expect(restored.audio, track.audio);
    expect(restored.shareUrl, track.shareUrl);
  });
}
