# CURLYmax Studio — Android and Mac publishing dashboard

This is a separate Flutter publishing application for Android, Mac and web. It uses the same Supabase backend as the viewer app, with server-enforced owner and editor access. No server secrets belong in Studio.

## One-time setup

1. In your existing Supabase project's SQL Editor, run **dashboard/supabase/001_dashboard.sql**. Do not rerun the original install.sql. This adds three owner-only functions and does not reset existing catalog data.
2. Sign in to the Android app at least once to create your account. Find its user UUID in Supabase → Authentication → Users, then run:

   ```sql
   insert into private.owners(user_id) values ('YOUR_AUTH_USER_UUID')
   on conflict do nothing;
   ```

   Only grant this to your own trusted publishing account. If Google sign-in creates a different Supabase user from your earlier email login, grant the Google user's UUID instead.
3. In Supabase → Authentication → URL Configuration → Redirect URLs, add **http://localhost:7357**. This allows the dashboard's Google OAuth return. The existing Google Web client and Supabase callback stay the same.
4. From the repository root run:

   ```sh
   python3 dashboard/scripts/run.py
   ```

   Flutter must be installed. Once Flutter reports the server is ready, open **http://localhost:7357** in your browser. Keep the terminal running; press Ctrl+C to stop. Chrome installation or Flutter Chrome-device detection is not required. The launcher creates ignored `dashboard/config.json` from the Android project's public Supabase settings if present. Alternatively copy `config.example.json` to `config.json` and enter the URL/public key yourself. Never use a service-role key, client secret or notification service account.
5. Sign in with the owner's Google account. The owner can grant scoped editor access after installing migration 012; see [Studio editors](../docs/EDITOR_ACCESS.md). RLS and SQL functions independently enforce access.

## Manage your app

- **Channels:** add CURLYmax Tech when ready; choose its handle, optional HTTPS channel icon URL, active status and sort position (channel icons require migration 006). The Android app discovers active channels without an app release.
- **Sections:** choose a channel and create or edit its sections. Deactivate a channel/section to hide its content.
- **Videos:** select a matching channel/section, paste a YouTube watch, youtu.be or Shorts URL, enter title/description and save a draft. Change status to published when ready.
- **Quizzes:** choose Add new, select a video and enter a quiz title, two to four answers, the correct answer and an optional explanation. An optional first-question prompt defaults to the quiz title. Save creates the quiz and its first question together as a draft (requires migration 007). Review it, add more questions through **Questions & answers** if needed, then edit the quiz to publish. New questions default to four options and require an explicit correct answer. Legacy five/six-option questions remain intact; you cannot add beyond four. Unpublish before editing questions. Scoped quiz editors can author drafts; quiz publishers can publish.
- **Announcements:** after applying migration 011, add a title and details, with an optional event time, location and HTTPS link. Save as a draft, then edit it to **published**. Publishing makes it visible in the app's Announcements inbox and queues one push alert now. The event time is displayed to viewers; it does not schedule a second reminder. Editing a published announcement updates its inbox details without sending another alert.
- **Delete:** each item has a confirmation. Foreign-key restrictions protect linked content and viewer records; unpublish/deactivate instead if deletion is blocked. Delete child content first only when you intend to remove it. Quiz deletion may require first saving it as draft due to the published-question guard.
- **Alerts:** inspect the last 100 publication events and errors. Pending events normally clear at the next sender run, about one minute after publication. Sent means Firebase accepted the push; Android delivery may occur later. The dashboard does not resend uncertain deliveries automatically.
- **Automatic updates:** published catalog changes refresh through Realtime while Studio is open. Studio checks every 30 seconds and revalidates access on resume to recover missed updates. The current screen stays usable during background refresh; a failed refresh keeps the last loaded catalog and shows a retry notification. Updates stop after sign-out or while backgrounded. **Refresh** checks immediately. Newly published YouTube uploads enter the catalog at the next 15-minute server sync. If saving a content form fails, reopen it and enter the changes again.

The same Flutter theme, content forms and owner permissions run on Android, web and macOS. Phones use the side menu and wider screens use a scrolling navigation rail; both expose every section. Add actions name the content type, and the forms, quiz importer and YouTube setup fit narrow screens. Announcement event time can be typed or chosen with the calendar button in local time.

