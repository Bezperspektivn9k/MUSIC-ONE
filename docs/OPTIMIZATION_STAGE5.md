# MUSIC ONE — Stage 5 optimization

This stage focuses on bounded memory use, avoiding duplicate network work, and reducing repeated work during playback. It preserves the existing interface and user-visible features.

## Existing optimizations retained

- Jamendo catalogue responses use a bounded in-memory cache and share in-flight requests.
- MusicBrainz requests are serialized to respect the service rate limit, cached, and deduplicated while in flight.
- LRCLIB lyrics cache is limited to 200 valid records; expired and malformed entries are pruned.
- Synchronized lyrics are parsed and sorted once per track, then reused by the player.
- Offline downloads reuse completed local files and publish new files only after a streamed download completes successfully.
- The audio player's existing recovery, queue, and native playback settings are preserved.

## Changes in this stage

- Audius catalogue responses are cached for five minutes (two minutes for search), with a 48-entry limit.
- Identical concurrent Audius requests share one network request.
- YouTube video searches are cached for five minutes (up to 24 searches per player session), keyed by query and API key; concurrent duplicates share one request, reducing repeated Data API quota use.
- MusicBrainz metadata cache now removes expired entries and is limited to 64 responses.
- Active synchronized lyric-line lookup uses binary search over the sorted timestamps instead of scanning every line on each player update.

## Local validation

From the repository root:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

Also test on a physical Android device or emulator:

```powershell
flutter run -d <android-device-id>
```

## Manual regression checklist

- Open Home, Search, Library, Radio, and Profile; confirm layout and navigation are unchanged.
- Open catalogue shelves repeatedly and search the same Audius query twice; verify results remain consistent.
- Open artist metadata/discography and repeat the same search; confirm results still load normally.
- Play a track with synchronized lyrics; confirm the active line follows playback, including after seeking.
- Play, pause, resume, skip, and seek through multiple tracks; confirm queue and playback recovery remain stable.
- Download a permitted track twice; confirm the second request reuses the completed local file.
- Sign in, synchronize, sign out, and sign in again; confirm account isolation and cloud restore remain intact.

Do not treat this stage as complete until analysis, all automated tests, Windows launch, and Android regression checks pass locally.
