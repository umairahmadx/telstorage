# TelStorage

**Telegram as Ultimate Storage** — A Flutter mobile app that uses Telegram Bot API as a cloud storage backend with folder management, chunked uploads, and Google Sheets authentication.

## Features

- 📤 **Upload files** up to any size (automatically chunked into 45MB pieces)
- 📁 **Folder management** with hierarchical structure
- 🔐 **Secure authentication** via Google Sheets
- 📊 **Storage analytics** with category breakdown
- 🔍 **File browser** with folder navigation
- ⬇️ **Download files** with integrity verification (SHA-256)
- 🎨 **Modern UI** with Material Design 3
- 💾 **Local caching** with Hive for offline access
- 📸 **Auto Backup** — back up any device album or folder to Telegram with scheduling, retention, and manual trigger

## Architecture

```
Flutter App (Mobile)
    ↓
Google Sheets (Authentication)
    ↓
Telegram Bot API (Cloud Storage)
    ↓
Private Telegram Channel (File Storage)
```

### Deterministic architecture guardrails

Run `python scripts/architecture_guardrails.py` to enforce import boundaries and reject unresolved Dart merge markers. The allowed legacy boundary crossings are listed with reasons in `scripts/architecture_allowlist.json`; new crossings fail the check, and resolved exceptions must be removed. Run the guardrail's unit tests with `python -m unittest discover -s scripts -p 'test_*.py' -v`. CI runs both checks before Flutter analysis and tests.

The incoming-share upload behavior and its remaining iOS setup requirements are documented in [`architecture/share_to_upload_flow.md`](architecture/share_to_upload_flow.md).

## Prerequisites

Before you begin, you'll need:
- Flutter SDK (3.5.0 or higher)
- A Google account
- A Telegram account
- Basic knowledge of Flutter development

## Setup Instructions

### 1. Telegram Bot Setup

1. Open Telegram and search for **@BotFather**
2. Send `/newbot` and follow the prompts
3. Copy the **bot token** (format: `123456:ABC-DEF1234ghIkl...`)
4. Create a **private Telegram channel** (this will store your files)
5. Add your bot as an **Administrator** with full permissions
6. Get the **channel ID**:
   - Send any message to the channel
   - Visit: `https://api.telegram.org/bot<YOUR_BOT_TOKEN>/getUpdates`
   - Find `"chat":{"id":-1001234567890}` — copy this ID

### 2. Google Sheets Setup

1. Create a new Google Sheet
2. Rename the first tab to **users**
3. Add header row in row 1:
   ```
   email | password_hash | bot_token | channel_id
   ```
4. Go to **Extensions → Apps Script**
5. Delete any existing code
6. Copy the entire content from `google_apps_script/Code.gs` and paste it
7. Click **Deploy → New Deployment**
8. Select type: **Web app**
9. Settings:
   - Execute as: **Me**
   - Who has access: **Anyone**
10. Click **Deploy**
11. Copy the **Web App URL**

### 3. Environment Variable Configuration

To keep sensitive backend links and credentials secure and separate from source code, the project uses a `.env` configuration file loaded dynamically at startup:

1. Duplicate the `.env.example` file in the root directory and rename it to `.env`:
   ```bash
   cp .env.example .env
   ```
2. Open the new `.env` file and fill in your actual backend URLs:
   - `SCRIPT_URL`: Your deployed Google Apps Script Web App URL (from Step 2).
   - `WORKER_URL`: Your deployed Cloudflare Workers CORS Proxy URL (for Web download streams).

> [!NOTE]
> The `.env` file is registered in `.gitignore` so your private credentials and backend API endpoints are never checked into version control.

### 4. Install Dependencies & Build

