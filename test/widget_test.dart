import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/main.dart';

void main() {
  test('MusicTrack keeps all playback metadata when serialized', () {
    const track = MusicTrack(
      id: 'track-42',
      title: 'Night Drive',
      artist: 'Example Artist',
      album: 'After Hours',
      image: 'https://example.com/cover.jpg',
      audio: 'https://example.com/audio.mp3',
      license: 'https://creativecommons.org/licenses/by/4.0/',
      shareUrl: 'https://example.com/track',
      duration: 245,
    );

    final restored = MusicTrack.fromJson(track.toJson());

    expect(restored.id, track.id);
    expect(restored.title, track.title);
    expect(restored.artist, track.artist);
    expect(restored.album, track.album);
    expect(restored.image, track.image);
    expect(restored.audio, track.audio);
    expect(restored.license, track.license);
    expect(restored.shareUrl, track.shareUrl);
    expect(restored.duration, track.duration);
  });

  test('MusicArtist parses Jamendo artist metadata', () {
    final artist = MusicArtist.fromJson({
      'id': 123,
      'name': 'Example Artist',
      'image': 'https://example.com/artist.jpg',
    });

    expect(artist.id, '123');
    expect(artist.name, 'Example Artist');
    expect(artist.image, 'https://example.com/artist.jpg');
  });

  test('MusicAlbum parses Jamendo album metadata', () {
    final album = MusicAlbum.fromJson({
      'id': 'album-7',
      'name': 'Late Night',
      'artist_name': 'Example Artist',
      'image': 'https://example.com/album.jpg',
    });

    expect(album.id, 'album-7');
    expect(album.name, 'Late Night');
    expect(album.artist, 'Example Artist');
    expect(album.image, 'https://example.com/album.jpg');
  });

  testWidgets('MUSIC ONE starts successfully', (WidgetTester tester) async {
    await tester.pumpWidget(const MusicOneApp());

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.text('MUSIC ONE'), findsWidgets);
  });
}
