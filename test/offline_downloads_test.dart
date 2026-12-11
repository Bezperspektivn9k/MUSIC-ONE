import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/music_track.dart';
import 'package:music_one/offline_downloads.dart';

void main() {
  const downloadable = MusicTrack(
    id: '123',
    title: 'Offline track',
    artist: 'Artist',
    album: '',
    image: '',
    audio: 'https://example.com/stream.mp3',
    license: '',
    shareUrl: '',
    duration: 180,
    downloadUrl: 'https://example.com/download.mp3',
    downloadAllowed: true,
    downloadPermissionKnown: true,
  );

  test('Jamendo metadata preserves download permission and URL', () {
    final track = MusicTrack.fromJson({
      'id': 'jamendo-1',
      'name': 'Allowed track',
      'audio': 'https://example.com/stream.mp3',
      'audiodownload': 'https://example.com/download.mp3',
      'audiodownload_allowed': true,
    });
    expect(track.downloadAllowed, isTrue);
    expect(track.downloadPermissionKnown, isTrue);
    expect(track.downloadUrl, 'https://example.com/download.mp3');
    expect(canDownloadTrack(track), isTrue);
  });

  test('download is offered only when Jamendo explicitly allows it', () {
    expect(canDownloadTrack(downloadable), isTrue);
    expect(canDownloadTrack(downloadable.copyWithForTest(downloadAllowed: false)), isFalse);
    expect(canDownloadTrack(downloadable.copyWithForTest(downloadPermissionKnown: false)), isFalse);
  });

  test('download availability explains each missing requirement accurately', () {
    expect(downloadAvailabilityMessage(downloadable), 'Скачивание доступно.');
    expect(
      downloadAvailabilityMessage(downloadable.copyWithForTest(downloadPermissionKnown: false)),
      'Jamendo не передал сведения о разрешении на скачивание.',
    );
    expect(
      downloadAvailabilityMessage(downloadable.copyWithForTest(downloadAllowed: false)),
      'Правообладатель не разрешил скачивание этой композиции.',
    );
    expect(
      downloadAvailabilityMessage(downloadable.copyWithForTest(downloadUrl: '')),
      'Jamendo разрешил скачивание, но не предоставил ссылку на файл.',
    );
  });

  test('download URL must be secure and non-empty', () {
    expect(canDownloadTrack(downloadable.copyWithForTest(downloadUrl: '')), isFalse);
    expect(canDownloadTrack(downloadable.copyWithForTest(downloadUrl: 'http://example.com/a.mp3')), isFalse);
  });

  test('offline track metadata round-trips', () {
    final item = OfflineTrack(track: downloadable, path: r'C:\music\offline\123.mp3');
    final restored = OfflineTrack.fromJson(item.toJson());
    expect(restored.track.id, downloadable.id);
    expect(restored.track.downloadAllowed, isTrue);
    expect(restored.path, item.path);
  });
}

extension on MusicTrack {
  MusicTrack copyWithForTest({String? downloadUrl, bool? downloadAllowed, bool? downloadPermissionKnown}) => MusicTrack(
    id: id, title: title, artist: artist, album: album, image: image,
    audio: audio, license: license, shareUrl: shareUrl, duration: duration,
    downloadUrl: downloadUrl ?? this.downloadUrl,
    downloadAllowed: downloadAllowed ?? this.downloadAllowed,
    downloadPermissionKnown: downloadPermissionKnown ?? this.downloadPermissionKnown,
  );
}
