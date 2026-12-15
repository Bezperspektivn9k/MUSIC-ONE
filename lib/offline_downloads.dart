import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'music_track.dart';

class OfflineTrack {
  final MusicTrack track;
  final String path;

  const OfflineTrack({required this.track, required this.path});

  factory OfflineTrack.fromJson(Map<String, dynamic> json) => OfflineTrack(
        track: MusicTrack.fromJson(Map<String, dynamic>.from(json['track'] as Map)),
        path: json['path']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {'track': track.toJson(), 'path': path};
}

String downloadAvailabilityMessage(MusicTrack track) {
  if (!track.downloadPermissionKnown) {
    return 'Jamendo не передал сведения о разрешении на скачивание.';
  }
  if (!track.downloadAllowed) {
    return 'Правообладатель не разрешил скачивание этой композиции.';
  }
  if (track.downloadUrl.trim().isEmpty) {
    return 'Jamendo разрешил скачивание, но не предоставил ссылку на файл.';
  }
  final uri = Uri.tryParse(track.downloadUrl.trim());
  if (uri == null || uri.host.isEmpty || uri.scheme != 'https') {
    return 'Jamendo предоставил неподдерживаемую или небезопасную ссылку.';
  }
  return 'Скачивание доступно.';
}

bool canDownloadTrack(MusicTrack track) {
  if (!track.downloadPermissionKnown || !track.downloadAllowed) return false;
  final uri = Uri.tryParse(track.downloadUrl.trim());
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

class OfflineDownloadService {
  final http.Client _client;

  OfflineDownloadService({http.Client? client}) : _client = client ?? http.Client();

  Future<String> download(MusicTrack track) async {
    if (!canDownloadTrack(track)) {
      throw const FormatException('Загрузка этой композиции не разрешена правообладателем.');
    }

    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}${Platform.pathSeparator}offline_tracks');
    await directory.create(recursive: true);
    final safeId = track.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final file = File('${directory.path}${Platform.pathSeparator}$safeId.mp3');
    final temporaryFile = File('${file.path}.part');

    // Reuse a completed local copy instead of downloading the same audio again.
    if (await file.exists()) {
      if (await file.length() > 0) return file.path;
      await file.delete();
    }

    if (await temporaryFile.exists()) await temporaryFile.delete();

    final request = http.Request('GET', Uri.parse(track.downloadUrl));
    final response = await _client.send(request).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw HttpException('Сервер загрузки ответил кодом ${response.statusCode}.');
    }

    final sink = temporaryFile.openWrite();
    try {
      // The request timeout above covers response headers. This inactivity
      // timeout also protects the streamed body from hanging indefinitely.
      await response.stream
          .timeout(const Duration(seconds: 30))
          .pipe(sink);
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {
        // The stream may already have closed the sink.
      }
      if (await temporaryFile.exists()) await temporaryFile.delete();
      rethrow;
    }
    if (!await temporaryFile.exists() || await temporaryFile.length() == 0) {
      if (await temporaryFile.exists()) await temporaryFile.delete();
      throw const FileSystemException('Получен пустой аудиофайл.');
    }
    // Publish the file only after the full stream has been written.
    await temporaryFile.rename(file.path);
    return file.path;
  }

  Future<void> delete(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  void dispose() => _client.close();
}