Install the Dart packages (including the newly added `flutter_dotenv`) and compile code-generator files:

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
```

### 5. Run the App

Launch the application on Chrome (Web), Desktop, Android, or iOS:

```bash
flutter run
```

## Usage

### First Time Setup

1. Launch the app
2. Click **Register**
3. Enter:
   - Email
   - Password
   - Bot Token (from Telegram setup)
   - Channel ID (from Telegram setup)
4. The app will initialize your storage

### Login

Use your email and password to login on subsequent launches.

### Upload Files

1. Click the **Upload** button (FAB)
2. Select a file
3. Watch the progress
4. File appears in your browser

### Manage Files

- **Browse:** Navigate folders and files
- **Rename:** Long press → Rename
- **Move:** Long press → Move to folder
- **Delete:** Long press → Delete
- **Download:** Tap file to download and view

### Auto Backup

Back up the device Camera album and any number of extra albums or folders to Telegram storage. Every source is a first-class row in one uniform list: it can be enabled, configured (photos/videos, daily window, Wi-Fi, charging, retention), or removed independently — Camera included. The default Camera source is seeded once; if you delete it, it stays deleted.

#### Enable & Configure
1. Go to **Settings → Auto Backup**
2. Toggle a source ON (Camera is seeded by default)
3. Add more sources with **Add device album** or **Add device folder**
4. Tap any source to expand its settings: **Photos** / **Videos**, **Daily window** (default 02:00–05:00), **Wi-Fi only** (default ON), **Charging only**, and **Retention** (keep last N files, 0 = keep all)

#### How It Works
- **Scheduled runs**: Every 15 min, Android checks if a source's daily window is active and (if Wi-Fi only) on an unmetered network. Eligible runs launch a foreground background worker with a persistent notification and upload new/changed assets even when the app UI is closed. On iOS, both the due check and the upload run are submitted as a `BGProcessingTask` (declared in `Info.plist` via `BGTaskSchedulerPermittedIdentifiers` + `UIBackgroundModes`), which iOS schedules opportunistically while the device is idle; the app re-arms the request on every launch and resume, and uploads continue while the app is backgrounded.
- **Manual backup**: The single action is labelled **Back up existing media** until the initial backfill finishes, then **Back up now**. It requests media access when tapped and bypasses window/Wi-Fi/charging gates.
- **Deduplication**: Uses MediaStore ID + file fingerprint (size + modified time) to avoid re-uploads.
- **Backfill**: The same action uploads pre-existing photos and videos in bounded batches. It remains available until every batch completes.
- **Destination**: Files go to `root/Backup/<source>/` — each album or folder mirrors its own name (and its subfolders) under the shared `Backup` folder. An existing root `Backup` folder is adopted, not duplicated.
- **Retention**: Keeps only the latest N backed-up files per source folder (configurable per source).
- **Status**: The Settings card aggregates every source ("2 of 3 source(s) on") and its master switch enables or disables all sources at once.

#### Eligibility Gates (Automatic Runs Only)
| Gate | Description |
|------|-------------|
| Enabled | Master toggle ON |
| Permission | MediaStore access granted (requested from the manual backup action; scheduled runs never prompt) |
| Daily window | Current time within configured window |
| Wi-Fi only | Unmetered network (if enabled) |
| Charging only | Device charging (advisory, not yet enforced) |

> **Note:** The manual backup action only requires **Enabled + Permission** — it ignores window, Wi-Fi, and charging. Scheduled runs check existing permission and stay pending until access is granted.

#### Troubleshooting
- **"Backup not eligible now"** → Outside window, on mobile data (Wi-Fi only), or not charging. Use "Back up now" to override.
- **Permission denied** → Tap the manual backup action to request access, or grant "Photos and videos" in system settings if access was previously denied.
- **Nothing uploading** → Check daily window, Wi-Fi, and that new photos exist since last run.

## Project Structure

```
lib/
├── main.dart                    # App entry, Hive init
├── app.dart                     # Root widget
├── core/
│   ├── constants/
│   │   └── app_constants.dart   # Configuration
│   ├── models/
│   │   ├── app_metadata.dart    # .metadata.json model
│   │   ├── file_record.dart     # Hive file model
│   │   ├── folder_record.dart   # Hive folder model
│   │   ├── chunk_info.dart      # Chunk data model
│   │   ├── backup_rule.dart     # Auto-backup rule (Hive)
│   │   └── backup_ledger_entry.dart # Backup fingerprint ledger
│   ├── services/
│   │   ├── auth_service.dart    # Login/register
│   │   ├── telegram_service.dart # Telegram API
│   │   ├── metadata_service.dart # Metadata management
│   │   ├── hive_service.dart    # Local cache
│   │   ├── file_manager.dart    # File operations
│   │   ├── upload_service.dart  # Upload pipeline
│   │   ├── download_service.dart # Download pipeline
│   │   ├── auto_backup_engine.dart   # Pure eligibility/planning logic
│   │   ├── auto_backup_service.dart  # Foreground scan/upload/retention
│   │   ├── auto_backup_scheduler.dart # Workmanager bridge + "Back up now"
│   │   ├── auto_backup_ledger.dart   # Ledger persistence
│   │   └── auto_backup_types.dart    # Shared hooks/DTOs
│   ├── routing/
│   │   └── app_router.dart      # Navigation
│   └── theme/
│       └── app_theme.dart       # UI theme
├── features/
│   ├── auth/
│   │   └── screens/
│   │       ├── splash_screen.dart
│   │       ├── login_screen.dart
│   │       └── register_screen.dart
│   ├── home/
│   │   └── screens/
│   │       └── home_screen.dart  # Dashboard
│   ├── browser/
│   │   ├── screens/
│   │   │   └── browser_screen.dart # File browser
│   │   └── widgets/
│   │       ├── file_tile.dart
│   │       └── folder_tile.dart
│   └── settings/
│       └── screens/
│           └── settings/
│               └── backup/
│                   └── backup_screen.dart  # Auto-backup settings UI
└── shared/
    └── widgets/
        └── storage_ring.dart    # Storage indicator
