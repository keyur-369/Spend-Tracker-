# Spend Tracker — Flutter Android App

**Package / App ID:** `com.spendtracker.app` (Android Kotlin namespace: `com.example.spend_tracker`)  
**Tech Stack:** Flutter (Dart `>=3.0.0 <4.0.0`, Material 3 with Teal seed theme), SQLite (`sqflite`), Firebase Auth & Cloud Firestore, Kotlin Android Widgets (`home_widget`), App Shortcuts (`quick_actions`), Syncfusion PDF (`syncfusion_flutter_pdf`).

## Overview
Spend Tracker is an offline-first personal finance & UPI expense tracking Android app built with Flutter. It lets users track monthly spending and income in Indian Rupees (`₹`, `en_IN` formatting) via manual Cash/Online entry, bank statement PDF import (including password-protected PDFs), and pasting UPI bank SMS messages, with per-user cloud backup via Firebase.

## Architecture & Key Files

### 1. App Entry & Auth Flow
- **`lib/main.dart`**: Initializes Firebase (`Firebase.initializeApp()`) and launches `SplashScreen` with Material 3 teal theme.
- **`lib/splash_screen.dart`**: Animated splash screen that pre-opens the local SQLite database (`DB.db`) and routes to `HomeScreen` if signed in or `LoginScreen` otherwise.
- **`lib/login_screen.dart`**: Sign-in screen supporting **Google Sign-In** (`google_sign_in`) and **Email & Password** (`firebase_auth`).
- **`lib/register_screen.dart`**: Separate account creation screen (Name, Email, Password, Confirm Password, Google Sign-up) that triggers a 6-digit Email OTP flow before creating the Firebase user.
- **`lib/email_otp_service.dart` & `lib/email_otp_screen.dart`**: Generates a 6-digit OTP, sends it via the EmailJS REST API (`dart:io` `HttpClient`), and auto-verifies on 6-digit entry (5-minute expiry) before creating the Firebase account.

### 2. Local Database & Cloud Sync
- **`lib/db.dart`**: Local SQLite (`spend.db`, version 3) with 3 tables:
  - `txns(ref PRIMARY KEY, amount, type, party, remark, date, account_key)` — `type` is `'debit'`, `'credit'`, or `'self'`.
  - `payee_map(party PRIMARY KEY, remark)` — remembers a payee's remark once and auto-applies it to past and future transactions.
  - `bank_balances(account_key, month, bank_name, opening, closing)` — monthly opening/closing balances from imported bank PDFs.
  - Uses a single-flight `_opening` future to prevent concurrent `openDatabase` races and idempotent `PRAGMA table_info` upgrades.
- **`lib/firebase_sync.dart` (`CloudSync`)**: Two-way sync between local SQLite and per-user Cloud Firestore paths (`users/{uid}/txns`, `users/{uid}/payee_map`, `users/{uid}/bank_balances`). Local writes mirror asynchronously to Firestore, and signing out clears the local SQLite cache for user isolation.

### 3. Unified Single-Screen UI (`lib/home_screen.dart`)
- **Single-screen dashboard** with an animated `_HomeSkeleton` loader during initial fetch:
  - **Month Switcher & AppBar**: Switch months, open Account menu (user name/email, Sync now, Sign out), Paste SMS, or Import PDF.
  - **Hero Card (`_heroCard`)**: Monthly Net, Spent, Received totals, and horizontal/single bank balance cards (tapping a bank card opens `_BankDetailScreen`).
  - **Category Filter Chips**: Horizontal scrollable chips by remark (e.g. `Tea ₹210`) to filter transactions.
  - **Liquid Glass Floating Bottom Bar (`_floatingBottomBar`)**: Frosted `BackdropFilter` blur bar with an elastic sliding pill indicator (`All`, `Spent`, `Received`, `Untagged` with badge count) + heavy haptic feedback, paired with a floating `+ Add` button.
  - **Smart Transaction Cards (`_unifiedTxnCard`)**:
    - If a remark is set: displays the capitalized remark in bold followed by the UPI ID / payment mode (`cash` or `online`) in smaller muted text.
    - If untagged: displays the UPI ID / payee name with a `"Tap to tag"` badge.
  - **Manual Entry Dialog (`_addManual`)**: Supports `Spent` / `Received`, Amount (`₹`), Remark, and a `Cash` / `Online` dropdown.

### 4. PDF Statement & UPI SMS Parsing
- **`lib/pdf_importer.dart`**: Uses `file_picker` and `syncfusion_flutter_pdf` to parse bank statement PDFs (supporting password prompts, opening/closing balances, duplicate UPI ref skipping, and automatic `'self'` transfer merging across accounts).
- **`lib/sms_parser.dart`**: Regex parser (`parseUpiSms`) extracting amount, 12-digit UPI ref, debit/credit type, and VPA/payee from pasted UPI SMS messages.

### 5. Android Home Screen Widgets, Quick Add & App Shortcuts
- **`lib/widget_sync.dart` (`updateHomeWidget`)**: Computes current month's `spent`, `received`, `top_remark`, and `month_label` in Indian format, saves via `HomeWidget.saveWidgetData`, and updates all Android widget providers. Called on app start, DB mutations, and `AppLifecycleState.paused`.
- **App Icon Shortcuts (`quick_actions`)**: Long-pressing the app icon shows *Add spent*, *Add received*, and *Untagged*, routing via `spendtracker://` deep links.
- **Native Quick-Add Overlay (`QuickAddActivity.kt` + `activity_quick_add.xml`)**: Translucent floating dialog over the home screen wallpaper triggered by `+ Spent` / `+ Received` on the main widget. Writes directly to `spend.db`, refreshes all widgets immediately, and syncs to Firestore on next app resume.
- **10 Android Home Screen Widgets** (all in `android/app/src/main/kotlin/com/example/spend_tracker/` and `AndroidManifest.xml`):
  1. `SpendWidgetProvider` (**Spend Tracker**): 4x2 teal gradient card showing monthly spent, received, top remark, and `+ Spent` / `+ Received` / `Untagged` buttons.
  2. `SpendMiniWidgetProvider` (**Spend Tracker (Minimal)**): 4x1 transparent text-only widget.
  3. `SpendDisplayWidgetProvider` (**Spend Display**): 3x1 compact pill with 50% translucent light/dark background, red/green condensed bold numbers, and 2x2 stacked variant.
  4. `SpendResizableWidgetProvider` (**Spend Custom**): Freely resizable 1x1-to-any-size version of the 50% translucent pill.
  5. `SpendOnlyWidgetProvider` (**Spend Only (1x1)**): 1x1 pill showing only Spent in red.
  6. `ReceivedOnlyWidgetProvider` (**Received Only (1x1)**): 1x1 pill showing only Received in green.
  7. `LiquidPillWidgetProvider` (**Liquid Pill**): 3x1 Liquid Glass pill (frosted gradient + top sheen + `1.2dp` glass rim).
  8. `LiquidCustomWidgetProvider` (**Liquid Pill (Custom)**): Freely resizable Liquid Glass pill.
  9. `LiquidSpentWidgetProvider` (**Liquid Spent (1x1)**): 1x1 Liquid Glass Spent pill.
  10. `LiquidReceivedWidgetProvider` (**Liquid Received (1x1)**): 1x1 Liquid Glass Received pill.

### 6. Build Notes
- Single-app Android configuration (no product flavors; `applicationId = "com.spendtracker.app"`).
- `android/app/proguard-rules.pro` keeps `androidx.work.**`, `androidx.room.**`, and `androidx.glance.**` for release R8 builds (`flutter build apk --release`).
