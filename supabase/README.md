# Spend Tracker Supabase sync

SQLite saves entries before syncing. The app stores queued changes with their Firebase UID and handles setup automatically for every account, including installations with previously deferred setup. It uploads saved changes when online and checks for missing cloud entries when the app opens, resumes, or reconnects.

On upgrade, the app waits for the restored Firebase session before assigning the active cache from versions that predate SQLite ownership. It queues owned transactions using their existing references, including when an earlier sync was marked complete. Unidentified local records stay on the original device.

The app sends explicit changes. An empty or partial cache cannot delete cloud rows. Initial local imports insert missing cloud records, and cloud restores merge active rows without enqueueing uploads. A deletion marker survives retries and prevents an older copy from recreating the cloud record. The current build has no Firestore reader or writer. Data and rules in the Firebase project are untouched.

The app verifies the Firebase connection automatically. The `firebase_connection_checks` table records connected Firebase UIDs, and `sync_devices` shows the installations that received an upload acknowledgement.

Use `public.manual_transactions` in Supabase Table Editor to see active cash or online entries entered manually, including entries made with Android Quick Add. The read-only view shows records from `public.txns` whose reference starts with `manual-` and inherits the transaction ownership policies.

## Backend setup

1. In Supabase, open **Authentication → Sign In / Providers → Third-Party Auth** and verify that Firebase project `spend-tracker-107cd` is enabled.
2. In a staging project, apply [the incremental migration](sync_spend_tracker_changes.sql) after the existing snapshot and connection-check migrations. Run [the incremental SQL regression test](tests/incremental_sync.sql) against the staging schema. Applying the migration leaves existing records intact. Older clients must update to send deletions or sync an account that has moved to incremental sync.
3. Give the Firebase callable function’s runtime service account permission to read users and set custom claims for `spend-tracker-107cd`. These permissions are `firebaseauth.users.get` and `firebaseauth.users.update`. Deploy the callable only with `firebase deploy --only functions:ensureSupabaseAccess --project spend-tracker-107cd` when backend changes are authorized. The function uses runtime credentials, and Flutter refreshes the Firebase ID token after the claim is granted.

The incremental SQL migration is applied to the Spend Tracker Supabase project. The Firebase callable still needs deployment for accounts without the sync role. Firestore rules are outside this deployment.

## Account migration

SQLite migrates automatically to schema version 11. It adds two optional account columns to transactions and creates account storage for active and parked Firebase users. Historical Cash and Online entries and bank statement balances keep their existing values. Account creation and assignment are optional.

For cloud accounts and transfers, apply [finance_accounts.sql](finance_accounts.sql) in staging after the incremental sync migration. It adds owner-scoped account storage and extends the existing authenticated sync RPC, including support for older clients that omit account fields. Run [finance_accounts.sql regression checks](tests/finance_accounts.sql) and [incremental sync regression checks](tests/incremental_sync.sql) in the staging database. Use the same Firebase issuer and a staging Supabase publishable key to build the pilot app. Apply the migration to production only after staging verification.

Until the cloud migration is available, the app continues syncing ordinary entries. Account changes stay queued on the phone. After applying the migration, open Cloud sync in Settings and tap **Retry** or **Sync now**. The app resumes the same queue and retains its revision and duplicate protections.

For any credit card payment already imported as an expense, open the transaction and use **Record as transfer** to move it from the paying account to the card. This preserves the entry reference and prevents counting the repayment and the original card purchase as two expenses. A manually recorded transfer and a statement entry with an unrelated reference still require review.

## Android pilot

The normal Android build uses the Spend Tracker Supabase URL and publishable key. Flutter dart-defines can explicitly override those values. Install the signed update over a disposable test installation with sample records.

1. Open the updated app with the existing test account. Confirm the missing entries restore automatically, then open Cloud sync in Settings and check the last successful sync time and pending count.
2. Sign in with a newly registered test account. Check that Firebase grants `role: authenticated` and the account appears in `firebase_connection_checks` automatically.
3. Enable airplane mode. Add an expense, edit a test entry, and delete another test entry. Close Spend Tracker, reconnect, and reopen. Confirm that the correct Firebase UID owns the resulting rows in `txns`, that the deleted row has `deleted_at`, and that each reference occurs once.
4. Switch between the two test accounts. Check that each account sees its own local data and that a queued change uploaded only under its original UID.
