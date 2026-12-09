# CURLYmax cleanup audit — 2026-12-09

## Scope and baseline

- Inspected the viewer and Studio Flutter packages, Android and macOS projects, web assets, Supabase Edge Functions and SQL migrations, scripts, CI, docs, and tests. The Graphify report supplied a second architecture index; its query command currently fails because its local Python environment lacks `anyio`, so every proposed deletion was checked against source, platform manifests/resources, build files, and tests directly.
- Before edits, `python3 scripts/test_all.py` passed: viewer and Studio analysis, 45 viewer tests, 22 Studio tests, 25 Node tests, Python security/setup tests, and secret scan. This suite does not exercise live services.

## Candidate decisions

| Candidate | Classification | Decision |
| --- | --- | --- |
| Duplicate public config/key validator in `dashboard/scripts/run.py` | Safe | Use the existing `scripts/client_config.py` helper, preserving key rejection and adding the shared URL/OAuth checks. Cover the launcher with a regression test. |
| Ten `ic_launcher.png` density files across viewer and Studio | Safe after Android build | Manifests reference `ic_curlymax_launcher`, whose vector and adaptive resources cover minSdk 24 onward. No source, platform, or generated configuration refers to `ic_launcher`. Remove, then build both apps. |
| Studio `ic_notification.xml` | Safe after Android build | No Studio notification package, manifest metadata, or Dart reference. Viewer `ic_notification.xml` is used by FCM/local notifications and stays. |
| `Store.submit` and older SQL quiz RPC | Risky | Keep: still covered by tests and may be used by installed older clients. |
| Catalog refresh on startup/reconnect and periodic recovery | Risky | Keep: coalescing/recovery is intentional and avoids stale content. No proved redundant request safe to remove. |
| Historical SQL migrations, `.nojekyll`, separate platform splash/icon resources | Required | Keep for installation history, GitHub Pages, and Android version fallbacks. |
| Direct Flutter and Edge Function dependencies | Required or uncertain | Keep any imported or test/build referenced package. Version upgrades are separate from unused-dependency cleanup. |

## Validation plan

1. Add a failing invalid-URL regression test for the Studio launcher.
2. Replace its duplicate validator with the shared helper; run Python security tests.
3. Remove only the identified unused Android resources; verify references again.
4. Run the full offline suite, build viewer and Studio Android debug APKs, and report any unavailable checks.

## Results

- Removed 11 files: `ic_launcher.png` at five Android densities in each app, plus Studio's unused `ic_notification.xml`. They accounted for 38,069 tracked bytes. The viewer notification icon remains, and the release bundle contains `ic_curlymax_launcher` and `ic_notification` resources.
- Eliminated the separate Studio key validator: 25 old lines removed and 9 lines added to import and call the shared validator. The deleted Studio icon XML removed 4 more source lines. A new regression test proves a URL containing credentials is rejected before the Flutter command starts.
- Removed dependencies: **0**. Every direct Flutter runtime dependency has a source import, and the test/build dependencies are referenced by tests, analyzer configuration, or platform tooling. The Edge Function npm imports and Deno lock files are needed for deployed/runtime code or Node tests. `flutter pub outdated --json` found newer major Firebase/notification versions, but upgrading them requires compatibility testing and is outside safe dead-code removal. No advisory or discontinued flags appeared in that command's reported package set.
- Removed no SQL migrations or public APIs: old installs and installed client versions may still need them. No verified dead widget, route, controller, timer, debug log, or catalog request was found after checking call sites and lifecycle cleanup. `Store.refresh` already coalesces overlapping requests; Studio refreshes are debounced.
- `python3 scripts/test_all.py`: passed after cleanup (viewer and Studio analyzers clean; 45 viewer, 22 Studio, 25 Node, 6 script-security, 6 release-security, and 3 YouTube-setup tests passed). `git diff --check`: passed.
- Viewer and Studio debug Android APKs: built. Studio web: built. Viewer signed release AAB: built (`artifacts/CURLYmax-release.aab`, version from current `pubspec.yaml`); `jarsigner` reports `jar verified` with expected self-signed upload-certificate warnings. Flutter also warns that `firebase_core` still applies the Kotlin Gradle Plugin, which a future Flutter release may reject.
- Native macOS Studio build: not run because `xcode-select -p` points to Command Line Tools, not full Xcode. Live OAuth, notifications, Supabase RLS, and Play review were not re-tested by this cleanup pass. The existing dirty redesign edits were left intact.
