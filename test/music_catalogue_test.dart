import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/music_catalogue.dart';
import 'package:music_one/music_track.dart';

MusicTrack _track(String id, String title, String artist) => MusicTrack(
      id: id,
      title: title,
      artist: artist,
      album: '',
      image: '',
      audio: 'https://example.com/$id.mp3',
      license: '',
      shareUrl: '',
      duration: 180,
      source: id.startsWith('audius:') ? 'audius' : 'jamendo',
    );

class _FakeSource implements AudioCatalogueSource {
  final List<MusicTrack> popular;
  final List<MusicTrack> latest;
  final List<MusicTrack> searchResults;
  final bool shouldFail;

  const _FakeSource({
    this.popular = const [],
    this.latest = const [],
    this.searchResults = const [],
    this.shouldFail = false,
  });

  Future<List<MusicTrack>> _result(List<MusicTrack> value) async {
    if (shouldFail) throw Exception('provider unavailable');
    return value;
  }

  @override
  Future<List<MusicTrack>> getPopular() => _result(popular);

  @override
  Future<List<MusicTrack>> getLatest() => _result(latest);

  @override
  Future<List<MusicTrack>> search(String query) => _result(searchResults);
}

class _UnusedJamendoFeatures implements JamendoCatalogueFeatures {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

MusicCatalogue _catalogue(
  AudioCatalogueSource jamendo,
  AudioCatalogueSource audius,
) =>
    MusicCatalogue(
      jamendo: jamendo,
      audius: audius,
      jamendoFeatures: _UnusedJamendoFeatures(),
    );

void main() {
  test('combines popular tracks from both providers and removes duplicates', () async {
    final catalogue = _catalogue(
      _FakeSource(popular: [
        _track('jamendo:1', 'Shared Song', 'Artist'),
        _track('jamendo:2', 'Jamendo Exclusive', 'Artist'),
      ]),
      _FakeSource(popular: [
        _track('audius:1', 'Shared Song', 'Artist'),
        _track('audius:2', 'Audius Exclusive', 'Artist'),
      ]),
    );

    final tracks = await catalogue.getPopular();

    expect(tracks.map((track) => track.id), [
      'jamendo:1',
      'jamendo:2',
      'audius:2',
    ]);
  });

  test('a failed provider does not block the healthy provider', () async {
    final catalogue = _catalogue(
      const _FakeSource(shouldFail: true),
      _FakeSource(latest: [_track('audius:1', 'Latest Track', 'Artist')]),
    );

    final tracks = await catalogue.getNewReleases();

    expect(tracks.map((track) => track.id), ['audius:1']);
  });

  test('search trims the query and combines available providers', () async {
    final catalogue = _catalogue(
      _FakeSource(searchResults: [_track('jamendo:1', 'Found', 'Artist')]),
      _FakeSource(searchResults: [_track('audius:1', 'Other', 'Artist')]),
    );

    final tracks = await catalogue.search('  query  ');

    expect(tracks.map((track) => track.id), ['jamendo:1', 'audius:1']);
  });

  test('empty search does not query providers', () async {
    final catalogue = _catalogue(
      const _FakeSource(shouldFail: true),
      const _FakeSource(shouldFail: true),
    );

    expect(await catalogue.search('  '), isEmpty);
  });

  test('both unavailable providers produce an empty catalogue result', () async {
    final catalogue = _catalogue(
      const _FakeSource(shouldFail: true),
      const _FakeSource(shouldFail: true),
    );

    expect(await catalogue.getPopular(), isEmpty);
  });
}
