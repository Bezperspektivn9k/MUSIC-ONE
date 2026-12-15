import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/main.dart' show MusicOneApp, MusicTrack, MusicArtist, MusicAlbum, musicTracksFromJamendoRows, buildPlaybackQueue, filterAndSortLibraryTracks, reorderMusicTracks, buildMusicOneBackup, parseMusicOneBackup, parseSleepTimerMinutes, summarizePlaylist, togglePlaylistTrackSelection, invertPlaylistTrackSelection, mergeMusicTracks, moveMusicTracksBetweenPlaylists, appendTracksToPlaybackQueue, filterAndSortPlaylists, removeDuplicateMusicTracks, removeUnplayableMusicTracks, buildM3uPlaylist, parseM3uPlaylist;
import 'package:music_one/lyrics_service.dart';
import 'package:music_one/recommendation_service.dart';
import 'package:music_one/library_experience.dart';
import 'package:music_one/listening_history.dart';
import 'package:music_one/offline_downloads.dart' show canDownloadTrack;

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

  test('MusicTrack applies safe defaults to incomplete catalogue data', () {
    final track = MusicTrack.fromJson({
      'id': 77,
      'duration': 'not-a-number',
    });

    expect(track.id, '77');
    expect(track.title, 'Без названия');
    expect(track.artist, 'Неизвестный исполнитель');
    expect(track.album, isEmpty);
    expect(track.audio, isEmpty);
    expect(track.duration, 0);
  });

  test('MusicArtist handles missing optional image and name', () {
    final artist = MusicArtist.fromJson({'id': 9});

    expect(artist.id, '9');
    expect(artist.name, 'Неизвестный исполнитель');
    expect(artist.image, isEmpty);
  });

  test('MusicAlbum handles missing optional metadata', () {
    final album = MusicAlbum.fromJson({'id': 12});

    expect(album.id, '12');
    expect(album.name, 'Без названия');
    expect(album.artist, 'Неизвестный исполнитель');
    expect(album.image, isEmpty);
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

  test('Jamendo album response expands nested tracks and inherits album metadata', () {
    final tracks = musicTracksFromJamendoRows([
      {
        'id': 'album-1',
        'name': 'First Album',
        'artist_id': 'artist-9',
        'artist_name': 'Example Artist',
        'releasedate': '2025-01-02',
        'image': 'https://example.com/album.jpg',
        'tracks': [
          {
            'id': 'track-1',
            'name': 'Opening',
            'audio': 'https://example.com/one.mp3',
            'duration': '120',
          },
          {
            'id': 'track-2',
            'name': 'Closing',
            'audio': 'https://example.com/two.mp3',
            'duration': '180',
          },
        ],
      },
    ]);

    expect(tracks.map((track) => track.id).toList(), ['track-1', 'track-2']);
    expect(tracks.first.albumId, 'album-1');
    expect(tracks.first.album, 'First Album');
    expect(tracks.first.artistId, 'artist-9');
    expect(tracks.first.artist, 'Example Artist');
    expect(tracks.first.image, 'https://example.com/album.jpg');
    expect(tracks.last.duration, 180);
  });

  test('Jamendo artist parser fills missing artist metadata from the opened profile', () {
    final tracks = musicTracksFromJamendoRows([
      {
        'id': 'artist-track',
        'name': 'Track without artist credit',
        'artist_name': '',
        'audio': 'https://example.com/artist-track.mp3',
      },
    ], fallbackArtistName: 'Known Artist', fallbackArtistId: 'artist-42');

    expect(tracks.single.artist, 'Known Artist');
    expect(tracks.single.artistId, 'artist-42');
  });

  test('MusicTrack treats an empty artist name as missing metadata', () {
    final track = MusicTrack.fromJson({'id': 'empty-artist', 'artist_name': '   '});
    expect(track.artist, 'Неизвестный исполнитель');
  });

  test('Jamendo track parser still accepts flat track responses', () {
    final tracks = musicTracksFromJamendoRows([
      {
        'id': 'track-flat',
        'name': 'Standalone',
        'artist_name': 'Solo Artist',
        'audio': 'https://example.com/standalone.mp3',
      },
    ]);

    expect(tracks, hasLength(1));
    expect(tracks.single.id, 'track-flat');
    expect(tracks.single.title, 'Standalone');
    expect(tracks.single.artist, 'Solo Artist');
  });



  MusicTrack sampleTrack(String id) => MusicTrack(
        id: id,
        title: 'Track $id',
        artist: 'Artist',
        album: '',
        image: '',
        audio: 'https://example.com/$id.mp3',
        license: '',
        shareUrl: '',
        duration: 180,
      );

  test('playback queue keeps selected track first and removes duplicates', () {
    final first = sampleTrack('one');
    final second = sampleTrack('two');
    final third = sampleTrack('three');

    final queue = buildPlaybackQueue(
      source: [first, second, first, third],
      selected: second,
      shuffle: false,
    );

    expect(queue.map((track) => track.id).toList(), ['two', 'one', 'three']);
  });

  test('shuffled playback queue keeps selected track first and every track once', () {
    final tracks = [
      sampleTrack('one'),
      sampleTrack('two'),
      sampleTrack('three'),
      sampleTrack('four'),
    ];
    final queue = buildPlaybackQueue(
      source: tracks,
      selected: tracks[2],
      shuffle: true,
      random: Random(7),
    );

    expect(queue.first.id, 'three');
    expect(queue.map((track) => track.id).toSet(),
        {'one', 'two', 'three', 'four'});
    expect(queue.length, 4);
  });

  test('playback queue adds selected track when it is outside the source', () {
    final selected = sampleTrack('selected');
    final queue = buildPlaybackQueue(
      source: [sampleTrack('one')],
      selected: selected,
      shuffle: false,
    );

    expect(queue.map((track) => track.id).toList(), ['selected', 'one']);
  });

  test('playback queue excludes catalogue entries without playable audio', () {
    final unavailable = MusicTrack(
      id: 'unavailable',
      title: 'Unavailable',
      artist: 'Artist',
      album: '',
      image: '',
      audio: '',
      license: '',
      shareUrl: '',
      duration: 0,
    );
    final queue = buildPlaybackQueue(
      source: [sampleTrack('one'), unavailable],
      selected: sampleTrack('selected'),
      shuffle: false,
    );

    expect(queue.map((track) => track.id).toList(), ['selected', 'one']);
  });

  test('playlist reordering moves one track and preserves the original list', () {
    final tracks = [
      MusicTrack(id: 'a', title: 'A', artist: 'Artist', album: '', image: '', audio: 'https://example.com/a.mp3', license: '', shareUrl: '', duration: 60),
      MusicTrack(id: 'b', title: 'B', artist: 'Artist', album: '', image: '', audio: 'https://example.com/b.mp3', license: '', shareUrl: '', duration: 60),
      MusicTrack(id: 'c', title: 'C', artist: 'Artist', album: '', image: '', audio: 'https://example.com/c.mp3', license: '', shareUrl: '', duration: 60),
    ];

    final reordered = reorderMusicTracks(
      tracks: tracks,
      oldIndex: 0,
      newIndex: 2,
    );

    expect(reordered.map((track) => track.id).toList(), ['b', 'c', 'a']);
    expect(tracks.map((track) => track.id).toList(), ['a', 'b', 'c']);
  });

  test('playlist reorder helper safely ignores invalid indexes', () {
    final tracks = [
      MusicTrack(id: 'a', title: 'A', artist: 'Artist', album: '', image: '', audio: 'https://example.com/a.mp3', license: '', shareUrl: '', duration: 60),
    ];

    expect(
      reorderMusicTracks(tracks: tracks, oldIndex: 4, newIndex: 0)
          .map((track) => track.id).toList(),
      ['a'],
    );
  });

  test('library search matches title, artist, and album without changing source order', () {
    final tracks = [
      MusicTrack(id: 'b', title: 'Zulu', artist: 'North Star', album: 'Blue Hour', image: '', audio: 'https://example.com/b.mp3', license: '', shareUrl: '', duration: 120),
      MusicTrack(id: 'a', title: 'Afterglow', artist: 'Night Signal', album: 'City Lights', image: '', audio: 'https://example.com/a.mp3', license: '', shareUrl: '', duration: 240),
      MusicTrack(id: 'c', title: 'Quiet Road', artist: 'Another Artist', album: 'Night Drive', image: '', audio: 'https://example.com/c.mp3', license: '', shareUrl: '', duration: 180),
      MusicTrack(id: 'd', title: 'Nightfall', artist: 'Daylight', album: 'Dawn', image: '', audio: 'https://example.com/d.mp3', license: '', shareUrl: '', duration: 90),
    ];

    final filtered = filterAndSortLibraryTracks(
      tracks: tracks,
      query: 'night',
      sortMode: 'custom',
    );

    expect(filtered.map((track) => track.id).toList(), ['a', 'c', 'd']);
    expect(tracks.map((track) => track.id).toList(), ['b', 'a', 'c', 'd']);
  });

  test('library sorting supports title, artist, and longest duration', () {
    final tracks = [
      MusicTrack(id: 'b', title: 'Zulu', artist: 'North Star', album: '', image: '', audio: 'https://example.com/b.mp3', license: '', shareUrl: '', duration: 120),
      MusicTrack(id: 'a', title: 'Afterglow', artist: 'Night Signal', album: '', image: '', audio: 'https://example.com/a.mp3', license: '', shareUrl: '', duration: 240),
      MusicTrack(id: 'c', title: 'Quiet Road', artist: 'Another Artist', album: '', image: '', audio: 'https://example.com/c.mp3', license: '', shareUrl: '', duration: 180),
    ];

    expect(
      filterAndSortLibraryTracks(tracks: tracks, query: '', sortMode: 'title')
          .map((track) => track.id).toList(),
      ['a', 'c', 'b'],
    );
    expect(
      filterAndSortLibraryTracks(tracks: tracks, query: '', sortMode: 'artist')
          .map((track) => track.id).toList(),
      ['c', 'a', 'b'],
    );
    expect(
      filterAndSortLibraryTracks(tracks: tracks, query: '', sortMode: 'duration')
          .map((track) => track.id).toList(),
      ['a', 'c', 'b'],
    );
    expect(tracks.map((track) => track.id).toList(), ['b', 'a', 'c']);
  });

  test('library search supports multiple terms and field-specific prefixes', () {
    final tracks = [
      MusicTrack(id: 'one', title: 'Night Drive', artist: 'Signal', album: 'City Lights', image: '', audio: 'one.mp3', license: '', shareUrl: '', duration: 240),
      MusicTrack(id: 'two', title: 'City Road', artist: 'Night Signal', album: 'After Hours', image: '', audio: 'two.mp3', license: '', shareUrl: '', duration: 180),
      MusicTrack(id: 'three', title: 'Night Drive', artist: 'Other', album: 'City Lights', image: '', audio: 'three.mp3', license: '', shareUrl: '', duration: 200),
    ];

    expect(
      filterAndSortLibraryTracks(tracks: tracks, query: 'night city', sortMode: 'custom')
          .map((track) => track.id),
      ['one', 'two', 'three'],
    );
    expect(
      filterAndSortLibraryTracks(tracks: tracks, query: 'artist:night album:after', sortMode: 'custom')
          .map((track) => track.id),
      ['two'],
    );
    expect(
      filterAndSortLibraryTracks(tracks: tracks, query: 'title:night artist:other', sortMode: 'custom')
          .map((track) => track.id),
      ['three'],
    );
  });

  test('library sorting supports albums and shortest playable tracks first', () {
    final tracks = [
      MusicTrack(id: 'unknown', title: 'Unknown', artist: 'A', album: 'Zeta', image: '', audio: 'u.mp3', license: '', shareUrl: '', duration: 0),
      MusicTrack(id: 'long', title: 'Long', artist: 'A', album: 'Beta', image: '', audio: 'l.mp3', license: '', shareUrl: '', duration: 300),
      MusicTrack(id: 'short', title: 'Short', artist: 'A', album: 'Alpha', image: '', audio: 's.mp3', license: '', shareUrl: '', duration: 90),
      MusicTrack(id: 'medium', title: 'Medium', artist: 'A', album: 'Beta', image: '', audio: 'm.mp3', license: '', shareUrl: '', duration: 180),
    ];

    expect(
      filterAndSortLibraryTracks(tracks: tracks, query: '', sortMode: 'album')
          .map((track) => track.id),
      ['short', 'long', 'medium', 'unknown'],
    );
    expect(
      filterAndSortLibraryTracks(tracks: tracks, query: '', sortMode: 'durationAsc')
          .map((track) => track.id),
      ['short', 'medium', 'long', 'unknown'],
    );
    expect(tracks.map((track) => track.id), ['unknown', 'long', 'short', 'medium']);
  });

  test('synced lyrics parser sorts timestamps and handles fractional seconds', () {
    final lines = parseSyncedLyrics(
      '[00:02.5]Second line\n[00:01.25]First line\n[00:03.000]Third line',
    );

    expect(lines.map((line) => line.text).toList(),
        ['First line', 'Second line', 'Third line']);
    expect(lines[0].timestamp, const Duration(milliseconds: 1250));
    expect(lines[1].timestamp, const Duration(milliseconds: 2500));
    expect(activeLyricsLineIndex(lines, const Duration(seconds: 1)), -1);
    expect(activeLyricsLineIndex(lines, const Duration(milliseconds: 1300)), 0);
    expect(activeLyricsLineIndex(lines, const Duration(seconds: 3)), 2);
  });

  test('synced lyrics parser expands multiple timestamps for one lyric line', () {
    final lines = parseSyncedLyrics(
      '[00:02.5][00:01.25]Repeated line\n[00:04]Next line',
    );

    expect(lines.map((line) => line.text).toList(),
        ['Repeated line', 'Repeated line', 'Next line']);
    expect(lines.map((line) => line.timestamp).toList(), [
      const Duration(milliseconds: 1250),
      const Duration(milliseconds: 2500),
      const Duration(seconds: 4),
    ]);
  });

  test('karaoke timing estimates the active character within a timed line', () {
    final lines = parseSyncedLyrics(
      '[00:00.000]ABCDE\n[00:05.000]Next line',
    );

    expect(activeLyricsCharacterIndex(lines, Duration.zero), 0);
    expect(activeLyricsCharacterIndex(lines, const Duration(seconds: 1)), 1);
    expect(activeLyricsCharacterIndex(lines, const Duration(seconds: 3)), 3);
    expect(activeLyricsCharacterIndex(lines, const Duration(seconds: 5)), 0);
    expect(activeLyricsCharacterIndex(lines, const Duration(milliseconds: 500)), 0);
  });

  test('karaoke timing uses track duration for the final line', () {
    final lines = parseSyncedLyrics('[00:10.000]ABCDE');

    expect(
      activeLyricsCharacterIndex(
        lines,
        const Duration(seconds: 16),
        trackDuration: const Duration(seconds: 20),
      ),
      3,
    );
  });

  test('personal recommendations prioritize fresh favorite artists and diversify', () {
    MusicTrack makeTrack(String id, String artist) => MusicTrack(
      id: id,
      title: id,
      artist: artist,
      album: '',
      image: '',
      audio: 'https://example.com/$id.mp3',
      license: '',
      shareUrl: '',
      duration: 180,
    );

    final ranked = rankPersonalRecommendations(
      source: [
        makeTrack('heard-favorite', 'Favorite Artist'),
        makeTrack('favorite-one', 'Favorite Artist'),
        makeTrack('favorite-two', 'Favorite Artist'),
        makeTrack('favorite-three', 'Favorite Artist'),
        makeTrack('other-one', 'Other Artist'),
        makeTrack('duplicate', 'Other Artist'),
        makeTrack('duplicate', 'Other Artist'),
        const MusicTrack(id: 'unplayable', title: 'unplayable', artist: 'Favorite Artist', album: '', image: '', audio: '', license: '', shareUrl: '', duration: 180),
      ],
      preferredArtistNames: ['Favorite Artist'],
      excludedTrackIds: ['heard-favorite'],
      limit: 4,
      maxPerArtist: 2,
    );

    expect(ranked.take(2).map((track) => track.id).toList(),
        ['favorite-one', 'favorite-two']);
    expect(ranked.length, 4);
    expect(ranked.map((track) => track.id).toSet().length, 4);
  });

  test('personal recommendations boost selected genres and fresh discoveries', () {
    MusicTrack makeTrack(String id, List<String> genres) => MusicTrack(
      id: id,
      title: id,
      artist: 'Artist $id',
      album: '',
      genres: genres,
      image: '',
      audio: 'https://example.com/$id.mp3',
      license: '',
      shareUrl: '',
      duration: 180,
    );

    final ranked = rankPersonalRecommendations(
      source: [
        makeTrack('heard-rock', ['rock']),
        makeTrack('fresh-pop', ['pop']),
        makeTrack('fresh-rock', ['rock']),
      ],
      preferredArtistNames: const [],
      preferredGenres: ['rock'],
      excludedTrackIds: ['heard-rock'],
      limit: 3,
    );

    expect(ranked.first.id, 'fresh-rock');
    expect(ranked.last.id, 'heard-rock');
  });

  test('playlist summary reports duration and unique artists', () {
    final tracks = [
      sampleTrack('one'),
      MusicTrack(id: 'two', title: 'Track two', artist: 'Artist B', album: '', image: '', audio: 'https://example.com/two.mp3', license: '', shareUrl: '', duration: 120),
      MusicTrack(id: 'three', title: 'Track three', artist: ' artist ', album: '', image: '', audio: 'https://example.com/three.mp3', license: '', shareUrl: '', duration: 60),
    ];

    expect(summarizePlaylist(tracks), '3 композиций · 6 мин · 2 исполнителей');
    expect(summarizePlaylist([]), 'Плейлист пуст');
  });

  test('select all playlist tracks toggles only the visible tracks', () {
    final visible = [sampleTrack('visible-a'), sampleTrack('visible-b')];
    final selected = togglePlaylistTrackSelection(
      selectedIds: ['hidden-track'],
      visibleTracks: visible,
    );
    expect(selected, {'hidden-track', 'visible-a', 'visible-b'});

    final cleared = togglePlaylistTrackSelection(
      selectedIds: selected,
      visibleTracks: visible,
    );
    expect(cleared, {'hidden-track'});
  });

  test('select all playlist tracks handles an empty visible collection', () {
    expect(
      togglePlaylistTrackSelection(
        selectedIds: ['already-selected'],
        visibleTracks: const <MusicTrack>[],
      ),
      {'already-selected'},
    );
  });

  test('inverting visible playlist selection preserves hidden selected tracks', () {
    final tracks = [
      sampleTrack('visible-a'),
      sampleTrack('visible-b'),
      sampleTrack('visible-c'),
    ];
    final inverted = invertPlaylistTrackSelection(
      selectedIds: ['visible-a', 'hidden-track', 'visible-c'],
      visibleTracks: tracks,
    );
    expect(inverted, {'visible-b', 'hidden-track'});
  });

  test('inverting an empty visible collection leaves selection unchanged', () {
    expect(
      invertPlaylistTrackSelection(
        selectedIds: ['hidden-track'],
        visibleTracks: const <MusicTrack>[],
      ),
      {'hidden-track'},
    );
  });

  test('merging playlist tracks keeps existing order and removes duplicate IDs', () {
    final existing = [sampleTrack('first'), sampleTrack('shared')];
    final incoming = [sampleTrack('shared'), sampleTrack('last')];
    final merged = mergeMusicTracks(existing: existing, incoming: incoming);
    expect(merged.map((track) => track.id), ['first', 'shared', 'last']);
    expect(existing.map((track) => track.id), ['first', 'shared']);
    expect(incoming.map((track) => track.id), ['shared', 'last']);
  });

  test('moving selected tracks removes them from source and appends to destination', () {
    final source = [sampleTrack('one'), sampleTrack('move-a'), sampleTrack('two'), sampleTrack('move-b')];
    final destination = [sampleTrack('existing')];
    final result = moveMusicTracksBetweenPlaylists(
      source: source,
      destination: destination,
      selectedIds: {'move-a', 'move-b'},
    );
    expect(result.source.map((track) => track.id), ['one', 'two']);
    expect(result.destination.map((track) => track.id), ['existing', 'move-a', 'move-b']);
    expect(source.map((track) => track.id), ['one', 'move-a', 'two', 'move-b']);
    expect(destination.map((track) => track.id), ['existing']);
  });

  test('moving tracks does not duplicate items already in destination', () {
    final result = moveMusicTracksBetweenPlaylists(
      source: [sampleTrack('shared'), sampleTrack('new')],
      destination: [sampleTrack('shared')],
      selectedIds: {'shared', 'new'},
    );
    expect(result.source, isEmpty);
    expect(result.destination.map((track) => track.id), ['shared', 'new']);
  });

  test('moving an empty selection leaves both playlists unchanged', () {
    final source = [sampleTrack('source')];
    final destination = [sampleTrack('destination')];
    final result = moveMusicTracksBetweenPlaylists(
      source: source,
      destination: destination,
      selectedIds: {},
    );
    expect(result.source, source);
    expect(result.destination, destination);
  });

  test('merging tracks without IDs uses normalized metadata fallback', () {
    const first = MusicTrack(id: '', title: 'Night Drive', artist: 'Signal', album: '', image: '', audio: ' HTTPS://EXAMPLE.COM/a.mp3 ', license: '', shareUrl: '', duration: 120);
    const duplicate = MusicTrack(id: '', title: ' night drive ', artist: ' signal ', album: '', image: '', audio: 'https://example.com/a.mp3', license: '', shareUrl: '', duration: 120);
    final merged = mergeMusicTracks(existing: [first], incoming: [duplicate]);
    expect(merged, [first]);
  });

  test('library filters by duration and playable audio without mutating source', () {
    final tracks = [
      MusicTrack(id: 'short', title: 'Short', artist: 'A', album: '', image: '', audio: 'short.mp3', license: '', shareUrl: '', duration: 120),
      MusicTrack(id: 'medium', title: 'Medium', artist: 'B', album: '', image: '', audio: 'medium.mp3', license: '', shareUrl: '', duration: 240),
      MusicTrack(id: 'long', title: 'Long', artist: 'C', album: '', image: '', audio: 'long.mp3', license: '', shareUrl: '', duration: 360),
      MusicTrack(id: 'unknown', title: 'Unknown', artist: 'D', album: '', image: '', audio: '', license: '', shareUrl: '', duration: 0),
    ];

    expect(filterAndSortLibraryTracks(
      tracks: tracks, query: '', sortMode: 'custom', durationFilter: 'short',
    ).map((track) => track.id), ['short']);
    expect(filterAndSortLibraryTracks(
      tracks: tracks, query: '', sortMode: 'custom', durationFilter: 'medium',
    ).map((track) => track.id), ['medium']);
    expect(filterAndSortLibraryTracks(
      tracks: tracks, query: '', sortMode: 'custom', durationFilter: 'long',
    ).map((track) => track.id), ['long']);
    expect(filterAndSortLibraryTracks(
      tracks: tracks, query: '', sortMode: 'custom', durationFilter: 'unknown',
    ).map((track) => track.id), ['unknown']);
    expect(filterAndSortLibraryTracks(
      tracks: tracks, query: '', sortMode: 'custom', playableOnly: true,
    ).map((track) => track.id), ['short', 'medium', 'long']);
    expect(tracks.map((track) => track.id), ['short', 'medium', 'long', 'unknown']);
  });

  test('unplayable cleanup removes only tracks without an audio URL', () {
    final tracks = [
      sampleTrack('available'),
      const MusicTrack(
        id: 'missing',
        title: 'Missing audio',
        artist: 'Artist',
        album: '',
        image: '',
        audio: '  ',
        license: '',
        shareUrl: '',
        duration: 90,
      ),
    ];
    expect(removeUnplayableMusicTracks(tracks).map((track) => track.id),
        ['available']);
    expect(tracks.length, 2);
  });

  test('duplicate cleanup keeps the first occurrence and preserves order', () {
    final tracks = [
      sampleTrack('one'),
      sampleTrack('two'),
      sampleTrack('one'),
      sampleTrack('three'),
    ];
    expect(removeDuplicateMusicTracks(tracks).map((track) => track.id),
        ['one', 'two', 'three']);
    expect(tracks.length, 4);
  });

  test('M3U export includes playable URLs and safe metadata only', () {
    final content = buildM3uPlaylist([
      MusicTrack(id: 'a', title: 'Night\nDrive', artist: 'Artist', album: '', image: '', audio: 'https://example.com/a.mp3', license: '', shareUrl: '', duration: 245),
      MusicTrack(id: 'b', title: 'Unavailable', artist: 'Artist', album: '', image: '', audio: '', license: '', shareUrl: '', duration: 0),
    ]);
    expect(content, contains('#EXTM3U'));
    expect(content, contains('#EXTINF:245,Artist - Night Drive'));
    expect(content, contains('https://example.com/a.mp3'));
    expect(content, isNot(contains('Unavailable')));
  });

  test('M3U export returns a valid empty header when no track is playable', () {
    expect(
      buildM3uPlaylist([
        const MusicTrack(
          id: 'no-audio',
          title: 'No audio',
          artist: 'Artist',
          album: '',
          image: '',
          audio: '',
          license: '',
          shareUrl: '',
          duration: 0,
        ),
      ]),
      '#EXTM3U',
    );
  });

  test('sleep timer accepts custom durations from 1 to 720 minutes', () {
    expect(parseSleepTimerMinutes('1'), 1);
    expect(parseSleepTimerMinutes(' 75 '), 75);
    expect(parseSleepTimerMinutes('720'), 720);
  });

  test('sleep timer rejects invalid custom durations', () {
    expect(parseSleepTimerMinutes('0'), isNull);
    expect(parseSleepTimerMinutes('-5'), isNull);
    expect(parseSleepTimerMinutes('721'), isNull);
    expect(parseSleepTimerMinutes('one hour'), isNull);
    expect(parseSleepTimerMinutes(''), isNull);
  });

  test('backup includes MUSIC ONE preferences but excludes playback session and foreign keys', () {
    final backup = buildMusicOneBackup({
      'jamendo_favorites': ['track-a', 'track-b'],
      'music_one_volume': 65,
      'music_one_playback_session': '{"positionMs":1200}',
      'other_app_setting': true,
    });

    expect(backup['format'], 'music-one-backup');
    final data = Map<String, dynamic>.from(backup['data'] as Map);
    expect(data['jamendo_favorites'], ['track-a', 'track-b']);
    expect(data['music_one_volume'], 65);
    expect(data.containsKey('music_one_playback_session'), isFalse);
    expect(data.containsKey('other_app_setting'), isFalse);
  });

  test('backup parser restores supported values and ignores unsafe keys', () {
    final backup = buildMusicOneBackup({
      'jamendo_favorites': ['track-a'],
      'music_one_theme': 'Graphite',
      'unrelated': 'ignored',
    });
    final restored = parseMusicOneBackup(jsonEncode(backup));

    expect(restored['jamendo_favorites'], ['track-a']);
    expect(restored['music_one_theme'], 'Graphite');
    expect(restored.containsKey('unrelated'), isFalse);
  });

  test('backup parser rejects unknown format and empty backups', () {
    expect(() => parseMusicOneBackup('{"format":"other","version":1,"data":{}}'), throwsFormatException);
    expect(() => parseMusicOneBackup('{"format":"music-one-backup","version":1,"data":{}}'), throwsFormatException);
  });
  test('playlist manager searches playlist names case-insensitively', () {
    final playlists = <String, List<MusicTrack>>{
      'Night Drive': [sampleTrack('one')],
      'Morning Mix': [sampleTrack('two')],
    };
    final result = filterAndSortPlaylists(
      playlists: playlists,
      query: 'NIGHT',
      sortMode: 'custom',
    );
    expect(result.map((entry) => entry.key), ['Night Drive']);
  });

  test('playlist manager searches track title, artist, and album', () {
    final playlists = <String, List<MusicTrack>>{
      'First': [
        MusicTrack(id: 'a', title: 'Blue Hour', artist: 'Signal', album: 'Afterglow', image: '', audio: 'a.mp3', license: '', shareUrl: '', duration: 120),
      ],
      'Second': [sampleTrack('b')],
    };
    expect(filterAndSortPlaylists(playlists: playlists, query: 'signal', sortMode: 'custom').map((e) => e.key), ['First']);
    expect(filterAndSortPlaylists(playlists: playlists, query: 'afterglow', sortMode: 'custom').map((e) => e.key), ['First']);
  });

  test('playlist manager sorts by name and track count without mutating source', () {
    final playlists = <String, List<MusicTrack>>{
      'Zulu': [sampleTrack('a')],
      'Alpha': [sampleTrack('b'), sampleTrack('c'), sampleTrack('d')],
      'Middle': [sampleTrack('e'), sampleTrack('f')],
    };
    expect(filterAndSortPlaylists(playlists: playlists, query: '', sortMode: 'nameAsc').map((e) => e.key), ['Alpha', 'Middle', 'Zulu']);
    expect(filterAndSortPlaylists(playlists: playlists, query: '', sortMode: 'tracksDesc').map((e) => e.key), ['Alpha', 'Middle', 'Zulu']);
    expect(playlists.keys.toList(), ['Zulu', 'Alpha', 'Middle']);
  });

  test('playlist manager sorts by shortest collection first and supports empty results', () {
    final playlists = <String, List<MusicTrack>>{
      'Long': [sampleTrack('a'), sampleTrack('b')],
      'Short': [sampleTrack('c')],
    };
    expect(filterAndSortPlaylists(playlists: playlists, query: '', sortMode: 'tracksAsc').map((e) => e.key), ['Short', 'Long']);
    expect(filterAndSortPlaylists(playlists: playlists, query: 'missing', sortMode: 'custom'), isEmpty);
  });

  test('playlist manager sorts by total known listening duration', () {
    final playlists = <String, List<MusicTrack>>{
      'Brief': [sampleTrack('a')],
      'Extended': [
        MusicTrack(id: 'b', title: 'Long one', artist: 'A', album: '', image: '', audio: 'b.mp3', license: '', shareUrl: '', duration: 900),
        MusicTrack(id: 'c', title: 'Long two', artist: 'A', album: '', image: '', audio: 'c.mp3', license: '', shareUrl: '', duration: 600),
      ],
    };
    expect(
      filterAndSortPlaylists(playlists: playlists, query: '', sortMode: 'durationDesc').map((entry) => entry.key),
      ['Extended', 'Brief'],
    );
  });

  test('batch queue append preserves the current track and adds unique selected tracks', () {
    final current = sampleTrack('current');
    final existing = sampleTrack('already-queued');
    final incoming = [
      sampleTrack('already-queued'),
      sampleTrack('new-a'),
      sampleTrack('new-b'),
    ];

    final result = appendTracksToPlaybackQueue(
      queue: [existing],
      incoming: incoming,
      currentTrack: current,
    );

    expect(result.map((track) => track.id),
        ['already-queued', 'new-a', 'new-b']);
  });

  test('batch queue append seeds an empty queue with the current track', () {
    final current = sampleTrack('current');
    final result = appendTracksToPlaybackQueue(
      queue: const <MusicTrack>[],
      incoming: [sampleTrack('next')],
      currentTrack: current,
    );

    expect(result.map((track) => track.id), ['current', 'next']);
  });

  test('batch queue append handles an empty selection without changing queue', () {
    final current = sampleTrack('current');
    final result = appendTracksToPlaybackQueue(
      queue: [current],
      incoming: const <MusicTrack>[],
      currentTrack: current,
    );

    expect(result.map((track) => track.id), ['current']);
  });

  test('M3U parser reads extended metadata and HTTP audio URLs', () {
    final tracks = parseM3uPlaylist(
      '\uFEFF#EXTM3U\n#EXTINF:245,Signal - Night Drive\nhttps://cdn.example.com/night.mp3\n',
    );
    expect(tracks, hasLength(1));
    expect(tracks.single.title, 'Night Drive');
    expect(tracks.single.artist, 'Signal');
    expect(tracks.single.duration, 245);
    expect(tracks.single.audio, 'https://cdn.example.com/night.mp3');
    expect(tracks.single.id, 'm3u:https://cdn.example.com/night.mp3');
  });

  test('M3U parser ignores local paths, unsupported schemes and duplicate URLs', () {
    final tracks = parseM3uPlaylist(
      '#EXTM3U\n'
      '#EXTINF:90,Artist - First\nhttps://cdn.example.com/a.mp3\n'
      'C:\\Music\\local.mp3\n'
      'file:///music/local.mp3\n'
      'ftp://cdn.example.com/ignored.mp3\n'
      '#EXTINF:90,Artist - Duplicate\nhttps://CDN.example.com/a.mp3\n',
    );
    expect(tracks, hasLength(1));
    expect(tracks.single.title, 'First');
  });

  test('M3U parser falls back to a URL filename when EXTINF is absent', () {
    final tracks = parseM3uPlaylist(
      '#EXTM3U\n# comment\nhttps://cdn.example.com/Quiet%20Road.mp3\n',
    );
    expect(tracks, hasLength(1));
    expect(tracks.single.title, 'Quiet Road.mp3');
    expect(tracks.single.artist, 'Неизвестный исполнитель');
    expect(tracks.single.duration, 0);
  });

  testWidgets('MUSIC ONE starts successfully', (WidgetTester tester) async {
    await tester.pumpWidget(const MusicOneApp());

    expect(find.byType(MaterialApp), findsOneWidget);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'MUSIC ONE');
    expect(find.byType(Scaffold), findsWidgets);
  });
  test('smart mixes are derived locally and omit removed or empty collections', () {
    final mixes = buildSmartMixes(
      favorites: [sampleTrack('fav')],
      recent: [sampleTrack('recent')],
      playlists: const [],
      recommendations: const [],
    );
    final ids = mixes.map((mix) => mix.id).toList();
    expect(ids, contains('fresh_favorites'));
    expect(ids, contains('artist_radio'));
    expect(ids, isNot(contains('library_flow')));
    expect(ids, isNot(contains('quick_listen')));
    expect(mixes.every((mix) => mix.tracks.isNotEmpty), isTrue);
  });

  test('smart deep listening mix respects the five-minute duration boundary', () {
    MusicTrack make(String id, int seconds) => MusicTrack(id: id, title: id, artist: id, album: '', image: '', audio: 'https://example.com/$id.mp3', license: '', shareUrl: '', duration: seconds);
    final mixes = buildSmartMixes(favorites: [make('short', 179), make('medium', 240), make('long', 300)], recent: const [], playlists: const [], recommendations: const []);
    expect(mixes.map((mix) => mix.id), isNot(contains('quick_listen')));
    expect(mixes.map((mix) => mix.id), isNot(contains('library_flow')));
    expect(mixes.firstWhere((mix) => mix.id == 'deep_listen').tracks.map((track) => track.id), ['long']);
  });

  test('library insights deduplicate tracks and rank artists', () {
    final a = sampleTrack('a');
    final b = MusicTrack(id: 'b', title: 'B', artist: 'Artist B', album: 'Album', image: '', audio: 'https://example.com/b.mp3', license: '', shareUrl: '', duration: 300);
    final c = MusicTrack(id: 'c', title: 'C', artist: 'Artist B', album: 'Album 2', image: '', audio: 'https://example.com/c.mp3', license: '', shareUrl: '', duration: 120);
    final insights = buildLibraryInsights(favorites: [a, b], recent: [a, c], playlists: [b]);
    expect(insights.uniqueTracks, 3);
    expect(insights.playableTracks, 3);
    expect(insights.uniqueArtists, 2);
    expect(insights.uniqueAlbums, 2);
    expect(insights.knownDurationSeconds, 600);
    expect(insights.topArtists.first.name, 'Artist B');
    expect(insights.longestTrack?.id, 'b');
  });

  test('listening summary counts daily activity, streaks and top tracks', () {
    final now = DateTime.utc(2026, 12, 11, 12);
    final trackA = sampleTrack('a');
    final trackB = MusicTrack(id: 'b', title: 'Track B', artist: 'Artist B', album: '', image: '', audio: 'https://example.com/b.mp3', license: '', shareUrl: '', duration: 180);
    final events = [
      ListeningEvent(track: trackA, playedAt: DateTime.utc(2026, 12, 11, 10)),
      ListeningEvent(track: trackA, playedAt: DateTime.utc(2026, 12, 11, 9)),
      ListeningEvent(track: trackB, playedAt: DateTime.utc(2026, 12, 10, 9)),
      ListeningEvent(track: trackA, playedAt: DateTime.utc(2026, 12, 9, 9)),
    ];
    final summary = buildListeningSummary(events, now: now);
    expect(summary.totalPlays, 4);
    expect(summary.playsLastSevenDays, 4);
    expect(summary.currentStreak, 3);
    expect(summary.bestStreak, 3);
    expect(summary.activeDays, 3);
    expect(summary.topTracks.first.track.id, 'a');
    expect(summary.topTracks.first.plays, 3);
    expect(summary.lastSevenDays.last.plays, 2);
  });

  test('listening summary starts current streak from yesterday if today is quiet', () {
    final events = [
      ListeningEvent(track: sampleTrack('a'), playedAt: DateTime.utc(2026, 12, 10, 10)),
      ListeningEvent(track: sampleTrack('b'), playedAt: DateTime.utc(2026, 12, 9, 10)),
      ListeningEvent(track: sampleTrack('c'), playedAt: DateTime.utc(2026, 12, 7, 10)),
    ];
    final summary = buildListeningSummary(events, now: DateTime.utc(2026, 12, 11, 12));
    expect(summary.currentStreak, 2);
    expect(summary.bestStreak, 2);
  });

  test('listening history serialization round trips and ignores malformed records', () {
    final event = ListeningEvent(track: sampleTrack('roundtrip'), playedAt: DateTime.utc(2026, 12, 11, 8));
    final raw = jsonEncode([event.toJson(), {'track': 'broken'}, {'track': sampleTrack('bad').toJson(), 'playedAt': 'not-a-date'}]);
    final decoded = decodeListeningHistory(raw);
    expect(decoded, hasLength(1));
    expect(decoded.single.track.id, 'roundtrip');
    expect(decoded.single.playedAt, event.playedAt);
  });

  test('listening history is limited to the most recent events', () {
    final events = List.generate(8, (index) => ListeningEvent(
      track: sampleTrack('$index'),
      playedAt: DateTime.utc(2026, 12, 1).add(Duration(days: index)),
    ));
    final summary = buildListeningSummary(events, now: DateTime.utc(2026, 12, 11), historyLimit: 3);
    expect(summary.totalPlays, 3);
    expect(summary.lastPlayedAt, events.last.playedAt);
  });


  test('lyrics cache removes expired, malformed, and oldest overflow entries', () {
    final now = DateTime.utc(2026, 12, 11);
    String record(DateTime savedAt, {bool notFound = false}) =>
        jsonEncode({'savedAt': savedAt.toIso8601String(), 'notFound': notFound});

    final cache = <String, String>{
      'music_one_lyrics_cache_expired_positive': record(now.subtract(const Duration(days: 31))),
      'music_one_lyrics_cache_expired_miss': record(now.subtract(const Duration(days: 2)), notFound: true),
      'music_one_lyrics_cache_malformed': 'not-json',
      'music_one_lyrics_cache_oldest': record(now.subtract(const Duration(days: 2))),
      'music_one_lyrics_cache_newer': record(now.subtract(const Duration(days: 1))),
      'music_one_lyrics_cache_fresh': record(now),
    };

    final removed = lyricsCacheKeysToRemove(cache, now: now, maxEntries: 2).toSet();
    expect(removed, {
      'music_one_lyrics_cache_expired_positive',
      'music_one_lyrics_cache_expired_miss',
      'music_one_lyrics_cache_malformed',
      'music_one_lyrics_cache_oldest',
    });
  });

  test('offline downloads require explicit permission and an HTTPS URL', () {
    MusicTrack downloadable({required String url, required bool allowed, required bool known}) =>
        MusicTrack(
          id: 'download-test',
          title: 'Download test',
          artist: 'Artist',
          album: '',
          image: '',
          audio: '',
          license: '',
          shareUrl: '',
          duration: 120,
          downloadUrl: url,
          downloadAllowed: allowed,
          downloadPermissionKnown: known,
        );

    expect(canDownloadTrack(downloadable(url: 'https://example.com/audio.mp3', allowed: true, known: true)), isTrue);
    expect(canDownloadTrack(downloadable(url: 'https://example.com/audio.mp3', allowed: false, known: true)), isFalse);
    expect(canDownloadTrack(downloadable(url: 'https://example.com/audio.mp3', allowed: true, known: false)), isFalse);
    expect(canDownloadTrack(downloadable(url: 'http://example.com/audio.mp3', allowed: true, known: true)), isFalse);
  });

}
