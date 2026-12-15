# MUSIC ONE release-readiness checklist

This checklist covers the OBSIDIAN / SIGNAL reinvention and its Windows and Android packages. A release is not ready until the checks below have been completed on the target machines.

## 1. Local quality checks

- [ ] Run `flutter pub get`.
- [ ] Run `flutter analyze` and resolve all errors and actionable warnings.
- [ ] Run `flutter test`; confirm the complete test suite passes.
- [ ] Run the Windows app in debug mode and manually verify the core flows.
- [ ] Build Windows release: `flutter build windows --release`.
- [ ] Build Android release: `flutter build apk --release` (or the intended App Bundle command).

## 2. Functional regression

- [ ] Search and play catalogue tracks; verify pause, resume, next, previous, seek, volume, shuffle, and repeat.
- [ ] Verify queue operations and playlist create/edit/delete/export/import.
- [ ] Verify Favorites and listening history persist after restart.
- [ ] Verify Radio starts, stops, changes station, and remains a live stream without track-only controls.
- [ ] Verify offline download permission, completed downloads, and playback of downloaded files.
- [ ] Verify profile editing, appearance settings, language, accent, and UI scale.
- [ ] Verify sign-in, sign-out, password reset request, manual cloud sync, and the local-only mode.
- [ ] Verify responsive layouts at narrow mobile and wide desktop sizes.

## 3. Account and configuration

- [ ] Confirm the production Supabase project URL and publishable key are supplied through the documented build configuration.
- [ ] Confirm Row Level Security is enabled and the user-data table policies are deployed.
- [ ] Confirm `anon` and `PUBLIC` have no table grants on `public.user_data`; only `authenticated` has select/insert/update.
- [ ] Test account isolation with two separate test accounts, including sign-out from A and sign-in to B on the same device.
- [ ] Verify legacy unowned local data requires explicit migration confirmation and is never silently uploaded.
- [ ] Configure production email confirmation, SMTP, password policy, leaked-password protection, and auth rate limits/CAPTCHA.
- [ ] Never include a Supabase service-role key or other server secret in the client application.
- [ ] Test cloud restore on a clean second installation; same-device sign-in is not sufficient to prove restore behavior.

## 4. Platform packaging

- [x] Set the Windows product name and product metadata.
- [x] Replace the Windows executable icon and Android launcher icons with the OBSIDIAN / SIGNAL mark.
- [ ] Set publisher metadata and installer/package format.
- [x] Set the Android display label, launch theme, and launcher icon variants.
- [ ] Confirm Android application ID, version code, signing key, and release build.
- [ ] Keep signing keys and credentials outside the repository.
- [ ] Test install, launch, upgrade, and uninstall behavior on a clean Windows machine and Android device.
- [ ] Review third-party library licences and Jamendo track licensing/attribution requirements before public distribution.

## 5. Release decision

- [ ] Review the final UI on both platforms and capture approved screenshots.
- [ ] Confirm no known blocker remains in playback, radio, offline, account, or data persistence.
- [ ] Create release notes and a tagged version only after all checks are complete.
- [ ] Publish the release artifacts and retain a tested rollback build.

## Current status

The OBSIDIAN / SIGNAL interface reinvention is implemented on `design/total-reinvention` and is awaiting local Flutter analysis, automated tests, and Windows/Android visual regression review. The completed checklist items above describe repository changes only; they do not claim that release validation or packaging has passed.
