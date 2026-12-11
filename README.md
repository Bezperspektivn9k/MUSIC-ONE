# MUSIC ONE

## Current 2.30 release design stage

- Reworked the visual language around deep graphite and midnight-blue surfaces, layered gradients, crisp typography, and the user's customizable accent.
- Refined global cards, dialogs, inputs, chips, navigation, and bottom sheets for a consistent premium finish.
- Updated the desktop shell, header, featured listening card, and floating mini-player while retaining desktop/mobile navigation behavior.
- Preserved playback, radio, lyrics, queue, library, offline downloads, recommendations, profile, settings, and account flows.
- Added a release-readiness checklist; final packaging and platform-specific checks remain to be completed after local verification.

## Current 2.26 development

- Track metadata now retains Jamendo artist and album IDs, allowing catalogue navigation to resolve the exact artist or album instead of relying only on display names.
- Artist names shown below tracks are clickable and open the artist catalogue page with its available tracks and follow action.
- Album names shown below tracks are clickable and open the matching album page with its track list.
- If an older or incomplete track record has no catalogue ID, navigation attempts an exact name match and explains when the page cannot be found.


## Current 2.25 development

- Artist and album search results now open contextual catalogue detail headers with artwork and identifying metadata.
- Artist detail pages expose the existing follow/favorite-artist action and reflect its saved state.
- Detail headers sit above the current artist/album track list, so the existing play, shuffle, queue and Favorites batch actions work with the complete loaded collection.
- Starting a new text search clears the previous detail context.


## Current 2.24 development

- Catalogue search results now support batch playback, shuffled playback, adding all playable results to the queue, and adding the whole visible result set to Favorites.
- Batch actions respect the current catalogue filters and sorting, ignore entries without playable audio, and avoid duplicate queue or Favorites entries.
- Queue updates preserve the existing playback order and current track; Favorites are saved through the existing local persistence.


MUSIC ONE is a Flutter music discovery and streaming application for Windows and Android.

## Core catalogue and library

- Online track discovery through the Jamendo API.
- Search across tracks, artists, and albums.
- Home-page genre and mood shortcuts for pop, rock, electronic, hip-hop, jazz, chill, ambient, and classical discovery.
- Artist and album result pages that open their available tracks.
- Persistent favorites, listening history, playback queue, and appearance settings.
- Custom playlists: create and save playlists locally, add tracks from search/catalogue, play a whole playlist, and remove tracks.
- Personal recommendations based on selected genres and favorite Jamendo artists; add artists directly from the Artists search results.
- Desktop sidebar and compact bottom player, plus a mobile navigation layout.

## Current 2.2 development

- Playback session is saved locally: the current track, queue order, playback position, shuffle, and repeat mode are restored on the next launch.
- Playback session is periodically saved while listening and flushed when the app enters the background.
- The full-screen player includes a sleep timer (15, 30, 45, 60, or 90 minutes) and a queue-clear action that keeps the current track.
- Tracks can be added to the end of the queue or inserted immediately after the current track. Shuffle mode creates a randomized play order without randomly repeating the same queued tracks.
- Adding a track to a playlist can create the first playlist on the spot; the playlist picker also offers a create-new action, so users do not need to leave the current catalogue screen.
- Playlists can be exported as portable MUSIC ONE JSON and imported on another installation; imported tracks are deduplicated and name collisions are handled automatically.
- Existing playlists can be duplicated without losing their track order, and tracks can be moved up or down within a playlist.
- The recently played list is available in the Library and can be played as a queue or cleared independently.
- Track details expose the album, duration, Jamendo licence information, and a copyable source-page link.
- Search requests ignore outdated responses so slower previous queries cannot overwrite newer results.
- The home page now includes a dedicated search entry, a personalized-discovery onboarding prompt, and direct play/shuffle actions for recommendation, recent, personal mix, popular, and favorites shelves.
- The featured track card toggles the current track instead of restarting it and shows live playback progress.
- Home track cards and quick tiles toggle play/pause when the selected track is already active.
- Home cover cards expose quick actions to play next, enqueue, favorite, or inspect track information.
- Desktop navigation supports a collapsible icon-only sidebar; the setting is persisted and can be changed from the Interface settings.
- Home shelf headings adapt to narrow window widths to avoid horizontal overflow.
- The persistent mini-player switches to a compact previous/play/next layout on narrow screens and keeps the full desktop controls when space permits.
- Full-screen player display preferences are remembered between launches.
- The local profile has an editable display name and a personalized home greeting; its summary focuses on favorites and custom playlists rather than technical playback-launch counts.
- Catalogue search remembers the eight most recent successful queries across tracks, artists, and albums; saved queries can be reused with one tap or cleared.
- Personal recommendation refreshes and popular-catalogue reloads ignore stale responses, preventing slower requests from replacing newer selections.
- Personalized discovery now prioritizes tracks that are not already in listening history or favorites, while falling back to the full taste-based selection if no fresh tracks are available.
- The personalized recommendation shelf has a manual refresh action.
- Playback supports both repeat-current-track and repeat-entire-queue modes; the modes are mutually exclusive and saved in the playback session.
- The full-screen player exposes separate controls for repeating the current track or the entire queue, alongside the mini-player and playback settings.
- Favorite artist chips in Settings can be opened to browse that artist's available tracks directly.
- Playlist deletion and listening-history clearing ask for confirmation to prevent accidental data loss; clearing history also explains that favorites and playlists are unaffected.
- Added defensive model tests for incomplete Jamendo track, artist, and album metadata.
- Profile shortcuts open listening history, favorites, and the user's playlist collection directly in the Library.
- Favorites, history, and custom playlists can each be started in shuffled order from the Library.

