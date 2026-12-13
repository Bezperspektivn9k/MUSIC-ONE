import 'package:flutter/widgets.dart';

import 'account_service.dart';
import 'audio_player.dart';
import 'app/music_one_app.dart';

export 'app/music_one_app.dart' show MusicOneApp;
export 'features/home/music_home_page.dart' show MusicHomePage, defaultAccent;
export 'features/player/song_screen.dart' show SongScreen;
export 'core/collections/music_collection_utils.dart';
export 'core/utils/sleep_timer.dart';
export 'music_track.dart' show MusicTrack, musicTracksFromJamendoRows;
export 'domain/entities/catalog_entities.dart' show MusicArtist, ArtistMusicInfo, MusicAlbum;
export 'data/catalogue/jamendo_service.dart' show JamendoService;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AccountService.initialize();
  initializeAudioEngine();
  runApp(const MusicOneApp());
}

