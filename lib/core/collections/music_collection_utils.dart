import 'dart:convert';
import 'dart:math';

import '../../music_track.dart';

List<MusicTrack> buildPlaybackQueue({
  required Iterable<MusicTrack> source,
  required MusicTrack selected,
  required bool shuffle,
  Random? random,
}) {
  final unique = <String, MusicTrack>{};
  for (final track in source) {
    if (track.id.isNotEmpty && track.audio.isNotEmpty) {
      unique[track.id] = track;
    }
  }
  unique[selected.id] = selected;
  final remaining = unique.values
      .where((track) => track.id != selected.id)
      .toList();
  if (shuffle) remaining.shuffle(random ?? Random());
  return [selected, ...remaining];
}

/// Filters a local collection by title, artist, or album and sorts a copy.
/// The source collection is never mutated, preserving custom playlist order.
List<MusicTrack> reorderMusicTracks({
  required Iterable<MusicTrack> tracks,
  required int oldIndex,
  required int newIndex,
}) {
  final result = List<MusicTrack>.from(tracks);
  if (oldIndex < 0 || oldIndex >= result.length ||
      newIndex < 0 || newIndex >= result.length || oldIndex == newIndex) {
    return result;
  }
  final track = result.removeAt(oldIndex);
  result.insert(newIndex, track);
  return result;
}

List<MusicTrack> removeUnplayableMusicTracks(Iterable<MusicTrack> tracks) =>
    tracks.where((track) => track.audio.trim().isNotEmpty).toList();

List<MusicTrack> removeDuplicateMusicTracks(Iterable<MusicTrack> tracks) {
  final seen = <String>{};
  final result = <MusicTrack>[];
  for (final track in tracks) {
    final fallback = '${track.audio.trim().toLowerCase()}|${track.title.trim().toLowerCase()}|${track.artist.trim().toLowerCase()}';
    final key = track.id.isNotEmpty ? 'id:${track.id}' : 'fallback:$fallback';
    if (seen.add(key)) result.add(track);
  }
  return result;
}

String buildM3uPlaylist(Iterable<MusicTrack> tracks) {
  final playable = tracks.where((track) => track.audio.trim().isNotEmpty);
  final lines = <String>['#EXTM3U'];
  for (final track in playable) {
    final title = track.title.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    final artist = track.artist.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    lines
      ..add('#EXTINF:${track.duration > 0 ? track.duration : -1},$artist - $title')
      ..add(track.audio.trim());
  }
  return lines.join('\n');
}

/// Parses extended M3U into playable online tracks. Local paths are ignored.
List<MusicTrack> parseM3uPlaylist(String raw) {
  final tracks = <MusicTrack>[];
  final seenUrls = <String>{};
  String? pendingTitle;
  var pendingDuration = 0;

  for (final sourceLine in raw.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'))) {
    final line = sourceLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF:')) {
      final comma = line.indexOf(',');
      if (comma < 0) {
        pendingTitle = null;
        pendingDuration = 0;
        continue;
      }
      pendingDuration = int.tryParse(line.substring(8, comma).trim()) ?? 0;
      pendingTitle = line.substring(comma + 1).trim();
      continue;
    }
    if (line.startsWith('#')) continue;

    final uri = Uri.tryParse(line);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      pendingTitle = null;
      pendingDuration = 0;
      continue;
    }
    final audio = uri.toString();
    if (!seenUrls.add(audio.toLowerCase())) {
      pendingTitle = null;
      pendingDuration = 0;
      continue;
    }

    var title = pendingTitle ?? '';
    var artist = '';
    final separator = title.indexOf(' - ');
    if (separator > 0) {
      artist = title.substring(0, separator).trim();
      title = title.substring(separator + 3).trim();
    }
    if (title.isEmpty) {
      final segment = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
      if (segment.isEmpty) {
        title = 'Без названия';
      } else {
        try {
          title = Uri.decodeComponent(segment);
        } on FormatException {
          title = segment;
        }
      }
    }
    tracks.add(MusicTrack(
      id: 'm3u:$audio',
      title: title,
      artist: artist.isEmpty ? 'Неизвестный исполнитель' : artist,
      album: '',
      image: '',
      audio: audio,
      license: '',
      shareUrl: '',
      duration: pendingDuration > 0 ? pendingDuration : 0,
    ));
    pendingTitle = null;
    pendingDuration = 0;
  }
  return tracks;
}