```

## How It Works

### Upload Pipeline

1. User picks a file
2. File is hashed (SHA-256) for integrity verification
3. File is split into 45MB chunks
4. Each chunk is uploaded to Telegram as a document
5. A metadata JSON file is created with chunk references
6. Global `.metadata.json` is updated with storage stats
7. Local Hive cache is updated for offline access

### Download Pipeline

1. User selects a file
2. File metadata JSON is fetched from Telegram
3. All chunks are downloaded in order
4. Chunks are reassembled
5. SHA-256 hash is verified
6. File is ready for viewing/saving

### Storage Structure on Telegram

```
📌 Pinned: .metadata.json          # Storage stats + folder tree
msg 5000: uuid-1234.json           # File metadata
msg 5001: uuid-1234_chunk_1        # File chunk 1
msg 5002: uuid-1234_chunk_2        # File chunk 2
...
```

## Technical Details

### Technologies Used

- **Flutter** - Cross-platform mobile framework
- **Hive** - Local NoSQL database for caching
- **Dio** - HTTP client for API calls
- **Telegram Bot API** - Cloud storage backend
- **Google Apps Script** - Authentication backend

### Storage Limits

- **Default quota:** 10 GB per user (configurable)
- **Max chunk size:** 45 MB (Telegram limit: 50 MB)
- **File size:** Unlimited (automatically chunked)
- **Rate limiting:** 500ms delay between uploads

### Security

- Passwords stored in Google Sheets (use strong passwords)
- Bot tokens stored securely on device (FlutterSecureStorage)
- Files stored in your private Telegram channel
- SHA-256 integrity verification on downloads
- No third-party servers involved

## Troubleshooting

### "Network error" on registration
- Check Google Apps Script URL in `app_constants.dart`
- Verify Apps Script is deployed with "Anyone" access

### "Failed to pin message"
- Ensure bot has admin permissions in the channel
- Check all permissions are granted to the bot

### "Chat not found"
- Verify channel ID starts with `-100`
- Ensure bot is added to the channel

### Build errors
```bash
flutter clean
flutter pub get
dart run build_runner build --delete-conflicting-outputs
```

## Diagnostics & Bug Reports

Settings → **Error & Diagnostic Logs** is the in-app bug-report screen. It captures automatically — no call site has to opt in:

- **Every `AppLogger` level is persisted.** `d`/`i`/`w`/`e` all land in the log box (capped at 1000 entries, FIFO), including debug chatter, so the report reflects what actually happened.
- **Stack traces are automatic.** `AppLogger.w`/`e` attach a stack trace even when the caller does not pass one.
- **Uncaught errors are captured in both isolates.** `ErrorCapture` installs `FlutterError.onError`, `PlatformDispatcher.onError`, and runs the WorkManager dispatcher under the same capture, so a crash in the background backup pass appears in the report, tagged `BackgroundTask`.
- **The report carries context**: app version/build, OS + version, and the writing isolate (`main` or `workmanager`), so a pasted report is reproducible.
- **iOS background credential reads** use the shared `SecureStorage` instance with `first_unlock` keychain accessibility; legacy values are migrated on startup.

Share or copy any filtered subset from the screen; each record shows its message, details, metadata, and stack trace.

## Pre-push Checklist

Before pushing code or opening a pull request, run the following checks to ensure clean formatting, zero linter warnings, and a successful build:

1. **Format all Dart files**:
   ```bash
   dart format .
   ```
2. **Run Static Analysis (Linter checks)**:
   ```bash
   flutter analyze
   ```
3. **Run Unit & Widget Tests**:
   ```bash
   flutter test
   ```
   Auto-backup specific tests:
   ```bash
   flutter test test/core/services/auto_backup_engine_test.dart
   flutter test test/core/services/auto_backup_service_test.dart
   flutter test test/core/services/auto_backup_scheduler_test.dart
   ```
4. **Verify Android APK Build**:
   ```bash
   flutter build apk --release
   ```

## Contributing

Pull requests are welcome! For major changes, please open an issue first to discuss what you would like to change.

## License

MIT License - See LICENSE file for details

## Acknowledgments

- Built with Flutter and Telegram Bot API
- Inspired by the need for unlimited cloud storage
- Thanks to the open-source community

---

**Note:** This app is for personal use. Respect Telegram's Terms of Service and don't abuse the API.