Viewer notes and individual scores remain private, including from the publishing dashboard. Manage Auth users, owner membership, OAuth credentials and server secrets through the Supabase console. This UI cannot configure cloud credentials or grant itself permissions.

## Build / verify

```sh
cd dashboard
flutter pub get
flutter analyze
flutter build web --release --dart-define-from-file=config.json
```

Deploy `build/web` only behind HTTPS, adding its exact origin to Supabase Auth redirect URLs. Public client configuration is included in browser builds by design; database authorization is enforced server-side. Do not expose the local development server to your network.

The SQL upgrade must be installed manually before quiz/alert tools work. Live owner CRUD, OAuth callbacks and notification sending require configuration and acceptance testing; a compiled dashboard is not evidence those remote flows have passed.

### Quiz feedback update

Apply `../supabase/migrations/202611060003_quiz_feedback.sql` once to enable the Android app's server-checked answer feedback and points. The Questions & answers editor now accepts a private explanation for each question. See `../docs/QUIZ_FEEDBACK.md`.

## Android owner application

Studio is a separate installed app (`com.curlymax.studio`) that shares this dashboard's source and database. It installs alongside the viewer app. Phone navigation is in the menu at the top left; tablets show a navigation rail.

```sh
cd dashboard
flutter build apk --debug --dart-define-from-file=config.json
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

The delivered test build is `../artifacts/CURLYmax-Studio.apk`. This debug-signed APK is for testing; configure private release signing before distribution. Android backups and cleartext traffic are disabled. Native owner sessions are held in memory and are not restored after the process ends; sign in again when needed.

Studio release builds now fail when a private signing key is missing. For a release, create a **separate Studio keystore** in private storage and an ignored `dashboard/android/key.properties` file containing `storeFile` (absolute path), `storePassword`, `keyPassword`, and `keyAlias`. Keep the keystore and properties file out of Git and back them up securely. Then run `flutter build apk --release --dart-define-from-file=config.json` from `dashboard/`. The debug command above remains available for local testing; never distribute a debug-signed Studio release.

For native Android Google sign-in, create a Google Android OAuth client in the same Google Cloud project as the configured Web client, with package name `com.curlymax.studio` and the certificate SHA-1 used to sign the Studio APK. For the local debug build on this Mac, the SHA-1 is `B6:2C:CF:CE:98:02:17:BC:C9:B4:03:A0:C9:22:FE:C9:AE:C6:E3:69`; verify it with `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android`. A release-signed Studio APK needs a second Android OAuth client with its release signing SHA-1. Put the public Google **Web client ID** in ignored `dashboard/config.json` as `GOOGLE_WEB_CLIENT_ID`. In Supabase → Authentication → Providers → Google, include the Web client ID first and the Android client IDs for debug/release in the Client IDs list, while keeping the Web client secret configured there. The native account picker returns tokens to Supabase without a browser round trip. Web and macOS Google OAuth still use the browser and return through `http://localhost:7357` or `com.curlymax.studio://login-callback/`; keep those Supabase Auth redirect URLs. Never embed a Google client secret, service-role key or Firebase Admin credentials. Configuration accepts only public client settings.

## YouTube workspace and playlists

Complete the backend setup from the repository root with `python3 scripts/setup_youtube_sync.py --project-ref qsmnvfkrxzwyjugkbpwp` after applying the YouTube migration. The helper privately prompts for the YouTube API key, configures server secrets, deploys the worker and schedules sync. Keep that key out of Studio and source control; see [the YouTube setup guide](../docs/YOUTUBE_SYNC.md) for prerequisites. In Studio → YouTube → Configure, enter the channel's UC… identifier (or leave it blank to resolve its saved handle) and its import section. Enable sync and save. Public YouTube videos publish automatically when that switch is on, including the first import. Quizzes remain drafts until you review and publish them. Use **Sync now** for a manual server run, or let the backend schedule run. Status shows the last sync, errors and public view/like/comment totals. These are public metadata totals, not private audience, watch-time or revenue analytics.