## Current 2.3 development

- The full-screen player can load plain or time-synchronized lyrics from LRCLIB using the track title, artist, album, and duration when available.
- Synchronized lyrics highlight the current line and follow playback; plain-text lyrics remain readable when timing data is unavailable.
- Lyrics responses are cached locally to reduce repeat requests. Missing results are cached for a shorter period, and the player offers a manual retry.
- Lyrics are matched against the exact track title and artist after the signature lookup, avoiding display of unrelated search results.
- Personal recommendations now rank tracks by listening freshness and favorite-artist affinity, remove duplicate/unplayable entries, and limit repeated artists in the first part of the shelf.
- Added unit tests for LRC timestamp parsing, active-line selection, recommendation ranking, and artist diversity.
- The LRC parser expands repeated timestamps on a single lyric line, preserving correct karaoke timing for common multi-tag LRC files.

Lyrics availability depends on LRCLIB's community catalogue; some tracks will not have lyrics. LRCLIB requests identify the MUSIC ONE client and use local caching to respect service rate limits.

## Current 2.4 development

- Added a dedicated quick-access playback queue sheet from the persistent mini-player on desktop and mobile.
- The queue sheet shows the current track and upcoming tracks, supports drag-and-drop reordering, direct track selection, and removing upcoming tracks.
- The clear action removes upcoming tracks while preserving the currently playing track; an empty-queue state explains how to add tracks.
- Queue edits continue to use the existing playback-session persistence, so the updated order is saved and restored on the next launch.

## Current 2.5 development

- Added instant search inside favorites, listening history, and individual playlists; matches track title, artist, and album.
- Added collection sorting by original order, title, artist, or longest duration. Sorting works on a copy and never changes the saved playlist order.
- Play-all and shuffle actions use the currently filtered and sorted results, so a focused search can be played as its own collection.
- Added unit coverage for collection filtering, sorting, and preserving the original order.

## Current 2.6 development

- Custom playlists can be reordered directly by dragging tracks when the collection is in its saved order.
- Multi-select mode supports removing several tracks from a playlist in one action.
- Playlist reordering is saved locally and also updates the playback queue when it mirrors that playlist.
- Drag sorting is disabled while a search filter or alternate sort order is active, preventing accidental changes to the saved order.
- Added unit tests for safe playlist reordering and source-list preservation.


## Current 2.19 development

- Added M3U and M3U8 playlist import from files. Extended M3U metadata restores track title, artist, and duration when present.
- Added M3U file export alongside the existing clipboard export.
- Imported playlists accept only HTTP/HTTPS audio streams, skip local paths and unsupported schemes, and ignore duplicate stream URLs.
- Added parser tests for metadata, UTF-8 BOM, duplicate URLs, unsupported entries, and filename fallback.

## Current 2.18 development

- Playlist multi-select now supports starting playback from only the selected, playable tracks; the selected subset becomes the playback queue and respects shuffle mode.
- Selected tracks can be appended to the playback queue in one action, preserving the current track and existing queue order while avoiding duplicates.
- Added regression tests for batch queue append, current-track preservation, duplicate prevention, and empty selections.

