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
