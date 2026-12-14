import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/domain/catalogue/catalogue_identity.dart';

void main() {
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