The **Playlists** page lets you add/edit channel playlists, visibility and display position. The Manage this playlist from YouTube switch controls whether sync refreshes its video membership. Existing title, description and thumbnail edits are preserved. Imported playlists start managed; manual playlists start unmanaged. Owner visibility and display position are always preserved. Quiz authoring remains under **Quizzes → Questions & answers**; save a draft, add options/explanations, then publish after review.

## Import a quiz from JSON

Apply `supabase/migrations/202611220010_quiz_json_import.sql` once to an existing database (fresh installations include it in `supabase/install.sql`). After editor migration 012, the `owner_import_quiz` RPC accepts the owner or a scoped quiz editor and saves all questions and private answer keys in one transaction. A failed validation leaves no partial quiz. Imports always start as drafts and send no publication notification until you publish.

In Studio select **Quizzes**, then the **Import quiz JSON** upload icon in the top bar. Select the related video, paste the contents of `examples/quiz-import.json`, click **Validate JSON**, then **Upload draft**. Inspect the imported quiz and publish it using the existing editor. The JSON contains `title` and a `questions` array. Each question contains `prompt`, two to four `options`, zero-based `correct_index` (0 = first answer), and optional `explanation`. A single quiz may contain 1–100 questions. Do not put private answer-key JSON in the public repository; the example is synthetic.

If an upload times out, refresh the quiz list before retrying: the database may have committed even if the network response did not arrive. A deliberate second upload creates another draft.

## Google still shows a Supabase address

The app's own sign-in page is branded CURLYmax. The external Google page is controlled by Google Auth Platform and Supabase's OAuth callback hostname, not Flutter widgets. In the Google Cloud project that owns the OAuth client configured in Supabase, open **Google Auth Platform → Branding**, verify the name/logo/homepage/privacy information and complete verification/publication. Saved draft branding may not be displayed to users. Verify you edited the same OAuth client project used by Supabase.

A visible `<project-ref>.supabase.co` hostname may remain because it is the actual authentication server address. To brand that address, configure and activate a Supabase custom auth domain (a paid-plan add-on), prepare DNS and certificates, and add its exact `/auth/v1/callback` URL to the Google Web OAuth client's authorized redirect URIs before activation. Do not replace the backend URL with an unconfigured website domain or remove the existing callback prematurely. The Android app callback (`com.curlymax.app://login-callback/` or Studio's `com.curlymax.studio://login-callback/`) is a separate return destination.

Official setup: https://supabase.com/docs/guides/auth/social-sign-in/auth-google and https://supabase.com/docs/guides/platform/custom-domains . An app rebuild alone cannot publish Google branding or replace the server hostname.

## Startup error: public configuration missing

Flutter does not automatically read `config.json`. Stop the unconfigured app and launch from the project root:

```sh
python3 dashboard/scripts/run.py --device macos
# Android: replace DEVICE_ID with the result from flutter devices
python3 dashboard/scripts/run.py --device DEVICE_ID
# Browser (default):
python3 dashboard/scripts/run.py
```

The launcher passes the ignored public configuration file to Flutter. Alternatively, from `dashboard/`, run `flutter run -d macos --dart-define-from-file=config.json`. Hot reload cannot add missing compile-time settings. Startup now distinguishes missing/invalid configuration from session-storage/authentication initialization failures without printing keys.

## Browser and native Mac JSON import

JSON import uses the same Flutter UI on web, macOS and Android. On desktop, select Quizzes and click the labeled **Import quiz JSON** button in the top bar. Mobile uses the upload icon.

For the browser on a Mac: `python3 dashboard/scripts/run.py`, then open http://localhost:7357 . For a native Mac app: `python3 dashboard/scripts/run.py --device macos`. A native `macos/` runner is included with the Studio bundle ID, authentication return scheme and sandboxed outbound-network permission. Native compilation requires the full Xcode app, not just Command Line Tools. The latest local build stopped because full Xcode is not installed on this machine; native OAuth has not been physically verified. Install Xcode from Apple and select its developer directory before building. You can continue using the browser version meanwhile.

After installing full Xcode, run `python3 dashboard/scripts/build_macos_pkg.py` from the repository root to build `CURLYmax Studio.app` and package `artifacts/CURLYmax-Studio-1.2.0.pkg`. The package is unsigned and intended for local installation. Public Mac distribution requires Developer ID signing and notarization. This machine currently has only Command Line Tools, so a working installer cannot be produced or tested here.