## Current 2.17 development

- Added search across custom playlist names, track titles, artists, and albums in the Library playlist manager.
- Added playlist sorting by saved order, name ascending/descending, track count, and total known listening duration. Sorting works on a copy and never changes saved playlist order.
- Added visible/total playlist counts, a clear-search action, and a helpful no-results state.
- Added regression tests for playlist search, sorting, empty results, and source-order preservation.

## Current 2.16 development

- Removed the playback-launch counter from the Profile page; favorites and custom playlist counts remain as the useful collection summary.
- The playback counter remains available in Settings under Statistics & Data, separate from the personal profile.

## Current 2.15 development

- Selected tracks can be moved from one custom playlist to another with a confirmation step; the source and destination are saved together.
- Moving tracks preserves source order, appends only missing tracks to the destination, and avoids duplicate entries.
- Added regression tests for move behavior, duplicate handling, and source/destination immutability.

## Current 2.14 development

- Multi-select playlist actions can copy selected tracks into another custom playlist without changing the source playlist.
- Selected tracks can be added to Favorites in one operation; existing favorites are not duplicated.
- Added visible-selection inversion, preserving selected tracks hidden by the current search filter.
- Shared playlist merging preserves the destination order and appends only tracks that are not already present.
- Added regression coverage for selection inversion, hidden selections, duplicate-safe playlist merging, and source-list immutability.

## Current 2.13 development

- Library search now supports multiple required terms, so searches such as `night city` can match across title, artist, and album metadata.
- Added field-specific search prefixes: `title:`, `artist:`, and `album:` for precise collection searches.
- Added album-name sorting with title as a deterministic secondary order, plus shortest-first duration sorting that keeps unknown durations at the end.
- Search and sort continue to operate on copies, preserving the saved order of playlists.
- Added regression tests for multi-term search, field-specific matching, album sorting, and duration sorting.

## Current 2.12 development

- Added advanced Library filters for short, medium, long, and unknown track durations.
- Added a playable-only filter and a live visible/total track count; filtering is applied to playback and shuffle actions without changing saved playlist order.
- Added duplicate cleanup for custom playlists, preserving the first occurrence and the remaining track order. If the playback queue mirrors that playlist, it is updated safely too.
- Added a separate cleanup action for tracks without an audio URL, with confirmation and safe playback-queue synchronization.
- Added M3U playlist export to the clipboard alongside the existing portable MUSIC ONE JSON export. M3U includes only tracks with an audio URL and sanitizes line breaks in metadata.
- Added unit tests for duration/playability filters, duplicate cleanup, and M3U export.

## Current 2.11 development

- Added one-tap selection of all currently visible tracks in a custom playlist, respecting the active search filter.
- The action toggles selection without clearing already selected tracks hidden by the current filter.
- Added unit tests for selecting, deselecting, and empty visible collections.
- Removed the final unnecessary-braces string-interpolation analyzer notice.

## Current 2.10 development

- Replaced deprecated playlist drag-and-drop handling with Flutter's `onReorderItem` callback, using its already-adjusted destination index.
- Removed the remaining string-concatenation analyzer notices.
- Custom playlists now show a compact summary with composition count, total known play time, and unique artist count; empty playlists and unknown durations are handled explicitly.
- Added unit coverage for playlist summaries.

## Current 2.9 development

- Added a sleep timer mode that stops playback after the currently playing track finishes, taking priority over repeat modes.
- Added a custom sleep timer duration from 1 to 720 minutes alongside the preset durations.
- Added unit tests for valid and invalid custom sleep timer input.

## Current 2.8 development

- Added persistent playback speed presets: 0.75×, 1×, 1.25×, 1.5×, and 2×.
- Added portable full-library backups for MUSIC ONE preferences, favorites, listening history, playlists, and other app settings.
- Backup restore validates the format, limits restored keys to the MUSIC ONE namespace, asks for confirmation, and preserves the current playback session and queue.
- Expanded the sleep timer presets to 5, 10, 15, 20, 30, 45, 60, 90, 120, and 180 minutes.
- Added unit tests for backup serialization, filtering, and invalid backup rejection.

## Music catalogue

