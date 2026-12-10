# MUSIC ONE

MUSIC ONE is a Flutter music discovery and streaming application for Windows and Android.

## Current 2.1 development

- Online track discovery through the Jamendo API.
- Search across tracks, artists, and albums.
- Home-page genre and mood shortcuts for pop, rock, electronic, hip-hop, jazz, chill, ambient, and classical discovery.
- Artist and album result pages that open their available tracks.
- Persistent favorites, listening history, playback queue, and appearance settings.
- Custom playlists: create and save playlists locally, add tracks from search/catalogue, play a whole playlist, and remove tracks.
- Personal recommendations based on selected genres and favorite Jamendo artists; add artists directly from the Artists search results.
- Desktop sidebar and compact bottom player, plus a mobile navigation layout.

## Music catalogue

The initial catalogue provider is [Jamendo](https://www.jamendo.com/), which focuses on independent music. This is not a mirror of Spotify or YouTube Music and does not provide their commercial catalogues. Track availability and permitted use depend on the individual track's licence and the provider's terms.

The Jamendo client identifier in the application is a public API identifier, not a user password or private access token.

## Run locally

Install Flutter, then from the project directory:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

For Android, connect an Android device or start an emulator and run:

```powershell
flutter run -d android
```

## Project structure

- `lib/main.dart` — application UI, Jamendo integration, and playback.
- `test/` — widget tests.
- `android/` — Android runner.
- `windows/` — Windows runner.

## Development notes

The `feature/music-one-2-1` branch contains the current catalogue expansion work. Existing playback, favorites, history, and settings are being preserved while the catalogue is expanded.
