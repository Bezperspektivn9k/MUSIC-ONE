# MUSIC ONE visual design system

## Direction

A premium, calm listening interface inspired by ShadeTube's clear hierarchy and generous spacing. The visual language uses graphite surfaces, muted moss undertones, crisp typography, rounded artwork, and a restrained lime accent.

## Core palette

| Token | Value | Use |
|---|---|---|
| Canvas | `#0B0D0B` | Main app background |
| Sidebar | `#090C09` | Desktop navigation |
| Surface low | `#111511` | Secondary surfaces |
| Surface | `#171D17` | Cards and content panels |
| Surface high | `#1D241D` | Elevated controls |
| Accent | `#D7FF3F` | Primary actions and active states |
| Text primary | `#E9EEE7` | Main content |
| Text secondary | `#9BA397` | Supporting content |
| Outline | `#303830` | Quiet borders |

## Component rules

- Prefer 14–18 px corner radii for interactive surfaces and artwork; reserve larger radii for featured content.
- Use thin, low-contrast outlines instead of heavy borders.
- Keep lime for primary actions, active navigation, playback state, and small highlights.
- Use consistent 42 px minimum button height and comfortable horizontal padding.
- Dialogs and bottom sheets share the elevated graphite surface and rounded shape.
- The mini-player should read as a floating playback surface without obscuring the content.

## Responsive behavior

- Desktop uses the collapsible left navigation and full mini-player controls.
- Narrow layouts use the bottom navigation and compact player controls.
- Preserve all existing navigation destinations and playback actions across breakpoints.
- Keep content scrollable and avoid fixed-width layouts that overflow on mobile.

## Accessibility

- Keep text contrast clear against all surfaces.
- Preserve tooltips for icon-only controls.
- Do not communicate selected or playing state through color alone; retain selected icons, labels, and control semantics.

## Compatibility

The design refresh changes presentation only. It must not alter audio sources, radio availability checks, playback queues, saved library data, offline downloads, lyrics, recommendations, or account behavior.