The initial catalogue provider is [Jamendo](https://www.jamendo.com/), which focuses on independent music. This is not a mirror of Spotify or YouTube Music and does not provide their commercial catalogues. Track availability and permitted use depend on the individual track's licence and the provider's terms.

The Jamendo client identifier in the application is a public API identifier, not a user password or private access token.

## Run locally

Install Flutter, then from the project directory:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows --no-dds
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

The `feature/music-one-2-19` branch contains the current development work. Existing playback, favorites, history, playlists, and settings are being preserved while the application is expanded.

- Starting playback from a shelf while shuffle is enabled keeps the selected track first, then builds a deduplicated shuffled queue from the remaining available tracks.
- Playback history, favorites, and playlist persistence now handle local-storage failures without throwing uncaught errors into the player flow.
- Repeating the current track does not create duplicate listening-history entries or inflate the play counter.
- Previous-track navigation restarts the current track at the beginning instead of unexpectedly jumping to the end of the queue; wrapping to the last track is reserved for repeat-all mode.
- Playback-session restoration normalizes repeat settings so repeat-one and repeat-all cannot both be active after loading a damaged or older session.
- Queue construction tests also verify that catalogue entries without playable audio are excluded.

- Playback queue construction is covered by tests for selected-track priority, duplicate removal, deterministic ordering, and tracks selected outside the source collection.


## MUSIC ONE 2.19.1 hotfix

- Fixed the profile statistics layout by removing a nested `Expanded` from the reusable statistic widget. The profile row remains responsible for assigning the available width, preventing a competing `FlexParentData` assertion when the profile page is built.


## MUSIC ONE 2.20 — smart mixes and collection insights

- Added five locally generated smart mixes: favorites (prioritizing tracks outside recent rotation), short tracks, long-form listening, artist radio for artists with multiple saved tracks, and a mixed personal flow.
- Smart mixes are derived from favorites, listening history, saved playlists, and existing personalized recommendations. They update automatically as the library changes and do not create duplicate saved playlists or make extra network requests.
- Added collection insights to the Profile: unique tracks, artists, albums, known total track duration, longest track, and the five most represented artists.
- Statistics deduplicate tracks across collections and clearly distinguish catalogue duration from actual listening time.
- Added regression tests for smart-mix filtering, duration boundaries, deduplication, and artist ranking.
- Updated package version to 2.20.0+22.


## MUSIC ONE 2.21 — listening journal and queue tools

- Added a private on-device listening journal that records up to 500 recent track starts with timestamps. Existing recent tracks and play counts remain intact; older entries are not assigned invented dates.
- Added listening insights to the Profile: seven-day activity chart, total plays, active days, current and best consecutive-day streaks, most-played tracks, and top artists.
- Added report copy and JSON journal export. The journal is included automatically in MUSIC ONE backups because it uses the app's existing versioned local settings namespace.
- Clearing listening history now clears both the legacy recent-track list and the timestamped journal while preserving favorites and playlists.
- Added queue actions to save the current play order as a normal playlist, copy the queue as M3U, or save it to an M3U file.
- Added tests for daily counts, streak boundaries, top-track ranking, serialization, malformed records, and history limits.
- Updated package version to 2.21.0+23.


## MUSIC ONE 2.22 — offline listening

- Added offline downloads for Jamendo tracks only when the API explicitly reports that the rightsholder allows downloading.
- Downloaded audio is stored in the app's private support directory on the current device; it is not copied into portable backups.
- Added an Offline Downloads collection in the Library, persistent download metadata, playback from the local file when available, and removal of saved audio.
- Tracks without explicit download permission remain stream-only. The app does not bypass Jamendo's download restrictions.
- Track action menus show download, remove-offline-copy, or a disabled explanation with the exact missing permission/link condition; the same status is shown in track details.
- Download permission metadata distinguishes an explicit denial from missing permission information, so MUSIC ONE never incorrectly claims that the rightsholder denied a download when Jamendo omitted the field.
- Duplicate download taps are guarded while a track is being saved, and the menu shows the in-progress state.
- Updated package version to 2.22.1+25.


## MUSIC ONE 2.23 — catalogue controls

- Added local catalogue filters for playable tracks and tracks explicitly permitted for offline download.
- Added result sorting by provider relevance, title, artist, shortest duration, and longest duration.
- Filters are applied to the current result set and do not trigger additional network requests or change saved library order.
- Added focused unit tests for filter correctness, explicit download permission, sorting, and default provider ordering.
- Updated package version to 2.23.0+26.
