# MUSIC ONE

## Music-first redesign — total interface reinvention

This branch is a complete visual and screen-composition replacement for the previous MUSIC ONE concepts. It establishes a new identity: obsidian surfaces, warm-yellow accents, editorial typography, compact geometry, and a rebuilt navigation and playback experience.

### Rebuilt areas
- Overview and discovery home, with editorial feature, listening history, recommendations, and popular tracks.
- Search across tracks, artists, and albums, with refreshed result states and artist/album entry points.
- Personal collection, smart mixes, playlists, favorites, history, offline downloads, and blacklist.
- Profile identity, profile artwork, account status, and cloud synchronization.
- Control Room settings for language, theme, music preferences, interface, playback, radio, backup, and data.
- Global radio discovery and station cards.
- Persistent mini-player and full-screen player, including queue, lyrics, transport, seek, and volume.

### Preservation
The redesign retains the existing Jamendo catalogue integration, playback engine, track models, queue, local persistence, playlist import/export, listening history, offline download service, lyrics service, and Supabase account synchronization. No user data migration or deletion is part of this branch.

### Catalogue and music video sources
- Music discovery now combines Jamendo with the Audius open catalogue for trending tracks, latest releases, and track search.
- Audio discovery, latest releases, and track search go through a shared `MusicCatalogue` facade. Jamendo and Audius implement the same provider contract; one provider can fail without suppressing results from the other. Jamendo-specific artist, album, and genre endpoints remain behind a separate feature contract until equivalent providers are available.
- Track source attribution and provider links are retained. Availability, playback permissions, and licensing remain subject to the terms and rights attached to each provider and upload; the app does not claim that every user-uploaded track is rights-cleared.
- Music videos use the official YouTube embedded player. Search requires a YouTube Data API v3 key configured in the video panel. The user selects the exact matching result, and that choice is remembered per track; videos are embedded, not downloaded or re-hosted.
- MUSIC ONE uses its own product identity, navigation labels, and visual assets.


### Validation
Run locally from the project root:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

Then build Android separately:

```powershell
flutter build apk --release
```

Do not merge this branch into the default branch until both Windows and Android have been reviewed.
