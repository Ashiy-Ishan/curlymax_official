# CURLYmax redesign checklist

- [x] Map source relationships with Graphify and inspect authentication, private data and publishing boundaries.
- [x] Section 1: native Android Google account picker, email/guest welcome, first-use guide, notification permission and automatic topic registration after grant.
- [x] Section 2: System/Light/Dark themes, bottom navigation, selected/all-channel search, YouTube/newest/oldest playlist order.
- [x] Section 3: full-page private notes with manual Save, visible dates, checklist insertion and unsaved-change protection.
- [x] Section 4: Studio web/mobile/mac theme and guide; macOS package build script and preflight.
- [x] Section 5: viewer/Studio analysis and tests, server function tests, local SQL fixtures, secret scan/history, Android debug APK and Studio web build.
- [ ] Supply the public Google Web OAuth client ID and register Android OAuth certificate fingerprints; rebuild signed viewer and Studio builds.
- [ ] Install full Xcode, build and test the unsigned local macOS `.pkg`; sign and notarize before public Mac distribution.
- [ ] Verify live sign-in, notification receipt/taps, external policy URLs and a Play installed release on physical devices.

The current learning theme uses purple `#6D28D2` on white in light mode and
neon lime `#CEFF5E` on OLED `#0A0D08` in dark mode. System/Light/Dark remains user-selectable.
Guests retain published video access; notes and quizzes require authentication.
Studio remains owner-only. No migration or destructive live-data operation is planned.

The viewer navigation now keeps Home, Videos, Quizzes and Settings in one tab
shell. Channel, section and playlist choices survive tab changes; catalog tab
scroll positions use page storage. Quizzes stay linked to their video and keep
the existing sign-in destination. Settings groups profile, notifications,
appearance, cache refresh, notes, account controls and creator information.

## Learning experience update

- [x] Video detail shows the YouTube thumbnail before Play; the embedded player is created only after the tap.
- [x] Featured playlists use catalog artwork and descriptions, five-second paging, direct pagination, subtle card transitions, manual pause/resume, lifecycle and reduced-motion guards.
- [x] Playlist chips include All and filter the selected channel without following carousel motion.
- [x] Playlist detail shows artwork, description, real video count, Start learning, playlist search and YouTube/newest/oldest order.
- [x] Start learning opens the first published video in YouTube playlist order; no progress or duration values are invented.
- [x] Home content is width-limited on tablets and has a 320dp, large-text layout test.
- [x] Flutter analysis, widget suite, configured debug APK, signed release AAB and ABI-specific release APK builds.
- [x] Versioned this UI release as 1.0.1+9; Play bundle and release APKs rebuilt with the local upload key.
- [x] Installed the configured debug APK on the connected Samsung; checked Home, featured playlists, playlist detail, video thumbnail before Play, and embedded YouTube playback after Play.
- [ ] Review large-text, TalkBack, landscape and offline rendering on physical devices before Play submission.
- [ ] Test the signed release through Play internal or closed testing; the debug-installed build does not validate Play App Signing or release Google OAuth.