Set<String> togglePlaylistTrackSelection({
  required Iterable<String> selectedIds,
  required Iterable<MusicTrack> visibleTracks,
}) {
  final result = Set<String>.from(selectedIds);
  final visibleIds = visibleTracks.map((track) => track.id).toSet();
  if (visibleIds.isEmpty) return result;

  if (visibleIds.every(result.contains)) {
    result.removeAll(visibleIds);
  } else {
    result.addAll(visibleIds);
  }
  return result;
}

Set<String> invertPlaylistTrackSelection({
  required Iterable<String> selectedIds,
  required Iterable<MusicTrack> visibleTracks,
}) {
  final result = Set<String>.from(selectedIds);
  for (final track in visibleTracks) {
    if (!result.add(track.id)) result.remove(track.id);
  }
  return result;
}

List<MusicTrack> mergeMusicTracks({
  required Iterable<MusicTrack> existing,
  required Iterable<MusicTrack> incoming,
}) {
  final result = <MusicTrack>[];
  final seen = <String>{};
  for (final track in [...existing, ...incoming]) {
    final fallback = '${track.audio.trim().toLowerCase()}|${track.title.trim().toLowerCase()}|${track.artist.trim().toLowerCase()}';
    final key = track.id.isNotEmpty ? 'id:${track.id}' : 'fallback:$fallback';
    if (seen.add(key)) result.add(track);
  }
  return result;
}

List<MusicTrack> appendTracksToPlaybackQueue({
  required Iterable<MusicTrack> queue,
  required Iterable<MusicTrack> incoming,
  MusicTrack? currentTrack,
}) {
  final existing = queue.toList();
  if (existing.isEmpty && currentTrack != null) existing.add(currentTrack);
  return mergeMusicTracks(existing: existing, incoming: incoming);
}

({List<MusicTrack> source, List<MusicTrack> destination}) moveMusicTracksBetweenPlaylists({
  required Iterable<MusicTrack> source,
  required Iterable<MusicTrack> destination,
  required Set<String> selectedIds,
}) {
  final moving = source.where((track) => selectedIds.contains(track.id)).toList();
  final remaining = source.where((track) => !selectedIds.contains(track.id)).toList();
  return (
    source: remaining,
    destination: mergeMusicTracks(existing: destination, incoming: moving),
  );
}

String summarizePlaylist(Iterable<MusicTrack> tracks) {
  final items = tracks.toList();
  if (items.isEmpty) return 'Плейлист пуст';

  var totalSeconds = 0;
  final artists = <String>{};
  for (final track in items) {
    if (track.duration > 0) totalSeconds += track.duration;
    final artist = track.artist.trim();
    if (artist.isNotEmpty) artists.add(artist.toLowerCase());
  }

  final durationLabel = totalSeconds <= 0
      ? 'длительность неизвестна'
      : totalSeconds >= 3600
          ? '${totalSeconds ~/ 3600} ч ${(totalSeconds % 3600) ~/ 60} мин'
          : '${totalSeconds ~/ 60} мин';
  return '${items.length} композиций · $durationLabel · ${artists.length} исполнителей';
}

