import 'domain/entities/catalog_entities.dart';
import 'music_track.dart';

/// Common contract for independently replaceable audio catalogue providers.
abstract interface class AudioCatalogueSource {
  Future<List<MusicTrack>> getPopular();
  Future<List<MusicTrack>> getLatest();
  Future<List<MusicTrack>> search(String query);
}

/// Extended Jamendo catalogue operations retained for artist and album pages.
abstract interface class JamendoCatalogueFeatures {
  Future<List<MusicTrack>> getTracksByGenre(String genre);
  Future<List<MusicTrack>> getGenreRecommendations(List<String> genres);
  Future<List<MusicTrack>> getArtistRecommendations(List<MusicArtist> artists);
  Future<List<MusicAlbum>> searchAlbums(String query);
  Future<List<MusicArtist>> searchArtists(String query);
  Future<MusicArtist?> getArtist(String id);
  Future<MusicAlbum?> getAlbum(String id);
  Future<ArtistMusicInfo> getArtistMusicInfo(String id);
  Future<List<MusicArtist>> getSimilarArtists(List<String> tags, String currentArtistId);
  Future<List<MusicAlbum>> getArtistAlbums(String id);
  Future<List<MusicTrack>> getArtistTracks(String id, {String artistName = ''});
  Future<List<MusicTrack>> getAlbumTracks(String id);
}

/// Aggregates providers without making the UI depend on a specific API.
/// A failed provider is isolated; successful providers still contribute results.
class MusicCatalogue {
  final AudioCatalogueSource jamendo;
  final AudioCatalogueSource audius;
  final JamendoCatalogueFeatures jamendoFeatures;

  const MusicCatalogue({
    required this.jamendo,
    required this.audius,
    required this.jamendoFeatures,
  });

  Future<List<MusicTrack>> getPopular() => _combine(
        (source) => source.getPopular(),
      );

  Future<List<MusicTrack>> getNewReleases() => _combine(
        (source) => source.getLatest(),
      );

  Future<List<MusicTrack>> search(String query) {
    final clean = query.trim();
    if (clean.isEmpty) return Future.value(const <MusicTrack>[]);
    return _combine((source) => source.search(clean));
  }

  Future<List<MusicTrack>> _combine(
    Future<List<MusicTrack>> Function(AudioCatalogueSource source) load,
  ) async {
    Future<List<MusicTrack>> safeLoad(AudioCatalogueSource source) async {
      try {
        return await load(source);
      } catch (_) {
        return const <MusicTrack>[];
      }
    }

    final results = await Future.wait([
      safeLoad(jamendo),
      safeLoad(audius),
    ]);
    final tracks = <MusicTrack>[];
    final seenIds = <String>{};
    final seenVersions = <String>{};
    for (final batch in results) {
      for (final track in batch) {
        final id = track.id.trim();
        final version = '${track.title.trim().toLowerCase()}::${track.artist.trim().toLowerCase()}';
        if (id.isEmpty || !seenIds.add(id) || !seenVersions.add(version)) continue;
        tracks.add(track);
      }
    }
    return tracks;
  }

  Future<List<MusicTrack>> getTracksByGenre(String genre) =>
      jamendoFeatures.getTracksByGenre(genre);

  Future<List<MusicTrack>> getGenreRecommendations(List<String> genres) =>
      jamendoFeatures.getGenreRecommendations(genres);

  Future<List<MusicTrack>> getArtistRecommendations(List<MusicArtist> artists) =>
      jamendoFeatures.getArtistRecommendations(artists);

  Future<List<MusicAlbum>> searchAlbums(String query) =>
      jamendoFeatures.searchAlbums(query);

  Future<List<MusicArtist>> searchArtists(String query) =>
      jamendoFeatures.searchArtists(query);

  Future<MusicArtist?> getArtist(String id) => jamendoFeatures.getArtist(id);

  Future<MusicAlbum?> getAlbum(String id) => jamendoFeatures.getAlbum(id);

  Future<ArtistMusicInfo> getArtistMusicInfo(String id) =>
      jamendoFeatures.getArtistMusicInfo(id);

  Future<List<MusicArtist>> getSimilarArtists(List<String> tags, String currentArtistId) =>
      jamendoFeatures.getSimilarArtists(tags, currentArtistId);

  Future<List<MusicAlbum>> getArtistAlbums(String id) =>
      jamendoFeatures.getArtistAlbums(id);

  Future<List<MusicTrack>> getArtistTracks(String id, {String artistName = ''}) =>
      jamendoFeatures.getArtistTracks(id, artistName: artistName);

  Future<List<MusicTrack>> getAlbumTracks(String id) =>
      jamendoFeatures.getAlbumTracks(id);
}
