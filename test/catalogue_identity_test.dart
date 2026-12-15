import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_one/domain/catalogue/catalogue_identity.dart';
import 'package:music_one/domain/entities/catalog_entities.dart';
import 'package:music_one/data/catalogue/musicbrainz_service.dart';

void main() {
  test('artist and album models retain verified MusicBrainz IDs', () {
    final artist = MusicArtist.fromJson({
      'id': 'jamendo-artist-1', 'name': 'Example', 'musicbrainz_id': 'artist-mbid',
    });
    final album = MusicAlbum.fromJson({
      'id': 'jamendo-album-1', 'name': 'Release', 'artist_name': 'Example',
      'musicbrainz_id': 'release-group-mbid',
    });

    expect(artist.musicBrainzId, 'artist-mbid');
    expect(artist.toJson()['musicbrainz_id'], 'artist-mbid');
    expect(album.musicBrainzId, 'release-group-mbid');
  });

  test('MusicBrainz artist parser retains disambiguation and match metadata', () {
    final artist = MusicBrainzArtist.fromJson({
      'id': 'artist-mbid',
      'name': 'Example',
      'sort-name': 'Example, The',
      'disambiguation': 'British electronic musician',
      'country': 'GB',
      'type': 'Person',
      'score': 98,
    });

    expect(artist.id, 'artist-mbid');
    expect(artist.disambiguation, 'British electronic musician');
    expect(artist.country, 'GB');
    expect(artist.type, 'Person');
    expect(artist.score, 98);
  });

  test('MusicBrainz parser reads artist credits and release metadata', () {
    final release = MusicBrainzReleaseGroup.fromJson({
      'id': 'release-mbid', 'title': 'Album', 'first-release-date': '2020',
      'primary-type': 'Album', 'secondary-types': ['Compilation'],
      'artist-credit': [
        {'artist': {'id': 'artist-mbid', 'name': 'Example Artist'}},
      ],
    });

    expect(release.id, 'release-mbid');
    expect(release.firstReleaseDate, '2020');
    expect(release.artists.single.id, 'artist-mbid');
  });

  group('MusicBrainz discography presentation', () {
    test('classifies albums, EPs, singles and unknown release types', () {
      MusicBrainzReleaseGroup release(String type) =>
          MusicBrainzReleaseGroup(id: type, title: type, primaryType: type);

      expect(musicBrainzReleaseCategory(release('Album')), 'albums');
      expect(musicBrainzReleaseCategory(release('EP')), 'eps');
      expect(musicBrainzReleaseCategory(release('Single')), 'singles');
      expect(musicBrainzReleaseCategory(release('Broadcast')), 'other');
    });

    test('sorts newest dates first and keeps unknown dates at the end', () {
      MusicBrainzReleaseGroup release(String id, String date) =>
          MusicBrainzReleaseGroup(
            id: id,
            title: id,
            firstReleaseDate: date,
            primaryType: 'Album',
          );

      final sorted = sortMusicBrainzDiscography([
        release('unknown', ''),
        release('older', '2018'),
        release('newer', '2024-03-01'),
        release('year-only', '2022'),
      ]);

      expect(sorted.map((item) => item.id),
          ['newer', 'year-only', 'older', 'unknown']);
    });
  });

  group('MusicBrainzService network resilience', () {
    test('retries a temporary server failure and caches the successful result', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        if (requests == 1) {
          return http.Response('temporarily unavailable', 503);
        }
        return http.Response(
          jsonEncode({
            'artists': [
              {'id': 'artist-1', 'name': 'Example Artist'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = MusicBrainzService(client: client);
      addTearDown(service.dispose);

      final first = await service.searchArtists('Example Artist');
      final second = await service.searchArtists('Example Artist');

      expect(first.single.id, 'artist-1');
      expect(second.single.name, 'Example Artist');
      expect(requests, 2);
    });

    test('shares simultaneous identical requests', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return http.Response(
          jsonEncode({'artists': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = MusicBrainzService(client: client);
      addTearDown(service.dispose);

      final results = await Future.wait([
        service.searchArtists('Concurrent Artist'),
        service.searchArtists('Concurrent Artist'),
      ]);

      expect(results, hasLength(2));
      expect(requests, 1);
    });
  });

  group('MusicBrainz discography pagination', () {
    test('loads every page instead of stopping at the first 100 releases', () async {
      final offsets = <String>[];
      final client = MockClient((request) async {
        final offset = request.url.queryParameters['offset'] ?? '0';
        offsets.add(offset);
        final start = int.parse(offset);
        final count = start == 0 ? 100 : 2;
        final rows = List.generate(
          count,
          (index) => {
            'id': 'release-${start + index}',
            'title': 'Release ${start + index}',
          },
        );
        return http.Response(
          jsonEncode({'release-groups': rows}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = MusicBrainzService(
        client: client,
        minimumRequestInterval: Duration.zero,
      );
      addTearDown(service.dispose);

      final releases = await service.getArtistReleaseGroups('artist-mbid');

      expect(releases, hasLength(102));
      expect(releases.first.id, 'release-0');
      expect(releases.last.id, 'release-101');
      expect(offsets, ['0', '100']);
    });

    test('stops after a short page and uses cached pages on repeat', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response(
          jsonEncode({
            'release-groups': [
              {'id': 'release-one', 'title': 'One'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = MusicBrainzService(
        client: client,
        minimumRequestInterval: Duration.zero,
      );
      addTearDown(service.dispose);

      final first = await service.getArtistReleaseGroups('artist-mbid');
      final second = await service.getArtistReleaseGroups('artist-mbid');

      expect(first.single.id, 'release-one');
      expect(second.single.id, 'release-one');
      expect(requests, 1);
    });
  });

  group('CatalogueEntityIdentity', () {
    test('same MusicBrainz ID joins records from different providers', () {
      const jamendo = CatalogueEntityIdentity(
        entityType: 'artist',
        source: 'jamendo',
        sourceId: '42',
        musicBrainzId: 'mbid-123',
      );
      const audius = CatalogueEntityIdentity(
        entityType: 'artist',
        source: 'audius',
        sourceId: 'user-9',
        musicBrainzId: 'mbid-123',
      );

      expect(jamendo.matches(audius), isTrue);
      expect(jamendo.key, 'artist:musicbrainz:mbid-123');
    });

    test('same display name never merges different artists', () {
      const first = CatalogueEntityIdentity(
        entityType: 'artist', source: 'jamendo', sourceId: '1');
      const second = CatalogueEntityIdentity(
        entityType: 'artist', source: 'audius', sourceId: '2');

      expect(first.matches(second), isFalse);
    });

    test('same provider ID matches without external metadata', () {
      const first = CatalogueEntityIdentity(
        entityType: 'release-group', source: 'musicbrainz', sourceId: 'rg-1');
      const second = CatalogueEntityIdentity(
        entityType: 'release-group', source: 'musicbrainz', sourceId: 'rg-1');

      expect(first.matches(second), isTrue);
    });

    test('registry enriches a provider identity when a verified MBID arrives', () {
      final registry = CatalogueIdentityRegistry();
      const initial = CatalogueEntityIdentity(
        entityType: 'artist', source: 'jamendo', sourceId: '42');
      const enriched = CatalogueEntityIdentity(
        entityType: 'artist', source: 'jamendo', sourceId: '42',
        musicBrainzId: 'verified-mbid');

      registry.register(initial);
      final result = registry.register(enriched);

      expect(result.musicBrainzId, 'verified-mbid');
      expect(registry.values, hasLength(1));
      expect(registry.values.single.key, 'artist:musicbrainz:verified-mbid');
    });

    test('registry keeps homonyms separate until verified by MBID', () {
      final registry = CatalogueIdentityRegistry();
      const first = CatalogueEntityIdentity(
        entityType: 'artist', source: 'jamendo', sourceId: '1');
      const second = CatalogueEntityIdentity(
        entityType: 'artist', source: 'audius', sourceId: '2');

      registry.register(first);
      registry.register(second);

      expect(registry.values, hasLength(2));
      expect(registry.find(first), isNotNull);
      expect(registry.find(second), isNotNull);
    });
  });
}
