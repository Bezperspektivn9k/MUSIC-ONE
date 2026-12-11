# MUSIC ONE visual design system

## Direction

A premium listening interface inspired by ShadeTube's clear hierarchy, confident typography, and generous spacing. The visual language combines deep graphite and midnight-blue surfaces, subtle gradients, crisp artwork, soft outlines, and the user's customizable accent color.

## Core palette

| Token | Value | Use |
|---|---|---|
| Canvas | `#080B10` | Main app background |
| Sidebar | `#090F17` | Desktop navigation |
| Surface low | `#0E141C` | Secondary surfaces |
| Surface | `#151D27` | Cards and content panels |
| Surface high | `#1D2733` | Elevated controls |
| Accent | User preference (default `#D7FF3F`) | Primary actions and active states |
| Text primary | `#F0F3F8` | Main content |
| Text secondary | `#9AA8B8` | Supporting content |
| Outline | `#2B3745` | Quiet borders |

## Component rules

- Use 15–20 px corner radii for interactive surfaces and artwork; reserve larger radii for featured content.
- Prefer layered graphite/blue surfaces and subtle gradients over flat blocks.
- Use thin, low-contrast outlines and restrained shadows; avoid heavy borders.
- Keep the accent color for primary actions, active navigation, playback state, and small highlights.
- Keep buttons at least 44 px high with comfortable horizontal padding.
- Dialogs, menus, and bottom sheets share the elevated surface palette and rounded geometry.
- The mini-player should feel like a floating playback surface and remain compact on narrow screens.
- Preserve legible typography and avoid unnecessary all-caps labels.

## Responsive behavior

- Desktop uses the collapsible left navigation and full mini-player controls.
- Narrow layouts use bottom navigation and compact player controls.
- Preserve all navigation destinations and playback actions across breakpoints.
- Keep content scrollable and avoid fixed-width layouts that overflow on mobile.

## Accessibility

- Maintain readable contrast on all surfaces.
- Preserve tooltips for icon-only controls.
- Do not communicate selected or playing state through color alone; retain selected icons, labels, and control semantics.
- Respect the user's appearance scale and accent-color preferences.

## Compatibility

The visual refresh changes presentation only. It must not alter audio sources, radio availability checks, playback queues, saved library data, offline downloads, lyrics, recommendations, or account behavior.
