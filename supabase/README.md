# Spend Tracker Supabase backup

Supabase backup is intended for one Android installation per Firebase account. Local saves to transactions, payee remarks, bank balances and future payments queue an automatic upload. Rapid changes are grouped into one snapshot. Pending changes stay in SQLite while offline and retry while the app is running or when it reopens. **Upload Supabase backup** uploads on demand, and **Cloud sync** still handles Firestore. Rows removed locally are marked deleted in Supabase. Restore and multi-device Supabase sync are outside this pilot.

## 1. Verify the Firebase provider

In the Spend Tracker Supabase dashboard, open **Authentication → Sign In / Providers → Third-Party Auth**. Check for Firebase project `spend-tracker-107cd`. If absent, select **Add provider → Firebase**, enter that project ID and save.

## 2. Authorize one test account without a service account key

Use Google Cloud IAM for project `spend-tracker-107cd`. Use a dedicated service account with Firebase Authentication Admin, grant your Google account Service Account Token Creator on that service account, and make sure the IAM Service Account Credentials API is enabled. Run these commands on a trusted workstation with Node.js 22+ and the Google Cloud CLI. Substitute the actual service account email and the UID shown in **Firebase Console → Authentication → Users**.

```sh
gcloud auth application-default login --impersonate-service-account=SERVICE_ACCOUNT_EMAIL
npm install --prefix scripts --no-save --package-lock=false firebase-admin
node scripts/set-supabase-claim.cjs FIREBASE_UID
node scripts/set-supabase-claim.cjs FIREBASE_UID --apply
```

The script first reads the account. The apply step preserves its other claims and checks that the new claim was saved. If it finds a different existing role, review that role before making any changes.

## 3. Run the Android pilot

At the project root, run the command on one line with the publishable key from this Supabase project.

```sh
flutter run --dart-define=SUPABASE_URL=https://xpaasvlpvwahgjcpodwx.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
```

Sign in with your existing Firebase account and save a test expense. Confirm that it appears automatically in Supabase **Table Editor → txns** with the correct Firebase UID. Use **Settings → Data & reports → Upload Supabase backup** to upload on demand and check that the same reference still appears once. To check offline retry, save another expense with airplane mode on, reconnect, and verify that it appears without tapping upload.

Keep the same installation for this pilot. Reinstalling or clearing app data can generate a different installation ID and block future uploads for that account. The database SQL in this folder was applied to the Spend Tracker project.
