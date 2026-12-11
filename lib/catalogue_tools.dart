import 'music_track.dart';
import 'offline_downloads.dart';

List<MusicTrack> filterAndSortCatalogueTracks(
  Iterable<MusicTrack> tracks, {
  bool playableOnly = false,
  bool downloadableOnly = false,
  String sortMode = 'relevance',
}) {
  final result = tracks.where((track) {
    if (playableOnly && track.audio.trim().isEmpty) return false;
    if (downloadableOnly && !canDownloadTrack(track)) return false;
    return true;
  }).toList();
  switch (sortMode) {
    case 'title':
      result.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      break;
    case 'artist':
      result.sort((a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
      break;
    case 'duration':
      result.sort((a, b) => a.duration.compareTo(b.duration));
      break;
    case 'duration_desc':
      result.sort((a, b) => b.duration.compareTo(a.duration));
      break;
  }
  return result;
}
