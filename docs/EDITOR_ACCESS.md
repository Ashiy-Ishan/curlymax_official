# Studio editors

CURLYmax keeps one owner in `private.owners`. The owner can add multiple editors in Studio for Android, Mac or web. Editors sign in with Google; their email alone does not grant access.

## Set up an existing Supabase project

1. Confirm migration 011 is installed with `select to_regclass('public.announcements');`. If it returns `NULL`, run [`202612090011_announcements.sql`](../supabase/migrations/202612090011_announcements.sql) first.
2. In Supabase SQL Editor, run [`202612100012_content_editors.sql`](../supabase/migrations/202612100012_content_editors.sql) **once**. Do not rerun `install.sql` against an existing project. This adds editor permissions without changing the single owner account.
3. Rebuild Studio from `dashboard/` with `flutter build apk --debug --dart-define-from-file=config.json`, then install the new APK. The Mac and web Studio builds need to be rebuilt too if you use them.

## Add a trusted person

1. Ask the person to sign in to Studio with their Google account once. Studio will show an access denied message until you approve them.
2. Sign in as the owner. Open **Workspace options → Manage editors**.
3. Set a **new private management password**. Use at least 12 characters. PostgreSQL `pgcrypto` stores a salted hash. Studio sends the password over TLS for validation and does not save it persistently. Do not reuse a password shared in chat or committed to a repository.
4. Enter the editor's Google email, choose **Draft editor** or **Publisher**, select one or more content types, then enter the management password and tap **Add editor**.
5. The editor can tap **Check access again** or sign in again. Tap an editor in the list to change their role or content types; enter the password to save. Use **Remove** to revoke access.

**Draft editor** can create and change hidden drafts for selected content types. They cannot publish, alter already visible content, or enable active sections/playlists. **Publisher** can also publish and change visible content in their selected types. The choices are Sections, Videos, Quizzes, Announcements and Playlists. Quiz permission includes draft questions and answer keys. A video or playlist editor may read related sections and videos needed to link content. Channel configuration, YouTube sync settings, alert delivery status and editor management remain owner-only.

The database enforces permissions through RLS, triggers and owner-checked RPCs. Removing an editor blocks new reads and writes immediately; Studio refreshes its role check while open and on resume. Existing already loaded data can remain on an open screen until that refresh. Editors never receive service-role or notification credentials.

If you forget the management password, a trusted database administrator must reset its hash in the Supabase SQL Editor; Studio does not include a password recovery bypass. Use a password manager and keep the new password private.
