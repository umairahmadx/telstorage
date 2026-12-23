<div align="center">
  <img src="assets/images/logo.png" width="128" alt="TelStorage logo" />

  <h1>TelStorage</h1>

  <p><strong>Turn a private Telegram channel into your personal cloud drive.</strong></p>

  <p>Upload, organize, stream, back up, and restore files with a cross-platform Flutter client — no dedicated file server required.</p>

  <p>
    <a href="https://github.com/umairahmadx/telstorage/releases/tag/v1.2.2">
      <img src="https://img.shields.io/badge/release-v1.2.2-4A6CF7?style=flat-square" alt="Latest release v1.2.2" />
    </a>
    <a href="https://github.com/umairahmadx/telstorage/actions/workflows/flutter_ci.yml">
      <img src="https://github.com/umairahmadx/telstorage/actions/workflows/flutter_ci.yml/badge.svg" alt="Flutter CI" />
    </a>
    <a href="LICENSE">
      <img src="https://img.shields.io/github/license/umairahmadx/telstorage?style=flat-square" alt="MIT license" />
    </a>
    <a href="https://flutter.dev">
      <img src="https://img.shields.io/badge/Flutter-3.38.7-02569B?logo=flutter&style=flat-square" alt="Built with Flutter 3.38.7" />
    </a>
    <a href="#platform-support">
      <img src="https://img.shields.io/badge/platform-Android%20%C2%B7%20iOS%20%C2%B7%20Web%20%C2%B7%20Desktop-2EA44F?style=flat-square" alt="Supported platforms" />
    </a>
  </p>

  <p>
    <a href="#features">Features</a> ·
    <a href="#architecture">Architecture</a> ·
    <a href="#getting-started">Getting started</a> ·
    <a href="#development">Development</a> ·
    <a href="#contributing">Contributing</a> ·
    <a href="#license">License</a>
  </p>
</div>

---

