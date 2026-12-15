# MUSIC ONE

**MUSIC ONE** is a cross-platform music discovery and listening application built with **Flutter** for **Windows and Android**. It brings online music catalogues, audio playback, personal music collections, lyrics, music videos, and radio discovery into one unified interface.

> **Project status:** Active development. MUSIC ONE is not yet a finished production release. Some integrations depend on external providers, network access, or user-supplied API credentials.

## What MUSIC ONE is

MUSIC ONE is designed as one place to discover music and manage the listening experience. It has its own visual identity, navigation, catalogue layer, playback experience, and personal-library features.

## Main features

### Music discovery and catalogue
- Combined music discovery using the **Jamendo** and **Audius** catalogues.
- Browse popular and recent tracks and search for music.
- A shared catalogue layer keeps providers separate, so available results from one provider can remain usable if another provider is unavailable.
- Track source attribution and provider links are retained. Playback availability and rights depend on the provider and the individual upload.

### Audio player
- Online audio playback through the app's playback engine.
- Persistent mini-player and full-screen player.
- Playback queue, play/pause, track navigation, seeking, elapsed time, duration, and volume controls.
- Responsive player layout for desktop and compact window sizes.

### Lyrics
- Lyrics lookup through **LRCLIB**.
- Plain and synchronized lyrics when supplied by the source.
- Active-line tracking and scrolling for synchronized lyrics.

### Music videos
- Search for music videos using the **YouTube Data API v3**.
- Playback through the official YouTube embedded player.
- The user selects the matching video; the app does not download or re-host YouTube videos.
- Video search requires the user's own YouTube Data API key.

### Personal music library
- Favorites and playlists.
- Listening history.
- Recommendations and smart mixes.
- Offline-download functionality where the source and applicable rights permit it.
- Local persistence for supported library and playback data.

### Radio and accounts
- Radio discovery and station playback.
- Account and cloud-sync integration using **Supabase**, when configured with the required project credentials.
- Settings for appearance, language, playback, radio, backup, and data management.

## Technology

- **Flutter / Dart** — shared Windows and Android application.
- **Jamendo + Audius** — music catalogue providers.
- **LRCLIB** — lyrics.
- **YouTube Data API v3 + official embedded player** — music-video search and playback.
- **Supabase** — account and cloud-data integration.
- **media_kit** — audio playback.

## Platforms

| Platform | Current development status |
|---|---|
| Windows | Build and launch tested |
| Android | Debug APK build tested |
| iOS / macOS / Linux / Web | Not currently declared as supported release targets |

## Run locally

Install Flutter and the platform-specific build tools, then run these commands from the repository root:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

To run on a connected Android device:

```powershell
flutter devices
flutter run -d <device-id>
```

To build an Android debug APK:

```powershell
flutter build apk --debug
```

## Configuration

Some integrations require credentials supplied by the developer or user:
- YouTube video search requires a YouTube Data API v3 key.
- Supabase account and cloud-sync features require the project's Supabase configuration.

Never commit private API keys, passwords, signing keys, or other secrets to the repository.

## Licensing and content

MUSIC ONE is an application and catalogue interface; it does not claim ownership of third-party music, videos, lyrics, artwork, or radio streams. Content remains subject to the terms, licences, availability, and rights of its respective providers and uploaders. The app does not bypass provider restrictions or download/re-host YouTube videos.

## Development

The repository contains the active application source, catalogue integrations, player, personal-library functionality, tests, and platform projects. Features and release readiness may change as development continues.

---

**MUSIC ONE — discover music, listen, and keep your library together.**
