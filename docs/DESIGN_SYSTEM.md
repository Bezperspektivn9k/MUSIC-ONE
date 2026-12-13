# MUSIC ONE — OBSIDIAN / SIGNAL design system

## Product direction

A full interface reinvention, not a reskin of the previous Aurora, Cinematic, or After Hours concepts. OBSIDIAN / SIGNAL treats the app as a dark music instrument: precise editorial typography, high-contrast signal-lime accents, compact geometry, restrained motion, and artwork-first discovery.

## Core palette

| Token | Value | Use |
|---|---|---|
| Obsidian | `#090A0D` | App canvas |
| Carbon | `#0D0F13` | Navigation and chrome |
| Surface | `#14161B` | Main panels and cards |
| Surface raised | `#171A20` | Inputs and secondary panels |
| Surface active | `#20242C` | Selected states |
| Border | `#292D35` | Quiet separators |
| Border strong | `#343943` | Focused panel outlines |
| Signal lime | `#D7FF45` | Primary action, active playback, focus |
| Text primary | `#F3F4F6` | Main content |
| Text secondary | `#858B95` | Supporting information |
| Muted | `#686F7A` | Inactive metadata |

## Shape and composition

- Prefer compact 6–8 px corner radii for cards, panels, inputs, artwork frames, and navigation.
- Use sharp editorial hierarchy: small tracked overlines, large display titles, concise metadata.
- Avoid decorative gradients, glassmorphism, oversized rounded cards, and teal/blue atmospherics from previous concepts.
- Use lime sparingly: primary actions, selected navigation, active playback, and key status indicators.
- Keep artwork rectangular and dominant; use neutral placeholders when no artwork exists.
- Use consistent 1 px outlines instead of heavy shadows.

## Navigation and responsive behavior

- Desktop: fixed left rail, contextual top bar, content workspace, persistent playback strip.
- Mobile: compact header, bottom navigation, reduced player controls, full-width scrollable content.
- Main destinations: Overview, Discover, Collection, Profile, Control Room, and Radio.
- The full player is a dedicated listening workspace with artwork, transport, queue, lyrics, and playback settings.

## Interaction

- Preserve every existing action: playback, seek, queue reorder, shuffle/repeat, volume, sleep timer, lyrics, favorites, playlists, imports/exports, offline downloads, radio health checks, profile editing, authentication, and cloud sync.
- Keep icon-only actions tooltipped.
- Selected and playing states must remain understandable beyond color alone.
- Respect the saved interface scale, language, and theme preferences where they are supported.

## Compatibility

This branch changes presentation and screen composition while retaining existing data models, local persistence, audio sources, catalogue services, radio checks, offline downloads, and Supabase account behavior. Do not migrate or delete user data as part of the redesign.