TelStorage is an offline-first Flutter application that uses the [Telegram Bot API](https://core.telegram.org/bots/api) as a file backend. File bytes are streamed into chunked Telegram documents inside a private channel you control, while a pinned global metadata index, per-folder partitions, and per-file manifests keep the library browsable from any device.

Authentication uses a self-hosted [Google Apps Script](https://developers.google.com/apps-script) endpoint backed by a Google Sheet. There is no TelStorage-operated server in the storage or authentication path.

> **Project status:** active development · **Primary target:** Android · **License:** [MIT](LICENSE) · **Current version:** `1.2.2+3`

## Features

### Library management
- Hierarchical folders with create, rename, move, copy, delete, and multi-item batch actions.
- Search, category filters, and sorting across large libraries.
- Home dashboard with recent files, storage analytics, and per-category usage breakdowns.
- Optimistic local-first operations backed by Hive and a persistent offline action queue with anti-reversion reconciliation.

### Transfer engine
- File-size-agnostic uploads streamed from disk in **19 MB** chunks, safely below Telegram's `getFile` download limit.
- Per-chunk resume state persisted in Hive, surviving app restarts and interrupted transfers.
- Streaming SHA-256 hashing with a bounded memory ceiling of roughly one chunk.
- SHA-256-based instant deduplication: an identical file links to existing Telegram chunks instead of re-uploading bytes.
- MP4 FastStart virtual projection for videos whose `moov` atom is at the end of the file.
- Priority-aware token-bucket rate limiter with HTTP 429 `retry_after` backoff and bounded transfer concurrency (default 3 active transfers).
- Persistent upload and download queues with retry/backoff, cancellation, and progress notifications.

### Media experience
- **Images:** zoomable gallery with paging, progressive loading, prefetching, and disk-backed thumbnail cache.
- **Video:** streaming player backed by a loopback HTTP range server, with seeking, speed control, audio-track selection, aspect-ratio modes, gesture controls, and local/URL/OpenSubtitles subtitle support.
- **Audio:** playlist playback, speed control, synchronized lyrics from LRCLIB or local files, and offline lyrics caching.
- **Documents:** PDF viewer with outline, search, page scrubber, and text selection; text/code viewer with editing and re-upload; Office documents open through the device's installed app.

### Backup & restore
- Multiple independent backup sources: the Camera album, other device albums, and arbitrary device folders.
- Per-source photo/video filters, daily scheduling windows, Wi-Fi-only and charging-only gates, and retention limits.
- One-time backfill for existing media, keyed by a MediaStore/fingerprint ledger so assets are not uploaded twice.
- Restore a backed-up source to the device with **Keep both**, **Overwrite**, or **Skip** conflict policies.
- Backup health dashboard showing last run outcome, backed-up count, cloud size, and skip breakdowns.
- Background execution via Android WorkManager and iOS `BGProcessingTask`, with a cross-isolate run lease preventing duplicate backup passes.

### Sharing
- Android `SEND` / `SEND_MULTIPLE` share-sheet intake (cold and warm starts) with a destination-folder picker.
- Public share links powered by [storage.to](https://storage.to): optional password, expiry, download limit, and vanity slug, plus QR codes and clipboard actions.
- Folder sharing by packaging the folder tree into a ZIP archive and streaming it to storage.to.
- Revoke and delete active share links from the app.

### Reliability & diagnostics
- Hive-backed local cache for offline browsing and queued mutations.
- Defensive Hive box recovery with quarantine preservation for damaged or truncated caches.
- Automatic persistence of all `AppLogger` levels (debug/info/warning/error), capped at 1,000 records.
- Uncaught-error capture in both the UI isolate and WorkManager background isolate.
- In-app diagnostic reports with app version, OS, isolate label, metadata, stack traces, filtering, and share/copy actions.

## Architecture

```mermaid
flowchart TB
  subgraph Client["Flutter client"]
    UI["Screens and widgets"]
    State["BLoC / Cubit / ChangeNotifier"]
    Cache[("Hive cache<br/>files, folders, queues,<br/>backups, diagnostics")]
    UI --> State
    State <--> Cache
  end

  subgraph Auth["Self-hosted auth"]
    Sheet[("Google Sheet<br/>users")]
    Script["Google Apps Script<br/>web app endpoint"]
    Sheet <--> Script
  end

  Telegram["Telegram Bot API"]
  Channel[("Private Telegram channel<br/>chunks, manifests, metadata")]

  State <-->|login| Script
  State <-->|upload / download / pin| Telegram
  Telegram <--> Channel

  Worker["Cloudflare Worker<br/>CORS proxy for web"]
  UI -.->|web downloads| Worker
  Worker --> Telegram

  Share["storage.to API<br/>public share links"]
  State -.->|optional sharing| Share
```

### Main layers

| Layer | Responsibility |
|---|---|
| `lib/features/*/presentation/` | Screens, widgets, and BLoC/Cubit/`ChangeNotifier` state holders |
| `lib/features/storage/` | Repository contract, repository implementation, and use cases |
| `lib/core/services/` | Telegram, metadata, transfer, backup, sync, cache, sharing, and diagnostics services |
| `lib/core/models/` | Hive models, metadata DTOs, and transfer models |
| `lib/core/utils/` | Chunking, hashing, thumbnails, secure storage, logging, and platform helpers |
| `lib/shared/widgets/` | Cross-feature shell and reusable UI components |
| `google_apps_script/` | Reference authentication endpoint for a Google Sheet |
| `backend/` | Optional Cloudflare Worker for browser CORS downloads |

The app uses a mixed BLoC/Cubit and `ChangeNotifier` architecture. `ServiceLocator` owns account-scoped services after login. Import boundaries, state-holder naming, direct locator use in presentation, and merge markers are enforced by `scripts/architecture_guardrails.py`; existing legacy exceptions are explicit and allowlisted.

See [`architecture/ARCHITECTURE.md`](architecture/ARCHITECTURE.md) for full architecture notes and [`architecture/share_to_upload_flow.md`](architecture/share_to_upload_flow.md) for the incoming-share flow.

## How it works

### Upload pipeline

1. The user picks files in-app or shares them into TelStorage.
2. The file is streamed from disk (or memory on web) while SHA-256 is computed incrementally.
3. Payload data is split into 19 MB raw slices named `<filename>` for single-chunk files or `<filename>.001`, `<filename>.002`, … for multi-chunk files.
4. Each chunk is uploaded as a Telegram document, and its message ID/file ID is persisted immediately for crash-safe resume.
5. A per-file JSON manifest (`<file-id>.json`) records chunk IDs, sizes, MIME type, hash, and optional thumbnail metadata.
6. The pinned global metadata index and the relevant folder partition are updated.
7. The local Hive cache is updated immediately and an upload event is emitted for reactive UI updates.

### Download pipeline

1. The file manifest is fetched from the private channel.
2. Chunks are downloaded in order through the queue, rate limiter, and concurrency coordinator.
3. Bytes are streamed to disk with progressive SHA-256 verification and atomic finalization, keeping memory bounded to roughly one chunk.
4. The reconstructed file is handed to the viewer, download tray, sharing flow, or platform save action.

### Telegram storage layout

```text
Pinned  .metadata.json                  # Global index, folder tree, storage stats
        folder_<folderId>.json          # Per-folder file partition
        <file-id>.json                  # Per-file manifest and chunk list
        <filename>                      # Single-chunk payload
        <filename>.001                  # Multi-chunk payload part 1
        <filename>.002                  # Multi-chunk payload part 2
        ...
```

The pinned `.metadata.json` message is the discovery entry point. Folder partitions and manifests are referenced by Telegram message IDs stored in the index.

### Backup & restore pipeline

1. A backup rule defines the source (album or directory), media filters, schedule window, network/power gates, and retention count.
2. The scheduler checks due rules and arms background work. On Android, a periodic WorkManager due-check launches a foreground upload worker; on iOS, `BGProcessingTask` requests are re-armed on launch and resume.
3. The source scanner compares each asset's MediaStore ID or file-path key and fingerprint against the backup ledger.
4. New or edited assets are uploaded through the normal upload pipeline under `Backup/<source>/`, mirroring subfolders when enabled.
5. Completed uploads are written to the ledger; retention trims only ledger-backed cloud copies.
6. Restore resolves the source folder under `Backup/`, plans the descendant tree, and enqueues downloads into `TelStorage/Backup/<source>/` using the chosen conflict policy (default is to keep both).

## Tech stack

| Area | Technology |
|---|---|
| Client | Flutter, Dart |
| State management | `flutter_bloc`, Cubit, `ChangeNotifier` |
| Local persistence | Hive / `hive_flutter` |
| Networking | Dio, Telegram Bot API |
| Auth reference | Google Apps Script + Google Sheets |
| Web downloads | Cloudflare Workers CORS proxy |
| Public sharing | storage.to API |
| Background work | WorkManager (Android), BGProcessingTask (iOS), battery_plus |
| Media | `media_kit`, `pdfx`/`pdfrx`, `photo_manager`, `image`, `re_editor` |
| Security | `flutter_secure_storage`, SHA-256, `permission_handler` |
| Diagnostics | In-app `AppLogger` + `ErrorCapture` + Hive log store |
| Media metadata | OpenSubtitles API (optional key), LRCLIB API |

## Getting started

### Requirements

- Flutter **3.38.7** (CI-validated) and Dart SDK `^3.5.0`.
- Android SDK with JDK 17 for Android builds.
- A Telegram bot and a private Telegram channel where the bot is an administrator.
- A Google account for the reference authentication backend.
- Optional: a Cloudflare account for web-download CORS support.
- Optional: an OpenSubtitles API key for online subtitle search.

### 1. Clone and configure the environment

```bash
git clone https://github.com/umairahmadx/telstorage.git
cd telstorage
cp .env.example .env
```

Edit `.env`:

```dotenv
SCRIPT_URL=https://script.google.com/macros/s/YOUR_DEPLOYMENT_ID/exec
WORKER_URL=https://YOUR_WORKER_SUBDOMAIN.workers.dev
# Optional: OpenSubtitles API key for video subtitle search
# OPENSUBTITLES_API_KEY=your_api_key
```

`.env` is gitignored and must never be committed.

### 2. Create the Telegram storage backend

1. Open Telegram and message **@BotFather**.
2. Run `/newbot`, follow the prompts, and copy the bot token.
3. Create a **private channel** for file storage.
4. Add the bot to the channel as an administrator with permission to post, edit, delete, and pin messages.
5. Send any message in the channel, then inspect updates:

   ```text
   https://api.telegram.org/bot<BOT_TOKEN>/getUpdates
   ```

6. Copy the channel ID from `"chat":{"id":-100...}`. It must start with `-100`.

### 3. Deploy the reference auth endpoint

1. Create a Google Sheet and rename the first tab to `users`.
2. Add this header row:

   ```text
   email | password | bot_token | channel_id
   ```

3. Add one row per user with that user's email, password, bot token, and channel ID.
4. Open **Extensions → Apps Script** and paste [`google_apps_script/Code.gs`](google_apps_script/Code.gs).
5. Deploy as a **Web app** with **Execute as: Me** and **Who has access: Anyone**.
6. Copy the web-app URL into `SCRIPT_URL` in `.env`.

> **Security note:** the reference Apps Script stores credentials in your Google Sheet and compares passwords directly. Use it for a private personal deployment only, add rows manually to the Sheet, and harden it with password hashing and least-privilege access before exposing it to multiple users. The script includes a `register` helper, but the deployed `doGet` route currently exposes `login` only; wire and secure registration deliberately if you need self-service signup.

### 4. Optional: deploy the web CORS worker

Web browsers cannot download directly from Telegram's file API because of CORS. Deploy the worker in [`backend/`](backend/README.md) and set its URL in `WORKER_URL`.

```bash
cd backend
wrangler login
wrangler deploy
```

### 5. Install dependencies and run

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter run
```

### 6. Build an Android APK

```bash
flutter build apk --release
```

Split APKs per ABI:

```bash
flutter build apk --release --split-per-abi
```

## Platform support

| Platform | Status | Notes |
|---|---|---|
| Android | Primary | Full file management, media viewers, background backup, Android share-sheet intake |
| iOS | Supported with gaps | BGProcessingTask scheduling and secure credential access; the iOS Share Extension target is not wired yet |
| Web | Supported with limitations | Requires a CORS worker for Telegram downloads. Files are downloaded into browser memory for preview/playback, folder ZIP export is built in memory, folder upload and local-file "open with" are unavailable, and photo-library backup/background tasks are disabled. Wide windows use a desktop navigation rail. |
| Linux | Supported with limitations | Full library, viewers, local file picker, folder backup, and desktop navigation rail. Device photo-library backup and WorkManager background tasks are disabled; notifications use the Linux notification plugin. |
| Windows | Supported with limitations | Same feature set as Linux; notifications use the Windows toast plugin. Build and release artifacts are validated by the Windows CI job. |
| macOS | Best effort | Host project exists; not part of the CI platform matrix. |

CI validates static analysis, formatting, architecture guardrails, the full test suite, and release builds for Web, Linux, Windows, and Android. Desktop CI builds also produce installers: a Linux `.deb` package and a Windows Inno Setup `.exe` installer. Web builds are installable as a PWA when served over HTTPS. iOS and macOS require platform-specific signing environments and are not built in CI.

### Building desktop and web targets

```bash
# Web
flutter build web --release

# Windows (run on Windows with Visual Studio C++ tooling)
flutter build windows --release

# Linux (Ubuntu/Debian dependencies)
sudo apt-get install -y clang cmake ninja-build pkg-config lld binutils \
  libgtk-3-dev liblzma-dev libsecret-1-dev libjsoncpp-dev \
  libasound2-dev libmpv-dev
flutter build linux --release
```

## Configuration

| Variable | Required | Purpose |
|---|---|---|
| `SCRIPT_URL` | Yes | Google Apps Script web-app URL used for login |
| `WORKER_URL` | Web only | Cloudflare Worker URL used for browser CORS downloads |
| `OPENSUBTITLES_API_KEY` | Optional | Enables OpenSubtitles search for video subtitles |

Bot token and channel ID are returned by the auth endpoint after login and stored with `flutter_secure_storage`. Public share links use the external `https://storage.to/api` service; subtitles use OpenSubtitles and lyrics use LRCLIB when those optional features are invoked.

### Storage and API limits

- Chunk size: **19 MB** (`19,922,944` bytes), chosen to stay below Telegram's 20 MB `getFile` limit.
- Telegram Bot API single upload request limit: **50 MB**; uploads are chunked, so the app does not impose a fixed per-file size limit.
- Storage capacity is ultimately bounded by your Telegram channel/account and Bot API limits.
- Chunk uploads are spaced by a 3-second send gate and a priority-aware rate limiter; HTTP 429 responses trigger `retry_after` backoff.
- Thumbnails are generated JPEGs capped at 400 px and 50 KB.
- Public share links and folder ZIP sharing are subject to storage.to availability and limits.

## Project structure

```text
telstorage/
├── .github/                    # CI/release workflows, Dependabot, issue & PR templates
├── android/                    # Android host project
├── ios/                        # iOS host project
├── web/                        # Web host project
├── linux/ macos/ windows/      # Desktop host projects
├── backend/                    # Optional Cloudflare Worker CORS proxy
├── google_apps_script/         # Reference auth backend
├── architecture/               # Architecture and share-flow notes
├── lib/
│   ├── core/                   # Constants, models, services, errors, theme, routing
│   ├── features/               # Auth, browser, downloads, home, settings, storage,
│   │                           # sync, upload, viewer
│   ├── shared/                 # Cross-feature widgets and shell components
│   ├── app.dart                # App composition and global state providers
│   └── main.dart               # Platform/bootstrap initialization
├── scripts/                    # Architecture guardrails, allowlists, and tests
├── test/                       # Unit, widget, architecture, and regression tests
├── analysis_options.yaml
├── pubspec.yaml                # Version and dependency manifest
└── README.md
```

## Development

### Verification commands

Run these before opening a pull request:

```bash
dart format lib test
flutter analyze --fatal-infos
flutter test
python3 scripts/architecture_guardrails.py
python3 -m unittest discover -s scripts -p 'test_*.py' -v
```

CI also runs `flutter pub get --enforce-lockfile`; if you change dependencies, commit the updated `pubspec.lock`.

### Code generation

Hive adapters are generated from model annotations:

```bash
dart run build_runner build --delete-conflicting-outputs
```

Do not hand-edit generated `.g.dart` files. Regenerate them after changing a Hive model.

### Architecture guardrails

The guardrail script enforces import boundaries, state-holder naming for `*_view_model.dart` files, restrictions on new direct `ServiceLocator.instance` usage in feature presentation, and rejection of unresolved merge markers. The Flutter architecture tests also enforce the 500-line limit per Dart file and other repository rules. Existing legacy exceptions are explicitly allowlisted and must be removed as code migrates.

```bash
python3 scripts/architecture_guardrails.py
python3 -m unittest discover -s scripts -p 'test_*.py' -v
```

Detailed workflow and engineering rules live in [`.agents/AGENTS.md`](.agents/AGENTS.md).

## CI and releases

### Continuous integration

[`flutter_ci.yml`](.github/workflows/flutter_ci.yml) runs on pushes and pull requests:

1. **Quality gates** — lockfile-enforced dependency resolution, architecture guardrails and their tests, `flutter analyze --fatal-infos`, and a blocking formatting check.
2. **Tests & coverage** — full `flutter test` suite with LCOV coverage artifact and job-summary percentage.
3. **Build web / Linux / Windows** — release builds for each platform, uploading the resulting bundles as artifacts. Fork and Dependabot PRs build with `.env.example` for configuration validation.
4. **Build APKs** — Android release build with split-per-ABI and universal APKs, checksums, and signed-artifact upload when secrets are present.

### Releases

[`release.yml`](.github/workflows/release.yml) publishes a GitHub Release when a `v*` tag is pushed (or by manual dispatch). The workflow:

- Verifies that the tag matches `pubspec.yaml` (`v1.2.2` → `version: 1.2.2+3`).
- Builds split-per-ABI and universal APKs.
- Writes `SHA256SUMS.txt` with SHA-256 checksums.
- Publishes APK artifacts, checksums, release notes, and generated release notes.

Release signing uses repository secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`. Without a keystore secret the workflow produces a debug-signed build marked as a pre-release.

**Current version:** `1.2.2+3` · **Latest tag:** [`v1.2.2`](https://github.com/umairahmadx/telstorage/releases/tag/v1.2.2)

### Versioning

TelStorage follows [semantic versioning](https://semver.org/):

1. Update `version:` in [`pubspec.yaml`](pubspec.yaml).
2. Update user-facing version text in the About screen and Settings card.
3. Update [`CHANGELOG.md`](CHANGELOG.md).
4. Open and merge a pull request.
5. Tag the merged commit as `vX.Y.Z` and push the tag.

## Troubleshooting

| Symptom | Check |
|---|---|
| `Network error: Instance of 'NotInitializedError'` or "Login is not configured" | `.env` was not bundled/loaded; set `SCRIPT_URL` in `.env` or rebuild with `--dart-define=SCRIPT_URL=...`; ensure Apps Script is deployed with `Anyone` access and the user row exists in the `users` sheet |
| `Chat not found` | Channel ID starts with `-100`; bot is a channel member |
| `Failed to pin message` | Bot has administrator permission to pin and delete messages |
| Uploads stall or fail repeatedly | Telegram 429 backoff; network stability; available device storage; check diagnostics logs |
| Backup reports "not eligible" | Daily window, Wi-Fi-only, charging-only gate, or media permission; use **Back up now** to bypass schedule gates |
| Web downloads fail | `WORKER_URL` is set and the Cloudflare Worker is deployed |
| `No file or variants found for asset: .env` | Copy `.env.example` to `.env` before running or building |
| Offline changes do not appear remotely | Open **Settings → Sync Center & Logs** and review queued actions |
| Subtitle search is blocked | OpenSubtitles may be blocked by your ISP; configure `OPENSUBTITLES_API_KEY` or use a local subtitle file |

## Security and privacy

- **Self-hosted storage and auth path:** files live in the private Telegram channel you configure; login runs through your own Google Apps Script deployment.
- **Secrets:** `.env`, Android keystores, and `key.properties` are gitignored. Bot credentials are stored with `flutter_secure_storage` (with `first_unlock` keychain accessibility on iOS).
- **Integrity:** uploads are hashed during streaming and downloads are verified against SHA-256 before use.
- **Web proxy:** the Cloudflare Worker only forwards `https://api.telegram.org/file/` URLs.
- **Third-party features:** public share links upload content to storage.to when you create a link; subtitles and lyrics query OpenSubtitles and LRCLIB when you use those features.
- **Reference auth backend:** the bundled Apps Script compares credentials stored in a Google Sheet and is intended for private personal deployments, not as a hardened multi-tenant auth service.
- **Operational hygiene:** rotate bot tokens and channel credentials if exposed; keep bot channel permissions minimal; never commit personal tokens, channel IDs, or `.env`.

Please report vulnerabilities privately as described in [`SECURITY.md`](SECURITY.md).

## Known limitations

- The iOS Share Extension target is not implemented; Android share-sheet intake is.
- iOS background execution is opportunistic and controlled by BGTaskScheduler.
- Web builds cannot use mobile photo-library access, background backup, native share intents, folder upload, or local-file "open with". Viewing and playback download the full file into browser memory, so very large media depends on available browser memory.
- Desktop builds (Linux/Windows) cannot use mobile photo-library access, background backup, or native share intents; desktop folder backup and restore are supported.
- macOS is not covered by the CI build matrix and remains best effort.
- The reference Google Apps Script auth backend is intentionally minimal and must be hardened for public or multi-user deployments.
- Public share links and folder ZIP sharing depend on the external storage.to service.
- Telegram Bot API rate limits and file constraints still apply; the app reduces but cannot remove them.

## Contributing

Contributions are welcome — bug reports, documentation fixes, tests, and features.

- Read [`CONTRIBUTING.md`](CONTRIBUTING.md) before opening a pull request.
- Follow the [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md).
- Open an issue for bugs or larger design changes; use the provided issue templates.
- Work on a feature/fix branch; never commit directly to `main`.
- Use conventional commit messages and keep `main` history linear through squash merges.
- Run the verification commands above before opening a pull request.
- Follow the architecture, theming, widget-reuse, and error-handling rules in [`.agents/AGENTS.md`](.agents/AGENTS.md).
- Never commit `.env`, keystores, personal tokens, or channel data.

Pull requests are squash-merged to keep `main` linear.

## License

TelStorage is released under the [MIT License](LICENSE).

## Acknowledgments

- [Flutter](https://flutter.dev) and the Dart ecosystem.
- [Telegram Bot API](https://core.telegram.org/bots/api) for the storage transport.
- Maintainers of Hive, BLoC, Dio, media_kit, photo_manager, pdfx/pdfrx, re_editor, and the other open-source packages used by the app.
- Google Apps Script and Cloudflare Workers for the reference auth and web-download seams.
- [storage.to](https://storage.to), [OpenSubtitles](https://www.opensubtitles.com), and [LRCLIB](https://lrclib.net) for optional sharing and media metadata services.

---

<div align="center">
  <sub>Built for people who would rather own their cloud than rent one.</sub>
</div>
