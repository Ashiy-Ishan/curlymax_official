# CURLYmax security audit — 10 December 2026

## Scope and trust boundaries

Reviewed the viewer Flutter app and Android manifest, Studio Flutter app and release signing, Supabase migrations/RLS/RPCs, the three Edge Functions, CI workflows, public website, credential checks, and source packaging. The relevant identities are guests, signed-in viewers, the approved owner, and server-only workers. Protected data includes private notes, quiz attempts and answer keys, publishing authority, notification credentials, and signing keys.

This is a source and isolated-test review. No production database write, deployment, account deletion, or notification send was performed.

## Fixed findings

| Severity | Finding and impact | Change |
| --- | --- | --- |
| Medium | A quiz request started under one account could return after the app switched accounts, exposing a private result in the new session. | Quiz reads and RPC results now verify that the same user remains signed in before returning data. |
| Medium | Authenticated account deletion buffered the full request before checking its 1 KiB limit; the YouTube worker parsed an unbounded provider response. Both allowed unnecessary memory use. | Both handlers now stop streaming at their limits and reject oversized bodies before JSON parsing. |
| Medium | Studio Android release builds used the debug signing key, giving distributed builds an unstable and inappropriate identity. | Release builds now require an owner-provided private Studio keystore and fail when it is missing. Debug builds still work. |
| Medium | CI actions and the PostgreSQL test image used mutable tags. | All ten GitHub Actions references and the CI PostgreSQL image now use verified immutable commits/digest. |
| Medium | The security test files and agent rules were ignored by Git, so a clean checkout could not run the security gate. | Git now exposes the portable `security/` sources and `AGENTS.md`; local scanner tools and raw reports remain ignored. Include the newly untracked files in the next commit. |
| Low | Source packaging traversed raw skill-scan reports and generated Kotlin/SkillSpector caches; those can contain machine-local paths or fixture material. | The source ZIP excludes those directories; regression tests and an actual package run confirmed this. |
| Low | The credential scanner missed new untracked source files. | It now scans tracked, staged, and unignored new files, without printing discovered secret values. |
| Low | Studio accepted HTTPS image URLs containing credentials or custom ports even though its image renderer rejected them. | Form validation now uses the renderer's URL rule. |
| Low | The Android auth callback match accepted extra paths under the callback host. | Manifest and Supabase callback predicate now require `com.curlymax.app://login-callback/`. |

## Authorization and injection review

The SQL review found private tables revoked from client roles, owner checks on publishing RPCs, user-bound note and attempt policies, authenticated question reads, private answer keys, and service-only worker RPC grants. No dynamic SQL execution was found in the reviewed migrations. A suspected playlist membership leak was tested against the parent RLS policy and withdrawn; no speculative policy change was made.

The isolated PostgreSQL suite passed guest, viewer and owner role checks, private-data isolation, owner publication, quiz grading, and account-deletion cascade scenarios. These tests do not prove that the same migrations are deployed and current in the live Supabase project.

## Verification

- `python3 scripts/test_all.py --with-database`: passed viewer and Studio analysis/tests, 28 Node Edge Function tests, Python security scripts, pinned reference checks, secret scan, and isolated PostgreSQL policy tests.
- `flutter build apk --debug --dart-define-from-file=config/live.json`: viewer Android debug build passed.
- Studio release Gradle dry run without `dashboard/android/key.properties`: failed with the intended missing-signing-key message.
- `python3 scripts/package_source.py`: passed; 458 files in the archive, with no local tool cache, raw scan reports, Kotlin cache, or ignored client configuration.
- `git diff --check`: passed.

## Remaining release checks

The Edge Function fixes are source changes until `delete-account` and `sync-youtube` are redeployed. Live guest/two-user permissions, physical-device OAuth callback behavior, FCM delivery, a signed Studio release, and the GitHub workflows were not retested here. The macOS Studio package remains unsigned and is suitable for local installation only. Dependency advisories were not exhaustively scanned; pinned versions still need periodic review.

The owner confirmed that the previously shared Firebase service-account key and YouTube API key are secured. This review did not independently verify revocation or Cloud audit logs. No app or Studio version numbers were changed.