List<MapEntry<String, List<MusicTrack>>> filterAndSortPlaylists({
  required Map<String, List<MusicTrack>> playlists,
  required String query,
  required String sortMode,
}) {
  final normalizedQuery = query.trim().toLowerCase();
  final result = playlists.entries.where((entry) {
    if (normalizedQuery.isEmpty) return true;
    if (entry.key.toLowerCase().contains(normalizedQuery)) return true;
    return entry.value.any((track) =>
        track.title.toLowerCase().contains(normalizedQuery) ||
        track.artist.toLowerCase().contains(normalizedQuery) ||
        track.album.toLowerCase().contains(normalizedQuery));
  }).toList();

  switch (sortMode) {
    case 'nameAsc':
      result.sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
      break;
    case 'nameDesc':
      result.sort((a, b) => b.key.toLowerCase().compareTo(a.key.toLowerCase()));
      break;
    case 'tracksDesc':
      result.sort((a, b) {
        final byCount = b.value.length.compareTo(a.value.length);
        return byCount != 0 ? byCount : a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
      break;
    case 'tracksAsc':
      result.sort((a, b) {
        final byCount = a.value.length.compareTo(b.value.length);
        return byCount != 0 ? byCount : a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
      break;
    case 'durationDesc':
      int duration(List<MusicTrack> tracks) =>
          tracks.fold(0, (total, track) => total + (track.duration > 0 ? track.duration : 0));
      result.sort((a, b) {
        final byDuration = duration(b.value).compareTo(duration(a.value));
        return byDuration != 0 ? byDuration : a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
      break;
  }
  return result;
}


Map<String, dynamic> buildMusicOneBackup(Map<String, Object?> preferences) {
  final data = <String, Object?>{};
  for (final entry in preferences.entries) {
    if ((entry.key.startsWith('music_one_') || entry.key == 'jamendo_favorites') && entry.key != 'music_one_playback_session') {
      data[entry.key] = entry.value;
    }
  }
  return {'format': 'music-one-backup', 'version': 1, 'createdAt': DateTime.now().toUtc().toIso8601String(), 'data': data};
}

Map<String, Object?> parseMusicOneBackup(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map || decoded['format'] != 'music-one-backup' || decoded['version'] != 1 || decoded['data'] is! Map) {
    throw const FormatException('Неподдерживаемый формат резервной копии.');
  }
  final result = <String, Object?>{};
  for (final entry in Map<String, dynamic>.from(decoded['data'] as Map).entries) {
    if ((!entry.key.startsWith('music_one_') && entry.key != 'jamendo_favorites') || entry.key == 'music_one_playback_session') continue;
    final value = entry.value;
    if (value is String || value is bool || value is int || value is double || (value is List && value.every((item) => item is String))) {
      result[entry.key] = value;
    }
  }
  if (result.isEmpty) throw const FormatException('В резервной копии нет данных MUSIC ONE.');
  return result;
}
List<MusicTrack> filterAndSortLibraryTracks({
  required Iterable<MusicTrack> tracks,
  required String query,
  required String sortMode,
  String durationFilter = 'all',
  bool playableOnly = false,
  String genreFilter = 'all',
}) {
  final tokens = query.trim().toLowerCase().split(RegExp(r'\s+'))
    ..removeWhere((token) => token.isEmpty);
  final result = tracks.where((track) {
    final title = track.title.trim().toLowerCase();
    final artist = track.artist.trim().toLowerCase();
    final album = track.album.trim().toLowerCase();

    // Every search term must match. Field prefixes make large collections
    // easier to navigate without changing ordinary free-text search.
    for (final token in tokens) {
      final separator = token.indexOf(':');
      final field = separator > 0 ? token.substring(0, separator) : '';
      final value = separator > 0 ? token.substring(separator + 1) : token;
      if (value.isEmpty) continue;
      final matches = switch (field) {
        'title' => title.contains(value),
        'artist' => artist.contains(value),
        'album' => album.contains(value),
        _ => title.contains(value) || artist.contains(value) || album.contains(value),
      };
      if (!matches) return false;
    }

    if (playableOnly && track.audio.trim().isEmpty) return false;
    if (genreFilter != 'all' && !track.genres.any((genre) => genre.toLowerCase() == genreFilter.toLowerCase())) return false;
    switch (durationFilter) {
      case 'short':
        if (track.duration <= 0 || track.duration >= 180) return false;
        break;
      case 'medium':
        if (track.duration < 180 || track.duration >= 300) return false;
        break;
      case 'long':
        if (track.duration < 300) return false;
        break;
      case 'unknown':
        if (track.duration > 0) return false;
        break;
    }
    return true;
  }).toList();

  switch (sortMode) {
    case 'title':
      result.sort((a, b) =>
          a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      break;
    case 'artist':
      result.sort((a, b) =>
          a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
      break;
    case 'genre':
      result.sort((a, b) {
        final genreA = a.genres.isEmpty ? 'яяяя' : a.genres.first.toLowerCase();
        final genreB = b.genres.isEmpty ? 'яяяя' : b.genres.first.toLowerCase();
        final byGenre = genreA.compareTo(genreB);
        return byGenre != 0 ? byGenre : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
      break;
    case 'album':
      result.sort((a, b) {
        final byAlbum = a.album.toLowerCase().compareTo(b.album.toLowerCase());
        return byAlbum != 0
            ? byAlbum
            : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
      break;
    case 'duration':
      result.sort((a, b) => b.duration.compareTo(a.duration));
      break;
    case 'durationAsc':
      result.sort((a, b) {
        if (a.duration <= 0) return b.duration <= 0 ? 0 : 1;
        if (b.duration <= 0) return -1;
        return a.duration.compareTo(b.duration);
      });
      break;
  }
  return result;
}
