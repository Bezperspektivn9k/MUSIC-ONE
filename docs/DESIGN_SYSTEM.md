# MUSIC ONE — new music-first product experience

## Product direction

The interface is being rebuilt around the information architecture and listening patterns of a modern music streaming service, using Yandex Music as the product reference: a recommendation-led home, a prominent personalized radio entry point ("Моя волна"), clear discovery and collection destinations, artwork-first shelves, compact track rows, and a persistent player. This is a structural product redesign, not a color reskin.

## Visual language

- Deep neutral charcoal surfaces; no burgundy/black editorial or neon-lime brand language.
- Warm yellow accent for selected navigation and playback actions.
- Large, colorful personalized-wave feature artwork; music artwork remains the primary visual content.
- Rounded artwork, compact dark cards, quiet separators, readable metadata and restrained motion.
- Russian-first navigation and labels.

## Information architecture

- Главная: personalized wave, recently played, curated shelves, new releases and popular tracks.
- Поиск: global search for tracks, artists and albums, with search history and clear result states.
- Коллекция: liked tracks, listening history, offline tracks, excluded tracks, smart mixes and user playlists.
- Радио: internet radio directory and saved stations.
- Профиль: profile identity, listening statistics, account and cloud sync.
- Настройки: language, appearance, playback and application preferences.

## Playback

A persistent mini-player remains available across the app. The expanded player retains transport, seeking, shuffle/repeat, volume, queue, lyrics and track actions.

## Preservation requirements

Do not delete or migrate existing user data as part of the redesign. Preserve local persistence, playlists, favorites, listening history, offline downloads, radio favorites, playback session, account authentication and cloud sync. All existing playlist management, import/export and multi-select operations remain available.

## Validation

This branch is a work-in-progress redesign. Run Flutter analysis, tests, Windows and Android builds before considering it release-ready.
