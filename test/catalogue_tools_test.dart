import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/catalogue_tools.dart';
import 'package:music_one/music_track.dart';

MusicTrack track(String id, String title, String artist, int duration, {String audio = 'https://example.com/stream.mp3', String download = '', bool allowed = false}) => MusicTrack(
  id: id,
  title: title,
  artist: artist,
  album: '',
  image: '',
  audio: audio,
  license: '',
  shareUrl: '',
  duration: duration,
  downloadUrl: download,
  downloadAllowed: allowed,
  downloadPermissionKnown: true,
);

void main() {
  final tracks = [
    track('1', 'Zulu', 'Beta', 240, download: 'https://example.com/z.mp3', allowed: true),
    track('2', 'Alpha', 'Gamma', 90),
    track('3', 'Echo', 'Alpha', 180, audio: ''),
  ];

  test('playable filter excludes entries without an audio stream', () {
    final result = filterAndSortCatalogueTracks(tracks, playableOnly: true);
    expect(result.map((item) => item.id), ['1', '2']);
  });

  test('downloadable filter requires explicit permission and secure URL', () {
    final result = filterAndSortCatalogueTracks(tracks, downloadableOnly: true);
    expect(result.map((item) => item.id), ['1']);
  });

  test('catalogue can be sorted by title, artist and duration', () {
    expect(filterAndSortCatalogueTracks(tracks, sortMode: 'title').map((item) => item.title), ['Alpha', 'Echo', 'Zulu']);
    expect(filterAndSortCatalogueTracks(tracks, sortMode: 'artist').map((item) => item.artist), ['Alpha', 'Beta', 'Gamma']);
    expect(filterAndSortCatalogueTracks(tracks, sortMode: 'duration').map((item) => item.duration), [90, 180, 240]);
    expect(filterAndSortCatalogueTracks(tracks, sortMode: 'duration_desc').map((item) => item.duration), [240, 180, 90]);
  });

  test('default relevance mode preserves provider order', () {
    expect(filterAndSortCatalogueTracks(tracks).map((item) => item.id), ['1', '2', '3']);
  });
}
