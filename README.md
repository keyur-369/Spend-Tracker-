# Spend Tracker

An offline-first **Flutter** Android app for tracking monthly UPI & cash expenses in Indian Rupees (`₹`), featuring bank statement PDF import, UPI SMS parsing, per-user Supabase backup, app icon quick actions, and 10 customizable Android home screen widgets (including Liquid Glass pills).

---

## Features

### Expense & Income Tracking
- **Unified Single-Screen Dashboard** — Monthly `Net`, `Spent`, and `Received` hero card, horizontal category chips, smart transaction cards, and a **Liquid Glass** floating filter bar (`All`, `Spent`, `Received`, `Untagged`) with haptic feedback.
- **Smart Transaction Cards** — Displays your custom remark (e.g., **Tea**) with the UPI ID / payment mode (`cash` or `online`) in muted text underneath, or highlights untagged payees with a **Tap to tag** badge.
- **Payee Auto-Tagging** — Tag a UPI ID or payee once and automatically apply that remark to all past and future transactions from that payee.
- **Manual Entry** — Quick dialog with `Spent` / `Received` toggle, Amount (`₹`), Remark, and `Cash` / `Online` payment type.

### Bank Statement PDF & SMS Import
- **PDF Statement Importer** — Parses bank statement PDFs (including **password-protected** PDFs), extracts opening/closing bank balances, skips duplicate 12-digit UPI references, and merges cross-account transfers into `Self Transfer`.
- **Paste UPI SMS** — Paste any bank UPI SMS to automatically extract amount, 12-digit UPI ref, debit/credit type, and VPA/payee.

### User Accounts & Backup
- **Firebase Authentication** — **Google Sign-In**, **Email & Password**, and **6-digit Email OTP** verification via EmailJS before account creation.
- **Supabase backup** — Saved entries queue an upload from SQLite. Signing out sets aside your local entries on this device and makes them available again when you sign back in.

### Android Home Screen Widgets & Shortcuts
- **App Icon Shortcuts** — Long-press the launcher icon for **Add spent**, **Add received**, and **Untagged**.
- **Native Quick-Add Overlay** — Tap `+ Spent` or `+ Received` on the main widget to open a translucent floating Quick Add popup right over your wallpaper—saves straight to SQLite and refreshes all widgets immediately.
- **10 Home Screen Widgets** (Light & Dark system-theme adaptive, `en_IN` formatting, automatic `K`/`L`/`Cr` compacting):

| Widget | Size | Style |
| :--- | :--- | :--- |
| **Spend Tracker** | `4x2` (resizable) | Teal gradient card with Spent, Received, Top remark & quick-add buttons |
| **Spend Tracker (Minimal)** | `4x1` (resizable) | Fully transparent text-only display |
| **Spend Display** | `3x1` (`2x2` compact) | 50% translucent pill with red/green condensed bold numbers |
| **Spend Custom** | `2x1` (min `1x1`+, resizable) | Freely resizable 50% translucent pill |
| **Spend Only (1x1)** | `1x1` | Single-number Spent pill in red |
| **Received Only (1x1)** | `1x1` | Single-number Received pill in green |
| **Liquid Pill** | `3x1` (`2x2` compact) | Frosted Liquid Glass pill with top specular sheen & glass rim |
| **Liquid Pill (Custom)** | `2x1` (min `1x1`+, resizable) | Freely resizable Liquid Glass pill |
| **Liquid Spent (1x1)** | `1x1` | Single-number Liquid Glass Spent pill |
| **Liquid Received (1x1)** | `1x1` | Single-number Liquid Glass Received pill |

---

## Tech Stack

- **Framework:** Flutter (Dart `>=3.0.0 <4.0.0`, Material 3)
- **Local Storage:** SQLite (`sqflite`)
- **Sign-in:** `firebase_core`, `firebase_auth`, `google_sign_in`
- **Widgets & Shortcuts:** `home_widget`, `quick_actions`, native Kotlin `AppWidgetProvider`s & `QuickAddActivity`
- **PDF & Parsing:** `syncfusion_flutter_pdf`, `file_picker`, `intl`

---

## Project Structure

```text
lib/
├── main.dart               # Firebase init & MaterialApp entry
├── splash_screen.dart      # Animated splash + DB pre-warm + auth routing
├── login_screen.dart       # Google Sign-In & Email/Password login
├── register_screen.dart    # Create Account screen -> triggers Email OTP
├── email_otp_service.dart  # 6-digit Email OTP sender (EmailJS REST API)
├── email_otp_screen.dart   # 6-digit OTP auto-verification screen
├── home_screen.dart        # Unified single-screen dashboard & dialogs
├── db.dart                 # SQLite schema, account data & backup queue
├── firebase_session.dart   # Firebase sign-in and sign-out
├── pdf_importer.dart       # Bank statement PDF parser & balance extractor
├── sms_parser.dart         # UPI SMS regex parser
└── widget_sync.dart        # Updates all 10 Android home screen widgets

android/app/src/main/
├── kotlin/com/example/spend_tracker/
│   ├── MainActivity.kt
│   ├── QuickAddActivity.kt
│   ├── SpendWidgetProvider.kt
│   ├── SpendMiniWidgetProvider.kt
│   ├── SpendDisplayWidgetProvider.kt
│   ├── SpendResizableWidgetProvider.kt
│   ├── SpendOnlyWidgetProvider.kt
│   ├── ReceivedOnlyWidgetProvider.kt
│   ├── LiquidPillWidgetProvider.kt
│   ├── LiquidCustomWidgetProvider.kt
│   ├── LiquidSpentWidgetProvider.kt
│   └── LiquidReceivedWidgetProvider.kt
└── res/                    # Widget layouts, drawables, XML infos & theme colors
```

---

## Getting Started

### Prerequisites
- Flutter SDK (`>=3.0.0 <4.0.0`) & Android SDK
- A Firebase project with **Authentication** enabled
- `android/app/google-services.json` configured for `com.spendtracker.app`

### Setup
1. **Clone the repository**
   ```bash
   git clone https://github.com/keyur-369/Spend-Tracker-.git
   cd Spend-Tracker-
   ```
2. **Install dependencies**
   ```bash
   flutter pub get
   ```
3. **Configure Email OTP (Optional)**
   Update `serviceId`, `templateId`, and `publicKey` in `lib/email_otp_service.dart` with your [EmailJS](https://www.emailjs.com/) credentials.
4. **Run or Build**
   ```bash
   # Run in debug mode
   flutter run

   # Build release APK
   flutter build apk --release
   ```

---

## Supabase backup

See [the Supabase backup setup](supabase/README.md) for project settings, Firebase token authorization, and Android run options.
